import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

let args=CommandLine.arguments
guard args.count==3 else{fatalError("complete pack and expected manifest SHA256")}
let root=URL(fileURLWithPath:args[1],isDirectory:true).standardizedFileURL
let revision=args[2]
let fm=FileManager.default
let scratch=fm.temporaryDirectory.appendingPathComponent("v15-stream-"+UUID().uuidString,isDirectory:true)
try fm.createDirectory(at:scratch,withIntermediateDirectories:true)
defer{try? fm.removeItem(at:scratch)}
#if canImport(CryptoKit)
let verify:((Data,String)->Bool)?=nil
#else
let path=scratch.appendingPathComponent("input")
let verify:((Data,String)->Bool)?={data,digest in
    do{
        try data.write(to:path)
        let p=Process(),pipe=Pipe()
        p.executableURL=URL(fileURLWithPath:"/usr/bin/sha256sum")
        p.arguments=[path.path];p.standardOutput=pipe
        try p.run()
        let result=pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus==0 &&
            String(decoding:result,as:UTF8.self).split(separator:" ").first.map(String.init)==digest
    }catch{return false}
}
#endif

let manifestRaw=try Data(contentsOf:root.appendingPathComponent("complete.json"))
let manifest=try JSONSerialization.jsonObject(with:manifestRaw) as! [String:Any]
let rows=manifest["cells"] as! [[String:Any]]
let pack=try V15CompleteUrbanPack(root:root,expectedRevision:revision,verify:verify)
let directory=root.appendingPathComponent("Roads",isDirectory:true)
let indexed=try V15IndexedRoadPack(directory:directory,parentManifest:directory.appendingPathComponent("curve-roads.json"),
                                   completeCells:true,verify:verify)

var admitted=0,pages=0,triangles=0,contact=0,vertices=0,renderBytes=0
var peakPage=0,avoidedRenderBytes=0,avoidedContactBytes=0
var fixture:(V8CellID,String)?
for row in rows{
    let id=V8CellID(x:Int32(row["x"] as! Int),z:Int32(row["z"] as! Int))
    if row["status"] as? String=="review"{
        let c=try pack.loadStreaming(id){_ in fatalError("held page visited")}
        precondition(c==nil);continue
    }
    let cd=row["contactSHA256"] as! String
    var pageCount=0,faceCount=0,vertexCount=0,byteCount=0,localPeak=0
    var expectedContact=Data()
    let c=try pack.loadStreaming(id){p in
        precondition(p.positions.count==p.vertices*16 && p.attributes.count==p.vertices*12)
        precondition(p.indices.count==p.triangles*6 && p.materials.count==p.triangles*2)
        pageCount+=1;faceCount+=p.triangles;vertexCount+=p.vertices;byteCount+=p.bytes
        localPeak=max(localPeak,p.bytes)
        // Verify independent test-only derivation from the visitor's exact
        // visual indices. The production streaming path only hashes it.
        for t in 0..<p.triangles{
            let m=Int(UInt16(p.materials[t*2])|UInt16(p.materials[t*2+1])<<8)
            if indexed.materialTable[m].family=="curb"{continue}
            for j in 0..<3{
                let i=(t*3+j)*2
                let k=Int(UInt16(p.indices[i])|UInt16(p.indices[i+1])<<8)*16
                for (axis,offset) in [(0,Float(id.x)*64),(4,0),(8,Float(id.z)*64)]{
                    let at=k+axis
                    let bits=UInt32(p.positions[at]) | (UInt32(p.positions[at+1])<<8) |
                        (UInt32(p.positions[at+2])<<16) | (UInt32(p.positions[at+3])<<24)
                    let coordinate=Float(bitPattern:bits)
                    var value=(axis==4 ? coordinate:coordinate+offset).bitPattern.littleEndian
                    withUnsafeBytes(of:&value){expectedContact.append(contentsOf:$0)}
                }
            }
        }
    }
    guard let c else{fatalError("admitted stream missing")}
    precondition(c.road.triangles==faceCount && c.road.vertices==vertexCount)
    precondition(c.road.pageCount==pageCount && c.road.renderBytes==byteCount)
    precondition(c.contact==expectedContact && c.contact.count==c.road.contactTriangles*36)
    precondition(c.context.count==c.contextTriangles*48 && c.foundation.count==c.foundationTriangles*48)
    precondition(c.road.contactTriangles==row["contactTriangles"] as! Int)
    precondition(c.road.revision=="v15-indexed:"+(row["roadGeometrySHA256"] as! String))
    precondition(c.terrainRevision==row["terrainSHA256"] as! String)
    precondition(c.buildingTriangles+c.padTriangles==c.foundationTriangles)
    if let spec=pack.runtimeSpec(id){
        precondition(spec.terrainRevision==c.terrainRevision)
        precondition(spec.requestLimit==c.requestModelBytes && spec.residentLimit==c.residentModelBytes)
        precondition(spec.requestLimit<=pack.requestBudgetBytes)
    }else{
        precondition(c.requestModelBytes>pack.requestBudgetBytes)
    }
    admitted+=1;pages+=pageCount;triangles+=faceCount;vertices+=vertexCount
    contact+=c.road.contactTriangles;renderBytes+=byteCount
    peakPage=max(peakPage,localPeak)
    avoidedRenderBytes+=byteCount-localPeak
    avoidedContactBytes+=c.contact.count
    if fixture==nil{fixture=(id,cd)}
}
precondition(admitted==81 && pages==359 && triangles==5146427 && contact==3250896)
precondition(avoidedRenderBytes>0 && avoidedContactBytes==117032256)
guard let (id,digest)=fixture else{fatalError("no negative fixture")}
let repeated=try indexed.visitValidatedPages(id,expectedContactSHA256:digest){_ in}
precondition(repeated?.pageCount ?? 0>0)
var calls=0
do{
    _=try indexed.visitValidatedPages(id,expectedContactSHA256:String(repeating:"0",count:64)){_ in calls+=1}
    fatalError("wrong contact digest returned a final receipt")
}catch V15IndexedRoadPack.Invalid.contact{
    precondition(calls==repeated!.pageCount)
}
enum Stop:Error{case requested}
calls=0
do{
    _=try pack.loadStreaming(id){_ in calls+=1;throw Stop.requested}
    fatalError("callback rejection ignored")
}catch Stop.requested{precondition(calls==1)}
let c=try pack.loadStreaming(id){_ in}
precondition(c?.road==repeated)
do{
    _=try V15CompleteUrbanPack(root:root,expectedRevision:String(repeating:"0",count:64),verify:verify)
    fatalError("wrong complete revision admitted")
}catch V15CompleteUrbanPack.Invalid.digest{}
print("V15 page streaming cells=\(admitted) pages=\(pages) triangles=\(triangles) vertices=\(vertices) contacts=\(contact) renderBytes=\(renderBytes) maxPagePayload=\(peakPage) avoidedAggregateCellRenderRetentionBytes=\(avoidedRenderBytes) aggregateContactConstructionBytes=\(avoidedContactBytes) exact visual/native bytes, callback and revision rejection PASS")
