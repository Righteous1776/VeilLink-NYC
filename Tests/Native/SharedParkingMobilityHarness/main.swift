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
