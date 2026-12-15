import Foundation
func check(_ condition:@autoclosure()->Bool,_ label:String){
    precondition(condition(),label)
}
func point(_ x:Double,_ y:Double,_ z:Double)->V15RailPoint{.init(x:x,y:y,z:z)}
let segments:[V15RailSegment]=[
    .init(id:"surface",layer:.surface,authority:"fictional-fixture",points:[point(0,10,0),point(0,10,-40)]),
    .init(id:"ramp",layer:.elevated,authority:"fictional-fixture",points:[point(0,10,-40),point(0,18,-100)]),
    .init(id:"deck",layer:.elevated,authority:"fictional-fixture",points:[point(0,18,-100),point(20,18,-140)]),
    .init(id:"descent",layer:.tunnel,authority:"fictional-fixture",points:[point(20,18,-140),point(40,8,-210)])
]
let stops:[V15RailStop]=[
    .init(id:"A",offset:30,dwellTicks:12),
    .init(id:"B",offset:110,dwellTicks:18),
    .init(id:"C",offset:205,dwellTicks:10)
]
func source(_ s:[V15RailSegment]=segments,_ t:[V15RailStop]=stops)->V15RailRouteSource{
    .init(schema:1,id:"fictional-line",revision:"r1",segments:s,stops:t)
}
let route=try V15RailRoute(source())
check(route.length>215,"3D cumulative length")
check(route.sample(0)?.position==point(0,10,0),"start")
check(route.sample(40)?.position==point(0,10,-40),"exact segment seam")
let ramp=route.sample(70)!
check(ramp.layer == .elevated && ramp.position.y>10 && ramp.pitch>0,"independent elevated sample")
check(route.sample(200)?.layer == .tunnel,"independent tunnel sample")
check(route.sample(-1)==nil && route.sample(.nan)==nil && route.sample(route.length+1)==nil,"invalid sample")
check(!route.covered(from:35,to:45){$0.layer == .surface},"coverage crosses independent layer")
check(route.covered(from:35,to:45){_ in true},"resident crossing")
let encoded=try JSONEncoder().encode(source())
let decoded=try JSONDecoder().decode(V15RailRouteSource.self,from:encoded)
check(decoded==source(),"source round trip")
do{
    _=try V15RailRoute(source([segments[0],.init(id:"gap",layer:.tunnel,authority:"fixture",points:[point(0,0,-40),point(0,0,-60)])]))
    fatalError("accepted discontinuity")
}catch V15RailFault.discontinuity{}
do{
    _=try V15RailRoute(source(segments,[stops[0],stops[0]]))
    fatalError("accepted duplicate station")
}catch V15RailFault.invalidStation{}
let dt=V15RailRuntime.step
var train=try V15RailRuntime(route:route,profile:.shuttle)
check(train.snapshot()?.doorsOpen==true,"initial station dwell")
let first=train.checkpoint
train.advance(seconds:1,input:.init(paused:true)){_ in true}
check(train.checkpoint==first,"paused train unchanged")
for _ in 0..<12{train.advance(seconds:dt,input:.init()){_ in true}}
check(train.snapshot()?.nextStop==1 && train.snapshot()?.doorsOpen==false,"departure")
let before=train.checkpoint
for _ in 0..<120{train.advance(seconds:dt,input:.init(automatic:false)){_ in true}}
check(train.checkpoint.offset==before.offset && train.checkpoint.speed==0,"manual neutral holds")
for _ in 0..<120{train.advance(seconds:dt,input:.init(throttle:1,automatic:false)){_ in true}}
check(train.checkpoint.offset>before.offset && train.checkpoint.speed>0,"manual game input")
let moving=train.checkpoint
let saved=try JSONEncoder().encode(moving)
var restored=try V15RailRuntime(route:route,profile:.shuttle)
try restored.restore(JSONDecoder().decode(V15RailCheckpoint.self,from:saved)){_ in true}
check(restored.checkpoint==moving,"checkpoint round trip")
for _ in 0..<60{
    train.advance(seconds:dt,input:.init()){_ in true}
    restored.advance(seconds:dt,input:.init()){_ in true}
}
check(train.checkpoint==restored.checkpoint,"deterministic continuation")
let heldAt=train.checkpoint.offset
train.advance(seconds:dt,input:.init()){_ in false}
check(train.checkpoint.phase == .held && train.checkpoint.offset==heldAt && train.checkpoint.speed==0,"missing track holds")
check(train.snapshot()?.doorsOpen==false,"missing track does not open doors")
train.advance(seconds:dt,input:.init()){_ in true}
check(train.checkpoint.phase == .moving,"resident recovery")
let receipt=train.checkpoint
do{
    try train.restore(moving){_ in false}
    fatalError("restored without coverage")
}catch V15RailFault.notResident{}
check(train.checkpoint==receipt,"failed restore atomic")
var visited=Set<Int>()
var sawElevated=false,sawTunnel=false
for _ in 0..<5000{
    train.advance(seconds:dt,input:.init()){_ in true}
    let frame=train.snapshot()!
    check(frame.cars.count==2 && frame.speed>=0 && frame.speed<=12,"bounded consist")
    check(frame.cars[0].center.offset>frame.cars[1].center.offset,"stable car order")
    check(frame.cars.allSatisfy{$0.center.position.valid && $0.pitch.isFinite && $0.heading.isFinite},"finite 3D poses")
    if frame.cars.contains(where:{$0.center.layer == .elevated}){sawElevated=true}
    if frame.cars.contains(where:{$0.center.layer == .tunnel}){sawTunnel=true}
    if frame.doorsOpen{visited.insert(frame.nextStop);check(frame.speed==0 && frame.distanceToStop==0,"station clamp")}
    if frame.phase == .finished{break}
}
check(train.checkpoint.phase == .finished && visited.contains(1) && visited.contains(2),"completed service")
check(sawElevated && sawTunnel,"all track layers represented")
let finished=train.checkpoint
train.advance(seconds:0.1,input:.init()){_ in true}
check(train.checkpoint==finished,"terminal stable")
print("V15 fictional 3D railway: validated independent layers, consist, manual/automatic travel, station dwell, streaming hold and deterministic checkpoint PASS")


