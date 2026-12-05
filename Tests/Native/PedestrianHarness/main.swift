import Foundation
func check(_ c:@autoclosure()->Bool,_ m:String){if !c(){fatalError(m)}}
let routes:[[Double]]=[[-100,0,100,0,1,1],[100,0,-100,0,1,0]]
let a=try V12PedestrianSimulation(rows:routes)
let b=try V12PedestrianSimulation(rows:routes)
for _ in 0..<500 {a.advance(x:0,z:0,dt:0.1,target:12);b.advance(x:0,z:0,dt:0.1,target:12)}
check(a.poses.count>0 && a.poses.count<=12,"population cap")
check(a.poses.map{$0.id}==b.poses.map{$0.id} && a.poses.map{$0.x}==b.poses.map{$0.x},"deterministic")
check(a.poses.allSatisfy{$0.z==0 && abs($0.x)<=100},"stay on route")
let count=a.spawned
for _ in 0..<30{a.advance(x:0,z:0,dt:0.1,target:0)}
check(a.spawned==count,"admission budget")
a.advance(x:1000,z:1000,dt:0.1,target:0)
check(a.poses.isEmpty && a.retired>0,"retire distant")
do{_ = try V12PedestrianSimulation(rows:[[0,0,10,0,1,1],[20,0,0,0,1,0]]);fatalError("disconnected route accepted")}catch{}
print("V12 sidewalk simulation PASS")
