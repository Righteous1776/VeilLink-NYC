import Foundation

func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() { fatalError(message) }
}

var a = V12WorldAuthority()
var b = V12WorldAuthority()
for _ in 0..<60 { _ = a.advance(1.0/60) }
for _ in 0..<30 { _ = b.advance(1.0/30) }
check(a.clock.tick == 60 && a.clock.tick == b.clock.tick, "frame-rate independence")
check(a.advance(10) == 0 && a.clock.tick == 60, "stall must not replay")
check(a.advance(.nan) == 0 && a.advance(-1) == 0, "invalid delta")
check(abs(a.advance(0.2)-0.1)<1e-12 && a.clock.tick==66, "bounded catch-up")
_ = a.advance(1.0/120)
a.resetFraction()
check(a.advance(1.0/120)==0, "pause discards fractional time")
let car=V12EntityKey(kind:.traffic,id:7)
let pedestrian=V12EntityKey(kind:.pedestrian,id:7)
func observation(_ key:V12EntityKey,_ x:Double,_ z:Double)->V12EntityObservation {
    .init(key:key,x:x,z:z)
}
a.reconcile([observation(car,-1,1),observation(pedestrian,180,0)],observerX:0,observerZ:0)
check(a.snapshot.entities.count==2 && a.admitted==2, "namespaced IDs")
check(a.snapshot.cells[.init(x:-1,z:0)]==[car], "negative coordinate cell")
check(a.snapshot.entities[pedestrian]?.lod == .distant, "distance classification")
a.reconcile([observation(car,70,1)],observerX:0,observerZ:0)
check(a.retired==1 && a.snapshot.events.map{$0.action} == [.relocated,.lodChanged,.retired], "ordered lifecycle events")
check(a.snapshot.cells.count==1 && a.snapshot.entities[car]?.lod == .regular, "no stale membership")
a.reconcile([observation(car,70,1),observation(car,70,1)],observerX:0,observerZ:0)
check(a.invalidObservations==1 && a.rejectedSnapshots==1 && a.snapshot.entities.count==1, "reject duplicates atomically")
a.reconcile([observation(car,.infinity,1)],observerX:0,observerZ:0)
check(a.snapshot.entities.count==1 && a.invalidObservations==2, "reject nonfinite atomically")
a.reconcile([],observerX:0,observerZ:0)
check(a.snapshot.entities.isEmpty && a.retired==2, "retirement")
print("V12 world authority: fixed clock, bounded catch-up, pause, identities, spatial cells, LOD, lifecycle, invalid snapshot rejection PASS")

// Candidate scheduling fixture: no drawable or GPU receipt is involved.
var cadence=V12SimulationCadence(),independent=V12WorldAuthority()
for i in 0...120{_ = independent.advance(cadence.sample(now:Double(i)/60,active:true))}
check(independent.clock.tick==120,"timer clock advances without GPU admission")
_ = independent.advance(cadence.sample(now:10,active:false));independent.resetFraction()
_ = independent.advance(cadence.sample(now:100,active:true))
check(independent.clock.tick==120,"resume does not replay wall time")
_ = independent.advance(cadence.sample(now:110,active:true))
check(independent.clock.tick==120 && independent.clock.discardedSeconds>9,"long scheduler gap discarded")
print("V12 candidate cadence: independent timestamp fixture PASS (not production GPU fault injection)")

let mailbox=V12ScopedMailbox<[Int]>()
mailbox.publish([1],epoch:1)
let held=mailbox.read(epoch:1)!
mailbox.publish([2],epoch:1)
precondition(held==[1] && mailbox.read(epoch:1)==[2])
mailbox.publish([3],epoch:2)
mailbox.publish([4],epoch:1)
precondition(mailbox.read(epoch:1)==nil && mailbox.read(epoch:2)==[3])
print("V12 scoped immutable latest snapshot: same-scope replacement and stale rejection PASS")
