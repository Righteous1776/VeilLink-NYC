import Foundation

func require(_ value:Bool,_ message:String)throws{
    if !value{throw V14VehicleDrawPlan.Fault.invalid(message)}
}
struct Receipt:Decodable{
    struct File:Decodable{let path,sha256:String;let bytes:Int}
    let schema,graftRun,gpuRun,triangles,payloadBytes:Int
    let recipe,bodySourceSHA256,donorSourceSHA256,derivedSourceSHA256:String
    let runtimeAdmitted,fullTextureMips:Bool
    let files:[File]
}
func sha(_ url:URL)throws->String{
    let p=Process(),pipe=Pipe()
    p.executableURL=URL(fileURLWithPath:"/usr/bin/sha256sum")
    p.arguments=[url.path];p.standardOutput=pipe
    try p.run()
    let data=pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    try require(p.terminationStatus==0,"hash process")
    return String(String(decoding:data,as:UTF8.self).split(separator:" ")[0])
}
func reject(_ operation:()throws->Void)throws{
    do{try operation()}catch{return}
    throw V14VehicleDrawPlan.Fault.invalid("unexpected admission")
}
let root=URL(fileURLWithPath:CommandLine.arguments[1])
let receipt=try JSONDecoder().decode(Receipt.self,from:Data(contentsOf:root.appendingPathComponent("PICKUP_REVIEW_PACK.json")))
try require(receipt.schema==1 && receipt.graftRun==49116991649 && receipt.gpuRun==49115942310 &&
    receipt.triangles==18175 && !receipt.runtimeAdmitted && receipt.fullTextureMips &&
    receipt.recipe=="pickup-gt-wheel-graft-boundary-v2","receipt")
try require(receipt.bodySourceSHA256=="304caa308fcedf3650eb9786ebf9274ff86e3f2333f102a3322c7c12a7076a9c" &&
    receipt.donorSourceSHA256=="0a6ae1eb931161d7310bfaebaa1bab22948d28a3cdcdbb162e9917946440b837","source pins")
let files=receipt.files
try require(files.count>4 && files.count<=36 && Set(files.map(\.path)).count==files.count &&
    files.allSatisfy{$0.bytes>0 && $0.bytes<=32*1024*1024} &&
    files.reduce(0){$0+$1.bytes}==receipt.payloadBytes && receipt.payloadBytes<=32*1024*1024,"pack extent")
var expected=Set(["lod0.json","lod0.meshbin","PICKUP_WHEEL_GRAFT.json","GPU_TEXTURE_MANIFEST.json"])
let manifest=try JSONDecoder().decode(V14GPUTexture.Manifest.self,from:Data(contentsOf:root.appendingPathComponent("GPU_TEXTURE_MANIFEST.json")))
try V14GPUTexture.validate(manifest)
expected.formUnion(manifest.textures.map{"GPU/"+$0.path})
try require(expected==Set(files.map(\.path)),"complete file membership")
for file in files{
    let url=root.appendingPathComponent(file.path)
    let meta=try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
    try require(meta.isRegularFile==true && meta.isSymbolicLink != true && meta.fileSize==file.bytes,"file size")
    try require(sha(url)==file.sha256,"file hash")
}
for entry in manifest.textures{
    let file=files.first{$0.path=="GPU/"+entry.path}
    try require(file?.sha256==entry.sha256 && file?.bytes==entry.bytes,"GPU receipt parity")
}
let raw=try Data(contentsOf:root.appendingPathComponent("lod0.json"))
let geo=try Data(contentsOf:root.appendingPathComponent("lod0.meshbin"))
let ih=try sha(root.appendingPathComponent("lod0.json")),gh=try sha(root.appendingPathComponent("lod0.meshbin"))
let candidate=try V14IndexedVehicle.validate(indexData:raw,geometry:geo,expectedIndexHash:ih,digest:{$0==raw ? ih:$0==geo ? gh:""})
try require(candidate.index.sourceSHA256==receipt.derivedSourceSHA256 && candidate.index.triangles==receipt.triangles,"candidate binding")
let plan=try V14VehicleDrawPlan.build(candidate:candidate,textures:manifest,budget:32*1024*1024)
let required=plan.residentBytes+12
try require(plan.residentBytes==17792020 && required==17792032,"pinned full-resolution plan")
let rig=try V14VehicleDrawPlan.RoadWheelRig(nodes:plan.nodes)
try require(abs(rig.wheelbase-3.46)<1e-6 && rig.wheels.count==4,"wheel rig")
for angle in [-0.48,0.0,0.48]{
    let transforms=try plan.worldMatrices(overrides:rig.overrides(steering:angle,wheel:0.9))
    for wheel in rig.wheels{
        try require(zip(transforms[wheel.id]!.origin,wheel.world.origin).allSatisfy{abs($0.0-$0.1)<1e-6},"pivot")
    }
}
// The renderer adds 12 bytes beyond the draw plan. Never grant a larger
// budget or lower texture quality automatically to fit a smaller allowance.
for headroom in [0,4*1024*1024,8*1024*1024,16*1024*1024,required-1,required,24*1024*1024,32*1024*1024]{
    let available=headroom-12
    if headroom<required{
        try reject{_ = try V14VehicleDrawPlan.build(candidate:candidate,textures:manifest,budget:available)}
    }else{
        let selected=try V14VehicleDrawPlan.build(candidate:candidate,textures:manifest,budget:available)
        try require(selected.residentBytes+12==required && selected.geometryBytes==plan.geometryBytes &&
            selected.textureBytes==plan.textureBytes,"intact selection")
    }
    print("V15_PICKUP_HEADROOM",headroom,headroom>=required ? "INTACT_REVIEW_FIT":"DEFER")
}
print("V15_PICKUP_REVIEW_BUDGET PASS geometry",plan.geometryBytes,"textures",plan.textureBytes,
      "renderer",required,"triangles",receipt.triangles,"runtimeAdmitted false")


let accounting=try V15PickupReviewBudget(plan:plan,manifest:manifest,indexBytes:raw.count,payloadBytes:receipt.payloadBytes)
try require(accounting.rendererBytes==17792032 && accounting.maxMipLogical==4194304 &&
            accounting.maxMipStaging==4194304 && accounting.uploadScratchBytes==8388608 &&
            accounting.frameBytes==1572864 && accounting.loadReservation==44199537 &&
            accounting.modeledPeak==44199537,"exact load and frame accounting")
try require(!accounting.fits(allowance:accounting.modeledPeak-1) &&
            accounting.fits(allowance:accounting.modeledPeak),"peak boundary")
try reject{_ = try V15PickupReviewBudget(plan:plan,manifest:manifest,indexBytes:0,payloadBytes:receipt.payloadBytes)}
try reject{_ = try V15PickupReviewBudget(plan:plan,manifest:manifest,indexBytes:raw.count,payloadBytes:1)}
print("V15_PICKUP_ALLOCATION_MODEL PASS renderer",accounting.rendererBytes,"uploadScratch",accounting.uploadScratchBytes,
      "loadReservation",accounting.loadReservation,"frame",accounting.frameBytes,"peak",accounting.modeledPeak)
