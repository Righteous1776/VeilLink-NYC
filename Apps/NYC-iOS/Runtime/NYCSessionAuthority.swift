import Foundation

/// A04 candidate: the only owner of a WebView generation. No legacy bridge
/// activation yet. Effects are consumed synchronously on the MainActor.
@MainActor protocol NYCSessionHost: AnyObject {
    func setInput(_ enabled: Bool)
    func releaseInputs()
    func stopGPU()
    func detach()
}
@MainActor final class NYCSessionAuthority {
    typealias S = NYCRuntimeSupervisor
    struct Request: Equatable {
        let scope: S.Scope
        let hostID: UUID
        let token: UInt64
    }
    /// Created only from the native store's readback-verified Record, with the
    /// request captured before asynchronous IO. Never decoded from a JS packet.
    struct CheckpointReceipt {
        let request: Request
        let record: NYCCheckpointV2Store.Record
    }
    private(set) var supervisor = S()
    private(set) var hostID: UUID?
    private var host: (any NYCSessionHost)?
    private var outstanding: Request?
    private var token: UInt64 = 0
    private var retries: [TimeInterval] = []
    private var lastRetry: TimeInterval?
    private var retryAuthorized = false
    private(set) var faultCount = 0
    private(set) var detachCount = 0
    private(set) var recoveryRequests = 0
    private(set) var expectedBackend: S.Backend?
    private(set) var expectedViewport: (revision: UInt64,width: Int,height: Int)?
    private let factory: @MainActor (S.Scope,S.Backend?) throws -> any NYCSessionHost
    private let now: @MainActor () -> TimeInterval // active monotonic time
    private let world: NYCCheckpointV2Store.World
    private let notify: @MainActor (S.Command) -> Void

