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
/// Release only after BOTH publication and completion of the old GPU
/// frame fence. A very fast fence can complete before the render owner
/// has installed the new presentation.
final class V15PrimaryRetirementSignal{
    private let lock=NSLock()
    private var published=false
    private var fenced=false
    private var releasing=false
    private var done=false
    private var release:(()->Void)?
    init(_ release:@escaping ()->Void = {}){self.release=release}
    private func advance(publication:Bool){
        lock.lock()
        if publication{published=true}else{fenced=true}
        guard published,fenced,!releasing else{lock.unlock();return}
        releasing=true
        let finish=release;release=nil
        lock.unlock()
        finish?()
        lock.lock();done=true;lock.unlock()
    }
    func publish(){advance(publication:true)}
    func complete(){advance(publication:false)}
    var finished:Bool{lock.lock();defer{lock.unlock()};return done}
}


/// Owner-thread ticket for exactly one speculative arrival. A cancelled
/// request remains reserved until its worker completion is drained. Returning
/// to the same direction cannot revive the cancelled generation.
struct V15ExpandedPreparationTicket{
    private(set) var target:V8CellID?
    private(set) var valid=false
    var busy:Bool{target != nil}
    mutating func begin(_ next:V8CellID)->Bool{
        guard target==nil else{return false}
        target=next;valid=true
        return true
    }
    mutating func want(_ next:V8CellID?){
        if target != next{valid=false}
    }
    mutating func cancel(){valid=false}
    mutating func finish(wanted:V8CellID?)->Bool{
        let accept=valid && target != nil && target==wanted
        target=nil;valid=false
        return accept
    }
}
