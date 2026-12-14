import Foundation

func check(_ predicate: @autoclosure ()->Bool,_ message:String){
    precondition(predicate(),message)
}
func reject(_ body:()throws->Void,_ message:String){
    do{try body();fatalError("accepted "+message)}
    catch{print("rejected",message)}
}
func vector(_ x:Double,_ y:Double,_ z:Double)->V15RigVector{
    .init(x:x,y:y,z:z)
}
func rotation(_ angle:Double)->V15RigQuaternion{
    .init(x:0,y:0,z:sin(angle/2),w:cos(angle/2))
}
func transform(_ position:V15RigVector,rotation:V15RigQuaternion = .identity,
               scale:V15RigVector = .one)->V15RigTransform{
    .init(translation:position,rotation:rotation,scale:scale)
}
func close(_ a:Double,_ b:Double,_ message:String){
    check(abs(a-b)<0.00001,message)
}
let identity=V15RigMatrix.identity
let sourceHash=String(repeating:"a",count:64)
let targetHash=String(repeating:"b",count:64)
let digest=String(repeating:"c",count:64)
let root=V15RigNode(name:"root",parent:nil,rest:transform(.zero))
let child=V15RigNode(name:"child",parent:0,rest:transform(vector(0,2,0)))
let helper=V15RigNode(name:"helper",parent:1,rest:transform(vector(1,0,0)))
let tip=V15RigNode(name:"tip",parent:2,rest:transform(vector(1,0,0)))
func definition(nodes:[V15RigNode]=[root,child,helper,tip],joints:[Int]=[0,1,3],
                hash:String=sourceHash,binds:[[Double]]?=nil,
                channels:[Int]=[0,1],start:Int=0,count:Int=2,
                payloadBytes:Int?=nil)->V15RigDefinition{
    .init(lod:2,sourceSHA256:hash,nodes:nodes,joints:joints,
          inverseBinds:binds ?? Array(repeating:identity.values,count:joints.count),frames:2,
          clips:[.init(name:"idle",start:start,count:count,duration:1,channels:channels)],
          localSamples:.init(path:"lod2.localtrs",bytes:payloadBytes ?? nodes.count*80,sha256:digest))
}
func encode(_ frames:[[V15RigTransform]])->Data{
    var data=Data()
    for frame in frames{
        for t in frame{
            for v in t.translation.values+t.rotation.values+t.scale.values{
                var bits=Float(v).bitPattern.littleEndian
                withUnsafeBytes(of:&bits){data.append(contentsOf:$0)}
            }
        }
    }
    return data
}
let rig=definition()
check(rig.valid,"valid topology")
let order=try rig.orderedNodes()
check(order==[0,1,2,3],"parent before child")
let reordered=definition(nodes:[.init(name:"leaf",parent:1,rest:.identity),root],joints:[0,1],channels:[0,1])
check(reordered.valid,"non-topologically ordered input")
check(try! reordered.orderedNodes()==[1,0],"sort out-of-order parent")
let rest=rig.nodes.map(\.rest)
let restWorld=try rig.worldMatrices(rest)
let restTip=try restWorld[3].point(.zero)
close(restTip.x,2,"rest horizontal")
close(restTip.y,2,"rest vertical")
var posed=rest
posed[1]=transform(vector(0,2,0),rotation:rotation(.pi/2))
let world=try rig.worldMatrices(posed)
let point=try world[3].point(.zero)
close(point.x,0,"child rotation propagated")
close(point.y,4,"helper hierarchy preserved")
let scaled=try transform(vector(1,2,3),rotation:rotation(.pi/2),scale:vector(2,3,4)).matrix()
let sample=try scaled.point(vector(1,0,0))
close(sample.x,1,"scale and rotation order")
close(sample.y,4,"scaled axis")
close(sample.z,3,"translation")
let half=try V15RigQuaternion.identity.interpolated(to:rotation(.pi),weight:0.5)
let midpoint=try transform(.zero,rotation:half).matrix().point(vector(1,0,0))
close(midpoint.x,0,"quaternion interpolation x")
close(midpoint.y,1,"quaternion interpolation y")
let negative=V15RigQuaternion(x:0,y:0,z:0,w:-1)
let shortest=try V15RigQuaternion.identity.interpolated(to:negative,weight:0.5)
close(shortest.w,1,"antipodal short path")
reject({_ = try V15RigQuaternion(x:0,y:0,z:0,w:0).normalized()},"zero quaternion")
reject({_ = try transform(.zero,scale:vector(-1,1,1)).matrix()},"negative scale")
reject({_ = try transform(vector(.nan,0,0)).matrix()},"nonfinite translation")
reject({_ = try V15RigMatrix([1,2,3])},"short matrix")
var projective=identity.values
projective[3]=1
reject({_ = try V15RigMatrix(projective)},"projective matrix")
let inverse=try transform(vector(0,-2,0)).matrix()
let skin=definition(binds:[identity.values,inverse.values,identity.values])
let palette=try skin.palette(rest)
check(palette[1].maximumDifference(identity)<0.00001,"inverse bind applied")
let selfCycle=definition(nodes:[.init(name:"bad",parent:0,rest:.identity)],joints:[0],channels:[0])
check(!selfCycle.valid,"self cycle")
let cycle=definition(nodes:[.init(name:"a",parent:1,rest:.identity),.init(name:"b",parent:0,rest:.identity)],joints:[0],channels:[0])
check(!cycle.valid,"indirect cycle")
check(!definition(nodes:[.init(name:"bad",parent:99,rest:.identity)],joints:[0],channels:[0]).valid,"out of range parent")
check(!definition(joints:[0,0]).valid,"duplicate joint")
check(!definition(joints:[0,99]).valid,"invalid joint")
check(!definition(channels:[0,0]).valid,"duplicate clip channels")
check(!definition(channels:[99]).valid,"invalid clip channel")
check(!definition(start:1).valid,"clip coverage gap")
check(!definition(count:3).valid,"clip frame overflow")
check(!definition(payloadBytes:1).valid,"pose payload extent")
reject({_ = try rig.palette([])},"invalid pose count")
let bytes=encode([rest,posed])
let bank=try V15RigPoseBank(definition:rig,data:bytes)
check(try! bank.pose(frame:0)==rest,"exact bind sample")
let mid=try bank.pose(clip:"idle",phase:0.5)
let midTip=try rig.worldMatrices(mid)[3].point(.zero)
close(midTip.x,sqrt(2),"intermediate joint position")
close(midTip.y,2+sqrt(2),"intermediate joint position y")
reject({_ = try bank.pose(frame:-1)},"negative frame")
reject({_ = try bank.pose(frame:2)},"past final frame")
reject({_ = try bank.pose(clip:"missing",phase:0)},"missing clip")
reject({_ = try bank.pose(clip:"idle",phase:.nan)},"invalid phase")
reject({_ = try V15RigPoseBank(definition:rig,data:Data(bytes.dropLast()))},"truncated local bank")
var corrupted=bytes
corrupted.replaceSubrange(0..<4,with:[0,0,192,127])
let corruptBank=try V15RigPoseBank(definition:rig,data:corrupted)
reject({_ = try corruptBank.pose(frame:0)},"nonfinite local sample")
let encoded=try JSONEncoder().encode(rig)
check(try! JSONDecoder().decode(V15RigDefinition.self,from:encoded)==rig,"manifest round trip")

