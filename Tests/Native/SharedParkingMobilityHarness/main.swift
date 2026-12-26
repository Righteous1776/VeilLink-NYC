import Foundation
func check(_ value:@autoclosure ()->Bool,_ label:String){precondition(value(),label)}
let revision=String(repeating:"a",count:64)
let cell=V15ParkingCell(x:12,z:12)
let slot=V15ParkingSlot(id:"fictional-slot",parcel:"fixture",family:.service,cell:cell,
    model:.init(x:780,y:8,z:780),access:.init(x:785,y:8,z:780),refreshSeconds:30,heading:0)
let catalog=V15ParkingCatalog(schema:1,worldRevision:revision,slots:[slot])
var registry=try V15ParkingRegistry(catalog:catalog)
let world=V15ParkingMobilityBridge.World(revision:revision,epoch:1)
try registry.qualify(.init(revision:revision,epoch:1,expandedCells:[cell],admittedSlots:[slot.id]))
var mobility=V10MobilityState()
mobility.request(.walk)
check(mobility.resolve(.walk,generation:mobility.generation,decision:.accept,heading:0),"walk ready")
func visitor(_ frame:UInt64,_ seconds:Double)->V15ParkingVisitor{
    .init(epoch:1,frame:frame,position:slot.access,onFoot:true,outdoors:true,gameSeconds:seconds)
}
func entry(_ frame:UInt64,_ instance:UInt64,_ generation:UInt64,ready:Bool=true)->V15ParkingMobilityBridge.Entry{
    .init(world:world,slotID:slot.id,instanceGeneration:instance,mobilityGeneration:generation,frame:frame,
          modelReady:ready,clearanceReady:true,outdoor:true,passengerFree:true)
}
func render(_ frame:UInt64,_ generation:UInt64)throws{
    try registry.acceptRendered(.init(slotID:slot.id,epoch:1,frame:frame,worldRevision:revision,
        originalModel:true,generation:generation))
}
try render(10,1)
let original=mobility.generation
do{_ = try V15ParkingMobilityBridge.claim(registry:&registry,mobility:&mobility,
    entry:entry(10,1,original,ready:false),visitor:visitor(10,0),current:world);fatalError("invalid entry accepted")}
catch V15ParkingMobilityBridge.Fault.invalidEntry{}
check(registry.activeLease==nil && mobility.externalOwner==nil && mobility.generation==original,"failed preflight atomic")
mobility.move(1,1,mode:.walk)
let owner=try V15ParkingMobilityBridge.claim(registry:&registry,mobility:&mobility,
    entry:entry(10,1,original),visitor:visitor(10,0),current:world)
check(registry.activeLease?.serial==owner.serial && mobility.externalOwner==owner,"same owner token")
check(mobility.effectiveInput == .zero,"entry releases touch")
check(!mobility.checkpointAllowed,"no legacy save of external owner")
let heldGeneration=mobility.generation
mobility.request(.sedan,roadFamily:1)
mobility.move(1,1,mode:.walk)
mobility.sampleController(.init(x:1,z:1,gas:1),mode:.walk,dt:0.016)
mobility.cancelPending()
check(mobility.pending==nil && mobility.externalOwner==owner && mobility.generation==heldGeneration,"ordinary request cannot steal owner")
check(mobility.effectiveInput == .zero && mobility.effectiveLift==0,"legacy controls blocked")
do{_ = try V15ParkingMobilityBridge.claim(registry:&registry,mobility:&mobility,
    entry:entry(10,1,original),visitor:visitor(10,0),current:world);fatalError("double claim")}
catch V15ParkingMobilityBridge.Fault.playerBusy{}
try V15ParkingMobilityBridge.rollback(registry:&registry,mobility:&mobility,owner:owner,current:world)
check(mobility.externalOwner==nil && registry.activeLease==nil && mobility.active == .walk,"rollback restores pedestrian")
check(registry.display[0].generation==2,"rollback needs new render proof")
mobility.sampleController(.init(x:1,z:1),mode:.walk,dt:0.016)
check(mobility.effectiveInput == .zero,"held controller not armed after exit")
mobility.sampleController(.init(),mode:.walk,dt:0.016)
mobility.sampleController(.init(x:1,z:1),mode:.walk,dt:0.016)
check(mobility.effectiveInput != .zero,"neutral rearm")
try render(12,2)
let second=try V15ParkingMobilityBridge.claim(registry:&registry,mobility:&mobility,
    entry:entry(12,2,mobility.generation),visitor:visitor(12,1),current:world)
check(second != owner,"new instance identity")
func exit(_ token:V15ExternalMobilityOwner,clear:Bool)->V15ParkingMobilityBridge.Exit{
    .init(world:world,owner:token,frame:14,gameSeconds:2,walkPose:slot.access,
          stopped:true,groundReady:true,collisionClear:clear)
}
do{try V15ParkingMobilityBridge.returnRide(registry:&registry,mobility:&mobility,
    exit:exit(second,clear:false),current:world);fatalError("obstructed exit")}
catch V15ParkingMobilityBridge.Fault.invalidExit{}
check(mobility.externalOwner==second && registry.activeLease != nil,"rejected exit atomic")
do{try V15ParkingMobilityBridge.returnRide(registry:&registry,mobility:&mobility,
    exit:exit(owner,clear:true),current:world);fatalError("stale owner")}
catch V15ParkingMobilityBridge.Fault.wrongOwner{}
do{try V15ParkingMobilityBridge.returnRide(registry:&registry,mobility:&mobility,
    exit:exit(second,clear:true),current:.init(revision:revision,epoch:2));fatalError("stale world")}
catch V15ParkingMobilityBridge.Fault.staleWorld{}
try V15ParkingMobilityBridge.returnRide(registry:&registry,mobility:&mobility,exit:exit(second,clear:true),current:world)
check(mobility.externalOwner==nil && registry.activeLease==nil,"return commit")
check(registry.display[0].availability == .waiting(until:32),"fixed refresh starts after return")
try registry.advance(gameSeconds:32)
check(registry.display[0].generation==3,"single new instance")
check(registry.nearby(visitor(20,32)).isEmpty,"fresh render evidence required")
V15ParkingMobilityBridge.invalidate(registry:&registry,mobility:&mobility)
check(registry.display.isEmpty && mobility.externalOwner==nil,"world retirement")
print("V15_SHARED_MOBILITY_PARKING PASS atomic claim/return, identity, control isolation, refresh, stale epochs")


// Delayed GPU completion across claim/return cannot overwrite legal saves.
do{
    var state=V10MobilityState()
    state.request(.walk)
    check(state.resolve(.walk,generation:state.generation,decision:.accept,heading:0),"fence fixture walk")
    let before=state.checkpointFence
    check(before.accepts(before) && before.accepts(nil),"legacy before external session")
    let token=V15ExternalMobilityOwner(slotID:"fixture",revision:revision,epoch:1,serial:1,instanceGeneration:1)
    check(state.claimExternal(token,expectedGeneration:state.generation),"external fence claim")
    let occupied=state.checkpointFence
    check(!occupied.accepts(before) && !occupied.accepts(occupied),"occupied writes blocked")
    check(state.releaseExternal(token),"external fence release")
    let returned=state.checkpointFence
    check(returned.accepts(returned) && !returned.accepts(before) && !returned.accepts(occupied) && !returned.accepts(nil),"late receipts blocked")
    check(state.claimExternal(token,expectedGeneration:state.generation),"second fixture claim")
    check(state.retireExternal(token),"retirement")
    check(state.externalOwner==nil && state.externalRecoveryRequired && !state.legacyControlsAllowed,"retirement is not valid exit")
    check(!state.checkpointFence.accepts(returned),"retired world persistence blocked")
    state.request(.sedan);state.move(1,1,mode:.walk);state.sampleController(.init(x:1,z:1),mode:.walk,dt:0.016)
    check(state.pending==nil && state.effectiveInput == .zero,"retired world legacy input blocked")
    check(!state.claimExternal(token,expectedGeneration:state.generation),"retirement cannot acquire new lease")
    print("V15_SHARED_MOBILITY_FENCE PASS delayed GPU receipt and world retirement")
}


