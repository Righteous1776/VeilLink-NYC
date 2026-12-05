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
    precondition(chunk.vertices.count==(c["count"] as! Int)*3 && chunk.bytes==pack.decodedBytes(id))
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
