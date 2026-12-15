import Foundation

func check(_ value:@autoclosure()->Bool,_ label:String) {
    precondition(value(),label)
}
func fails(_ expected:V15RailPlayerFault,_ work:()throws->Void) {
    do { try work();fatalError("expected \(expected)") }
    catch let fault as V15RailPlayerFault { check(fault==expected,"exact transaction fault") }
    catch { fatalError("unexpected \(error)") }
}

let district=try V15RailDistrict.original()
let revision=String(repeating:"f",count:64)
let registration=V15RailWorldRegistration(worldRevision:revision,routeID:district.route.id,
    routeRevision:district.route.revision,origin:.init(x:60,y:10,z:-80),yaw:0.4)
let inventory=try V15RailWorldInventory(district:district,registration:registration)
let all=inventory.memberships
var service=try V15RailWorldService(identity:"fictional-owner-test",district:district,inventory:inventory)
var sequence:UInt64=0
func advance(paused:Bool=false,qualified:Bool=true)->V15RailWorldServiceFrame? {
    sequence+=1
    let proof=V15RailWorldCoverage(worldRevision:revision,routeID:district.route.id,
        routeRevision:district.route.revision,epoch:5,frame:sequence,visual:all,contact:all)
    check(service.advance(epoch:5,frame:sequence,seconds:0.1,
                          coverage:qualified ? proof:nil,paused:paused),"owner service tick")
    return service.presentation()
}
func scope(_ frame:V15RailWorldServiceFrame,instance:UInt64=1)->V15RailPlayerScope {
    .init(revision:revision,epoch:frame.epoch,frame:frame.frame,serviceGeneration:instance)
}
let portal=V15RailCabinPortal(id:"fictional-threshold",car:0,side:1,plane:1.2,
                              longitudinal:0,halfWidth:0.5,floor:0.7,headroom:2)
let envelope=V15RailCabinWalkEnvelope(car:0,minimum:.init(x:-1.2,y:0.7,z:-5),
    maximum:.init(x:1.2,y:0.7,z:5),floorTolerance:0.04)
func access(_ frame:V15RailWorldServiceFrame,clear:Bool=true)->V15RailCabinAccessEvidence {
    .init(worldRevision:revision,service:frame.identity,portal:portal.id,epoch:frame.epoch,
          frame:frame.frame,station:frame.station,car:0,visualReady:true,
          platformContact:true,cabinContact:true,doorOpen:frame.doorsOpen,passageClear:clear)
}
func receipt(_ frame:V15RailWorldServiceFrame,ready:Bool=true)->V15RailCabinWalkReceipt {
    .init(worldRevision:revision,service:frame.identity,epoch:frame.epoch,frame:frame.frame,
          car:0,visualReady:ready,contactReady:ready)
}
func walkingMobility()->V10MobilityState {
    var state=V10MobilityState()
    state.request(.walk)
    check(state.resolve(.walk,generation:state.generation,decision:.accept,heading:0),"existing walking owner")
    return state
}
let outside=V15RailPoint(x:1.5,y:0.7,z:0)
let inside=V15RailPoint(x:0.95,y:0.7,z:0)
let initial=advance()!
let frame=initial.car(0)!
let initialPosition=frame.world(outside)!
let initialView=V15RailCabinView(eye:.init(x:1.5,y:2,z:0),target:.init(x:1.5,y:2,z:-2)).mapped(by:frame)!
var pose=V15RailPlayerPose(position:initialPosition,view:initialView)
var binding=V15RailPlayerBinding()
var mobility=walkingMobility()
let generation=mobility.generation
let initialPose=pose
let initialBinding=binding
let destination=frame.world(inside)!
check(binding.checkpointAllowed && mobility.checkpointAllowed,"ordinary walking checkpoint allowed")
fails(.busy) {
    _=try V15RailPlayerBridge.board(binding:&binding,mobility:&mobility,pose:&pose,
        destination:destination,scope:scope(initial),service:initial,portal:portal,evidence:access(initial),
        expectedMobilityGeneration:generation,ownerAvailable:false)
}
fails(.busy) {
    _=try V15RailPlayerBridge.board(binding:&binding,mobility:&mobility,pose:&pose,
        destination:destination,scope:scope(initial),service:initial,portal:portal,evidence:access(initial),
        expectedMobilityGeneration:generation+1,ownerAvailable:true)
}
fails(.unqualified) {
    _=try V15RailPlayerBridge.board(binding:&binding,mobility:&mobility,pose:&pose,
        destination:destination,scope:scope(initial),service:initial,portal:portal,evidence:access(initial,clear:false),
        expectedMobilityGeneration:generation,ownerAvailable:true)
}
fails(.unqualified) {
    _=try V15RailPlayerBridge.board(binding:&binding,mobility:&mobility,pose:&pose,
        destination:initialPosition,scope:scope(initial),service:initial,portal:portal,evidence:access(initial),
        expectedMobilityGeneration:generation,ownerAvailable:true)
}
check(pose==initialPose && binding==initialBinding && mobility.generation==generation &&
      mobility.externalOwner==nil,"all rejected claims atomic")
