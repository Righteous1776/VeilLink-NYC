import Foundation

func check(_ value:@autoclosure ()->Bool,_ message:String){
    precondition(value(),message)
}
// Portable verifier. Apple's live loader uses CryptoKit directly.
func digest(_ data:Data)->String{
    let url=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer{try? FileManager.default.removeItem(at:url)}
    do {
        try data.write(to:url)
        let task=Process(),pipe=Pipe()
        task.executableURL=URL(fileURLWithPath:"/usr/bin/sha256sum")
        task.arguments=[url.path]
        task.standardOutput=pipe
        try task.run()
        let bytes=pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        guard task.terminationStatus==0 else{return ""}
        return String(decoding:bytes,as:UTF8.self).split(separator:" ").first.map(String.init) ?? ""
    }catch{return ""}
}
guard CommandLine.arguments.count==2 else{fatalError("pack path")}
let root=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
let models=try V15ParkingMetalPack.open(root:root,digest:digest)
check(models.count==4,"four source assets")
var triangles=0,bytes=0
for model in models{
    let plan=model.plan
    let count=(plan.opaque+plan.transparent).reduce(0){$0+$1.primitive.triangles}
    check(count==model.asset.triangles,"all original triangles in draw plan")
    check(model.fit.v.allSatisfy(\.isFinite),"finite root fit")
    triangles+=count;bytes+=plan.residentBytes+12
    print("V15_PARKING_METAL_MODEL",model.asset.id,count,
          "opaqueDraws=\(plan.opaque.count)","transparentDraws=\(plan.transparent.count)",
          "resident=\(plan.residentBytes+12)")
}
check(triangles==197470,"source triangle census")
check(bytes<=V15ParkingMetalPack.packBudget,"budget")
do{_=try V15ParkingMetalPack.read(root,path:"../asset-envelopes.json",cap:1024);fatalError("path accepted")}
catch V15ParkingMetalPack.Fault.invalid {}
do{_=try V15ParkingMetalPack.open(root:root,digest:{_ in String(repeating:"0",count:64)});fatalError("forged digest accepted")}
catch V15ParkingMetalPack.Fault.invalid {}
print("V15_PARKING_METAL_PLAN PASS models=\(models.count) triangles=\(triangles) resident=\(bytes)")

let costs=models.map{V15ParkingResidencyPlan.Cost(family:$0.asset.family!,bytes:$0.plan.residentBytes+12)}
let requested:[V15ParkingFamily]=[.passenger,.service,.shuttle,.freighter]
let full=try V15ParkingResidencyPlan.choose(costs:costs,requested:requested,headroom:V15ParkingMetalPack.packBudget)
check(full.selected==requested && full.deferred.isEmpty && full.residentBytes==bytes,"full intact residency")
let one=try V15ParkingResidencyPlan.choose(costs:costs,requested:requested,headroom:16*1024*1024)
check(one.selected==[.passenger] && one.deferred==[.service,.shuttle,.freighter],"16 MiB selective residency")
let two=try V15ParkingResidencyPlan.choose(costs:costs,requested:requested,headroom:32*1024*1024)
check(two.selected==[.passenger,.service] && two.deferred==[.shuttle,.freighter],"32 MiB selective residency")
let zero=try V15ParkingResidencyPlan.choose(costs:costs,requested:requested,headroom:0)
check(zero.selected.isEmpty && zero.residentBytes==0 && zero.deferred==requested,"zero headroom")
do{_=try V15ParkingResidencyPlan.choose(costs:costs,requested:[.service,.service],headroom:100);fatalError("duplicate request")}
catch V15ParkingResidencyPlan.Fault.invalid{}
do{_=try V15ParkingResidencyPlan.choose(costs:costs,requested:requested,headroom:-1);fatalError("negative headroom")}
catch V15ParkingResidencyPlan.Fault.invalid{}
print("V15_PARKING_RESIDENCY PASS full=\(full.residentBytes) 16MiB=\(one.residentBytes) 32MiB=\(two.residentBytes)")

