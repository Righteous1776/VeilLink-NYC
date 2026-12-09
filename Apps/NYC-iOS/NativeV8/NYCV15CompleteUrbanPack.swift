import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// Explicit candidate reader; never selected by the production world loader.
struct V15CompleteUrbanCell {
    let id:V8CellID
    let road:V15IndexedRoadCell
    let context,foundation:Data
    let contextTriangles,foundationTriangles,buildingTriangles,padTriangles:Int
    let boxes:[V15UrbanBox]
    let air:[V15UrbanAirBox]
    let groupIDs:[Int]
    let residentModelBytes,requestModelBytes:Int
    let terrainRevision:String
    var visualTriangles:Int{road.triangles+contextTriangles+foundationTriangles}
    var contactTriangles:Int{road.contactTriangles}
    var payloadBytes:Int{road.renderBytes+road.contact.count+context.count+foundation.count}
}

/// A streamed cell contains no retained CPU road render pages. GPU staging
/// owns page uploads until the complete contact/geometry receipt succeeds.
struct V15CompleteUrbanStreamCell{
    let id:V8CellID
    let road:V15IndexedRoadStreamReceipt
    let contact,context,foundation:Data
    let contextTriangles,foundationTriangles,buildingTriangles,padTriangles:Int
    let boxes:[V15UrbanBox]
    let air:[V15UrbanAirBox]
    let groupIDs:[Int]
    let residentModelBytes,requestModelBytes:Int
    let terrainRevision:String
    var remainingCPUBytes:Int{contact.count + context.count + foundation.count +
        boxes.count*MemoryLayout<V15UrbanBox>.stride + air.count*MemoryLayout<V15UrbanAirBox>.stride}
}
/// Verified native source and layer counts, without retained render data.
struct V15CompleteUrbanNativeCell{
    let id:V8CellID
    let terrainRevision:String
    let contact:Data
    let contactTriangles,roadTriangles,contextTriangles,foundationTriangles,buildingTriangles,padTriangles:Int
    let boxes:[V15UrbanBox]
    let air:[V15UrbanAirBox]
    let groupIDs:[Int]
    var stagingBytes:Int{contact.count+boxes.count*MemoryLayout<V15UrbanBox>.stride+air.count*MemoryLayout<V15UrbanAirBox>.stride}
}
final class V15CompleteUrbanPack {
    enum Invalid:Error{case manifest,digest,extent,geometry,obstacle,contact,identity,budget}
    private struct Manifest:Decodable{
        let schema,status,sourceAuthoritySHA256,sourceRoadSHA256,sourceFoundationSHA256:String
        let roadParentSHA256,roadIndexSHA256,materialTableSHA256:String
        let residentBudgetBytes,requestBudgetBytes,modeledReadyHalos:Int
        let totals:[String:Int]
        let cells:[Row]
        let halos:[Halo]
    }
    private struct Row:Decodable{
        let x,z:Int32
        let status:String
        let reason:String?
        let terrainSHA256,sourceRoadGeometrySHA256,roadGeometrySHA256:String?
        let groupIDs:[Int]?
        let roadTriangles,roadVertices,roadPages,roadRenderBytes,roadEncodedBytes:Int?
        let contactTriangles,contactBytes:Int?
        let contactFile,contactSHA256:String?
        let foundationFile,foundationSHA256:String?
        let foundationBytes,foundationTriangles,buildingTriangles,padTriangles,groundBoxes,airBoxes:Int?
        let contextFile,contextSHA256:String?
        let contextBytes,contextTriangles,residentModelBytes,requestModelBytes:Int?
        var id:V8CellID{.init(x:x,z:z)}
    }
    private struct Halo:Decodable{
        let x,z:Int32
        let status:String
        let resident,peak:Int?
        var id:V8CellID{.init(x:x,z:z)}
    }
    private struct Parent:Decodable{
        let schema,status,sourceAuthoritySHA256,sourceRoadSHA256,sourceFoundationSHA256:String
        let cells:[ParentRow]
    }
    private struct ParentRow:Decodable{
        let x,z:Int32
        let status:String
        let sourceMeshSHA256,sourcePriorGeometrySHA256,geometrySHA256:String?
        let triangles,contactTriangles:Int?
        var id:V8CellID{.init(x:x,z:z)}
    }
    private struct Cursor{
        let data:Data
        var offset:Int
        mutating func word()throws->UInt32{
            guard offset>=0,offset<=data.count-4 else{throw Invalid.extent}
            let i=offset;offset+=4
            return UInt32(data[i])|UInt32(data[i+1])<<8|UInt32(data[i+2])<<16|UInt32(data[i+3])<<24
        }
        mutating func float()throws->Float{
            let n=Float(bitPattern:try word())
            guard n.isFinite else{throw Invalid.geometry}
            return n
        }
        mutating func box()throws->V15UrbanBox{
            let b=V15UrbanBox(id:try word(),x:try float(),z:try float(),halfX:try float(),halfZ:try float(),yaw:try float())
            guard b.valid else{throw Invalid.obstacle}
            return b
        }
    }
    private let root:URL
    private let rows:[V8CellID:Row]
    private let halos:[V8CellID:Halo]
    private let road:V15IndexedRoadPack
    private let check:(Data,String)->Bool
    private var knownGround=[UInt32:V15UrbanBox]()
    private var knownAir=[UInt32:V15UrbanAirBox]()
    struct RuntimeSpec:Equatable{
        let residentLimit,requestLimit:Int
        let terrainRevision:String
    }
    let admittedIDs:[V8CellID]
    let completeRevision:String?
    let modeledReadyHalos:Int
    let residentBudgetBytes:Int
    let requestBudgetBytes:Int
    private static func hash(_ d:Data,_ expected:String)->Bool{
        #if canImport(CryptoKit)
        return SHA256.hash(data:d).map{String(format:"%02x",$0)}.joined()==expected
        #else
        return false
        #endif
    }
    private static func digestOK(_ s:String)->Bool{
        s.utf8.count==64 && s.utf8.allSatisfy{(48...57).contains($0)||(97...102).contains($0)}
    }
    private static func read(_ url:URL,_ maximum:Int)throws->Data{
        guard let n=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize,n>0,n<=maximum else{throw Invalid.extent}
        let d=try Data(contentsOf:url)
        guard d.count==n else{throw Invalid.extent}
        return d
    }
    private static func sameCell(_ c:inout Cursor,_ id:V8CellID)throws{
        guard Int32(bitPattern:try c.word())==id.x,Int32(bitPattern:try c.word())==id.z else{throw Invalid.identity}
    }
    init(root:URL,expectedRevision:String?=nil,verify:((Data,String)->Bool)?=nil)throws{
        let check=verify ?? Self.hash
        let manifestBytes=try Self.read(root.appendingPathComponent("complete.json"),4*1024*1024)
        if let expectedRevision{
            guard Self.digestOK(expectedRevision),check(manifestBytes,expectedRevision) else{throw Invalid.digest}
        }
        completeRevision=expectedRevision
        let m=try JSONDecoder().decode(Manifest.self,from:manifestBytes)
        guard m.schema=="nyc-v15-complete-urban.v1",m.status=="diagnostic-only",
              m.cells.count==81,m.halos.count==49,m.residentBudgetBytes==128*1024*1024,
              m.requestBudgetBytes==20*1024*1024,
              [m.sourceAuthoritySHA256,m.sourceRoadSHA256,m.sourceFoundationSHA256,m.roadParentSHA256,m.roadIndexSHA256,m.materialTableSHA256].allSatisfy(Self.digestOK) else{throw Invalid.manifest}
        let directory=root.appendingPathComponent("Roads")
        let parentURL=directory.appendingPathComponent("curve-roads.json")
        let pData=try Self.read(parentURL,8*1024*1024)
        let iData=try Self.read(directory.appendingPathComponent("indexed.json"),8*1024*1024)
        let matData=try Self.read(directory.appendingPathComponent("materials.json"),8*1024*1024)
        guard check(pData,m.roadParentSHA256),check(iData,m.roadIndexSHA256),check(matData,m.materialTableSHA256) else{throw Invalid.digest}
        let p=try JSONDecoder().decode(Parent.self,from:pData)
        guard p.schema=="nyc-v15-complete-curve-roads.v1",p.status=="candidate-not-active",
              p.sourceAuthoritySHA256==m.sourceAuthoritySHA256,p.sourceRoadSHA256==m.sourceRoadSHA256,
              p.sourceFoundationSHA256==m.sourceFoundationSHA256,p.cells.count==81 else{throw Invalid.identity}
        var parents=[V8CellID:ParentRow]()
        for row in p.cells{
            guard parents[row.id]==nil else{throw Invalid.identity}
            parents[row.id]=row
        }
        var map=[V8CellID:Row](),admitted=[V8CellID](),triangles=0,contact=0,context=0,foundation=0
        for row in m.cells{
            guard (-4...4).contains(row.x),(-4...4).contains(row.z),map[row.id]==nil,let prev=parents[row.id] else{throw Invalid.manifest}
            map[row.id]=row
            if row.status=="review"{
                guard prev.status=="review",let reason=row.reason,!reason.isEmpty,row.contactFile==nil,row.foundationFile==nil,row.contextFile==nil else{throw Invalid.manifest}
                continue
            }
            guard row.status=="admitted",prev.status=="classified-candidate",
                  let terrain=row.terrainSHA256,let previous=row.sourceRoadGeometrySHA256,let digest=row.roadGeometrySHA256,
                  let cd=row.contactSHA256,let fd=row.foundationSHA256,let xd=row.contextSHA256,
                  [terrain,previous,digest,cd,fd,xd].allSatisfy(Self.digestOK),
                  terrain==prev.sourceMeshSHA256,previous==prev.sourcePriorGeometrySHA256,digest==prev.geometrySHA256,
                  let n=row.roadTriangles,(1...262144).contains(n),n==prev.triangles,
                  let cn=row.contactTriangles,(1...131072).contains(cn),cn==prev.contactTriangles,cn<=n,
                  let pages=row.roadPages,(1...17).contains(pages),
                  let vertices=row.roadVertices,(1...n*3).contains(vertices),
                  let rb=row.roadRenderBytes,rb==vertices*28+n*8,row.roadEncodedBytes==rb+pages*32,
                  let f=row.foundationTriangles,(0...131072).contains(f),
                  let x=row.contextTriangles,(0...131072).contains(x),
                  let building=row.buildingTriangles,(0...f).contains(building),row.padTriangles==f-building,
                  let g=row.groundBoxes,(0...8000).contains(g),let a=row.airBoxes,(g...8000).contains(a),
                  let groups=row.groupIDs,groups.count<=10000,Set(groups).count==groups.count,groups.allSatisfy({(0..<1_000_000).contains($0)}),
                  row.contactFile=="\(row.x)_\(row.z).tri",row.foundationFile=="\(row.x)_\(row.z).fnd",row.contextFile=="\(row.x)_\(row.z).ctx",
                  row.contactBytes==cn*36,row.foundationBytes==36+f*48+g*24+a*32,row.contextBytes==20+x*48,
                  let resident=row.residentModelBytes,let request=row.requestModelBytes else{throw Invalid.manifest}
            let expected=rb*2+(20+x*48)*2+(36+f*48+g*24+a*32)*2+cn*60+g*64+a*80+4096
            guard resident==expected,request==resident+min(16000,n)*86+cn*36 else{throw Invalid.budget}
            admitted.append(row.id);triangles+=n;contact+=cn;context+=x;foundation+=f
        }
        guard !admitted.isEmpty,m.totals["admittedCells"]==admitted.count,
              (m.totals["reviewCells"] ?? 0)==81-admitted.count,m.totals["roadTriangles"]==triangles,
              m.totals["contactTriangles"]==contact,m.totals["contextTriangles"]==context,
              m.totals["foundationTriangles"]==foundation else{throw Invalid.manifest}
        var haloMap=[V8CellID:Halo](),ready=0
        for h in m.halos{
            guard (-3...3).contains(h.x),(-3...3).contains(h.z),haloMap[h.id]==nil else{throw Invalid.manifest}
            haloMap[h.id]=h
            var local=[Row]()
            for z in (h.z-1)...(h.z+1){for x in (h.x-1)...(h.x+1){
                guard let r=map[.init(x:x,z:z)] else{throw Invalid.manifest}
                local.append(r)
            }}
            if local.contains(where:{$0.status != "admitted"}){
                guard h.status=="geometry-review",h.resident==nil,h.peak==nil else{throw Invalid.budget}
                continue
            }
            let total=local.reduce(0){$0+($1.residentModelBytes ?? 0)}
            let peak=total+(local.map{($0.requestModelBytes ?? 0)-($0.residentModelBytes ?? 0)}.max() ?? 0)
            let ok=peak<=m.residentBudgetBytes && local.allSatisfy{($0.requestModelBytes ?? Int.max)<=m.requestBudgetBytes}
            guard h.resident==total,h.peak==peak,h.status==(ok ? "within-model":"budget-review") else{throw Invalid.budget}
            if ok{ready+=1}
        }
        guard ready==m.modeledReadyHalos else{throw Invalid.budget}
        self.road=try V15IndexedRoadPack(directory:directory,parentManifest:parentURL,completeCells:true,verify:verify)
        guard road.cellCount==admitted.count,road.triangleCount==triangles else{throw Invalid.identity}
        self.root=root;self.rows=map;self.halos=haloMap;self.check=check
        admittedIDs=admitted;modeledReadyHalos=ready
        residentBudgetBytes=m.residentBudgetBytes;requestBudgetBytes=m.requestBudgetBytes
    }
    func modeledHaloReady(_ center:V8CellID)->Bool{halos[center]?.status=="within-model"}
    /// Runtime does not decode all nine cells concurrently. Use the exact
    /// admission receipts to reserve one complete-cell preparation at a time.
    func runtimeSpec(_ id:V8CellID)->RuntimeSpec?{
        guard let row=rows[id],row.status=="admitted",
              let resident=row.residentModelBytes,let request=row.requestModelBytes,
              let revision=row.terrainSHA256,request<=requestBudgetBytes else{return nil}
        return .init(residentLimit:resident,requestLimit:request,terrainRevision:revision)
    }
    private func verified(_ folder:String,_ name:String,_ count:Int,_ digest:String)throws->Data{
        let d=try Self.read(root.appendingPathComponent(folder).appendingPathComponent(name),16*1024*1024)
        guard d.count==count,check(d,digest) else{throw Invalid.digest}
        return d
    }
    private static func geometry(_ c:inout Cursor,_ n:Int,upward:Bool)throws->Data{
        let start=c.offset
        for _ in 0..<n{
            var v=[SIMD3<Double>](),rgb:Float?
            for _ in 0..<3{
                let x=try c.float(),y=try c.float(),z=try c.float(),r=try c.float()
                guard (0...64).contains(x),(0...64).contains(z),abs(y)<=10000,
                      (0...16777215).contains(r),r.rounded()==r,rgb==nil || rgb==r else{throw Invalid.geometry}
                rgb=r;v.append(.init(Double(x),Double(y),Double(z)))
            }
            let a=v[1]-v[0],b=v[2]-v[0]
            let nx=a.y*b.z-a.z*b.y,ny=a.z*b.x-a.x*b.z,nz=a.x*b.y-a.y*b.x
            guard nx*nx+ny*ny+nz*nz>0 else{throw Invalid.geometry}
            if upward && ny<=0{throw Invalid.geometry}
        }
        return c.data.subdata(in:start..<c.offset)
    }
    private struct Layers{
        let contact,context,foundation:Data
        let boxes:[V15UrbanBox]
        let air:[V15UrbanAirBox]
    }
    /// Serial worker ownership. Geometry validation never grants runtime admission.
    func load(_ id:V8CellID)throws->V15CompleteUrbanCell?{
        guard let row=rows[id] else{throw Invalid.manifest}
        if row.status=="review"{return nil}
        guard let r=try road.load(id),let cd=row.contactSHA256,let cn=row.contactBytes,
              let cf=row.contactFile,let ff=row.foundationFile,let fd=row.foundationSHA256,let fb=row.foundationBytes,
              let xf=row.contextFile,let xd=row.contextSHA256,let xb=row.contextBytes,
              let ft=row.foundationTriangles,let ct=row.contextTriangles,
              let bt=row.buildingTriangles,let pt=row.padTriangles,let g=row.groundBoxes,let a=row.airBoxes,
              let groups=row.groupIDs,let resident=row.residentModelBytes,let request=row.requestModelBytes,
              let terrain=row.terrainSHA256 else{throw Invalid.manifest}
        guard r.triangles==row.roadTriangles,r.contactTriangles==row.contactTriangles,r.renderBytes==row.roadRenderBytes,
              r.pages.count==row.roadPages,r.pages.reduce(0,{$0+$1.vertices})==row.roadVertices,
              r.revision=="v15-indexed:"+(row.roadGeometrySHA256 ?? "") else{throw Invalid.identity}
        let native=try verified("Contact",cf,cn,cd)
        guard native==r.contact else{throw Invalid.contact}
        let layers=try loadLayers(id:id,native:native,ff:ff,fd:fd,fb:fb,
            xf:xf,xd:xd,xb:xb,ft:ft,ct:ct,bt:bt,pt:pt,g:g,a:a)
        return .init(id:id,road:r,context:layers.context,foundation:layers.foundation,contextTriangles:ct,
                     foundationTriangles:ft,buildingTriangles:bt,padTriangles:pt,boxes:layers.boxes,air:layers.air,
                     groupIDs:groups,residentModelBytes:resident,requestModelBytes:request,terrainRevision:terrain)
    }
    /// The callback may stage Metal buffers, but must not publish them.
    /// Only the returned result certifies the entire render/contact identity.
    /// Unlike load(), the decoder never retains the aggregate road pages
    /// or constructs a second full native contact buffer on Apple.
    func loadStreaming(_ id:V8CellID,visit:(V15IndexedRoadPage)throws->Void)throws->V15CompleteUrbanStreamCell?{
        guard let row=rows[id] else{throw Invalid.manifest}
        if row.status=="review"{return nil}
        guard let cd=row.contactSHA256,let cn=row.contactBytes,
              let cf=row.contactFile,let ff=row.foundationFile,let fd=row.foundationSHA256,let fb=row.foundationBytes,
              let xf=row.contextFile,let xd=row.contextSHA256,let xb=row.contextBytes,
              let ft=row.foundationTriangles,let ct=row.contextTriangles,
              let bt=row.buildingTriangles,let pt=row.padTriangles,let g=row.groundBoxes,let a=row.airBoxes,
              let groups=row.groupIDs,let resident=row.residentModelBytes,let request=row.requestModelBytes,
              let terrain=row.terrainSHA256 else{throw Invalid.manifest}
        guard let receipt=try road.visitValidatedPages(id,expectedContactSHA256:cd,visit),
              receipt.triangles==row.roadTriangles,receipt.contactTriangles==row.contactTriangles,
              receipt.renderBytes==row.roadRenderBytes,receipt.pageCount==row.roadPages,
              receipt.vertices==row.roadVertices,receipt.revision=="v15-indexed:"+(row.roadGeometrySHA256 ?? "") else{
            throw Invalid.identity
        }
        let native=try verified("Contact",cf,cn,cd)
        let layers=try loadLayers(id:id,native:native,ff:ff,fd:fd,fb:fb,
            xf:xf,xd:xd,xb:xb,ft:ft,ct:ct,bt:bt,pt:pt,g:g,a:a)
        return .init(id:id,road:receipt,contact:layers.contact,context:layers.context,
            foundation:layers.foundation,contextTriangles:ct,foundationTriangles:ft,buildingTriangles:bt,
            padTriangles:pt,boxes:layers.boxes,air:layers.air,groupIDs:groups,
            residentModelBytes:resident,requestModelBytes:request,terrainRevision:terrain)
    }
    /// Compact road reader has already verified exact world and contact
    /// hashes. Validate the immutable native sidecar and original layer
    /// metadata before returning a collision-only staging value. The
    /// original expanded visual Data dies before compact layer decoding.
    func loadCompactNative(_ id:V8CellID,roadRevision:String,contactRevision:String,
                           roadTriangles:Int,contactTriangles:Int,pageCount:Int)throws->V15CompleteUrbanNativeCell?{
        guard let row=rows[id] else{throw Invalid.manifest}
        if row.status=="review"{return nil}
        guard roadRevision==row.roadGeometrySHA256,
              contactRevision==row.contactSHA256,roadTriangles==row.roadTriangles,
              contactTriangles==row.contactTriangles,pageCount==row.roadPages,
              let cd=row.contactSHA256,let cn=row.contactBytes,let cf=row.contactFile,
              let ff=row.foundationFile,let fd=row.foundationSHA256,let fb=row.foundationBytes,
              let xf=row.contextFile,let xd=row.contextSHA256,let xb=row.contextBytes,
              let ft=row.foundationTriangles,let ct=row.contextTriangles,
              let bt=row.buildingTriangles,let pt=row.padTriangles,let g=row.groundBoxes,
              let a=row.airBoxes,let groups=row.groupIDs,let terrain=row.terrainSHA256 else{throw Invalid.identity}
        let native=try verified("Contact",cf,cn,cd)
        let source=try loadLayers(id:id,native:native,ff:ff,fd:fd,fb:fb,
            xf:xf,xd:xd,xb:xb,ft:ft,ct:ct,bt:bt,pt:pt,g:g,a:a)
        return .init(id:id,terrainRevision:terrain,contact:source.contact,
            contactTriangles:contactTriangles,roadTriangles:roadTriangles,
            contextTriangles:ct,foundationTriangles:ft,buildingTriangles:bt,padTriangles:pt,
            boxes:source.boxes,air:source.air,groupIDs:groups)
    }
    /// Returns source identity even for a cell held by the old memory model.
    func terrainIdentity(_ id:V8CellID)->String?{
        guard let row=rows[id],row.status=="admitted" else{return nil}
        return row.terrainSHA256
    }
    private func loadLayers(id:V8CellID,native:Data,ff:String,fd:String,fb:Int,
                            xf:String,xd:String,xb:Int,ft:Int,ct:Int,bt:Int,pt:Int,
                            g:Int,a:Int)throws->Layers{
        let raw=try verified("Foundation",ff,fb,fd)
        guard raw.prefix(8)==Data("NYCFND01".utf8) else{throw Invalid.identity}
        var f=Cursor(data:raw,offset:8)
        try Self.sameCell(&f,id)
        let counts=try (0..<5).map{_ in Int(try f.word())}
        guard counts==[ft,g,a,bt,pt] else{throw Invalid.identity}
        let foundation=try Self.geometry(&f,ft,upward:false)
        var boxes=[V15UrbanBox](),air=[V15UrbanAirBox]()
        for _ in 0..<g{
            let b=try f.box()
            guard b.intersects(id),boxes.last.map({$0.id<b.id}) != false,
                  knownGround[b.id].map({$0==b}) != false else{throw Invalid.obstacle}
            boxes.append(b)
        }
        for _ in 0..<a{
            let b=try f.box(),y=try f.float(),Y=try f.float()
            let q=V15UrbanAirBox(box:b,minY:y,maxY:Y)
            guard q.valid,b.intersects(id),air.last.map({$0.box.id<b.id}) != false,
                  knownAir[b.id].map({$0==q}) != false else{throw Invalid.obstacle}
            air.append(q)
        }
        let byID=Dictionary(uniqueKeysWithValues:air.map{($0.box.id,$0.box)})
        guard f.offset==raw.count,boxes.allSatisfy({byID[$0.id]==$0}) else{throw Invalid.obstacle}
        let ctx=try verified("Context",xf,xb,xd)
        guard ctx.prefix(8)==Data("NYCCTX01".utf8) else{throw Invalid.identity}
        var c=Cursor(data:ctx,offset:8)
        try Self.sameCell(&c,id)
        guard Int(try c.word())==ct else{throw Invalid.identity}
        let context=try Self.geometry(&c,ct,upward:true)
        guard c.offset==ctx.count else{throw Invalid.extent}
        for b in boxes{knownGround[b.id]=b}
        for b in air{knownAir[b.box.id]=b}
        return Layers(contact:native,context:context,foundation:foundation,boxes:boxes,air:air)
    }
    /// No partial publication or implicit quality reduction when a halo is held.
    func loadModeledHalo(_ center:V8CellID)throws->[V15CompleteUrbanCell]?{
        guard modeledHaloReady(center) else{return nil}
        var cells=[V15CompleteUrbanCell]()
        for z in (center.z-1)...(center.z+1){for x in (center.x-1)...(center.x+1){
            guard let cell=try load(.init(x:x,z:z)) else{throw Invalid.identity}
            cells.append(cell)
        }}
        let charge=cells.reduce(0){$0+$1.residentModelBytes}
        let scratch=cells.map{$0.requestModelBytes-$0.residentModelBytes}.max() ?? 0
        guard charge+scratch<=residentBudgetBytes,cells.allSatisfy({$0.requestModelBytes<=requestBudgetBytes}) else{throw Invalid.budget}
        return cells
    }
}
