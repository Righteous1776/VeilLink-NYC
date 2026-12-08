import Foundation
struct OriginalIndex:Decodable{
    struct MaterialProtocol:Decodable{let materials:[V11MaterialDescriptor]}
    let binarySHA256:String
    let materialProtocol:MaterialProtocol
}
let root=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
let original=URL(fileURLWithPath:CommandLine.arguments[2],isDirectory:true)
let source=try JSONDecoder().decode(OriginalIndex.self,from:Data(contentsOf:original.appendingPathComponent("world-static.index.json")))
precondition(source.binarySHA256=="9e250ad9df8f09d21c7c22cbdb5fc83332cd85ff83a4140b9b8491c34c2218b6")
let table=source.materialProtocol.materials
let candidateTable=try JSONDecoder().decode([V11MaterialDescriptor].self,from:Data(contentsOf:root.appendingPathComponent("materials.json")))
precondition(table==candidateTable)
let pack=try V15AlignedGroundPack(directory:root,verify:{_,_ in true})
var cells=0,visual=0,contact=0,peak=0
for x in -8...7{for z in -8...7{
    guard let cell=try pack.load(x:x,z:z) else{continue}
    let p=try V15PreparedGround(cell:cell,sourceMaterials:table,maxBytes:8*1024*1024)
    precondition(p.render.id==V8CellID(x:Int32(x),z:Int32(z)) && p.render.shadowBounds != nil)
    precondition(p.render.vertices.count==cell.worldVertices.count && p.residentBytes<=8*1024*1024)
    precondition(p.render.materialIDs.count*3==p.render.vertices.count && p.render.attributes.count==p.render.vertices.count*12)
    if cells==0{
        do{_ = try V15PreparedGround(cell:cell,sourceMaterials:table,maxBytes:1);fatalError("budget accepted")}catch V15PreparedGround.Invalid.budget{}
        do{_ = try V15PreparedGround(cell:cell,sourceMaterials:[]);fatalError("material table accepted")}catch V15PreparedGround.Invalid.material{}
    }
    cells+=1;visual+=p.render.vertices.count/3;contact+=p.contactTriangles;peak=max(peak,p.residentBytes)
}}
precondition(cells==256 && visual==9769093 && contact>0 && contact<visual)
print("V15 existing renderer ABI cells=\(cells) visualTriangles=\(visual) contactCandidates=\(contact) peakPreparedBytes=\(peak) PASS")