do{
    var state=V10MobilityState()
    state.request(.walk)
    check(state.resolve(.walk,generation:state.generation,decision:.accept,heading:0),"input fixture walk")
    let token=V15ExternalMobilityOwner(slotID:"input-fixture",revision:revision,epoch:1,serial:1,instanceGeneration:1)
    let stale=V15ExternalMobilityOwner(slotID:"input-fixture",revision:revision,epoch:1,serial:2,instanceGeneration:2)
    let neutral=V15ExternalInputAxes(), held=V15ExternalInputAxes(x:0.6,y:-0.4,u:0.3,v:0.2,positive:0.8,negative:0)
    func frame(_ sequence:UInt64,_ time:Double,_ axes:V15ExternalInputAxes,
               source:V15ExternalInputSource = .controller,owner:V15ExternalMobilityOwner=token)->V15ExternalInputFrame{
        .init(owner:owner,source:source,serial:sequence,time:time,axes:axes)
    }
    check(state.claimExternal(token,expectedGeneration:state.generation),"input claim")
    check(!state.submitExternalInput(frame(1,1,held),now:1),"held pad cannot arm")
    check(!state.submitExternalInput(frame(2,1,neutral,owner:stale),now:1),"wrong token rejected")
    check(state.submitExternalInput(frame(2,1.01,neutral),now:1.01),"neutral arms")
    check(state.submitExternalInput(frame(3,1.02,held),now:1.02),"current sample")
    check(state.externalAxes(owner:token,now:1.03)==held,"exact input snapshot")
    check(state.effectiveInput == .zero && state.driveCommand.gas==0,"legacy isolation")
    check(!state.submitExternalInput(frame(4,1.03,neutral,source:.touch),now:1.03),"no competing touch")
    check(!state.submitExternalInput(frame(3,1.03,neutral),now:1.03),"duplicate sequence")
    check(!state.submitExternalInput(frame(4,1.01,neutral),now:1.03),"time rollback")
    check(!state.submitExternalInput(frame(4,1.5,neutral),now:1.03),"future frame")
    check(state.externalAxes(owner:stale,now:1.03)==neutral,"wrong owner reads neutral")
    check(state.externalAxes(owner:token,now:1.28)==neutral,"timeout")
    check(!state.submitExternalInput(frame(4,1.28,held),now:1.28),"timeout requires neutral")
    check(state.submitExternalInput(frame(5,1.29,neutral),now:1.29),"timeout rearm")
    check(state.submitExternalInput(frame(6,1.30,held),now:1.30),"armed after timeout")
    check(state.releaseExternalInput(owner:token,source:.controller,serial:7,now:1.31),"release source")
    check(!state.submitExternalInput(frame(6,1.32,held),now:1.32),"late input after release")
    check(state.submitExternalInput(frame(8,1.32,neutral,source:.touch),now:1.32),"touch owns after neutral")
    check(state.submitExternalInput(frame(9,1.33,held,source:.touch),now:1.33),"touch active")
    state.interruptExternalController(now:1.335)
    check(state.externalAxes(owner:token,now:1.336)==held,"legacy pad release preserves external touch")
    state.interruptExternalInput(now:1.34)
    check(state.externalAxes(owner:token,now:1.35)==neutral,"modal interruption")
    check(!state.submitExternalInput(frame(10,1.33,neutral,source:.touch),now:1.35),"delayed sample cannot rearm")
    check(state.submitExternalInput(frame(10,1.35,neutral,source:.touch),now:1.35),"fresh neutral")
    check(!state.submitExternalInput(frame(11,1.36,.init(x:.nan),source:.touch),now:1.36),"nan rejected")
    check(!state.submitExternalInput(frame(11,1.36,.init(x:2),source:.touch),now:1.36),"range rejected")
    check(state.releaseExternal(token),"return input owner")
    check(state.externalAxes(owner:token,now:1.37)==neutral,"released neutral")
    check(state.claimExternal(stale,expectedGeneration:state.generation),"new instance")
    check(!state.submitExternalInput(frame(12,1.38,held),now:1.38),"old instance rejected")
    check(state.submitExternalInput(frame(1,1.38,neutral,owner:stale),now:1.38),"new sequence starts")
    check(state.retireExternal(stale),"retired instance")
    check(!state.submitExternalInput(frame(2,1.39,neutral,owner:stale),now:1.39),"retired input rejected")
    print("V15_SHARED_EXTERNAL_INPUT PASS token, source, neutral, freshness, sequence and lifecycle")
}


// All sources share one sequence floor, but disconnects are source scoped.
// The presentation barrier must survive repeated background samples.
do{
    let token=V15ExternalMobilityOwner(slotID:"local-input",revision:revision,epoch:7,serial:1,instanceGeneration:1)
    let zero=V15ExternalInputAxes(),held=V15ExternalInputAxes(x:0.5,y:0.3)
    var gate=V15ExternalInputGate()
    gate.bind(token)
    check(gate.submitLocal(owner:token,source:.touch,axes:zero,now:2),"local touch neutral")
    check(gate.submitLocal(owner:token,source:.touch,axes:held,now:2.01),"local touch active")
    for i in 1...12{
        let now=2.01+Double(i)/120
        gate.interrupt(source:.controller,now:now)
        check(gate.axes(owner:token,now:now)==held,"unrelated controller release")
        check(!gate.submitLocal(owner:token,source:.controller,axes:zero,now:now),"no controller takeover")
    }
    check(gate.releaseLocal(owner:token,source:.touch,now:2.12),"local touch release")
    check(!gate.submit(.init(owner:token,source:.touch,serial:2,time:2.13,axes:held),now:2.13),"explicit replay below shared floor")
    check(gate.submitLocal(owner:token,source:.controller,axes:zero,now:2.13),"controller rearm")
    check(gate.submitLocal(owner:token,source:.controller,axes:held,now:2.14),"controller held")
    gate.interrupt(source:.controller,now:2.15)
    check(gate.axes(owner:token,now:2.15)==zero,"controller disconnect")
    check(!gate.submitLocal(owner:token,source:.controller,axes:held,now:2.16),"disconnect neutral required")
    gate.setPresentationActive(false,now:2.17)
    for i in 0...60{
        let now=2.18+Double(i)/60
        check(!gate.submitLocal(owner:token,source:.touch,axes:zero,now:now),"suspended neutral cannot arm")
        check(!gate.submitLocal(owner:token,source:.controller,axes:held,now:now),"suspended held rejected")
        check(gate.axes(owner:token,now:now)==zero,"suspended axes neutral")
    }
    gate.setPresentationActive(true,now:3.3)
    check(!gate.submit(.init(owner:token,source:.touch,serial:100,time:3.2,axes:zero),now:3.3),"pre-resume packet rejected")
    check(!gate.submitLocal(owner:token,source:.controller,axes:held,now:3.31),"resume needs neutral")
    check(gate.submitLocal(owner:token,source:.controller,axes:zero,now:3.32),"resume rearm")
    check(gate.submitLocal(owner:token,source:.controller,axes:held,now:3.33),"resume active")
    gate.setPresentationActive(false,now:3.34)
    gate.bind(token)
    check(!gate.submitLocal(owner:token,source:.touch,axes:zero,now:3.35),"bind cannot bypass background barrier")
    print("V15_SHARED_INPUT_PRESENTATION PASS source-scoped disconnect, shared local serial, background barrier")
}


