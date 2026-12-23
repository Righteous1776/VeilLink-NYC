import Foundation

func require(_ value:Bool,_ message:String)throws{
    if !value{throw V14VehicleDrawPlan.Fault.invalid(message)}
}
func sha(_ bytes:Data)->String{
    // Portable harness hashes precisely the Data supplied by the reader.
    // The production Apple caller uses CryptoKit directly.
    let url=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer{try? FileManager.default.removeItem(at:url)}
    do{
        try bytes.write(to:url,options:.atomic)
        let p=Process(),pipe=Pipe()
        p.executableURL=URL(fileURLWithPath:"/usr/bin/sha256sum")
        p.arguments=[url.path];p.standardOutput=pipe
        try p.run()
        let result=pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus==0 else{return ""}
        return String(String(decoding:result,as:UTF8.self).split(separator:" ").first ?? "")
    }catch{return ""}
}
func reject(_ operation:()throws->Void)throws{
    do{try operation()}catch{return}
    throw V14VehicleDrawPlan.Fault.invalid("unexpected admission")
}
precondition(CommandLine.arguments.count==4,"review pack, native profile dump and road pack required")
let root=URL(fileURLWithPath:CommandLine.arguments[1])
let prepared=try V15PickupReviewPack.open(root:root,digest:sha)
let receipt=prepared.receipt,candidate=prepared.candidate,manifest=prepared.manifest,plan=prepared.plan
let raw=candidate.indexData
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


// Verify fail-closed reader behavior without modifying the pinned artifact.
let scratch=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
defer{try? FileManager.default.removeItem(at:scratch)}
try FileManager.default.copyItem(at:root,to:scratch)
let extra=scratch.appendingPathComponent("unexpected")
try Data([1]).write(to:extra)
try reject{_ = try V15PickupReviewPack.open(root:scratch,digest:sha)}
try FileManager.default.removeItem(at:extra)
let receiptURL=scratch.appendingPathComponent(V15PickupReviewPack.receiptName)
let original=try Data(contentsOf:receiptURL)
var object=try JSONSerialization.jsonObject(with:original) as! [String:Any]
object["runtimeAdmitted"]=true
try JSONSerialization.data(withJSONObject:object).write(to:receiptURL)
try reject{_ = try V15PickupReviewPack.open(root:scratch,digest:sha)}
try original.write(to:receiptURL)
let geometryURL=scratch.appendingPathComponent("lod0.meshbin")
var corrupt=try Data(contentsOf:geometryURL)
corrupt[0] ^= 1
try corrupt.write(to:geometryURL)
try reject{_ = try V15PickupReviewPack.open(root:scratch,digest:sha)}
print("V15_PICKUP_SHARED_READER PASS exact artifact, unexpected file, false admission and corrupt geometry")

 
// Independent native profile dump is generated from the current C++
// controller, not from the graft's own receipt or a duplicate constant table.
let profileData=try Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments[2]))
let profiles=try JSONDecoder().decode([V15RoadAssetBinding.Profile].self,from:profileData)
try require(profiles.count==6 && Set(profiles.map(\.id)).count==6,"native fleet census")
guard let pickup=profiles.first(where:{$0.id==5}) else{
    throw V14VehicleDrawPlan.Fault.invalid("native pickup profile missing")
}
let measured=try V15RoadAssetBinding.measure(candidate)
let metre=try V15RoadAssetBinding.nativeMetrePickup(measured,profile:pickup)
try require(metre.transformIsIdentity && metre.rootTransform == .identity &&
            metre.maximumHubError<=0.001,"no second root fit")
