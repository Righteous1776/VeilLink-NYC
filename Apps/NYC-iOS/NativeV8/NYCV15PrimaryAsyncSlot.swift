import Foundation

/// Single producer/single consumer mailbox. No access to the render owner
/// or live world from a preparation job. Result handoff is lock-protected.
final class V15PrimaryAsyncSlot<Value>{
    private let lock=NSLock()
    private var value:Result<Value,Error>?
    private var running=false
    func start(queue:DispatchQueue,work:@escaping ()throws->Value)->Bool{
        lock.lock()
        guard !running,value==nil else{lock.unlock();return false}
        running=true;lock.unlock()
        queue.async{[self] in
            let result=Result{try work()}
            lock.lock();value=result;running=false;lock.unlock()
        }
        return true
    }
    func take()->Result<Value,Error>?{
        lock.lock();defer{lock.unlock()}
        let result=value;value=nil
        return result
    }
    var busy:Bool{
        lock.lock();defer{lock.unlock()}
        return running || value != nil
    }
}
/// Lease is released at most once, even when worker, aborted presentation,
/// and a GPU retirement completion race on different queues.
final class V15PrimaryAllocationLease{
    private let lock=NSLock()
    private var release:(()->Void)?
    init(_ release:@escaping ()->Void){self.release=release}
    func finish(){
        lock.lock();let f=release;release=nil;lock.unlock();f?()
    }
    deinit{finish()}
}
final class V15PrimaryRetirementSignal{
    private let lock=NSLock()
    private var done=false
    func complete(){lock.lock();done=true;lock.unlock()}
    var finished:Bool{lock.lock();defer{lock.unlock()};return done}
}