// Actual controller producer mapping and idle-source transfer.
do{
    let owner=V15ExternalMobilityOwner(slotID:"pad-route",revision:revision,epoch:8,serial:1,instanceGeneration:1)
    var gate=V15ExternalInputGate()
    gate.bind(owner)
    let neutral=V14PadReadout(),held=V14PadReadout(lx:0.7,ly:-0.4,rx:0.3,ry:0.2,lt:0.1,rt:0.8,buttons:[])
    check(V15ExternalPadSample.axes(.init(buttons:.a),requireNeutral:true)==nil,"digital held cannot prime")
    check(V15ExternalPadSample.axes(held,requireNeutral:true)==nil,"analog held cannot prime")
    let zero=V15ExternalPadSample.axes(neutral,requireNeutral:true)!
    check(zero.neutral,"physical neutral")
    check(gate.submitLocal(owner:owner,source:.controller,axes:zero,now:4),"idle pad")
    let axes=V15ExternalPadSample.axes(held,requireNeutral:false)!
    check(axes.valid && axes.x>0 && axes.y>0 && axes.positive>axes.negative,"conditioned six-axis mapping")
    check(gate.submitLocal(owner:owner,source:.controller,axes:axes,now:4.01),"pad active")
    check(!gate.submitLocal(owner:owner,source:.touch,axes:zero,now:4.02),"active pad remains exclusive")
    check(gate.submitLocal(owner:owner,source:.controller,axes:zero,now:4.03),"pad neutral")
    check(gate.submitLocal(owner:owner,source:.touch,axes:zero,now:4.04),"touch acquires idle pad")
    check(gate.submitLocal(owner:owner,source:.touch,axes:axes,now:4.05),"touch holds")
    for i in 1...8{
        let t=4.05+Double(i)/60
        check(!gate.submitLocal(owner:owner,source:.controller,axes:zero,now:t),"idle pad cannot steal touch")
        gate.interrupt(source:.controller,now:t)
        check(gate.axes(owner:owner,now:t)==axes,"touch survives controller polling")
    }
    check(gate.releaseLocal(owner:owner,source:.touch,now:4.20),"touch releases")
    check(!gate.submitLocal(owner:owner,source:.controller,axes:axes,now:4.21),"new physical neutral required")
    check(gate.submitLocal(owner:owner,source:.controller,axes:zero,now:4.22),"pad neutral after touch")
    print("V15_SHARED_PAD_ROUTE PASS conditioned game input and idle handoff")
}


// Every delivered parking family resolves to the same stable controller
// ID, with no wheel choice or synthetic spawn. These are fixture parcels,
// not claims of main-world placement or production admission.
check(V15FixedVehicleBinding.complete,"all current parking/controller family IDs match")
check(V15FixedVehicleBinding.supported.count==V15ParkingFamily.allCases.count,"no omitted family")
let fixedSlots=V15ParkingFamily.allCases.enumerated().map{index,family in
    V15ParkingSlot(id:"fixed-\(index)",parcel:"fixture-\(index)",family:family,
        cell:.init(x:20+index,z:20),
        model:.init(x:Double((20+index)*64+10),y:8,z:1290),
        access:.init(x:Double((20+index)*64+15),y:8,z:1290),
        refreshSeconds:10,heading:0)
}
let fixedCatalog=V15ParkingCatalog(schema:1,worldRevision:revision,slots:fixedSlots)
check(fixedCatalog.valid,"four fictional map fixtures")
let fixedWorld=V15ParkingMobilityBridge.World(revision:revision,epoch:9)
let fixedEvidence=V15ParkingWorldEvidence(revision:revision,epoch:9,
    expandedCells:Set(fixedSlots.map(\.cell)),admittedSlots:Set(fixedSlots.map(\.id)))
var fixedRegistry=try V15ParkingRegistry(catalog:fixedCatalog)
try fixedRegistry.qualify(fixedEvidence)
func scene(_ slot:V15ParkingSlot,generation:UInt64=1,frame:UInt64=10,
           ready:Bool=true,parcel:String?=nil)->V15FixedVehicleSceneEvidence{
    .init(world:fixedWorld,parcel:parcel ?? slot.parcel,slotID:slot.id,family:slot.family,
          generation:generation,frame:frame,controllerRevision:revision,
          sceneReady:ready,controllerReady:ready,entryClear:ready,exitContractReady:ready)
}
let none=V15FixedVehicleCoverage.inspect(catalog:fixedCatalog,display:fixedRegistry.display,
    world:fixedWorld,frame:10,evidence:[])!
check(none.allFamiliesAuthored && none.readyFamilies==0,"asset and world slots alone are not controllers")
let all=V15FixedVehicleCoverage.inspect(catalog:fixedCatalog,display:fixedRegistry.display,
    world:fixedWorld,frame:10,evidence:fixedSlots.map{scene($0)})!
check(all.readyFamilies==4,"all four fixture controller receipts")
check(V15FixedVehicleCoverage.inspect(catalog:fixedCatalog,display:fixedRegistry.display,
    world:fixedWorld,frame:10,evidence:[scene(fixedSlots[0]),scene(fixedSlots[0])])==nil,"duplicate slot evidence rejected")
let staleCoverage=V15FixedVehicleCoverage.inspect(catalog:fixedCatalog,display:fixedRegistry.display,
    world:fixedWorld,frame:11,evidence:fixedSlots.map{scene($0)})!
check(staleCoverage.readyFamilies==0,"old controller readiness never counts")

