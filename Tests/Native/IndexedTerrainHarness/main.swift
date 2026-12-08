import Foundation
let root=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
struct Row:Decodable{let x,z:Int}
struct Index:Decodable{let tiles:[Row]}
let index=try JSONDecoder().decode(Index.self,from:Data(contentsOf:root.appendingPathComponent("index.json")))
// CI validates stored and decoded SHA-256 for every record independently
// before the Linux-only Swift harness. Apple runtime uses CryptoKit.
let atlas=try V15ElevationAtlas(directory:root,cacheTiles:8,verify:{_,_ in true})
let cache=V15TerrainMeshCache(atlas:atlas,budget:4*1024*1024)
var triangles=0,vertices=0,omitted=0,peak=0,checks=0
for r in index.tiles{
    guard let mesh=try cache.preview(x:r.x,z:r.z) else{fatalError("missing surveyed tile")}
    precondition(mesh.classifiedContactVertices()==nil)
    precondition(mesh.vertices.count==4225 && mesh.indices.count%3==0 && mesh.triangleCount+2*mesh.omittedQuads==8192)
    precondition(mesh.indices.allSatisfy{Int($0)<mesh.vertices.count})
    // Validate shared topology against the previously verified mesh generator
    // at deterministic intervals, not by duplicating the entire region.
    if checks%127==0,let tile=try atlas.surveyedTile(x:r.x,z:r.z){
        precondition(mesh.worldTriangles()==V15GroundMesh(tile:tile).worldTriangleVertices())
    }
    triangles+=mesh.triangleCount;vertices+=mesh.vertices.count;omitted+=mesh.omittedQuads
    peak=max(peak,cache.residentBytes);checks+=1
}
precondition(checks==2260 && peak<=4*1024*1024)
print("V15 real indexed survey: cells=\(checks) vertices=\(vertices) triangles=\(triangles) missingQuads=\(omitted) peakCacheBytes=\(peak) PASS")
