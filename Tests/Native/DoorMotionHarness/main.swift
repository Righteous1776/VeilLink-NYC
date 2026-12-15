import Foundation

func check(_ value:@autoclosure ()->Bool,_ message:String){precondition(value(),message)}
func p(_ x:Double,_ y:Double,_ z:Double)->V15EntrancePoint{.init(x:x,y:y,z:z)}
let digest=String(repeating:"a",count:64)
let identity=V15DoorPrimitiveIdentity(model:"test-door",name:"leaf",manifestSHA256:digest,
    meshSHA256:digest,firstVertex:6,vertexCount:6,totalVertices:12)
let world=V15DoorWorldIdentity(door:"door-a",world:"nyc",revision:"r15",domain:"shop-a",epoch:1,generation:2)
func spec(reviewed:Bool=true,motion:V15DoorMotionSpec.Motion = .hinge(pivot:p(-0.5,0,0),radians:.pi/2)) -> V15DoorMotionSpec {
    .init(identity:identity,motion:motion,duration:1,
        sourceMinimum:p(-0.5,0,-0.05),sourceMaximum:p(0.5,2.1,0.05),reviewedMechanism:reviewed)
}
check(identity.valid && world.valid && spec().valid,"valid fixture identities")
check((try? V15DoorMotionController(world:world,spec:spec(reviewed:false),tick:1))==nil,
    "candidate source cannot activate an unreviewed mechanism")
check(!spec(motion:.hinge(pivot:p(30,0,0),radians:.pi/2)).valid,"invalid pivot")
check(!spec(motion:.vertical(metres:8)).valid,"unbounded vertical travel")
check(!V15DoorPrimitiveIdentity(model:"test-door",name:"leaf",manifestSHA256:digest,
    meshSHA256:digest,firstVertex:9,vertexCount:6,totalVertices:12).valid,"primitive exceeds source")

// Same rigid affine pose applies to render vertices, collision points and normals.
let points=[p(-0.5,0,0),p(0.5,0,0),p(0.5,2.1,0),p(-0.5,2.1,0)]
var rigidCases=0
for direction in [-1.0,1.0]{
    let value=spec(motion:.hinge(pivot:p(-0.5,0,0),radians:direction * .pi/2))
    for index in 0...100{
        let pose=value.pose(progress:Double(index)/100)!
        for point in points{
            let moved=pose.apply(point)
            check(pose.inverse(moved).distance(point)<1e-9,"inverse exact")
            let affine=V15EntranceFrame(origin:pose.affineTranslation,yaw:pose.yaw).world(point)
            check(affine.distance(moved)<1e-9,"renderer affine parity")
            check(abs(pose.direction(p(1,0,0)).distance(p(0,0,0)) - 1)<1e-9,"normal magnitude")
            check(abs(moved.y-point.y)<1e-9,"vertical coordinate preserved")
            rigidCases+=1
        }
        check(abs(pose.apply(points[0]).distance(pose.apply(points[2])) - 
            points[0].distance(points[2]))<1e-9,"edge preserved")
    }
}
check(rigidCases==808,"rigid pose coverage")
let vertical=spec(motion:.vertical(metres:2.2))
check(vertical.pose(progress:0.5)!.apply(points[0]).distance(p(-0.5,1.1,0))<1e-9,"vertical mesh translated intact")
check(vertical.pose(progress:1.1)==nil && vertical.pose(progress:.nan)==nil,"invalid pose parameter")

func receipt(_ frame:V15DoorMotionFrame,renderFrame:UInt64=100,observedAt:Double=10,
             mismatch:Int = -1)->V15DoorMotionReadiness{
    .init(world:mismatch==0 ? .init(door:"door-b",world:"nyc",revision:"r15",
        domain:"shop-a",epoch:1,generation:2):frame.world,
        primitive:frame.primitive,tick:mismatch==1 ? frame.tick+1:frame.tick,
        poseVersion:mismatch==2 ? frame.poseVersion+1:frame.poseVersion,
        renderFrame:renderFrame,renderProgress:mismatch==3 ? -1:frame.progress,
        contactProgress:mismatch==4 ? -1:frame.progress,
        renderTransform:mismatch==5 ? .init(pivot:p(0,0,0),yaw:0,translation:p(0,0,0)):frame.transform,
        contactTransform:mismatch==6 ? .init(pivot:p(0,0,0),yaw:0,translation:p(0,0,0)):frame.transform,
        sharedBudget:mismatch != 7,geometryReady:mismatch != 8,clearanceReady:mismatch != 9,
        observedAt:observedAt)
}
var controller=try V15DoorMotionController(world:world,spec:spec(),tick:1)
check(!controller.request(open:true,eligible:false,world:world),"paused request rejected")
check(controller.request(open:true,eligible:true,world:world),"existing owner request")
let initial=controller.frame
for i in 0...9{
    check(controller.prepare(tick:2,dt:0.05,eligible:true,readiness:receipt(initial,mismatch:i),
        now:10.1,clear:{_ in true}) == .held,"mismatched render/contact receipt")
}
check(controller.prepare(tick:2,dt:0.05,eligible:true,readiness:receipt(initial,observedAt:9),
    now:10.1,clear:{_ in true}) == .held,"expired evidence")