let nativeRig=try V14VehicleDrawPlan.RoadWheelRig(nodes:plan.nodes)
for w in nativeRig.wheels{
    guard let joint=measured.wheels.first(where:{$0.name==w.name}) else{
        throw V14VehicleDrawPlan.Fault.invalid("metrology rig identity")
    }
    try require(zip(w.world.origin,joint.position.vector).allSatisfy{abs($0.0-$0.1)<1e-6},"reader and render pivot parity")
}
func shiftedProfile(track:Double=0,base:Double=0,radius:Double=0,id:Int=5)->V15RoadAssetBinding.Profile{
    .init(id:id,asset:pickup.asset,halfX:pickup.halfX,halfZ:pickup.halfZ,
          halfTrack:pickup.halfTrack+track,halfWheelbase:pickup.halfWheelbase+base,
          wheelRadius:pickup.wheelRadius+radius,mass:pickup.mass)
}
for invalid in [shiftedProfile(track:0.01),shiftedProfile(base:0.01),
                shiftedProfile(radius:0.01),shiftedProfile(id:4)]{
    try reject{_ = try V15RoadAssetBinding.nativeMetrePickup(measured,profile:invalid)}
}
let encoder=JSONEncoder()
encoder.outputFormatting=[.prettyPrinted,.sortedKeys]
let receiptData=try encoder.encode(metre)
let output=URL(fileURLWithPath:CommandLine.arguments[2]).deletingLastPathComponent()
    .appendingPathComponent("PickupNativeMetreReceipt.json")
try receiptData.write(to:output,options:.atomic)
print("V15_PICKUP_NATIVE_METRE PASS",metre.maximumHubError,metre.frontTrack,metre.rearTrack,metre.wheelbase,
      "bodyOverflow",metre.lateralOverflow,metre.longitudinalOverflow,metre.belowGround,
      "withinBodyEnvelope",metre.withinBodyEnvelope,"runtimeAdmitted false")

 
// Real coexistence audit: independent pinned four-family runtime bundle,
// verified by the existing exact inventory verifier before Swift runs.
struct CoResidentRoadReceipt:Decodable{
    struct Row:Decodable{
        let family:UInt32
        let asset:String
        struct File:Decodable{let path,sha256:String;let bytes:Int}
        let index,geometry,textureManifest:File
    }
    let rows:[Row]
}
let roadRoot=URL(fileURLWithPath:CommandLine.arguments[3])
if receipt.schema==2{
    try V15PickupReviewPack.bindRoad(receipt,root:roadRoot,digest:sha)
    var wrongRoad=try JSONSerialization.jsonObject(with:original) as! [String:Any]
    wrongRoad["roadReceiptSHA256"]=String(repeating:"0",count:64)
    try JSONSerialization.data(withJSONObject:wrongRoad).write(to:receiptURL)
    try Data(contentsOf:root.appendingPathComponent("lod0.meshbin")).write(to:geometryURL)
    let wrong=try V15PickupReviewPack.open(root:scratch,digest:sha)
    try reject{try V15PickupReviewPack.bindRoad(wrong.receipt,root:roadRoot,digest:sha)}
    try original.write(to:receiptURL)
    // Preserve existing exact source, texture, memory, and rig constraints.
    // Mutate new provenance fields one at a time then restore the same bytes.
    try original.write(to:receiptURL)
    try Data(contentsOf:root.appendingPathComponent("lod0.meshbin")).write(to:geometryURL)
    let fields:[(String,Any)]=[
        ("schema",3),("graftRun",0),("gpuRun",receipt.gpuRun+1),
        ("producerCommit","invalid"),("recipeSHA256","bad"),
        ("sourceLockSHA256",String(repeating:"0",count:64)),
        ("sourceCommit",String(repeating:"0",count:40)),("roadReceiptSHA256","broken")
    ]
    for (key,value) in fields{
        var changed=try JSONSerialization.jsonObject(with:original) as! [String:Any]
        changed[key]=value
        try JSONSerialization.data(withJSONObject:changed).write(to:receiptURL)
        try reject{_ = try V15PickupReviewPack.open(root:scratch,digest:sha)}
        try original.write(to:receiptURL)
        _ = try V15PickupReviewPack.open(root:scratch,digest:sha)
    }
    print("V15_PICKUP_REBUILT_PROVENANCE PASS same run and 9 negative/recovery cases")
}
let inventory=try V15RoadPackInventory.inspect(root:roadRoot,digest:sha)
let roadReceipt=try JSONDecoder().decode(CoResidentRoadReceipt.self,
    from:Data(contentsOf:roadRoot.appendingPathComponent("ROAD_RUNTIME.json")))