mobility.move(1,1,mode:.walk)
let owner=try V15RailPlayerBridge.board(binding:&binding,mobility:&mobility,pose:&pose,
    destination:destination,scope:scope(initial),service:initial,portal:portal,evidence:access(initial),
    expectedMobilityGeneration:generation,ownerAvailable:true)
check(owner==mobility.externalOwner && binding.attachment?.owner==owner,"exact existing owner")
check(owner.slotID=="rail-fictional-owner-test" && owner.instanceGeneration==1,"namespaced stable service")
check(pose.position.distance(destination)<1e-8,"no entry position snap")
check(abs(pose.view.eye.distance(pose.position)-1.3)<1e-8,"camera preserved")
check(!binding.checkpointAllowed && !mobility.checkpointAllowed,"legacy save fenced")
check(mobility.effectiveInput == .zero,"ordinary movement released")
let boarded=binding
let boardedPose=pose
let heldGeneration=mobility.generation
mobility.request(.sedan,roadFamily:1)
mobility.move(1,1,mode:.walk)
check(mobility.pending==nil && mobility.externalOwner==owner && mobility.generation==heldGeneration,
      "ordinary vehicle cannot steal passenger")
check(!mobility.submitLocalExternalInput(owner:owner,source:.touch,axes:.init(),now:0.1),
      "scene input initially closed")
fails(.replay) {
    try V15RailPlayerBridge.walk(binding:&binding,mobility:&mobility,pose:&pose,destination:inside,
        localView:nil,scope:scope(initial),service:initial,envelope:envelope,receipt:receipt(initial),
        now:0.1,contact:{_ in true})
}
let next=advance()!
let cabinEnd=V15RailPoint(x:0.95,y:0.7,z:0.3)
fails(.wrongOwner) {
    try V15RailPlayerBridge.walk(binding:&binding,mobility:&mobility,pose:&pose,destination:cabinEnd,
        localView:nil,scope:scope(next,instance:2),service:next,envelope:envelope,receipt:receipt(next),
        now:0.2,contact:{_ in true})
}
fails(.unqualified) {
    try V15RailPlayerBridge.walk(binding:&binding,mobility:&mobility,pose:&pose,destination:cabinEnd,
        localView:nil,scope:scope(next),service:next,envelope:envelope,receipt:receipt(next,ready:false),
        now:0.2,contact:{_ in true})
}
fails(.unqualified) {
    try V15RailPlayerBridge.walk(binding:&binding,mobility:&mobility,pose:&pose,destination:cabinEnd,
        localView:nil,scope:scope(next),service:next,envelope:envelope,receipt:receipt(next),
        now:0.2,contact:{abs($0.z-0.15)>0.03})
}
check(binding==boarded && pose==boardedPose && mobility.generation==heldGeneration,
      "failed walking transaction atomic")
try V15RailPlayerBridge.walk(binding:&binding,mobility:&mobility,pose:&pose,destination:cabinEnd,
    localView:nil,scope:scope(next),service:next,envelope:envelope,receipt:receipt(next),
    now:0.2,contact:{_ in true})
check(binding.attachment!.localPosition==cabinEnd,"ordinary cabin walking committed")
check(abs(pose.position.distance(boardedPose.position)-0.3)<1e-8,"same-frame walk length")
check(mobility.submitLocalExternalInput(owner:owner,source:.touch,axes:.init(),now:0.21),
      "current contact opens neutral input")
check(mobility.submitLocalExternalInput(owner:owner,source:.touch,axes:.init(x:0.5),now:0.22),
      "same owner receives ordinary movement")
check(V15RailPlayerBridge.suspend(binding:binding,mobility:&mobility,now:0.23),
      "suspend only attached owner")