check(controller.prepare(tick:2,dt:0.2,eligible:true,readiness:receipt(initial),
    now:10.1,clear:{_ in true}) == .held,"unbounded dt")
check(controller.prepare(tick:2,dt:0.05,eligible:false,readiness:receipt(initial),
    now:10.1,clear:{_ in true}) == .held,"pause")
check(controller.prepare(tick:2,dt:0.05,eligible:true,readiness:nil,
    now:10.1,clear:{_ in true}) == .held,"missing render")
check(controller.prepare(tick:2,dt:0.05,eligible:true,readiness:receipt(initial),
    now:10.1,clear:{_ in false}) == .held,"blocked sweep")
var commits=0
func move(tick:UInt64,dt:Double=0.05,frameID:UInt64=100,
          accept:Bool=true,clear:(V15DoorRigidPose)->Bool={_ in true})->V15DoorAdvance{
    let r=receipt(controller.frame,renderFrame:frameID)
    return controller.advance(tick:tick,dt:dt,eligible:true,readiness:r,now:10.1,
        clear:clear){ proposal in
        commits+=1
        check(proposal.valid,"complete proposal")
        check(proposal.sampleTransforms.first==proposal.prior.transform,"start exact")
        check(proposal.sampleTransforms.last==proposal.next.transform,"end exact")
        check(proposal.prior.primitive==proposal.next.primitive,"same source mesh")
        return accept
    }
}
check(move(tick:2,accept:false) == .held,"atomic owner rejected")
check(controller.frame==initial && commits==1,"failed commit retains prior pose")
check(move(tick:2,clear:{_ in false}) == .held && commits==1,"blocked sweep never commits")
if case .proposed=move(tick:8){}else{preconditionFailure("resume held ticks")}
check(abs(controller.frame.progress-0.05)<1e-9,"no elapsed-time catchup")
check(!controller.qualifiesOpening(readiness:receipt(controller.frame),now:10.1),"partially open no passage")
var tick:UInt64=9
while controller.frame.phase != .open{
    if case .proposed=move(tick:tick){}else{preconditionFailure("bounded opening progress")}
    tick+=1
    check(tick<40,"opening finite")
}
check(controller.frame.progress==1,"fully open")
check(controller.qualifiesOpening(readiness:receipt(controller.frame),now:10.1),"matched fully open receipt")
check(!controller.qualifiesOpening(readiness:receipt(controller.frame,mismatch:4),now:10.1),"no stale collision")
check(!controller.qualifiesOpening(readiness:receipt(controller.frame,renderFrame:99),now:10.1),"regressed render")
check(move(tick:tick) == .unchanged,"hold exact full pose")
tick+=1
check(controller.request(open:false,eligible:true,world:world),"close request")
let beforeClose=controller.frame
check(move(tick:tick,clear:{_ in false}) == .held && controller.frame==beforeClose,"occupied closing path held")
tick+=1
while controller.frame.phase != .closed{
    if case .proposed=move(tick:tick){}else{preconditionFailure("bounded closing progress")}
    tick+=1
    check(tick<80,"closing finite")
}
check(controller.frame.progress==0,"returns exact source pose")
check(controller.frame.transform==initial.transform,"no accumulated geometry drift")
controller.retire()
check(!controller.request(open:true,eligible:true,world:world),"retired owner")
check(move(tick:tick) == .held,"retired motion denied")
print("V15_DOOR_MOTION_CONTRACT PASS rigidCases=\(rigidCases) commits=\(commits)")
