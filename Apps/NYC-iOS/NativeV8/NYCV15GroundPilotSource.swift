import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// Bundle-local diagnostic source; no remote URLs, player checkpoint or
/// fallback to legacy coordinates. The verified pack owns all resource IO.
final class V15GroundPilotSource {
    enum Invalid:Error{case manifest,resource,cell}
    private struct Manifest:Decodable{
        let schema,status,sourceStaticSHA256,sourceLatticeSHA256:String
        let minCell,maxCell,cells,triangles:Int
        let minMovement,maxMovement:Double
        let groundIndexSHA256,materialsSHA256,elevationIndexSHA256,elevationBinarySHA256:String
    }
    struct Cell {
        enum Payload{
            case survey(V15PreparedGround,V15IndexedTerrain)
            case urban(V15UrbanPilotCell)
        }
        let id:V8CellID
        let payload:Payload
        var background:V15IndexedTerrain?{
            if case .survey(_,let b)=payload{return b};return nil
        }
        var urban:V15UrbanPilotCell?{
            if case .urban(let c)=payload{return c};return nil
        }
        var visual:[SIMD4<Float>]{
            switch payload{
            case .survey(let g,_):return g.render.vertices
            case .urban(let c):return c.visual
            }
        }
        var contact:[SIMD3<Float>]{
            switch payload{
            case .survey(let g,_):return g.contactVertices
            case .urban(let c):return c.contact
            }
        }
        var buildingTriangles:Int{urban?.buildingTriangles ?? 0}
        var padTriangles:Int{urban?.padTriangles ?? 0}
        var spawn:SIMD2<Double>?{urban?.spawn}
        // Include decoded payload, upload, native triangle copies and
        // conservative native spatial membership allowance. Not RSS.
        var chargedBytes:Int{
            switch payload{
            case .survey(let ground,let background):
                return ground.residentBytes + ground.render.bytes + background.bytes * 2 + ground.contactTriangles * (36 + 16)
            case .urban(let c):return c.chargedBytes
            }
        }
    }
    let region:V15PilotRegion
    let triangleCount:Int
    private let pack:V15AlignedGroundPack
    private let atlas:V15ElevationAtlas
    private let materials:[V11MaterialDescriptor]
    private let urban:V15UrbanPilotPack?
    private static func hash(_ data:Data,_ expected:String)->Bool{
        #if canImport(CryptoKit)
        return SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()==expected
        #else
        return false
        #endif
    }
    private static func checked(_ url:URL,maximum:Int,digest:String?,verify:(Data,String)->Bool)throws->Data{
        guard let n=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize,n>0,n<=maximum else{throw Invalid.resource}
        let data=try Data(contentsOf:url)
        guard data.count==n,digest.map({verify(data,$0)}) != false else{throw Invalid.resource}
        return data
    }
    init(root:URL,urban:Bool=false,verify:((Data,String)->Bool)?=nil)throws{
        let check=verify ?? Self.hash
        let manifestBytes=try Self.checked(root.appendingPathComponent("pilot.json"),maximum:4096,digest:nil,verify:check)
        let manifest=try JSONDecoder().decode(Manifest.self,from:manifestBytes)
        guard manifest.schema=="nyc-v15-ground-pilot.v1",manifest.status=="diagnostic-only",
              manifest.sourceStaticSHA256=="9e250ad9df8f09d21c7c22cbdb5fc83332cd85ff83a4140b9b8491c34c2218b6",
              manifest.sourceLatticeSHA256=="ecab5f8625b793b8dbb7d695bd2d11b3d30ff03a49ee9d4704e6357f572a6386",
              let region=V15PilotRegion(minCell:manifest.minCell,maxCell:manifest.maxCell,minMovement:manifest.minMovement,maxMovement:manifest.maxMovement),
              manifest.cells==region.cellCount,(1...(region.cellCount*131072)).contains(manifest.triangles) else{throw Invalid.manifest}
        let ground=root.appendingPathComponent("Ground",isDirectory:true)
        let elevation=root.appendingPathComponent("Elevation",isDirectory:true)
        _=try Self.checked(ground.appendingPathComponent("alignment-index.json"),maximum:8*1024*1024,digest:manifest.groundIndexSHA256,verify:check)
        _=try Self.checked(elevation.appendingPathComponent("index.json"),maximum:1024*1024,digest:manifest.elevationIndexSHA256,verify:check)
        _=try Self.checked(elevation.appendingPathComponent("height.bin"),maximum:2*1024*1024,digest:manifest.elevationBinarySHA256,verify:check)
        let data=try Self.checked(ground.appendingPathComponent("materials.json"),maximum:8*1024*1024,digest:manifest.materialsSHA256,verify:check)
        let table=try JSONDecoder().decode([V11MaterialDescriptor].self,from:data)
        guard !table.isEmpty,table.count<=65535,table.allSatisfy(\.valid) else{throw Invalid.resource}
        let p=try V15AlignedGroundPack(directory:ground,verify:check)
        let a=try V15ElevationAtlas(directory:elevation,cacheTiles:9,verify:check)
        guard p.tileCount==region.cellCount,a.tileCount==region.cellCount,a.spacing==1 else{throw Invalid.resource}
        let city=urban ? try V15UrbanPilotPack(root:root,groundManifest:manifestBytes,verify:check):nil
        self.region=region;triangleCount=city?.triangleCount ?? manifest.triangles;pack=p;atlas=a;materials=table;self.urban=city
    }
    func load(_ id:V8CellID)throws->Cell{
        guard region.contains(id) else{throw Invalid.cell}
        if let urban{
            let cell=try urban.load(id)
            return Cell(id:id,payload:.urban(cell))
        }
        guard let g=try pack.load(x:Int(id.x),z:Int(id.z)),
              let e=try atlas.surveyedTile(x:Int(id.x),z:Int(id.z)) else{throw Invalid.cell}
        let prepared=try V15PreparedGround(cell:g,sourceMaterials:materials)
        let background=try V15IndexedTerrain(tile:e)
        guard background.omittedQuads==0,prepared.contactTriangles>0 else{throw Invalid.cell}
        let result=Cell(id:id,payload:.survey(prepared,background))
        guard result.chargedBytes<=20*1024*1024 else{throw Invalid.cell}
        return result
    }
}
/// One serial worker, at most one pending cell in the caller's ledger.
/// Completion contains only value data, never a Metal or native world handle.
final class V15GroundPilotWorker {
    enum Reply {
        case opened(V15PilotRegion)
        case cell(V8CellID,V15GroundPilotSource.Cell)
        case failed(V8CellID?,String)
    }
    private let queue=DispatchQueue(label:"nyc.v15.survey-diagnostic.io",qos:.userInitiated)
    private let lock=NSLock()
    private var replies=[Reply]()
    private var source:V15GroundPilotSource?
    private var closed=false
    init(root:URL,urban:Bool=false){
        queue.async{[weak self] in
            guard let self else{return}
            do{
                let s=try V15GroundPilotSource(root:root,urban:urban)
                self.source=s;self.post(.opened(s.region))
            }catch{self.post(.failed(nil,String(describing:error)))}
        }
    }
    private func post(_ result:Reply){
        lock.lock();defer{lock.unlock()}
        if !closed{replies.append(result)}
    }
    func request(_ id:V8CellID){
        queue.async{[weak self] in
            guard let self else{return}
            do{
                guard let s=self.source else{throw V15GroundPilotSource.Invalid.resource}
                self.post(.cell(id,try s.load(id)))
            }catch{self.post(.failed(id,String(describing:error)))}
        }
    }
    func drain()->[Reply]{
        lock.lock();defer{lock.unlock()}
        let r=replies;replies.removeAll(keepingCapacity:true);return r
    }
    func close(){
        lock.lock();closed=true;replies.removeAll();lock.unlock()
    }
}
