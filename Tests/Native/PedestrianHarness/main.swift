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

let far=try V12PedestrianSimulation(rows:[[-300,129,300,129,1,1],[300,129,-300,129,1,0]])
// Existing fixtures validate determinism; verify candidate cache and work bounds.
let cached=try V12PedestrianSimulation(rows:routes)
for _ in 0..<100{cached.advance(x:0,z:0,dt:0.1,target:96)}
check(cached.candidateRebuilds==1,"stable observer cell caches route candidates")
check(cached.candidateChecks<=100*UInt64(V12PedestrianSimulation.admissionScanLimit),"bounded admission")
check(cached.nearUpdates>0,"near actor work measured")
cached.advance(x:65,z:0,dt:0.1,target:96)
check(cached.candidateRebuilds==2,"cell change rebuilds candidates")
// Admit at 55 m, then move the observer far enough to exercise staggered updates.
let lod=try V12PedestrianSimulation(rows:routes)
lod.advance(x:0,z:0,dt:0.1,target:2)
check(lod.poses.count==2,"LOD fixture admission")
for _ in 0..<4{lod.advance(x:0,z:145,dt:0.1,target:0)}
check(lod.farUpdates==4 && lod.nearUpdates==0,"far actors staggered 5 Hz")
check(lod.poses.count==2,"far LOD keeps identities")
_ = far
print("V12 pedestrian budgets: cached route index, bounded admission, measured near/far work PASS")

let original=try V12PedestrianSimulation(rows:routes)
for _ in 0..<100{original.advance(x:0,z:0,dt:0.1,target:8)}
let state=original.capture()
let recreated=try V12PedestrianSimulation(rows:routes)
check(recreated.restore(state),"restore checkpoint")
check(recreated.capture()==state,"exact pedestrian state round trip")
let bad=V12PedestrianCheckpoint(people:[.init(id:1,route:999,s:0,speed:0,distance:0,visits:0,deferred:0)],nextID:2,tick:1)
check(!recreated.restore(bad) && recreated.capture()==state,"atomic invalid route rejection")
for _ in 0..<100{original.advance(x:0,z:0,dt:0.1,target:0);recreated.advance(x:0,z:0,dt:0.1,target:0)}
check(original.capture()==recreated.capture(),"continued actor identity and motion without new admissions")
print("V12 pedestrian checkpoint round trip and continuation PASS")
