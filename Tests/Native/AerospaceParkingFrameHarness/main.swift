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
