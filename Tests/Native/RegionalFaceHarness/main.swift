import Foundation

func check(_ condition:@autoclosure ()->Bool,_ text:String){precondition(condition(),text)}
func reject(_ name:String,_ action:()throws->Void){
    do{try action();fatalError("accepted "+name)}catch{}
}
func words(_ values:[UInt32])->Data{
    var result=Data()
    for v in values{
        var le=v.littleEndian
        withUnsafeBytes(of:&le){result.append(contentsOf:$0)}
    }
    return result
}
func shorts(_ values:[UInt16])->Data{
    var result=Data()
    for v in values{
        var le=v.littleEndian
        withUnsafeBytes(of:&le){result.append(contentsOf:$0)}
    }
    return result
}
typealias Pack=V15RegionalFacePack
typealias Key=Pack.Key
let target=Key(x:23,z:23)
let hash=String(repeating:"a",count:64),faceHash=String(repeating:"b",count:64)
let proofHash=String(repeating:"c",count:64)
let points:[SIMD3<Float>]=[.init(-0.0,20,0),.init(0,21,1),.init(1,21,1),.init(1,20,0)]
let color:Float=123
let normal:UInt32=0xc007fc00
let v=words(points.flatMap{[$0.x.bitPattern,$0.y.bitPattern,$0.z.bitPattern,$0.x.bitPattern,$0.z.bitPattern]})
let indices=shorts([0,1,2,0,2,3])
let faces=words([color.bitPattern,normal,color.bitPattern,normal])
let ids=shorts([0,0])
func makePage(key:Key=target,index:Int=0,vertexData:Data=v,indexData:Data=indices)->Data{
    var raw=Data("NYCFC001".utf8)
    raw.append(words([UInt32(bitPattern:Int32(key.x)),UInt32(bitPattern:Int32(key.z)),
                      UInt32(index),2,4,0]))
    raw.append(vertexData);raw.append(indexData);raw.append(faces);raw.append(ids)
    return raw
}
let raw=makePage()
let page=try Pack.decode(raw,key:target,index:0,triangles:2,vertices:4)
let expanded=page.expand()
let order=[0,1,2,0,2,3]
let expectedGeometry=words(order.flatMap{[points[$0].x.bitPattern,points[$0].y.bitPattern,
                                      points[$0].z.bitPattern,color.bitPattern]})
let expectedAttributes=words(order.flatMap{[normal,points[$0].x.bitPattern,points[$0].z.bitPattern]})
check(expanded.positions==expectedGeometry && expanded.attributes==expectedAttributes,"exact signed-zero roundtrip")
check(page.indices==indices && page.materials==ids && page.vertexCount==4,"page identity")
for x in -24..<24{
    for z in -24..<24{
        let key=Key(x:x,z:z)
        let p=try Pack.decode(makePage(key:key),key:key,index:0,triangles:2,vertices:4)
        check(p.expand().positions==expectedGeometry,"all regional coordinates")
    }
}
reject("truncation"){_=try Pack.decode(Data(raw.dropLast()),key:target,index:0,triangles:2,vertices:4)}
reject("identity"){_=try Pack.decode(raw,key:.init(x:22,z:23),index:0,triangles:2,vertices:4)}
reject("page sequence"){_=try Pack.decode(raw,key:target,index:1,triangles:2,vertices:4)}
reject("index range"){_=try Pack.decode(makePage(indexData:shorts([0,1,4,0,2,3])),key:target,index:0,triangles:2,vertices:4)}
reject("unreferenced vertex"){_=try Pack.decode(makePage(indexData:shorts([0,1,2,0,2,1])),key:target,index:0,triangles:2,vertices:4)}
var duplicate=v;duplicate.replaceSubrange(20..<40,with:v.prefix(20))
reject("duplicate"){_=try Pack.decode(makePage(vertexData:duplicate),key:target,index:0,triangles:2,vertices:4)}
var invalid=v;invalid.replaceSubrange(4..<8,with:words([Float.nan.bitPattern]))
reject("NaN"){_=try Pack.decode(makePage(vertexData:invalid),key:target,index:0,triangles:2,vertices:4)}
let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
defer{try? FileManager.default.removeItem(at:folder)}
let mat:[String:Any]=["family":"road-surface","baseRGB":123,"legacyRGB":123,"emissiveRGB":0,
    "roughness":1,"metalness":0,"opacity":1,"alphaTest":0,"emissiveIntensity":0,
    "side":0,"transparent":false,"nodeColor":false,"nodeEmission":false,"textureReferenced":false,"parameters":[:]]
let matData=try JSONSerialization.data(withJSONObject:[mat])
let original:[String:Any]=["schema":"nyc-native-static.v1","binarySHA256":V15RegionalRoadPack.originalStatic,
    "materialProtocol":["materials":[mat],"sha256":hash],"attributeProtocol":["sha256":hash]]
