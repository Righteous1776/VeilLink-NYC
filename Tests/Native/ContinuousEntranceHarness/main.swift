import Foundation

func check(_ value:@autoclosure ()->Bool,_ message:String){
    precondition(value(),message)
}
func point(_ x:Double,_ y:Double,_ z:Double)->V15EntrancePoint{.init(x:x,y:y,z:z)}
let zero=point(0,0,0)
let digest=String(repeating:"a",count:64)
func door(yaw:Double=0,opening:Double=1.6,id:String="door-a",
          interior:String="shop-a",width:Double?=nil)->V15ContinuousEntrance{
    .init(id:id,world:"nyc",revision:"r15",exterior:"street",interior:interior,
        exteriorFrame:.init(origin:zero,yaw:0),
        interiorFrame:.init(origin:point(32,3,-17),yaw:-0.7),
        threshold:.init(origin:point(12,2,-6),yaw:yaw),
        width:width ?? opening,height:2.5,exteriorLayer:0,interiorLayer:1,
        sourceDigest:digest)
}
func pose(_ p:V15EntrancePoint,velocity:V15EntrancePoint=point(0,0,2),
          firstPerson:Bool=true)->V15EntrancePose{
    .init(position:p,velocity:velocity,camera:p+point(0,1.7,0),
        heading:0.3,cameraYaw:-0.4,cameraPitch:0.2,firstPerson:firstPerson)
}
func step(_ d:V15ContinuousEntrance,domain:String="street",epoch:UInt64=2,
          tick:UInt64=11,from:V15EntrancePoint=point(0,0,-0.08),
          to:V15EntrancePoint=point(0,0,0.08),eligible:Bool=true,
          duration:Double=0.04,player:String="player-one",
          revision:String="r15",firstPerson:Bool=true)->V15EntranceWalkStep{
    let f=d.frame(domain:domain) ?? d.exteriorFrame
    let a=pose(d.threshold.world(from),firstPerson:firstPerson).local(in:f)
    let b=pose(d.threshold.world(to),firstPerson:firstPerson).local(in:f)
    return .init(player:player,world:"nyc",revision:revision,domain:domain,
        epoch:epoch,previousTick:tick-1,tick:tick,previous:a,current:b,
        seconds:duration,radius:0.3,bodyHeight:1.8,eligible:eligible)
}
func ready(_ d:V15ContinuousEntrance,epoch:UInt64=2,tick:UInt64=11,
           frame:UInt64=20,observed:Double=10,missing:Int = -1,
           revision:String="r15",hash:String=digest)->V15EntranceReadiness{
    .init(entrance:d.id,world:"nyc",revision:revision,sourceDigest:hash,
        epoch:epoch,tick:tick,generation:1,renderFrame:frame,
        exteriorContact:missing != 0,interiorContact:missing != 1,
        thresholdContact:missing != 2,exteriorVisible:missing != 3,
        interiorVisible:missing != 4,openingClear:missing != 5,
        sharedBudgetReady:missing != 6,observedAt:observed)
}
func clear(_ p:V15EntrancePoint,_ layer:Int,_ radius:Double,_ height:Double)->Bool{
    p.valid && (0...1).contains(layer) && radius==0.3 && height==1.8
}
func prepare(_ d:V15ContinuousEntrance,_ s:V15EntranceWalkStep,
             _ r:V15EntranceReadiness,now:Double=10.1,
             contact:(V15EntrancePoint,Int,Double,Double)->Bool=clear)->V15EntranceTransfer?{
    V15EntranceCrossing.prepare(door:d,step:s,readiness:r,now:now,clear:contact)
}
let d=door()
check(d.valid,"qualified fixture doorway")
let s=step(d),r=ready(d)
let transfer=prepare(d,s,r)!
check(transfer.from=="street" && transfer.to=="shop-a","ordinary walk across threshold")
check(abs(transfer.fraction-0.5)<1e-9,"crossing fraction")
check(transfer.crossing.distance(d.threshold.origin)<1e-9,"actual crossing position")
check(transfer.localPose.world(in:d.interiorFrame).agrees(transfer.worldPose),"unchanged camera and pose")
check(transfer.worldPose.agrees(s.current.world(in:d.exteriorFrame)),"no snap to destination")
check(transfer.fromLayer==0 && transfer.toLayer==1,"explicit separate contact layers")

