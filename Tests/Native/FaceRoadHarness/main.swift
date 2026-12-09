import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

let args=CommandLine.arguments
guard args.count==5 else{fatalError("complete root, compact root and both immutable manifest digests")}
let complete=URL(fileURLWithPath:args[1],isDirectory:true).standardizedFileURL
let root=URL(fileURLWithPath:args[2],isDirectory:true).standardizedFileURL
let expectedComplete=args[3],expectedCompact=args[4]
let fm=FileManager.default
let tmp=fm.temporaryDirectory.appendingPathComponent("nyc-face-"+UUID().uuidString,isDirectory:true)
try fm.createDirectory(at:tmp,withIntermediateDirectories:true)
defer{try? fm.removeItem(at:tmp)}
#if canImport(CryptoKit)
let verify:((Data,String)->Bool)?=nil
#else
let input=tmp.appendingPathComponent("sha256")
let verify:((Data,String)->Bool)?={data,digest in
    do{
        try data.write(to:input)
        let p=Process(),pipe=Pipe()
        p.executableURL=URL(fileURLWithPath:"/usr/bin/sha256sum")
        p.arguments=[input.path];p.standardOutput=pipe
        try p.run()
        let bytes=pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus==0 &&
            String(decoding:bytes,as:UTF8.self).split(separator:" ").first.map(String.init)==digest
    }catch{return false}
}
#endif
let face=try V15FaceRoadPack(root:root,complete:complete,expectedComplete:expectedComplete,
                           expectedCompact:expectedCompact,verify:verify)
let directory=complete.appendingPathComponent("Roads",isDirectory:true)
let indexed=try V15IndexedRoadPack(directory:directory,parentManifest:directory.appendingPathComponent("curve-roads.json"),
                                  completeCells:true,verify:verify)
let manifest=try JSONSerialization.jsonObject(with:Data(contentsOf:root.appendingPathComponent("face-roads.json"))) as! [String:Any]
let rows=manifest["cells"] as! [[String:Any]]
var cells=0,triangles=0,pages=0,vertices=0,bytes=0,originalBytes=0,contact=0
var fixture:(V8CellID,String)?
for row in rows{
    let id=V8CellID(x:Int32(row["x"] as! Int),z:Int32(row["z"] as! Int))
    if row["status"] as? String=="review"{
        let result=try face.visit(id){_ in fatalError("held face resource delivered")}
        precondition(result==nil);continue
    }
    let old=try indexed.load(id)!
    var local=0
    let receipt=try face.visit(id){p in
        precondition(old.pages.indices.contains(local))
        let original=old.pages[local]
        let expanded=p.expand(),before=original.expand()
        precondition(expanded.positions==before.positions && expanded.attributes==before.attributes)
        precondition(p.materials==original.materials && p.triangles==original.triangles)
        precondition(p.bytes<=original.bytes)
        originalBytes+=original.bytes
        local+=1
    }
    guard let r=receipt else{fatalError("admitted face receipt missing")}
    precondition(r.id==id && r.pageCount==local && r.pageCount==old.pages.count)
    precondition(r.triangles==old.triangles && r.contactTriangles==old.contactTriangles)
    precondition(r.sourceRoadRevision==row["sourceRoadGeometrySHA256"] as! String)
    precondition(r.sourceContactRevision==row["sourceContactSHA256"] as! String)
    let native=try Data(contentsOf:complete.appendingPathComponent("Contact/\(id.x)_\(id.z).tri"))
    precondition(native==old.contact && native.count==r.contactTriangles*36)
    cells+=1;pages+=r.pageCount;triangles+=r.triangles;vertices+=r.vertices
    bytes+=r.renderBytes;contact+=r.contactTriangles
    if fixture==nil{
        let list=row["pages"] as! [[String:Any]]
        fixture=(id,list[0]["file"] as! String)
    }
}
precondition(cells==face.cellCount && cells==81 && pages==359 && triangles==5146427)
precondition(vertices==2772831 && vertices==face.vertexCount && contact==3250896)
precondition(bytes==face.renderBytes && bytes==137799452 && originalBytes==400004744)
print("V15 face all 81 source cells decoded; entering negative fixtures")
guard let (id,file)=fixture else{fatalError("missing negative fixture")}
enum Stop:Error{case callback}
var visits=0
do{
    _=try face.visit(id){_ in visits+=1;throw Stop.callback}
    fatalError("callback failure returned receipt")
}catch Stop.callback{precondition(visits==1)}
do{
    _=try V15FaceRoadPack(root:root,complete:complete,expectedComplete:expectedComplete,
                          expectedCompact:String(repeating:"0",count:64),verify:verify)
    fatalError("wrong compact manifest admitted")
}catch V15FaceRoadPack.Invalid.digest{}
let damaged=tmp.appendingPathComponent("damaged",isDirectory:true)
try fm.createDirectory(at:damaged,withIntermediateDirectories:true)
for f in try fm.contentsOfDirectory(atPath:root.path){
    let dst=damaged.appendingPathComponent(f),src=root.appendingPathComponent(f)
    if f==file{
        var data=try Data(contentsOf:src)
        data[data.count-1]^=1
        try data.write(to:dst)
    }else{try fm.linkItem(at:src,to:dst)}
}
let corrupt=try V15FaceRoadPack(root:damaged,complete:complete,expectedComplete:expectedComplete,
                              expectedCompact:expectedCompact,verify:verify)
visits=0
do{
    _=try corrupt.visit(id){_ in visits+=1}
    fatalError("altered compact page admitted")
}catch V15FaceRoadPack.Invalid.digest{precondition(visits==0)}
print("V15 face Swift cells=\(cells) pages=\(pages) triangles=\(triangles) vertices=\(vertices) contacts=\(contact) originalRenderBytes=\(originalBytes) compactRenderBytes=\(bytes) exact page and native parity, corrupted page and callback rejection PASS")