var fixedMobility=V10MobilityState()
fixedMobility.request(.walk)
check(fixedMobility.resolve(.walk,generation:fixedMobility.generation,decision:.accept,heading:0),"fixed walk fixture")
for (index,slot) in fixedSlots.enumerated(){
    let tick=UInt64(20+index*200)
    let seconds=Double(index*30)
    try fixedRegistry.advance(gameSeconds:seconds)
    let row=fixedRegistry.display.first{$0.id==slot.id}!
    try fixedRegistry.acceptRendered(.init(slotID:slot.id,epoch:9,frame:tick,worldRevision:revision,
        originalModel:true,generation:row.generation))
    let visitor=V15ParkingVisitor(epoch:9,frame:tick,position:slot.access,onFoot:true,outdoors:true,gameSeconds:seconds)
    let request=V15FixedVehicleRequest(scope:3,presentationFrame:tick,slotID:slot.id,
        instanceGeneration:row.generation,mobilityGeneration:fixedMobility.generation,observedAt:seconds)
    func prepare(_ receipt:V15FixedVehicleSceneEvidence,walking:Bool=true,free:Bool=true,
                 visitor value:V15ParkingVisitor?=nil,now:Double?=nil)->V15FixedVehicleAdmission.Prepared?{
        V15FixedVehicleAdmission.prepare(request:request,scope:3,now:now ?? seconds,
            current:fixedWorld,registry:fixedRegistry,visitor:value ?? visitor,
            mobilityGeneration:fixedMobility.generation,walking:walking,passengerFree:free,evidence:receipt)
    }
    let evidence=scene(slot,generation:row.generation,frame:tick)
    check(prepare(scene(slot,generation:row.generation,frame:tick,ready:false))==nil,"controller not ready")
    check(prepare(scene(slot,generation:row.generation,frame:tick,parcel:"wrong-map"))==nil,"wrong map")
    check(prepare(scene(slot,generation:row.generation,frame:tick-1))==nil,"stale scene")
    check(prepare(evidence,walking:false)==nil && prepare(evidence,free:false)==nil,"exclusive player")
    check(prepare(evidence,now:seconds+1)==nil,"stale HUD")
    let remote=V15ParkingVisitor(epoch:9,frame:tick,position:.init(x:0,y:8,z:0),onFoot:true,outdoors:true,gameSeconds:seconds)
    check(prepare(evidence,visitor:remote)==nil,"remote acquisition rejected")
    let prepared=prepare(evidence)!
    let owner=try V15ParkingMobilityBridge.claim(registry:&fixedRegistry,mobility:&fixedMobility,
        entry:prepared.entry,visitor:visitor,current:fixedWorld)
    check(owner.slotID==slot.id && fixedMobility.externalOwner==owner,"fixed slot exact lease")
    var session=try V15FixedVehicleDriveSession(prepared:prepared,owner:owner)
    check(session.frame.ride.rawValue==slot.family.rawValue,"exact dedicated game controller")
    try session.advance(owner:owner,frame:tick+1,seconds:0.1,axes:.init(positive:1),sceneReady:true)
    check(session.frame.speed==0,"held input cannot arm new session")
    try session.advance(owner:owner,frame:tick+2,seconds:0.1,axes:.init(),sceneReady:true)
    for step in 3...30{
        try session.advance(owner:owner,frame:tick+UInt64(step),seconds:0.1,
            axes:.init(x:0.3,positive:1),sceneReady:true)
    }
    check(session.frame.speed>0 && session.frame.distance>0,"actual isolated game motion")
    check(session.returnEvidence(world:fixedWorld,frame:tick+30,gameSeconds:seconds+3,
        walkPose:slot.access,groundReady:true,collisionClear:true)==nil,"moving return rejected")
    let prior=session.frame
    try session.advance(owner:owner,frame:tick+31,seconds:0.1,axes:.init(),sceneReady:false)
    check(session.paused && session.frame.distance==prior.distance,"missing scene suspends")
    do{
        try session.advance(owner:owner,frame:tick+31,seconds:0.1,axes:.init(),sceneReady:true)
        fatalError("duplicate simulation step")
    }catch V15FixedVehicleDriveSession.Fault.staleTick{}
    try session.advance(owner:owner,frame:tick+32,seconds:0.1,axes:.init(),sceneReady:true)
    for step in 33...150{
        try session.advance(owner:owner,frame:tick+UInt64(step),seconds:0.1,
            axes:.init(negative:1),sceneReady:true)
    }
    check(session.stopped,"stopped game controller")
    check(session.returnEvidence(world:fixedWorld,frame:tick+151,gameSeconds:seconds+15,
        walkPose:slot.access,groundReady:true,collisionClear:true)==nil,"future frame cannot authorize a walk return")
    check(session.returnEvidence(world:fixedWorld,frame:tick+150,gameSeconds:seconds+15,
        walkPose:slot.access,groundReady:false,collisionClear:true)==nil,"missing return contact")
    let exit=session.returnEvidence(world:fixedWorld,frame:tick+150,gameSeconds:seconds+15,
        walkPose:slot.access,groundReady:true,collisionClear:true)!
    try V15ParkingMobilityBridge.returnRide(registry:&fixedRegistry,mobility:&fixedMobility,exit:exit,current:fixedWorld)
    check(fixedMobility.externalOwner==nil && fixedRegistry.activeLease==nil,"shared return committed")
    let waiting=fixedRegistry.display.first{$0.id==slot.id}!
    check(waiting.availability == .waiting(until:seconds+25),"same slot refresh")
    try fixedRegistry.advance(gameSeconds:seconds+25)
    let refreshed=fixedRegistry.display.first{$0.id==slot.id}!
    check(refreshed.slot==slot && refreshed.generation==row.generation+1,"same point new instance")
    check(refreshed.availability == .parked,"refresh exactly one fixed instance")
}
var requestGate=V15FixedVehicleRequestGate()
let pending=V15FixedVehicleRequest(scope:8,presentationFrame:1,slotID:fixedSlots[0].id,
    instanceGeneration:1,mobilityGeneration:1,observedAt:100)
check(requestGate.offer(pending,currentScope:8,now:100),"single request")
check(!requestGate.offer(pending,currentScope:8,now:100),"duplicate request")
check(requestGate.take(currentScope:8,now:100)==pending,"consume once")
check(requestGate.take(currentScope:8,now:100)==nil,"cannot replay")
check(!requestGate.offer(pending,currentScope:8,now:100),"consumed frame floor")
requestGate.invalidate(scope:9)
check(!requestGate.offer(pending,currentScope:9,now:100),"scope invalidation")
print("V15_FIXED_VEHICLE_CONTRACT PASS all source families, scene/slot/proximity identity, shared ownership, isolated game motion, same-point refresh")