// Each missing visual/contact/budget prerequisite independently fails closed.
for i in 0...6{
    check(prepare(d,s,ready(d,missing:i))==nil,"missing readiness flag \(i)")
}
check(prepare(d,s,ready(d,epoch:1))==nil,"wrong render epoch")
check(prepare(d,s,ready(d,tick:10))==nil,"stale simulation tick")
check(prepare(d,s,ready(d,frame:0))==nil,"zero render frame")
check(prepare(d,s,ready(d,observed:9))==nil,"expired observation")
check(prepare(d,s,ready(d,observed:11))==nil,"future observation")
check(prepare(d,s,ready(d,observed:.nan))==nil,"nonfinite observation")
check(prepare(d,s,ready(d,revision:"other"))==nil,"stale revision")
check(prepare(d,s,ready(d,hash:String(repeating:"b",count:64)))==nil,"wrong source digest")
check(prepare(d,s,r,now:.infinity)==nil,"invalid clock")
check(prepare(d,step(d,eligible:false),r)==nil,"input paused")
check(prepare(d,step(d,revision:"other"),r)==nil,"stale step revision")
check(prepare(d,step(d,domain:"unregistered"),r)==nil,"unknown domain")
check(prepare(d,step(d,from:point(0,0,-0.08),to:point(0,0,-0.02)),r)==nil,"no crossing")
check(prepare(d,step(d,from:point(0,0,0.08),to:point(0,0,-0.08)),r)==nil,"wrong direction")
check(prepare(d,step(d,from:zero,to:zero),r)==nil,"no motion")
check(prepare(d,step(d,from:point(0,0,-2),to:point(0,0,2)),r)==nil,"teleport rejected")
check(prepare(d,step(d,from:point(0.6,0,-0.08),to:point(0.6,0,0.08)),r)==nil,"footprint clips frame")
check(prepare(d,step(d,from:point(0,0.8,-0.08),to:point(0,0.8,0.08)),r)==nil,"head clearance")
check(prepare(d,step(d,from:point(0,-0.1,-0.08),to:point(0,-0.1,0.08)),r)==nil,"below support")
check(prepare(d,s,r,contact:{_,layer,_,_ in layer==0})==nil,"target contact absent")
check(prepare(d,s,r,contact:{_,layer,_,_ in layer==1})==nil,"source contact absent")
check(prepare(d,s,r,contact:{p,_,_,_ in d.side(p)<0.02})==nil,"exit segment blocked")
check(prepare(d,s,r,contact:{p,_,_,_ in abs(d.side(p))>0.01})==nil,"threshold blocked")

// At the plane the next real walking step may cross, but standing there may not.
check(prepare(d,step(d,from:zero,to:point(0,0,0.06)),r) != nil,"exact plane crossing")
check(prepare(d,step(d,from:point(0,0,-0.06),to:zero),r)==nil,"touch plane without crossing")
let reverse=step(d,domain:"shop-a",tick:12,from:point(0,0,0.08),to:point(0,0,-0.08))
let reverseReady=ready(d,tick:12,frame:21)
check(prepare(d,reverse,reverseReady)?.to=="street","walk back through the same doorway")

// Verify frame and camera continuity at many rotated apertures and poses.
var count=0
for angle in stride(from:-180.0,through:180.0,by:5){
    let aperture=door(yaw:angle*Double.pi/180)
    for x in [-0.42,-0.2,0.0,0.2,0.42]{
        for first in [false,true]{
            let forward=step(aperture,from:point(x,0,-0.08),to:point(x,0,0.08),firstPerson:first)
            let result=prepare(aperture,forward,ready(aperture))!
            check(result.localPose.world(in:aperture.interiorFrame).agrees(result.worldPose),"rotated entry")
            check(result.worldPose.firstPerson==first,"camera mode retained")
            let back=step(aperture,domain:"shop-a",tick:12,from:point(x,0,0.08),to:point(x,0,-0.08),firstPerson:first)
            let returned=prepare(aperture,back,ready(aperture,tick:12))!
            check(returned.localPose.world(in:aperture.exteriorFrame).agrees(returned.worldPose),"rotated exit")
            count+=2
        }
    }
}
check(count==1460,"all rotation/offset/perspective cases")