try require(inventory.rows.count==roadReceipt.rows.count,"shared runtime inventory parity")
let roadScratch=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
defer{try? FileManager.default.removeItem(at:roadScratch)}
try FileManager.default.copyItem(at:roadRoot,to:roadScratch)
let extraRoad=roadScratch.appendingPathComponent("unexpected")
try Data([0]).write(to:extraRoad)
try reject{_ = try V15RoadPackInventory.inspect(root:roadScratch,digest:sha)}
try FileManager.default.removeItem(at:extraRoad)
let gpu=roadScratch.appendingPathComponent("GPU",isDirectory:true)
let gpuFile=try FileManager.default.contentsOfDirectory(at:gpu,includingPropertiesForKeys:nil).first!
let backup=gpu.appendingPathComponent("backup")
try FileManager.default.moveItem(at:gpuFile,to:backup)
try FileManager.default.createSymbolicLink(at:gpuFile,withDestinationURL:backup)
try reject{_ = try V15RoadPackInventory.inspect(root:roadScratch,digest:sha)}
try FileManager.default.removeItem(at:gpuFile)
try FileManager.default.moveItem(at:backup,to:gpuFile)
_ = try V15RoadPackInventory.inspect(root:roadScratch,digest:sha)
print("V15_ROAD_INVENTORY PASS pinned bundle, extra member and symlink rejection")
try require(roadReceipt.rows.count==4 && Set(roadReceipt.rows.map(\.family))==Set([UInt32(1),2,3,4]),"road coexistence census")
var fleet=V15RoadResidency.Fleet()
for row in roadReceipt.rows.sorted(by:{$0.family<$1.family}){
    func read(_ f:CoResidentRoadReceipt.Row.File)throws->Data{
        let bytes=try Data(contentsOf:roadRoot.appendingPathComponent(f.path))
        try require(bytes.count==f.bytes && sha(bytes)==f.sha256,"coexistence digest")
        return bytes
    }
    let raw=try read(row.index),geometry=try read(row.geometry)
    let textures=try JSONDecoder().decode(V14GPUTexture.Manifest.self,from:read(row.textureManifest))
    let roadCandidate=try V14IndexedVehicle.validate(indexData:raw,geometry:geometry,
        expectedIndexHash:row.index.sha256,digest:sha)
    let allowance=try fleet.planAllowance(family:row.family)
    let roadPlan=try V14VehicleDrawPlan.build(candidate:roadCandidate,textures:textures,budget:allowance)
    fleet=try fleet.accepting(family:row.family,planBytes:roadPlan.residentBytes,
        actualBytes:roadPlan.residentBytes+V15RoadResidency.rendererOverhead)
}
try require(fleet.mask==30 && fleet.bytes>0 && fleet.bytes<=V15RoadResidency.fleetLimit,"existing qualified fleet")
let coexist=try V15RoadResidency.coexistence(fleet:fleet,pickupResident:accounting.rendererBytes,
    pickupLoad:accounting.loadReservation,pickupCPU:accounting.modelCPUBytes,diagnosticFrame:accounting.frameBytes)
try require(!coexist.runtimeAdmitted && !coexist.fitsLegacyFleetBudget &&
    coexist.combinedResidentBytes==fleet.bytes+accounting.rendererBytes &&
    !coexist.fits(allowance:coexist.minimumLogicalAllowance-1) &&
    coexist.fits(allowance:coexist.minimumLogicalAllowance),"coexistence boundaries")
