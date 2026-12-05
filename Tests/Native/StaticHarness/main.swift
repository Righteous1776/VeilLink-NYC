import Foundation
let root=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
let pack=try V8LinePack(directory:root,kind:.staticMesh)
let json=try JSONSerialization.jsonObject(with:Data(contentsOf:root.appendingPathComponent("world-static.index.json"))) as! [String:Any]
let counts=json["counts"] as! [String:Int], chunks=json["chunks"] as! [[String:Any]]
precondition(counts["landmark",default:0]>1000 && counts["ground",default:0]>1000)
let near=chunks.filter{abs($0["x"] as! Int)<=2 && abs($0["z"] as! Int)<=2}
precondition(!near.isEmpty)
var total=0
for c in near {
    let id=V8CellID(x:Int32(c["x"] as! Int),z:Int32(c["z"] as! Int))
    let chunk=try pack.read(id)
    precondition(chunk.vertices.count==(c["count"] as! Int)*3 && chunk.residentBytes==pack.decodedBytes(id))
    precondition(chunk.materialIDs.count==chunk.vertices.count/3)
    precondition(chunk.attributes.count==chunk.vertices.count*12)
    for j in chunk.materialIDs.indices {
        precondition(chunk.material(forTriangle:j)?.legacyRGB==UInt32(chunk.vertices[j*3].w))
    }
    total += chunk.vertices.count/3
}
precondition(total>100)
let store=V8LineStore(directory:root,budget:32*1024*1024,kind:.staticMesh)
let demands=near.map{V8LineStore.Demand(id:V8CellID(x:Int32($0["x"] as! Int),z:Int32($0["z"] as! Int)),priority:1)}
var snap=store.reconcile(demands,trim:false)
for _ in 0..<500 where snap.resident != demands.count {
    Thread.sleep(forTimeInterval:0.01);snap=store.reconcile(demands,trim:false)
}
precondition(snap.error==nil && snap.resident==demands.count && snap.bytes<=32*1024*1024)
snap=store.reconcile([],trim:false)
precondition(snap.bytes==0 && snap.resident==0)
print("V8 static geometry: \(total) Midtown triangles; validated reads and async eviction PASS")

// The new reader supports legacy packs, but rejects declared/corrupt sidecars.
let tmp=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at:tmp,withIntermediateDirectories:true)
defer{try? FileManager.default.removeItem(at:tmp)}
let stem="world-static"
for suffix in [".index.json",".bin",".materials.bin",".attributes.bin"]{
    try FileManager.default.copyItem(at:root.appendingPathComponent(stem+suffix),to:tmp.appendingPathComponent(stem+suffix))
}
let corruptURL=tmp.appendingPathComponent(stem+".materials.bin")
let fh=try FileHandle(forUpdating:corruptURL)
let first=try fh.read(upToCount:1)!.first!
try fh.seek(toOffset:0);try fh.write(contentsOf:Data([first ^ 0xff]));try fh.close()
let corrupted=try V8LinePack(directory:tmp,kind:.staticMesh)
let c0=chunks[0],id0=V8CellID(x:Int32(c0["x"] as! Int),z:Int32(c0["z"] as! Int))
do{_ = try corrupted.read(id0);fatalError("corrupt material cell accepted")}catch is V8PackError{}
let attributeURL=tmp.appendingPathComponent(stem+".attributes.bin")
try FileManager.default.removeItem(at:corruptURL)
try FileManager.default.copyItem(at:root.appendingPathComponent(stem+".materials.bin"),to:corruptURL)
let ah=try FileHandle(forUpdating:attributeURL)
let firstAttribute=try ah.read(upToCount:1)!.first!
try ah.seek(toOffset:0);try ah.write(contentsOf:Data([firstAttribute ^ 0xff]));try ah.close()
let brokenAttributes=try V8LinePack(directory:tmp,kind:.staticMesh)
do{_ = try brokenAttributes.read(id0);fatalError("corrupt vertex attributes accepted")}catch is V8PackError{}
try FileManager.default.removeItem(at:attributeURL)
var legacy=json;legacy.removeValue(forKey:"materialProtocol");legacy.removeValue(forKey:"attributeProtocol")
legacy["chunks"]=chunks.map{c -> [String:Any] in var copy=c;copy.removeValue(forKey:"materialSHA256");copy.removeValue(forKey:"attributeSHA256");return copy}
try FileManager.default.removeItem(at:corruptURL)
try JSONSerialization.data(withJSONObject:legacy).write(to:tmp.appendingPathComponent(stem+".index.json"))
let old=try V8LinePack(directory:tmp,kind:.staticMesh)
let oldChunk=try old.read(id0)
precondition(oldChunk.materialIDs.isEmpty && oldChunk.attributes.isEmpty && oldChunk.bytes==old.decodedBytes(id0))
print("V11 material binding, corruption rejection and v1 compatibility PASS")