let originalData=try JSONSerialization.data(withJSONObject:original)
let indexURL=folder.appendingPathComponent("original.json")
try originalData.write(to:indexURL)
var roadRows=[[String:Any]](),faceRows=[[String:Any]](),reasons=[String:Int]()
for x in 0..<24{for z in 0..<24{
    if x==23 && z==23{
        roadRows.append(["x":x,"z":z,"status":"classified-candidate","sourceMeshSHA256":hash,
            "sourceCellSHA256":hash,"geometrySHA256":hash,"triangles":2,"contactTriangles":2,"sourceTriangles":2,
            "pages":[["page":0,"firstTriangle":0,"triangles":2,"stem":"23_23_p0",
                      "geometrySHA256":hash,"materialSHA256":hash,"attributeSHA256":hash]]])
        faceRows.append(["x":x,"z":z,"status":"classified-candidate","sourceMeshSHA256":hash,
            "sourceCellSHA256":hash,"sourceWorldGeometrySHA256":hash,
            "triangles":2,"contactCandidates":2,"vertices":4,"bytes":raw.count,"sourceBytes":172,
            "pages":[["page":0,"firstTriangle":0,"triangles":2,"vertices":4,"offset":0,"bytes":raw.count,
                      "sha256":hash,"sourceGeometrySHA256":hash,"sourceAttributeSHA256":hash,
                      "sourceMaterialSHA256":hash]]])
    }else{
        let reason=x<=5 && z<=4 ? "inherited-world-excluded":"terrain-unavailable"
        let row:[String:Any]=["x":x,"z":z,"status":"review","reason":reason]
        roadRows.append(row);faceRows.append(row);reasons[reason,default:0]+=1
    }
}}
let roadManifest:[String:Any]=["schema":"nyc-v15-regional-classified-roads.v1","status":"candidate-not-active",
    "sector":"se","sourceTerrainSHA256":V15RegionalRoadPack.terrainPin,
    "sourceTerrainVerificationSHA256":V15RegionalRoadPack.terrainVerification,
    "sourceStaticSHA256":V15RegionalRoadPack.originalStatic,"sourceStaticIndexSHA256":hash,
    "sourceMaterialSHA256":hash,"sourceAttributesSHA256":hash,"cellMeters":64,"coordinateStep":8192,
    "triangleLimit":131072,"visualTriangleLimit":262144,"cells":roadRows,"triangles":2,
    "admittedCells":1,"reviewCells":575,"selectedSourceFragments":2,"runtimeQualifiedCells":[],"reviewReasons":reasons]
let roadData=try JSONSerialization.data(withJSONObject:roadManifest)
try roadData.write(to:folder.appendingPathComponent("regional-roads.json"))
let totals=["cells":1,"triangles":2,"vertices":4,"contactCandidates":2,"bytes":raw.count,
            "sourceBytes":172,"pages":1,"reviewCells":575]
let manifest:[String:Any]=["schema":"nyc-v15-regional-face-pages.v1","status":"render-candidate-not-active",
    "sector":"se","sourceRoadSHA256":hash,"sourceRoadVerificationSHA256":hash,
    "sourceTerrainSHA256":V15RegionalRoadPack.terrainPin,"materialTableSHA256":hash,
    "vertexBytes":20,"faceBytes":8,"indexBytes":2,"materialBytes":2,"cellMeters":64,
    "byteCount":raw.count,"cells":faceRows,"totals":totals,"runtimeQualifiedCells":[]]
let proof:[String:Any]=["schema":"nyc-v15-regional-face-verification.v1","status":"exact-render-bytes-verified",
    "sector":"se","sourceFaceSHA256":faceHash,"sourceRoadSHA256":hash,
    "sourceTerrainSHA256":V15RegionalRoadPack.terrainPin,"totals":totals,"runtimeQualifiedCells":[]]
let manifestData=try JSONSerialization.data(withJSONObject:manifest)
let proofData=try JSONSerialization.data(withJSONObject:proof)
try manifestData.write(to:folder.appendingPathComponent("regional-face-pages.json"))
try proofData.write(to:folder.appendingPathComponent("verification.json"))
try raw.write(to:folder.appendingPathComponent("pages.bin"))
try matData.write(to:folder.appendingPathComponent("materials.json"))
func expectedWorld(_ key:Key)->Data{
    words(order.flatMap{[(points[$0].x+Float(key.x)*64).bitPattern,
                         points[$0].y.bitPattern,(points[$0].z+Float(key.z)*64).bitPattern]})
}
let known:Set<Data>=[originalData,roadData,raw,matData,expectedGeometry,expectedAttributes,ids,expectedWorld(target)]
let verifier:(Data,String)->Bool={d,h in
    if d==manifestData{return h==faceHash}
    if d==proofData{return h==proofHash}
    return h==hash && known.contains(d)
}
let roads=try V15RegionalRoadPack(root:folder,sector:.se,expectedRevision:hash,originalIndex:indexURL,
    terrainRevision:V15RegionalRoadPack.terrainPin,meshDigest:{$0==target ? hash:nil},verify:verifier)
