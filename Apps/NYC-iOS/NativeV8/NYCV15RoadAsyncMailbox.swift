import Foundation

/// Exactly one prepared payload may exist. All expensive work runs on a
/// private serial queue. The owner polls for completion and must retain
/// its reservation until the payload has been installed or discarded.
/// No worker is allowed to touch the world's native pointer or UI state.
final class V15RoadAsyncMailbox<Payload>{
    struct Completion{
        let token:UInt64
        let result:Result<Payload,Error>
        let elapsedNanoseconds:UInt64
    }
    private enum State{
        case idle
        case running(UInt64)
        case finished(Completion)
        case closed
    }
    private let lock=NSLock()
    private let queue=DispatchQueue(label:"nyc.v15.road.prepare",qos:.userInitiated)
    private var state:State = .idle
    @discardableResult func begin(token:UInt64,work:@escaping ()throws->Payload)->Bool{
        lock.lock()
        guard case .idle=state else{lock.unlock();return false}
        state = .running(token)
        lock.unlock()
        queue.async{[weak self] in
            guard let self else{return}
            let start=DispatchTime.now().uptimeNanoseconds
            let result=Result{try work()}
            let elapsed=DispatchTime.now().uptimeNanoseconds-start
            self.lock.lock()
            if case .running(let current)=self.state,current==token{
                self.state = .finished(.init(token:token,result:result,elapsedNanoseconds:elapsed))
            }
            self.lock.unlock()
        }
        return true
    }
    /// Transfer the completed payload to the serial owner. The caller
    /// consumes/drops it before starting another job. No result duplication.
    func take()->Completion?{
        lock.lock();defer{lock.unlock()}
        guard case .finished(let result)=state else{return nil}
        state = .idle
        return result
    }
    func close(){
        lock.lock()
        state = .closed
        lock.unlock()
        // A running task may finish, but cannot publish after closure.
    }
}
