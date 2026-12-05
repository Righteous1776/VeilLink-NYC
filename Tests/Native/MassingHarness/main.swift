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

let nearActive=[V8LineStore.Demand(id:V8CellID(x:0,z:0),priority:1)]
let expanded=V9VisualCoverage.demands(near:nearActive,x:0,z:0,radius:9,pressure:0)
precondition(expanded.count==361 && expanded.filter{$0.priority==1}.count==1)
precondition(expanded.first?.id==V8CellID(x:0,z:0))
precondition(V9VisualCoverage.demands(near:nearActive,x:0,z:0,radius:9,pressure:1).count==121)
precondition(V9VisualCoverage.demands(near:nearActive,x:0,z:0,radius:9,pressure:2).count==1)
let negative=V9VisualCoverage.demands(near:[],x:-0.1,z:-64.1,radius:7,pressure:0)
precondition(negative.first?.id==V8CellID(x:-1,z:-2))
let upgrade=V9VisualCoverage.demands(near:nearActive+[.init(id:V8CellID(x:3,z:0),priority:3)],x:0,z:0,radius:9,pressure:0)
precondition(upgrade.count==361 && upgrade.first{$0.id==V8CellID(x:3,z:0)}?.priority==2)
var far=store.reconcile(expanded,trim:false)
for _ in 0..<1500 where far.resident != expanded.count {
    Thread.sleep(forTimeInterval:0.01);far=store.reconcile(expanded,trim:false)
}
precondition(far.error==nil && far.activeReady && far.pending==0 && far.resident==expanded.count)
var farIDs=Set<UInt32>()
for c in far.chunks {for i in stride(from:0,to:c.vertices.count,by:3){farIDs.insert(UInt32(c.vertices[i+2].x))}}
precondition(farIDs.count>unique.count*2 && far.bytes<=24*1024*1024)
print("V9 visual coverage: \(farIDs.count) unique instances across \(far.chunks.count) visual cells, compared with \(unique.count) near instances PASS")