// Independent layer seams shorter than the old sampling interval cannot
// disappear from the complete-consist residency contract.
let microSegments:[V15RailSegment]=[
    .init(id:"first",layer:.surface,authority:"fixture",points:[point(0,0,0),point(0,0,-40.2)]),
    .init(id:"short",layer:.elevated,authority:"fixture",points:[point(0,0,-40.2),point(0,0,-40.3)]),
    .init(id:"last",layer:.surface,authority:"fixture",points:[point(0,0,-40.3),point(0,0,-140)])
]
let microStops:[V15RailStop]=[.init(id:"one",offset:30,dwellTicks:10),.init(id:"two",offset:100,dwellTicks:10)]
let micro=try V15RailRoute(source(microSegments,microStops))
check(!micro.covered(from:40,to:41){$0.segment != "short"},"sub-sample span cannot be skipped")
check(!micro.covered(from:41,to:40){$0.segment != "short"},"reverse coverage retains span")
check(micro.covered(from:40,to:41){_ in true},"covered short span")
check(!micro.covered(from:40,to:41,limit:2){_ in true},"witness cap")
var microTrain=try V15RailRuntime(route:micro,profile:.shuttle)
var held=false
for _ in 0..<10000{
    microTrain.advance(seconds:dt,input:.init()){$0.segment != "short"}
    if microTrain.checkpoint.phase == .held{held=true;break}
}
check(held && microTrain.checkpoint.offset<40.2,"consist waits at missing span")
let stoppedMicro=microTrain.checkpoint
for _ in 0..<120{
    microTrain.advance(seconds:dt,input:.init()){$0.segment != "short"}
    check(microTrain.checkpoint.offset<40.2,"no travel through missing source")
    check(microTrain.checkpoint.offset>=stoppedMicro.offset,"no position rewind")
}
microTrain.advance(seconds:dt,input:.init()){_ in true}
check(microTrain.checkpoint.phase == .moving,"source recovery")
print("V15 rail exact short-span and layer seam coverage PASS")


// Zero-duration lifecycle frames are still input/clock barriers.
do{
    var clock=try V15RailRuntime(route:route,profile:.shuttle)
    let initial=clock.checkpoint
    clock.advance(seconds:dt*0.75,input:.init()){_ in true}
    clock.advance(seconds:0,input:.init(paused:true)){_ in true}
    clock.advance(seconds:dt*0.75,input:.init()){_ in true}
    check(clock.checkpoint==initial,"zero-duration pause clears old fraction")
    clock.advance(seconds:dt*0.25,input:.init()){_ in true}
    check(clock.checkpoint.tick==initial.tick+1,"fresh post-pause quantum only")
}
print("V15_RAIL_ZERO_DT_LIFECYCLE PASS")