    init(world: NYCCheckpointV2Store.World,
         now: @escaping @MainActor () -> TimeInterval,
         factory: @escaping @MainActor (S.Scope,S.Backend?) throws -> any NYCSessionHost,
         notify: @escaping @MainActor (S.Command) -> Void = {_ in}) {
        self.world=world;self.now=now;self.factory=factory;self.notify=notify
    }
    var scope:S.Scope { supervisor.scope }
    var state:S.State { supervisor.state }
    var acceptsInput:Bool { supervisor.inputEnabled && host != nil }
    private func transition(_ event:S.Event) {
        let commands=supervisor.reduce(event,scope:scope)
        // Reducer effects include the new scope on recovery; the host field
        // still refers to the retired instance until detach is consumed.
        for cmd in commands where cmd.scope==scope {
            switch cmd.effect {
            case .input(let value):host?.setInput(value)
            case .releaseInputs:host?.releaseInputs()
            case .invalidateProbes:outstanding=nil
            case .cancelGPU:host?.stopGPU()
            case .detachHost:retire()
            case .recordFault:faultCount+=1
            case .requestRecovery:
                recoveryRequests+=1
                // Explicit manual retry only. No automatic downgrade or loop.
                if retryAuthorized {
                    retryAuthorized=false
                    installFreshHost()
                } else {
                    transition(.budgetExhausted)
                }
            default:break
            }
            notify(cmd)
        }
    }
    private func retire(){
        outstanding=nil
        if let old=host {
            // Invalidate identity before any external method, including
            // detach callbacks. Detach must not wait for a blocked JS thread.
            host=nil;hostID=nil;expectedViewport=nil
            old.setInput(false);old.releaseInputs();old.stopGPU();old.detach()
            detachCount+=1
        }
    }
    private func installFreshHost(){
        precondition(host==nil)
        do {
            let fresh=try factory(scope,expectedBackend)
            host=fresh;hostID=UUID();fresh.setInput(false);fresh.releaseInputs()
            if state == .recovering { transition(.newGenerationCreated) }
        }catch{
            if state == .recovering { transition(.budgetExhausted) }
            else { transition(.classifiedFault("host-create-failed")) }
        }
    }
    func launch() {
        guard state == .cold else{return}
        transition(.launch)
        installFreshHost()
    }
    /// Native preflight is explicit, not a JS 'ready' event.
    func preflightSucceeded(hostID id:UUID,scope s:S.Scope,backend:S.Backend) {
        guard matches(id,s),state == .preflight, expectedBackend==nil || expectedBackend==backend else{return}
        expectedBackend=backend;transition(.preflightOK)
    }
    func resourcesReady(hostID id:UUID,scope s:S.Scope){
        guard matches(id,s),state == .booting else{return}
        transition(.resourcesReady)
    }
    func viewportChanged(hostID id:UUID,scope s:S.Scope,revision:UInt64,width:Int,height:Int) {
        guard matches(id,s),width>1,height>1,
              expectedViewport.map({revision>$0.revision}) ?? true else{return}
        // Do not trust stale callbacks after resize. A05 owns revalidation
        // transitions during running. Before integration, stop on resize of
        // an already proved/proving frame rather than leaving input unlocked.
        outstanding=nil
        if state == .running || state == .proving {
            transition(.classifiedFault("viewport-revalidation-required"))
            return
        }
        expectedViewport=(revision,width,height)
    }
    private func matches(_ id:UUID,_ s:S.Scope)->Bool {
        hostID==id && scope==s && host != nil
    }
    func issueProbe()->Request? {
        guard let id=hostID,outstanding==nil,[.warming,.proving,.running,.resuming].contains(state),
              token<UInt64.max else{return nil}
        token+=1
        let r=Request(scope:scope,hostID:id,token:token);outstanding=r;return r
    }
    func accepts(_ request:Request, frame:S.Frame)->Bool {
        guard outstanding==request,matches(request.hostID,request.scope),let v=expectedViewport else{return false}
        return frame.viewportRevision==v.revision && frame.width==v.width && frame.height==v.height &&
            frame.backend==expectedBackend && frame.quality == .original && frame.verified
    }
    func isOutstanding(_ request:Request)->Bool { outstanding==request && matches(request.hostID,request.scope) }
    func inactive(){transition(.nativeInactive)}
    func activeRebuild(){
        guard state == .suspended else{return}
        transition(.nativeActive)
        guard state == .resuming,host==nil else{return}
        transition(.resumeFreshHost)
        installFreshHost()
    }
    func maintenanceBegin(){transition(.maintenanceBegin)}
    func maintenanceComplete(){transition(.maintenanceComplete)}
    func cancelProbe(_ request:Request){
        if outstanding==request{outstanding=nil}
    }
    /// Decode/validate bounded JS evidence in the native adapter before this
    /// call. Frame fields must match the native expected backend/viewport.
    /// Native time, not JS time, is supplied to the reducer.
    func acceptFrame(request:Request,frame:S.Frame,receipt:CheckpointReceipt?=nil) {
        guard outstanding==request,matches(request.hostID,request.scope) else{return}
        outstanding=nil
        guard let v=expectedViewport,frame.viewportRevision==v.revision,
              frame.width==v.width,frame.height==v.height,frame.backend==expectedBackend,
              frame.quality == .original,frame.verified else{return}
        if state == .warming{transition(.firstFrameVerified(frame));return}
        if state == .resuming{transition(.resourcesRevalidated(frame));return}
        guard state == .proving else{return}
        let persisted:NYCCheckpointV2Store.Record?
        if let receipt=receipt,receipt.request==request,receipt.record.world==world,
           receipt.record.migrationSource==nil,receipt.record.snapshot.sessionID==scope.sessionID,
           receipt.record.nativeSequence>0,receipt.record.snapshot.snapshotTick>0,
           receipt.record.snapshot.capturedFrameID==frame.completed {
            persisted=receipt.record
        }else{persisted=nil}
        let seconds=now()
        guard seconds.isFinite,seconds>=0,seconds<1e12 else{return}
        transition(.proofSample(.init(requestToken:request.token,frame:frame,
          activeMilliseconds:UInt64(seconds*1000),checkpointSequence:persisted?.nativeSequence,
          checkpointFrame:persisted?.snapshot.capturedFrameID)))
    }
    func fault(hostID id:UUID,scope s:S.Scope,reason:String){
        guard matches(id,s) else{return}
        transition(.classifiedFault(String(reason.prefix(160))))
    }
    func userRetry()->Bool{
        guard state == .failed,host==nil else{return false}
        let t=now()
        guard t.isFinite,t>=0,lastRetry.map({t-$0>=5}) ?? true else{return false}
        retries.removeAll{t-$0>=600}
        guard retries.count<2 else{return false}
        retries.append(t);lastRetry=t;retryAuthorized=true
        transition(.authorizedRetry)
        return true
    }
    func exit(){
        transition(.exitRequested)
        if state == .terminating {transition(.cleanupDeadlineOrComplete)}
    }
}