// Owner-driver integration exercises the same transaction interface
// called by SimulationHost, with explicit fixture scene callbacks.
do{
    let slot=fixedSlots[0]
    var registry=try V15ParkingRegistry(catalog:fixedCatalog)
    try registry.qualify(fixedEvidence)
    var mobility=V10MobilityState()
    mobility.request(.walk)
    check(mobility.resolve(.walk,generation:mobility.generation,decision:.accept,heading:0),"driver fixture walk")
    var driver=V15FixedVehicleOwnerDriver()
    func preflight(frame:UInt64,generation:UInt64,seconds:Double)throws->(V15FixedVehicleAdmission.Prepared,V15ParkingVisitor){
        try registry.advance(gameSeconds:seconds)
        try registry.acceptRendered(.init(slotID:slot.id,epoch:9,frame:frame,worldRevision:revision,
            originalModel:true,generation:generation))
        let visitor=V15ParkingVisitor(epoch:9,frame:frame,position:slot.access,onFoot:true,outdoors:true,gameSeconds:seconds)
        let request=V15FixedVehicleRequest(scope:3,presentationFrame:frame,slotID:slot.id,
            instanceGeneration:generation,mobilityGeneration:mobility.generation,observedAt:seconds)
        let prepared=V15FixedVehicleAdmission.prepare(request:request,scope:3,now:seconds,
            current:fixedWorld,registry:registry,visitor:visitor,
            mobilityGeneration:mobility.generation,walking:true,passengerFree:true,
            evidence:scene(slot,generation:generation,frame:frame))!
        return (prepared,visitor)
    }
    let (failed,firstVisitor)=try preflight(frame:10,generation:1,seconds:0)
    let rollback=driver.begin(failed,observer:slot.access,
        claim:{try V15ParkingMobilityBridge.claim(registry:&registry,mobility:&mobility,
            entry:failed.entry,visitor:firstVisitor,current:fixedWorld)},
        attach:{_ in false},
        rollback:{owner in try V15ParkingMobilityBridge.rollback(registry:&registry,mobility:&mobility,
            owner:owner,current:fixedWorld)})
    check(rollback == .rolledBack && !driver.active,"scene attach rejection rolls back")
    check(registry.activeLease==nil && mobility.externalOwner==nil,"no orphaned lease")
    check(registry.display.first{$0.id==slot.id}?.generation==2,"new render proof after rollback")
    let (prepared,visitor)=try preflight(frame:12,generation:2,seconds:1)
    let accepted=driver.begin(prepared,observer:slot.access,
        claim:{try V15ParkingMobilityBridge.claim(registry:&registry,mobility:&mobility,
            entry:prepared.entry,visitor:visitor,current:fixedWorld)},
        attach:{drive in drive.slot==slot},
        rollback:{_ in fatalError("unexpected rollback")})
    check(accepted == .started && driver.active,"owner-side attach")
    let token=driver.drive!.owner
    func live(_ frame:UInt64,scope:UInt64=3,ready:Bool=true,
              revision value:String=revision)->V15FixedVehicleLiveEvidence{
        .init(owner:token,scope:scope,frame:frame,controllerRevision:value,sceneReady:ready)
    }
    check(driver.step(scope:3,frame:13,seconds:0.1,owner:token,axes:.init(positive:1),
                      evidence:live(13)) == .running,"held input neutral")
    check(driver.drive!.stopped,"no movement before neutral")
    check(driver.step(scope:3,frame:14,seconds:0.1,owner:token,axes:.init(),
                      evidence:live(14)) == .running,"neutral owner")
    check(driver.step(scope:3,frame:15,seconds:0.1,owner:token,axes:.init(positive:1),
                      evidence:live(14)) == .suspended,"stale scene freezes game")
    check(driver.drive!.stopped,"stale proof no movement")
    check(driver.step(scope:3,frame:16,seconds:0.1,owner:token,axes:.init(),
                      evidence:live(16,scope:2)) == .suspended,"wrong presentation scope")
    check(driver.step(scope:3,frame:17,seconds:0.1,owner:token,axes:.init(),
                      evidence:live(17,revision:String(repeating:"b",count:64))) == .suspended,"controller changed")
    check(driver.step(scope:3,frame:18,seconds:0.1,owner:token,axes:.init(),
                      evidence:live(18)) == .running,"fresh neutral")
    let witness=V15FixedVehicleReturnWitness(live:live(18),walkPose:slot.access,gameSeconds:2,
        groundReady:true,collisionClear:true)
    let request=V15FixedVehicleReturnRequest(owner:token,scope:3,observedAt:10)
    check(driver.status(scope:3,frame:18,evidence:live(18),witness:witness,
                        observer:slot.access,gameSeconds:2)?.canReturn==true,"qualified return UI")
    let remote=V15ParkingPoint(x:slot.access.x+50,y:slot.access.y,z:slot.access.z)
    let remoteWitness=V15FixedVehicleReturnWitness(live:live(18),walkPose:remote,gameSeconds:2,
        groundReady:true,collisionClear:true)
    check(driver.finish(request:request,scope:3,frame:18,now:10,observer:remote,
        gameSeconds:2,witness:remoteWitness,commit:{_ in fatalError("remote return")},
        detach:{_ in fatalError("remote detach")}) == .rejected,"no remote observer return")
    check(driver.finish(request:request,scope:3,frame:18,now:11,observer:slot.access,
        gameSeconds:2,witness:witness,commit:{_ in fatalError("expired return")},
        detach:{_ in fatalError("expired detach")}) == .rejected,"expired return request")
    enum TestFault:Error{case rejected}
    check(driver.finish(request:request,scope:3,frame:18,now:10,observer:slot.access,
        gameSeconds:2,witness:witness,commit:{_ in throw TestFault.rejected},
        detach:{_ in fatalError("failed commit must retain scene")}) == .rejected,"return transaction failure")
    check(driver.active && mobility.externalOwner==token,"failed return retains owner")
    let future=V15FixedVehicleReturnWitness(live:live(19),walkPose:slot.access,gameSeconds:2,
        groundReady:true,collisionClear:true)
    check(driver.status(scope:3,frame:19,evidence:live(19),witness:future,
        observer:slot.access,gameSeconds:2)==nil,"unstepped frame cannot publish status")
    check(driver.finish(request:request,scope:3,frame:19,now:10,observer:slot.access,
        gameSeconds:2,witness:future,commit:{_ in fatalError("future frame return")},
        detach:{_ in fatalError("future frame detach")}) == .rejected,"unstepped frame cannot return")
    let sameTickNewScope=live(18,scope:4)
    check(driver.step(scope:4,frame:18,seconds:0,owner:token,axes:.init(positive:1),
        evidence:sameTickNewScope) == .rejected && driver.drive!.paused,"same tick cannot arm new scope")
    check(driver.step(scope:3,frame:19,seconds:0.1,owner:token,axes:.init(),
        evidence:live(19)) == .rejected,"retired scope cannot step even with newer traffic tick")
    let resumed=live(19,scope:4)
    check(driver.step(scope:4,frame:19,seconds:0.1,owner:token,axes:.init(),
        evidence:resumed) == .running,"fresh neutral frame resumes same owner")
    let resumedWitness=V15FixedVehicleReturnWitness(live:resumed,walkPose:slot.access,gameSeconds:2,
        groundReady:true,collisionClear:true)
    check(driver.status(scope:3,frame:19,evidence:live(19),witness:future,
        observer:slot.access,gameSeconds:2)==nil,"retired scope cannot publish status")
    let resumedRequest=V15FixedVehicleReturnRequest(owner:token,scope:4,observedAt:10)
    var detached=0
    let returned=driver.finish(request:resumedRequest,scope:4,frame:19,now:10,observer:slot.access,
        gameSeconds:2,witness:resumedWitness,
        commit:{exit in try V15ParkingMobilityBridge.returnRide(registry:&registry,mobility:&mobility,
            exit:exit,current:fixedWorld)},
        detach:{owner in check(owner==token,"exact detach owner");detached+=1})
    check(returned == .returned && detached==1 && !driver.active,"committed return detaches once")
    check(registry.activeLease==nil && mobility.externalOwner==nil,"original mobility restored")
    check(registry.display.first{$0.id==slot.id}?.availability == .waiting(until:12),"fixed refresh")
    var gate=V15FixedVehicleReturnGate()
    check(!gate.offer(request,scope:3,owner:nil,now:10),"no return without lease")
    check(gate.offer(request,scope:3,owner:token,now:10),"one return request")
    check(!gate.offer(request,scope:3,owner:token,now:10),"duplicate pending return")
    check(gate.take(scope:4,owner:token,now:10)==nil && gate.pending==nil,"scope invalidates return")
    check(gate.offer(request,scope:3,owner:token,now:10),"new return request")
    check(gate.take(scope:3,owner:token,now:10)==request,"consume return once")
    check(gate.take(scope:3,owner:token,now:10)==nil,"no repeated return")
    print("V15_FIXED_VEHICLE_OWNER PASS attach rollback, exact live scope, stale scene freeze, no remote return, atomic detach and refresh")
}