check(mobility.externalAxes(owner:owner,now:0.24).neutral,"suspended input neutral")
check(!mobility.checkpointAllowed && !binding.checkpointAllowed,"suspend retains checkpoint fence")

let frozen=advance(paused:true)!
check(frozen.paused && !frozen.doorsOpen,"shared pause frame")
let frozenPose=pose
let frozenBinding=binding
fails(.unqualified) {
    try V15RailPlayerBridge.walk(binding:&binding,mobility:&mobility,pose:&pose,destination:cabinEnd,
        localView:nil,scope:scope(frozen),service:frozen,envelope:envelope,receipt:receipt(frozen),
        now:0.3,contact:{_ in true})
}
check(pose==frozenPose && binding==frozenBinding && mobility.externalOwner==owner,
      "paused scene cannot move or release player")

var movingFrames=0
var previous=pose
var arrived:V15RailWorldServiceFrame?
for _ in 0..<20000 {
    let current=advance()!
    if current.station==1 && current.doorsOpen { arrived=current;break }
    try V15RailPlayerBridge.walk(binding:&binding,mobility:&mobility,pose:&pose,destination:cabinEnd,
        localView:nil,scope:scope(current),service:current,envelope:envelope,receipt:receipt(current),
        now:Double(sequence)*0.1,contact:{_ in true})
    check(pose.position.distance(previous.position)<2,"continuous carried player position")
    check(abs(pose.view.eye.distance(pose.position)-1.3)<1e-8,"stable carried view")
    check(binding.attachment?.owner==owner && !mobility.checkpointAllowed,"stable owner during travel")
    if current.speed>0 { movingFrames+=1 }
    previous=pose
}
check(movingFrames>0 && arrived != nil,"same train reaches next station")
let arrival=arrived!
let beforeExit=binding
let beforeExitPose=pose
fails(.unqualified) {
    try V15RailPlayerBridge.exit(binding:&binding,mobility:&mobility,pose:&pose,
        destination:outside,scope:scope(arrival),service:arrival,portal:portal,evidence:access(arrival,clear:false))
}
check(binding==beforeExit && pose==beforeExitPose && mobility.externalOwner==owner,
      "blocked platform retains exact owner and pose")
let exitPoint=V15RailPoint(x:1.5,y:0.7,z:0.3)
try V15RailPlayerBridge.exit(binding:&binding,mobility:&mobility,pose:&pose,
    destination:exitPoint,scope:scope(arrival),service:arrival,portal:portal,evidence:access(arrival))
