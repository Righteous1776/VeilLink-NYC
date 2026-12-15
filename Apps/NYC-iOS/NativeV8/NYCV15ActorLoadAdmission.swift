import Foundation

/// Owner-thread admission lifecycle for the actor loader. A temporary
/// denied resource permit is not a corrupt asset pack. Conversely an
/// invalid pack or native configuration failure is terminal; retrying it
/// would waste memory and CPU. The worker never mutates this state.
struct V15ActorLoadAdmission {
    enum Phase:Equatable {
        case idle
        case waiting
        case acquiring(UInt64)
        case loading(UInt64)
        case validating(UInt64)
        case ready
        case failed(Failure)
        case retired
    }
    enum Failure:String,Equatable {
        case admissionExhausted,invalidAsset,nativePolicy,workerFailure
    }
    struct Policy:Equatable {
        let maximumAttempts:Int
        let delays:[Double]
        init(maximumAttempts:Int=8,delays:[Double]=[0.125,0.25,0.5,1,2,2,2]) {
            precondition((1...16).contains(maximumAttempts))
            precondition(delays.count==maximumAttempts-1 &&
                delays.allSatisfy{$0.isFinite && $0>0 && $0<=5})
            self.maximumAttempts=maximumAttempts;self.delays=delays
        }
    }
    struct Snapshot:Equatable {
        let phase:Phase
        let attempts:Int
        let deferrals:Int
        let starts:Int
        let completed:Int
        let retryAt:Double?
    }
    private let policy:Policy
    private(set) var phase:Phase = .idle
    private var attempts=0,deferrals=0,starts=0,completed=0
    private var nextToken:UInt64=1
    private var lastTime:Double?
    private var retryAt:Double?
    init(policy:Policy=Policy()){self.policy=policy}
    var snapshot:Snapshot {
        .init(phase:phase,attempts:attempts,deferrals:deferrals,starts:starts,
              completed:completed,retryAt:retryAt)
    }

    /// Only the owner can request a permit. No timer or extra worker is
    /// created while admission is denied. Invalid/regressed time never
    /// opens a waiting deadline or changes the attempt counter.
    mutating func begin(now:Double)->UInt64? {
        guard now.isFinite,now>=0,lastTime.map({now >= $0}) ?? true else{return nil}
        lastTime=now
        switch phase {
        case .idle:break
        case .waiting:
            guard let retryAt,now>=retryAt else{return nil}
        default:return nil
        }
        guard attempts<policy.maximumAttempts else{
            phase = .failed(.admissionExhausted);retryAt=nil;return nil
        }
        guard nextToken<UInt64.max else{
            phase = .failed(.workerFailure);retryAt=nil;return nil
        }
        let token=nextToken
        nextToken+=1;attempts+=1;retryAt=nil
        phase = .acquiring(token)
        return token
    }
    /// A failed reservation has no worker completion. Consume exactly one
    /// attempt and set the next permitted owner pulse time.
    @discardableResult
    mutating func denied(_ token:UInt64,now:Double)->Bool{
        guard phase == .acquiring(token),now.isFinite,now>=0,
              lastTime.map({now >= $0}) ?? true else{return false}
        lastTime=now;deferrals+=1
        if attempts>=policy.maximumAttempts{
            phase = .failed(.admissionExhausted);retryAt=nil
        }else{
            let deadline=now+policy.delays[attempts-1]
            guard deadline.isFinite,deadline>now else{
                phase = .failed(.admissionExhausted);retryAt=nil;return true
            }
            retryAt=deadline;phase = .waiting
        }
        return true
    }
    @discardableResult
    mutating func admitted(_ token:UInt64)->Bool{
        guard phase == .acquiring(token) else{return false}
        starts+=1;phase = .loading(token);return true
    }
    /// The response enters validation, not ready. Native configuration
    /// must succeed before any mesh, actor pose or checkpoint is published.
    @discardableResult
    mutating func received(_ token:UInt64)->Bool{
        guard phase == .loading(token) else{return false}
        completed+=1;phase = .validating(token);return true
    }
    @discardableResult
    mutating func validated(_ token:UInt64)->Bool{
        guard phase == .validating(token) else{return false}
        phase = .ready;return true
    }
    @discardableResult
    mutating func reject(_ token:UInt64,reason:Failure)->Bool{
        guard phase == .validating(token),reason != .admissionExhausted else{return false}
        phase = .failed(reason);return true
    }
    mutating func retire(){
        phase = .retired;retryAt=nil
    }
    var terminal:Bool {
        switch phase{
        case .ready,.failed,.retired:return true
        default:return false
        }
    }
    var waitingForPermit:Bool{phase == .waiting}
    var failure:Failure?{
        if case .failed(let reason)=phase{return reason}
        return nil
    }
}

/// Worker response mailbox with one in-flight token. Lock covers only the
/// value handoff; decode/native validation and permit callbacks are never
/// executed under it. Retirement discards late worker values.
final class V15ActorLoadMailbox<Value> {
    private let lock=NSLock()
    private var expected:UInt64?
    private var lastArmed:UInt64=0
    private var response:(UInt64,Value)?
    private var retired=false
    func arm(_ token:UInt64)->Bool{
        lock.lock();defer{lock.unlock()}
        guard !retired,token>lastArmed,expected==nil,response==nil else{return false}
        lastArmed=token;expected=token;return true
    }
    @discardableResult
    func publish(_ value:Value,token:UInt64)->Bool{
        lock.lock();defer{lock.unlock()}
        guard !retired,expected==token,response==nil else{return false}
        response=(token,value);return true
    }
    func take()->(UInt64,Value)?{
        lock.lock();defer{lock.unlock()}
        guard !retired,let result=response else{return nil}
        response=nil;expected=nil
        return result
    }
    func close(){
        // Release potentially expensive actor-core value outside the lock.
        lock.lock()
        retired=true;expected=nil
        let old=response;response=nil
        lock.unlock()
        withExtendedLifetime(old){}
    }
    var busy:Bool{
        lock.lock();defer{lock.unlock()}
        return expected != nil || response != nil
    }
}