// Touch is another producer of the exact same generic game input gate.
// It cannot steal an actively held pad, survive a replaced instance,
// or leave held axes behind after an interrupted gesture.
do{
    let token=V15ExternalMobilityOwner(slotID:"fixed-touch",revision:revision,epoch:1,serial:1,instanceGeneration:1)
    let replaced=V15ExternalMobilityOwner(slotID:"fixed-touch",revision:revision,epoch:1,serial:2,instanceGeneration:2)
    var source=V15FixedVehicleTouchSource()
    var gate=V15ExternalInputGate()
    gate.bind(token)
    var now=1.0
    func submit(_ owner:V15ExternalMobilityOwner,_ axes:V15ExternalInputAxes)->Bool{
        gate.submitLocal(owner:owner,source:.touch,axes:axes,now:now)
    }
    check(gate.submitLocal(owner:token,source:.controller,axes:.init(),now:now),"pad neutral")
    now+=0.01
    check(gate.submitLocal(owner:token,source:.controller,axes:.init(positive:0.8),now:now),"active pad")
    check(!source.bind(token,eligible:true,prime:submit),"touch cannot steal held pad")
    check(source.held.isEmpty && !source.armed && source.owner==nil,"rejected touch remains idle and retryable")
    now+=0.01
    check(gate.submitLocal(owner:token,source:.controller,axes:.init(),now:now),"pad idle")
    check(source.bind(token,eligible:true,prime:submit),"neutral touch acquires idle pad")
    now+=0.01
    check(source.set(.positive,pressed:true,owner:token,eligible:true,submit:submit),"game forward touch")
    check(source.set(.left,pressed:true,owner:token,eligible:true,submit:submit),"combined touch")
    check(source.axes.positive==1 && source.axes.x == -1,"combined axes")
    check(source.set(.right,pressed:true,owner:token,eligible:true,submit:submit),"opposing touch")
    check(source.axes.x==0,"opposing cancel")
    check(source.set(.left,pressed:false,owner:token,eligible:true,submit:submit),"release one direction")
    check(source.axes.x==1,"other direction retained")
    for i in 1...30{
        now=1.04+Double(i)/60
        check(source.refresh(owner:token,eligible:true,submit:submit),"held touch refresh")
        check(gate.axes(owner:token,now:now)==source.axes,"shared input source exact")
    }
    check(!source.refresh(owner:replaced,eligible:true,submit:submit),"old touch cannot move new instance")
    check(!source.refresh(owner:token,eligible:false,submit:submit),"modal blocks refresh")
    check(gate.releaseLocal(owner:token,source:.touch,now:now),"release active touch")
    source.reset()
    check(source.axes.neutral && source.held.isEmpty,"complete local reset")
    check(gate.axes(owner:token,now:now).neutral,"shared release neutral")
    gate.bind(replaced)
    check(!source.bind(replaced,eligible:false,prime:submit),"unqualified scene cannot arm")
    check(source.bind(replaced,eligible:true,prime:submit),"new instance neutral")
    check(!source.set(.positive,pressed:true,owner:token,eligible:true,submit:submit),"stale gesture rejected")
    check(source.axes.neutral,"new instance unaffected")
    print("V15_FIXED_VEHICLE_TOUCH PASS exact owner, neutral handoff, opposing gestures, modal cancellation and instance replacement")
}


// The UI lifecycle and the actual simulation scene are independent input
// barriers. No UI foreground event can grant a lost controller scene.
do{
    let token=V15ExternalMobilityOwner(slotID:"scene-barrier",revision:revision,epoch:9,serial:1,instanceGeneration:1)
    var state=V10MobilityState()
    state.request(.walk)
    check(state.resolve(.walk,generation:state.generation,decision:.accept,heading:0),"scene fixture walk")
    check(state.claimExternal(token,expectedGeneration:state.generation),"scene owner")
    let held=V15ExternalInputAxes(x:0.4,positive:0.9),zero=V15ExternalInputAxes()
    check(state.externalScene(owner:token,active:false,now:1),"close scene")
    check(!state.submitLocalExternalInput(owner:token,source:.controller,axes:zero,now:1.01),"missing scene cannot prime")
    state.externalPresentation(active:false,now:1.02)
    state.externalPresentation(active:true,now:1.03)
    check(!state.submitLocalExternalInput(owner:token,source:.controller,axes:zero,now:1.04),"UI cannot reopen missing scene")
    check(state.externalScene(owner:token,active:true,now:1.05),"actual scene recovers")
    check(!state.submitLocalExternalInput(owner:token,source:.controller,axes:held,now:1.06),"held after scene recovery rejected")
    check(state.submitLocalExternalInput(owner:token,source:.controller,axes:zero,now:1.07),"neutral after scene recovery")
    check(state.submitLocalExternalInput(owner:token,source:.controller,axes:held,now:1.08),"ready scene active")
    check(state.externalAxes(owner:token,now:1.09)==held,"ready axes")
    state.externalPresentation(active:false,now:1.1)
    check(state.externalScene(owner:token,active:false,now:1.11),"lost scene while backgrounded")
    check(state.externalScene(owner:token,active:true,now:1.12),"scene recovers while backgrounded")
    check(!state.submitLocalExternalInput(owner:token,source:.touch,axes:zero,now:1.13),"scene cannot reopen background input")
    state.externalPresentation(active:true,now:1.14)
    check(!state.submitExternalInput(.init(owner:token,source:.controller,serial:100,time:1.13,axes:zero),now:1.15),"pre-resume packet rejected")
    check(state.submitLocalExternalInput(owner:token,source:.touch,axes:zero,now:1.16),"fresh touch neutral")
    check(state.submitLocalExternalInput(owner:token,source:.touch,axes:held,now:1.17),"fresh touch")
    let other=V15ExternalMobilityOwner(slotID:token.slotID,revision:revision,epoch:9,serial:2,instanceGeneration:2)
    check(!state.externalScene(owner:other,active:false,now:1.18),"stale owner cannot close current scene")
    check(state.externalAxes(owner:token,now:1.18)==held,"stale owner leaves axes intact")
    check(state.externalScene(owner:token,active:false,now:1.19),"exact owner closes")
    check(state.externalAxes(owner:token,now:1.2)==zero,"lost scene neutral")
    check(state.releaseExternal(token),"release")
    check(!state.externalScene(owner:token,active:true,now:1.21),"released owner cannot reopen")
    print("V15_FIXED_SCENE_INPUT PASS independent scene/UI barriers and current owner")
}