let pack=try Pack(root:folder,source:roads,expectedRevision:faceHash,expectedVerification:proofHash,verify:verifier)
check(pack.keys==[target] && pack.triangleCount==2,"exact source census")
var callbacks=0
let receipt=try pack.stream(target,budget:1024*1024){p in
    callbacks+=1
    check(p.expand().positions==expectedGeometry,"exact callback bytes")
}
check(callbacks==1 && receipt?.renderBytes==raw.count-32,"whole cell receipt")
let held=try pack.stream(.init(x:22,z:23),budget:1024*1024){_ in fatalError("held payload")}
check(held==nil,"held row")
reject("insufficient reservation"){_=try pack.stream(target,budget:1){_ in fatalError("unreserved callback")}}
reject("wrong verification pin"){_=try Pack(root:folder,source:roads,expectedRevision:faceHash,expectedVerification:hash,verify:verifier)}
enum Callback:Error{case failure}
reject("consumer error"){_=try pack.stream(target,budget:1024*1024){_ in throw Callback.failure}}
typealias C=V15RegionalContactGeometry
func replacing(_ p:V15FaceRoadPage,vertices:Data?=nil,indices:Data?=nil,
               materials:Data?=nil,faces:Data?=nil)->V15FaceRoadPage{
    .init(vertices:vertices ?? p.vertices,indices:indices ?? p.indices,
          faces:faces ?? p.faces,materials:materials ?? p.materials,
          vertexCount:p.vertexCount,triangles:p.triangles)
}
var contactCases=0
for x in -24..<24{for z in -24..<24{
    let key=Key(x:x,z:z)
    let actual=try C.project(page,key:key,families:["road-surface"])
    check(actual.world==expectedWorld(key) && actual.contact==actual.world &&
          actual.contactTriangles==2 && actual.roadTriangles==2 &&
          actual.sidewalkTriangles==0 && actual.curbTriangles==0,
          "all regional origin translations")
    contactCases+=1
}}
let mixed=replacing(page,materials:shorts([0,1]))
for (first,second) in [("road-surface","curb"),("curb","sidewalk"),
                       ("sidewalk","road-surface"),("curb","curb")]{
    let result=try C.project(mixed,key:target,families:[first,second])
    let expected=expectedWorld(target)
    var selected=Data()
    if first != "curb"{selected.append(expected.prefix(36))}
    if second != "curb"{selected.append(expected.suffix(36))}
    check(result.world==expected && result.contact==selected &&
          result.contactTriangles==selected.count/36 &&
          result.triangles==2,"exact order and material classification")
    contactCases+=1
}
for bad in [replacing(page,vertices:Data(v.dropLast())),
            replacing(page,indices:shorts([0,1,4,0,2,3])),
            replacing(page,indices:shorts([0,2,1,0,2,3])),
            replacing(page,indices:shorts([0,0,1,0,2,3])),
            replacing(page,vertices:invalid),
            replacing(page,materials:shorts([0,2])),
            replacing(page,faces:Data(faces.dropLast()))]{
    reject("invalid contact source"){_=try C.project(bad,key:target,families:["road-surface"])}
    contactCases+=1
}
reject("unsupported material family"){_=try C.project(page,key:target,families:["building"])}
reject("outside region"){_=try C.project(page,key:.init(x:24,z:0),families:["road-surface"])}
guard let originalReceipt=receipt else{fatalError("missing original receipt")}
let contactBudget=try C.reservation(originalReceipt)
reject("contact budget"){_=try pack.deriveContactCandidate(target,budget:contactBudget-1)}
let candidate=try pack.deriveContactCandidate(target,budget:contactBudget)
check(candidate?.receipt==originalReceipt && candidate?.contact==expectedWorld(target) &&
      candidate?.canInstallNativeContact==false,"verified world digest and contact candidate")
let heldContact=try pack.deriveContactCandidate(.init(x:22,z:23),budget:C.maximumReservation)
check(heldContact==nil,"no held contact candidate")
// A verifier that authenticates the page and attributes but refuses the
// independently reconstructed world coordinate bytes must fail closed.
let rejectWorld=try Pack(root:folder,source:roads,expectedRevision:faceHash,
                         expectedVerification:proofHash,verify:{d,h in
    d != expectedWorld(target) && verifier(d,h)
})
do{
    _=try rejectWorld.deriveContactCandidate(target,budget:contactBudget)
    fatalError("accepted world digest mismatch")
}catch C.Invalid.digest{}
print("REGIONAL_CONTACT_PROJECTION PASS cases=\(contactCases) world digest, budget, material order and held rows")

var corrupt=raw;corrupt[corrupt.count-1]^=1
try corrupt.write(to:folder.appendingPathComponent("pages.bin"))
reject("corrupted pack"){_=try pack.stream(target,budget:1024*1024){_ in fatalError("corrupt payload")}}
print("REGIONAL_FACE_READER PASS: 2304 exact cell decodes, source ancestry, signed-zero roundtrip, per-page budget and rollback")
