import Foundation
let root=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
precondition(V8PackKind.scenery.maxSourceCount==1_500_000 && V8PackKind.terrain.maxSourceCount==1_000_000 && V8PackKind.staticMesh.maxSourceCount==1_000_000 && V8PackKind.street.maxSourceCount==2_000_000)
for kind in [V8PackKind.scenery,.boroughs,.terrain,.skyline,.street] {
    print("Opening "+kind.stem)
    let pack=try V8LinePack(directory:root,kind:kind)
    let json=try JSONSerialization.jsonObject(with:Data(contentsOf:root.appendingPathComponent(kind.stem+".index.json"))) as! [String:Any]
    let countSource=json["sourceCount"] as! Int
    precondition(countSource>0 && countSource<=kind.maxSourceCount)
    let cells=json["chunks"] as! [[String:Any]]
    precondition(!cells.isEmpty)
    if kind == .terrain {
        let bytes=try root.appendingPathComponent(kind.stem+".index.json").resourceValues(forKeys:[.fileSizeKey]).fileSize!
        precondition(bytes<=32*1024*1024)
        let catalog=json["sidecarDigests"] as! [String]
        precondition(!catalog.isEmpty && cells.allSatisfy{($0["sidecarRefs"] as? [Int])?.count==2})
        print("V11 compact terrain index: \(bytes) bytes; \(catalog.count) unique digests")
    }
    var count=0
    let grouped=Dictionary(grouping:cells){V8CellID(x:Int32($0["x"] as! Int),z:Int32($0["z"] as! Int))}
    var sampled=Set(cells.prefix(32).map{V8CellID(x:Int32($0["x"] as! Int),z:Int32($0["z"] as! Int))})
    if kind == .scenery{
        let paged=grouped.filter{$0.value.count>1}
        precondition(paged.count==3 && paged.values.allSatisfy{$0.count==2})
        sampled.formUnion(paged.keys)
    }
    precondition(pack.indexedCells.count==grouped.count)
    for id in sampled {
        let chunk=try pack.read(id)
        let expected=grouped[id]!.reduce(0){$0+($1["count"] as! Int)}
        precondition(chunk.residentBytes==pack.decodedBytes(id) && chunk.vertices.count==expected*kind.vectorsPerRecord)
        let physicalPages=grouped[id]!
        let stride=kind.vectorsPerRecord*16+(kind == .scenery || kind == .terrain ? 38:0)
        let scratch=physicalPages.map{page -> Int in
            let records=page["count"] as! Int
            return (page["bytes"] as! Int)+(kind == .scenery || kind == .terrain ? records*2:0)+(physicalPages.count>1 ? records*stride:0)
        }.max()!
        precondition(pack.readReservationBytes(id)==chunk.residentBytes+scratch)
        if kind == .scenery || kind == .terrain {
            precondition(chunk.materialIDs.count==chunk.vertices.count/3)
            precondition(chunk.attributes.count==chunk.vertices.count*12)
            precondition(chunk.material(forTriangle:0) != nil)
        } else {precondition(chunk.materialIDs.isEmpty)}
        count += chunk.vertices.count/kind.vectorsPerRecord
    }
    print("\(kind.stem): decoded \(count) records from sampled cells PASS")
}

let fine=try V8LinePack(directory:root,kind:.massing)
let coarse=try V8LinePack(directory:root,kind:.skyline)
var near=[UInt32:[SIMD4<Float>]]()
for x in -4...3 {for z in -4...3 {
    let ch=try fine.read(V8CellID(x:Int32(x),z:Int32(z)))
    for i in stride(from:0,to:ch.vertices.count,by:3) where ch.vertices[i].w<6 {
        near[UInt32(ch.vertices[i+2].x)]=Array(ch.vertices[i..<i+3])
    }
}}
var matched=Set<UInt32>()
for x in -1...0 {for z in -1...0 {
    let ch=try coarse.read(V8CellID(x:Int32(x),z:Int32(z)))
    for i in stride(from:0,to:ch.vertices.count,by:3) {
        let id=UInt32(ch.vertices[i+2].x)
        precondition(ch.vertices[i].w<6)
        if let original=near[id] {precondition(original==Array(ch.vertices[i..<i+3]));matched.insert(id)}
    }
}}
precondition(!near.isEmpty && matched.count==near.count)
precondition(V9VisualCoverage.skyline(x:0,z:0,pressure:0).count==121)
precondition(V9VisualCoverage.skyline(x:0,z:0,pressure:2).isEmpty)
print("V9 skyline exact near/far record equivalence: \(matched.count) original IDs PASS")

let street=try V8LinePack(directory:root,kind:.street)
var streetCount=0,paintCount=0
for x in -2...2 {for z in -2...2 {
    let chunk=try street.read(V8CellID(x:Int32(x),z:Int32(z)))
    for i in stride(from:0,to:chunk.vertices.count,by:3){
        streetCount+=1
        if (0..<3).allSatisfy({abs(chunk.vertices[i+$0].y-0.075)<0.0001}) {paintCount+=1}
    }
}}
precondition(streetCount>100 && paintCount>0)
print("V9 original Midtown street: \(streetCount) triangles, \(paintCount) at native paint height PASS")