let targetNodes=[
    V15RigNode(name:"base",parent:nil,rest:transform(vector(8,0,0))),
    V15RigNode(name:"arm",parent:0,rest:transform(vector(0,4,0))),
    V15RigNode(name:"end",parent:1,rest:transform(vector(3,0,0)))
]
let target=definition(nodes:targetNodes,joints:[0,1,2],hash:targetHash)
let mapping=V15RigRetargetMapping(sourceSHA256:sourceHash,targetSHA256:targetHash,entries:[
    .init(source:0,target:0,basis:.identity),
    .init(source:1,target:1,basis:.identity),
    .init(source:3,target:2,basis:.identity)
])
let retarget=try mapping.apply(source:rig,target:target,pose:posed)
check(retarget[0].translation==targetNodes[0].rest.translation,"no source root motion")
check(retarget[1].translation==targetNodes[1].rest.translation,"target limb length preserved")
check(retarget[1].scale==targetNodes[1].rest.scale,"target scale preserved")
let targetTip=try target.worldMatrices(retarget)[2].point(.zero)
close(targetTip.x,8,"target world origin")
close(targetTip.y,7,"target articulation")
let wrongIdentity=V15RigRetargetMapping(sourceSHA256:targetHash,targetSHA256:targetHash,entries:mapping.entries)
reject({_ = try wrongIdentity.apply(source:rig,target:target,pose:posed)},"source pin mismatch")
let duplicates=V15RigRetargetMapping(sourceSHA256:sourceHash,targetSHA256:targetHash,entries:[
    .init(source:0,target:0,basis:.identity),.init(source:1,target:0,basis:.identity)])
reject({try duplicates.validate(source:rig,target:target)},"duplicate target mapping")
let wrongTree=V15RigRetargetMapping(sourceSHA256:sourceHash,targetSHA256:targetHash,entries:[
    .init(source:0,target:1,basis:.identity),.init(source:1,target:0,basis:.identity)])
reject({try wrongTree.validate(source:rig,target:target)},"reversed hierarchy")
let badBasis=V15RigRetargetMapping(sourceSHA256:sourceHash,targetSHA256:targetHash,entries:[
    .init(source:0,target:0,basis:.init(x:0,y:0,z:0,w:0))])
reject({try badBasis.validate(source:rig,target:target)},"invalid mapping basis")
print("V15_RIG_CONTRACT PASS")

