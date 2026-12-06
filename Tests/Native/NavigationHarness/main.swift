import Foundation
import simd
func lane(_ id:Int,_ x:Double,_ z:Double,_ dx:Double,_ dz:Double,_ length:Double,_ links:[Int])->V10RoadRouter.Lane{
 V10RoadRouter.Lane(id:id,x:x,z:z,dx:dx,dz:dz,length:length,links:links)
}
let lanes=[lane(0,0,0,1,0,100,[1]),lane(1,100,10,0,1,100,[]),lane(2,400,400,1,0,100,[])]
let curve=V10RoadRouter.Curve(from:0,to:1,x0:100,z0:0,x1:105,z1:0,x2:100,z2:5,x3:100,z3:10)
let router=try V10RoadRouter(.init(schema:"nyc-native-actors.v2",lanes:lanes,curves:[curve]))
let a=router.route(from:SIMD2(10,0),to:SIMD2(100,90))!
precondition(a.length>179 && a.length<185 && a.points.count>=12)
precondition(a.points.first==SIMD2(10,0) && a.points.last==SIMD2(100,90))
precondition(router.route(from:SIMD2(100,100),to:SIMD2(0,0))==nil)
precondition(router.route(from:SIMD2(0,0),to:SIMD2(450,400))==nil)
precondition(router.route(from:SIMD2(10,0),to:SIMD2(60,0))!.length==50)
precondition(a.project(SIMD2(50,0))!.along==40)
precondition(a.cue(at:a.project(SIMD2(50,0))!).contains("right"))
precondition(simd_distance(a.point(at:40),SIMD2(50,0))<0.001)
let root=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
let real=try V10RoadRouter(directory:root)
var found=false
for l in real.lanes where l.length>100 && !l.links.isEmpty{
 let b=real.lanes[l.links[0]]
 if b.length<80{continue}
 let start=l.point(5),end=b.point(b.length-5)
 if let route=real.route(from:start,to:end),route.length>20{
  precondition(simd_distance(route.points.first!,start)<=70 && simd_distance(route.points.last!,end)<=70)
  found=true;break
 }
}
precondition(found)
print("V10 navigation: directed links, disconnected rejection, same-lane route, projection and real road graph PASS")

let reverseProjection=V10Route((0...100).map{SIMD2(Double($0),0)})
precondition(reverseProjection.project(SIMD2(15,0),from:10,through:20)?.along==15)
precondition(reverseProjection.project(SIMD2(15,0),from:40,through:60)?.distance==25)
precondition(reverseProjection.project(SIMD2(15,0))?.along==15)
precondition(reverseProjection.project(SIMD2(Double.nan,0))==nil)
print("V13 navigation bounded projection and global recovery PASS")


let corridor=try V14LaneCorridor(lanes:lanes)
precondition(corridor.contains(x:64,z:0.5))
precondition(corridor.contains(x:0,z:-0.5))
precondition(!corridor.contains(x:64,z:3))
precondition(!corridor.contains(x:300,z:300))
let actualCorridor=try V14LaneCorridor(directory:root)
for l in real.lanes.prefix(100){let p=l.point(l.length/2);precondition(actualCorridor.contains(x:p.x,z:p.y))}
let stops=try V14SimulatedBusStop.load(directory:root)
precondition(!stops.isEmpty && Set(stops.map(\.lane)).count==stops.count)
print("V14 lane-corridor boundary and packed simulated-stop projection PASS")

let projection=try V14SimulatedBusStop.project(lane:0,x:0,z:0,dx:1,dz:0,length:50,s:20)
precondition(abs(projection.position.x-24.86)<1e-8 && abs(projection.position.y-1.45)<1e-8)
precondition(abs(projection.heading+Double.pi/2)<1e-8)
for stop in stops{precondition(stop.heading.isFinite && abs(stop.heading)<=Double.pi)}
do{_ = try V14SimulatedBusStop.project(lane:0,x:0,z:0,dx:2,dz:0,length:50,s:20);fatalError("Invalid transit direction accepted")}catch is V8PackError{}
print("V14 shared world/map stop placement PASS")