// Fresh completed presentation must match the exact contextual hint frame;
// no stale UI callback can resurrect a released or replaced vehicle.
do{
    let slot=fixedSlots[0]
    let owner=V15ExternalMobilityOwner(slotID:slot.id,revision:revision,epoch:9,serial:1,instanceGeneration:1)
    let replacement=V15ExternalMobilityOwner(slotID:slot.id,revision:revision,epoch:9,serial:2,instanceGeneration:2)
    let motion=V15AerospaceMotion(ride:.baggageTractor).frame
    func status(_ scope:UInt64,_ frame:UInt64,_ token:V15ExternalMobilityOwner=owner,
                ready:Bool=true,canReturn:Bool=true)->V15FixedVehicleStatus{
        .init(owner:token,scope:scope,frame:frame,family:.service,motion:motion,
              sceneReady:ready,canReturn:canReturn)
    }
    var mailbox=V15FixedVehiclePresentationMailbox()
    let parked=V15FixedVehiclePresentationReceipt(scope:1,frame:10,observedAt:20,
        readySlots:[slot.id],status:nil)
    check(mailbox.accept(parked,currentScope:1,owner:nil),"completed nearby vehicle")
    check(mailbox.canEnter(slot:slot.id,scope:1,now:20.1,presentationFrame:10),"exact entry frame")
    check(!mailbox.canEnter(slot:slot.id,scope:1,now:20.1,presentationFrame:11),"wrong hint frame")
    check(!mailbox.canEnter(slot:slot.id,scope:1,now:21,presentationFrame:10),"stale hint")
    check(!mailbox.accept(parked,currentScope:1,owner:nil),"duplicate completion")
    let occupied=V15FixedVehiclePresentationReceipt(scope:1,frame:11,observedAt:20.2,
        readySlots:[],status:status(1,11))
    check(mailbox.accept(occupied,currentScope:1,owner:owner),"matching active owner")
    check(mailbox.canReturn(owner:owner,scope:1,now:20.3),"return action")
    check(!mailbox.canReturn(owner:replacement,scope:1,now:20.3),"wrong owner no return")
    check(!mailbox.canReturn(owner:owner,scope:2,now:20.3),"wrong scope")
    check(!mailbox.canReturn(owner:owner,scope:1,now:21.1),"expired")
    let suspended=V15FixedVehiclePresentationReceipt(scope:1,frame:12,observedAt:20.4,
        readySlots:[],status:status(1,12,ready:false,canReturn:false))
    check(mailbox.accept(suspended,currentScope:1,owner:owner),"suspended status")
    check(!mailbox.canReturn(owner:owner,scope:1,now:20.5),"suspended return blocked")
    check(!mailbox.accept(occupied,currentScope:1,owner:owner),"old completion cannot reenable")
    let oldOwner=V15FixedVehiclePresentationReceipt(scope:1,frame:13,observedAt:20.6,
        readySlots:[],status:status(1,13))
    check(mailbox.accept(oldOwner,currentScope:1,owner:replacement),"consume stale owner presentation")
    check(mailbox.current(scope:1,now:20.6)==nil,"stale owner clears UI")
    let newOwner=V15FixedVehiclePresentationReceipt(scope:2,frame:1,observedAt:21,
        readySlots:[],status:status(2,1,replacement))
    check(mailbox.accept(newOwner,currentScope:2,owner:replacement),"new world scope")
    check(!mailbox.accept(oldOwner,currentScope:2,owner:replacement),"old scope blocked")
    check(mailbox.canReturn(owner:replacement,scope:2,now:21.1),"new owner")
    let empty=V15FixedVehiclePresentationReceipt(scope:2,frame:2,observedAt:21.2,
        readySlots:[],status:nil)
    check(mailbox.accept(empty,currentScope:2,owner:replacement),"consume lost scene")
    check(mailbox.current(scope:2,now:21.2)==nil,"missing active scene revokes UI")
    let refreshed=V15FixedVehiclePresentationReceipt(scope:2,frame:3,observedAt:21.3,
        readySlots:[slot.id],status:nil)
    check(mailbox.accept(refreshed,currentScope:2,owner:nil),"new parked presentation")
    check(mailbox.canEnter(slot:slot.id,scope:2,now:21.4,presentationFrame:3),"same point new receipt")
    let invalid=V15FixedVehiclePresentationReceipt(scope:2,frame:4,observedAt:21.5,
        readySlots:[slot.id],status:status(2,4,replacement))
    check(!mailbox.accept(invalid,currentScope:2,owner:replacement),"simultaneous parked/occupied status invalid")
    // Render sequence and simulation sequence are intentionally distinct.
    var delayed=V15FixedVehiclePresentationMailbox()
    let live=V15FixedVehiclePresentationReceipt(scope:7,frame:100,observedAt:50,
        readySlots:[],status:status(7,20,replacement))
    check(delayed.accept(live,currentScope:7,owner:replacement),"independent clocks accepted")
    check(delayed.canReturn(owner:replacement,scope:7,now:50.1),"current simulation status")
    let olderSimulation=V15FixedVehiclePresentationReceipt(scope:7,frame:101,observedAt:50.2,
        readySlots:[],status:status(7,19,replacement))
    check(delayed.accept(olderSimulation,currentScope:7,owner:replacement),"consume newer GPU ID")
    check(delayed.current(scope:7,now:50.2)==nil,"regressed simulation revokes return")
    let stillOlder=V15FixedVehiclePresentationReceipt(scope:7,frame:102,observedAt:50.3,
        readySlots:[],status:status(7,18,replacement))
    check(delayed.accept(stillOlder,currentScope:7,owner:replacement),"consume another delayed frame")
    check(delayed.current(scope:7,now:50.3)==nil,"revocation does not reset simulation floor")
    let newSimulation=V15FixedVehiclePresentationReceipt(scope:7,frame:103,observedAt:50.4,
        readySlots:[],status:status(7,21,replacement))
    check(delayed.accept(newSimulation,currentScope:7,owner:replacement),"current simulation recovers")
    check(delayed.canReturn(owner:replacement,scope:7,now:50.5),"fresh controls recovered")
    let olderObservation=V15FixedVehiclePresentationReceipt(scope:7,frame:104,observedAt:50.1,
        readySlots:[],status:status(7,22,replacement))
    check(delayed.accept(olderObservation,currentScope:7,owner:replacement),"consume regressed observation")
    check(delayed.current(scope:7,now:50.5)==nil,"regressed wall clock revokes controls")
    let newScope=V15FixedVehiclePresentationReceipt(scope:8,frame:1,observedAt:51,
        readySlots:[],status:status(8,1,replacement))
    check(delayed.accept(newScope,currentScope:8,owner:replacement),"new scope resets tick floor")
    check(delayed.canReturn(owner:replacement,scope:8,now:51),"new scope current")
    print("V15_FIXED_PRESENTATION_CLOCKS PASS separate render and simulation clocks")
    print("V15_FIXED_PRESENTATION PASS exact frame, scene loss, scope, stale lease and expiry")
}


