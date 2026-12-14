import Foundation

func require(_ value:@autoclosure ()->Bool,_ label:String){
    precondition(value(),label)
}
func bytes(key:V15RegionalTerrainPack.Key,vertices:[SIMD3<Float>],indices:[UInt32])->Data{
    var data=Data("NYCADP01".utf8)
    func word(_ x:UInt32){
        var le=x.littleEndian
        withUnsafeBytes(of:&le){data.append(contentsOf:$0)}
    }
    word(UInt32(bitPattern:Int32(key.x)));word(UInt32(bitPattern:Int32(key.z)))
    word(UInt32(vertices.count));word(UInt32(indices.count/3))
    for p in vertices{word(p.x.bitPattern);word(p.y.bitPattern);word(p.z.bitPattern)}
    for i in indices{word(i)}
    return data
}
let hash=String(repeating:"a",count:64)
let key=V15RegionalTerrainPack.Key(x:-1,z:0)
let vertices:[SIMD3<Float>]=[.init(0,20,0),.init(1,20.1,0),.init(0,20.2,1),.init(1,20.3,1)]
let indices:[UInt32]=[0,3,1,0,2,3]
let raw=bytes(key:key,vertices:vertices,indices:indices)
let cell=try V15RegionalTerrainPack.decode(raw,key:key,vertices:4,triangles:2,inherited:false,sourceTileSHA256:hash)
require(cell.vertices==vertices && cell.indices==indices && cell.triangleCount==2,"original geometry")
require(cell.residentBytes==88,"decoded storage")
func reject(_ data:Data,_ key:V15RegionalTerrainPack.Key=key){
    do{
        _=try V15RegionalTerrainPack.decode(data,key:key,vertices:4,triangles:2,inherited:false,sourceTileSHA256:hash)
        fatalError("invalid geometry accepted")
    }catch{}
}
reject(Data(raw.dropLast()))
reject(raw,.init(x:0,z:0))
reject(bytes(key:key,vertices:vertices,indices:[0,1,3,0,2,3]))
reject(bytes(key:key,vertices:vertices,indices:[0,3,100,0,2,3]))
reject(bytes(key:key,vertices:vertices,indices:[0,3,1,0,3,1]))
var bad=vertices;bad[1].y = .nan
reject(bytes(key:key,vertices:bad,indices:indices))
bad=vertices;bad[1].x=65
reject(bytes(key:key,vertices:bad,indices:indices))
print("Regional native terrain decoder: exact float32, signed coordinates and invalid geometry rejection PASS")

// A fixture covers the real 2304-cell inventory shape while using only
// small test meshes. Neither fixture digests nor geometry grant authority.
let tmp=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at:tmp,withIntermediateDirectories:true)
defer{try? FileManager.default.removeItem(at:tmp)}
let ver=String(repeating:"b",count:64)
var data=Data(),rows=[[String:Any]](),absent=[[Int]]()
var included=[V15RegionalTerrainPack.Key]()
for x in -24..<24{for z in -24..<24{
    let k=V15RegionalTerrainPack.Key(x:x,z:z)
    if (-5...5).contains(x) && (-5...4).contains(z){
        let payload=bytes(key:k,vertices:vertices,indices:indices)
        rows.append(["x":x,"z":z,"status":"inherited","offset":data.count,"bytes":payload.count,
                     "vertices":4,"triangles":2,"sourceQuads":4096,"sha256":hash,
                     "sourceTileSHA256":hash,"maximumInheritedDisplacement":0])
        data.append(payload);included.append(k)
    }else{absent.append([x,z])}
}}
let summary=["triangles":220,"vertices":440,"inherited":110]
let manifest:[String:Any]=["schema":"nyc-v15-regional-terrain-mesh.v1","status":"terrain-candidate-not-active",
    "verticalDatum":"NAVD88","sourceIndexSHA256":hash,"sourceParentSHA256":V15RegionalTerrainPack.parentRevision,
    "cellMeters":64,"sourceSpacingMeters":1,"requestedCells":2304,"indexedSurveyCells":110,
    "geometryCells":110,"inheritedCells":110,"byteCount":data.count,"rows":rows,"held":[],"absent":absent,
    "runtimeQualifiedCells":[],"roadQualifiedCells":[],"summary":summary]
let receipt:[String:Any]=["schema":"nyc-v15-regional-terrain-verification.v1","status":"terrain-only-verified",
    "sourceMeshSHA256":hash,"geometryCells":110,"heldCells":0,"absentCells":2194,"verifiedSeams":0,
    "maximumSourceDisplacement":0,"runtimeQualifiedCells":[],"summary":summary]
let md=try JSONSerialization.data(withJSONObject:manifest)
let vd=try JSONSerialization.data(withJSONObject:receipt)
try md.write(to:tmp.appendingPathComponent("regional-mesh.json"))
try vd.write(to:tmp.appendingPathComponent("verification.json"))
try data.write(to:tmp.appendingPathComponent("mesh.bin"))
let checker:(Data,String)->Bool={d,h in
    if d==md{return h==hash}
    if d==vd{return h==ver}
    return h==hash && d.count==raw.count && d.prefix(8)==Data("NYCADP01".utf8)
}
let pack=try V15RegionalTerrainPack(root:tmp,expectedRevision:hash,expectedVerification:ver,budget:66000,verify:checker)
require(pack.geometryCount==110 && pack.absentCount==2194,"inventory")
for k in included{
    let item=try pack.load(k)
    require(item?.key==k && item?.inherited==true,"random access")
    require(pack.residentBytes<=66000 && pack.residentCells<=3,"bounded LRU")
}
let missing=try pack.load(.init(x:23,z:23))
require(missing==nil,"missing tile")
pack.trim()
require(pack.residentCells==0 && pack.residentBytes==0,"trim")
do{
    _=try V15RegionalTerrainPack(root:tmp,expectedRevision:hash,expectedVerification:hash,verify:checker)
    fatalError("unverified receipt")
}catch V15RegionalTerrainPack.Invalid.digest{}
let tiny=try V15RegionalTerrainPack(root:tmp,expectedRevision:hash,expectedVerification:ver,budget:1000,verify:checker)
do{
    _=try tiny.load(included[0]);fatalError("oversized request")
}catch V15RegionalTerrainPack.Invalid.budget{}
print("Regional native terrain pack: 2304-cell partition, 110 random reads, bounded cache, verification pin PASS")
