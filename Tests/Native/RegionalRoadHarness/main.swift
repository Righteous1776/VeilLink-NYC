import Foundation
func check(_ condition:@autoclosure ()->Bool,_ label:String){
    precondition(condition(),label)
}
let road=V11MaterialDescriptor(family:"road-surface",baseRGB:0x112233,legacyRGB:0x112233,
    emissiveRGB:0,roughness:1,metalness:0,opacity:1,alphaTest:0,emissiveIntensity:0,
    side:0,transparent:false,nodeColor:false,nodeEmission:false,textureReferenced:false,parameters:[:])
let curb=V11MaterialDescriptor(family:"curb",baseRGB:0x112233,legacyRGB:0x112233,
    emissiveRGB:0,roughness:1,metalness:0,opacity:1,alphaTest:0,emissiveIntensity:0,
    side:0,transparent:false,nodeColor:false,nodeEmission:false,textureReferenced:false,parameters:[:])
func words(_ values:[UInt32])->Data{
    var data=Data()
    for x in values{
        var le=x.littleEndian
        withUnsafeBytes(of:&le){data.append(contentsOf:$0)}
    }
    return data
}
func geometry(_ points:[SIMD3<Float>])->Data{
    words(points.flatMap{[$0.x.bitPattern,$0.y.bitPattern,$0.z.bitPattern,Float(0x112233).bitPattern]})
}
let a=SIMD3<Float>(0,10,0),b=SIMD3<Float>(0,10,1),c=SIMD3<Float>(1,10,0)
let g=geometry([a,b,c])
let attr=words(Array(repeating:[0xc007fc00,Float(0).bitPattern,Float(1).bitPattern],count:3).flatMap{$0})
let materials=Data([0,0])
typealias Pack=V15RegionalRoadPack
let n=try Pack.validate(geometry:g,materials:materials,attributes:attr,triangles:1,table:[road,curb])
check(n==1,"road candidate")
let k=try Pack.validate(geometry:g,materials:Data([1,0]),attributes:attr,triangles:1,table:[road,curb])
check(k==0,"curb visual only")
func rejected(_ label:String,_ body:()throws->Void){
    do{try body();fatalError("accepted "+label)}catch{}
}
rejected("invalid winding"){_=try Pack.validate(geometry:geometry([a,c,b]),materials:materials,attributes:attr,triangles:1,table:[road])}
rejected("out of bounds"){_=try Pack.validate(geometry:geometry([a,b,.init(65,10,0)]),materials:materials,attributes:attr,triangles:1,table:[road])}
rejected("nonfinite"){_=try Pack.validate(geometry:geometry([a,b,.init(1,.nan,0)]),materials:materials,attributes:attr,triangles:1,table:[road])}
rejected("non lattice"){_=try Pack.validate(geometry:geometry([a,b,.init(1.00001,10,0)]),materials:materials,attributes:attr,triangles:1,table:[road])}
rejected("unknown material"){_=try Pack.validate(geometry:g,materials:Data([2,0]),attributes:attr,triangles:1,table:[road,curb])}
rejected("truncated"){_=try Pack.validate(geometry:Data(g.dropLast()),materials:materials,attributes:attr,triangles:1,table:[road])}
let badUV=words(Array(repeating:[0x4007fc00,Float(0).bitPattern,Float(1).bitPattern],count:3).flatMap{$0})
rejected("missing UV"){_=try Pack.validate(geometry:g,materials:materials,attributes:badUV,triangles:1,table:[road])}
let digest=String(repeating:"a",count:64)
let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
defer{try? FileManager.default.removeItem(at:root)}
let target=Pack.Key(x:10,z:10)
var rows=[[String:Any]]()
var reasons=[String:Int]()
for x in 0..<24{for z in 0..<24{
    if x==target.x && z==target.z{
        rows.append(["x":x,"z":z,"status":"classified-candidate","sourceMeshSHA256":digest,
            "sourceCellSHA256":digest,"geometrySHA256":digest,"triangles":1,"contactTriangles":1,"sourceTriangles":1,
            "pages":[["page":0,"firstTriangle":0,"triangles":1,"stem":"10_10_p0",
            "geometrySHA256":digest,"materialSHA256":digest,"attributeSHA256":digest]]])
    }else{
        let reason=x<=5 && z<=4 ? "inherited-world-excluded":"terrain-unavailable"
        rows.append(["x":x,"z":z,"status":"review","reason":reason])
        reasons[reason,default:0]+=1
    }
}}
let staticMaterial:[String:Any]=["family":"road-surface","baseRGB":0x112233,"legacyRGB":0x112233,
    "emissiveRGB":0,"roughness":1,"metalness":0,"opacity":1,"alphaTest":0,"emissiveIntensity":0,
    "side":0,"transparent":false,"nodeColor":false,"nodeEmission":false,"textureReferenced":false,"parameters":[:]]