check(binding.attachment==nil && mobility.externalOwner==nil && mobility.active == .walk,"ordinary walk restored")
check(pose.position.distance(arrival.car(0)!.world(exitPoint)!)<1e-8,"continuous actual platform endpoint")
check(binding.checkpointAllowed && mobility.checkpointAllowed,"legal return reopens persistence")
fails(.replay) {
    _=try V15RailPlayerBridge.board(binding:&binding,mobility:&mobility,pose:&pose,
        destination:arrival.car(0)!.world(cabinEnd)!,scope:scope(arrival),service:arrival,
        portal:portal,evidence:access(arrival),expectedMobilityGeneration:mobility.generation,ownerAvailable:true)
}
// A detached epoch barrier must retain the replay floor without
// changing the existing ground owner or checkpoint fence.
do{
    var detached=binding
    let old=detached
    let groundGeneration=mobility.generation
    let groundFence=mobility.checkpointFence
    for candidate in [(UInt64(4),UInt64(6),UInt64(1),groundGeneration),
                      (5,5,1,groundGeneration),(5,6,0,groundGeneration),
                      (5,6,1,groundGeneration+1)]{
        check(!V15RailPlayerBridge.rebindDetachedEpoch(binding:&detached,
            mobility:mobility,revision:revision,previousEpoch:candidate.0,
            nextEpoch:candidate.1,frame:candidate.2,
            expectedMobilityGeneration:candidate.3),"reject invalid detached barrier")
        check(detached==old,"invalid detached barrier atomic")
    }
    check(!V15RailPlayerBridge.rebindDetachedEpoch(binding:&detached,
        mobility:mobility,revision:String(repeating:"a",count:64),
        previousEpoch:5,nextEpoch:6,frame:1,
        expectedMobilityGeneration:groundGeneration),"reject unrelated world revision")
    check(V15RailPlayerBridge.rebindDetachedEpoch(binding:&detached,
        mobility:mobility,revision:revision,previousEpoch:5,nextEpoch:6,frame:1,
        expectedMobilityGeneration:groundGeneration),"rotate detached replay floor")
    check(detached.epoch==6 && detached.lastFrame==1 && detached.attachment==nil &&
          detached.checkpointAllowed && mobility.checkpointFence==groundFence &&
          mobility.generation==groundGeneration,"ground owner and fence unchanged")
    var delayedPose=pose
    var delayedMobility=mobility
    fails(.replay){
        _=try V15RailPlayerBridge.board(binding:&detached,mobility:&delayedMobility,
            pose:&delayedPose,destination:arrival.car(0)!.world(cabinEnd)!,
            scope:scope(arrival),service:arrival,portal:portal,evidence:access(arrival),
            expectedMobilityGeneration:groundGeneration,ownerAvailable:true)
    }
    check(delayedPose==pose && detached.attachment==nil &&
          delayedMobility.externalOwner==nil,"old callback cannot reclaim ground owner")
    var nextTrain=service
    let freshCoverage=V15RailWorldCoverage(worldRevision:revision,
        routeID:district.route.id,routeRevision:district.route.revision,
        epoch:6,frame:1,visual:all,contact:all)
    check(nextTrain.rebindEpoch(from:5,to:6,frame:1,coverage:freshCoverage,
        remote:nil,playerAttached:false),"unattached service epoch")
    let laterCoverage=V15RailWorldCoverage(worldRevision:revision,
        routeID:district.route.id,routeRevision:district.route.revision,
        epoch:6,frame:2,visual:all,contact:all)
    check(nextTrain.advance(epoch:6,frame:2,seconds:0,coverage:laterCoverage,
        paused:false,playerAttached:false),"fresh ordinary frame")
    let current=nextTrain.presentation()!
    let newOwner=try V15RailPlayerBridge.board(binding:&detached,mobility:&delayedMobility,
        pose:&delayedPose,destination:current.car(0)!.world(cabinEnd)!,
        scope:scope(current),service:current,portal:portal,evidence:access(current),
        expectedMobilityGeneration:groundGeneration,ownerAvailable:true)
    check(newOwner.epoch==6 && detached.attachment?.owner==newOwner &&
          !delayedMobility.checkpointAllowed,"new epoch can board legally")
    check(!V15RailPlayerBridge.rebindDetachedEpoch(binding:&detached,
        mobility:delayedMobility,revision:revision,previousEpoch:6,nextEpoch:7,frame:1,
        expectedMobilityGeneration:delayedMobility.generation),"attached owner requires joint barrier")
}
print("V15_RAIL_DETACHED_EPOCH PASS syntheticOnly=true")
let reboard=advance()!
let reboardGeneration=mobility.generation
let second=try V15RailPlayerBridge.board(binding:&binding,mobility:&mobility,pose:&pose,
    destination:reboard.car(0)!.world(cabinEnd)!,scope:scope(reboard),service:reboard,
    portal:portal,evidence:access(reboard),expectedMobilityGeneration:reboardGeneration,ownerAvailable:true)
check(second != owner && second.slotID==owner.slotID,"same train new monotonic lease")
check(!mobility.releaseExternal(owner),"stale lease cannot release new passenger")
check(V15RailPlayerBridge.retire(binding:&binding,mobility:&mobility),"world retirement")
check(binding.recoveryRequired && mobility.externalRecoveryRequired &&
      !binding.checkpointAllowed && !mobility.checkpointAllowed,"retirement requires explicit recovery")
check(!V15RailPlayerBridge.retire(binding:&binding,mobility:&mobility),"no duplicate retirement")
check(!V15RailPlayerBridge.suspend(binding:binding,mobility:&mobility,now:100),"no stale input gate")
print("V15_RAIL_PLAYER_BRIDGE PASS movingFrames=\(movingFrames) atomicOwner=true syntheticOnly=true")


