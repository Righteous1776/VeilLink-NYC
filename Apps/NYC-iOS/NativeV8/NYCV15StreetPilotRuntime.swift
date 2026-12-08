import Foundation

/// Compose a verified street overlay with the immutable city cell. The
/// worker never owns GPU or native engine objects. The owner admits both
/// layers together, with one payload reservation.
struct V15PilotRuntimeCell{
    let base:V15GroundPilotSource.Cell
    let street:V15StreetPilotCell?
    let paint:V15PaintCell?
    let roof:V15RoofRenderCell?
    let trees:V15TreeCell?
    init(base:V15GroundPilotSource.Cell,street:V15StreetPilotCell?,paint:V15PaintCell?=nil,roof:V15RoofRenderCell?=nil,trees:V15TreeCell?=nil){self.base=base;self.street=street;self.paint=paint;self.roof=roof;self.trees=trees}
    var id:V8CellID{base.id}
    var visual:[SIMD4<Float>]{base.visual}
    var contact:[SIMD3<Float>]{base.contact}
    var background:V15IndexedTerrain?{base.background}
    var spawn:SIMD2<Double>?{base.spawn}
    var buildingTriangles:Int{base.buildingTriangles}
    var padTriangles:Int{base.padTriangles}
    var streetTriangles:Int{street?.triangles ?? 0}
    var streetInstances:Int{street?.instances.count ?? 0}
    var streetSolids:Int{street?.solids.count ?? 0}
    var paintTriangles:Int{paint?.triangles ?? 0}
    var roofTriangles:Int{roof?.triangles ?? 0}
    var chargedBytes:Int{base.chargedBytes+(street?.chargedBytes ?? 0)+(paint?.chargedBytes ?? 0)+(roof?.chargedBytes ?? 0)+(trees?.chargedBytes ?? 0)}
    var boxes:[V15UrbanBox]{
        (base.urban?.boxes ?? [])+(street?.solids.map(\.box) ?? [])+(trees?.solids.map(\.box) ?? [])
    }
    var air:[V15UrbanAirBox]{
        (base.urban?.air ?? [])+(street?.solids ?? [])+(roof?.air ?? [])+(trees?.solids ?? [])
    }
}
final class V15StreetPilotSource{
    enum Invalid:Error{case budget,cell,spawn}
    private let base:V15GroundPilotSource
    private let street:V15StreetPilotPack
    private let paint:V15PaintOverlay?
    private let roof:V15RoofRenderPack?
    private let trees:V15TreePack?
    func takeTreeShared()->V15TreeShared?{trees?.takeShared()}
    let region:V15PilotRegion
    let triangleCount:Int
    let propCount:Int
    init(root:URL,paint:Bool=false,roof:Bool=false,trees:Bool=false,verify:((Data,String)->Bool)?=nil)throws{
        let a=try V15GroundPilotSource(root:root,urban:true,verify:verify)
        let b=try V15StreetPilotPack(root:root,verify:verify)
        let p=(paint || roof || trees) ? try V15PaintOverlay(root:root,region:a.region,verify:verify):nil
        let r=(roof || trees) ? try V15RoofRenderPack(root:root,region:a.region,verify:verify):nil
        let t=trees ? try V15TreePack(root:root,region:a.region,verify:verify):nil
        base=a;street=b;region=a.region;self.paint=p;self.roof=r;self.trees=t
        triangleCount=a.triangleCount+b.triangleCount+(p?.triangleCount ?? 0)+(r?.triangleCount ?? 0)
        propCount=b.propCount
    }
    func load(_ id:V8CellID)throws->V15PilotRuntimeCell{
        guard region.contains(id) else{throw Invalid.cell}
        let a=try base.load(id),b=try street.load(id)
        guard a.id==b.id,a.urban != nil else{throw Invalid.cell}
        let p=try paint?.load(id)
        let r=try roof?.load(id)
        let t=try trees?.load(id)
        let c=V15PilotRuntimeCell(base:a,street:b,paint:p,roof:r,trees:t)
        guard c.chargedBytes<=20*1024*1024,
              c.boxes.count<=8000,c.air.count<=8000 else{throw Invalid.budget}
        if let start=a.spawn{
            guard (b.solids+(t?.solids ?? [])).allSatisfy({$0.box.distance(x:start.x,z:start.y)>1.49}) else{throw Invalid.spawn}
        }
        return c
    }
}
/// Existing ground/urban worker reused verbatim. The new street worker
/// opens both authenticated packs on a serial queue and returns one cell.
final class V15PilotRuntimeWorker{
    enum Reply{
        case vegetation(V15TreeShared)
        case opened(V15PilotRegion)
        case cell(V8CellID,V15PilotRuntimeCell)
        case failed(V8CellID?,String)
    }
    private let base:V15GroundPilotWorker?
    private let queue=DispatchQueue(label:"nyc.v15.street-diagnostic.io",qos:.userInitiated)
    private let lock=NSLock()
    private var street:V15StreetPilotSource?
    private var replies=[Reply]()
    private var closed=false
    private var pending:V8CellID?
    init(root:URL,urban:Bool,street:Bool,paint:Bool=false,roof:Bool=false,trees:Bool=false){
        base=street ? nil:V15GroundPilotWorker(root:root,urban:urban)
        if street{
            queue.async{[weak self] in
                guard let self else{return}
                do{
                    let source=try V15StreetPilotSource(root:root,paint:paint,roof:roof,trees:trees)
                    self.street=source
                    if let shared=source.takeTreeShared(){self.post(.vegetation(shared))}
                    self.post(.opened(source.region))
                }catch{self.post(.failed(nil,String(describing:error)))}
            }
        }
    }
    private func post(_ reply:Reply){
        lock.lock();defer{lock.unlock()}
        if closed{return}
        replies.append(reply)
    }
    func request(_ id:V8CellID){
        if let base{base.request(id);return}
        lock.lock()
        guard !closed,pending==nil else{lock.unlock();return}
        pending=id;lock.unlock()
        queue.async{[weak self] in
            guard let self else{return}
            do{
                guard let source=self.street else{throw V15StreetPilotSource.Invalid.cell}
                self.post(.cell(id,try source.load(id)))
            }catch{self.post(.failed(id,String(describing:error)))}
        }
    }
    func drain()->[Reply]{
        if let base{
            return base.drain().map{r in
                switch r{
                case .opened(let region):return .opened(region)
                case .cell(let id,let c):return .cell(id,V15PilotRuntimeCell(base:c,street:nil))
                case .failed(let id,let e):return .failed(id,e)
                }
            }
        }
        lock.lock();defer{lock.unlock()}
        let r=replies;replies.removeAll(keepingCapacity:true)
        for reply in r{
            switch reply{
            case .opened,.vegetation:break
            case .cell(let id,_):if pending==id{pending=nil}
            case .failed(let id,_):if pending==id{pending=nil}
            }
        }
        return r
    }
    func close(){
        base?.close()
        lock.lock();closed=true;replies.removeAll();pending=nil;lock.unlock()
    }
}
