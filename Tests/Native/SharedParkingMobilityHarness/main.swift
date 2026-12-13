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