let inbox=V15ParkingCompletionInbox<Int>()
check(!inbox.offer(scope:1,frame:1,value:1),"reject unscoped reply")
check(inbox.open(scope:1),"open scope")
check(inbox.offer(scope:1,frame:10,value:10),"current completion")
check(!inbox.offer(scope:1,frame:9,value:9),"late frame")
check(inbox.offer(scope:1,frame:11,value:11),"newer completion replaces old")
check(inbox.take(scope:1)==11 && inbox.take(scope:1)==nil,"bounded consume once")
inbox.discardThrough(scope:1,frame:15)
check(!inbox.offer(scope:1,frame:14,value:14),"suspended GPU reply rejected")
check(inbox.offer(scope:1,frame:16,value:16),"fresh frame")
check(inbox.open(scope:2) && inbox.take(scope:2)==nil,"scope change clears pending")
check(!inbox.offer(scope:1,frame:100,value:100),"retired scope rejected")
inbox.close()
check(!inbox.open(scope:2) && inbox.open(scope:3),"closed scope cannot reopen")
check(inbox.offer(scope:3,frame:1,value:1),"fresh scope")
inbox.discardThrough(scope:2,frame:UInt64.max)
check(inbox.take(scope:3)==1,"old scope cannot erase new completion")
check(inbox.offer(scope:3,frame:3,value:3),"new frame")
inbox.discardThrough(scope:3,frame:2)
check(inbox.take(scope:3)==3,"older discard cannot erase newer reply")
inbox.discardThrough(scope:3,frame:4)
check(!inbox.offer(scope:3,frame:4,value:4),"same-scope fence retained")
check(inbox.open(scope:4),"next epoch")
inbox.discardThrough(scope:3,frame:UInt64.max)
check(inbox.offer(scope:4,frame:1,value:1),"old high water does not poison new scope")
print("V15_PARKING_SCOPE_FENCE PASS")
let cell=V15ParkingCell(x:12,z:12),revision=String(repeating:"a",count:64)
let asset=models[0].asset
let point=V15ParkingPoint(x:780,y:1,z:780)
let slot=V15ParkingSlot(id:"scene-fixture",parcel:"fixture",family:asset.family!,cell:cell,model:point,access:point,refreshSeconds:30,heading:0)
let display=V15ParkingDisplay(slot:slot,availability:.parked,generation:1)
let world=V15ParkingWorldEvidence(revision:revision,epoch:1,expandedCells:[cell],admittedSlots:[slot.id])
let snapshot=V15ParkingSceneSnapshot(world:world,display:[display],candidateDrawSlots:[slot.id],sharedHeadroom:16*1024*1024)
check(snapshot.valid && snapshot.wanted(resident:[cell],originX:780,originZ:780).count==1,"fixture snapshot")
check(snapshot.wanted(resident:[],originX:780,originZ:780).isEmpty,"unresident slot")
check(snapshot.wanted(resident:[cell],originX:0,originZ:0).isEmpty,"outside draw range")
let denied=V15ParkingSceneSnapshot(world:.init(revision:revision,epoch:1,expandedCells:[cell],admittedSlots:[]),display:[display],candidateDrawSlots:[slot.id],sharedHeadroom:0)
check(!denied.valid && denied.wanted(resident:[cell],originX:780,originZ:780).isEmpty,"no world admission")
let occupied=V15ParkingDisplay(slot:slot,availability:.occupied(.init(slotID:slot.id,epoch:1,serial:1)),generation:1)
let occupiedSnapshot=V15ParkingSceneSnapshot(world:world,display:[occupied],candidateDrawSlots:[slot.id],sharedHeadroom:16*1024*1024)
check(occupiedSnapshot.wanted(resident:[cell],originX:780,originZ:780).isEmpty,"owned instance excluded")
print("V15_PARKING_WORLD_RENDER_CONTRACT PASS")

var owner=try V15ParkingOwnerSession(catalog:.init(schema:1,worldRevision:revision,slots:[slot]),world:world)
func access(_ scope:UInt64,_ tick:UInt64,_ visible:Set<String>=[slot.id],_ residents:Set<V15ParkingCell>=[cell],_ clearance:Set<String>=[slot.id])->V15ParkingOwnerAccess {
    .init(world:world,scope:scope,tick:tick,gameSeconds:Double(tick),resident:residents,
          drawable:[slot.id],confirmedVisible:visible,clearance:clearance,sharedHeadroom:16*1024*1024)
}
func visitor(_ tick:UInt64)->V15ParkingVisitor {
    .init(epoch:world.epoch,frame:tick,position:point,onFoot:true,outdoors:true,gameSeconds:Double(tick))
}
func receipt(_ tick:UInt64,_ generation:UInt64=1)->V15ParkingRendered {
    .init(slotID:slot.id,epoch:world.epoch,frame:tick,worldRevision:revision,originalModel:true,generation:generation)
}
let initial=try owner.step(access:access(1,1),visitor:visitor(1),completions:[receipt(1)])
check(initial.hints.isEmpty && initial.acceptedCompletions==0,"new scope refuses old reply")
let confirmed=try owner.step(access:access(1,2),visitor:visitor(2),completions:[receipt(2)])
check(confirmed.hints.count==1 && confirmed.acceptedCompletions==1,"context hint with current presentation")
let noClearance=try owner.step(access:access(1,3,[slot.id],[cell],[]),visitor:visitor(3),completions:[])
check(noClearance.hints.isEmpty,"clearance removed")
let invisible=try owner.step(access:access(1,4,[]),visitor:visitor(4),completions:[receipt(4)])
check(invisible.hints.isEmpty && invisible.acceptedCompletions==0,"not visible")
let reappear=try owner.step(access:access(1,5),visitor:visitor(5),completions:[receipt(4)])
check(reappear.hints.isEmpty && reappear.acceptedCompletions==0,"new proof required, late invisible frame rejected")
let unloaded=try owner.step(access:access(1,6,[slot.id],[]),visitor:visitor(6),completions:[receipt(6)])
check(unloaded.scene.candidateDrawSlots.isEmpty && unloaded.hints.isEmpty,"unloaded")
owner.suspend()
let late=try owner.step(access:access(1,7),visitor:visitor(7),completions:[receipt(6)])
check(late.hints.isEmpty,"suspended frame fence")
let fresh=try owner.step(access:access(1,8),visitor:visitor(8),completions:[receipt(8)])
check(fresh.hints.count==1,"fresh frame after suspension")
let nextScope=try owner.step(access:access(2,9),visitor:visitor(9),completions:[receipt(8)])
check(nextScope.hints.isEmpty,"scope transition")
do{_=try owner.step(access:access(1,10),visitor:visitor(10),completions:[]);fatalError("old scope accepted")}
catch V15ParkingOwnerSession.Fault.staleScope{}
let expired=try owner.step(access:access(2,200),visitor:visitor(200),completions:[receipt(10)])
check(expired.hints.isEmpty,"expired completion")
let future=try owner.step(access:access(2,201),visitor:visitor(201),completions:[receipt(202)])
check(future.hints.isEmpty,"future completion")
print("V15_PARKING_OWNER_SESSION PASS")

