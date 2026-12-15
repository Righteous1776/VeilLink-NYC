import Foundation

typealias A=V15ActorLoadAdmission
func check(_ b:@autoclosure ()->Bool,_ label:String){precondition(b(),label)}
func token(_ value:UInt64?)->UInt64{
    guard let value else{fatalError("missing admission token")}
    return value
}
var cases=0
// Exhaustion is bounded across an arbitrary number of owner pulses.
// Before each deadline even a large number of render requests does not
// create another worker or alter the admission deadline.
do{
    var state=A()
    var now=100.0
    for i in 0..<8{
        let t=token(state.begin(now:now))
        check(state.snapshot.attempts==i+1,"attempt counter")
        check(state.begin(now:now)==nil,"one acquisition in flight")
        check(!state.denied(t+1,now:now),"stale denial")
        check(state.denied(t,now:now),"deny current acquisition")
        check(!state.denied(t,now:now),"duplicate denial")
        if i<7{
            check(state.waitingForPermit,"waiting state")
            let deadline=state.snapshot.retryAt!
            check(deadline>now,"forward retry")
            for _ in 0..<100{
                check(state.begin(now:deadline-0.000001)==nil,"no early retry")
            }
            now=deadline
        }
        cases+=1
    }
    check(state.failure == .admissionExhausted && state.terminal,"explicit exhaustion")
    check(state.snapshot.deferrals==8 && state.snapshot.starts==0,"no workers on denial")
    for _ in 0..<1000{check(state.begin(now:now+100)==nil,"terminal cannot spin")}
}
// Every possible permitted recovery point, including the last attempt.
for recovery in 0..<8{
    var state=A()
    var now=0.0
    for _ in 0..<recovery{
        let t=token(state.begin(now:now))
        check(state.denied(t,now:now),"temporary denial")
        now=state.snapshot.retryAt!
    }
    let t=token(state.begin(now:now))
    check(!state.received(t),"no completion before admission")
    check(state.admitted(t),"admission succeeds")
    check(state.begin(now:now+50)==nil,"no additional worker while loading")
    check(!state.admitted(t),"duplicate admission")
    check(!state.received(t+1),"wrong worker generation")
    check(state.received(t),"owner consumes response")
    check(state.phase == .validating(t),"not yet published")
    check(!state.validated(t+1),"wrong validation generation")
    check(state.validated(t),"native policy accepted")
    check(state.phase == .ready && state.terminal,"ready only after validation")
    check(state.snapshot.starts==1 && state.snapshot.completed==1 &&
          state.snapshot.attempts==recovery+1 && state.snapshot.deferrals==recovery,
          "exact lifecycle census")
    check(!state.received(t) && !state.validated(t),"no duplicate publication")
    check(state.begin(now:now+100)==nil,"ready core never reloaded")
    cases+=1
}
// Invalid or backwards clock cannot waive backoff or consume a retry.
do{
    var state=A()
    for time in [Double.nan,Double.infinity,-1]{
        check(state.begin(now:time)==nil,"invalid initial clock")
    }
    let t=token(state.begin(now:10))
    check(!state.denied(t,now:9),"regressed denial")
    check(state.denied(t,now:10),"correct owner time")
    let original=state.snapshot
    for time in [Double.nan,-1,9,10,10.124999]{
        check(state.begin(now:time)==nil,"invalid or early retry")
    }
    check(state.snapshot==original,"no state drift")
    let t2=token(state.begin(now:10.125))
    check(t2 != t && state.admitted(t2),"exact boundary admitted")
    check(!state.received(t),"old token excluded")
    check(state.received(t2),"new response")
    check(state.reject(t2,reason:.nativePolicy),"native rejection")
    check(state.failure == .nativePolicy && state.terminal,"policy failure is terminal")
    check(!state.validated(t2),"no core after policy failure")
    check(state.begin(now:20)==nil,"no retry of invalid native policy")
    cases+=1
}
for reason in [A.Failure.invalidAsset,.nativePolicy,.workerFailure]{
    var state=A()
    let t=token(state.begin(now:0))
    check(state.admitted(t) && state.received(t),"response")
    check(!state.reject(t,reason:.admissionExhausted),"wrong failure classification")
    check(state.reject(t,reason:reason),"terminal validation failure")
    check(state.failure==reason && state.terminal,"diagnosis retained")
    check(!state.validated(t) && state.begin(now:100)==nil,"no failed data publication")
    cases+=1
}
// Retirement at every phase invalidates the token and deadlines.
for stop in 0...6{
    var state=A()
    var t:UInt64=0
    if stop>=1{t=token(state.begin(now:0))}
    if stop==2{check(state.denied(t,now:0),"wait")}
    if stop>=3{check(state.admitted(t),"load")}
    if stop>=4{check(state.received(t),"validate")}
    if stop>=5{check(state.validated(t),"ready")}
    state.retire();state.retire()
    check(state.phase == .retired && state.terminal,"retired")
    check(state.snapshot.retryAt==nil && state.begin(now:100)==nil,"no post-retirement retry")
    check(!state.received(t) && !state.admitted(t) &&
          !state.validated(t) && !state.denied(t,now:100),"no stale transitions")
    cases+=1
}
do{
    var state=A(policy:.init(maximumAttempts:1,delays:[]))
    let t=token(state.begin(now:0))
    check(state.denied(t,now:0) && state.failure == .admissionExhausted,"one-attempt policy")
    cases+=1
}
print("V15_ACTOR_ADMISSION PASS cases=\(cases) bounded retries, monotonic timing, native validation and retirement")

