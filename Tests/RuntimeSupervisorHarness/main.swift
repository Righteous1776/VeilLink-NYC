import Foundation
func sample(_ frames:Int,_ work:Int=0,_ phase:String="running",_ lost:Bool=false,_ kind:String="gpu-completed") -> NYCRuntimeHealth.Sample {
    .init(frames: frames, maintenanceUnits: work, phase: phase, completionKind: kind, contextLost: lost, quality:"original")
}
func ping(_ h:inout NYCRuntimeHealth,_ time:Double)->Int { if case .ping(let token)=h.tick(now:time){return token};fatalError("expected ping") }
func check(_ value: @autoclosure ()->Bool,_ name:String) { precondition(value(),name); print("PASS",name) }
var h=NYCRuntimeHealth();h.start(now:0,active:true)
let t=ping(&h,0);check(h.tick(now:1) == .idle,"single outstanding ping")
check(h.receive(token:t,now:1,sample:sample(1)) == .idle,"valid heartbeat")
let t2=ping(&h,5);check(h.receive(token:t,now:6,sample:sample(999)) == .idle && h.accepts(token:t2),"stale reply ignored")
check(h.tick(now:20) == .failure("web-content-unresponsive"),"JS hang detected")
h.start(now:30,active:true);let t3=ping(&h,30);_=h.receive(token:t3,now:30,sample:sample(1));
for time in stride(from:35.0,to:60.0,by:5.0){let id=ping(&h,time);_=h.receive(token:id,now:time,sample:sample(1))}
check(h.tick(now:60) == .failure("frame-progress-timeout"),"live JS without frame progress fails")
h.start(now:70,active:true);let before=ping(&h,70);h.setActive(false,now:71);check(h.tick(now:500) == .idle,"background exempt")
h.setActive(true,now:500);let after=ping(&h,500);check(!h.accepts(token:before) && h.accepts(token:after),"resume rejects stale background reply")
check(h.receive(token:after,now:501,sample:sample(1,0,"running",true)) == .failure("runtime-gpu-failure"),"context loss is terminal")
h.start(now:0,active:true);let x=ping(&h,0);_=h.receive(token:x,now:0,sample:sample(1,1,"maintenance"));
for time in stride(from:5.0,to:120.0,by:5.0){let id=ping(&h,time);_=h.receive(token:id,now:time,sample:sample(1,Int(time),"maintenance"))}
check(h.tick(now:120) == .failure("gpu-maintenance-deadline"),"maintenance total deadline even with progress")
h.start(now:0,active:true);let y=ping(&h,0);_=h.receive(token:y,now:0,sample:sample(4));let z=ping(&h,5);check(h.receive(token:z,now:5,sample:sample(3)) == .failure("runtime-counter-regression"),"counter regression rejected")
h.start(now:0,active:true);let invalid=ping(&h,0);check(h.receive(token:invalid,now:0,sample:nil) == .failure("invalid-runtime-heartbeat"),"invalid payload fails closed")

let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
defer { try? FileManager.default.removeItem(at:dir) }
let store=NYCCheckpointStore(url:dir.appendingPathComponent("state.json"))
let validEntities=Dictionary(uniqueKeysWithValues:["person","car","cyclist","helicopter"].map{($0,NYCPlayerCheckpoint.Entity(x:10,y:20,z:30,heading:1))})
func checkpoint(_ ts:Double,_ mode:String="car",_ entities:[String:NYCPlayerCheckpoint.Entity]=validEntities)->NYCPlayerCheckpoint { .init(version:1,savedAt:ts,activeMode:mode,entities:entities) }
check(store.load()==nil,"missing checkpoint is safe")
let saved=try store.save(checkpoint(1000));check(saved && store.load()?.savedAt==1000,"atomic checkpoint persistence")
let old=try store.save(checkpoint(999));check(!old && store.load()?.savedAt==1000,"stale checkpoint rejected")
let bad=try store.save(checkpoint(1001,"invalid"));check(!bad && store.load()?.activeMode=="car","invalid mode rejected")
var malformed=validEntities;malformed["car"] = .init(x:.infinity,y:0,z:0,heading:0)
let nonfinite=try store.save(checkpoint(1001,"car",malformed));check(!nonfinite && store.load()?.savedAt==1000,"nonfinite coordinates rejected")
let incomplete=try store.save(checkpoint(1001,"car",[: ]));check(!incomplete,"missing player entities rejected")
let update=try store.save(checkpoint(1002,"helicopter"));check(update && store.load()?.activeMode=="helicopter","new checkpoint replaces old atomically")
check(store.restoreJSON() != nil,"native JSON restore")
try Data("corrupt".utf8).write(to:store.url);check(store.load()==nil,"corrupt disk checkpoint rejected")
let repair=try store.save(checkpoint(1003));check(repair && store.load()?.savedAt==1003,"checkpoint repair after corruption")
