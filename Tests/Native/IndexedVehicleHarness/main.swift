import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif
let hash=String(repeating:"a",count:64),source=String(repeating:"b",count:64)
var data=Data()
func word(_ n:UInt32){var x=n.littleEndian;withUnsafeBytes(of:&x){data.append(contentsOf:$0)}}
for v:Float in [0,0,0,1,0,0,0,1,0]{word(v.bitPattern)}
for i:UInt32 in [0,1,2]{word(i)}
let original=data
var j:[String:Any]=["schema":"nyc-indexed-vehicle.v1","source":"family-sedan/lod0.glb","sourceSHA256":source,"sourceUnits":"meters","sourceUp":"+Y","sourceForward":"+Z","geometry":["path":"lod0.meshbin","bytes":48,"sha256":hash],"triangles":1,"streams":[["format":"float32","components":3,"count":3,"offset":0,"bytes":36],["format":"uint32","components":1,"count":3,"offset":36,"bytes":12]],"meshes":[["primitives":[["attributes":["POSITION":0],"index":1,"vertexCount":3,"indexCount":3,"triangles":1,"material":0]]]],"nodes":[["name":"body","mesh":0]],"sceneRoots":[0],"materials":[["name":"paint"]]]
func encode(_ x:[String:Any])throws->Data{try JSONSerialization.data(withJSONObject:x,options:[.sortedKeys])}
let initial=try encode(j)
func validate(_ x:Data,_ g:Data)throws->V14IndexedVehicle.Candidate{
    try V14IndexedVehicle.validate(indexData:x,geometry:g,expectedIndexHash:hash,digest:{_ in hash})
}
let v=try validate(initial,original)
precondition(v.index.triangles==1 && v.geometry==original)
func rejects(_ label:String,_ f:()throws->Void){
    do{try f();fatalError("accepted "+label)}catch{print("reject "+label)}
}
rejects("truncation"){_=try validate(initial,original.dropLast())}
var corrupted=original;corrupted[44]=3
rejects("out of range index"){_=try validate(initial,corrupted)}
var nonfinite=original;nonfinite[0]=0;nonfinite[1]=0;nonfinite[2]=128;nonfinite[3]=127
rejects("nonfinite float"){_=try validate(initial,nonfinite)}
var invalid=j;invalid["nodes"]=[["mesh":0,"children":[0]]]
rejects("cyclic scene"){_=try validate(encode(invalid),original)}
invalid=j;invalid["triangles"]=2
rejects("triangle mismatch"){_=try validate(encode(invalid),original)}
invalid=j;invalid["geometry"]=["path":"../lod0.meshbin","bytes":48,"sha256":hash]
rejects("unsafe path"){_=try validate(encode(invalid),original)}
rejects("digest mismatch"){_=try V14IndexedVehicle.validate(indexData:initial,geometry:original,expectedIndexHash:hash,digest:{_ in source})}
print("V14 indexed candidate ABI validation PASS")

 // Regression: the actual runtime requests the pinned suv/lod2 pack.
for family in ["family-sedan","city-bicycle","sport-motorcycle","light-helicopter","yellow-taxi","city-bus"]{
    for lod in 0...2{precondition(V14IndexedVehicle.supportsIdentity(vehicle:family,lod:lod))}
}
precondition(V14IndexedVehicle.supportsIdentity(vehicle:"suv",lod:2))
for lod in [-1,0,1,3]{precondition(!V14IndexedVehicle.supportsIdentity(vehicle:"suv",lod:lod))}
for invalid in ["../suv","suv/","SUV","unknown"]{precondition(!V14IndexedVehicle.supportsIdentity(vehicle:invalid,lod:2))}
#if canImport(CryptoKit)
func sha(_ bytes:Data)->String{SHA256.hash(data:bytes).map{String(format:"%02x",$0)}.joined()}
let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
let suv=root.appendingPathComponent("suv",isDirectory:true)
try FileManager.default.createDirectory(at:suv,withIntermediateDirectories:true)
defer{try? FileManager.default.removeItem(at:root)}
var suvIndex=j
suvIndex["source"]="suv/lod2.glb"
suvIndex["geometry"]=["path":"lod2.meshbin","bytes":original.count,"sha256":sha(original)]
let suvBytes=try encode(suvIndex)
try original.write(to:suv.appendingPathComponent("lod2.meshbin"))
let indexURL=suv.appendingPathComponent("lod2.json")
try suvBytes.write(to:indexURL)
let suvOpened=try V14IndexedVehicle.open(root:root,vehicle:"suv",lod:2,expectedIndexHash:sha(suvBytes))
precondition(suvOpened.index.source=="suv/lod2.glb" && suvOpened.geometry==original)
rejects("SUV wrong pin"){_=try V14IndexedVehicle.open(root:root,vehicle:"suv",lod:2,expectedIndexHash:hash)}
suvIndex["source"]="family-sedan/lod2.glb"
let wrongIdentity=try encode(suvIndex)
try wrongIdentity.write(to:indexURL)
rejects("SUV mismatched source"){_=try V14IndexedVehicle.open(root:root,vehicle:"suv",lod:2,expectedIndexHash:sha(wrongIdentity))}
#endif
print("Pinned SUV identity policy PASS")