let staticIndex:[String:Any]=["schema":"nyc-native-static.v1","binarySHA256":Pack.originalStatic,
    "materialProtocol":["materials":[staticMaterial],"sha256":digest],"attributeProtocol":["sha256":digest]]
let manifest:[String:Any]=["schema":"nyc-v15-regional-classified-roads.v1","status":"candidate-not-active",
    "sector":"se","sourceTerrainSHA256":Pack.terrainPin,"sourceTerrainVerificationSHA256":Pack.terrainVerification,
    "sourceStaticSHA256":Pack.originalStatic,"sourceStaticIndexSHA256":digest,"sourceMaterialSHA256":digest,
    "sourceAttributesSHA256":digest,"cellMeters":64,"coordinateStep":8192,"triangleLimit":131072,
    "visualTriangleLimit":262144,"cells":rows,"triangles":1,"admittedCells":1,"reviewCells":575,
    "selectedSourceFragments":1,"runtimeQualifiedCells":[],"reviewReasons":reasons]
let indexURL=root.appendingPathComponent("original.json")
let idx=try JSONSerialization.data(withJSONObject:staticIndex)
let man=try JSONSerialization.data(withJSONObject:manifest)
try idx.write(to:indexURL)
try man.write(to:root.appendingPathComponent("regional-roads.json"))
try g.write(to:root.appendingPathComponent("10_10_p0.metal"))
try attr.write(to:root.appendingPathComponent("10_10_p0.uvn"))
try materials.write(to:root.appendingPathComponent("10_10_p0.mat"))
let known:Set<Data>=[idx,man,g,attr,materials]
let verifier:(Data,String)->Bool={known.contains($0)&&$1==digest}
let lookup:(Pack.Key)->String?={$0==target ? digest:nil}
let pack=try Pack(root:root,sector:.se,expectedRevision:digest,originalIndex:indexURL,
    terrainRevision:Pack.terrainPin,meshDigest:lookup,verify:verifier)
check(pack.cellCount==1 && pack.keys==[target],"sector census")
var pages=0
let receipt=try pack.stream(target,requestBudget:100000){p in
    check(p.geometry==g && p.attributes==attr && p.materials==materials,"exact payload")
    pages+=1
}
check(pages==1 && receipt?.triangles==1 && receipt?.contactCandidates==1,"complete candidate")
let absent=try pack.stream(.init(x:11,z:10),requestBudget:100000){_ in fatalError("absent page")}
check(absent==nil,"held page")
rejected("budget"){_=try pack.stream(target,requestBudget:100){_ in fatalError("unbudgeted read")}}
rejected("terrain ancestry"){_=try Pack(root:root,sector:.se,expectedRevision:digest,originalIndex:indexURL,
    terrainRevision:Pack.terrainPin,meshDigest:{_ in nil},verify:verifier)}
try Data(repeating:0,count:g.count).write(to:root.appendingPathComponent("10_10_p0.metal"))
rejected("corrupt bytes"){_=try pack.stream(target,requestBudget:100000){_ in fatalError("corrupt page")}}
print("REGIONAL_ROAD_READER PASS: 576 sector rows, pinned parent, original material ABI, exact pages, budget and tampering")