// Fixed-point map data comes from the exact admitted registry, not an
// imported asset envelope or the old wheel. It does not authorize entry.
do{
    var registry=try V15ParkingRegistry(catalog:fixedCatalog)
    try registry.qualify(fixedEvidence)
    let initial=V15FixedVehicleMapIndex.make(world:fixedEvidence,display:registry.display,tick:1,gameSeconds:0)!
    check(initial.valid && initial.markers.count==4,"all qualified fixed points")
    check(initial.markers.allSatisfy{$0.state == .parked},"initial parked state")
    check(initial.parcels(observer:.zero).count==4,"separate authored map parcels")
    for slot in fixedSlots{
        let row=initial.markers.first{$0.id==slot.id}!
        check(row.slot==slot && initial.waypoint(id:slot.id)==row.point,"exact static access coordinate")
        check(initial.parcels(observer:.zero,family:slot.family).flatMap(\.markers)==[row],"family filter exact")
    }
    check(initial.waypoint(id:"unregistered")==nil,"unknown slot has no target")
    check(initial.parcels(observer:SIMD2(.nan,0)).isEmpty,"invalid observer")
    check(V15FixedVehicleMapIndex.make(world:fixedEvidence,display:Array(registry.display.dropFirst()),tick:1,gameSeconds:0)==nil,"incomplete registry index")
    check(V15FixedVehicleMapIndex.make(world:fixedEvidence,display:registry.display+[registry.display[0]],tick:1,gameSeconds:0)==nil,"duplicate registry index")
    let slot=fixedSlots[0]
    try registry.acceptRendered(.init(slotID:slot.id,epoch:9,frame:10,worldRevision:revision,
        originalModel:true,generation:1))
    let visitor=V15ParkingVisitor(epoch:9,frame:10,position:slot.access,onFoot:true,outdoors:true,gameSeconds:0)
    let lease=try registry.claim(slotID:slot.id,visitor:visitor)
    let occupied=V15FixedVehicleMapIndex.make(world:fixedEvidence,display:registry.display,tick:10,gameSeconds:0)!
    check(occupied.markers.first{$0.id==slot.id}?.state == .occupied,"same slot occupied")
    check(occupied.parcels(observer:.zero,parkedOnly:true).flatMap(\.markers).count==3,"occupied filtered")
    check(occupied.waypoint(id:slot.id)==initial.waypoint(id:slot.id),"location static during occupation")
    try registry.returnRide(lease,gameSeconds:5)
    let waiting=V15FixedVehicleMapIndex.make(world:fixedEvidence,display:registry.display,tick:20,gameSeconds:5)!
    let marker=waiting.markers.first{$0.id==slot.id}!
    check(marker.state == .refreshing && marker.remaining(at:5)==10,"refresh game clock")
    check(marker.remaining(at:9)==6,"refresh countdown")
    check(V15FixedVehicleMapIndex.make(world:fixedEvidence,display:registry.display,tick:30,gameSeconds:15)==nil,"stale waiting registry not published")
    try registry.advance(gameSeconds:15)
    let refreshed=V15FixedVehicleMapIndex.make(world:fixedEvidence,display:registry.display,tick:30,gameSeconds:15)!
    check(refreshed.markers.first{$0.id==slot.id}?.generation==2,"refresh identity")
    check(refreshed.markers.first{$0.id==slot.id}?.state == .parked,"fixed point reappears")
    check(refreshed.waypoint(id:slot.id)==initial.waypoint(id:slot.id),"no moved spawn")
    check(registry.nearby(.init(epoch:9,frame:30,position:slot.access,onFoot:true,outdoors:true,gameSeconds:15)).isEmpty,
          "map marker alone cannot supply render evidence")
    var mailbox=V15FixedVehicleMapMailbox()
    let first=V15FixedVehicleMapReceipt(scope:1,frame:10,observedAt:100,index:initial)
    check(mailbox.accept(first,currentScope:1),"qualified map receipt")
    let captured=mailbox.capture(scope:1,now:100.5)
    check(captured==initial,"freeze map on open")
    check(mailbox.capture(scope:1,now:102)==nil,"no stale new open")
    let lost=V15FixedVehicleMapReceipt(scope:1,frame:11,observedAt:101,index:nil)
    check(mailbox.accept(lost,currentScope:1),"new invalidation")
    check(mailbox.capture(scope:1,now:101)==nil,"no unqualified map")
    check(!mailbox.accept(first,currentScope:1),"no stale resurrection")
    let next=V15FixedVehicleMapReceipt(scope:2,frame:1,observedAt:103,index:refreshed)
    check(mailbox.accept(next,currentScope:2),"new scope")
    check(mailbox.capture(scope:1,now:103)==nil,"old world scope")
    check(mailbox.capture(scope:2,now:103)==refreshed,"new map")
    check(captured==initial,"paused map snapshot immutable")
    // A delayed GPU callback can carry a newer render ID but an older
    // map snapshot. It must not resurrect an occupied or old generation.
    var delayedMap=V15FixedVehicleMapMailbox()
    check(delayedMap.accept(.init(scope:7,frame:100,observedAt:110,index:refreshed),currentScope:7),"latest map accepted")
    check(delayedMap.capture(scope:7,now:110)==refreshed,"latest generation visible")
    check(delayedMap.accept(.init(scope:7,frame:101,observedAt:110.1,index:waiting),currentScope:7),"consume old simulation map")
    check(delayedMap.capture(scope:7,now:110.1)==nil,"old refresh countdown revoked")
    check(delayedMap.accept(.init(scope:7,frame:102,observedAt:110.2,index:nil),currentScope:7),"explicit revoke")
    check(delayedMap.accept(.init(scope:7,frame:103,observedAt:110.3,index:initial),currentScope:7),"consume old generation")
    check(delayedMap.capture(scope:7,now:110.3)==nil,"nil does not reset floor")
    let regressedTime=V15FixedVehicleMapIndex(revision:refreshed.revision,worldEpoch:refreshed.worldEpoch,
        tick:refreshed.tick+1,gameSeconds:refreshed.gameSeconds-1,markers:refreshed.markers)
    check(regressedTime.valid,"valid isolated older game time fixture")
    check(delayedMap.accept(.init(scope:7,frame:104,observedAt:110.4,index:regressedTime),currentScope:7),"consume time regression")
    check(delayedMap.capture(scope:7,now:110.4)==nil,"game time cannot regress")
    let differentWorld=V15FixedVehicleMapIndex(revision:refreshed.revision,worldEpoch:refreshed.worldEpoch+1,
        tick:refreshed.tick+1,gameSeconds:refreshed.gameSeconds,markers:refreshed.markers)
    check(delayedMap.accept(.init(scope:7,frame:105,observedAt:110.5,index:differentWorld),currentScope:7),"consume world mismatch")
    check(delayedMap.capture(scope:7,now:110.5)==nil,"world epoch requires new presentation scope")
    let differentRevision=V15FixedVehicleMapIndex(revision:String(repeating:"b",count:64),worldEpoch:refreshed.worldEpoch,
        tick:refreshed.tick+1,gameSeconds:refreshed.gameSeconds,markers:refreshed.markers)
    check(delayedMap.accept(.init(scope:7,frame:106,observedAt:110.6,index:differentRevision),currentScope:7),"consume revision mismatch")
    check(delayedMap.capture(scope:7,now:110.6)==nil,"world revision cannot swap in place")
    check(delayedMap.accept(.init(scope:7,frame:107,observedAt:110.7,index:refreshed),currentScope:7),"current world recovers")
    check(delayedMap.capture(scope:7,now:110.7)==refreshed,"fresh map restored")
    check(delayedMap.accept(.init(scope:7,frame:108,observedAt:110.2,index:refreshed),currentScope:7),"consume old observation")
    check(delayedMap.capture(scope:7,now:110.8)==nil,"regressed wall time revoked")
    check(delayedMap.accept(.init(scope:8,frame:1,observedAt:111,index:differentWorld),currentScope:8),"new scope admits new world")
    check(delayedMap.capture(scope:8,now:111)==differentWorld,"new world map visible")
    print("V15_FIXED_ATLAS_CLOCKS PASS scope, world identity, time, generation and delayed callbacks")
    print("V15_FIXED_ATLAS PASS exact admitted points, family/parcel filtering, occupied/refresh states and advisory-only navigation")
}


// A parking-only teardown must never retire an unrelated main-world
// passenger owner. Conversely, the exact occupied parking lease still
// requires recovery if its world retires without a legal walking exit.
do {
    var parking=try V15ParkingRegistry(catalog:catalog)
    try parking.qualify(.init(revision:revision,epoch:1,expandedCells:[cell],admittedSlots:[slot.id]))
    var state=V10MobilityState()
    state.request(.walk)
    check(state.resolve(.walk,generation:state.generation,decision:.accept,heading:0),"shared walk ready")
    let rail=V15ExternalMobilityOwner(slotID:"rail-fixture",revision:revision,epoch:1,
                                       serial:2,instanceGeneration:1)
    check(state.claimExternal(rail,expectedGeneration:state.generation),"independent external owner")
    let generation=state.generation
    V15ParkingMobilityBridge.invalidate(registry:&parking,mobility:&state)
    check(state.externalOwner==rail && state.generation==generation &&
          !state.externalRecoveryRequired && parking.display.isEmpty,"parking teardown preserves rail")
    check(state.releaseExternal(rail),"return unrelated owner")
    try parking.qualify(.init(revision:revision,epoch:2,expandedCells:[cell],admittedSlots:[slot.id]))
    try parking.acceptRendered(.init(slotID:slot.id,epoch:2,frame:1,worldRevision:revision,
                                     originalModel:true,generation:1))
    let current=V15ParkingMobilityBridge.World(revision:revision,epoch:2)
    let visitor=V15ParkingVisitor(epoch:2,frame:1,position:slot.access,onFoot:true,outdoors:true,gameSeconds:0)
    let entry=V15ParkingMobilityBridge.Entry(world:current,slotID:slot.id,instanceGeneration:1,
        mobilityGeneration:state.generation,frame:1,modelReady:true,clearanceReady:true,outdoor:true,passengerFree:true)
    let parked=try V15ParkingMobilityBridge.claim(registry:&parking,mobility:&state,entry:entry,visitor:visitor,current:current)
    check(state.externalOwner==parked,"exact parking lease")
    V15ParkingMobilityBridge.invalidate(registry:&parking,mobility:&state)
    check(state.externalOwner==nil && state.externalRecoveryRequired && !state.checkpointAllowed,
          "matching parking teardown requires recovery")
    print("V15_SHARED_OWNER_RETIREMENT PASS scopedParking=true")
}