// Mailbox allows exactly one response per armed generation. Multiple
// concurrent completions are deliberately attempted; no actual game
// resources are allocated by this fixture.
do{
    let m=V15ActorLoadMailbox<Int>()
    check(!m.arm(0) && !m.publish(1,token:1),"unarmed response denied")
    check(m.arm(1) && m.busy,"arm")
    check(!m.arm(1) && !m.arm(2),"single slot")
    check(!m.publish(9,token:2),"wrong response")
    DispatchQueue.concurrentPerform(iterations:128){i in _=m.publish(i,token:1)}
    let value=m.take()
    check(value?.0==1 && (0..<128).contains(value!.1),"exactly one winning response")
    check(m.take()==nil && !m.busy,"drained")
    check(!m.publish(0,token:1),"late duplicate")
    check(!m.arm(1),"consumed generation cannot be armed again")
    check(m.arm(2),"next token")
    check(!m.publish(0,token:1) && m.publish(7,token:2),"new generation")
    check(m.take()?.1==7,"new response")
    m.close()
    check(!m.arm(3) && !m.publish(1,token:2) && !m.busy,"closed")
}
final class Tracked {
    let release:()->Void
    init(_ release:@escaping()->Void){self.release=release}
    deinit{release()}
}
do{
    let m=V15ActorLoadMailbox<Tracked>()
    var releases=0
    check(m.arm(5),"arm tracked")
    check(m.publish(Tracked{
        // A destructor re-entering the mailbox proves close did not
        // execute expensive destruction while holding the handoff lock.
        check(!m.busy,"destruction outside lock")
        releases+=1
    },token:5),"publish tracked")
    m.close()
    check(releases==1,"retired value destroyed exactly once")
}
for i in 1...128{
    let m=V15ActorLoadMailbox<Int>()
    check(m.arm(UInt64(i)),"race arm")
    DispatchQueue.concurrentPerform(iterations:2){n in
        if n==0{_ = m.publish(i,token:UInt64(i))}
        else{m.close()}
    }
    check(m.take()==nil && !m.busy,"late response cannot survive close")
}
print("V15_ACTOR_MAILBOX PASS concurrent completion, duplicate rejection and 128 retirement races")