var hud=V15ParkingHUDGate()
let hudHint=V15ParkingInteractionHint(id:slot.id,generation:1,family:slot.family,distance:1.25)
func hudSample(_ scope:UInt64,_ frame:UInt64,_ time:Double,_ hints:[V15ParkingInteractionHint])->V15ParkingHUDObservation{
    .init(scope:scope,frame:frame,observedAt:time,hints:hints)
}
check(hud.accept(hudSample(1,10,100,[hudHint]),currentScope:1),"HUD first qualified receipt")
check(hud.visible(now:100.3,currentScope:1,eligible:true)==[hudHint],"HUD current hint")
check(hud.visible(now:100.9,currentScope:1,eligible:true).isEmpty,"HUD TTL")
check(hud.visible(now:100.2,currentScope:1,eligible:false).isEmpty,"HUD modal disabled")
check(hud.visible(now:100.2,currentScope:2,eligible:true).isEmpty,"HUD scope mismatch")
check(!hud.accept(hudSample(1,9,100.3,[hudHint]),currentScope:1),"HUD reordered frame")
check(hud.accept(hudSample(1,11,100.4,[]),currentScope:1),"HUD empty invalidates")
check(!hud.accept(hudSample(1,10,100.5,[hudHint]),currentScope:1),"HUD stale cannot resurrect")
check(hud.visible(now:100.5,currentScope:1,eligible:true).isEmpty,"HUD remains cleared")
check(hud.accept(hudSample(2,1,101,[hudHint]),currentScope:2),"HUD new scope")
check(!hud.accept(hudSample(1,500,101.1,[hudHint]),currentScope:2),"HUD old epoch")
check(!hud.accept(hudSample(2,2,101.2,[hudHint,hudHint]),currentScope:2),"HUD duplicate slot")
let far=V15ParkingInteractionHint(id:slot.id,generation:1,family:slot.family,distance:10)
check(!hud.accept(hudSample(2,3,101.3,[far]),currentScope:2),"HUD out of range")
check(!hud.accept(hudSample(2,4,Double.nan,[hudHint]),currentScope:2),"HUD invalid timestamp")
print("V15_PARKING_HUD_GATE PASS")

var batchOwner=try V15ParkingOwnerSession(catalog:.init(schema:1,worldRevision:revision,slots:[slot]),world:world)
func batch(_ tick:UInt64,_ rendered:[V15ParkingRendered])->V15ParkingCompletedFrame {
    .init(revision:revision,epoch:world.epoch,frame:tick,rendered:rendered)
}
_ = try batchOwner.step(access:access(1,1),visitor:visitor(1),completions:[])
let b2=try batchOwner.step(access:access(1,2),visitor:visitor(2),completions:[],completedFrame:batch(2,[receipt(2)]))
check(b2.hints.count==1,"completed rendered")
let b3=try batchOwner.step(access:access(1,3),visitor:visitor(3),completions:[])
check(b3.hints.count==1,"missing GPU result is not empty frame")
let b4=try batchOwner.step(access:access(1,4),visitor:visitor(4),completions:[],completedFrame:batch(4,[]))
check(b4.hints.isEmpty,"explicit empty frame withdraws hint")
let b5=try batchOwner.step(access:access(1,5),visitor:visitor(5),completions:[],completedFrame:batch(2,[receipt(2)]))
check(b5.hints.isEmpty,"older batch cannot restore")
let b6=try batchOwner.step(access:access(1,6),visitor:visitor(6),completions:[],completedFrame:batch(6,[receipt(6)]))
check(b6.hints.count==1,"new frame restores")
let b7=try batchOwner.step(access:access(1,7),visitor:visitor(7),completions:[],completedFrame:batch(4,[]))
check(b7.hints.count==1,"old empty batch cannot clear new frame")
do{
    _=try batchOwner.step(access:access(1,8),visitor:visitor(8),completions:[],completedFrame:batch(8,[receipt(7)]))
    fatalError("mismatched batch accepted")
}catch V15ParkingOwnerSession.Fault.invalidAccess{}
print("V15_PARKING_OWNER_COMPLETED_MEMBERSHIP PASS")
