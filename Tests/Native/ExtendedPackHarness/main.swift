import Foundation
let root=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
for kind in [V8PackKind.scenery,.boroughs,.terrain] {
    let pack=try V8LinePack(directory:root,kind:kind)
    let json=try JSONSerialization.jsonObject(with:Data(contentsOf:root.appendingPathComponent(kind.stem+".index.json"))) as! [String:Any]
    let cells=json["chunks"] as! [[String:Any]]
    precondition(!cells.isEmpty)
    var count=0
    for c in cells.prefix(32) {
        let id=V8CellID(x:Int32(c["x"] as! Int),z:Int32(c["z"] as! Int))
        let chunk=try pack.read(id)
        precondition(chunk.bytes==pack.decodedBytes(id) && chunk.vertices.count==(c["count"] as! Int)*kind.vectorsPerRecord)
        count += chunk.vertices.count/kind.vectorsPerRecord
    }
    print("\(kind.stem): decoded \(count) records from sampled cells PASS")
}