// The only mutation occurs through the current world owner's commit.
var gate=V15EntranceTransferGate()
var commits=0
func attempt(_ s:V15EntranceWalkStep,_ r:V15EntranceReadiness,
             domain:String,worldPose:V15EntrancePose,accept:Bool,
             contact:(V15EntrancePoint,Int,Double,Double)->Bool=clear)->Bool{
    gate.admit(door:d,step:s,readiness:r,currentDomain:domain,currentWorldPose:worldPose,
        now:10.1,clear:contact){ value in
        commits+=1
        check(value.worldPose.agrees(worldPose),"owner receives same physical pose")
        return accept
    }
}
let entryWorld=s.current.world(in:d.exteriorFrame)
check(!attempt(s,r,domain:"street",worldPose:entryWorld,accept:false),"failed owner commit")
check(commits==1,"commit attempted exactly once")
check(attempt(s,r,domain:"street",worldPose:entryWorld,accept:true),"retry exact failed commit")
check(!attempt(s,r,domain:"street",worldPose:entryWorld,accept:true),"no duplicate commit")
check(commits==2,"replay not forwarded")
let exitWorld=reverse.current.world(in:d.interiorFrame)
check(!attempt(reverse,reverseReady,domain:"street",worldPose:exitWorld,accept:true),"wrong current domain")
check(!attempt(reverse,reverseReady,domain:"shop-a",worldPose:pose(zero),accept:true),"changed pose")
check(!attempt(reverse,reverseReady,domain:"shop-a",worldPose:exitWorld,accept:true,
    contact:{_,_,_,_ in false}),"recheck contact before commit")
check(attempt(reverse,reverseReady,domain:"shop-a",worldPose:exitWorld,accept:true),"return to same world")
let next=step(d,tick:13)
check(!attempt(next,ready(d,tick:13,frame:19),domain:"street",
    worldPose:next.current.world(in:d.exteriorFrame),accept:true),"regressed render frame")
let foreign=step(d,tick:13,player:"other-player")
check(!attempt(foreign,ready(d,tick:13,frame:22),domain:"street",
    worldPose:foreign.current.world(in:d.exteriorFrame),accept:true),"player identity change")
gate.retire(through:2)
check(!attempt(next,ready(d,tick:13,frame:22),domain:"street",
    worldPose:next.current.world(in:d.exteriorFrame),accept:true),"retired epoch")
let fresh=step(d,epoch:3,tick:3)
check(attempt(fresh,ready(d,epoch:3,tick:3,frame:1),domain:"street",
    worldPose:fresh.current.world(in:d.exteriorFrame),accept:true),"new verified lifecycle")

let registry=try V15ContinuousEntranceRegistry(world:"nyc",revision:"r15",
    doors:[door(id:"door-b",interior:"shop-b"),d])
check(registry.count==2 && registry.door("door-a")==d,"exact registry")
check(registry.nearby(domain:"street",worldPosition:d.threshold.origin,radius:3).map(\.id)==["door-a","door-b"],"stable nearby order")
check(registry.nearby(domain:"shop-a",worldPosition:d.threshold.origin,radius:3).map(\.id)==["door-a"],"domain membership")
check(registry.nearby(domain:"street",worldPosition:zero,radius:1).isEmpty,"bounded search")
check(registry.nearby(domain:"street",worldPosition:zero,radius:.nan).isEmpty,"invalid search")
check((try? V15ContinuousEntranceRegistry(world:"nyc",revision:"r15",doors:[d,d]))==nil,"duplicate source")
check((try? V15ContinuousEntranceRegistry(world:"nyc",revision:"other",doors:[d]))==nil,"wrong revision")
check((try? V15ContinuousEntranceRegistry(world:"nyc",revision:"r15",doors:[door(width:0.2)]))==nil,"invalid aperture")
let empty=try V15ContinuousEntranceRegistry(world:"nyc",revision:"r15",doors:[])
check(empty.nearby(domain:"street",worldPosition:d.threshold.origin,radius:3).isEmpty,"no source means no entrance")
print("V15_CONTINUOUS_ENTRANCE_CONTRACT PASS rotations=\(count) commits=\(commits)")