let specs=[
    V15AnimationSpec(id:"idle",duration:1,clock:.elapsed,loop:.cycle,markers:[]),
    V15AnimationSpec(id:"walk",duration:1.5,clock:.travel,loop:.cycle,markers:[]),
    V15AnimationSpec(id:"reach",duration:0.5,clock:.elapsed,loop:.once,
        markers:[.init(id:"contact",phase:0.5),.init(id:"finish",phase:1)])
]
let edges=specs.flatMap{a in specs.filter{$0.id != a.id}.map{b in
    V15AnimationTransition(from:a.id,to:b.id,blendSeconds:0.24)
}}
let graph=try V15AnimationGraph(initial:"idle",clips:specs,transitions:edges)
reject({_ = try V15AnimationGraph(initial:"missing",clips:specs,transitions:edges)},"missing initial")
reject({_ = try V15AnimationGraph(initial:"idle",clips:specs+specs,transitions:edges)},"duplicate clips")
reject({_ = try V15AnimationGraph(initial:"idle",clips:specs,transitions:edges+edges)},"duplicate edges")
let missingMarkers=V15AnimationSpec(id:"bad",duration:1,clock:.elapsed,loop:.once,
    markers:[.init(id:"a",phase:0.9),.init(id:"b",phase:0.1)])
check(!missingMarkers.valid,"unordered markers")
var actor=try V15AnimationController(graph:graph,initialPhase:0.2)
func tick(_ target:String,_ time:Double=0.1,_ travel:Double=0,_ paused:Bool=false)throws->V15AnimationStep{
    try actor.step(.init(requested:target,elapsed:time,travel:travel,paused:paused))
}
let first=try tick("walk",0.1,0.15)
check(first.sample.from.clip=="idle" && first.sample.to.clip=="walk","first transition")
check(first.sample.blend>0 && first.sample.blend<1,"eased transition")
let interruption=try tick("reach",0.1,0.15)
check(interruption.sample.to.clip=="walk" && actor.queued=="reach","defer interruption")
let finalBlend=try tick("reach",0.1,0.15)
check(finalBlend.sample.blend==1 && finalBlend.sample.to.clip=="walk","complete old blend")
let next=try tick("reach")
check(next.sample.from==finalBlend.sample.to && next.sample.to.clip=="reach","continuous handoff")
let beforePause=actor.sample
let paused=try tick("idle",0.1,0.5,true)
check(paused.sample==beforePause && paused.events.isEmpty,"pause freezes clip and blend")
var events=[V15AnimationEvent]()
for _ in 0..<10{events += try tick("reach").events}
check(events.map(\.marker)==["contact","finish"],"one shot markers once")
check(actor.completed && actor.phase==1,"one shot holds end")
let after=try tick("reach")
check(after.events.isEmpty,"no repeat finish")
let prior=actor.sample
reject({_ = try tick("missing")},"missing requested clip")
check(actor.sample==prior,"invalid request is transactional")
reject({_ = try tick("idle",0.2)},"oversized time step")
reject({_ = try tick("idle",0.1,.infinity)},"invalid travel")
let loop=V15AnimationSpec(id:"loop",duration:0.1,clock:.travel,loop:.cycle,
    markers:[.init(id:"mid",phase:0.5),.init(id:"end",phase:1)])
let loopGraph=try V15AnimationGraph(initial:"loop",clips:[loop],transitions:[])
var loopController=try V15AnimationController(graph:loopGraph)
let loopResult=try loopController.step(.init(requested:"loop",elapsed:0.1,travel:0.5,paused:false))
check(loopResult.events.count==10,"bounded wrap marker crossings")
check(Set(loopResult.events).count==10,"distinct event identities per cycle")
check(loopController.cycle==5 && loopController.phase==0,"wrap phase")
var gate=V15AnimationEventGate()
check(gate.open(1),"open event scope")
check(gate.accept(events,scope:1,frame:1,eligible:true)==events,"accept authored events")
check(gate.accept(events,scope:1,frame:1,eligible:true).isEmpty,"duplicate frame")
check(gate.accept(events,scope:1,frame:2,eligible:true).isEmpty,"duplicate event")
check(gate.accept(events,scope:2,frame:3,eligible:true).isEmpty,"unopened scope")
check(gate.open(2),"new scope")
check(gate.accept(events,scope:2,frame:1,eligible:false).isEmpty,"ineligible frame")
check(gate.accept(events,scope:2,frame:1,eligible:true).isEmpty,"ineligible receipt cannot replay")
check(!gate.open(1),"cannot reopen retired scope")
for i in 0..<10000{
    let requested=specs[(i/3)%specs.count].id
    let result=try tick(requested,0.01,0.01)
    check(result.sample.valid,"finite blend under interruption")
    check(result.events.count<=16,"bounded events per frame")
}
print("V15_ANIMATION_GRAPH PASS")
