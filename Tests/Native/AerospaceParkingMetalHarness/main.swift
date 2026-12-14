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


// Cross-batch regression with all four real original source draw plans.
// Positions, native-world and GPU completion outcomes below are explicit
// synthetic fixtures. This is not a real primary-map or Metal pixel test.
do{
    let identities=models.compactMap{
        V15ParkingMetalPack.sourceIdentity(asset:$0.asset,residentBytes:$0.plan.residentBytes+12)
    }
    check(identities.count==4 && Set(identities.map(\.family))==Set(V15ParkingFamily.allCases),"exact four source identities")
    check(identities.reduce(0){$0+$1.triangles}==197470,"unchanged original triangles")
    check(identities.reduce(0){$0+$1.residentBytes}==64871872,"unchanged original resident census")
    let fixtures=V15ParkingFamily.allCases.enumerated().map{index,family in
        V15ParkingSlot(id:"chain-\(index)",parcel:"fixture-map-\(index)",family:family,
            cell:.init(x:40+index,z:40),
            model:.init(x:Double((40+index)*64+16),y:2,z:2576),
            access:.init(x:Double((40+index)*64+22),y:2,z:2576),
            refreshSeconds:10,heading:0)
    }
    let catalog=V15ParkingCatalog(schema:1,worldRevision:revision,slots:fixtures)
    let world=V15ParkingWorldEvidence(revision:revision,epoch:12,
        expandedCells:Set(fixtures.map(\.cell)),admittedSlots:Set(fixtures.map(\.id)))
    var owner=try V15ParkingOwnerSession(catalog:catalog,world:world)
    let bridgeWorld=V15ParkingMobilityBridge.World(revision:revision,epoch:12)
    var mobility=V10MobilityState()
    mobility.request(.walk)
    check(mobility.resolve(.walk,generation:mobility.generation,decision:.accept,heading:0),"chain walk")
    var driver=V15FixedVehicleOwnerDriver()
    var totalRides=0
    for (index,slot) in fixtures.enumerated(){
        let original=models.first{$0.asset.family==slot.family}!
        let source=identities.first{$0.family==slot.family}!
        let base=UInt64(100+index*300)
        let seconds=Double(index*100)
        let scope=UInt64(index+1)
        let generation=owner.registry.display.first{$0.id==slot.id}!.generation
        func access(_ tick:UInt64,_ time:Double,visible:Bool=true,clear:Bool=true)->V15ParkingOwnerAccess{
            .init(world:world,scope:scope,tick:tick,gameSeconds:time,resident:[slot.cell],
                  drawable:[slot.id],confirmedVisible:visible ? [slot.id]:[],
                  clearance:clear ? [slot.id]:[],sharedHeadroom:source.residentBytes)
        }
        func visitor(_ tick:UInt64,_ time:Double)->V15ParkingVisitor{
            .init(epoch:world.epoch,frame:tick,position:slot.access,onFoot:true,outdoors:true,gameSeconds:time)
        }
        func completed(_ tick:UInt64,full:Bool=true,gpu:Bool=true)throws->V15ParkingCompletedFrame?{
            let selection=try V15ParkingDrawSelection.choose(display:owner.registry.display.filter{$0.id==slot.id},
                assets:[original.asset],originX:slot.access.x,originZ:slot.access.z,budget:source.triangles)
            check(selection.selected.count==1 && selection.triangles==source.triangles,"intact render plan")
            let plan=try V15ParkingFramePlan.prepare(current:world,frame:tick,
                display:selection.selected,assets:[original.asset],residentCells:[slot.cell],
                visibleSlots:[slot.id],originX:slot.access.x,originZ:slot.access.z,
                triangleBudget:source.triangles)
            let opaque=original.plan.opaque.reduce(0){$0+$1.primitive.triangles}
            let transparent=original.plan.transparent.reduce(0){$0+$1.primitive.triangles}
            check(opaque+transparent==source.triangles,"real source plan accounting")
            var accounting=V15ParkingFrameAccounting(plan:plan)
            accounting.record(id:slot.id,triangles:opaque,transparentPass:false)
            if full{accounting.record(id:slot.id,triangles:transparent,transparentPass:true)}
            return accounting.completedFrame(current:world,actualFrame:tick,gpuCompleted:gpu,
                visibleSlots:[slot.id],currentDisplay:owner.registry.display)
        }
        let initial=try owner.step(access:access(base,seconds),visitor:visitor(base,seconds),completions:[])
        check(initial.hints.isEmpty,"new scope requires proof")
        let missingPass=try completed(base+1,full:false)
        let failedGPU=try completed(base+1,gpu:false)
        check(missingPass==nil && failedGPU==nil,"partial or failed GPU cannot authorize")
        let notShown=try owner.step(access:access(base+1,seconds+1),visitor:visitor(base+1,seconds+1),completions:[])
        check(notShown.hints.isEmpty,"no fixture completion no hint")
        let exact=try completed(base+2)!
        let accepted=try owner.step(access:access(base+2,seconds+2),visitor:visitor(base+2,seconds+2),
            completions:[],completedFrame:exact)
        check(accepted.hints.count==1 && accepted.hints[0].id==slot.id,"source proof reaches exact slot")
        let blocked=try owner.step(access:access(base+3,seconds+3,clear:false),visitor:visitor(base+3,seconds+3),completions:[])
        check(blocked.hints.isEmpty,"current collision gate required")
        let available=try owner.step(access:access(base+4,seconds+4),visitor:visitor(base+4,seconds+4),completions:[])
        check(available.hints.count==1,"clearance returns")
        let request=V15FixedVehicleRequest(scope:scope,presentationFrame:base+4,slotID:slot.id,
            instanceGeneration:generation,mobilityGeneration:mobility.generation,observedAt:seconds+4)
        let wrong=V15FixedVehicleSourceIdentity(family:slot.family,packSHA256:source.packSHA256,
            sourceSHA256:source.sourceSHA256,indexSHA256:source.indexSHA256,
            geometrySHA256:source.geometrySHA256,triangles:source.triangles-1,residentBytes:source.residentBytes)
        check(!V15ParkingMetalPack.qualifiesSource(wrong),"reduced geometry not qualified")
        let tooSmall=V15FixedVehicleSourceIdentity(family:slot.family,packSHA256:source.packSHA256,
            sourceSHA256:source.sourceSHA256,indexSHA256:source.indexSHA256,
            geometrySHA256:source.geometrySHA256,triangles:source.triangles,residentBytes:source.residentBytes-1)
        check(!V15ParkingMetalPack.qualifiesSource(tooSmall),"reduced resource census not qualified")
        let evidence=V15FixedVehicleSceneEvidence(world:bridgeWorld,parcel:slot.parcel,slotID:slot.id,
            family:slot.family,generation:generation,frame:base+4,controllerRevision:revision,
            sceneReady:true,controllerReady:true,entryClear:true,exitContractReady:true,source:source)
        let prepared=V15FixedVehicleAdmission.prepare(request:request,scope:scope,now:seconds+4,
            current:bridgeWorld,registry:owner.registry,visitor:visitor(base+4,seconds+4),
            mobilityGeneration:mobility.generation,walking:true,passengerFree:true,evidence:evidence)!
        let result=owner.transactRegistry{registry in
            driver.begin(prepared,observer:slot.access,
                claim:{try V15ParkingMobilityBridge.claim(registry:&registry,mobility:&mobility,
                    entry:prepared.entry,visitor:visitor(base+4,seconds+4),current:bridgeWorld)},
                attach:{drive in drive.source==source && drive.binding.family==slot.family},
                rollback:{token in try V15ParkingMobilityBridge.rollback(registry:&registry,mobility:&mobility,owner:token,current:bridgeWorld)})
        }
        check(result == .started,"one source-bound owner")
        let token=driver.drive!.owner
        let occupied=V15FixedVehicleMapIndex.make(world:world,display:owner.registry.display,
            tick:base+4,gameSeconds:seconds+4)!
        check(occupied.markers.first{$0.id==slot.id}?.state == .occupied,"atlas observes claim")
        check(owner.registry.nearby(visitor(base+4,seconds+4)).isEmpty,"occupied vehicle unavailable to pedestrians")
        func live(_ tick:UInt64,_ asset:V15FixedVehicleSourceIdentity?)->V15FixedVehicleLiveEvidence{
            .init(owner:token,scope:scope,frame:tick,controllerRevision:revision,sceneReady:true,source:asset)
        }
        check(driver.step(scope:scope,frame:base+5,seconds:0.1,owner:token,axes:.init(),
            evidence:live(base+5,nil)) == .suspended,"active scene cannot omit original model")
        check(driver.step(scope:scope,frame:base+6,seconds:0.1,owner:token,axes:.init(),
            evidence:live(base+6,wrong)) == .suspended,"active scene cannot substitute source")
        check(driver.step(scope:scope,frame:base+7,seconds:0.1,owner:token,axes:.init(),
            evidence:live(base+7,source)) == .running,"matching source scene resumes")
        for delta in 8...25{
            let tick=base+UInt64(delta)
            check(driver.step(scope:scope,frame:tick,seconds:0.1,owner:token,
                axes:.init(x:0.2,positive:1),evidence:live(tick,source)) == .running,"game controller step")
        }
        check(driver.drive!.frame.distance>0,"dedicated game controller produced motion")
        let moved=driver.drive!.frame.distance
        let wrongSource=identities.first{$0.family != source.family}!
        check(driver.step(scope:scope,frame:base+26,seconds:0.1,owner:token,axes:.init(positive:1),
            evidence:live(base+26,wrongSource)) == .suspended,"cross-family source substitution rejected")
        check(driver.drive!.frame.distance==moved,"suspended scene does not move")
        _=driver.step(scope:scope,frame:base+27,seconds:0.1,owner:token,axes:.init(),evidence:live(base+27,source))
        for delta in 28...180{
            let tick=base+UInt64(delta)
            _=driver.step(scope:scope,frame:tick,seconds:0.1,owner:token,
                axes:.init(negative:1),evidence:live(tick,source))
        }
        check(driver.drive!.stopped,"abstract game controller stopped")
        let witness=V15FixedVehicleReturnWitness(live:live(base+180,source),walkPose:slot.access,
            gameSeconds:seconds+20,groundReady:true,collisionClear:true)
        let returnRequest=V15FixedVehicleReturnRequest(owner:token,scope:scope,observedAt:seconds+20)
        let finish=owner.transactRegistry{registry in
            driver.finish(request:returnRequest,scope:scope,frame:base+180,now:seconds+20,
                observer:slot.access,gameSeconds:seconds+20,witness:witness,
                commit:{exit in try V15ParkingMobilityBridge.returnRide(registry:&registry,mobility:&mobility,exit:exit,current:bridgeWorld)},
                detach:{_ in})
        }
        check(finish == .returned && mobility.externalOwner==nil,"owner returns to original point")
        let waiting=V15FixedVehicleMapIndex.make(world:world,display:owner.registry.display,
            tick:base+180,gameSeconds:seconds+20)!
        check(waiting.markers.first{$0.id==slot.id}?.state == .refreshing,"atlas observes refresh")
        let refreshed=try owner.step(access:access(base+181,seconds+30),visitor:visitor(base+181,seconds+30),completions:[])
        check(refreshed.hints.isEmpty,"fresh instance needs fresh render")
        let restored=owner.registry.display.first{$0.id==slot.id}!
        check(restored.slot==slot && restored.generation==generation+1,"same fixed map point new instance")
        let stale=try owner.step(access:access(base+182,seconds+31),visitor:visitor(base+182,seconds+31),
            completions:[],completedFrame:exact)
        check(stale.hints.isEmpty,"stale old instance GPU result")
        let newCompletion=try completed(base+183)!
        let final=try owner.step(access:access(base+183,seconds+32),visitor:visitor(base+183,seconds+32),
            completions:[],completedFrame:newCompletion)
        check(final.hints.first?.generation==generation+1,"new complete source proof")
        totalRides+=1
        print("V15_FIXED_SOURCE_CHAIN",slot.family.rawValue,"triangles=\(source.triangles)",
              "resident=\(source.residentBytes)","fixtureRide=PASS")
    }
    check(totalRides==4 && !driver.active && mobility.externalOwner==nil,"four cross-batch fixture rides")
    print("V15_FIXED_SOURCE_CHAIN PASS families=4 triangles=197470 resident=64871872 primaryMapAdmitted=false actualGPU=false")
}