// The movement owner must distinguish an ordinary step from a crossing
// that lacks qualified render/contact resources.
let single=try V15ContinuousEntranceRegistry(world:"nyc",revision:"r15",doors:[d])
func review(_ s:V15EntranceWalkStep,_ receipts:[V15EntranceReadiness],
            in registry:V15ContinuousEntranceRegistry=single,
            contact:(V15EntrancePoint,Int,Double,Double)->Bool=clear)->V15EntranceDecision{
    registry.review(step:s,receipts:receipts,now:10.1,clear:contact).decision
}
check(review(s,[r]) == .transfer(transfer),"one exact aperture")
check(review(s,[]) == .hold(.missingReadiness),"unloaded doorway stops movement")
check(review(s,[r,r]) == .hold(.missingReadiness),"duplicate receipts fail closed")
check(review(s,[ready(d,missing:3)]) == .hold(.missingReadiness),"missing world rendering")
check(review(s,[ready(d,missing:6)]) == .hold(.missingReadiness),"shared budget pending")
check(review(s,[r],contact:{_,_,_,_ in false}) == .hold(.contactOrGeometry),"current collision failed")
check(review(step(d,from:point(0.6,0,-0.08),to:point(0.6,0,0.08)),[r]) == .hold(.contactOrGeometry),"cannot clip jamb")
check(review(step(d,from:point(0,0,-0.2),to:point(0,0,-0.08)),[]) == .stay,"ordinary nearby movement")
check(review(step(d,from:point(2,0,-0.08),to:point(2,0,0.08)),[]) == .stay,"outside registered opening uses native contact")
check(review(step(d,eligible:false),[r]) == .hold(.invalidStep),"paused owner")
check(review(step(d,domain:"absent"),[r]) == .hold(.unregisteredDomain),"unknown frame")
check(review(s,[r],in:registry) == .hold(.ambiguousThreshold),"overlapping entrance identities")
var owner=V15EntranceMovementAdmission()
var applied=0
func ownerAdvance(_ step:V15EntranceWalkStep,_ receipts:[V15EntranceReadiness],
                  current:String,accept:Bool=true)->V15EntranceDecision{
    let pose=step.current.world(in:d.frame(domain:step.domain)!)
    return owner.advance(registry:single,step:step,receipts:receipts,
        currentDomain:current,currentWorldPose:pose,now:10.1,clear:clear){ t in
        applied+=1
        check(t.worldPose.agrees(pose),"owner only transforms representation")
        return accept
    }
}
check(ownerAdvance(s,[],current:"street") == .hold(.missingReadiness),"missing resources retain previous committed pose")
check(applied==0,"no commit on hold")
check(ownerAdvance(s,[r],current:"shop-a") == .hold(.invalidStep),"wrong active domain")
check(ownerAdvance(s,[r],current:"street",accept:false) == .hold(.ownerRejected),"atomic rejection")
check(applied==1,"one failed owner commit")
check(ownerAdvance(s,[r],current:"street") == .transfer(transfer),"retry same exact proposal")
check(applied==2,"one successful retry")
check(ownerAdvance(s,[r],current:"street") == .hold(.ownerRejected),"replay held")
check(applied==2,"replay never invokes callback")
check(ownerAdvance(reverse,[reverseReady],current:"shop-a") == .transfer(prepare(d,reverse,reverseReady)!),"real reverse motion")
check(applied==3,"one return commit")
owner.retire(through:2)
check(ownerAdvance(next,[ready(d,tick:13,frame:22)],current:"street") == .hold(.ownerRejected),"old lifecycle remains closed")
check(applied==3,"retirement does not mutate world")
print("V15_CONTINUOUS_ENTRANCE_MOVEMENT_ADMISSION PASS")


// Even a remote second doorway must use the same stationary world frame.
// Otherwise a nearest-door lookup could choose a different representation.
let conflicting=V15ContinuousEntrance(id:"remote-door",world:d.world,revision:d.revision,
    exterior:d.exterior,interior:"remote-room",
    exteriorFrame:.init(origin:point(200,0,0),yaw:0),
    interiorFrame:d.interiorFrame,threshold:.init(origin:point(200,2,-6),yaw:0),
    width:1.6,height:2.5,exteriorLayer:0,interiorLayer:1,sourceDigest:digest)
check(conflicting.valid,"individually valid but incompatible transform")
check((try? V15ContinuousEntranceRegistry(world:"nyc",revision:"r15",
    doors:[d,conflicting]))==nil,"reject remote frame conflict at registration")
let identical=V15ContinuousEntrance(id:"remote-door",world:d.world,revision:d.revision,
    exterior:d.exterior,interior:"remote-room",exteriorFrame:d.exteriorFrame,
    interiorFrame:d.interiorFrame,threshold:conflicting.threshold,width:1.6,
    height:2.5,exteriorLayer:0,interiorLayer:1,sourceDigest:digest)
let remoteRegistry=try V15ContinuousEntranceRegistry(world:"nyc",revision:"r15",doors:[identical,d])
check(review(s,[r],in:remoteRegistry) == .transfer(transfer),"remote compatible frame does not disturb local doorway")
let ordinary=step(d,from:point(0,0,-0.2),to:point(0,0,-0.08))
check(ownerAdvance(ordinary,[],current:"street") == .hold(.ownerRejected),
    "retired epoch cannot authorize ordinary movement")
let currentOrdinary=step(d,epoch:3,tick:3,from:point(0,0,-0.2),to:point(0,0,-0.08))
check(ownerAdvance(currentOrdinary,[],current:"street") == .stay,"current ordinary proposal stays native")
check(applied==3,"ordinary steps are not entrance commits")
print("V15_CONTINUOUS_ENTRANCE_DOMAIN_FRAME_FENCE PASS")
