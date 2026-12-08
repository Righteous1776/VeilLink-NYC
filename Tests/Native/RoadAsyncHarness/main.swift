import Foundation

enum FixtureError:Error{case expected}
let q=V15RoadAsyncMailbox<Int>()
let started=DispatchSemaphore(value:0),release=DispatchSemaphore(value:0)
precondition(q.begin(token:1,work:{
    started.signal();release.wait()
    return 17
}))
precondition(started.wait(timeout:.now()+5) == .success)
precondition(!q.begin(token:2,work:{99}))
precondition(q.take()==nil)
release.signal()
func wait<T>(_ q:V15RoadAsyncMailbox<T>)->V15RoadAsyncMailbox<T>.Completion{
    let deadline=DispatchTime.now().uptimeNanoseconds+5_000_000_000
    while DispatchTime.now().uptimeNanoseconds<deadline{
        if let r=q.take(){return r}
        Thread.sleep(forTimeInterval:0.001)
    }
    fatalError("completion missing")
}
let a=wait(q)
precondition(a.token==1)
let n=try a.result.get()
precondition(n==17 && q.take()==nil)
precondition(q.begin(token:2,work:{throw FixtureError.expected}))
let b=wait(q)
precondition(b.token==2)
if case .failure = b.result{}else{fatalError("missing failure")}
let started2=DispatchSemaphore(value:0),release2=DispatchSemaphore(value:0),done=DispatchSemaphore(value:0)
precondition(q.begin(token:3,work:{
    started2.signal();release2.wait();defer{done.signal()}
    return 91
}))
precondition(started2.wait(timeout:.now()+5) == .success)
q.close();release2.signal()
precondition(done.wait(timeout:.now()+5) == .success)
precondition(q.take()==nil && !q.begin(token:4,work:{5}))
print("V15 async preparation one ticket, duplicate rejection, result/error transfer and closed mailbox PASS")
