import Foundation

func check(_ value:@autoclosure ()->Bool,_ message:String){
    precondition(value(),message)
}
guard CommandLine.arguments.count==2 else{fatalError("envelope path")}
let data=try Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments[1]))
let raw=try JSONSerialization.jsonObject(with:data) as! [String:Any]
let packet=try V15ParkingAssetEnvelope.decode(data,expectedReceipt:raw["previewReceiptSHA256"] as! String)
let asset=packet.assets[0],family=asset.family!
let revision=String(repeating:"a",count:64)
let cell=V15ParkingCell(x:12,z:12)
let slot=V15ParkingSlot(id:"frame-fixture",parcel:"fixture",family:family,
    cell:cell,model:.init(x:780,y:8,z:780),access:.init(x:785,y:8,z:780),refreshSeconds:30,heading:0)
let display=V15ParkingDisplay(slot:slot,availability:.parked,generation:3)
let world=V15ParkingWorldEvidence(revision:revision,epoch:8,expandedCells:[cell],admittedSlots:[slot.id])
func prepare(_ slots:[V15ParkingDisplay]=[display],_ residents:Set<V15ParkingCell>=[cell],
             _ visible:Set<String>=[slot.id],_ budget:Int=2_000_000)throws->V15ParkingFramePlan {
    try .prepare(current:world,frame:19,display:slots,assets:packet.assets,
        residentCells:residents,visibleSlots:visible,originX:768,originZ:770,triangleBudget:budget)
}
let plan=try prepare()
check(plan.items.count==1 && plan.triangles==asset.triangles,"fixture plan")
check(plan.items[0].relativeX==12 && plan.items[0].relativeZ==10 && plan.items[0].y==8,"origin rebase")
let unloaded=try prepare([display],[])
check(unloaded.items.isEmpty,"unloaded cell")
let hidden=try prepare([display],[cell],[])
check(hidden.items.isEmpty,"not visible")
let occupied=V15ParkingDisplay(slot:slot,availability:.occupied(.init(slotID:slot.id,epoch:8,serial:1)),generation:3)
let held=try prepare([occupied])
check(held.items.isEmpty,"occupied vehicle not duplicated")
do{_=try prepare([display],[cell],[slot.id],asset.triangles-1);fatalError("budget bypass")}
catch V15ParkingFramePlan.Fault.budget{}
var accounting=V15ParkingFrameAccounting(plan:plan)
accounting.record(id:slot.id,triangles:asset.triangles-1,transparentPass:false)
func done(_ completed:Bool=true,_ visibility:Set<String>=[slot.id],
          _ latest:[V15ParkingDisplay]=[display],_ actualFrame:UInt64=19)->[V15ParkingRendered]{
    accounting.completed(current:world,actualFrame:actualFrame,gpuCompleted:completed,
                         visibleSlots:visibility,currentDisplay:latest)
}
check(done().isEmpty,"missing transparent pass")
accounting.record(id:slot.id,triangles:1,transparentPass:true)
check(done().count==1,"both passes accounted")
check(done(false).isEmpty,"no GPU completion")
check(done(true,[]).isEmpty,"not visible after GPU")
let respawn=V15ParkingDisplay(slot:slot,availability:.parked,generation:4)
check(done(true,[slot.id],[respawn]).isEmpty,"new generation rejects delayed frame")
check(done(true,[slot.id],[display],20).isEmpty,"wrong completion frame")
accounting.record(id:slot.id,triangles:1,transparentPass:true)
check(done().isEmpty,"duplicate accounting")
print("V15_PARKING_FRAME PASS")

func fixture(_ id:String,_ x:Double,_ z:Double,_ family:V15ParkingFamily,_ state:V15ParkingAvailability = .parked)->V15ParkingDisplay {
    let cell=V15ParkingCell.containing(x:x,z:z)!
    let slot=V15ParkingSlot(id:id,parcel:"budget-fixture",family:family,cell:cell,
        model:.init(x:x,y:0,z:z),access:.init(x:x,y:0,z:z),refreshSeconds:30,heading:0)
    return .init(slot:slot,availability:state,generation:1)
}
let near=fixture("near",780,780,family)
let far=fixture("far",790,790,family)
let equalA=fixture("a",779,780,family)
let equalB=fixture("b",781,780,family)
let otherFamily=packet.assets.first{$0.family != family}!.family!
let missing=fixture("missing",780,781,otherFamily)
let heldFixture=fixture("held",780,780,family,.occupied(.init(slotID:"held",epoch:8,serial:3)))
func choose(_ items:[V15ParkingDisplay],_ cap:Int,_ assets:[V15ParkingAssetEnvelope.Asset]=[asset])throws->V15ParkingDrawSelection{
    try .choose(display:items,assets:assets,originX:780,originZ:780,budget:cap)
}
let one=try choose([far,near],asset.triangles)
check(one.selected.map(\.id)==["near"] && one.deferred==["far"] && one.triangles==asset.triangles,"nearest complete asset")
let tie=try choose([equalB,equalA],asset.triangles)
check(tie.selected.map(\.id)==["a"] && tie.deferred==["b"],"deterministic tie")
let zero=try choose([far,near],0)
check(zero.selected.isEmpty && zero.deferred==["near","far"] && zero.triangles==0,"zero budget")
let skipped=try choose([heldFixture,missing,far],asset.triangles)
check(skipped.selected.map(\.id)==["far"] && skipped.deferred==["missing"],"missing and occupied distinct")
let many=(0..<64).map{i in fixture("item-"+String(format:"%02d",i),770+Double(i%8)*2,770+Double(i/8)*2,family)}
let large=try choose(many,2_000_000)
check(large.triangles<=2_000_000 && large.triangles==large.selected.count*asset.triangles,"full meshes under cap")
check(large.selected.count+large.deferred.count==64,"no lost state")
let reversed=try choose(Array(many.reversed()),2_000_000)
check(reversed.selected==large.selected && reversed.deferred==large.deferred,"stable order")
do{_=try choose([near,near],asset.triangles);fatalError("duplicate")}
catch V15ParkingFramePlan.Fault.identity{}
print("V15_PARKING_DRAW_BUDGET PASS selected=\(large.selected.count) deferred=\(large.deferred.count) triangles=\(large.triangles)")

let emptyAccounting=V15ParkingFrameAccounting(plan:hidden)
let emptyProof=emptyAccounting.completedFrame(current:world,actualFrame:19,gpuCompleted:true,
    visibleSlots:[slot.id],currentDisplay:[display])
check(emptyProof?.valid==true && emptyProof?.rendered.isEmpty==true,"explicit empty completed frame")
check(emptyAccounting.completedFrame(current:world,actualFrame:19,gpuCompleted:false,
    visibleSlots:[slot.id],currentDisplay:[display])==nil,"no completion differs from empty")
var validAccounting=V15ParkingFrameAccounting(plan:plan)
validAccounting.record(id:slot.id,triangles:asset.triangles,transparentPass:false)
validAccounting.record(id:slot.id,triangles:0,transparentPass:true)
let proof=validAccounting.completedFrame(current:world,actualFrame:19,gpuCompleted:true,
    visibleSlots:[slot.id],currentDisplay:[display])
check(proof?.rendered.count==1 && proof?.valid==true,"complete visible membership")
print("V15_PARKING_COMPLETED_MEMBERSHIP PASS")