try reject{_ = try fleet.planAllowance(family:5)}
try reject{_ = try fleet.planAllowance(family:1)}
var boundary=V15RoadResidency.Fleet()
let limit=V15RoadResidency.variantLimit-V15RoadResidency.rendererOverhead
try reject{_ = try boundary.proposed(family:1,planBytes:limit+1)}
try reject{_ = try boundary.accepting(family:1,planBytes:limit,actualBytes:limit)}
boundary=try boundary.accepting(family:1,planBytes:limit,actualBytes:V15RoadResidency.variantLimit)
boundary=try boundary.accepting(family:2,planBytes:limit,actualBytes:V15RoadResidency.variantLimit)
try require(boundary.bytes==V15RoadResidency.fleetLimit,"exact legacy cap")
try reject{_ = try boundary.planAllowance(family:3)}
let coOutput=output.deletingLastPathComponent().appendingPathComponent("PickupRoadCoexistence.json")
try encoder.encode(coexist).write(to:coOutput,options:.atomic)
print("V15_PICKUP_ROAD_COEXISTENCE PASS fleet",fleet.bytes,"pickup",coexist.pickupResidentBytes,
      "combinedResident",coexist.combinedResidentBytes,"combinedLoadPeak",coexist.combinedLoadPeak,
      "combinedFramePeak",coexist.combinedFramePeak,"runtimeAdmitted false")


// Production bootstrap policy is exercised independently of Metal.
let census=V15PickupTrialPolicy.FleetCensus(mask:fleet.mask,bytes:fleet.bytes)
try require(try V15PickupTrialPolicy.validate(fleet:census,pickupResident:accounting.rendererBytes,
    pickupLoad:accounting.loadReservation)==coexist.combinedResidentBytes,"trial budget parity")
for flag in [false,true]{
    for simulator in [false,true]{
        for mask:UInt32 in 0...63{
            let valid=mask & ~UInt32(62)==0
            let pickup=mask & 32 != 0
            let allowed=valid && (!pickup || (mask==62 && flag && simulator))
            if allowed{
                let request=try V15PickupTrialPolicy.request(savedMask:mask,flag:flag,simulator:simulator)
                try require(request.mask==mask && request.requiresExactMask &&
                            request.pickupRequested==pickup,"saved policy exact identity")
                try require(try V15PickupTrialPolicy.resolved(request,loadedMask:mask)==mask,"saved mask")
                if mask != 0{try reject{_ = try V15PickupTrialPolicy.resolved(request,loadedMask:0)}}
            }else{
                try reject{_ = try V15PickupTrialPolicy.request(savedMask:mask,flag:flag,simulator:simulator)}
            }
        }
    }
}
let fresh=try V15PickupTrialPolicy.request(savedMask:nil,flag:true,simulator:true)
try require(fresh.mask==62 && fresh.requiresExactMask && fresh.legacyRequest==30,"fresh explicit trial")
try reject{_ = try V15PickupTrialPolicy.resolved(fresh,loadedMask:30)}
try reject{_ = try V15PickupTrialPolicy.request(savedMask:nil,flag:true,simulator:false)}
let defaultRequest=try V15PickupTrialPolicy.request(savedMask:nil,flag:false,simulator:false)
try require(defaultRequest.mask==30 && !defaultRequest.pickupRequested &&
            (try V15PickupTrialPolicy.resolved(defaultRequest,loadedMask:18))==18,"legacy fresh subset")
try reject{_ = try V15PickupTrialPolicy.resolved(defaultRequest,loadedMask:62)}
try reject{_ = try V15PickupTrialPolicy.validate(fleet:.init(mask:18,bytes:fleet.bytes),
    pickupResident:accounting.rendererBytes,pickupLoad:accounting.loadReservation)}
try reject{_ = try V15PickupTrialPolicy.validate(fleet:census,
    pickupResident:accounting.rendererBytes-1,pickupLoad:accounting.loadReservation)}
print("V15_PICKUP_TRIAL_POLICY PASS 256 saved-mask/platform/flag cases; explicit simulator-only admission")