// Joint attached-rider epoch migration. The original train, camera, car
// and player pose survive; old controls and saves never reopen.
do{
    var train=try V15RailWorldService(identity:"fictional-epoch-test",district:district,inventory:inventory)
    func proof(_ epoch:UInt64,_ frame:UInt64,complete:Bool=true)->V15RailWorldCoverage{
        .init(worldRevision:revision,routeID:district.route.id,routeRevision:district.route.revision,
              epoch:epoch,frame:frame,visual:complete ? all:[],contact:complete ? all:[])
    }
    check(train.advance(epoch:7,frame:10,seconds:0,coverage:proof(7,10),paused:false),"epoch fixture scene")
    let first=train.presentation()!,car=first.car(0)!
    var rider=V15RailPlayerPose(position:car.world(outside)!,view:initialView)
    rider = .init(position:rider.position,view:V15RailCabinView(
        eye:.init(x:1.5,y:2,z:0),target:.init(x:1.5,y:2,z:-2)).mapped(by:car)!)
    var b=V15RailPlayerBinding(),m=walkingMobility()
    let priorOwner=try V15RailPlayerBridge.board(binding:&b,mobility:&m,pose:&rider,
        destination:car.world(inside)!,scope:scope(first),service:first,
        portal:portal,evidence:access(first),expectedMobilityGeneration:m.generation,ownerAvailable:true)
    let generation=m.generation,oldFence=m.checkpointFence
    let retainedPose=rider
    func migrationReceipt(_ epoch:UInt64,_ frame:UInt64,ready:Bool=true,car:Int=0)->V15RailCabinWalkReceipt{
        .init(worldRevision:revision,service:train.identity,epoch:epoch,frame:frame,car:car,
              visualReady:ready,contactReady:ready)
    }
    let liveReceipt=migrationReceipt(8,1)
    fails(.staleScope){
        _=try V15RailPlayerBridge.rebindEpoch(service:&train,binding:&b,mobility:&m,pose:rider,
            nextEpoch:8,frame:1,coverage:proof(8,1),receipt:liveReceipt,expectedMobilityGeneration:generation,now:1)
    }
    check(train.advance(epoch:7,frame:11,seconds:0,coverage:proof(7,11),paused:true),"pause exact service")
    let oldFrame=train.presentation()!,oldSave=train.runtime.checkpoint,oldBinding=b
    check(!train.rebindEpoch(from:7,to:8,frame:1,coverage:proof(8,1),remote:nil,playerAttached:true),
          "ordinary service rotation cannot bypass joint lease")
    for bad in [migrationReceipt(7,1),migrationReceipt(8,2),migrationReceipt(8,1,ready:false),migrationReceipt(8,1,car:1)]{
        fails(.unqualified){
            _=try V15RailPlayerBridge.rebindEpoch(service:&train,binding:&b,mobility:&m,pose:rider,
                nextEpoch:8,frame:1,coverage:proof(8,1),receipt:bad,expectedMobilityGeneration:generation,now:1)
        }
        check(train.presentation()==oldFrame && train.runtime.checkpoint==oldSave && b==oldBinding &&
              m.externalOwner==priorOwner && m.generation==generation && m.checkpointFence==oldFence,"rollback on bad cabin receipt")
    }
    let denied=migrationReceipt(8,1)
    fails(.unqualified){
        _=try V15RailPlayerBridge.rebindEpoch(service:&train,binding:&b,mobility:&m,pose:rider,
            nextEpoch:8,frame:1,coverage:proof(8,1,complete:false),receipt:denied,expectedMobilityGeneration:generation,now:1)
    }
    let moved=rider.translated(to:.init(x:rider.position.x+1,y:rider.position.y,z:rider.position.z))!
    fails(.invalidPose){
        _=try V15RailPlayerBridge.rebindEpoch(service:&train,binding:&b,mobility:&m,pose:moved,
            nextEpoch:8,frame:1,coverage:proof(8,1),receipt:denied,expectedMobilityGeneration:generation,now:1)
    }
    check(b==oldBinding && train.presentation()==oldFrame && m.externalOwner==priorOwner,"no partial migration")
    let freshOwner=try V15RailPlayerBridge.rebindEpoch(service:&train,binding:&b,mobility:&m,pose:rider,
        nextEpoch:8,frame:1,coverage:proof(8,1),receipt:denied,expectedMobilityGeneration:generation,now:1)
    check(freshOwner.epoch==8 && freshOwner.slotID==priorOwner.slotID &&
          freshOwner.instanceGeneration==priorOwner.instanceGeneration && freshOwner.serial>priorOwner.serial,"same instance newer lease")
    let fresh=train.presentation()!
    check(fresh.cars==oldFrame.cars && fresh.paused && !fresh.doorsOpen &&
          train.runtime.checkpoint==oldSave && rider==retainedPose,"same train and player pose")
    check(b.attachment?.owner==freshOwner && b.lastFrame==1 && m.externalOwner==freshOwner &&
          !b.checkpointAllowed && !m.checkpointAllowed && m.checkpointFence != oldFence,"joint fence remains closed")
    check(!m.releaseExternal(priorOwner) && !m.submitLocalExternalInput(owner:priorOwner,source:.touch,axes:.init(),now:1.1),"old lease rejected")
    check(!m.submitLocalExternalInput(owner:freshOwner,source:.touch,axes:.init(),now:1.1),"new lease scene closed")
    check(!train.advance(epoch:7,frame:12,seconds:0.1,coverage:proof(7,12),paused:false),"old service epoch rejected")
    check(train.advance(epoch:8,frame:2,seconds:0.1,coverage:proof(8,2),paused:false),"new service frame")
    let current=train.presentation()!
    try V15RailPlayerBridge.walk(binding:&b,mobility:&m,pose:&rider,destination:inside,
        localView:nil,scope:scope(current),service:current,envelope:envelope,receipt:receipt(current),
        now:1.2,contact:{_ in true})
    check(b.attachment?.owner==freshOwner && m.externalOwner==freshOwner && !m.checkpointAllowed,"same passenger resumes")
    check(m.submitLocalExternalInput(owner:freshOwner,source:.touch,axes:.init(),now:1.3),"fresh cabin receipt permits neutral input")
    // Staged service movement and player contact are an all-or-nothing
    // value transaction. A failed frame can be retried without time debt.
    let savedService=train.presentation()!,savedRuntime=train.runtime.checkpoint
    let savedBinding=b,savedPose=rider,savedFence=m.checkpointFence
    let candidateFrame:UInt64=3
    let candidateReceipt=migrationReceipt(8,candidateFrame)
    for coverage in [proof(8,candidateFrame,complete:false),proof(8,candidateFrame)]{
        fails(.unqualified){
            try V15RailPlayerBridge.advanceAttached(service:&train,binding:&b,
                mobility:&m,pose:&rider,epoch:8,frame:candidateFrame,seconds:0.1,
                coverage:coverage,destination:inside,localView:nil,envelope:envelope,
                receipt:candidateReceipt,now:1.4,contact:{_ in false})
        }
        check(train.presentation()==savedService && train.runtime.checkpoint==savedRuntime &&
              b==savedBinding && rider==savedPose && m.checkpointFence==savedFence &&
              m.externalOwner==freshOwner,"failed joint frame leaves all values unchanged")
    }
    fails(.unqualified){
        try V15RailPlayerBridge.advanceAttached(service:&train,binding:&b,
            mobility:&m,pose:&rider,epoch:8,frame:candidateFrame,seconds:0.1,
            coverage:proof(8,candidateFrame),destination:inside,localView:nil,
            envelope:envelope,receipt:migrationReceipt(8,2),now:1.4,contact:{_ in true})
    }
    check(train.presentation()==savedService && b==savedBinding && rider==savedPose,
          "stale receipt cannot publish staged service")
    try V15RailPlayerBridge.advanceAttached(service:&train,binding:&b,
        mobility:&m,pose:&rider,epoch:8,frame:candidateFrame,seconds:0.1,
        coverage:proof(8,candidateFrame),destination:inside,localView:nil,
        envelope:envelope,receipt:candidateReceipt,now:1.4,contact:{_ in true})
    check(train.lastFrame==candidateFrame && b.lastFrame==candidateFrame &&
          train.runtime.tick==savedRuntime.tick+6 && m.externalOwner==freshOwner &&
          !m.checkpointAllowed,"joint frame commits once and retains owner")
    fails(.staleScope){
        try V15RailPlayerBridge.advanceAttached(service:&train,binding:&b,
            mobility:&m,pose:&rider,epoch:8,frame:candidateFrame,seconds:0.1,
            coverage:proof(8,candidateFrame),destination:inside,localView:nil,
            envelope:envelope,receipt:candidateReceipt,now:1.5,contact:{_ in true})
    }
    check(train.runtime.tick==savedRuntime.tick+6,"duplicate frame cannot advance time")
    print("V15_RAIL_JOINT_FRAME PASS syntheticOnly=true")
    check(V15RailPlayerBridge.retire(binding:&b,mobility:&m) && b.recoveryRequired &&
          !m.checkpointAllowed,"retirement still not a legal exit")
}
print("V15_RAIL_ATTACHED_EPOCH_TRANSACTION PASS sameTrain=true samePose=true staleLeaseDenied=true syntheticOnly=true")
