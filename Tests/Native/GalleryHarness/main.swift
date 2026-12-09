import Foundation
func check(_ value:@autoclosure ()->Bool,_ name:String) {precondition(value(),name)}
let layout=try V15GalleryLayout.standard()
check(layout.exhibits.count==8,"exhibits")
check(layout.pillars.count==4,"pillars")
let scene=V15GalleryMesh.gallery(layout)
let vehicle=V15GalleryMesh.craft()
check(scene.valid && vehicle.valid,"mesh validation")
check(MemoryLayout<V15GalleryVertex>.stride==32,"vertex ABI")
var arbiter=V15GalleryInputArbiter()
arbiter.setController(.init(depth:1),connected:true)
check(arbiter.value.idle,"neutral rearm")
arbiter.setController(.neutral,connected:true)
arbiter.setController(.init(depth:1),connected:true)
check(arbiter.owner == .controller,"controller admission")
arbiter.setTouch(.init(horizontal:1),active:true)
check(arbiter.owner == .touch,"touch priority")
arbiter.setTouch(.neutral,active:false)
arbiter.setController(.init(depth:1),connected:true)
check(arbiter.value.idle,"held controller blocked")
var sim=try V15GallerySimulation(layout:layout,profile:.init(layout:layout))
sim.advance(elapsed:1,input:.init(depth:1))
check(sim.tick==0,"paused")
sim.setPaused(false)
for _ in 0..<600 {sim.advance(elapsed:1.0/30,input:.init(depth:1))}
check(layout.clear(sim.profile.pose.position),"bounds")
check(sim.profile.pose.position.z>=layout.bounds.minimum.z,"bounded movement")
let tick=sim.tick
sim.advance(elapsed:.infinity,input:.init(depth:1))
check(sim.tick==tick,"invalid time")
sim.setPaused(true)
check(sim.velocity == .zero,"pause clears input")
sim.returnToStart()
check(sim.profile.pose.position==layout.spawn,"return")
for x in [-17.0,0,17.0] {
    for z in [-25.0,0,12.0] {
        for yaw in [-Double.pi,0,Double.pi] {
            let camera=V15GalleryCamera.frame(pose:.init(position:.init(x:x,y:2,z:z),yaw:yaw),layout:layout)
            check(camera.valid,"camera finite")
        }
    }
}
var ledger=V15GalleryFrameLedger()
check(!ledger.consume(.init(submission:1,simulationTick:1,completed:false)),"failed GPU receipt")
check(ledger.consume(.init(submission:2,simulationTick:2,completed:true)),"GPU completion")
check(!ledger.consume(.init(submission:1,simulationTick:1,completed:true)),"stale GPU receipt")
ledger.reset()
check(ledger.accepted==nil,"GPU ledger reset")
let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
defer {try? FileManager.default.removeItem(at:root)}
let url=root.appendingPathComponent("gallery.json")
var profile=V15GalleryProfile(layout:layout)
profile.pose.position=layout.exhibits[0].center
try V15GalleryStore(url:url).save(profile,layout:layout)
let runtime=try V15GalleryRuntime(layout:layout,store:.init(url:url))
runtime.pause(false)
try runtime.collect(layout.exhibits[0].id)
check(runtime.snapshot.score==5,"first collection")
do {try runtime.collect(layout.exhibits[0].id);fatalError("duplicate collection")} catch {}
let resumed=try V15GalleryRuntime(layout:layout,store:.init(url:url))
check(resumed.snapshot.collected==runtime.snapshot.collected,"restore")
try resumed.home()
check(resumed.snapshot.pose.position==layout.spawn,"saved return")
let bad=root.appendingPathComponent("blocked")
try Data([1]).write(to:bad)
let blocked=try V15GalleryRuntime(layout:layout,store:.init(url:bad.appendingPathComponent("child")))
blocked.pause(false)
blocked.advance(0.05,input:.init(depth:1))
do {try blocked.checkpoint();fatalError("write accepted")} catch {}
try Data("{\"schema\":99}".utf8).write(to:url)
let protected=V15GalleryStore(url:url)
do {_ = try protected.load(layout);fatalError("corrupt accepted")} catch {}
check(protected.protected,"protected")
print("V15 Gallery Swift regression passed; scene vertices \(scene.vertices.count), craft \(vehicle.vertices.count)")
