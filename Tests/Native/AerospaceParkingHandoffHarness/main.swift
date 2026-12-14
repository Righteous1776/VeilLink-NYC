import Foundation

func check(_ value:@autoclosure ()->Bool,_ label:String){
    precondition(value(),label)
}
guard CommandLine.arguments.count==4 || CommandLine.arguments.count==5 else{fatalError("world packet, asset packet, receipt digest, optional pinned world revision")}
let worldData=try Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments[1]))
let assetData=try Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments[2]))
let receipt=CommandLine.arguments[3]
let revision=CommandLine.arguments.count==5 ? CommandLine.arguments[4] : "cc093e551b0d2329d7585f90839763d5a2dedd151bb32c1fae847c714b5b8f25"
check(["cc093e551b0d2329d7585f90839763d5a2dedd151bb32c1fae847c714b5b8f25","c6cd4925fe751b1454635725384a1d0d4c364dd440b9ad3784cdc8805b1a479a"].contains(revision),"explicit candidate revision")
let world=try V15ExpandedWorldHandoff.decode(worldData,expectedRevision:revision)
let assets=try V15ParkingAssetEnvelope.decode(assetData,expectedReceipt:receipt)
let inventory=V15ParkingIntegrationInventory(world:world,envelopes:assets)
check(inventory.assetCount==4 && inventory.admittedSlotCount==0 && !inventory.canQualifyParking,"no candidate authority")
let extensionCells=world.cells.filter{inventory.isNewCandidate(.init(x:$0.x,z:$0.z))}
check(extensionCells.count==29,"actual expansion cell census")
for family in V15ParkingFamily.allCases {
    guard let asset=inventory.sourceAsset(family) else{fatalError("asset missing")}
    check(asset.valid,"actual asset envelope")
}
func reject(_ data:Data,_ expected:V15ParkingAssetEnvelope.Fault)throws{
    do { _=try V15ParkingAssetEnvelope.decode(data,expectedReceipt:receipt);fatalError("unexpected acceptance") }
    catch let actual as V15ParkingAssetEnvelope.Fault {check(actual==expected,"wrong rejection")}
}
var forged=try JSONSerialization.jsonObject(with:assetData) as! [String:Any]
forged["canQualifyParking"]=true
try reject(JSONSerialization.data(withJSONObject:forged),.authority)
forged["canQualifyParking"]=false
var rows=forged["assets"] as! [[String:Any]]
rows[0]["gameMax"]=[100,100,100]
forged["assets"]=rows
try reject(JSONSerialization.data(withJSONObject:forged),.identity)
let asset=assets.assets[0]
let cell=V15ParkingCell(x:12,z:12)
let slot=V15ParkingSlot(id:"fixture-slot",parcel:"fixture",family:asset.family!,
    cell:cell,model:.init(x:780,y:1,z:780),access:.init(x:785,y:1,z:780),
    refreshSeconds:30,heading:0)
let display=V15ParkingDisplay(slot:slot,availability:.parked,generation:2)
// Synthetic evidence tests only, outside actual expansion bounds.
let testWorld=V15ParkingWorldEvidence(revision:revision,epoch:7,expandedCells:[cell],admittedSlots:[slot.id])
func witness(completed:Bool=true,visible:Bool=true,generation:UInt64=2,
             source:String=asset.sourceSHA256,epoch:UInt64=7)->V15ParkingPresentationWitness {
    .init(worldRevision:revision,epoch:epoch,frame:100,generation:generation,slotID:slot.id,
          assetID:asset.id,sourceSHA256:source,indexSHA256:asset.indexSHA256,
          geometrySHA256:asset.geometrySHA256,submittedOriginal:true,completedGPU:completed,visible:visible)
}
check(witness().rendered(slot:display,asset:asset,current:testWorld) != nil,"qualified test witness")
check(witness(completed:false).rendered(slot:display,asset:asset,current:testWorld)==nil,"reject submitted only")
check(witness(visible:false).rendered(slot:display,asset:asset,current:testWorld)==nil,"reject invisible")
check(witness(generation:1).rendered(slot:display,asset:asset,current:testWorld)==nil,"reject stale generation")
check(witness(source:String(repeating:"0",count:64)).rendered(slot:display,asset:asset,current:testWorld)==nil,"reject wrong source")
check(witness(epoch:6).rendered(slot:display,asset:asset,current:testWorld)==nil,"reject stale epoch")
let denied=V15ParkingWorldEvidence(revision:revision,epoch:7,expandedCells:[cell],admittedSlots:[])
check(witness().rendered(slot:display,asset:asset,current:denied)==nil,"reject unadmitted slot")
print("V15_PARKING_THREE_LANE PASS assets=\(inventory.assetCount) expansionCells=\(extensionCells.count) admittedSlots=0")
