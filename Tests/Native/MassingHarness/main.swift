import Foundation
let root = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
let pack = try V8LinePack(directory:root,kind:.massing)
let json = try JSONSerialization.jsonObject(with:Data(contentsOf:root.appendingPathComponent("world-massing.index.json"))) as! [String:Any]
let chunks = json["chunks"] as! [[String:Any]]
let counts = json["counts"] as! [String:Int]
precondition(counts["building",default:0] > 1000 && counts["road",default:0] > 1000)
let near = chunks.filter{abs($0["x"] as! Int)<=2 && abs($0["z"] as! Int)<=2}
precondition(!near.isEmpty)
var unique = [UInt32:[SIMD4<Float>]]()
var total = 0
for c in near {
    let id = V8CellID(x:Int32(c["x"] as! Int),z:Int32(c["z"] as! Int))
    let data = try pack.read(id)
    precondition(data.vertices.count == (c["count"] as! Int)*3)
    precondition(pack.decodedBytes(id) == data.bytes)
    for i in stride(from:0,to:data.vertices.count,by:3) {
        let v = Array(data.vertices[i..<i+3])
        let key = UInt32(v[2].x); total += 1
        if let old = unique[key] { precondition(old == v) } else { unique[key] = v }
    }
}
precondition(total > unique.count && unique.values.contains{$0[0].w < 6 && $0[1].y > 10})
let store = V8LineStore(directory:root,budget:24*1024*1024,kind:.massing)
let demands = near.map{V8LineStore.Demand(id:V8CellID(x:Int32($0["x"] as! Int),z:Int32($0["z"] as! Int)),priority:1)}
var snap = store.reconcile(demands,trim:false)
for _ in 0..<500 where snap.resident != demands.count {
    Thread.sleep(forTimeInterval:0.01); snap = store.reconcile(demands,trim:false)
}
precondition(snap.error == nil && snap.resident == demands.count && snap.bytes <= 24*1024*1024)
snap = store.reconcile([],trim:false)
precondition(snap.resident == 0 && snap.bytes == 0)
print("Original Midtown massing: \(unique.count) unique instances, \(total) spatial memberships; async residency PASS")
