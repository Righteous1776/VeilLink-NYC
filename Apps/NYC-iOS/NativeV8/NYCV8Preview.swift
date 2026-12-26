import SwiftUI
import CryptoKit
import UIKit
import Darwin
import MetalKit
import QuartzCore
import simd
import os
import UniformTypeIdentifiers
import GameController
import CoreHaptics

private func processFootprint()->UInt64?{
    var info=task_vm_info_data_t()
    let capacity=MemoryLayout<task_vm_info_data_t>.size/MemoryLayout<integer_t>.size
    var count=mach_msg_type_number_t(capacity)
    let result=withUnsafeMutablePointer(to:&info){pointer in
        pointer.withMemoryRebound(to:integer_t.self,capacity:capacity){task_info(mach_task_self_,task_flavor_t(TASK_VM_INFO),$0,&count)}
    }
    return result==KERN_SUCCESS && count>=mach_msg_type_number_t(capacity) ? UInt64(info.phys_footprint):nil
}

// Native 3D preview: original Manhattan massing, flat geographic road strips.
final class NYCV8PreviewModel: ObservableObject {
    @Published var status = "Initializing native Metal"
    @Published var phaseLabel = "boot"
    @Published private(set) var retiring=false
    fileprivate var retireSession:((@escaping(Bool)->Void)->Void)?
    fileprivate var reevaluateStartup:(()->Void)?
    private var pendingRecovery:UUID?
    func requestRestart(resume:Bool,automatic:Bool=false,
                        expectedFault:V8RuntimeJournal.RuntimeFaultReceipt?=nil,
                        perform:@escaping(Bool,V12CheckpointStore.RecoveryHandoff?)->Void){
        guard !retiring else{return}
        guard Self.candidateEnabled else{perform(resume,nil);return}
        guard let retireSession else{status="FAIL: runtime owner unavailable; relaunch app";return}
        if let expectedFault,(!automatic || journal.terminalRecoveryFault() != expectedFault){
            journal.record("scope","automatic recovery invalidated before retirement: terminal receipt changed")
            return
        }
        // Capture the exact record before retirement. Only the disk lane may
        // validate it; neither the foreground poll nor the successor rereads it.
        let expected = automatic ? recoveryRecord(epoch:journal.scope()) : nil
        if automatic && expected == nil{
            status="FAIL: automatic recovery has no verified same-epoch checkpoint"
            journal.record("scope","automatic recovery refused before retirement: missing exact checkpoint")
            persist()
            return
        }
        let attempt=automatic ? UUID():nil
        pendingRecovery=attempt
        retiring=true;status="Retiring previous runtime…"
        retireSession{[weak self] drained in
            guard let self else{return}
            guard drained else{
                self.pendingRecovery=nil
                self.status="FAIL: old resources still in flight; relaunch app after completion"
                self.persist();return
            }
            guard automatic else{perform(resume,nil);return}
            guard let expected,let attempt,self.pendingRecovery==attempt else{return}
            self.status="Verifying exact recovery checkpoint…"
            // A stalled disk must not block the main thread or admit a late
            // restart. The outstanding worker keeps its actual queue ownership.
            let verificationDeadline=ProcessInfo.processInfo.systemUptime+15
            DispatchQueue.main.asyncAfter(deadline:.now()+15){[weak self] in
                guard let self,self.pendingRecovery==attempt else{return}
                self.pendingRecovery=nil
                self.status="FAIL: automatic recovery disk verification timed out; relaunch app"
                self.journal.record("scope","exact checkpoint verification deadline expired")
                self.persist()
            }
            Self.v3.prepareRecovery(session:self.journal.session,expected:expected){[weak self] proof in
                DispatchQueue.main.async{[weak self] in
                    guard let self,self.pendingRecovery==attempt else{return}
                    self.pendingRecovery=nil
                    let activeOK=UIApplication.shared.applicationState == .active
                    let memoryOK=UInt64(os_proc_available_memory()) >= 768*1024*1024
                    let ownerOK=UserDefaults.standard.string(forKey:Self.ownerKey)==self.journal.session
                    let inTime=ProcessInfo.processInfo.systemUptime<verificationDeadline
                    guard inTime,activeOK,memoryOK,ownerOK,self.journal.retirementStatus().drained,
                          let proof,let handoff=Self.v3.transferRecovery(proof,successor:UUID().uuidString) else{
                        self.status="FAIL: automatic recovery admission refused; relaunch app"
                        self.journal.record("scope","recovery admission refused after drain active=\(activeOK) memory=\(memoryOK) owner=\(ownerOK) deadline=\(inTime) diskProof=\(proof != nil)")
                        self.persist()
                        return
                    }
                    perform(true,handoff)
                }
            }
        }
    }
    @Published private(set) var architectureProbe="waiting"
    @Published private(set) var deviceRecording=false
    @Published private(set) var qaEvidence="waiting"
    @Published private(set) var hudFPS:Int?
    private let hudPresentationLock=NSLock()
    private var hudPresented:UInt64=0
    private var hudRate=V15HUDFrameRate()
    // Device-only presented-drawable counter; independent of optional QA recording.
    func recordHUDPresentation(time:Double){
        guard time.isFinite,time>0 else{return}
        hudPresentationLock.lock();hudPresented &+= 1;hudPresentationLock.unlock()
    }
    func sampleHUDFPS(active:Bool){
        #if targetEnvironment(simulator)
        let count=frameGovernor.snapshot().completed
        #else
        hudPresentationLock.lock();let count=hudPresented;hudPresentationLock.unlock()
        #endif
        let value=hudRate.sample(count:count,now:ProcessInfo.processInfo.systemUptime,active:active)
        if hudFPS != value{hudFPS=value}
    }
    var hudFPSLabel:String{
        hudFPS.map{String($0)+" FPS"} ?? "— FPS"
    }
    var hudFPSAccessibility:String{
        #if targetEnvironment(simulator)
        return "GPU completed frames per second (simulator)"
        #else
        return "Presented frames per second"
        #endif
    }
    // Keep explicit simulator acceptance probes available without shipping
    // the old NYC branding or runtime badge in the normal gameplay HUD.
    var hudQAVisible:Bool{
        #if targetEnvironment(simulator)
        return ProcessInfo.processInfo.arguments.contains("--nyc-v8-native-preview")
        #else
        return false
        #endif
    }
    // Keep these publishers on the session owner. Recreating them in body
    // during frequent HUD updates can reconnect/reset the one-second timer
    // before it fires, starving watchdog, recovery and checkpoint QA polling.
    fileprivate let controllerPoll=Timer.publish(every:1.0/60,on:.main,in:.common).autoconnect()
    fileprivate let healthPoll=Timer.publish(every:1,on:.main,in:.common).autoconnect()
    #if targetEnvironment(simulator)
    let architectureProbeEnabled=V12RuntimeComposition.candidateEnabled && ProcessInfo.processInfo.arguments.contains("--nyc-v12-test-render-admission-hold")
    #else
    let architectureProbeEnabled=false
    #endif
    #if targetEnvironment(simulator)
    let qaEvidenceEnabled=V12RuntimeComposition.candidateEnabled && ProcessInfo.processInfo.arguments.contains("--nyc-v12-test-lifecycle")
    #else
    let qaEvidenceEnabled=false
    #endif
    private var admissionHoldStart:Double?
    // Explicit simulator acceptance probe only: withhold new draw admissions,
    // not GPU completion and not fake hardware failure. No normal-mode effect.
    func shouldHoldRender(now:Double)->Bool{
        guard architectureProbeEnabled,journal.hasCurrentRenderProof() else{return false}
        lock.lock();defer{lock.unlock()}
        if admissionHoldStart==nil{admissionHoldStart=now}
        return now-(admissionHoldStart ?? now)<10
    }
    func publishArchitectureProbe(tick:UInt64,epoch:UInt64,now:Double){
        guard architectureProbeEnabled else{return}
        lock.lock();let start=admissionHoldStart;lock.unlock()
        let stage=start.map{now-$0<10 ? "hold":"resumed"} ?? "waiting"
        let frames=journal.snapshot().frames
        DispatchQueue.main.async{[weak self] in
            guard let self,self.journal.accepts(epoch) else{return}
            self.architectureProbe="\(stage) tick=\(tick) frames=\(frames)"
        }
    }
    let journal:V8RuntimeJournal
    let performance=V8PerformanceWindow()
    let frameEvidence=V15FrameEvidenceWindow()
    let frameGovernor=V10FrameGovernor(settings:V13PerformanceSettings.selected)
    private var watchdog=V8StartupWatchdog()
    let checkpoint:V8ObserverCheckpoint?
    private let previous:V8RuntimeJournal.Snapshot?
    private static let checkpointKey="NYC.V8.observer.v1"
    private static var candidateEnabled:Bool{V12RuntimeComposition.candidateEnabled}
    private static let v3=V12CheckpointStore(folder:FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("NYC-Checkpoint-V3",isDirectory:true),build:Bundle.main.object(forInfoDictionaryKey:"NYCBuildCommit") as? String ?? "",compatiblePredecessors:["57589f538f4b436e5378cf864ba9254e519601de"])
    let continuation:V12CheckpointState?
    private static let journalKey="NYC.V8.journal.v1"
    private static let ownerKey="NYC.V8.journal.owner"
    // Same-session disk readback does not by itself prove the current
    // mobility owner is represented (e.g. a seated external rail owner).
    // Retain identity of only the latest eligible submitted checkpoint.
    private var lastRecoverySubmission:(epoch:UInt64,frame:UInt64,fence:V15MobilityCheckpointFence)?
    private func recoveryRecord(epoch:UInt64?=nil)->V12CheckpointRecord?{
        guard Self.candidateEnabled,let r=Self.v3.cachedReadback(),r.session==journal.session,
              r.build==(Bundle.main.object(forInfoDictionaryKey:"NYCBuildCommit") as? String ?? ""),
              epoch.map({r.epoch==$0}) ?? true,r.state.valid,
              r.state.actors != nil,r.state.motion != nil else{return nil}
        if let fault=journal.terminalRecoveryFault(),
           fault.domain == .noDraw || fault.domain == .noSubmission {
            guard let boundary=journal.starvationRecoveryFence(),
                  boundary.accepts(epoch:r.epoch,frame:r.frameID,tick:r.state.tick) else{return nil}
            lock.lock();defer{lock.unlock()}
            guard let submitted=lastRecoverySubmission,submitted.epoch==r.epoch,
                  submitted.frame==r.frameID,mobility.checkpointFence.accepts(submitted.fence) else{return nil}
        }
        return r
    }
    func hasRecoveryCheckpoint(epoch:UInt64?=nil)->Bool{
        recoveryRecord(epoch:epoch) != nil
    }
    static func hasSavedObserver()->Bool {
        if candidateEnabled, v3.cachedReadback() != nil{return true}
        return V8ObserverCheckpoint.decode(UserDefaults.standard.data(forKey:checkpointKey)) != nil
    }
    static func savedCheckpoint()->V8ObserverCheckpoint? {
        if candidateEnabled,let r=v3.load(){return r.state.observer}
        return V8ObserverCheckpoint.decode(UserDefaults.standard.data(forKey:checkpointKey))
    }
    init(checkpoint:V8ObserverCheckpoint?=nil,handoff:V12CheckpointStore.RecoveryHandoff?=nil) {
        journal=V8RuntimeJournal(session:handoff?.successor ?? UUID().uuidString,
                                 sourceCommit:Bundle.main.object(forInfoDictionaryKey:"NYCBuildCommit") as? String)
        if let handoff{
            // The store has already atomically assigned this fresh owner.
            self.checkpoint=handoff.record.state.observer
            continuation=handoff.record.state
        }else{
            self.checkpoint=checkpoint
            if Self.candidateEnabled,let checkpoint,let r=Self.v3.load(),r.state.observer==checkpoint{continuation=r.state}else{continuation=nil}
            if Self.candidateEnabled{Self.v3.activate(session:journal.session)}
        }
        if let c=continuation,let t=V9TimeMode(rawValue:c.timeMode),let w=V12WeatherMode(rawValue:c.weatherMode){timeMode=t;weatherMode=w;timeLabel=t.label;weatherLabel=w.label}
        soundLabel=soundEnabled ? "Sound: On":"Sound: Off"
        mobility.yaw=Float(self.checkpoint?.yaw ?? 0)
        if let data=UserDefaults.standard.data(forKey:Self.journalKey),data.count<=256*1024 {
            previous=try? JSONDecoder().decode(V8RuntimeJournal.Snapshot.self,from:data)
        }else{previous=nil}
        UserDefaults.standard.set(journal.session,forKey:Self.ownerKey)
        journal.record("launch",handoff != nil ? "exact automatic recovery handoff":self.checkpoint == nil ? "fresh observer":"explicit observer restore")
        persist()
    }
    private func attachFrameEvidence(_ summary:V15FrameEvidenceWindow.Summary?,
                                     to snapshot:V8RuntimeJournal.Diagnostics)->V8RuntimeJournal.Diagnostics{
        guard let summary,summary.epoch==snapshot.epoch else{return snapshot}
        func distribution(_ value:V15FrameEvidenceWindow.Distribution)->V8RuntimeJournal.FrameEvidenceRecord.Distribution{
            .init(samples:value.samples,p50MS:value.p50MS,p95MS:value.p95MS,p99MS:value.p99MS,
                  maximumMS:value.maximumMS,overBudget:value.overBudget,over100MS:value.over100MS)
        }
        var result=snapshot
        result.frameEvidence = .init(epoch:snapshot.epoch,completed:summary.completed,invalidGPU:summary.invalidGPU,
            presented:summary.presented,invalidPresentation:summary.invalidPresentation,
            cpu:distribution(summary.cpu),gpu:distribution(summary.gpu),presentation:distribution(summary.presentation),
            presentedFPS:summary.presentedFPS)
        return result
    }
    // Called on main. A retired session cannot overwrite its successor.
    func persist(checkpoint next:V8ObserverCheckpoint?=nil,scope:UInt64?=nil,
                 mobilityFence:V15MobilityCheckpointFence?=nil) {
        guard UserDefaults.standard.string(forKey:Self.ownerKey)==journal.session,scope.map({journal.accepts($0)}) ?? true else{return}
        let snapshot=journal.snapshot()
        phaseLabel=snapshot.phase.rawValue
        V12DiagnosticArchive.shared.submit(attachFrameEvidence(frameEvidence.snapshot(),to:journal.diagnosticSnapshot()))
        if let bytes=try? JSONEncoder().encode(snapshot),bytes.count<=256*1024 {
            UserDefaults.standard.set(bytes,forKey:Self.journalKey)
        }
        if let next,next.valid,next.schema==1,!next.parkedRoads.contains(where:{$0.roadFamily != 0}),let bytes=try? JSONEncoder().encode(next) {
            lock.lock();defer{lock.unlock()}
            guard mobility.checkpointFence.accepts(mobilityFence) else{return}
            UserDefaults.standard.set(bytes,forKey:Self.checkpointKey)
        }
    }
    // Main-thread receipt admission; disk work stays on the bounded serial store.
    func persistV3(_ state:V12CheckpointState,receipt:V8RuntimeJournal.GPUReceipt,
                   mobilityFence:V15MobilityCheckpointFence?=nil){
        guard Self.candidateEnabled,UserDefaults.standard.string(forKey:Self.ownerKey)==journal.session,journal.accepts(receipt.epoch) else{return}
        if !state.valid{
            journal.record("checkpointV3","invalid snapshot: observer=\(state.observer.valid) actors=\(state.actors?.valid ?? false) motion=\(state.motion?.valid ?? false) mode=\(state.mode)")
        }
        lock.lock();defer{lock.unlock()}
        guard mobility.checkpointFence.accepts(mobilityFence) else{return}
        if state.valid && (lastRecoverySubmission.map({receipt.id>$0.frame}) ?? true){
            lastRecoverySubmission=(receipt.epoch,receipt.id,mobility.checkpointFence)
        }
        Self.v3.submit(session:journal.session,epoch:receipt.epoch,frameID:receipt.id,state:state)
    }
    func lifecycle(active:Bool) {
        if !active,pendingRecovery != nil{
            pendingRecovery=nil
            status="FAIL: automatic recovery invalidated by lifecycle; relaunch app"
            journal.record("scope","automatic recovery cancelled by lifecycle")
        }
        lock.lock()
        mobility.externalPresentation(active:active,now:ProcessInfo.processInfo.systemUptime)
        lock.unlock()
        journal.deviceTrace.presentationLifecycle(active:active)
        if !active{
            // Seal the outgoing epoch before suspend rotates the journal.
            let outgoing=journal.diagnosticSnapshot()
            let sealed=frameEvidence.seal(epoch:outgoing.epoch)
            V12DiagnosticArchive.shared.submit(attachFrameEvidence(sealed,to:outgoing))
        }
        if !active {releaseControls();sampleHUDFPS(active:false);performance.reset();frameGovernor.resetCadence();stopVehicleHaptics()}
        if !active {_ = watchdog.sample(now:ProcessInfo.processInfo.systemUptime,active:false,ready:false)}
        if active {journal.resume();frameEvidence.lifecycle(active:true,epoch:journal.scope());reevaluateStartup?()}else{journal.transition(.suspended)}
        persist()
    }
    func checkStartup(active:Bool) {
        let snapshot=journal.snapshot()
        guard snapshot.phase != .failed else{return}
        if watchdog.sample(now:ProcessInfo.processInfo.systemUptime,active:active,ready:snapshot.firstFrameMS != nil),journal.expireStartup(){
            reevaluateStartup?()
            let message="Startup timeout: no qualifying frame after 60 active seconds"
            status="FAIL: "+message
            Logger(subsystem:"com.zeostudio.VeilLinkNYC",category:"V8Native").error("V8_RUNTIME_FAILURE session=\(self.journal.session,privacy:.public) reason=\(message,privacy:.public)")
            persist()
        }
    }

    // Only the explicit recording session enables battery monitoring.
    private var previousBatteryMonitoring:Bool?
    func startDeviceRecording(){
        guard !journal.deviceTrace.isRecording else{return}
        // A capacity-stopped recording may be restarted before the next
        // health poll restores monitoring. Preserve the original baseline.
        if previousBatteryMonitoring==nil{
            previousBatteryMonitoring=UIDevice.current.isBatteryMonitoringEnabled
        }
        UIDevice.current.isBatteryMonitoringEnabled=true
        journal.deviceTrace.start(now:ProcessInfo.processInfo.systemUptime);deviceRecording=true
    }
    func stopDeviceRecording(){
        journal.deviceTrace.stop();deviceRecording=false
        if let previousBatteryMonitoring{
            UIDevice.current.isBatteryMonitoringEnabled=previousBatteryMonitoring
            self.previousBatteryMonitoring=nil
        }
    }
    func sampleDeviceRecording(active:Bool){
        guard journal.deviceTrace.isRecording else{if deviceRecording{stopDeviceRecording()};return}
        let epoch=journal.scope(),state=journal.snapshot(),pacing=frameGovernor.snapshot()
        let ledger=journal.resources.snapshot(),now=ProcessInfo.processInfo.systemUptime
        let resource=ledger.sample.flatMap{r in
            r.epoch==epoch && now>=r.timestamp && now-r.timestamp<=2.5 ? r : nil
        }
        let available=UInt64(os_proc_available_memory())
        let level=Double(UIDevice.current.batteryLevel)
        let batteryState=UIDevice.current.batteryState
        let batteryLevel:Double? = level.isFinite && (0.0...1.0).contains(level) ? level : nil
        let batteryStateValue:Int? = batteryState == .unknown ? nil : batteryState.rawValue
        let resourceAge:Double? = resource.map{now-$0.timestamp}
        let memoryLedger=V12DeviceTrace.MemoryLedger(snapshot:ledger)
        let tuning=V12DeviceTrace.Tuning(
            profile:pacing.profile ?? "auto",reason:pacing.limitReason ?? "startup",
            requestedFPS:pacing.requestedFPS ?? 60,admissions:pacing.ioAdmissions ?? 4,
            renderScale:pacing.renderScale ?? 100,shadowSize:pacing.shadowSize ?? 2048,
            deferredFrames:pacing.deferredFrames ?? 0,retrySkippedTicks:pacing.retrySkippedTicks ?? 0)
        var perf=V12DeviceTrace.Perf10(
            targetFPS:pacing.targetFPS,lowPowerMode:ProcessInfo.processInfo.isLowPowerModeEnabled,
            batteryLevel:batteryLevel,batteryState:batteryStateValue,resourceAgeSeconds:resourceAge,resource:resource,
            leasedBytes:ledger.leasedBytes,ioBytes:ledger.ioBytes,unfinishedIO:ledger.unfinishedIO,
            allocationDenied:ledger.allocationDenied,ioDenied:ledger.ioDenied)
        perf.memoryLedger=memoryLedger
        perf.tuning=tuning
        journal.deviceTrace.sample(now:now,active:active,epoch:epoch,phase:state.phase.rawValue,mode:activeMode.rawValue,
            completed:pacing.completed,submitted:pacing.submitted,backpressure:pacing.backpressure,headroom:available>0 ? available:nil,footprint:processFootprint(),
            metalAllocated:resource?.metalAllocated,cacheBytes:resource.map{$0.nearCPU+$0.coarseCPU},thermal:ProcessInfo.processInfo.thermalState.rawValue,perf10:perf,sceneDomain:indoorTitle==nil ? "outdoor":"indoor")
    }
    func sampleQAEvidence(){
        guard qaEvidenceEnabled else{return}
        let snapshot=journal.diagnosticSnapshot()
        let proof=journal.hasCurrentRenderProof() && snapshot.renderProofEpoch==snapshot.epoch
        let restored=(snapshot.normal+snapshot.critical).contains{$0.kind=="restoreV3" && $0.detail.contains("restored after native clearance")}
        // Domain and frame must refer to the same readback-validated record.
        let saved=proof ? recoveryRecord(epoch:snapshot.epoch):nil
        let checkpointRoom=saved.map{$0.state.interior.map{String($0.room.rawValue)} ?? "outdoor"} ?? "none"
        let checkpointFrame=saved.map{String($0.frameID)} ?? "none"
        // Readback of the actual stored world anchor and view mode. No
        // observer mutation, QA teleport or synthetic checkpoint.
        let checkpointX=saved.map{String($0.state.observer.x)} ?? "none"
        let checkpointZ=saved.map{String($0.state.observer.z)} ?? "none"
        let checkpointView=saved.map{$0.state.firstPerson ? "1P":"3P"} ?? "none"
        let checkpointHeading=saved.map{String($0.state.heading)} ?? "none"
        let storeStatus=(Self.v3.error() ?? "none").replacingOccurrences(of:" ",with:"_")
        let freeze=snapshot.pendingFreezeEpoch.map{String($0)} ?? "none"
        let proofEpoch=snapshot.renderProofEpoch.map{String($0)} ?? "none"
        func startupFields(_ name:String,_ record:V8RuntimeJournal.StartupFrameRecord?)->String{
            let ms=record.map{String($0.elapsedMS)} ?? "unavailable"
            let frame=record.map{String($0.receipt)} ?? "unavailable"
            let epoch=record.map{String($0.epoch)} ?? "unavailable"
            return " \(name)MS=\(ms) \(name)Frame=\(frame) \(name)Epoch=\(epoch)"
        }
        let value="session=\(journal.session) epoch=\(snapshot.epoch) proof=\(proof ? 1:0) checkpoint=\(saved != nil ? 1:0) checkpointRoom=\(checkpointRoom) checkpointFrame=\(checkpointFrame) checkpointX=\(checkpointX) checkpointZ=\(checkpointZ) checkpointView=\(checkpointView) checkpointHeading=\(checkpointHeading) restored=\(restored ? 1:0) store=\(storeStatus) freeze=\(freeze) proofEpoch=\(proofEpoch) phase=\(journal.currentPhase().rawValue)" +
            startupFields("startupGPU",snapshot.startupGPUCompletion) +
            startupFields("startupPresented",snapshot.startupPresentation)
        if qaEvidence != value{qaEvidence=value}
    }
    func exportData(completion:@escaping(Result<Data,Error>)->Void) {
        struct Export:Encodable {
            let schema:Int
            let current:V8RuntimeJournal.Snapshot
            let previous:V8RuntimeJournal.Snapshot?
            let diagnostics:V8RuntimeJournal.Diagnostics
            let diagnosticsStorageError:String?
            let diagnosticsArchiveRecovery:V15DiagnosticSegments.RecoveryReport?
            var diagnosticsArchive:V15DiagnosticSegments.ExportReport?=nil
            let checkpointV3Error:String?
            let observer:V8ObserverCheckpoint?
            let performance:V8PerformanceWindow.Summary
            let frameEvidence:V15FrameEvidenceWindow.Summary
            let cadence:V10FrameGovernor.Snapshot
            let device:DeviceInfo
            let candidateRuntime:Bool
            let deviceTrace:V12DeviceTrace.Report
        }
        struct DeviceInfo:Encodable {
            let model,systemVersion,bundleID,version,build,commit:String
            let physicalMemory:UInt64
            let maximumFramesPerSecond:Int
        }
        let info=Bundle.main.infoDictionary ?? [:]
        var machine=utsname();uname(&machine)
        let model=withUnsafeBytes(of:&machine.machine){raw in String(decoding:raw.prefix(while:{$0 != 0}),as:UTF8.self)}
        let device=DeviceInfo(model:model,systemVersion:UIDevice.current.systemVersion,
            bundleID:Bundle.main.bundleIdentifier ?? "unknown",version:info["CFBundleShortVersionString"] as? String ?? "unknown",
            build:info["CFBundleVersion"] as? String ?? "unknown",commit:info["NYCBuildCommit"] as? String ?? "unrecorded",
            physicalMemory:ProcessInfo.processInfo.physicalMemory,maximumFramesPerSecond:UIScreen.main.maximumFramesPerSecond)
        let base=Export(schema:1,current:journal.snapshot(),previous:previous,diagnostics:attachFrameEvidence(frameEvidence.snapshot(),to:journal.diagnosticSnapshot()),diagnosticsStorageError:V12DiagnosticArchive.shared.error(),diagnosticsArchiveRecovery:V12DiagnosticArchive.shared.recovery(),checkpointV3Error:Self.v3.error(),observer:Self.savedCheckpoint(),performance:performance.snapshot(),frameEvidence:frameEvidence.snapshot(),cadence:frameGovernor.snapshot(),device:device,candidateRuntime:Self.candidateEnabled,deviceTrace:journal.deviceTrace.report())
        // Capture live/UI values on the caller, then read and encode on the
        // archive worker. The old schema-1 fields remain available.
        V12DiagnosticArchive.shared.exportRetained(currentSession:journal.session){archive in
            var value=base;value.diagnosticsArchive=archive
            let result=Result<Data,Error>{
                let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
                return try encoder.encode(value)
            }
            DispatchQueue.main.async{completion(result)}
        }
    }
    private let lock = NSLock()
    private var photoPending:UUID?
    private var photoToken:UUID?
    private var photoDeadline:Double=0
    @Published private(set) var lastPhotoURL=V13PhotoCapture.latest()
    @Published private(set) var photoStatus="Ready"
    @Published private(set) var photoBusy=false
    func requestPhoto(){
        lock.lock()
        guard photoToken==nil,Self.candidateEnabled else{lock.unlock();return}
        let token=UUID();photoToken=token;photoPending=token;photoDeadline=ProcessInfo.processInfo.systemUptime+15
        lock.unlock()
        photoBusy=true;photoStatus="Waiting for qualified scene…"
    }
    func takePhotoRequest()->UUID?{
        lock.lock();defer{lock.unlock()}
        let token=photoPending;photoPending=nil;return token
    }
    func expirePendingPhoto(now:Double,cancel:Bool=false){
        lock.lock()
        guard let token=photoPending,cancel || now>=photoDeadline else{lock.unlock();return}
        photoPending=nil;lock.unlock()
        finishPhoto(token:token,url:nil,message:cancel ? "Photo canceled":"No qualified scene available")
    }
    func finishPhoto(token:UUID,url:URL?,message:String){
        lock.lock()
        guard photoToken==token else{lock.unlock();return}
        photoToken=nil;photoPending=nil;lock.unlock()
        photoBusy=false;photoStatus=message
        if let url{lastPhotoURL=url}
    }
    private var mobility = V10MobilityState()
    private var fixedVehicleEntries=V15FixedVehicleRequestGate()
    private var fixedVehicleReturns=V15FixedVehicleReturnGate()
    func clearFixedVehicleRequests(scope:UInt64){
        lock.lock();defer{lock.unlock()}
        fixedVehicleEntries.invalidate(scope:scope)
        fixedVehicleReturns.clear()
    }
    func takeFixedVehicleEntry(scope:UInt64,now:Double)->V15FixedVehicleRequest?{
        lock.lock();defer{lock.unlock()}
        return fixedVehicleEntries.take(currentScope:scope,now:now)
    }
    func takeFixedVehicleReturn(scope:UInt64,now:Double)->V15FixedVehicleReturnRequest?{
        lock.lock();defer{lock.unlock()}
        return fixedVehicleReturns.take(scope:scope,owner:mobility.externalOwner,now:now)
    }
    private var interiorOccupied=false
    private var interiorRequest:V15InteriorActionIntent?
    private var passengerRequest:UInt64?
    private var passengerTransaction=false
    private var passengerOccupied=false
    @Published private(set) var passengerView:V15PassengerViewState = .disabled

    // For the existing serialized SimulationHost only. No new scene owner.
    func claimParkedVehicle(registry:inout V15ParkingRegistry,entry:V15ParkingMobilityBridge.Entry,
                            visitor:V15ParkingVisitor,current:V15ParkingMobilityBridge.World)throws->V15ExternalMobilityOwner{
        lock.lock();defer{lock.unlock()}
        guard !interiorOccupied,!passengerOccupied,!passengerTransaction,
              passengerRequest==nil,interiorRequest==nil,interiorProbeRequest==nil else{
            throw V15ParkingMobilityBridge.Fault.playerBusy
        }
        let owner=try V15ParkingMobilityBridge.claim(registry:&registry,mobility:&mobility,
            entry:entry,visitor:visitor,current:current)
        mobility.externalScene(owner:owner,active:false,now:ProcessInfo.processInfo.systemUptime)
        mobilityDeadline.clear()
        return owner
    }
    // Rail ownership and pose must commit on the existing simulation lane.
    // The caller supplies the authoritative player pose and current train
    // evidence. These entrypoints are inactive until a qualified native
    // main-world producer calls them; the rail lab cannot use them.
    func claimRailPassenger(binding:inout V15RailPlayerBinding,pose:inout V15RailPlayerPose,
                            destination:V15RailPoint,scope:V15RailPlayerScope,
                            service:V15RailWorldServiceFrame,portal:V15RailCabinPortal,
                            evidence:V15RailCabinAccessEvidence,
                            generation:UInt64)throws->V15ExternalMobilityOwner {
        lock.lock();defer{lock.unlock()}
        let available = !interiorOccupied && !passengerOccupied && !passengerTransaction &&
            passengerRequest==nil && interiorRequest==nil && interiorProbeRequest==nil
        let owner=try V15RailPlayerBridge.board(binding:&binding,mobility:&mobility,pose:&pose,
            destination:destination,scope:scope,service:service,portal:portal,evidence:evidence,
            expectedMobilityGeneration:generation,ownerAvailable:available)
        mobilityDeadline.clear()
        return owner
    }

    func moveRailPassenger(binding:inout V15RailPlayerBinding,pose:inout V15RailPlayerPose,
                           destination:V15RailPoint,localView:V15RailCabinView?,
                           scope:V15RailPlayerScope,service:V15RailWorldServiceFrame,
                           envelope:V15RailCabinWalkEnvelope,receipt:V15RailCabinWalkReceipt,
                           contact:(V15RailPoint)->Bool)throws {
        // Query the simulation-owned contact geometry before taking the
        // short model input lock. Never invoke arbitrary geometry callbacks
        // under that lock. The bridge replays only these immutable witnesses.
        var witnesses=[V15RailPoint]()
        let swept=binding.attachment.map { attachment in
            envelope.sweep(from:attachment.localPosition,to:destination) { point in
                guard contact(point) else { return false }
                witnesses.append(point)
                return true
            }
        } ?? false
        lock.lock();defer{lock.unlock()}
        let now=ProcessInfo.processInfo.systemUptime
        do {
            guard swept else { throw V15RailPlayerFault.unqualified }
            try V15RailPlayerBridge.walk(binding:&binding,mobility:&mobility,pose:&pose,
                destination:destination,localView:localView,scope:scope,service:service,
                envelope:envelope,receipt:receipt,now:now,contact:{witnesses.contains($0)})
        } catch {
            _=V15RailPlayerBridge.suspend(binding:binding,mobility:&mobility,now:now)
            throw error
        }
    }

    func returnRailPassenger(binding:inout V15RailPlayerBinding,pose:inout V15RailPlayerPose,
                             destination:V15RailPoint,scope:V15RailPlayerScope,
                             service:V15RailWorldServiceFrame,portal:V15RailCabinPortal,
                             evidence:V15RailCabinAccessEvidence)throws {
        lock.lock();defer{lock.unlock()}
        try V15RailPlayerBridge.exit(binding:&binding,mobility:&mobility,pose:&pose,
            destination:destination,scope:scope,service:service,portal:portal,evidence:evidence)
    }

    func suspendRailPassenger(binding:V15RailPlayerBinding){
        lock.lock();defer{lock.unlock()}
        _=V15RailPlayerBridge.suspend(binding:binding,mobility:&mobility,
            now:ProcessInfo.processInfo.systemUptime)
    }

    func retireRailPassenger(binding:inout V15RailPlayerBinding){
        lock.lock();defer{lock.unlock()}
        if V15RailPlayerBridge.retire(binding:&binding,mobility:&mobility){
            passengerRequest=nil;interiorRequest=nil;interiorProbeRequest=nil
            mobilityDeadline.clear()
        }
    }

    /// Owner-lane readiness and input read are one locked transaction.
    /// UI resume cannot independently reopen the scene barrier.
    func fixedSceneAxes(owner:V15ExternalMobilityOwner,ready:Bool,now:Double)->V15ExternalInputAxes{
        lock.lock();defer{lock.unlock()}
        guard mobility.externalScene(owner:owner,active:ready,now:now) else{return .init()}
        return mobility.externalAxes(owner:owner,now:now)
    }
    func suspendFixedSceneInput(owner:V15ExternalMobilityOwner?){
        lock.lock();defer{lock.unlock()}
        guard let owner else{return}
        _=mobility.externalScene(owner:owner,active:false,now:ProcessInfo.processInfo.systemUptime)
    }
    // Global lifecycle suspension is distinct from one domain losing
    // scene readiness. It applies to the actual current owner.
    func suspendAllExternalSceneInput(){
        lock.lock();defer{lock.unlock()}
        if let owner=mobility.externalOwner{
            _=mobility.externalScene(owner:owner,active:false,now:ProcessInfo.processInfo.systemUptime)
        }
    }
    func rollbackParkedVehicle(registry:inout V15ParkingRegistry,owner:V15ExternalMobilityOwner,
                               current:V15ParkingMobilityBridge.World)throws{
        lock.lock();defer{lock.unlock()}
        try V15ParkingMobilityBridge.rollback(registry:&registry,mobility:&mobility,owner:owner,current:current)
    }
    func returnParkedVehicle(registry:inout V15ParkingRegistry,exit:V15ParkingMobilityBridge.Exit,
                             current:V15ParkingMobilityBridge.World)throws{
        lock.lock();defer{lock.unlock()}
        try V15ParkingMobilityBridge.returnRide(registry:&registry,mobility:&mobility,exit:exit,current:current)
    }
    func retireParkingWorld(registry:inout V15ParkingRegistry){
        lock.lock();defer{lock.unlock()}
        V15ParkingMobilityBridge.invalidate(registry:&registry,mobility:&mobility)
        passengerRequest=nil;interiorRequest=nil;interiorProbeRequest=nil
        if mobility.externalRecoveryRequired{mobilityDeadline.clear()}
    }

    func requestPassengerAction(){
        guard V15PassengerPilot.enabled else{return}
        lock.lock();defer{lock.unlock()}
        guard mobility.legacyControlsAllowed,mobility.active == .walk,mobility.pending==nil,!interiorOccupied,!passengerTransaction else{return}
        interiorRequest=nil
        passengerRequest=mobility.generation
        mobility.release()
    }

    func claimPassengerAction(generation:UInt64)->Bool{
        lock.lock();defer{lock.unlock()}
        guard let request=passengerRequest else{return false}
        passengerRequest=nil
        guard mobility.legacyControlsAllowed,request==generation,mobility.generation==generation,
              mobility.active == .walk,mobility.pending==nil,
              !interiorOccupied,!passengerTransaction else{return false}
        passengerTransaction=true
        mobility.release()
        return true
    }

    func finishPassengerAction(occupied:Bool){
        lock.lock();defer{lock.unlock()}
        passengerOccupied=occupied
        passengerTransaction=false
        passengerRequest=nil
        mobility.release()
    }

    func publishPassenger(_ state:V15PassengerViewState,epoch:UInt64){
        guard journal.accepts(epoch) else{return}
        if passengerView != state{passengerView=state}
    }
    #if targetEnvironment(simulator)
    let interiorGPUProbeEnabled=V12RuntimeComposition.candidateEnabled && ProcessInfo.processInfo.arguments.contains("--nyc-v14-interior-gpu-probe")
    #else
    let interiorGPUProbeEnabled=false
    #endif
    private var interiorProbeRequest:UInt64?
    @Published private(set) var interiorGPUProbe="waiting"
    func requestInteriorProbeDoor(){
        guard interiorGPUProbeEnabled else{return}
        lock.lock();defer{lock.unlock()}
        guard mobility.legacyControlsAllowed,interiorOccupied,mobility.active == .walk,mobility.pending==nil else{return}
        interiorProbeRequest=mobility.generation;mobility.release()
    }
    func takeInteriorProbeDoor(generation:UInt64)->Bool{
        guard interiorGPUProbeEnabled else{return false}
        lock.lock();defer{lock.unlock()}
        guard let request=interiorProbeRequest else{return false}
        interiorProbeRequest=nil
        return mobility.legacyControlsAllowed && request==generation && mobility.generation==generation && interiorOccupied && mobility.active == .walk && mobility.pending==nil
    }
    func publishInteriorGPUProbe(room:Int,sourceTriangles:Int,receipt:V8RuntimeJournal.GPUReceipt){
        guard interiorGPUProbeEnabled,journal.accepts(receipt.epoch) else{return}
        let value="room=\(room) source=\(sourceTriangles) frame=\(receipt.id)"
        if interiorGPUProbe != value{interiorGPUProbe=value}
    }
    @Published private(set) var pavilionMapState:V13InteriorState?
    @Published private(set) var indoorRoom:V13InteriorRoom?
    var indoorTitle:String?{
        if pavilionMapState?.courtActive==true{return "RECREATION COURT"}
        if let room=pavilionMapState?.hospitalRoom{return room.title}
        if pavilionMapState?.directRetail==true{return "CITY MARKET"}
        if let state=pavilionMapState,state.lodgingRoom,let number=state.lodging?.room{return "GUEST ROOM "+String(number)}
        return indoorRoom?.title
    }
    @Published private(set) var indoorPrompt="Enter city pavilion"
    @Published private(set) var indoorVisited=0
    @Published private(set) var indoorUsed=0
    @Published private(set) var indoorNotice:String?
    // Written and read on the existing main/UI publication lane only.
    private var interiorActionStamp:V15InteriorActionStamp?
    func requestInteriorAction(portalID:String?=nil,lodgingToken:String?=nil){
        let scope=journal.scope()
        let now=ProcessInfo.processInfo.systemUptime
        guard journal.accepts(scope),!retiring,let stamp=interiorActionStamp else{return}
        lock.lock();defer{lock.unlock()}
        guard mobility.legacyControlsAllowed,mobility.active == .walk,mobility.pending==nil,
              !passengerOccupied,!passengerTransaction,interiorRequest==nil,
              stamp.indoor==interiorOccupied,
              let request=V15InteriorActionIntent(generation:mobility.generation,stamp:stamp,
                requestedAt:now,scope:scope,portalID:portalID,lodgingToken:lodgingToken)
        else{return}
        passengerRequest=nil
        interiorRequest=request
        mobility.release()
    }
    func takeInteriorAction(generation:UInt64)->V15InteriorActionIntent?{
        let scope=journal.scope()
        let current=journal.accepts(scope)
        let now=ProcessInfo.processInfo.systemUptime
        lock.lock();defer{lock.unlock()}
        guard let request=interiorRequest else{return nil}
        interiorRequest=nil
        guard current,mobility.legacyControlsAllowed,mobility.generation==generation,
              mobility.active == .walk,mobility.pending==nil,!passengerOccupied,
              !passengerTransaction,
              request.fresh(now:now,scope:scope,generation:generation,occupied:interiorOccupied)
        else{return nil}
        return request
    }
    func commitInteriorAction(generation:UInt64,occupied:Bool,request:V15InteriorActionIntent?=nil)->Bool{
        let scope=journal.scope()
        let current=journal.accepts(scope)
        let now=ProcessInfo.processInfo.systemUptime
        lock.lock();defer{lock.unlock()}
        guard current,mobility.legacyControlsAllowed,mobility.generation==generation,
              mobility.active == .walk,mobility.pending==nil,!passengerOccupied,!passengerTransaction
        else{return false}
        if let request{
            guard request.fresh(now:now,scope:scope,generation:generation,occupied:interiorOccupied)
            else{return false}
        }
        interiorOccupied=occupied;interiorRequest=nil;mobility.release();return true
    }
    private var domainReceipts=V13DomainReceiptGate()
    private var parkingHUDGate=V15ParkingHUDGate()
    @Published private(set) var parkingHUDObservation:V15ParkingHUDObservation?
    @Published private(set) var fixedVehicleReadySlots:Set<String>=[]
    @Published private(set) var fixedVehicleStatus:V15FixedVehicleStatus?
    private var fixedVehicleStatusAt:Double = -1
    private var fixedVehiclePresentation=V15FixedVehiclePresentationMailbox()
    private var fixedVehicleMapMailbox=V15FixedVehicleMapMailbox()
    func publishFixedVehicleMap(_ index:V15FixedVehicleMapIndex?,scope:UInt64,frame:UInt64,now:Double){
        guard journal.accepts(scope) else{return}
        _=fixedVehicleMapMailbox.accept(.init(scope:scope,frame:frame,observedAt:now,index:index),
            currentScope:journal.scope())
    }
    func captureFixedVehicleMap(now:Double)->V15FixedVehicleMapIndex?{
        let scope=journal.scope()
        guard journal.accepts(scope),inputSnapshot().legacyControlsAllowed else{return nil}
        return fixedVehicleMapMailbox.capture(scope:scope,now:now)
    }
    func publishFixedVehicle(_ status:V15FixedVehicleStatus?,ready:Set<String>,scope:UInt64,frame:UInt64,now:Double){
        guard journal.accepts(scope) else{return}
        let owner=inputSnapshot().externalOwner
        let receipt=V15FixedVehiclePresentationReceipt(scope:scope,frame:frame,observedAt:now,
            readySlots:status==nil ? ready:[],status:status)
        guard fixedVehiclePresentation.accept(receipt,currentScope:journal.scope(),owner:owner) else{return}
        let qualified=fixedVehiclePresentation.status(owner:owner,scope:scope,now:now)
        let slots=fixedVehiclePresentation.current(scope:scope,now:now)?.readySlots ?? []
        if fixedVehicleReadySlots != slots{fixedVehicleReadySlots=slots}
        if qualified==nil || fixedVehicleStatus==nil || qualified?.owner != fixedVehicleStatus?.owner ||
            qualified?.canReturn != fixedVehicleStatus?.canReturn ||
            qualified?.sceneReady != fixedVehicleStatus?.sceneReady || now-fixedVehicleStatusAt>=0.15{
            if fixedVehicleStatus != qualified{fixedVehicleStatus=qualified}
            fixedVehicleStatusAt=now
        }
    }
    @discardableResult func requestFixedVehicle(_ hint:V15ParkingInteractionHint)->Bool{
        let scope=journal.scope(),now=ProcessInfo.processInfo.systemUptime
        guard journal.accepts(scope),fixedVehicleReadySlots.contains(hint.id),
              let sample=parkingHUDObservation,sample.scope==scope,
              fixedVehiclePresentation.canEnter(slot:hint.id,scope:scope,now:now,presentationFrame:sample.frame),
              visibleParkingHints(now:now,eligible:true).contains(hint) else{return false}
        lock.lock();defer{lock.unlock()}
        guard mobility.legacyControlsAllowed,mobility.active == .walk,mobility.pending==nil,
              !interiorOccupied,!passengerOccupied,!passengerTransaction,
              passengerRequest==nil,interiorRequest==nil,interiorProbeRequest==nil else{return false}
        let request=V15FixedVehicleRequest(scope:scope,presentationFrame:sample.frame,
            slotID:hint.id,instanceGeneration:hint.generation,
            mobilityGeneration:mobility.generation,observedAt:sample.observedAt)
        return fixedVehicleEntries.offer(request,currentScope:scope,now:now)
    }
    func fixedVehicleControlsCurrent(now:Double)->Bool{
        let scope=journal.scope()
        guard journal.accepts(scope),
              let status=fixedVehiclePresentation.status(owner:inputSnapshot().externalOwner,scope:scope,now:now) else{return false}
        return status.sceneReady
    }
    @discardableResult func requestFixedVehicleReturn()->Bool{
        let scope=journal.scope(),now=ProcessInfo.processInfo.systemUptime
        let owner=inputSnapshot().externalOwner
        guard journal.accepts(scope),
              let current=fixedVehiclePresentation.current(scope:scope,now:now),
              let status=current.status,status.owner==owner,status.canReturn else{return false}
        lock.lock();defer{lock.unlock()}
        return fixedVehicleReturns.offer(.init(owner:status.owner,scope:scope,observedAt:current.observedAt),
            scope:scope,owner:mobility.externalOwner,now:now)
    }
    // Main UI lane. Only called with a completed, qualified world receipt.
    func publishParkingHUD(_ sample:V15ParkingHUDObservation){
        guard journal.accepts(sample.scope),
              parkingHUDGate.accept(sample,currentScope:journal.scope()) else{return}
        if parkingHUDObservation != parkingHUDGate.observation{
            parkingHUDObservation=parkingHUDGate.observation
        }
    }
    func visibleParkingHints(now:Double,eligible:Bool)->[V15ParkingInteractionHint]{
        let scope=journal.scope()
        return parkingHUDGate.visible(now:now,currentScope:scope,
            eligible:eligible && journal.accepts(scope) && inputSnapshot().legacyControlsAllowed)
    }
    private var activityCueMailbox=V15ActivityCueMailbox()
    func offerActivityCue(_ cue:V15ActivityCue,visit:V13VisitSample){
        guard journal.accepts(visit.epoch),qualifiedVisit==visit,wantsSound() else{return}
        let now=ProcessInfo.processInfo.systemUptime
        lock.lock();defer{lock.unlock()}
        _=activityCueMailbox.offer(.init(cue:cue,epoch:visit.epoch,frame:visit.frame,observedAt:now),
            now:now,epoch:visit.epoch)
    }
    func discardActivityCue(){lock.lock();activityCueMailbox.discard();lock.unlock()}
    func takeActivityCue(epoch:UInt64,eligible:Bool)->V15ActivityCueReceipt?{
        lock.lock();defer{lock.unlock()}
        return activityCueMailbox.take(now:ProcessInfo.processInfo.systemUptime,epoch:epoch,eligible:eligible)
    }
    @Published private(set) var qualifiedVisit:V13VisitSample?
    private(set) var qualifiedRideEvidence:(epoch:UInt64,frame:UInt64,evidence:V15JourneyPassengerEvidence?)?
    @Published private(set) var qualifiedTransit:V15TransitObservation?
    private var civilianMailbox=V15CivilianAreaMailbox()
    private var civilianPublishedAt:Double = -1
    @Published private(set) var qualifiedCivilian:V15CivilianAreaObservation?
    func civilianDestination(route:Int,observed:V15CivilianAreaObservation)->SIMD2<Double>?{
        civilianMailbox.destination(route:route,observed:observed,player:SIMD2(mapPose.x,mapPose.z),
            now:ProcessInfo.processInfo.systemUptime,scope:journal.scope())
    }
    func expireCivilian(){
        if civilianMailbox.current(now:ProcessInfo.processInfo.systemUptime,scope:journal.scope())==nil,
           qualifiedCivilian != nil{qualifiedCivilian=nil}
    }
    private var retailStockVisual:V15RetailDisplayStock?
    func setRetailStockVisual(_ stock:V15RetailDisplayStock?){lock.lock();retailStockVisual=stock;lock.unlock()}
    func retailStockSnapshot()->V15RetailDisplayStock?{lock.lock();defer{lock.unlock()};return retailStockVisual}
    @Published private(set) var qualifiedRetail:V15RetailObservation?
    @Published private(set) var qualifiedRetailEntrance:V15RetailEntranceEvidence?
    @Published private(set) var qualifiedRetailDiscovery:V15RetailDiscoveryEvidence?
    @Published private(set) var qualifiedLodging:V15LodgingObservation?
    @Published private(set) var qualifiedCare:V15CareObservation?
    @Published private(set) var qualifiedHospital:V15HospitalEvidence?
    @Published private(set) var qualifiedCourt:V15CourtEvidence?
    @discardableResult func publishInterior(_ state:V13InteriorState?,notice:String?,receipt:V8RuntimeJournal.GPUReceipt,visit:V13VisitSample?=nil,transit:[V15TransitVehicle]=[],passenger:V15JourneyPassengerEvidence?=nil,retailReady:Bool=false,retailEntrance:V15RetailPortal?=nil,retailSeconds:Double=0,lodgingReady:Bool=false,retailNearby:[V15RetailPortal]=[],careReady:Bool=false,hospitalReady:Bool=false,courtReady:Bool=false,civilian:V15CivilianAreaObservation?=nil,transitObservedAt:Double?=nil)->Bool{
        guard journal.accepts(receipt.epoch),domainReceipts.accept(epoch:receipt.epoch,frame:receipt.id) else{return false}
        let stamp=V15InteriorActionStamp(epoch:receipt.epoch,frame:receipt.id,
            observedAt:ProcessInfo.processInfo.systemUptime,room:state?.room.rawValue,
            contextPortalID:state?.retailPortalID,
            outdoorPortalID:state==nil && Self.candidateEnabled ? retailEntrance?.id:nil,
            prompt:state?.prompt ?? (retailEntrance != nil && Self.candidateEnabled ? "Enter city market":"Enter city pavilion"))
        interiorActionStamp=stamp.valid ? stamp:nil
        if let civilian,state==nil,civilian.epoch==receipt.epoch,civilian.frame==receipt.id,
           civilianMailbox.accept(civilian){
            // Keep the last receipt authoritative but avoid a 60 Hz SwiftUI
            // redraw. A click revalidates against the latest static area.
            if qualifiedCivilian==nil || qualifiedCivilian?.epoch != civilian.epoch ||
                civilian.observedAt-civilianPublishedAt>=0.25{
                qualifiedCivilian=civilian
                civilianPublishedAt=civilian.observedAt
            }
        }else if civilianMailbox.invalidate(epoch:receipt.epoch,frame:receipt.id){
            qualifiedCivilian=nil
            civilianPublishedAt = -1
        }
        let care:V15CareObservation? = {
            guard Self.candidateEnabled,let state,careReady || (hospitalReady && state.hospitalRoom == .ward) else{return nil}
            let observation=V15CareObservation(epoch:receipt.epoch,frame:receipt.id,room:state.room.rawValue,layout:state.sourceLayout,x:state.x,z:state.z,observedAt:ProcessInfo.processInfo.systemUptime,hospitalRoom:state.hospitalRoom)
            return observation.valid ? observation:nil
        }()
        qualifiedCare=care
        if let state,case .hospital(let action)=state.interaction,(hospitalReady || (state.hospitalRoom != nil && action == .back)){
            qualifiedHospital=V15HospitalEvidence(action:action,epoch:receipt.epoch,frame:receipt.id,time:ProcessInfo.processInfo.systemUptime)
        }else{qualifiedHospital=nil}
        if let state,case .court(let action)=state.interaction,(courtReady || (state.courtActive && action == .leave)){
            qualifiedCourt=V15CourtEvidence(action:action,epoch:receipt.epoch,frame:receipt.id,time:ProcessInfo.processInfo.systemUptime)
        }else{qualifiedCourt=nil}
        let prompt=care != nil ? "Restore game HP":state?.prompt ?? (retailEntrance != nil ? "Enter city market":"Enter city pavilion")
        let visited=state.map{$0.visited.nonzeroBitCount} ?? 0
        let used=state.map{$0.used.nonzeroBitCount} ?? 0
        if indoorRoom != state?.room{indoorRoom=state?.room}
        if indoorPrompt != prompt{indoorPrompt=prompt}
        if indoorVisited != visited{indoorVisited=visited}
        if indoorUsed != used{indoorUsed=used}
        if indoorNotice != notice{indoorNotice=notice}
        if Self.candidateEnabled{
            if pavilionMapState != state{pavilionMapState=state}
            if let portal=retailEntrance,state==nil,portal.valid{qualifiedRetailEntrance=V15RetailEntranceEvidence(portal:portal,epoch:receipt.epoch,frame:receipt.id,observedAt:ProcessInfo.processInfo.systemUptime)}else{qualifiedRetailEntrance=nil}
            let discovery=V15RetailDiscoveryEvidence(portals:retailNearby,epoch:receipt.epoch,frame:receipt.id,observedAt:ProcessInfo.processInfo.systemUptime)
            qualifiedRetailDiscovery=state==nil && discovery.valid ? discovery:nil
            if let state,lodgingReady,state.sourceLayout==15{
                let action:V15LodgingAction?
                if case .lodging(let value)=state.interaction{action=value}else{action=nil}
                qualifiedLodging=V15LodgingObservation(epoch:receipt.epoch,frame:receipt.id,action:action,
                    restID:state.lodgingRoom && state.lodging?.rested==true ? state.lodging?.id:nil,
                    observedAt:ProcessInfo.processInfo.systemUptime)
            }else{qualifiedLodging=nil}
            if let state{
                qualifiedRetail=V15RetailObservation(epoch:receipt.epoch,frame:receipt.id,room:state.room.rawValue,layout:state.sourceLayout,x:state.x,z:state.z,sourceReady:retailReady,time:ProcessInfo.processInfo.systemUptime,context:.make(portal:state.retailPortalID,seconds:retailSeconds))
            }else{qualifiedRetail=nil}
            if let visit{
                qualifiedRideEvidence=(visit.epoch,visit.frame,visit.indoors ? nil:passenger)
                qualifiedVisit=visit
                if !visit.indoors,state==nil{
                    let observation=V15TransitObservation(epoch:visit.epoch,frame:visit.frame,vehicles:transit,observedAt:transitObservedAt)
                    qualifiedTransit=observation.valid ? observation:nil
                }else if qualifiedTransit != nil{qualifiedTransit=nil}
            }
        }
        return true
    }
    private var mobilityDeadline=V13MobilityDeadline()
    private var trimRequested = false
    @Published private(set) var activeMode: V10MobilityMode = .orbit
    @Published private(set) var requestedMode: V10MobilityMode?
    @Published private(set) var firstPerson = false
    @Published private(set) var reverseSelected=false
    @Published private(set) var mobilityStatus = ""
    // Dismiss only completed requests. Generation/message checks prevent a
    // delayed dismissal from hiding a newly pending spawn request.
    func dismissMobilityMessage(_ expected:String){
        guard requestedMode==nil,mobilityStatus==expected else{return}
        mobilityStatus="";rejectedMode=nil
    }
    private var timeMode:V9TimeMode = .golden
    @Published var timeLabel="Golden · 17:45"
    func setTime(_ mode:V9TimeMode){lock.lock();timeMode=mode;lock.unlock();timeLabel=mode.label}
    private var weatherMode:V12WeatherMode = .automatic
    @Published private(set) var weatherLabel="Automatic weather"
    @Published private(set) var renderedWeatherPhase="pending"
    @Published private(set) var roadFamilyOptions:[UInt32]=[]
    @Published private(set) var roadFamilyChoice:UInt32=0
    @Published private(set) var ownedRoadFamily:UInt32?
    private var roadTelemetryGate=V15RoadTelemetryGate()
    @Published private(set) var roadTelemetryReceipt:V15RoadTelemetryReceipt?
    static let roadTelemetryEnabled=ProcessInfo.processInfo.arguments.contains("--nyc-v15-road-telemetry") || ProcessInfo.processInfo.arguments.contains(V15PickupTrialPolicy.argument)
    func publishRoadTelemetry(_ sample:V15RoadTelemetryReceipt){
        guard Self.roadTelemetryEnabled,journal.accepts(sample.epoch),
              roadTelemetryGate.accept(sample,currentEpoch:journal.scope()) else{return}
        if roadTelemetryReceipt != sample{roadTelemetryReceipt=sample}
    }
    func visibleRoadTelemetry(now:Double,eligible:Bool)->V15RoadTelemetryReading?{
        roadTelemetryGate.visible(now:now,currentEpoch:journal.scope(),family:ownedRoadFamily,eligible:eligible)
    }
    @Published private(set) var parkedRoadFamilies:[UInt32]=[]
    func publishOwnedRoadFamily(_ family:UInt32?,parked:[UInt32]){
        if ownedRoadFamily != family{ownedRoadFamily=family}
        if parkedRoadFamilies != parked{parkedRoadFamilies=parked}
    }
    private var roadFamilyMask:UInt32=0
    private var roadFamilySelection:UInt32=0
    func installRoadFamilyMask(_ mask:UInt32){
        lock.lock();roadFamilyMask=mask
        if roadFamilySelection>=32 || (mask & (1<<roadFamilySelection))==0{roadFamilySelection=0}
        let selected=roadFamilySelection;lock.unlock()
        DispatchQueue.main.async{[weak self] in
            self?.roadFamilyOptions=[UInt32(1),2,3,4,5].filter{mask & (1<<$0) != 0}
            self?.roadFamilyChoice=selected
        }
    }
    func selectRoadFamily(_ family:UInt32){
        lock.lock()
        guard family==0 || (family<32 && roadFamilyMask & (1<<family) != 0) else{lock.unlock();return}
        roadFamilySelection=family;lock.unlock()
        roadFamilyChoice=family
    }
    func selectedRoadFamily()->UInt32{
        lock.lock();defer{lock.unlock()};return roadFamilySelection
    }
    @Published private(set) var vehiclePaints=V14PaintSettings.load()
    private var paintSnapshot=V14PaintSettings.load()
    func setVehiclePaint(_ paint:V14VehiclePaint,mode:V14PaintVehicle){
        var next=vehiclePaints;next[mode]=paint
        lock.lock();paintSnapshot=next;lock.unlock()
        vehiclePaints=next;next.save()
    }
    func selectedPaints()->V14PaintSettings{lock.lock();defer{lock.unlock()};return paintSnapshot}
    func setWeather(_ mode:V12WeatherMode){lock.lock();weatherMode=mode;lock.unlock();weatherLabel=mode.label}
    func publishRenderedWeather(_ phase:String,epoch:UInt64){
        guard journal.accepts(epoch),renderedWeatherPhase != phase else{return}
        renderedWeatherPhase=phase
    }
    func environmentSelection()->(V9TimeMode,V12WeatherMode) {lock.lock();defer{lock.unlock()};return (timeMode,weatherMode)}
    private var soundEnabled=UserDefaults.standard.object(forKey:"NYC.V12.sound") as? Bool ?? true
    @Published private(set) var soundLabel="Sound"
    func toggleSound(){
        lock.lock();soundEnabled.toggle();let value=soundEnabled
        if !value{activityCueMailbox.discard()}
        lock.unlock()
        UserDefaults.standard.set(value,forKey:"NYC.V12.sound")
        soundLabel=value ? "Sound: On":"Sound: Off"
    }
    func wantsSound()->Bool{lock.lock();defer{lock.unlock()};return soundEnabled}
    @Published private(set) var vehicleHapticsEnabled=UserDefaults.standard.object(forKey:"NYC.V13.vehicleHaptics") as? Bool ?? true
    private var vehicleHapticPaused=false
    private var vehicleHapticGate=V13VehicleHapticGate()
    private var novaRoadFeel=V14NovaRoadFeel()
    fileprivate var novaTiming=V14NovaTiming()
    // Default GameController handler queue is main; callbacks only latch
    // edges. The existing poll remains the single command owner.
    private var novaEventLatch=V14NovaEventLatch()
    private var novaEventButtons:[GCControllerButtonInput]=[]
    private var novaEventMask:V14PadButtons=[]
    private var novaEventGeneration:UInt64=0
    fileprivate func attachNovaEvents(_ pad:GCExtendedGamepad){
        detachNovaEvents()
        let generation=novaEventGeneration
        let bindings:[(V14PadButtons,GCControllerButtonInput?)]=[
            (.a,pad.buttonA),(.b,pad.buttonB),(.x,pad.buttonX),(.y,pad.buttonY),
            (.lb,pad.leftShoulder),(.rb,pad.rightShoulder),(.up,pad.dpad.up),(.down,pad.dpad.down),
            (.left,pad.dpad.left),(.right,pad.dpad.right),(.menu,pad.buttonMenu),(.options,pad.buttonOptions),
            (.ls,pad.leftThumbstickButton),(.rs,pad.rightThumbstickButton)]
        for (key,button) in bindings{
            guard let button,button.pressedChangedHandler==nil else{continue}
            novaEventButtons.append(button);novaEventMask.insert(key)
            button.pressedChangedHandler={ [weak self] _,_,pressed in
                guard let self,self.novaEventGeneration==generation else{return}
                self.novaEventLatch.capture(key,pressed:pressed)
            }
        }
    }
    fileprivate func resetNovaEvents(){novaEventLatch.reset()}
    fileprivate func detachNovaEvents(){
        novaEventGeneration &+= 1
        for button in novaEventButtons{button.pressedChangedHandler=nil}
        novaEventButtons=[];novaEventMask=[];resetNovaEvents()
    }
    fileprivate func novaEdges(held:V14PadButtons,poll:V14PadButtons)->V14PadButtons{
        novaEventLatch.drain(held:held).union(poll.subtracting(novaEventMask))
    }
    fileprivate var novaEventCount:Int{novaEventButtons.count}
    private weak var novaLightOwner:GCController?
    private var novaOriginalColor:GCColor?
    private var novaLightKey=""
    fileprivate func restoreNovaLight(){
        if let light=novaLightOwner?.light,let color=novaOriginalColor{light.color=color}
        novaLightOwner=nil;novaOriginalColor=nil;novaLightKey=""
    }
    fileprivate func updateNovaLight(_ controller:GCController,mode:V10MobilityMode,enabled:Bool,active:Bool){
        guard enabled,active,let light=controller.light else{restoreNovaLight();return}
        if novaLightOwner !== controller{restoreNovaLight();novaLightOwner=controller;novaOriginalColor=light.color}
        let low=controller.battery.map{$0.batteryLevel>=0 && $0.batteryLevel<0.15} ?? false
        let key=low ? "low":mode.rawValue
        guard key != novaLightKey else{return};novaLightKey=key
        let rgb:(Float,Float,Float)
        switch key{
        case "low":rgb=(0.85,0.12,0.08)
        case "sedan":rgb=(0.94,0.65,0.20)
        case "motorcycle":rgb=(0.72,0.30,0.86)
        case "bicycle":rgb=(0.18,0.75,0.43)
        case "helicopter":rgb=(0.20,0.55,0.92)
        default:rgb=(0.55,0.60,0.65)
        }
        light.color=GCColor(red:rgb.0,green:rgb.1,blue:rgb.2)
    }
    private var vehicleHapticEngine:CHHapticEngine?
    private weak var vehicleHapticController:GCController?
    private var controllerHapticEngine:CHHapticEngine?
    private var controllerHapticPlayer:CHHapticPatternPlayer?
    private var deviceHapticPlayer:CHHapticPatternPlayer?
    private var controllerTestEngine:CHHapticEngine?
    private var controllerTestPlayer:CHHapticPatternPlayer?
    func stopControllerTest(){
        try? controllerTestPlayer?.stop(atTime:CHHapticTimeImmediate)
        controllerTestPlayer=nil
        controllerTestEngine?.stop(completionHandler:nil);controllerTestEngine=nil
    }
    // Explicit diagnostic: never falls back to the phone's motor.
    func testControllerHaptics(_ controller:GCController,locality:GCHapticsLocality = .default)->String{
        stopControllerTest()
        guard vehicleHapticsEnabled,!retiring,UIApplication.shared.applicationState == .active else{return "Disabled"}
        guard GCController.controllers().contains(where:{$0 === controller}),
              let haptics=controller.haptics,haptics.supportedLocalities.contains(locality),
              let engine=haptics.createEngine(withLocality:locality) else{return "Controller actuator unavailable"}
        do{
            engine.isAutoShutdownEnabled=true
            controllerTestEngine=engine
            try engine.start()
            let events=[CHHapticEvent(eventType:.hapticTransient,parameters:[
                .init(parameterID:.hapticIntensity,value:0.55),.init(parameterID:.hapticSharpness,value:0.45)],relativeTime:0)]
            let player=try engine.makePlayer(with:CHHapticPattern(events:events,parameters:[]))
            controllerTestPlayer=player
            try player.start(atTime:CHHapticTimeImmediate)
            return "Pulse submitted; confirm on controller"
        }catch{stopControllerTest();return "Controller haptic request failed"}
    }
    func toggleVehicleHaptics(){
        vehicleHapticsEnabled.toggle()
        UserDefaults.standard.set(vehicleHapticsEnabled,forKey:"NYC.V13.vehicleHaptics")
        stopVehicleHaptics()
    }
    func setVehicleHapticPaused(_ value:Bool){
        vehicleHapticPaused=value
        if value{stopVehicleHaptics()}
    }
    // Main-queue only; selection follows the same input controller.
    func setVehicleHapticController(_ controller:GCController?){
        guard vehicleHapticController !== controller else{return}
        stopVehicleHaptics()
        vehicleHapticController=controller
    }
    private func stopVehicleHaptics(){
        vehicleHapticGate.reset();novaRoadFeel.reset()
        try? controllerHapticPlayer?.stop(atTime:CHHapticTimeImmediate)
        try? deviceHapticPlayer?.stop(atTime:CHHapticTimeImmediate)
        controllerHapticPlayer=nil;deviceHapticPlayer=nil
        controllerHapticEngine?.stop(completionHandler:nil)
        vehicleHapticEngine?.stop(completionHandler:nil)
        controllerHapticEngine=nil;vehicleHapticEngine=nil
    }
    // Called only from the main-queue render receipt, at most four times/sec.
    func sampleVehicleHaptics(mode:V10MobilityMode,now:Double,speed:Double,blocked:UInt32,slip:Double,heave:Double){
        guard vehicleHapticsEnabled,!vehicleHapticPaused,!retiring,requestedMode==nil,activeMode==mode,
              mode.powered,UIApplication.shared.applicationState == .active else{vehicleHapticGate.reset();novaRoadFeel.reset();return}
        let event=vehicleHapticGate.sample(now:now,speed:speed,blocked:blocked,slip:slip,heave:heave)
        // Controller capabilities are independent of the phone Taptic Engine.
        let connected=vehicleHapticController.flatMap{selected in
            GCController.controllers().first{$0 === selected}
        }
        let haptics=connected?.haptics
        let controllerSupported=haptics?.supportedLocalities.contains(.default) ?? false
        let deviceSupported=CHHapticEngine.capabilitiesForHardware().supportsHaptics
        let defaults=UserDefaults.standard
        let roadEnabled=defaults.object(forKey:"NYC.V14.nova.roadFeel") as? Bool ?? true
        let strength=defaults.object(forKey:"NYC.V14.nova.rumbleStrength") as? Double ?? 0.7
        let pulse:[V13VehicleHaptic.Pulse]
        if controllerSupported{
            pulse=novaRoadFeel.pulses(mode:mode,now:now,speed:speed,impact:event,strength:strength)
            if event==nil && !roadEnabled{return}
        }else{pulse=event?.pulses ?? []}
        guard !pulse.isEmpty else{return}
        let sustain=controllerSupported && event==nil && (defaults.object(forKey:"NYC.V14.nova.sustainedFeel") as? Bool ?? false)
        let events=pulse.enumerated().map{index,p in
            let parameters:[CHHapticEventParameter]=[.init(parameterID:.hapticIntensity,value:p.intensity),.init(parameterID:.hapticSharpness,value:p.sharpness)]
            // A bounded segment, not an unbounded loop. Keep the second
            // transient if the vehicle uses a paired texture.
            if sustain && index==0{return CHHapticEvent(eventType:.hapticContinuous,parameters:parameters,relativeTime:p.time,duration:0.28)}
            return CHHapticEvent(eventType:.hapticTransient,parameters:parameters,relativeTime:p.time)
        }
        // Synthetic road texture never falls back to the phone.
        let outputs=event==nil ? (controllerSupported ? [V13HapticOutput.controller]:[]) : V13HapticOutput.candidates(controller:controllerSupported,device:deviceSupported)
        for output in outputs{
            do{
                let engine:CHHapticEngine
                switch output{
                case .controller:
                    if let current=controllerHapticEngine{engine=current}
                    else{
                        guard let made=haptics?.createEngine(withLocality:.default) else{continue}
                        made.isAutoShutdownEnabled=true;controllerHapticEngine=made;engine=made
                    }
                case .device:
                    if let current=vehicleHapticEngine{engine=current}
                    else{engine=try CHHapticEngine();engine.isAutoShutdownEnabled=true;vehicleHapticEngine=engine}
                case .uiKit:
                    UIImpactFeedbackGenerator(style:event == .impact ? .heavy:event == .traction ? .light:.medium).impactOccurred()
                    return
                }
                try engine.start()
                if output == .controller{try? controllerHapticPlayer?.stop(atTime:CHHapticTimeImmediate)}
                let player=try engine.makePlayer(with:CHHapticPattern(events:events,parameters:[]))
                try player.start(atTime:CHHapticTimeImmediate)
                if output == .controller{controllerHapticPlayer=player}else{deviceHapticPlayer=player}
                return
            }catch{
                if output == .controller{
                    controllerHapticPlayer=nil;controllerHapticEngine?.stop(completionHandler:nil);controllerHapticEngine=nil
                }else{
                    deviceHapticPlayer=nil;vehicleHapticEngine?.stop(completionHandler:nil);vehicleHapticEngine=nil
                }
            }
        }
    }
    @Published var speedKPH=0
    @Published var altitude=0
    @Published var flightVertical=0.0
    @Published var flightStatus="Ready"
    @Published var mapPose=V10MapPose()
    @Published private(set) var rejectedMode:V10MobilityMode?
    func requestMode(_ mode: V10MobilityMode,roadFamily:UInt32?=nil) {
        rejectedMode=nil
        lock.lock()
        guard mobility.legacyControlsAllowed,!interiorOccupied,!passengerOccupied,!passengerTransaction else{lock.unlock();return}
        if let family=roadFamily{
            guard mode == .sedan,V15RoadSelection(requested:family,parked:nil,fallback:0).admitted(mask:roadFamilyMask) else{
                lock.unlock();mobilityStatus="Selected road model is not available";rejectedMode=mode;return
            }
        }
        passengerRequest=nil;interiorRequest=nil;mobility.request(mode,roadFamily:roadFamily); let snapshot=mobility
        if snapshot.pending != nil{mobilityDeadline.begin(generation:snapshot.generation,now:ProcessInfo.processInfo.systemUptime)}
        else{mobilityDeadline.clear()}
        lock.unlock()
        // Do not publish while holding the render/input lock.
        activeMode=snapshot.active; requestedMode=snapshot.pending; firstPerson=snapshot.firstPerson;reverseSelected=snapshot.reverseSelected
        mobilityStatus = requestedMode == nil ? "" : "Checking spawn…"
    }
    // Main timer also expires requests when the simulation is waiting for
    // streamed geometry or render proof. No unsafe acceptance on timeout.
    func expireModeRequest(now:Double){
        lock.lock()
        let token=mobility.generation
        guard let mode=mobility.pending,mobilityDeadline.expired(generation:token,now:now) else{lock.unlock();return}
        let reason="Clearance unavailable; retry"
        let resolved=mobility.resolve(mode,generation:token,decision:.reject(reason),heading:0)
        mobilityDeadline.clear()
        let snapshot=mobility
        lock.unlock()
        guard resolved else{return}
        activeMode=snapshot.active;requestedMode=snapshot.pending;firstPerson=snapshot.firstPerson;reverseSelected=snapshot.reverseSelected
        mobilityStatus=reason;rejectedMode=mode
        journal.record("mobility","request timeout: "+mode.rawValue)
    }
    func restoreSavedMode(_ mode:V10MobilityMode,token:UInt64,yaw:Float,look:Float,firstPerson:Bool,reverse:Bool=false,indoor:Bool=false)->V10MobilityState?{
        lock.lock()
        let ok=mobility.restoreMode(mode,token:token,yaw:yaw,look:look,firstPerson:firstPerson,reverse:reverse)
        if ok{mobilityDeadline.clear();interiorOccupied=indoor;interiorRequest=nil}
        let snapshot=mobility
        lock.unlock()
        guard ok else{return nil}
        DispatchQueue.main.async{[weak self] in
            guard let self else{return}
            let current=self.inputSnapshot()
            guard current.generation==snapshot.generation else{return}
            self.activeMode=current.active;self.requestedMode=current.pending;self.firstPerson=current.firstPerson;self.reverseSelected=current.reverseSelected;self.mobilityStatus=""
        }
        return snapshot
    }
    func resolveMode(_ mode: V10MobilityMode, generation: UInt64, decision: V10TransitionDecision, heading: Double) -> Bool {
        lock.lock()
        let requestedFamily=mobility.pendingRoadFamily
        let accepted = mobility.resolve(mode, generation:generation, decision:decision, heading:heading)
        if accepted{
            mobilityDeadline.clear()
            if decision == .accept,mode == .sedan,let requestedFamily{roadFamilySelection=requestedFamily}
        }
        lock.unlock()
        guard accepted else { return false }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let snapshot = self.mobility
            let selectedFamily=self.roadFamilySelection
            self.lock.unlock()
            guard snapshot.generation == generation else { return }
            self.roadFamilyChoice=selectedFamily
            self.activeMode = snapshot.active
            self.requestedMode = snapshot.pending
            self.firstPerson = snapshot.firstPerson
            self.reverseSelected = snapshot.reverseSelected
            if case .reject(let reason) = decision { self.mobilityStatus = reason;self.rejectedMode=mode }
            else { self.mobilityStatus = "";self.rejectedMode=nil }
        }
        return decision == .accept
    }
    func pedal(accelerator: Bool, held: Bool, mode: V10MobilityMode) {
        lock.lock(); defer { lock.unlock() }
        mobility.pedal(accelerator, held:held, mode:mode)
    }
    func flightStick(_ stick:V15FlightTouchAxes.Stick,x:Double,y:Double,held:Bool){
        lock.lock();defer{lock.unlock()};mobility.flightStick(stick,x:x,y:y,held:held)
    }
    func flightYaw(right:Bool,held:Bool){
        lock.lock();defer{lock.unlock()};mobility.flightYaw(right:right,held:held)
    }
    // Only the current owner may submit or read generic game inputs.
    func submitParkedVehicleInput(_ frame:V15ExternalInputFrame)->Bool{
        lock.lock();defer{lock.unlock()}
        return mobility.submitExternalInput(frame,now:ProcessInfo.processInfo.systemUptime)
    }
    func releaseParkedVehicleInput(owner:V15ExternalMobilityOwner,source:V15ExternalInputSource,serial:UInt64)->Bool{
        lock.lock();defer{lock.unlock()}
        return mobility.releaseExternalInput(owner:owner,source:source,serial:serial,now:ProcessInfo.processInfo.systemUptime)
    }
    // Local touch and pad producers share the model's sequence allocator,
    // so neither needs to maintain its own competing counter.
    func submitParkedVehicleInput(owner:V15ExternalMobilityOwner,source:V15ExternalInputSource,axes:V15ExternalInputAxes)->Bool{
        lock.lock();defer{lock.unlock()}
        return mobility.submitLocalExternalInput(owner:owner,source:source,axes:axes,now:ProcessInfo.processInfo.systemUptime)
    }
    func releaseParkedVehicleInput(owner:V15ExternalMobilityOwner,source:V15ExternalInputSource)->Bool{
        lock.lock();defer{lock.unlock()}
        return mobility.releaseLocalExternalInput(owner:owner,source:source,now:ProcessInfo.processInfo.systemUptime)
    }
    func parkedVehicleAxes(owner:V15ExternalMobilityOwner)->V15ExternalInputAxes{
        lock.lock();defer{lock.unlock()}
        return mobility.externalAxes(owner:owner,now:ProcessInfo.processInfo.systemUptime)
    }
    func releaseControls() {
        lock.lock();defer{lock.unlock()}
        mobility.release();mobility.interruptExternalInput(now:ProcessInfo.processInfo.systemUptime)
    }
    func releaseController(){
        lock.lock();defer{lock.unlock()}
        mobility.releaseController()
        mobility.interruptExternalController(now:ProcessInfo.processInfo.systemUptime)
    }
    func sampleController(_ sample:V13ControllerSample?,dt:Double,mode:V10MobilityMode){
        lock.lock();defer{lock.unlock()};mobility.sampleController(sample,mode:mode,dt:dt)
    }
    func toggleGear(){
        lock.lock()
        let changed=mobility.selectReverse(!mobility.reverseSelected,stopped:abs(speedKPH)<=1)
        let reverse=mobility.reverseSelected
        lock.unlock()
        if changed{reverseSelected=reverse;V10HUDMotion.feedback(.medium)}
    }
    func cancelPendingControls(){
        lock.lock();passengerRequest=nil;interiorRequest=nil;mobility.cancelPending();mobility.interruptExternalInput(now:ProcessInfo.processInfo.systemUptime);mobilityDeadline.clear();let snapshot=mobility;lock.unlock()
        activeMode=snapshot.active;requestedMode=nil;firstPerson=snapshot.firstPerson;mobilityStatus="";rejectedMode=nil
    }
    func resetLook() { lock.lock(); defer{lock.unlock()};guard mobility.legacyControlsAllowed else{return};mobility.look=0;mobility.resetViewPitch() }
    func lookDelta(_ delta: Float,pitch:Float=0, mode: V10MobilityMode) {
        lock.lock(); defer { lock.unlock() }
        guard mobility.legacyControlsAllowed,mobility.active == mode, mobility.pending == nil, delta.isFinite,pitch.isFinite else { return }
        mobility.pitchDelta(pitch)
        if mode == .orbit || mode == .walk { mobility.yaw = (mobility.yaw + delta).remainder(dividingBy:2 * .pi) }
        else { mobility.look = max(-1.55,min(1.55,mobility.look + delta)) }
    }
    func togglePerspective() {
        lock.lock()
        if mobility.legacyControlsAllowed && mobility.active != .orbit && mobility.pending == nil { mobility.firstPerson.toggle() }
        let next=mobility.firstPerson
        lock.unlock()
        firstPerson=next
    }
    func move(_ x: Double, _ z: Double, mode: V10MobilityMode) {
        lock.lock(); defer { lock.unlock() }; mobility.move(x,z,mode:mode)
    }
    func requestTrim() { lock.lock(); trimRequested = true; lock.unlock() }
    func inputSnapshot()->V10MobilityState {lock.lock();defer{lock.unlock()};return mobility}
    func takeInput() -> (V10MobilityState, Bool) {
        lock.lock(); defer { lock.unlock() }
        let result = (mobility,trimRequested); trimRequested=false
        return result
    }
}

private struct V8JSONDocument:FileDocument {
    static var readableContentTypes:[UTType]{[.json]}
    var data:Data
    init(data:Data=Data()){self.data=data}
    init(configuration:ReadConfiguration)throws{
        guard let bytes=configuration.file.regularFileContents else{throw CocoaError(.fileReadCorruptFile)}
        data=bytes
    }
    func fileWrapper(configuration:WriteConfiguration)throws->FileWrapper{FileWrapper(regularFileWithContents:data)}
}
struct NYCV8PreviewScreen: View {
    @State private var checkpoint=ProcessInfo.processInfo.arguments.contains("--nyc-v8-resume") ? NYCV8PreviewModel.savedCheckpoint():nil
    @State private var identity=UUID()
    @State private var recoveryHandoff:V12CheckpointStore.RecoveryHandoff?=nil
    @State private var recovery=V12RecoveryBudget()
    var body:some View {
        if V15PrimarySurfaceReview.enabled {
            V15SurveyWalk()
        } else {
            NYCV8SessionScreen(checkpoint:checkpoint,handoff:recoveryHandoff,recovery:recovery){resume,handoff in
                recoveryHandoff=handoff
                checkpoint=handoff?.record.state.observer ?? (resume ? NYCV8PreviewModel.savedCheckpoint():nil)
                identity=UUID()
            }.id(identity)
        }
    }
}
private struct V15SurveyWalk: View {
    @StateObject private var model = NYCV8PreviewModel(checkpoint:nil)
    @Environment(\.scenePhase) private var phase
    @State private var previous = CGSize.zero

    var body: some View {
        ZStack(alignment:.topLeading) {
            NYCV8MetalView(model:model,paused:phase != .active).ignoresSafeArea()
            HStack(spacing:0) {
                Color.clear.contentShape(Rectangle()).gesture(DragGesture(minimumDistance:0)
                    .onChanged { g in
                        model.move(Double(g.translation.width/65),Double(g.translation.height/65),mode:.orbit)
                    }.onEnded { _ in model.move(0,0,mode:.orbit) })
                Color.clear.contentShape(Rectangle()).gesture(DragGesture(minimumDistance:0)
                    .onChanged { g in
                        model.lookDelta(Float(g.translation.width-previous.width)*0.005,
                            pitch:Float(previous.height-g.translation.height)*0.004,mode:.orbit)
                        previous=g.translation
                    }.onEnded { _ in previous = .zero })
            }
            Text(model.status).font(.caption.monospaced()).foregroundColor(.white)
                .accessibilityIdentifier("v15-primary-walk")
                .padding(8).background(Color.black.opacity(0.65)).allowsHitTesting(false)
        }.onChange(of:phase) { state in
            if state != .active { model.move(0,0,mode:.orbit); previous = .zero }
        }
    }
}

private struct NYCV8SessionScreen: View {
    @StateObject private var model:NYCV8PreviewModel
    let restart:(Bool,V12CheckpointStore.RecoveryHandoff?)->Void
    let recovery:V12RecoveryBudget
    @State private var exporting=false
    @State private var exportRequest:UUID?
    private var exportPreparing:Bool{exportRequest != nil}
    private func beginBlackboxExport(){
        guard !exportPreparing,!exporting,!exportingPhoto,!model.retiring else{return}
        let token=UUID();exportRequest=token
        resetInput(cancel:true)
        model.exportData{result in
            guard exportRequest==token else{return}
            exportRequest=nil
            guard !model.retiring else{return}
            switch result{
            case .success(let data):document=V8JSONDocument(data:data);exporting=true
            case .failure(let error):model.status="FAIL: export "+error.localizedDescription
            }
        }
    }
    @State private var document=V8JSONDocument()
    @State private var photoMode=false
    @State private var exportingPhoto=false
    @State private var photoDocument=V13PNGDocument()
    @State private var photoExportError:String?
    init(checkpoint:V8ObserverCheckpoint?,handoff:V12CheckpointStore.RecoveryHandoff?,recovery:V12RecoveryBudget,
         restart:@escaping(Bool,V12CheckpointStore.RecoveryHandoff?)->Void){
        _model=StateObject(wrappedValue:NYCV8PreviewModel(checkpoint:checkpoint,handoff:handoff))
        self.restart=restart;self.recovery=recovery
    }
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduced
    @StateObject private var map=V10OfflineMap()
    @StateObject private var cityPlay=V15PlayModel()
    @State private var cityPlayOpen=false
    @State private var cityRailPresented=false
    @State private var cityPadGate=V15TourPadGate()
    @State private var cityPadPulse=V15TourPadPulse()
    @State private var startExplorationWalk=false
    private var canPreviewExplorationWalk:Bool{model.indoorRoom==nil && !model.passengerView.aboard}
    @StateObject private var retail=V15RetailModel()
    @StateObject private var indoorGuide=V15IndoorGuideModel()
    private var retailOpen:Bool{retail.active != nil}
    private var retailEligible:Bool{
        V12RuntimeComposition.candidateEnabled && !paused && !photoMode && !environmentOpen && walking && model.requestedMode==nil && model.indoorRoom == .cafe && !model.passengerView.aboard
    }
    private var retailModalEligible:Bool{
        V12RuntimeComposition.candidateEnabled && phase == .active && !model.retiring &&
        !photoMode && !environmentOpen && !settingsOpen && !mapOpen && !cityPlayOpen &&
        !exportPreparing && !exporting && !exportingPhoto && walking && model.requestedMode==nil &&
        model.indoorRoom == .cafe && !model.passengerView.aboard && model.inputSnapshot().legacyControlsAllowed
    }
    private var mode: V10MobilityMode { model.activeMode }
    private var driving: Bool { mode == .sedan }
    private var walking: Bool { mode == .walk }
    private var rideMode: UInt32 { mode.rideCode }
    private var poweredControls: Bool { mode.powered }
    @State private var lastLookTranslation: Float = 0
    @State private var lastPitchTranslation:Float=0
    @State private var mapOpen=false
    @State private var fixedVehicleMapSnapshot:V15FixedVehicleMapIndex?
    @State private var settingsOpen=false
    // An in-game panel, not a system Menu whose presentation may be
    // invalidated by continuously published frame/HUD state.
    @State private var environmentOpen=false
    @AppStorage(V14Language.key) private var languageRaw=V14Language.english.rawValue
    @State private var paintVehicle:V14PaintVehicle = .sedan
    @AppStorage(V14AudioPreferences.effectsKey) private var effectsVolume=0.70
    @AppStorage(V14AudioPreferences.musicKey) private var musicVolume=0.20
    @AppStorage(V14AudioPreferences.musicEnabledKey) private var musicEnabled=false
    private var language:V14Language{V14Language(rawValue:languageRaw) ?? .english}
    private func tr(_ text:String)->String{language.text(text)}
    @State private var diagnostics=false
    @State private var profile=V10CacheProfile.selected
    @State private var performanceSettings=V13PerformanceSettings.selected
    @State private var candidateNextLaunch=UserDefaults.standard.bool(forKey:V12RuntimeSelection.preferenceKey)
    @State private var controlEpoch=0
    @State private var controllerIdentity:ObjectIdentifier?
    @State private var controllerConnected=false
    @State private var controllerModeActive=false
    @State private var controllerWakeArmed=false
    @GestureState private var touchInputActive=false
    @State private var controllerRestartConfirm:Int?
    @State private var fixedTouch=V15FixedVehicleTouchSource()
    private var fixedOwner:V15ExternalMobilityOwner?{
        model.fixedVehicleStatus?.owner == model.inputSnapshot().externalOwner ? model.fixedVehicleStatus?.owner:nil
    }
    private var fixedControlsEligible:Bool{
        guard let status=model.fixedVehicleStatus,let fixedOwner,status.owner==fixedOwner else{return false}
        return model.fixedVehicleControlsCurrent(now:ProcessInfo.processInfo.systemUptime) &&
            phase == .active && !paused && !model.retiring && !settingsOpen && !mapOpen &&
            !cityPlayOpen && !photoMode && !environmentOpen && !rideWheel.open &&
            !exportPreparing && !exporting && !exportingPhoto
    }
    private func releaseFixedTouch(){
        if let owner=fixedTouch.owner{
            _=model.releaseParkedVehicleInput(owner:owner,source:.touch)
        }
        fixedTouch.reset()
    }
    private func fixedTouchKey(_ key:V15FixedVehicleTouchSource.Key,pressed:Bool){
        guard let owner=fixedOwner,fixedControlsEligible else{releaseFixedTouch();return}
        if pressed && !fixedTouch.armed{
            guard fixedTouch.bind(owner,eligible:true,prime:{owner,axes in
                model.submitParkedVehicleInput(owner:owner,source:.touch,axes:axes)
            }) else{releaseFixedTouch();return}
        }
        if fixedTouch.owner==owner{
            let accepted=fixedTouch.set(key,pressed:pressed,owner:owner,eligible:true,submit:{owner,axes in
                model.submitParkedVehicleInput(owner:owner,source:.touch,axes:axes)
            })
            if !accepted || fixedTouch.held.isEmpty{releaseFixedTouch()}
        }
    }
    private func refreshFixedTouch(){
        guard let owner=fixedOwner,fixedControlsEligible else{releaseFixedTouch();return}
        if fixedTouch.owner != nil && fixedTouch.owner != owner{releaseFixedTouch();return}
        if !fixedTouch.held.isEmpty{
            _=fixedTouch.refresh(owner:owner,eligible:true,submit:{owner,axes in
                model.submitParkedVehicleInput(owner:owner,source:.touch,axes:axes)
            })
        }
    }
    private func fixedHold(_ key:V15FixedVehicleTouchSource.Key,title:String,icon:String)->some View{
        VStack(spacing:3){
            Image(systemName:icon).font(.headline)
            Text(title).font(.caption2.bold())
        }
        .frame(width:64,height:47)
        .background(.black.opacity(0.72),in:RoundedRectangle(cornerRadius:9))
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance:0)
            .onChanged{_ in fixedTouchKey(key,pressed:true)}
            .onEnded{_ in fixedTouchKey(key,pressed:false)})
        .accessibilityLabel(title)
        .disabled(!fixedControlsEligible)
    }
    private func preferTouch(){
        indoorGuide.resetPad()
        guard controllerModeActive || controllerWakeArmed else{return}
        controllerModeActive=false;controllerWakeArmed=false
        model.restoreNovaLight();model.releaseController();model.setVehicleHapticController(nil)
        controllerEdges.reset();model.resetNovaEvents();controllerAnalogGate.reset();stopControllerMotion()
    }
    private func enterControllerMode(){
        guard !controllerModeActive else{return}
        model.releaseControls();controlEpoch &+= 1
        lastLookTranslation=0;lastPitchTranslation=0
        controllerMode=mode;controllerModeActive=true
        if !paused && !environmentOpen && !photoMode && model.requestedMode==nil{
            model.sampleController(.init(),dt:0,mode:mode)
        }
    }
    private func padHint(_ key:String,_ label:String)->some View{V14ConsoleHint(key:key,label:label)}
    private var visibleRetailPortals:[V15RetailPortal]{
        guard walking,!paused,!photoMode,!environmentOpen,model.indoorRoom==nil,
              !model.passengerView.aboard,model.requestedMode==nil,
              let evidence=model.qualifiedRetailDiscovery,
              evidence.fresh(now:ProcessInfo.processInfo.systemUptime,epoch:model.journal.scope()) else{return []}
        return evidence.portals
    }
    private var pavilionTourStatus:String?{
        guard V12RuntimeComposition.candidateEnabled,let room=model.indoorRoom,model.pavilionMapState?.directRetail != true,model.pavilionMapState?.lodging==nil,model.pavilionMapState?.hospitalRoom==nil,model.pavilionMapState?.courtActive != true else{return nil}
        let tour=V15PavilionTour(completed:map.profile.pavilionActivities,room:room)
        let progress=tr("Pavilion tour")+" \(tour.completedCount)/\(V15PavilionTour.activityCount)"
        switch tour.nextStep{
        case .activity(let target):return progress+" · "+tr(target.actionName)
        case .door(let target):return progress+" · "+tr("Next room")+" "+tr(target.title)
        case .complete:return tr("Pavilion tour complete")
        }
    }
    private func pavilionTourReadout(_ status:String)->some View{
        Text(status).font(.caption2).lineLimit(2).frame(maxWidth:205)
            .accessibilityIdentifier("nyc.interior.progress")
    }
    // The right-side rail deliberately has no panel or tile backgrounds.
    // Only the accepted simulation mode receives the gold active highlight.
    private func controllerRideRail(height:CGFloat)->some View{
        let compact=height<360
        return VStack(alignment:.trailing,spacing:compact ? 5:9){
            ForEach(V14PadModeSelection.rides,id:\.rawValue){candidate in
                let active=mode==candidate,pending=model.requestedMode==candidate,rejected=model.rejectedMode==candidate
                HStack(spacing:7){
                    if active || pending || rejected{
                        Text(tr(candidate.label)).font(.system(size:compact ? 10:12,weight:.semibold))
                            .foregroundColor(rejected ? .orange:active ? V14ConsoleTheme.accent:.white)
                            .lineLimit(1)
                    }
                    ZStack(alignment:.trailing){
                        if pending{ProgressView().tint(V14ConsoleTheme.accent).scaleEffect(0.8)}
                        else{Image(systemName:candidate.icon)
                            .font(.system(size:compact ? 18:22,weight:active ? .bold:.medium))
                            .foregroundColor(active ? V14ConsoleTheme.accent:rejected ? .orange:.white.opacity(0.72))
                            .frame(width:compact ? 27:32)}
                    }.frame(width:compact ? 28:34,height:compact ? 24:30)
                    Capsule().fill(active ? V14ConsoleTheme.accent:pending ? V14ConsoleTheme.accent.opacity(0.55):rejected ? .orange:Color.clear)
                        .frame(width:2,height:compact ? 18:23)
                }
                .shadow(color:.black.opacity(0.9),radius:2,x:0,y:1)
                .accessibilityElement(children:.ignore)
                .accessibilityLabel(tr(candidate.label))
                .accessibilityValue(active ? "Active":pending ? "Pending":rejected ? "Unavailable":"Available")
                .accessibilityAddTraits(active ? .isSelected:[])
                .accessibilityIdentifier("nyc.controller.ride."+candidate.rawValue)
            }
        }.accessibilityIdentifier("nyc.controller.hud").allowsHitTesting(false)
    }
    private func roadTelemetryHUD(compact:Bool)->some View{
        TimelineView(.periodic(from:.now,by:0.25)){_ in
            if let reading=model.visibleRoadTelemetry(now:ProcessInfo.processInfo.systemUptime,
                eligible:driving && model.requestedMode==nil && !paused && !photoMode && !environmentOpen && !rideWheel.open && !model.retiring){
                V15RoadTelemetryHUD(reading:reading,chinese:language == .simplifiedChinese,compact:compact)
            }
        }
    }
    private var controllerDriveReadout:some View{
        VStack(alignment:.trailing,spacing:2){
            if driving{Text(model.reverseSelected ? "R":"D").font(.system(size:15,weight:.bold,design:.monospaced)).foregroundColor(V14ConsoleTheme.accent)}
            HStack(alignment:.firstTextBaseline,spacing:4){
                Text("\(Int(Double(model.speedKPH)*0.621371))").font(.system(size:30,weight:.bold,design:.rounded)).monospacedDigit()
                Text("MPH").font(.system(size:9,weight:.medium))
            }
            if driving && NYCV8PreviewModel.roadTelemetryEnabled{roadTelemetryHUD(compact:true)}
            if rideMode==3{
                Text("ALT \(model.altitude) m").font(.system(size:12,weight:.semibold)).monospacedDigit()
                Text(String(format:"V/S %+.1f m/s",model.flightVertical)).font(.system(size:10,weight:.medium)).monospacedDigit()
                Text(model.flightStatus).font(.system(size:9,weight:.medium)).lineLimit(1).foregroundColor(V14ConsoleTheme.accent)
            }
        }.foregroundColor(.white).shadow(color:.black.opacity(0.95),radius:2,x:0,y:1)
         .accessibilityIdentifier("nyc.controller.telemetry").allowsHitTesting(false)
    }
    @State private var lastControllerTime:Double?
    @State private var rideWheel=V15RideWheel()
    @State private var wheelController=false
    @State private var rideHold=V15RideHold()
    @State private var controllerEdges=V14PadEdges()
    @State private var controllerMode:V10MobilityMode = .orbit
    @State private var controllerMenuItem=0
    @State private var controllerHapticResult=""
    @State private var controllerWeatherItem=0
    @State private var controllerMapCommand=V14PadMapCommand()
    @State private var controllerName=""
    @State private var controllerReadout=V14PadReadout()
    @State private var controllerAnalogGate=V14PadAnalogGate()
    @State private var controllerDiagnostics=false
    @AppStorage("NYC.V14.novaGyro") private var novaGyro=false
    @AppStorage("NYC.V14.novaCameraGain") private var novaCameraGain=1.0
    @AppStorage("NYC.V14.novaInvertY") private var novaInvertY=false
    @AppStorage("NYC.V14.nova.leftDead") private var novaLeftDead=0.12
    @AppStorage("NYC.V14.nova.rightDead") private var novaRightDead=0.12
    @AppStorage("NYC.V14.nova.triggerDead") private var novaTriggerDead=0.05
    @AppStorage("NYC.V14.nova.steerPower") private var novaSteerPower=1.0
    @AppStorage("NYC.V14.nova.lookPower") private var novaLookPower=1.0
    @AppStorage("NYC.V14.nova.triggerPower") private var novaTriggerPower=1.0
    @AppStorage("NYC.V14.nova.shortTravel") private var novaShortTravel=false
    @AppStorage("NYC.V14.nova.ltLimit") private var novaLTLimit=1.0
    @AppStorage("NYC.V14.nova.rtLimit") private var novaRTLimit=1.0
    @AppStorage("NYC.V14.nova.ltShort") private var novaLTShort=0
    @AppStorage("NYC.V14.nova.rtShort") private var novaRTShort=0
    @AppStorage("NYC.V14.nova.mapping") private var novaMappingStored=""
    @AppStorage("NYC.V14.nova.sceneProfiles") private var novaSceneStored=""
    @AppStorage("NYC.V14.nova.light") private var novaLightEnabled=false
    @AppStorage("NYC.V14.nova.rearLeft") private var novaRearLeft=0
    @AppStorage("NYC.V14.nova.rearRight") private var novaRearRight=0
    @AppStorage("NYC.V14.nova.sustainedFeel") private var novaSustainedFeel=false
    @State private var novaRearLeftAvailable=false
    @State private var novaRearRightAvailable=false
    @State private var novaActuatorText="—"
    private func novaRearLabel(_ index:Int)->String{
        let names=language == .simplifiedChinese ? ["关闭","互动","下车","换挡/回正","视角","摄影","回正"]:["Off","Interact","Exit","Gear/Center","View","Photo","Center"]
        return names.indices.contains(index) ? names[index]:names[0]
    }
    // Require a single audited, explicitly rear-named system element,
    // distinct from standard controls; never infer it from DS4 identity.
    private func independentNovaRear(_ target:String,controller:GCController,pad:GCExtendedGamepad)->GCControllerButtonInput?{
        guard let name=novaButtonAudit.observations[target],!name.contains(" + "),
              let button=controller.physicalInputProfile.buttons[name] else{return nil}
        let normalized=name.lowercased()
        guard normalized.contains("paddle") || normalized.contains("rear") || normalized=="l4" || normalized=="r4" else{return nil}
        let standard:[GCControllerButtonInput?]=[pad.buttonA,pad.buttonB,pad.buttonX,pad.buttonY,pad.leftShoulder,pad.rightShoulder,pad.leftTrigger,pad.rightTrigger,pad.dpad.up,pad.dpad.down,pad.dpad.left,pad.dpad.right,pad.buttonMenu,pad.buttonOptions,pad.buttonHome,pad.leftThumbstickButton,pad.rightThumbstickButton]
        guard !standard.compactMap({$0}).contains(where:{$0 === button}) else{return nil}
        return button
    }
    @State private var novaSceneIndex=0
    @State private var novaLastContext:V14PadContext?
    @State private var novaLightAvailable=false
    @State private var novaEventText="—"
    private var novaScenes:V14NovaSceneProfiles{V14NovaSceneProfiles(novaSceneStored)}
    private var novaSceneTitles:[String]{
        let zh=language == .simplifiedChinese
        let names=zh ? ["观察","汽车","步行","自行车","摩托车","直升机","摄影"]:["Orbit","Sedan","Walk","Bicycle","Motorcycle","Helicopter","Photo"]
        let labels=zh ? ["全局","灵敏","线性","精细"]:V14NovaSceneProfiles.labels
        let axes=zh ? ["移动/转向","视角","扳机"]:["Move/steer","Look","Trigger"]
        return [(zh ? "场景":"Scene")+" · "+names[novaSceneIndex]] + axes.indices.map{axes[$0]+" · "+labels[novaScenes.values[novaSceneIndex*3+$0]]} + [zh ? "恢复全部场景默认":"Reset all profiles"]
    }
    @AppStorage("NYC.V14.nova.calibration") private var novaCalibrationStored=""
    @AppStorage("NYC.V14.nova.calibrationProfile") private var novaCalibrationProfile=""
    @State private var novaActiveProfile=""
    @AppStorage("NYC.V14.nova.roadFeel") private var novaRoadEnabled=true
    @AppStorage("NYC.V14.nova.rumbleStrength") private var novaRumbleStrength=0.7
    @State private var novaCalibration=V14NovaCalibration()
    @State private var novaCalibrationActive=false
    @State private var novaCalibrationRun=V14NovaCalibrationRun()
    @State private var novaTimingText="—"
    @State private var novaButtonAudit=V14NovaButtonAudit()
    private var novaMapping:V14NovaMapping{V14NovaMapping(novaMappingStored)}
    private func loadNovaCalibration(){
        if !novaActiveProfile.isEmpty,novaCalibrationProfile==novaActiveProfile,let data=novaCalibrationStored.data(using:.utf8),let value=try? JSONDecoder().decode(V14NovaCalibration.self,from:data){
            novaCalibration=value;novaCalibrationActive=true
        }else{novaCalibration=V14NovaCalibration();novaCalibrationActive=false}
    }
    private func saveNovaCalibration(_ value:V14NovaCalibration){
        guard let data=try? JSONEncoder().encode(value),let encoded=String(data:data,encoding:.utf8) else{return}
        novaCalibrationStored=encoded;novaCalibrationProfile=novaActiveProfile;novaCalibration=value;novaCalibrationActive=true
    }
    @State private var novaPhysicalKeys=""
    @State private var controllerBatteryText="—"
    @State private var controllerCapabilities=""
    @State private var controllerCapabilityTime=0.0
    @State private var controllerPeakLT=0.0
    @State private var controllerPeakRT=0.0
    private var novaTuning:V14NovaTuning{
        .init(leftDead:novaLeftDead,rightDead:novaRightDead,triggerDead:novaTriggerDead,
              steerPower:novaSteerPower,lookPower:novaLookPower,triggerPower:novaTriggerPower,shortTravel:novaShortTravel,
              leftTriggerLimit:novaLTLimit,rightTriggerLimit:novaRTLimit,
              leftShortOverride:novaLTShort==0 ? nil:novaLTShort==2,rightShortOverride:novaRTShort==0 ? nil:novaRTShort==2)
    }
    private func novaTravelLabel(_ value:Int)->String{
        let zh=language == .simplifiedChinese
        return value==2 ? (zh ? "短":"Short"):value==1 ? (zh ? "长":"Full"):(zh ? "跟随全局":"Global")
    }
    private func resetNovaInput(){
        model.releaseControls();controllerAnalogGate.reset();controllerEdges.reset();model.resetNovaEvents()
        controllerWakeArmed=false
    }
    private func novaPercent(_ value:Double)->String{
        String(Int((value.isFinite ? max(0,min(1,value)):0)*100+0.5))+"%"
    }
    private func novaCurve(_ value:Double)->String{
        value<0.9 ? (language == .simplifiedChinese ? "灵敏":"Fast"):value>1.2 ? (language == .simplifiedChinese ? "精细":"Precision"):(language == .simplifiedChinese ? "线性":"Linear")
    }
    @State private var gyroFilter=V14GyroFilter()
    @State private var gyroMotion:GCMotion?
    @State private var gyroAvailable=false
    @State private var gyroReady=false
    @State private var gyroReadout=SIMD2<Double>.zero
    private var wheelEligible:Bool{
        !paused && !environmentOpen && !photoMode && !model.retiring &&
        model.requestedMode==nil && model.indoorTitle==nil && !model.passengerView.aboard &&
        model.inputSnapshot().legacyControlsAllowed
    }
    private func openRideWheel(controller:Bool){
        guard wheelEligible,!rideWheel.open else{return}
        resetInput()
        wheelController=controller
        rideWheel.begin(admitted:model.roadFamilyOptions,owned:model.ownedRoadFamily,
                        allowReplacement:mode == .walk || mode == .orbit,parked:model.parkedRoadFamilies)
        V10HUDMotion.feedback(.medium)
    }
    private func closeRideWheel(){
        rideWheel.cancel();wheelController=false;rideHold.reset()
        resetInput()
    }
    private func finishRideWheel(){
        let item=rideWheel.release()
        wheelController=false;resetInput()
        guard wheelEligible,let item else{return}
        // Carry the selection in the mode request itself. A rejected or
        // superseded request cannot change the next car's family.
        model.requestMode(item.mode,roadFamily:item.family)
    }
    private func rideTouch(_ event:V15RideHoldButton.Event){
        switch event{
        case .began:
            preferTouch();openRideWheel(controller:false)
        case .moved(let x,let y):
            if rideWheel.open && !wheelController{rideWheel.touch(x:x,y:y)}
        case .ended(let x,let y):
            guard rideWheel.open,!wheelController else{return}
            rideWheel.touch(x:x,y:y);finishRideWheel()
        case .cancelled:
            if rideWheel.open && !wheelController{closeRideWheel()}
        }
    }
    private var paused:Bool {phase != .active || mapOpen || settingsOpen || cityPlayOpen || retailOpen || exportPreparing || exporting || exportingPhoto}
    private var transitDomainBlocked:Bool {
        phase != .active || model.indoorRoom != nil || model.retiring ||
        settingsOpen || cityPlayOpen || retailOpen || exportPreparing || exporting || exportingPhoto
    }
    var body:some View {
        GeometryReader{geometry in
        let layout=V10HUDLayout(width:geometry.size.width,height:geometry.size.height)
        ZStack {
            NYCV8MetalView(model:model,paused:paused).ignoresSafeArea()
            Color.clear.contentShape(Rectangle()).ignoresSafeArea()
                .gesture(DragGesture(minimumDistance:4).onChanged{value in
                    let translation=Float(value.translation.width)
                    let vertical=Float(value.translation.height)
                    model.lookDelta(-(translation-lastLookTranslation)*0.006,pitch:(vertical-lastPitchTranslation)*0.004,mode:mode)
                    lastLookTranslation=translation;lastPitchTranslation=vertical
                }.onEnded{_ in lastLookTranslation=0;lastPitchTranslation=0})
                .allowsHitTesting(!rideWheel.open)
            VStack(spacing:layout.spacing){
                HStack(alignment:.top,spacing:10){
                    VStack(alignment:.leading,spacing:3){
                        Text(model.hudFPS.map{String($0)} ?? "—")
                            .font(.system(size:6,weight:.regular,design:.monospaced))
                            .monospacedDigit()
                            .foregroundColor(.white.opacity(0.72))
                            .shadow(color:.black.opacity(0.9),radius:1,x:0,y:0.5)
                            .accessibilityIdentifier("nyc.hud.fps")
                            .accessibilityLabel(model.hudFPSAccessibility)
                            .accessibilityValue(model.hudFPSLabel)
                            .allowsHitTesting(false)
                        if model.hudQAVisible{
                            VStack(alignment:.leading,spacing:2){
                                Text(model.phaseLabel.uppercased()).accessibilityIdentifier("nyc.runtime.phase")
                                Text(V12RuntimeComposition.candidateEnabled ? "V14 CANDIDATE":"LEGACY").accessibilityIdentifier("nyc.runtime.selection")
                                if model.architectureProbeEnabled{Text(model.architectureProbe).accessibilityIdentifier("nyc.architecture.probe")}
                                if model.qaEvidenceEnabled{Text(model.qaEvidence).lineLimit(1).accessibilityLabel(model.qaEvidence).accessibilityIdentifier("nyc.qa.lifecycle")}
                                if controllerConnected{Text(controllerName).accessibilityIdentifier("nyc.controller.connected")}
                            }.font(.system(size:8,weight:.medium)).foregroundColor(.white)
                        }
                    }
                    Spacer(minLength:0)
                    if controllerModeActive{
                        HStack(spacing:8){
                            Image(systemName:"gamecontroller.fill").foregroundColor(V14ConsoleTheme.accent)
                            Text(language == .simplifiedChinese ? "手柄模式":"GAMEPAD").font(.system(size:10,weight:.semibold))
                        }.shadow(color:.black.opacity(0.9),radius:2,x:0,y:1).allowsHitTesting(false)
                        .accessibilityIdentifier("nyc.controller.mode")
                    }else{
                    V10Glass{
                        HStack(spacing:2){
                            Button{
                                resetInput(cancel:true)
                                environmentOpen=true
                            }label:{
                                if layout.compact {Image(systemName:"sun.max").frame(minWidth:44,minHeight:44)}
                                else {Label(tr(model.timeLabel),systemImage:"sun.max").font(.caption2).frame(minHeight:44)}
                            }.accessibilityIdentifier("nyc.time").accessibilityLabel(tr("Time and weather")).accessibilityValue(model.timeLabel+" · "+model.weatherLabel+" · Applied: "+model.renderedWeatherPhase)
                            Button{openMap()}label:{Image(systemName:"map")}.accessibilityLabel(tr("Open map")).accessibilityIdentifier("nyc.map.open")
                            Button{model.resetLook();V10HUDMotion.feedback()}label:{Image(systemName:"viewfinder")}.accessibilityLabel(tr("Center camera"))
                            Button{model.togglePerspective();V10HUDMotion.feedback()}label:{Text(model.firstPerson ? "1P":"3P").font(.caption.bold())}.disabled(mode == .orbit || model.requestedMode != nil).accessibilityLabel(tr("Toggle camera perspective")).accessibilityValue(model.firstPerson ? "1P":"3P").accessibilityIdentifier("nyc.camera")
                            Button{
                                preferTouch();resetInput(cancel:true);settingsOpen=true
                            }label:{Image(systemName:"ellipsis.circle").frame(width:44,height:44).contentShape(Rectangle())}
                            .accessibilityLabel(tr("Settings")).accessibilityIdentifier("nyc.settings")
                        }.font(.system(size:17,weight:.medium)).buttonStyle(V10HUDButtonStyle())
                    }.fixedSize(horizontal:true,vertical:false).layoutPriority(1)
                    }
                }.frame(maxWidth:.infinity)
                HStack(alignment:.top){
                    if let inside=model.pavilionMapState{
                        VStack(alignment:.leading,spacing:4){
                            V15PavilionMap(state:inside,completed:map.profile.pavilionActivities,language:language,
                                           width:layout.mapWidth,height:layout.mapHeight,route:indoorGuide.route)
                            V15IndoorGuideView(guide:indoorGuide,controller:controllerModeActive,chinese:language == .simplifiedChinese,select:{target in indoorGuide.select(target);updateIndoorGuide()})
                        }
                    }else{
                        Button{openMap()}label:{
                            VStack(alignment:.leading,spacing:4){
                                HStack(spacing:5){
                                    if controllerModeActive{Text("−").font(.system(size:10,weight:.bold,design:.monospaced)).foregroundColor(V14ConsoleTheme.accent)}
                                    Text(map.street(model.mapPose)).font(.system(size:11,weight:.bold)).lineLimit(1)
                                }
                                V10MapCanvas(map:map,pose:model.mapPose,center:SIMD2(model.mapPose.x,model.mapPose.z),scale:0.34,retailPortals:visibleRetailPortals,explorationStops:cityPlay.snapshot?.mapStops ?? [])
                                    .frame(width:layout.mapWidth,height:layout.mapHeight).clipShape(RoundedRectangle(cornerRadius:10))
                            }.padding(6).background(.black.opacity(0.64),in:RoundedRectangle(cornerRadius:13))
                        }.buttonStyle(.plain).accessibilityLabel(tr("Open offline city map")).accessibilityIdentifier("nyc.map.minimap")
                    }
                    if V12RuntimeComposition.candidateEnabled,let snapshot=cityPlay.snapshot,!controllerModeActive{
                        V15PlayReadout(snapshot:snapshot,catalog:cityPlay.catalog,chinese:language == .simplifiedChinese)
                    }
                    if walking,!controllerModeActive,!model.passengerView.aboard,model.indoorRoom==nil,
                       let observation=model.qualifiedCivilian,
                       !observation.visible.isEmpty || !(observation.feed?.groups.isEmpty ?? true){
                        V15CivilianAreaHUD(observation:observation,player:SIMD2(model.mapPose.x,model.mapPose.z),
                            chinese:language == .simplifiedChinese,select:{route in
                                guard !paused,!photoMode,!environmentOpen,!rideWheel.open,
                                      let point=model.civilianDestination(route:route,observed:observation) else{return}
                                map.choose(point,pose:model.mapPose)
                                openMap()
                            })
                    }
                    Spacer()
                    if map.waypoint != nil || map.missionTitle != nil {V10Glass{VStack(alignment:.leading,spacing:3){if let mission=map.localizedMissionTitle(language){Text(mission).font(.caption2.bold()).lineLimit(2).accessibilityIdentifier("nyc.mission.active")};Text(tr(map.navigationText)).font(.caption2).lineLimit(2);if let meters=map.remainingMeters{Text(meters>=1000 ? String(format:"%.1f km",Double(meters)/1000):"\(meters) m").font(.system(size:16,weight:.bold))}}.frame(maxWidth:150)}}
                    if let portal=visibleRetailPortals.min(by:{a,b in
                        a.distance(x:model.mapPose.x,z:model.mapPose.z)<b.distance(x:model.mapPose.x,z:model.mapPose.z)
                    }),model.qualifiedRetailEntrance==nil{
                        V15RetailNearbyHUD(portal:portal,pose:model.mapPose,chinese:language == .simplifiedChinese)
                    }
                    if let station=retail.station,retailEligible{
                        V15RetailPrompt(station:station,units:retail.basketUnits,chinese:language == .simplifiedChinese,controller:controllerModeActive,key:novaMapping.physicalLabel(for:0),open:{openRetail()})
                    }else if model.indoorRoom == .cafe && !retailOpen{
                        V15RetailBasketHUD(units:retail.basketUnits,total:retail.basketTotal,chinese:language == .simplifiedChinese)
                    }
                    if walking && (model.passengerView.aboard || model.passengerView.canInteract || model.passengerView.notice != nil){
                        V15PassengerHUD(state:model.passengerView,chinese:language == .simplifiedChinese,
                            controller:controllerModeActive,key:novaMapping.physicalLabel(for:0)){
                            resetInput();model.requestPassengerAction()
                        }
                    }else if walking && (!controllerModeActive || model.interiorGPUProbeEnabled){V10Glass{VStack(alignment:.trailing,spacing:3){
                        Text(model.indoorTitle ?? tr("PEDESTRIAN")).font(.caption2).accessibilityLabel(model.indoorTitle ?? "PEDESTRIAN").accessibilityIdentifier("nyc.interior.room")
                        if controllerModeActive{padHint("A",model.indoorPrompt)}else{Button{requestContextualInterior()}label:{Text(model.qualifiedCare != nil && language == .simplifiedChinese ? "恢复游戏 HP":model.indoorPrompt).font(.caption2.bold()).frame(minHeight:44)}.buttonStyle(V10HUDButtonStyle()).accessibilityIdentifier("nyc.interior.interact")}
                        if model.pavilionMapState?.courtActive==true{
                            Text(language == .simplifiedChinese ? "公共活动场地":"Recreation court").font(.caption2).foregroundColor(.mint)
                        }else if let room=model.pavilionMapState?.hospitalRoom{
                            Text(language == .simplifiedChinese ? room.chinese:room.title).font(.caption2).foregroundColor(.mint)
                        }else if let stay=model.pavilionMapState?.lodging{
                            Text(stay.room.map{"ROOM "+String($0)} ?? "CHECKED IN · CHOOSE ROOM").font(.caption2)
                            if stay.rested{Text(language == .simplifiedChinese ? "已休息":"Rest complete").font(.caption2).foregroundColor(.mint)}
                        }else if let tour=pavilionTourStatus{
                            if !controllerModeActive{pavilionTourReadout(tour)}
                        }else if model.indoorTitle != nil{Text("Rooms \(model.indoorVisited)/5 · Activities \(model.indoorUsed)/5").font(.caption2).accessibilityIdentifier("nyc.interior.progress")}
                        if model.interiorGPUProbeEnabled,model.indoorTitle != nil{
                            Text(model.interiorGPUProbe).font(.system(size:8)).accessibilityIdentifier("nyc.qa.interiorGPU")
                            Button{resetInput();model.requestInteriorProbeDoor()}label:{Text("QA next door").font(.caption2)}.buttonStyle(V10HUDButtonStyle()).accessibilityIdentifier("nyc.qa.interiorDoor")
                        }
                        if let notice=model.indoorNotice{Text(notice).font(.caption2).lineLimit(1)}
                    }}}
                    if poweredControls && !controllerModeActive{V10Glass{VStack(alignment:.trailing,spacing:1){Text(tr(rideMode==3 ? "HELICOPTER":rideMode==1 ? "BICYCLE":rideMode==2 ? "MOTORCYCLE":"SEDAN")).font(.caption2).foregroundColor(.white.opacity(0.65));if driving && controllerModeActive{padHint("X",tr(model.reverseSelected ? "R · Reverse":"D · Drive"))};if driving && !controllerModeActive {Button{model.toggleGear()}label:{Text(tr(model.reverseSelected ? "R · Reverse":"D · Drive")).font(.caption.bold()).frame(minWidth:76,minHeight:44)}.buttonStyle(V10HUDButtonStyle()).disabled(abs(model.speedKPH)>1 || model.requestedMode != nil).accessibilityLabel(tr("Change drive gear")).accessibilityValue(model.reverseSelected ? "Reverse":"Drive").accessibilityIdentifier("nyc.control.gear")};HStack(alignment:.firstTextBaseline,spacing:4){Text("\(Int(Double(model.speedKPH)*0.621371))").font(.system(size:34,weight:.bold,design:.rounded));Text("MPH").font(.caption2)}
                            if driving && NYCV8PreviewModel.roadTelemetryEnabled{roadTelemetryHUD(compact:true)}
                            if rideMode==3 {Text("ALT \(model.altitude) m").font(.system(size:16,weight:.bold));Text(String(format:"V/S %+.1f m/s",model.flightVertical)).font(.caption2);Text(model.flightStatus).font(.caption2).foregroundColor(.yellow).lineLimit(1)
                                Text(language == .simplifiedChinese ? "双摇杆 · 松手悬停":"DUAL STICK · RELEASE TO HOVER")
                                    .font(.system(size:9,weight:.medium)).foregroundColor(.white.opacity(0.65)).lineLimit(1)
                            }
                        }}}
                }
                Spacer(minLength:0)
                if cityPlay.feedback != nil && !paused && !photoMode && !environmentOpen && !rideWheel.open && !model.retiring {
                    TimelineView(.animation(minimumInterval:1.0/30.0,paused:false)){_ in
                        let now=ProcessInfo.processInfo.systemUptime
                        if let feedback=cityPlay.visibleFeedback(now:now,scope:model.journal.scope(),eligible:true){
                            V15PlayFeedbackHUD(feedback:feedback,now:now,chinese:language == .simplifiedChinese)
                        }
                    }.task(id:cityPlay.feedback?.revision){
                        try? await Task.sleep(nanoseconds:3_000_000_000)
                        if !Task.isCancelled{cityPlay.clearFeedback()}
                    }
                }
                if model.parkingHUDObservation != nil && walking && !paused && !photoMode &&
                    !environmentOpen && !rideWheel.open && model.pavilionMapState==nil &&
                    !model.passengerView.aboard && model.requestedMode==nil {
                    TimelineView(.periodic(from:.now,by:0.2)){_ in
                        let hints=model.visibleParkingHints(now:ProcessInfo.processInfo.systemUptime,
                            eligible:true)
                        if let first=hints.first{
                            if let ready=hints.first(where:{model.fixedVehicleReadySlots.contains($0.id)}){
                                Button{
                                    _ = model.requestFixedVehicle(ready)
                                }label:{
                                    Label(language == .simplifiedChinese ? "进入 "+ready.family.title:"Enter parked vehicle",
                                          systemImage:"door.open")
                                        .font(.caption2.bold()).padding(9)
                                        .background(.black.opacity(0.72),in:RoundedRectangle(cornerRadius:9))
                                }.buttonStyle(.plain)
                                    .accessibilityIdentifier("nyc.parking.enter")
                            }else{
                                V15ParkingNearbyHUD(hint:first,additional:max(0,hints.count-1),
                                    chinese:language == .simplifiedChinese)
                            }
                        }
                    }
                }
                if let fixed=model.fixedVehicleStatus,
                   fixed.scope==model.journal.scope(),model.inputSnapshot().externalOwner==fixed.owner,
                   !paused,!photoMode,!environmentOpen,!rideWheel.open{
                    VStack(spacing:4){
                        Text(fixed.family.title).font(.caption2.bold())
                        Text(String(format:"%.0f km/h",fixed.motion.displayKPH))
                            .font(.caption.monospacedDigit())
                        if !fixed.sceneReady{
                            Text(language == .simplifiedChinese ? "等待场景":"Waiting for scene")
                                .font(.caption2)
                        }
                        if fixed.canReturn{
                            Button{
                                _ = model.requestFixedVehicleReturn()
                            }label:{
                                Label(language == .simplifiedChinese ? "退出载具":"Exit vehicle",systemImage:"door.open")
                                    .font(.caption2.bold()).padding(6)
                            }.buttonStyle(.plain)
                                .accessibilityIdentifier("nyc.parking.exit")
                        }
                    }.padding(8)
                        .background(.black.opacity(0.72),in:RoundedRectangle(cornerRadius:9))
                }
                if controllerModeActive && walking && !model.passengerView.aboard && (model.indoorTitle != nil || model.indoorNotice != nil || model.qualifiedRetailEntrance != nil){
                    VStack(spacing:3){
                        if let room=model.indoorTitle{Text(room).font(.caption2).foregroundColor(.white.opacity(0.75))}
                        padHint(novaMapping.physicalLabel(for:0),tr(model.indoorPrompt))
                        if let tour=pavilionTourStatus{pavilionTourReadout(tour)}
                        if let notice=model.indoorNotice{Text(notice).font(.caption2).lineLimit(1)}
                    }.shadow(color:.black.opacity(0.95),radius:2,x:0,y:1)
                     .accessibilityIdentifier("nyc.controller.contextualInteraction")
                     .allowsHitTesting(false)
                }
                if !model.mobilityStatus.isEmpty && (!controllerModeActive || model.requestedMode==nil) {
                    HStack(spacing:6){
                        if model.requestedMode != nil {ProgressView().tint(.yellow).scaleEffect(0.7)}
                        Text(tr(model.mobilityStatus)).font(.caption2.bold()).lineLimit(2).accessibilityIdentifier("nyc.mobility.message")
                        if model.requestedMode==nil && !controllerModeActive{
                            Button{model.dismissMobilityMessage(model.mobilityStatus)}label:{
                                Image(systemName:"xmark.circle.fill").font(.system(size:14)).frame(minWidth:44,minHeight:44)
                            }.buttonStyle(.plain).accessibilityLabel(tr("Dismiss message")).accessibilityIdentifier("nyc.mobility.dismiss")
                        }
                    }.padding(7).background(.black.opacity(0.8),in:Capsule()).allowsHitTesting(model.requestedMode==nil)
                     .accessibilityIdentifier("nyc.mobility.status").transition(.opacity)
                }
                if diagnostics || model.status.hasPrefix("FAIL:") || model.status.hasPrefix("WARN:"){
                    Text(model.status).font(.system(size:9,design:.monospaced)).lineLimit(3).padding(6).background(.black.opacity(0.7),in:RoundedRectangle(cornerRadius:8)).allowsHitTesting(false)
                }
                if fixedOwner != nil && fixedControlsEligible{
                    HStack(spacing:8){
                        fixedHold(.left,title:language == .simplifiedChinese ? "左":"LEFT",icon:"arrow.left")
                        fixedHold(.right,title:language == .simplifiedChinese ? "右":"RIGHT",icon:"arrow.right")
                        Spacer(minLength:4)
                        fixedHold(.negative,title:language == .simplifiedChinese ? "减速":"SLOW",icon:"stop.fill")
                        fixedHold(.positive,title:language == .simplifiedChinese ? "前进":"DRIVE",icon:"arrow.up")
                    }.accessibilityIdentifier("nyc.parking.touch.controls")
                }else if !controllerModeActive && model.inputSnapshot().legacyControlsAllowed{
                HStack(alignment:.bottom,spacing:layout.spacing){
                    if mode == .helicopter{
                        V15FlightTouchStick(orientation:false,size:layout.flightStick,chinese:language == .simplifiedChinese){x,y,held in
                            model.flightStick(.translation,x:x,y:y,held:held)
                        }.id("flight-move-\(controlEpoch)").disabled(model.requestedMode != nil || paused)
                    }else{
                        V10TouchStick(driving:mode.groundVehicle,size:layout.stick){ [mode] x,z in model.move(x,z,mode:mode) }.id("stick-\(mode.rawValue)-\(controlEpoch)").disabled(model.requestedMode != nil || paused)
                    }
                    Spacer(minLength:0)
                    Color.clear.frame(width:48,height:48).allowsHitTesting(false)
                    Spacer(minLength:0)
                    if mode == .helicopter{
                        V15FlightTouchStick(orientation:true,size:layout.flightStick,chinese:language == .simplifiedChinese){x,y,held in
                            model.flightStick(.orientation,x:x,y:y,held:held)
                        }.id("flight-turn-\(controlEpoch)").disabled(model.requestedMode != nil || paused)
                    }else if poweredControls {
                        V10TouchPedal(title:"BRAKE",icon:"stop.fill",width:layout.pedalWidth,height:layout.pedalHeight){ [mode] in model.pedal(accelerator:false,held:$0,mode:mode) }.id("brake-\(mode.rawValue)-\(controlEpoch)").disabled(model.requestedMode != nil || paused)
                        V10TouchPedal(title:rideMode==1 ? "PEDAL":"GAS",icon:"arrow.up",width:layout.pedalWidth,height:layout.pedalHeight){ [mode] in model.pedal(accelerator:true,held:$0,mode:mode) }.id("gas-\(mode.rawValue)-\(controlEpoch)").disabled(model.requestedMode != nil || paused)
                    }else{Color.clear.frame(width:2*layout.pedalWidth+layout.spacing,height:1).allowsHitTesting(false)}
                }
                }
            }.padding(.horizontal,layout.padding).padding(.vertical,layout.spacing).foregroundColor(.white)
             .opacity(photoMode ? 0:1).allowsHitTesting(!paused && !photoMode && !environmentOpen && !rideWheel.open).accessibilityHidden(mapOpen || settingsOpen || cityPlayOpen || photoMode || environmentOpen || rideWheel.open)
            if controllerModeActive && model.inputSnapshot().legacyControlsAllowed &&
                !photoMode && !mapOpen && !settingsOpen && !cityPlayOpen && !environmentOpen{
                // One right-edge layout reserves distinct vertical space for
                // the ride rail and readout, including short phone landscapes.
                VStack(alignment:.trailing,spacing:4){
                    Spacer(minLength:0)
                    controllerRideRail(height:geometry.size.height)
                    padHint("←",language == .simplifiedChinese ? "长按选车":"Hold · vehicles")
                    Spacer(minLength:4)
                    if poweredControls{controllerDriveReadout}
                }.padding(.top,36).padding(.bottom,layout.spacing+4).padding(.trailing,layout.padding+3)
                 .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.trailing)
                 .allowsHitTesting(false)
            }
            if photoMode{photoControls}
            if rideWheel.open{
                V15RideWheelOverlay(state:rideWheel,chinese:language == .simplifiedChinese,
                    controller:wheelController,active:mode).zIndex(20)
            }
            // Lower-right of the left movement stick. Keep the recognizer
            // mounted and hittable for the complete hold.
            if !controllerModeActive || (rideWheel.open && !wheelController){
                ZStack{
                    Circle().fill(Color.black.opacity(0.64))
                    Circle().strokeBorder(rideWheel.open ? Color.yellow:Color.white.opacity(0.28),lineWidth:1)
                    VStack(spacing:1){
                        Image(systemName:"steeringwheel").font(.system(size:21,weight:.medium))
                        Text(language == .simplifiedChinese ? "长按":"HOLD").font(.system(size:8,weight:.bold))
                    }.foregroundColor(rideWheel.open ? .yellow:.white)
                    V15RideHoldButton(chinese:language == .simplifiedChinese,
                        enabled:wheelEligible,action:rideTouch)
                }.frame(width:V10HUDLayout.rideButtonSize,height:V10HUDLayout.rideButtonSize)
                 .position(x:layout.rideButtonCenter(width:geometry.size.width,height:geometry.size.height).x,
                           y:layout.rideButtonCenter(width:geometry.size.width,height:geometry.size.height).y)
                 .opacity(wheelEligible ? 1:0)
                 .allowsHitTesting(wheelEligible)
                 .accessibilityHidden(!wheelEligible)
                 .zIndex(21)
            }
        }
        }
        .background(Color.black)
        .onAppear{retail.connect(cityPlay);map.load();model.sampleQAEvidence();loadNovaCalibration();if V12RuntimeComposition.candidateEnabled && map.ready{cityPlay.configure(landmarks:map.landmarks)}}
        .onChange(of:map.ready){ready in if ready && V12RuntimeComposition.candidateEnabled{cityPlay.configure(landmarks:map.landmarks)}}
        .onReceive(model.controllerPoll){_ in refreshFixedTouch();pollGameController()}
        .onChange(of:fixedControlsEligible){eligible in if !eligible{releaseFixedTouch()}}
        .onChange(of:fixedOwner){_ in releaseFixedTouch()}
        .onChange(of:model.mapPose){pose in map.update(pose)}
        .onChange(of:paused){value in
            if value{
                cityPlay.clearFeedback();model.discardActivityCue()
                if !mapOpen || phase != .active || settingsOpen || cityPlayOpen ||
                    retailOpen || exportPreparing || exporting || exportingPhoto{map.invalidateTransit()}
            }
        }
        .onChange(of:photoMode){value in if value{cityPlay.clearFeedback();model.discardActivityCue()}}
        .onChange(of:environmentOpen){value in if value{cityPlay.clearFeedback();model.discardActivityCue()}}
        .onChange(of:rideWheel.open){value in if value{cityPlay.clearFeedback();model.discardActivityCue()}}
        .onChange(of:model.qualifiedVisit){sample in
            guard let sample else{return}
            let current=model.journal.accepts(sample.epoch)
            if !paused && current{
                let pair=model.qualifiedRideEvidence
                let evidence=pair?.epoch==sample.epoch && pair?.frame==sample.frame ? pair?.evidence:nil
                map.observe(sample,passenger:evidence)
            }
            if V12RuntimeComposition.candidateEnabled{
                // The runtime must consume receipt high-water marks even
                // while a modal is open, but may never award a stale scope.
                let blocked = !current || environmentOpen || photoMode || rideWheel.open ||
                    model.retiring || model.requestedMode != nil || !model.inputSnapshot().legacyControlsAllowed
                if let event=cityPlay.observe(sample,paused:paused,blocked:blocked){
                    switch event{
                    case .stopReached:model.offerActivityCue(.stop,visit:sample)
                    case .tourCompleted:model.offerActivityCue(.completed,visit:sample)
                    case .replayCompleted:model.offerActivityCue(.revisit,visit:sample)
                    default:break
                    }
                }
            }
        }
        .onChange(of:model.qualifiedRetail){sample in
            if let sample{retail.observe(sample,eligible:retailEligible)}
            else{retail.invalidate(dropCart:true)}
        }
        .onChange(of:model.qualifiedLodging){sample in
            guard let sample,model.journal.accepts(sample.epoch),!model.retiring else{return}
            cityPlay.claimLodgingRest(sample,epoch:model.journal.scope())
        }
        .onChange(of:cityPlay.snapshot){snapshot in
            retail.sync()
            model.setRetailStockVisual(retail.visualStock)
            updateIndoorGuide()
        }
        .onChange(of:model.pavilionMapState){_ in updateIndoorGuide()}
        .onChange(of:retail.cart){_ in updateIndoorGuide()}
        .onChange(of:retail.context){_ in model.setRetailStockVisual(retail.visualStock)}
        .onChange(of:map.profile.pavilionActivities){_ in updateIndoorGuide()}
        .onChange(of:retailOpen){open in
            if !open{
                resetInput(cancel:true)
                model.journal.setSurfacePaused(phase != .active || settingsOpen || mapOpen || cityPlayOpen || exportPreparing || exporting || exportingPhoto)
            }
        }
        .onChange(of:model.qualifiedTransit){sample in
            if !paused,model.indoorRoom==nil,!model.retiring,
               let sample,model.journal.accepts(sample.epoch){
                map.acceptTransit(sample)
            }else if sample==nil || model.indoorRoom != nil || model.retiring{
                map.invalidateTransit()
            }
        }
        .onChange(of:transitDomainBlocked){blocked in
            if blocked{map.invalidateTransit()}
        }
        .onChange(of:model.lastPhotoURL){url in if url != nil{map.recordPhoto()}}
        .onChange(of:phase){value in
            if value != .active{environmentOpen=false;cityPlayOpen=false;cityRailPresented=false;cityPadGate.reset();retail.invalidate(dropCart:true);model.detachNovaEvents();model.restoreNovaLight();model.stopControllerTest();controllerIdentity=nil}
            resetInput(cancel:true);model.lifecycle(active:value == .active)
        }
        .onReceive(model.healthPoll){_ in
            model.sampleHUDFPS(active:!paused && !model.retiring)
            model.expireCivilian()
            // Full-map presentation pauses the world; the last qualified
            // observation may be inspected only until its original TTL.
            // Other suspended domains invalidate immediately.
            if transitDomainBlocked{map.invalidateTransit()}
            else{map.expireTransit()}
            if retailOpen{retail.setModalEligible(retailModalEligible,epoch:model.journal.scope())}
            retail.refresh(eligible:retailEligible)
            if !paused{model.expireModeRequest(now:ProcessInfo.processInfo.systemUptime)}
            model.checkStartup(active:!paused)
            model.sampleDeviceRecording(active:!paused)
            model.sampleQAEvidence()
            model.expirePendingPhoto(now:ProcessInfo.processInfo.systemUptime)
            let healthNow=ProcessInfo.processInfo.systemUptime
            #if targetEnvironment(simulator)
            let requiresDisplay=false
            #else
            let requiresDisplay=true
            #endif
            let healthy = !paused && model.journal.consumeRecoveryProgress(now:healthNow,requiresDisplay:requiresDisplay)
            recovery.sample(now:healthNow,active:!paused,healthy:healthy)
            let terminalRecovery=model.journal.terminalRecoveryFault()
            let presentationRecovery=model.journal.presentationRecoveryEligible(now:healthNow)
            if V12RuntimeComposition.candidateEnabled,!paused,!model.retiring,
               (terminalRecovery != nil || presentationRecovery),
               recovery.claim(active:true,eligible:(terminalRecovery != nil || presentationRecovery),
                              checkpoint:model.hasRecoveryCheckpoint(epoch:model.journal.scope()),headroom:UInt64(os_proc_available_memory())){
                resetInput(cancel:true)
                let cause=terminalRecovery?.domain.rawValue ?? "persistent presentation gap"
                model.journal.record("scope","bounded automatic recovery attempt \(recovery.count) cause=\(cause)")
                model.persist()
                model.requestRestart(resume:true,automatic:true,expectedFault:terminalRecovery,perform:restart)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for:UIApplication.didReceiveMemoryWarningNotification)){_ in model.requestTrim()}
        .onDisappear{exportRequest=nil;map.invalidateTransit();retail.invalidate(dropCart:true);resetInput(cancel:true);model.detachNovaEvents();model.restoreNovaLight();stopControllerMotion();model.stopControllerTest();model.stopDeviceRecording();model.lifecycle(active:false)}
        .overlay {
            if mapOpen {
                V10FullMap(map:map,pose:model.mapPose,controllerCommand:controllerMapCommand,
                           controllerConnected:controllerModeActive,explorationStops:cityPlay.snapshot?.mapStops ?? [],
                           startExplorationWalk:startExplorationWalk,canPreviewExplorationWalk:canPreviewExplorationWalk,
                           retailPortals:visibleRetailPortals,fixedVehicles:fixedVehicleMapSnapshot){closeMap()}
                    .background(Color.black).ignoresSafeArea().transition(.opacity).zIndex(1)
            }
            if settingsOpen {Group{if controllerModeActive{controllerSettingsPanel}else{settingsPanel}}.zIndex(2)}
            if environmentOpen {environmentPanel.zIndex(3)}
            if retailOpen{V15RetailPanel(model:retail,chinese:language == .simplifiedChinese,controller:controllerModeActive,close:{closeRetail()}).zIndex(5)}
            if cityPlayOpen {
                V15PlayPanel(model:cityPlay,chinese:language == .simplifiedChinese,controller:controllerModeActive,
                             padPulse:cityPadPulse,showRailDistrict:$cityRailPresented,close:{closeCityPlay()},
                             canPreviewWalk:canPreviewExplorationWalk,showWalk:{
                    openMap(explorationWalk:true)
                    closeCityPlay()
                },navigate:{point in
                    map.choose(SIMD2(point.x,point.z),pose:model.mapPose);closeCityPlay()
                }).zIndex(4)
            }
        }
        // Touch settings own their UIKit/SwiftUI controls. The gameplay
        // zero-distance drag must not participate in their button/slider taps.
        .simultaneousGesture(DragGesture(minimumDistance:0).updating($touchInputActive){_,state,_ in state=true}.onChanged{_ in preferTouch()},including:settingsOpen || cityPlayOpen || retailOpen ? .none:.all)
        // openMap/closeMap already synchronously cancel controls. A deferred
        // second cancellation could invalidate a new request after dismissal.
        .onChange(of:settingsOpen){_ in resetInput(cancel:true)}
        .onChange(of:wheelEligible){eligible in if !eligible{if rideWheel.open{closeRideWheel()}else{rideHold.reset()}}}
        .onChange(of:performanceSettings){_ in applyPerformanceSettings()}
        .onChange(of:exporting){_ in resetInput(cancel:true)}
        .onChange(of:exportingPhoto){_ in resetInput(cancel:true)}
        .onChange(of:paused){value in
            if value{model.sampleHUDFPS(active:false)}
            model.setVehicleHapticPaused(value || environmentOpen)
        }
        .onChange(of:settingsOpen){value in if !value{model.stopControllerTest();controllerHapticResult="";controllerRestartConfirm=nil}}
        .onChange(of:environmentOpen){value in
            resetInput(cancel:true)
            model.setVehicleHapticPaused(value || paused)
        }
         .onChange(of:mode){value in controllerMode=value;lastLookTranslation=0;lastPitchTranslation=0;model.setVehicleHapticPaused(true);model.setVehicleHapticPaused(paused || environmentOpen);V10HUDMotion.feedback(.medium)}
        .onChange(of:model.mobilityStatus){message in
            if !message.isEmpty && model.requestedMode==nil{UINotificationFeedbackGenerator().notificationOccurred(.warning)}
        }
        .task(id:model.mobilityStatus){
            let message=model.mobilityStatus
            guard !message.isEmpty,model.requestedMode==nil else{return}
            do{try await Task.sleep(nanoseconds:8_000_000_000)}catch{return}
            guard !Task.isCancelled else{return}
            model.dismissMobilityMessage(message)
        }
        .overlay{
            if exportPreparing{
                ProgressView("Preparing Blackbox…").padding(16)
                    .background(.regularMaterial,in:RoundedRectangle(cornerRadius:12))
                    .accessibilityIdentifier("nyc.blackbox.preparing")
            }
        }
        .fileExporter(isPresented:$exporting,document:document,contentType:.json,defaultFilename:"NYC-blackbox"){result in if case .failure(let error)=result{model.status="Export: "+error.localizedDescription}}
        .preferredColorScheme(.dark)
    }
    private var photoControls:some View{
        VStack{
            HStack{
                if controllerModeActive{
                    V14ConsolePanel{
                        HStack(spacing:7){Image(systemName:"camera.aperture").foregroundColor(V14ConsoleTheme.accent);Text(language == .simplifiedChinese ? "摄影模式":"PHOTO MODE").font(.caption.bold());padHint("B",language == .simplifiedChinese ? "退出":"Exit")}
                    }
                }else{
                    Button{model.expirePendingPhoto(now:0,cancel:true);resetInput(cancel:true);photoMode=false}label:{Label("Exit photo",systemImage:"xmark.circle")}.accessibilityIdentifier("nyc.photo.exit")
                }
                Spacer()
                Text(model.photoStatus).font(.caption2).accessibilityIdentifier("nyc.photo.status")
                if let url=model.lastPhotoURL{
                    if controllerModeActive{padHint("Y",language == .simplifiedChinese ? "导出":"Export")}
                    else{Button{
                        do{photoDocument=V13PNGDocument(data:try Data(contentsOf:url));photoExportError=nil;exportingPhoto=true}
                        catch{photoExportError=error.localizedDescription}
                    }label:{Image(systemName:"square.and.arrow.up")}.accessibilityLabel(tr("Export latest photo")).accessibilityIdentifier("nyc.photo.export")}
                }
            }.padding(10).background(.black.opacity(0.68),in:Capsule())
            Spacer()
            if let error=photoExportError{Text(error).font(.caption2).foregroundColor(.orange)}
            if controllerModeActive{
                V14ConsolePanel{
                    HStack(spacing:12){
                        padHint("RS",language == .simplifiedChinese ? "构图":"Compose")
                        padHint("R3",language == .simplifiedChinese ? "重置":"Reset")
                        padHint("A / X",language == .simplifiedChinese ? "拍摄":"Capture")
                        Text("\(map.profile.photos)").font(.caption.monospacedDigit()).foregroundColor(V14ConsoleTheme.muted)
                        if model.photoBusy{ProgressView().tint(V14ConsoleTheme.accent)}
                    }
                }.accessibilityIdentifier("nyc.controller.photo")
            }else{
                Button{model.requestPhoto()}label:{Image(systemName:"camera.circle.fill").font(.system(size:44))}
                    .disabled(model.photoBusy || !model.journal.hasCurrentRenderProof() || paused).accessibilityLabel(tr("Take photograph")).accessibilityIdentifier("nyc.photo.shutter")
                Text("\(map.profile.photos) photos · swipe to compose").font(.caption2).accessibilityIdentifier("nyc.photo.count")
            }
        }.padding(14).foregroundColor(.white).buttonStyle(.plain)
        .fileExporter(isPresented:$exportingPhoto,document:photoDocument,contentType:.png,defaultFilename:"NYC-Photo"){result in
            if case .failure(let error)=result{photoExportError=error.localizedDescription}
        }
    }
    // Dedicated modal, not a nested SwiftUI Menu. Keep critical actions at
    // the top of a scrollable panel; the underlying world/input is suspended.
    private var environmentPanel:some View {
        ZStack{
            Color.black.opacity(0.65).ignoresSafeArea().contentShape(Rectangle())
                .onTapGesture{environmentOpen=false}.accessibilityHidden(true)
            VStack(alignment:.leading,spacing:8){
                HStack{
                    VStack(alignment:.leading,spacing:3){
                        Text(tr("TIME & WEATHER")).font(.system(size:16,weight:.bold))
                        Text(language == .simplifiedChinese ? "已应用："+tr(V12WeatherMode(rawValue:model.renderedWeatherPhase)?.label ?? model.renderedWeatherPhase):"Applied: "+model.renderedWeatherPhase).font(.caption2).foregroundColor(.secondary)
                            .accessibilityIdentifier("nyc.weather.applied")
                    }
                    Spacer()
                    if controllerModeActive{padHint("B",language == .simplifiedChinese ? "返回":"Back")}
                    else{Button{environmentOpen=false}label:{
                        Image(systemName:"xmark").frame(width:44,height:44).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel(tr("Close environment")).accessibilityIdentifier("nyc.environment.close")}
                }
                ScrollViewReader{reader in
                ScrollView{
                    HStack(alignment:.top,spacing:12){
                        VStack(alignment:.leading,spacing:5){
                            Text(tr("Time")).font(.caption.bold()).foregroundColor(.secondary)
                            ForEach(V9TimeMode.allCases,id:\.rawValue){item in
                                if controllerModeActive{
                                    V14ConsoleFocusRow(title:tr(item.label)+(model.timeLabel==item.label ? " ✓":""),focused:controllerWeatherItem==V9TimeMode.allCases.firstIndex(of:item),enabled:true)
                                        .id(V9TimeMode.allCases.firstIndex(of:item) ?? 0)
                                }else{settingsAction(item.label,icon:model.timeLabel==item.label ? "checkmark.circle.fill":"clock"){
                                    model.setTime(item);environmentOpen=false
                                }.accessibilityIdentifier("nyc.environment.time."+item.rawValue)}
                            }
                        }.frame(maxWidth:.infinity,alignment:.leading)
                        VStack(alignment:.leading,spacing:5){
                            Text(tr("Weather")).font(.caption.bold()).foregroundColor(.secondary)
                            ForEach(V12WeatherMode.allCases,id:\.rawValue){item in
                                if controllerModeActive{
                                    V14ConsoleFocusRow(title:tr(item.label)+(model.weatherLabel==item.label ? " ✓":""),focused:controllerWeatherItem-V9TimeMode.allCases.count==V12WeatherMode.allCases.firstIndex(of:item),enabled:true)
                                        .id(V9TimeMode.allCases.count+(V12WeatherMode.allCases.firstIndex(of:item) ?? 0))
                                }else{settingsAction(item.label,icon:model.weatherLabel==item.label ? "checkmark.circle.fill":"cloud"){
                                    model.setWeather(item);environmentOpen=false
                                }.accessibilityIdentifier("nyc.weather."+item.rawValue)}
                            }
                        }.frame(maxWidth:.infinity,alignment:.leading)
                    }
                }
                .onChange(of:controllerWeatherItem){i in if controllerModeActive{reader.scrollTo(i,anchor:.center)}}
                }
                if controllerModeActive{HStack{padHint("↑ / ↓",language == .simplifiedChinese ? "选择":"Navigate");padHint("A",language == .simplifiedChinese ? "应用":"Apply");Spacer();padHint("B",language == .simplifiedChinese ? "返回":"Back")}}
            }.padding(14).frame(maxWidth:540,maxHeight:320)
                .background(V14ConsoleTheme.panel.opacity(0.96),in:RoundedRectangle(cornerRadius:14))
                .padding(12).foregroundColor(.white)
                .accessibilityElement(children:.contain).accessibilityIdentifier("nyc.environment.panel")
        }
    }
    // Stable category ranges match the canonical controller action table.
    private var consoleGroups:[(String,Range<Int>)]{
        let zh=language == .simplifiedChinese
        return [(zh ? "游戏":"Game",0..<6),(zh ? "手柄":"Controller",6..<11),(zh ? "个性化":"Personalize",11..<14),(zh ? "音频":"Audio",14..<17),(zh ? "性能":"Performance",17..<28),(zh ? "维护":"Maintenance",28..<32),(zh ? "输入调校":"Input tuning",32..<45),(zh ? "实体键检测":"Physical keys",45..<49),(zh ? "键位配置":"Mapping",49..<56),(zh ? "高级调校":"Advanced",56..<63),(zh ? "场景配置":"Profiles",63..<68),(zh ? "硬件反馈":"Hardware feedback",68..<73),(zh ? "城市活动":"City activities",73..<74)]
    }
    private var consoleGroupIndex:Int{consoleGroups.firstIndex(where:{$0.1.contains(controllerMenuItem)}) ?? 0}
    private func stepConsoleGroup(_ delta:Int){
        let groups=consoleGroups
        controllerMenuItem=groups[(consoleGroupIndex+groups.count+delta)%groups.count].1.lowerBound
    }
    private func consoleItemEnabled(_ item:Int)->Bool{
        switch item{
        case 1,73:return V12RuntimeComposition.candidateEnabled
        case 20...24:return performanceSettings.profile == .custom
        case 27:return V12RuntimeComposition.optInAvailable
        case 28:return !model.retiring && NYCV8PreviewModel.hasSavedObserver()
        case 29:return !model.retiring
        case 61:return novaLightAvailable
        case 68:return novaRearLeftAvailable
        case 69:return novaRearRightAvailable
        default:return true
        }
    }
    private var controllerSettingsPanel:some View{
        GeometryReader{g in
            let group=consoleGroupIndex
            ZStack{
                Color.black.opacity(0.74).ignoresSafeArea()
                VStack(alignment:.leading,spacing:10){
                    HStack{
                        VStack(alignment:.leading,spacing:4){
                            Text("NYC / V14").font(.system(size:9,weight:.bold)).tracking(2).foregroundColor(V14ConsoleTheme.accent)
                            Text(tr("NYC SETTINGS")).font(.system(size:22,weight:.bold))
                                .accessibilityAddTraits(.isHeader).accessibilityIdentifier("nyc.settings.title")
                        }
                        Spacer()
                        Label(controllerName,systemImage:"gamecontroller.fill").font(.caption).foregroundColor(V14ConsoleTheme.muted).lineLimit(1)
                        Button{settingsOpen=false}label:{padHint("B",language == .simplifiedChinese ? "返回":"Back")}
                            .buttonStyle(.plain).accessibilityLabel(tr("Close settings")).accessibilityIdentifier("nyc.settings.close")
                    }
                    HStack(spacing:8){
                        settingsLanguageButtons
                        Spacer(minLength:0)
                        Button{preferTouch()}label:{
                            Text(language == .simplifiedChinese ? "触屏设置":"Touch settings")
                                .font(.caption.weight(.semibold)).padding(.horizontal,8).frame(minHeight:44)
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityIdentifier("nyc.settings.touchMode")
                    }
                    Rectangle().fill(.white.opacity(0.13)).frame(height:1)
                    HStack(alignment:.top,spacing:12){
                        ScrollViewReader{categoryReader in
                        ScrollView{
                        VStack(alignment:.leading,spacing:5){
                            ForEach(consoleGroups.indices,id:\.self){index in
                                Text(consoleGroups[index].0).font(.system(size:13,weight:index==group ? .bold:.medium))
                                    .foregroundColor(index==group ? V14ConsoleTheme.accent:.white.opacity(0.65))
                                    .frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,9).padding(.vertical,7)
                                    .background(index==group ? V14ConsoleTheme.accent.opacity(0.12):Color.clear,in:RoundedRectangle(cornerRadius:6))
                                    .id(index)
                            }
                        }
                        }.onChange(of:group){value in categoryReader.scrollTo(value,anchor:.center)}
                         .onAppear{categoryReader.scrollTo(group,anchor:.center)}
                        }.frame(width:g.size.width>720 ? 144:106)
                        ScrollViewReader{reader in
                            ScrollView{
                                VStack(alignment:.leading,spacing:5){
                                    ForEach(Array(consoleGroups[group].1),id:\.self){i in
                                        V14ConsoleFocusRow(title:controllerQuickTitles[i],focused:controllerMenuItem==i,enabled:consoleItemEnabled(i))
                                            .id(i).accessibilityIdentifier("nyc.controller.menu.\(i)")
                                    }
                                    if group==7{
                                        VStack(alignment:.leading,spacing:8){
                                            Text(language == .simplifiedChinese ? "系统暴露的按键":"System-exposed buttons").font(.caption.bold())
                                            Text(novaPhysicalKeys.isEmpty ? "—":novaPhysicalKeys).font(.caption2)
                                            Text(language == .simplifiedChinese ? "L4/R4 可能表现为固件映射的标准键；截图键可能由 iOS 接管。":"L4/R4 may report mapped standard buttons; capture may be owned by iOS.").font(.caption2).foregroundColor(.secondary)
                                        }.padding(8)
                                    }
                                    if group==8{
                                        Text(language == .simplifiedChinese ? "互换键位自动解决冲突；设置、地图和摄影内按键不变。背键如映射为标准键，继承其游戏动作。":"Assignments swap to avoid conflicts; menus, map and photo retain canonical controls. Mapped rear buttons inherit the standard gameplay action.").font(.caption2).foregroundColor(.secondary)
                                    }
                                    if group==11{
                                        Text(novaActuatorText).font(.caption2.monospacedDigit())
                                        if !controllerHapticResult.isEmpty{Text(controllerHapticResult).font(.caption2).foregroundColor(V14ConsoleTheme.accent)}
                                        Text(language == .simplifiedChinese ? "先在实体键检测中确认独立背键；映射到标准键的背键不重复绑定。":"Audit independent rear keys first; standard-key aliases are not bound twice.").font(.caption2).foregroundColor(.secondary)
                                    }
                                    if group==9{
                                        Text(novaCalibrationRun.message).font(.caption2).foregroundColor(V14ConsoleTheme.accent)
                                        Text(novaTimingText).font(.caption2.monospacedDigit())
                                        Text(novaEventText).font(.caption2)
                                        Text(novaLightAvailable ? "Light API available":"Light API unavailable").font(.caption2)
                                        Text(language == .simplifiedChinese ? "采样间隔不是蓝牙延迟。":"Poll interval is not Bluetooth latency.").font(.caption2).foregroundColor(.secondary)
                                    }
                                    if group==1 || group==6{
                                        if !controllerHapticResult.isEmpty{Text(controllerHapticResult).font(.caption2).foregroundColor(V14ConsoleTheme.accent).accessibilityIdentifier("nyc.controller.hapticTest")}
                                        if controllerDiagnostics || group==6{controllerDiagnosticsPanel}
                                    }
                                }
                            }
                            .onChange(of:controllerMenuItem){i in reader.scrollTo(i,anchor:.center)}
                            .onAppear{reader.scrollTo(controllerMenuItem,anchor:.center)}
                        }.frame(maxWidth:.infinity)
                    }.frame(maxHeight:.infinity)
                    if novaCalibrationRun.stage != 0 && group==9{
                        Text(novaCalibrationRun.stage==1 ? (language == .simplifiedChinese ? "松开两个摇杆，保持静止":"Release both sticks and hold still"):(language == .simplifiedChinese ? "将两个摇杆推向所有方向至边缘":"Rotate both sticks through all edges"))
                            .font(.caption.bold()).foregroundColor(V14ConsoleTheme.accent)
                    }
                    if let target=novaButtonAudit.target,group==7{
                        HStack(spacing:8){
                            Image(systemName:"gamecontroller.fill").foregroundColor(V14ConsoleTheme.accent)
                            Text((language == .simplifiedChinese ? "松开全部按键，再按 ":"Release all keys, then press ")+target)
                                .font(.caption.bold()).foregroundColor(V14ConsoleTheme.accent)
                            Spacer(minLength:0)
                            Text(language == .simplifiedChinese ? "8秒检测":"8s audit").font(.caption2)
                        }.accessibilityIdentifier("nyc.controller.audit.active")
                    }
                    Rectangle().fill(.white.opacity(0.13)).frame(height:1)
                    HStack(spacing:12){
                        padHint("← / →",language == .simplifiedChinese ? "分类":"Category")
                        padHint("↑ / ↓",language == .simplifiedChinese ? "选择":"Navigate")
                        padHint("A",language == .simplifiedChinese ? "确认":"Select")
                        padHint("LB / RB",language == .simplifiedChinese ? "调整":"Adjust")
                        Spacer(minLength:0)
                        Text("\(controllerMenuItem+1)/\(controllerQuickTitles.count)").font(.caption.monospacedDigit()).foregroundColor(V14ConsoleTheme.muted)
                    }
                }.padding(16).frame(width:min(g.size.width-24,740),height:min(g.size.height-20,510))
                 .background(V14ConsoleTheme.panel.opacity(0.98),in:RoundedRectangle(cornerRadius:14))
                 .overlay(RoundedRectangle(cornerRadius:14).strokeBorder(.white.opacity(0.15),lineWidth:1))
            }
        }.foregroundColor(.white).accessibilityElement(children:.contain).accessibilityIdentifier("nyc.controller.settings")
    }
    // Touch and controller settings use the same persistent language action.
    // Selecting a language must not replace the panel by changing input mode.
    private var settingsLanguageButtons:some View{
        HStack(spacing:2){
            ForEach(V14Language.allCases,id:\.rawValue){item in
                Button{languageRaw=item.rawValue}label:{
                    Text(item.label).font(.system(size:12,weight:.semibold))
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .frame(maxWidth:.infinity,minHeight:44)
                        .background(language == item ? Color.white.opacity(0.22):Color.clear,in:RoundedRectangle(cornerRadius:6))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                .accessibilityLabel(item.label)
                .accessibilityIdentifier("nyc.settings.language."+item.rawValue)
                .accessibilityAddTraits(language == item ? .isSelected:[])
            }
        }.padding(3).frame(width:158)
         .background(Color.white.opacity(0.08),in:RoundedRectangle(cornerRadius:9))
         .accessibilityElement(children:.contain).accessibilityIdentifier("nyc.settings.language")
    }
    private var settingsPanel:some View {
        ZStack {
            Color.black.opacity(0.72).ignoresSafeArea()
            VStack(alignment:.leading,spacing:8) {
                HStack {
                    VStack(alignment:.leading,spacing:2){
                        Text(tr("NYC SETTINGS")).font(.system(size:16,weight:.bold))
                            .lineLimit(1).minimumScaleFactor(0.65)
                            .accessibilityAddTraits(.isHeader).accessibilityIdentifier("nyc.settings.title")
                        Text(V12RuntimeComposition.candidateEnabled ? "V14 CANDIDATE":"LEGACY").font(.caption2).foregroundColor(.secondary)
                    }
                    Spacer(minLength:4)
                    settingsLanguageButtons.layoutPriority(2)
                    Button{settingsOpen=false}label:{Image(systemName:"xmark").frame(width:44,height:44)}
                        .accessibilityLabel(tr("Close settings")).accessibilityIdentifier("nyc.settings.close")
                }
                ScrollViewReader{reader in
                ScrollView{
                    VStack(alignment:.leading,spacing:6){
                        if controllerModeActive{
                            Text(tr("Controller quick menu")).font(.caption.bold())
                            ForEach(controllerQuickTitles.indices,id:\.self){i in
                                settingsAction(controllerQuickTitles[i],icon:controllerMenuItem==i ? "arrowtriangle.right.fill":"circle"){performControllerQuick(i)}
                                    .background(controllerMenuItem==i ? Color.yellow.opacity(0.20):Color.clear,in:RoundedRectangle(cornerRadius:8))
                                    .id("controller-menu-\(i)")
                                    .accessibilityIdentifier("nyc.controller.menu.\(i)")
                                    .accessibilityAddTraits(controllerMenuItem==i ? .isSelected:[])
                            }
                            Text(language == .simplifiedChinese ? "方向键选择 · A 确认/切换 · LB/RB 调整数值 · B 返回":"D-pad select · A confirm/cycle · LB/RB adjust values · B back").font(.caption2).foregroundColor(.secondary)
                            if !controllerHapticResult.isEmpty{Text(controllerHapticResult).font(.caption2).accessibilityIdentifier("nyc.controller.hapticTest")}
                            if controllerDiagnostics{controllerDiagnosticsPanel}
                        }
                        if !controllerModeActive{
                        if V12RuntimeComposition.optInAvailable {
                            settingsAction(candidateNextLaunch ? "Use legacy on next launch":"Use V14 candidate on next launch",icon:"arrow.triangle.2.circlepath"){
                                candidateNextLaunch.toggle()
                                UserDefaults.standard.set(candidateNextLaunch,forKey:V12RuntimeSelection.preferenceKey)
                                model.status="Runtime preference saved; close and reopen the app to apply"
                                settingsOpen=false
                            }.accessibilityIdentifier("nyc.runtime.nextLaunch")
                        }
                        if V12RuntimeComposition.candidateEnabled{
                             settingsAction(language == .simplifiedChinese ? "城市活动":"City activities",icon:"location.north.circle"){
                                 openCityPlay()
                             }.accessibilityIdentifier("nyc.settings.cityPlay")
                             settingsAction("Photo mode",icon:"camera"){settingsOpen=false;resetInput(cancel:true);photoMode=true}.accessibilityIdentifier("nyc.settings.photo")
                         }
                        settingsAction("Resume saved observer",icon:"arrow.clockwise"){
                            settingsOpen=false;resetInput(cancel:true);model.requestRestart(resume:true,perform:restart)
                        }.disabled(model.retiring || !NYCV8PreviewModel.hasSavedObserver())
                         .accessibilityIdentifier("nyc.settings.resumeObserver")
                        settingsAction("Restart from origin",icon:"location"){
                            settingsOpen=false;resetInput(cancel:true);model.requestRestart(resume:false,perform:restart)
                        }.disabled(model.retiring)
                        settingsAction(model.deviceRecording ? "Stop & export device QA":"Start device QA recording",icon:"waveform.path.ecg"){
                            settingsOpen=false
                            if model.deviceRecording{model.stopDeviceRecording();beginBlackboxExport()}
                            else{model.startDeviceRecording()}
                        }.accessibilityIdentifier("nyc.qa.record")
                        settingsAction("Export black box",icon:"square.and.arrow.up"){
                            settingsOpen=false;beginBlackboxExport()
                        }
                         settingsAction(model.soundLabel,icon:"speaker.wave.2"){model.toggleSound()}
                        Picker(tr("Vehicle type"),selection:$paintVehicle){
                            ForEach(V14PaintVehicle.allCases,id:\.rawValue){item in Text(tr(item.label)).tag(item)}
                        }.pickerStyle(.segmented).accessibilityIdentifier("nyc.settings.paintMode")
                        Picker(tr("Vehicle paint"),selection:Binding(get:{model.vehiclePaints[paintVehicle]},set:{model.setVehiclePaint($0,mode:paintVehicle)})){
                            ForEach(V14VehiclePaint.allCases,id:\.rawValue){item in Text(tr(item.label)).tag(item)}
                        }.accessibilityIdentifier("nyc.settings.paint")
                        Toggle(tr("Music"),isOn:$musicEnabled).accessibilityIdentifier("nyc.settings.music")
                        Text(tr("Effects volume")).font(.caption)
                        Slider(value:$effectsVolume,in:0...1).accessibilityLabel(tr("Effects volume")).accessibilityIdentifier("nyc.settings.effectsVolume")
                        Text(tr("Music volume")).font(.caption)
                        Slider(value:$musicVolume,in:0...1).accessibilityLabel(tr("Music volume")).accessibilityIdentifier("nyc.settings.musicVolume")
                        settingsAction(model.vehicleHapticsEnabled ? "Vehicle haptics: On":"Vehicle haptics: Off",icon:"waveform"){model.toggleVehicleHaptics()}.accessibilityIdentifier("nyc.settings.vehicleHaptics")
                        settingsAction(diagnostics ? "Hide diagnostics":"Show diagnostics",icon:"list.bullet.rectangle"){diagnostics.toggle();settingsOpen=false}
                        settingsAction("Trim cache",icon:"memorychip"){model.requestTrim();settingsOpen=false}
                        Text(tr("Performance · applies on resume")).font(.caption).foregroundColor(.secondary)
                        ForEach(V13PerformanceProfile.allCases,id:\.rawValue){option in
                            settingsAction(option.label,icon:performanceSettings.profile==option ? "checkmark.circle.fill":"circle"){
                                performanceSettings.profile=option;applyPerformanceSettings()
                            }.accessibilityIdentifier("nyc.perf.profile."+option.rawValue)
                        }
                        if performanceSettings.profile == .custom{
                            Picker(tr("FPS limit"),selection:$performanceSettings.customFPS){
                                Text("30 FPS").tag(30);Text(tr("60 FPS adaptive")).tag(60)
                            }.pickerStyle(.segmented).accessibilityIdentifier("nyc.perf.fps")
                            Stepper(language == .simplifiedChinese ? "流式加载并发数：\(performanceSettings.customAdmissions)":"Stream admissions: \(performanceSettings.customAdmissions)",value:$performanceSettings.customAdmissions,in:2...6)
                                .accessibilityIdentifier("nyc.perf.admissions")
                            Toggle(tr("Allow expanded cache"),isOn:$performanceSettings.customExpansion)
                                .accessibilityIdentifier("nyc.perf.expansion")
                            Text(tr("Optional render scale")).font(.caption2)
                            Picker(tr("Render scale"),selection:Binding(get:{performanceSettings.customRenderScale ?? 100},set:{performanceSettings.customRenderScale=$0})){
                                Text("100%").tag(100);Text("85%").tag(85);Text("70%").tag(70)
                            }.pickerStyle(.segmented).accessibilityIdentifier("nyc.perf.scale")
                            Text(tr("Optional shadow resolution")).font(.caption2)
                            Picker(tr("Shadow resolution"),selection:Binding(get:{performanceSettings.customShadowSize ?? 2048},set:{performanceSettings.customShadowSize=$0})){
                                Text("2048").tag(2048);Text("1024").tag(1024)
                            }.pickerStyle(.segmented).accessibilityIdentifier("nyc.perf.shadows")
                        }
                        Text(language == .simplifiedChinese ? "请求上限：\(performanceSettings.requestedFPS) FPS · 实际上限：\(model.frameGovernor.snapshot().targetFPS) FPS":"Requested cap: \(performanceSettings.requestedFPS) FPS · last applied: \(model.frameGovernor.snapshot().targetFPS) FPS")
                            .font(.caption2).foregroundColor(.secondary)
                        Text(tr("Safety limits always apply. Only explicit Custom selections reduce resolution or shadows."))
                            .font(.caption2).foregroundColor(.secondary)
                        settingsAction("Reset performance defaults",icon:"arrow.counterclockwise"){
                            performanceSettings=V13PerformanceSettings();applyPerformanceSettings()
                        }.accessibilityIdentifier("nyc.perf.reset")
                        Text(tr("World cache preference · restart to apply")).font(.caption).foregroundColor(.secondary)
                        ForEach(V10CacheProfile.allCases,id:\.rawValue){option in
                            settingsAction(option.label,icon:profile==option ? "checkmark.circle.fill":"circle"){
                                profile=option;UserDefaults.standard.set(option.rawValue,forKey:V10CacheProfile.key)
                            }
                        }
                        }
                    }
                    .frame(maxWidth:.infinity,alignment:.leading)
                    // Keep a real scroll drag area beside full-width controls.
                    .padding(.trailing,16)
                    .contentShape(Rectangle())
                }
                .accessibilityIdentifier("nyc.settings.scroll")
                .onChange(of:controllerMenuItem){index in
                    controllerRestartConfirm=nil
                    if controllerModeActive{reader.scrollTo("controller-menu-\(index)",anchor:.center)}
                }
                }
            }.padding(12).frame(maxWidth:440).background(.black.opacity(0.94),in:RoundedRectangle(cornerRadius:18))
             .padding(12).foregroundColor(.white)
             .accessibilityElement(children:.contain).accessibilityIdentifier("nyc.settings.panel")
        }
    }
    private func applyPerformanceSettings(){
        performanceSettings.save();model.frameGovernor.setSettings(performanceSettings)
    }
    private func settingsAction(_ title:String,icon:String,action:@escaping()->Void)->some View {
        Button(action:action){
            HStack{Image(systemName:icon).frame(width:24);Text(tr(title)).font(.system(size:13,weight:.medium));Spacer()}
                .padding(.horizontal,10).frame(minHeight:44).background(Color.white.opacity(0.09),in:RoundedRectangle(cornerRadius:8)).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(title)
    }
    private func modeButton(_ candidate:V10MobilityMode,selected:Bool,pending:Bool,action:@escaping()->Void)->some View {
        Button(action:action){
            ZStack{
                RoundedRectangle(cornerRadius:11).fill(selected ? Color.yellow:Color.clear)
                if pending{RoundedRectangle(cornerRadius:11).strokeBorder(Color.yellow,lineWidth:1.5)}
                if pending{ProgressView().tint(.yellow).scaleEffect(0.8)}
                else{Image(systemName:candidate.icon).font(.system(size:17,weight:.semibold)).foregroundColor(selected ? .black:.white)}
            }.frame(width:44,height:44)
        }.buttonStyle(V10HUDButtonStyle()).accessibilityLabel(tr(candidate.label))
         .accessibilityIdentifier("nyc.mode."+candidate.rawValue)
         .accessibilityValue(selected ? "Selected":pending ? "Pending":model.rejectedMode==candidate ? "Rejected: "+model.mobilityStatus:"Available")
         .animation(V10HUDMotion.selection(reduced),value:selected)
         .disabled(model.indoorTitle != nil || (rideMode==3 && model.altitude>1 && !selected))
    }
    private var controllerQuickTitles:[String]{["Resume game","Photo mode",model.soundLabel,model.vehicleHapticsEnabled ? "Vehicle haptics: On":"Vehicle haptics: Off","Time & weather","Open map","Controller diagnostics",
        tr("Gyro camera")+" · "+(novaGyro ? "ON":"OFF"),tr("Camera sensitivity")+" · "+String(format:"%.1f×",novaCameraGain),
        tr("Invert vertical look")+" · "+(novaInvertY ? "ON":"OFF"),
        language == .simplifiedChinese ? "手柄震动测试":"Controller vibration test",
        tr("Language")+" · "+language.label,
        tr("Vehicle type")+" · "+tr(paintVehicle.label),
        tr("Vehicle paint")+" · "+tr(model.vehiclePaints[paintVehicle].label),
        tr("Music")+" · "+(musicEnabled ? "ON":"OFF"),
        tr("Effects volume")+" · "+String(Int((effectsVolume.isFinite ? max(0,min(1,effectsVolume)):0)*100))+"%",
        tr("Music volume")+" · "+String(Int((musicVolume.isFinite ? max(0,min(1,musicVolume)):0)*100))+"%",
        tr("Performance · applies on resume")+" · "+tr(performanceSettings.profile.label),
        tr("World cache preference · restart to apply")+" · "+tr(profile.label),
        diagnostics ? tr("Hide diagnostics"):tr("Show diagnostics"),
        tr("FPS limit")+" · "+String(performanceSettings.customFPS),
        tr("Stream admissions")+" · "+String(performanceSettings.customAdmissions),
        tr("Allow expanded cache")+" · "+(performanceSettings.customExpansion ? "ON":"OFF"),
        tr("Render scale")+" · "+String(performanceSettings.customRenderScale ?? 100)+"%",
        tr("Shadow resolution")+" · "+String(performanceSettings.customShadowSize ?? 2048),
        tr("Reset performance defaults"),
        tr("Trim cache"),
        candidateNextLaunch ? tr("Use legacy on next launch"):tr("Use V14 candidate on next launch"),
        (controllerRestartConfirm==28 ? "A ✓ · ":"")+tr("Resume saved observer"),
        (controllerRestartConfirm==29 ? "A ✓ · ":"")+tr("Restart from origin"),
        tr(model.deviceRecording ? "Stop & export device QA":"Start device QA recording"),
        tr("Export black box"),
        (language == .simplifiedChinese ? "左摇杆死区":"Left stick dead zone")+" · "+novaPercent(novaLeftDead),
        (language == .simplifiedChinese ? "右摇杆死区":"Right stick dead zone")+" · "+novaPercent(novaRightDead),
        (language == .simplifiedChinese ? "扳机死区":"Trigger dead zone")+" · "+novaPercent(novaTriggerDead),
        (language == .simplifiedChinese ? "转向响应":"Steering response")+" · "+novaCurve(novaSteerPower),
        (language == .simplifiedChinese ? "视角响应":"Look response")+" · "+novaCurve(novaLookPower),
        (language == .simplifiedChinese ? "扳机响应":"Trigger response")+" · "+novaCurve(novaTriggerPower),
        (language == .simplifiedChinese ? "短行程扳机":"Short travel triggers")+" · "+(novaShortTravel ? "ON":"OFF"),
        language == .simplifiedChinese ? "清空扳机峰值":"Reset trigger peaks",
        language == .simplifiedChinese ? "恢复默认输入调校":"Reset input tuning",
        "LT · "+novaTravelLabel(novaLTShort),"RT · "+novaTravelLabel(novaRTShort),
        "LT MAX · "+novaPercent(novaLTLimit),"RT MAX · "+novaPercent(novaRTLimit),
        "L4 · "+(novaButtonAudit.observations["L4"] ?? "—"),
        "R4 · "+(novaButtonAudit.observations["R4"] ?? "—"),
        (language == .simplifiedChinese ? "截图键":"Capture key")+" · "+(novaButtonAudit.observations["Capture"] ?? "—"),
        (language == .simplifiedChinese ? "清除检测记录":"Clear audit")]+novaMappingTitles+novaAdvancedTitles+novaSceneTitles+novaHardwareTitles+[language == .simplifiedChinese ? "城市活动":"City activities"]}
    private var novaHardwareTitles:[String]{
        let zh=language == .simplifiedChinese
        return ["L4 · "+novaRearLabel(novaRearLeft),"R4 · "+novaRearLabel(novaRearRight),
                (zh ? "延展路感":"Sustained road feel")+" · "+(novaSustainedFeel ? "ON":"OFF"),
                zh ? "左握把震动测试":"Left handle test",zh ? "右握把震动测试":"Right handle test"]
    }
    private var novaMappingTitles:[String]{
        let actions=language == .simplifiedChinese ? ["互动","下车","换挡/回正","视角","摄影","回正"]:["Interact","Exit","Gear/Center","View","Photo","Center"]
        return V14NovaMapping.labels.indices.map{i in V14NovaMapping.labels[i]+" → "+actions[novaMapping.order[i]]}+[language == .simplifiedChinese ? "恢复默认键位":"Reset mapping"]
    }
    private var novaAdvancedTitles:[String]{
        [language == .simplifiedChinese ? "摇杆中心与圆周校准":"Stick center & sweep calibration",
         (language == .simplifiedChinese ? "清除校准":"Clear calibration")+(novaCalibrationActive ? " · ✓":""),
         language == .simplifiedChinese ? "重置采样统计":"Reset poll statistics",
         (language == .simplifiedChinese ? "载具路感":"Road feel")+" · "+(novaRoadEnabled ? "ON":"OFF"),
         (language == .simplifiedChinese ? "震动强度":"Rumble strength")+" · "+novaPercent(novaRumbleStrength),
         (language == .simplifiedChinese ? "灯光联动":"Controller light")+" · "+(novaLightEnabled ? "ON":"OFF"),
         language == .simplifiedChinese ? "事件输入通道":"Event input channel"]
    }
    private func stopControllerMotion(){
        if let old=gyroMotion,old.sensorsRequireManualActivation{old.sensorsActive=false}
        gyroMotion=nil;gyroFilter.reset()
        if gyroReady{gyroReady=false}
        if gyroReadout != .zero{gyroReadout = .zero}
    }
    private func controllerGyro(_ controller:GCController,active:Bool,dt:Double)->SIMD2<Double>{
        let motion=controller.motion
        let supported=motion?.hasRotationRate==true
        if supported != gyroAvailable{gyroAvailable=supported}
        guard novaGyro,active,let motion,supported else{
            if gyroMotion != nil{stopControllerMotion()}
            return .zero
        }
        if gyroMotion !== motion{
            stopControllerMotion()
            gyroMotion=motion
            if motion.sensorsRequireManualActivation{motion.sensorsActive=true}
        }
        let rate=motion.rotationRate
        let filtered=gyroFilter.update(pitch:rate.x,yaw:rate.y,dt:dt)
        if gyroReady != gyroFilter.calibrated{gyroReady=gyroFilter.calibrated}
        if controllerDiagnostics && settingsOpen && gyroReadout != filtered{gyroReadout=filtered}
        return filtered
    }
    private var controllerDiagnosticsPanel:some View{
        VStack(alignment:.leading,spacing:8){
            Text(controllerName.isEmpty ? tr("Controller disconnected"):controllerName).font(.caption.bold())
            Text(controllerCapabilities).font(.caption2).foregroundColor(.secondary)
            Text((language == .simplifiedChinese ? "电量：":"Battery: ")+controllerBatteryText).font(.caption2)
            Text("LT MAX "+novaPercent(controllerPeakLT)+" · RT MAX "+novaPercent(controllerPeakRT)).font(.caption2.monospacedDigit())
            HStack{
                controllerAxis("LS X",value:controllerReadout.lx,signed:true)
                controllerAxis("LS Y",value:controllerReadout.ly,signed:true)
            }
            HStack{
                controllerAxis("RS X",value:controllerReadout.rx,signed:true)
                controllerAxis("RS Y",value:controllerReadout.ry,signed:true)
            }
            HStack{
                controllerAxis("LT",value:controllerReadout.lt,signed:false)
                controllerAxis("RT",value:controllerReadout.rt,signed:false)
            }
            Text(!gyroAvailable ? tr("Controller gyro unavailable"):novaGyro ? (gyroReady ? tr("Gyro ready"):tr("Keep controller still")):tr("Gyro camera")+" · OFF").font(.caption2).accessibilityIdentifier("nyc.controller.gyro")
            if gyroAvailable && novaGyro{Text(String(format:"Gyro X %+.2f · Y %+.2f rad/s",gyroReadout.x,gyroReadout.y)).font(.caption2.monospacedDigit())}
            Text(tr("Detected buttons")+": "+(controllerReadout.pressedNames.isEmpty ? tr("No button pressed"):controllerReadout.pressedNames.joined(separator:" · ")))
                .font(.caption.monospaced()).accessibilityIdentifier("nyc.controller.buttons")
            Text(language == .simplifiedChinese ? "背键若已映射，按下时应显示对应标准键。检测页不会向载具传递油门或转向。":"Mapped paddles appear as their standard buttons. Diagnostics never send throttle or steering to the vehicle.").font(.caption2).foregroundColor(.secondary)
        }.padding(10).background(.white.opacity(0.07),in:RoundedRectangle(cornerRadius:10)).accessibilityIdentifier("nyc.controller.diagnostics")
    }
    private func controllerAxis(_ name:String,value:Double,signed:Bool)->some View{
        VStack(alignment:.leading,spacing:3){
            HStack{Text(name);Spacer();Text(String(format:"%+.2f",value)).monospacedDigit()}
                .font(.caption2)
            ProgressView(value:signed ? (value+1)*0.5:value).tint(.yellow)
        }.frame(maxWidth:.infinity)
    }
    private func controllerCycle<T:Equatable>(_ values:[T],current:T,delta:Int)->T{
        guard !values.isEmpty else{return current}
        let index=values.firstIndex(of:current) ?? 0
        return values[(index+delta+values.count)%values.count]
    }
    private func adjustControllerQuick(_ item:Int,delta:Int){
        guard delta == 1 || delta == -1 else{return}
        switch item{
        case 11:languageRaw=controllerCycle(V14Language.allCases,current:language,delta:delta).rawValue
        case 12:paintVehicle=controllerCycle(V14PaintVehicle.allCases,current:paintVehicle,delta:delta)
        case 13:model.setVehiclePaint(controllerCycle(V14VehiclePaint.allCases,current:model.vehiclePaints[paintVehicle],delta:delta),mode:paintVehicle)
        case 15:effectsVolume=max(0,min(1,(effectsVolume.isFinite ? effectsVolume:0)+Double(delta)*0.1))
        case 16:musicVolume=max(0,min(1,(musicVolume.isFinite ? musicVolume:0)+Double(delta)*0.1))
        case 17:performanceSettings.profile=controllerCycle(V13PerformanceProfile.allCases,current:performanceSettings.profile,delta:delta);applyPerformanceSettings()
        case 18:profile=controllerCycle(V10CacheProfile.allCases,current:profile,delta:delta);UserDefaults.standard.set(profile.rawValue,forKey:V10CacheProfile.key)
        case 20:guard performanceSettings.profile == .custom else{return};performanceSettings.customFPS=controllerCycle([30,60],current:performanceSettings.customFPS,delta:delta);applyPerformanceSettings()
        case 21:guard performanceSettings.profile == .custom else{return};performanceSettings.customAdmissions=max(2,min(6,performanceSettings.customAdmissions+delta));applyPerformanceSettings()
        case 23:guard performanceSettings.profile == .custom else{return};performanceSettings.customRenderScale=controllerCycle([100,85,70],current:performanceSettings.customRenderScale ?? 100,delta:delta);applyPerformanceSettings()
        case 24:guard performanceSettings.profile == .custom else{return};performanceSettings.customShadowSize=controllerCycle([2048,1024],current:performanceSettings.customShadowSize ?? 2048,delta:delta);applyPerformanceSettings()
        case 32:novaLeftDead=max(0.04,min(0.25,V14NovaTuning.bounded(novaLeftDead,0.12,0.04,0.25)+Double(delta)*0.01));resetNovaInput()
        case 33:novaRightDead=max(0.04,min(0.25,V14NovaTuning.bounded(novaRightDead,0.12,0.04,0.25)+Double(delta)*0.01));resetNovaInput()
        case 34:novaTriggerDead=max(0.02,min(0.20,V14NovaTuning.bounded(novaTriggerDead,0.05,0.02,0.20)+Double(delta)*0.01));resetNovaInput()
        case 35:novaSteerPower=controllerCycle([0.7,1.0,1.6],current:novaSteerPower,delta:delta);resetNovaInput()
        case 36:novaLookPower=controllerCycle([0.7,1.0,1.6],current:novaLookPower,delta:delta);resetNovaInput()
        case 37:novaTriggerPower=controllerCycle([0.7,1.0,1.6],current:novaTriggerPower,delta:delta);resetNovaInput()
        case 41:novaLTShort=controllerCycle([0,1,2],current:novaLTShort,delta:delta);resetNovaInput()
        case 42:novaRTShort=controllerCycle([0,1,2],current:novaRTShort,delta:delta);resetNovaInput()
        case 43:novaLTLimit=max(0.35,min(1,V14NovaTuning.bounded(novaLTLimit,1,0.35,1)+Double(delta)*0.05));resetNovaInput()
        case 44:novaRTLimit=max(0.35,min(1,V14NovaTuning.bounded(novaRTLimit,1,0.35,1)+Double(delta)*0.05));resetNovaInput()
        case 49...54:
            var mapping=novaMapping;let physical=item-49
            mapping.assign(physical:physical,logical:(mapping.order[physical]+delta+6)%6)
            novaMappingStored=mapping.stored;resetNovaInput()
        case 60:novaRumbleStrength=max(0,min(1,V14NovaTuning.bounded(novaRumbleStrength,0.7,0,1)+Double(delta)*0.1))
        case 63:novaSceneIndex=(novaSceneIndex+7+delta)%7
        case 68:guard novaRearLeftAvailable else{return};novaRearLeft=(max(0,min(6,novaRearLeft))+7+delta)%7;resetNovaInput()
        case 69:guard novaRearRightAvailable else{return};novaRearRight=(max(0,min(6,novaRearRight))+7+delta)%7;resetNovaInput()
        case 64...66:
            var profiles=novaScenes;profiles.step(scene:novaSceneIndex,axis:item-64,delta:delta)
            novaSceneStored=profiles.stored;resetNovaInput()
        default:break
        }
    }
    private func performControllerQuick(_ item:Int){
        switch item{
        case 0:settingsOpen=false
        case 73:if V12RuntimeComposition.candidateEnabled{openCityPlay()}
        case 1:if V12RuntimeComposition.candidateEnabled{settingsOpen=false;resetInput(cancel:true);photoMode=true}
        case 2:model.toggleSound()
        case 3:model.toggleVehicleHaptics()
        case 4:settingsOpen=false;controllerWeatherItem=0;environmentOpen=true
        case 5:settingsOpen=false;openMap()
        case 6:controllerDiagnostics.toggle()
        case 7:novaGyro.toggle();stopControllerMotion()
        case 8:novaCameraGain=novaCameraGain<0.8 ? 1.0:novaCameraGain<1.2 ? 1.4:0.6
        case 9:novaInvertY.toggle()
        case 10:
            if let controller=GCController.controllers().first(where:{ObjectIdentifier($0)==controllerIdentity}){
                controllerHapticResult=model.testControllerHaptics(controller)
            }else{controllerHapticResult="Controller disconnected"}
        case 11,12,13,15,16,17,18:adjustControllerQuick(item,delta:1)
        case 14:musicEnabled.toggle()
        case 19:diagnostics.toggle();settingsOpen=false
        case 20,21,23,24,32...37,41...44:adjustControllerQuick(item,delta:1)
        case 38:novaShortTravel.toggle();resetNovaInput()
        case 39:controllerPeakLT=0;controllerPeakRT=0
        case 40:
            novaLeftDead=0.12;novaRightDead=0.12;novaTriggerDead=0.05
            novaSteerPower=1;novaLookPower=1;novaTriggerPower=1;novaShortTravel=false
            novaLTLimit=1;novaRTLimit=1;novaLTShort=0;novaRTShort=0
            resetNovaInput()
        case 45,46,47:
            resetNovaInput()
            novaButtonAudit.begin(["L4","R4","Capture"][item-45],now:ProcessInfo.processInfo.systemUptime)
        case 48:novaButtonAudit=V14NovaButtonAudit()
        case 49...54,60:adjustControllerQuick(item,delta:1)
        case 55:novaMappingStored="";resetNovaInput()
        case 56:resetNovaInput();novaCalibrationRun.begin(now:ProcessInfo.processInfo.systemUptime)
        case 57:novaCalibrationStored="";novaCalibrationProfile="";loadNovaCalibration();resetNovaInput()
        case 58:model.novaTiming=V14NovaTiming();novaTimingText="—"
        case 59:novaRoadEnabled.toggle()
        case 61:novaLightEnabled.toggle();if !novaLightEnabled{model.restoreNovaLight()}
        case 62:controllerDiagnostics.toggle()
        case 63...66:adjustControllerQuick(item,delta:1)
        case 67:novaSceneStored="";resetNovaInput()
        case 68,69:adjustControllerQuick(item,delta:1)
        case 70:novaSustainedFeel.toggle()
        case 71,72:
            if let controller=GCController.controllers().first(where:{ObjectIdentifier($0)==controllerIdentity}){
                controllerHapticResult=model.testControllerHaptics(controller,locality:item==71 ? .leftHandle:.rightHandle)
            }else{controllerHapticResult="Controller disconnected"}
        case 22:if performanceSettings.profile == .custom{performanceSettings.customExpansion.toggle();applyPerformanceSettings()}
        case 25:performanceSettings=V13PerformanceSettings();applyPerformanceSettings()
        case 26:model.requestTrim();settingsOpen=false
        case 27:
            if V12RuntimeComposition.optInAvailable{candidateNextLaunch.toggle();UserDefaults.standard.set(candidateNextLaunch,forKey:V12RuntimeSelection.preferenceKey);settingsOpen=false}
        case 28,29:
            guard !model.retiring,item==29 || NYCV8PreviewModel.hasSavedObserver() else{return}
            guard controllerRestartConfirm==item else{controllerRestartConfirm=item;return}
            controllerRestartConfirm=nil;settingsOpen=false;resetInput(cancel:true);model.requestRestart(resume:item==28,perform:restart)
        case 30:
            settingsOpen=false
            if model.deviceRecording{model.stopDeviceRecording();beginBlackboxExport()}
            else{model.startDeviceRecording()}
        case 31:
            settingsOpen=false;beginBlackboxExport()
        default:break
        }
    }
    @State private var externalPadOwner:V15ExternalMobilityOwner?
    @State private var externalPadArmed=false
    @State private var externalReturnHeld=false
    private func pollGameController(){
        let now=ProcessInfo.processInfo.systemUptime,dt=max(0,min(0.05,lastControllerTime.map{now-$0} ?? 0))
        lastControllerTime=now
        let mobilitySnapshot=model.inputSnapshot()
        let currentExternal=mobilitySnapshot.externalOwner
        if externalPadOwner != currentExternal{
            externalPadOwner=currentExternal;externalPadArmed=false;externalReturnHeld=true
            controllerEdges.reset();model.resetNovaEvents();controllerAnalogGate.reset()
            rideHold.reset();model.releaseController()
            controllerWakeArmed=false
        }
        let available=GCController.controllers().filter{$0.extendedGamepad != nil}
        // Keep the same connected input owner if another controller joins.
        guard let controller=available.first(where:{ObjectIdentifier($0)==controllerIdentity}) ?? available.first,
              let pad=controller.extendedGamepad,phase == .active,!model.retiring else{
            cityPadGate.reset();indoorGuide.resetPad();externalPadArmed=false
            if controllerIdentity != nil{retail.resetController();model.releaseController();model.stopControllerTest();controllerIdentity=nil;controllerHapticResult=""}
            model.detachNovaEvents();model.restoreNovaLight();novaLastContext=nil;novaLightAvailable=false;novaRearLeftAvailable=false;novaRearRightAvailable=false;novaActuatorText="—"
            if wheelController{closeRideWheel()}
            rideHold.reset()
            controllerModeActive=false;controllerWakeArmed=false
            if controllerBatteryText != "—"{controllerBatteryText="—"}
            if !controllerCapabilities.isEmpty{controllerCapabilities=""}
            if novaButtonAudit.target != nil{novaButtonAudit.cancel()}
            if novaCalibrationRun.stage != 0{novaCalibrationRun=V14NovaCalibrationRun()}
            model.novaTiming=V14NovaTiming()
            if !novaActiveProfile.isEmpty{novaActiveProfile="";loadNovaCalibration()}
            controllerEdges.reset();model.resetNovaEvents();controllerAnalogGate.reset();controllerReadout=V14PadReadout();model.setVehicleHapticController(nil)
            if controllerConnected{controllerConnected=false;controllerName=""}
            stopControllerMotion();gyroAvailable=false
            return
        }
        let identity=ObjectIdentifier(controller)
        if controllerIdentity != identity{
            externalPadArmed=false
            if wheelController{closeRideWheel()}
            rideHold.reset()
            cityPadGate.reset();indoorGuide.resetPad()
            retail.resetController()
            model.releaseController();model.stopControllerTest();controllerHapticResult="";controllerEdges.reset();model.resetNovaEvents();controllerAnalogGate.reset();controllerIdentity=identity
            controllerMode=mode;controllerModeActive=false;controllerWakeArmed=false;controllerCapabilityTime=0;controllerPeakLT=0;controllerPeakRT=0;novaButtonAudit=V14NovaButtonAudit();novaPhysicalKeys="";stopControllerMotion()
            model.novaTiming=V14NovaTiming();novaTimingText="—";novaCalibrationRun=V14NovaCalibrationRun()
            novaActiveProfile=(controller.vendorName ?? "Gamepad")+"|"+controller.productCategory;loadNovaCalibration()
            controller.handlerQueue = .main;model.attachNovaEvents(pad);novaLastContext=nil
        }
        let interrupted=model.novaTiming.sample(now)
        if interrupted{
            externalPadArmed=false
            if wheelController{closeRideWheel()}
            rideHold.reset()
            cityPadGate.reset();indoorGuide.resetPad()
            retail.resetController();model.releaseController();controllerEdges.reset();model.resetNovaEvents();controllerAnalogGate.reset();stopControllerMotion()
        }
        let name=controller.vendorName ?? "Gamepad"
        if !controllerConnected || controllerName != name{controllerConnected=true;controllerName=name}
        var held=V14PadButtons()
        for (key,pressed) in [(V14PadButtons.a,pad.buttonA.isPressed),(.b,pad.buttonB.isPressed),(.x,pad.buttonX.isPressed),(.y,pad.buttonY.isPressed),
                              (.lb,pad.leftShoulder.isPressed),(.rb,pad.rightShoulder.isPressed),(.up,pad.dpad.up.isPressed),(.down,pad.dpad.down.isPressed),(.left,pad.dpad.left.isPressed),(.right,pad.dpad.right.isPressed),(.menu,pad.buttonMenu.isPressed),(.options,pad.buttonOptions?.isPressed ?? false),(.ls,pad.leftThumbstickButton?.isPressed ?? false),(.rs,pad.rightThumbstickButton?.isPressed ?? false)] where pressed{held.insert(key)}
        let rearL=independentNovaRear("L4",controller:controller,pad:pad),rearR=independentNovaRear("R4",controller:controller,pad:pad)
        let independent=rearL == nil || rearR == nil || rearL !== rearR
        if novaRearLeftAvailable != (independent && rearL != nil){novaRearLeftAvailable=independent && rearL != nil}
        if novaRearRightAvailable != (independent && rearR != nil){novaRearRightAvailable=independent && rearR != nil}
        if independent && rearL?.isPressed==true{held.insert(.l4)}
        if independent && rearR?.isPressed==true{held.insert(.r4)}
        let raw=V14PadReadout(lx:Double(pad.leftThumbstick.xAxis.value),ly:Double(pad.leftThumbstick.yAxis.value),rx:Double(pad.rightThumbstick.xAxis.value),ry:Double(pad.rightThumbstick.yAxis.value),lt:Double(pad.leftTrigger.value),rt:Double(pad.rightTrigger.value),buttons:held).safe
        if now-controllerCapabilityTime>=1{
            controllerCapabilityTime=now
            if let battery=controller.battery,battery.batteryLevel.isFinite,battery.batteryLevel>=0{
                controllerBatteryText=novaPercent(Double(battery.batteryLevel))
            }else{controllerBatteryText="—"}
            let profileName=pad is GCDualShockGamepad ? "DS4 compatible":controller.productCategory
            novaLightAvailable=controller.light != nil
            let localities=controller.haptics?.supportedLocalities
            novaActuatorText="Default \(localities?.contains(.default)==true ? "✓":"—") · L \(localities?.contains(.leftHandle)==true ? "✓":"—") · R \(localities?.contains(.rightHandle)==true ? "✓":"—")"
            novaEventText="Event keys \(model.novaEventCount)/14 · analog 60 Hz target"
            controllerCapabilities="\(profileName) · \(controller.haptics != nil ? "Haptics":"No haptics") · \(controller.motion?.hasRotationRate == true ? "Gyro":"No gyro")"
            if settingsOpen{
                let stats=model.novaTiming
                novaTimingText=String(format:"Mean %.1f ms · Peak %.1f ms · Gaps %d · N %d",stats.mean*1000,stats.peak*1000,stats.gaps,stats.samples)
            }
        }
        if settingsOpen && consoleGroupIndex==9 && novaCalibrationRun.stage != 0{
            novaCalibrationRun.sample(raw,now:now)
            if novaCalibrationRun.stage==0,let result=novaCalibrationRun.result{saveNovaCalibration(result)}
            controllerEdges.reset();model.resetNovaEvents();controllerAnalogGate.reset();model.releaseController()
            return
        }else if novaCalibrationRun.stage != 0{novaCalibrationRun=V14NovaCalibrationRun()}
        if interrupted{return}
        if cityPlayOpen{
            indoorGuide.resetPad()
            model.releaseController();model.setVehicleHapticController(nil)
            controllerEdges.reset();model.resetNovaEvents();controllerAnalogGate.reset()
            var keys=Set<V15TourPadKey>()
            for (physical,logical) in [(V14PadButtons.up,V15TourPadKey.up),(.down,.down),
                (.left,.left),(.right,.right),(.lb,.lb),(.rb,.rb),(.a,.confirm),
                (.b,.back),(.x,.details),(.y,.walk),(.menu,.rail),(.options,.aerospace)] where held.contains(physical){
                keys.insert(logical)
            }
            let eligible=phase == .active && !cityRailPresented && !touchInputActive && !exportPreparing && !exporting && !exportingPhoto
            if let key=cityPadGate.poll(keys,neutral:held.isEmpty && raw.analogNeutral,eligible:eligible){
                // Only the activity panel receives this edge. Never forward
                // it to gameplay, navigation, settings or the rail lab.
                if !controllerModeActive{enterControllerMode()}
                cityPadPulse=V15TourPadPulse(serial:cityPadPulse.serial &+ 1,key:key)
            }
            return
        }
        cityPadGate.reset()
        if retailOpen{
            indoorGuide.resetPad()
            model.releaseController();model.setVehicleHapticController(nil)
            var buttons=Set<V15RetailButton>()
            if held.contains(.left){buttons.insert(.left)}
            if held.contains(.right){buttons.insert(.right)}
            if held.contains(.up){buttons.insert(.up)}
            if held.contains(.down){buttons.insert(.down)}
            if held.contains(.a){buttons.insert(.confirm)}
            if held.contains(.b){buttons.insert(.back)}
            if held.contains(.x){buttons.insert(.remove)}
            retail.setModalEligible(retailModalEligible,epoch:model.journal.scope())
            retail.poll(buttons,eligible:retailModalEligible && !touchInputActive)
            controllerEdges.reset();model.resetNovaEvents();controllerAnalogGate.reset();return
        }
        let inputContext:V14PadContext=exportPreparing || exporting || exportingPhoto ? .blocked:mapOpen ? .map:settingsOpen ? .settings:environmentOpen ? .environment:photoMode ? .photo:model.requestedMode != nil || paused ? .blocked:.gameplay
        if novaLastContext != inputContext{model.resetNovaEvents();controllerEdges.reset();model.resetNovaEvents();novaLastContext=inputContext}
        let tuning=novaScenes.apply(novaTuning,mode:mode,photo:inputContext == .photo)
        let calibrated=novaCalibrationActive ? novaCalibration.correct(raw):raw
        let input=(inputContext == .gameplay || inputContext == .photo ? tuning:novaTuning).condition(calibrated,radial:novaCalibrationActive)
        model.updateNovaLight(controller,mode:mode,enabled:novaLightEnabled,active:controllerModeActive && inputContext == .gameplay)
        if settingsOpen && (controllerDiagnostics || consoleGroupIndex>=6){
            if controllerReadout != raw{controllerReadout=raw}
            if raw.lt>controllerPeakLT{controllerPeakLT=raw.lt}
            if raw.rt>controllerPeakRT{controllerPeakRT=raw.rt}
        }
        // Audit is read-only: inspect system-exposed physical button names
        // without changing system gesture ownership or invoking game actions.
        if settingsOpen && consoleGroupIndex==7{
            let pressed=controller.physicalInputProfile.buttons.filter{$0.value.isPressed}.map{$0.key}.sorted()
            let names=pressed.isEmpty ? raw.pressedNames:pressed
            let exposed=controller.physicalInputProfile.buttons.keys.sorted().joined(separator:" · ")
            if novaPhysicalKeys != exposed{novaPhysicalKeys=exposed}
            if novaButtonAudit.target != nil{
                _ = novaButtonAudit.sample(names,now:now)
                controllerEdges.reset();model.resetNovaEvents();controllerAnalogGate.reset();model.releaseController()
                return
            }
        }else if novaButtonAudit.target != nil{novaButtonAudit.cancel()}
        // Route an external owner before legacy action/ride-wheel dispatch.
        // This branch sends only abstract game axes; Batch 03 owns their
        // interpretation and the valid exit/return transaction.
        if let owner=currentExternal{
            controllerEdges.reset();model.resetNovaEvents();rideHold.reset()
            if inputContext != .gameplay || touchInputActive || !fixedTouch.held.isEmpty || rideWheel.open ||
                !model.fixedVehicleControlsCurrent(now:now){
                externalPadArmed=false;externalReturnHeld=true;model.releaseController()
                stopControllerMotion();return
            }
            let returnHeld=input.buttons.contains(.a)
            if returnHeld && !externalReturnHeld && externalPadArmed{
                _ = model.requestFixedVehicleReturn()
            }
            externalReturnHeld=returnHeld
            guard let axes=V15ExternalPadSample.axes(input,requireNeutral:!externalPadArmed) else{
                model.releaseController();return
            }
            let accepted=model.submitParkedVehicleInput(owner:owner,source:.controller,axes:axes)
            externalPadArmed=accepted
            if !accepted{model.releaseController()}
            return
        }
        if !mobilitySnapshot.legacyControlsAllowed{
            externalPadArmed=false;model.releaseController()
            controllerEdges.reset();model.resetNovaEvents();rideHold.reset()
            return
        }
        let edges=model.novaEdges(held:held,poll:controllerEdges.sample(held))
        let neutral=held.isEmpty && input.analogNeutral
        if touchInputActive{if wheelController{closeRideWheel()};rideHold.reset();preferTouch();return}
        if neutral{controllerWakeArmed=true}
        if !controllerModeActive && neutral{_ = controllerAnalogGate.admit(input,context:exportPreparing || exporting || exportingPhoto ? .blocked:mapOpen ? .map:settingsOpen ? .settings:environmentOpen ? .environment:photoMode ? .photo:paused || model.requestedMode != nil ? .blocked:.gameplay)}
        let holdEligible=inputContext == .gameplay && wheelEligible && !model.retiring && (!rideWheel.open || wheelController)
        let leftHeld=held.contains(.left)
        let hold=rideHold.poll(held:leftHeld,now:now,eligible:holdEligible)
        if !controllerModeActive{
            // A stick drifting while the touch settings panel is open must not
            // replace its accessibility tree mid-tap. A deliberate button
            // edge still permits using the controller settings immediately.
            let deliberateWake = !edges.isEmpty || (!settingsOpen && (!input.analogNeutral || leftHeld))
            if controllerWakeArmed && deliberateWake{enterControllerMode()}
            else{stopControllerMotion();return}
        }
        if rideWheel.open && !wheelController{return}
        if holdEligible && (leftHeld || hold != .idle || wheelController){
            model.releaseControls();model.setVehicleHapticController(nil);stopControllerMotion()
            if edges.contains(.b) || edges.contains(.menu) || edges.contains(.options){
                closeRideWheel();return
            }
            switch hold{
            case .opened:openRideWheel(controller:true);rideWheel.aim(x:calibrated.rx,y:calibrated.ry)
            case .holding:if wheelController{rideWheel.aim(x:calibrated.rx,y:calibrated.ry)}
            case .released:
                if wheelController{rideWheel.aim(x:calibrated.rx,y:calibrated.ry);finishRideWheel()}
            case .cancelled:if wheelController{closeRideWheel()}else{resetInput()}
            default:break
            }
            return
        }
        if wheelController{closeRideWheel();return}
        let context:V14PadContext=exportPreparing || exporting || exportingPhoto ? .blocked:mapOpen ? .map:settingsOpen ? .settings:environmentOpen ? .environment:photoMode ? .photo:model.requestedMode != nil || paused ? .blocked:.gameplay
        let indoorRouting=context == .gameplay && walking && model.pavilionMapState != nil &&
            !model.passengerView.aboard && indoorGuide.choices.count>1
        let directionKeys:V14PadButtons=[.left,.right]
        if indoorGuide.pollPad(left:held.contains(.left),right:held.contains(.right),
                              other:!held.subtracting(directionKeys).isEmpty,
                              neutral:held.isEmpty && input.analogNeutral,eligible:indoorRouting){
            updateIndoorGuide()
        }
        // D-pad horizontal input belongs to route selection in these rooms.
        // Do not translate it into a world vehicle selection action.
        let admittedEdges=indoorRouting ? edges.subtracting(directionKeys):edges
        let routedEdges=context == .gameplay ? V14NovaMapping.rear(novaMapping.map(admittedEdges),left:novaRearLeft,right:novaRearRight):admittedEdges
        // The physical hold recognizer owns horizontal vehicle selection.
        // Preserve indoor guide routing and never open on a remapped tap.
        let baseAction=V14PadAction.select(context == .gameplay ? routedEdges.subtracting([.left,.right]):routedEdges,context:context,mode:mode)
        let action:V14PadAction? = baseAction == .close ? .close : context == .map && edges.contains(.up) ? .previousItem : context == .map && edges.contains(.down) ? .nextItem : baseAction
        let analog=controllerAnalogGate.admit(input,context:context)
        let gyro=controllerGyro(controller,active:(analog && (context == .gameplay || context == .photo)) || (context == .settings && controllerDiagnostics),dt:dt)
        let gain=novaCameraGain.isFinite ? max(0.6,min(1.4,novaCameraGain)):1
        let pitchSign=novaInvertY ? -1.0:1.0
        if context != .gameplay{
            model.releaseController();model.setVehicleHapticController(nil)
        }
        switch context{
        case .blocked:return
        case .map:
            if action == .close{closeMap();return}
            let dx=analog ? V13ControllerSample.axis(input.lx)*dt:0
            let dy=analog ? -V13ControllerSample.axis(input.ly)*dt:0
            let zoom=analog ? V13ControllerSample.axis(input.ry)*dt:0
            if dx != 0 || dy != 0 || zoom != 0 || action != nil{
                controllerMapCommand=V14PadMapCommand(serial:controllerMapCommand.serial &+ 1,dx:dx,dy:dy,zoom:zoom,action:action)
            }
            return
        case .settings:
            if action == .close{settingsOpen=false}
            else if edges.contains(.left){stepConsoleGroup(-1);controllerRestartConfirm=nil}
            else if edges.contains(.right){stepConsoleGroup(1);controllerRestartConfirm=nil}
            else if action == .previousItem{controllerMenuItem=(controllerMenuItem+controllerQuickTitles.count-1)%controllerQuickTitles.count;controllerRestartConfirm=nil}
            else if action == .nextItem{controllerMenuItem=(controllerMenuItem+1)%controllerQuickTitles.count;controllerRestartConfirm=nil}
            else if action == .activateItem && consoleItemEnabled(controllerMenuItem){performControllerQuick(controllerMenuItem)}
            else if edges.contains(.lb){adjustControllerQuick(controllerMenuItem,delta:-1)}
            else if edges.contains(.rb){adjustControllerQuick(controllerMenuItem,delta:1)}
            return
        case .environment:
            let times=V9TimeMode.allCases,weathers=V12WeatherMode.allCases,n=times.count+weathers.count
            if action == .close{environmentOpen=false}
            else if action == .previousItem{controllerWeatherItem=(controllerWeatherItem+n-1)%n}
            else if action == .nextItem{controllerWeatherItem=(controllerWeatherItem+1)%n}
            else if action == .activateItem{
                if controllerWeatherItem<times.count{model.setTime(times[controllerWeatherItem])}
                else{model.setWeather(weathers[controllerWeatherItem-times.count])}
                environmentOpen=false
            }
            return
        case .photo:
            if action == .close{model.expirePendingPhoto(now:0,cancel:true);resetInput(cancel:true);photoMode=false}
            else if action == .shutter,!model.photoBusy,model.journal.hasCurrentRenderProof(){model.requestPhoto()}
            else if action == .recenter{model.resetLook()}
            else if edges.contains(.y),let url=model.lastPhotoURL{
                do{photoDocument=V13PNGDocument(data:try Data(contentsOf:url));photoExportError=nil;exportingPhoto=true}
                catch{photoExportError=error.localizedDescription}
            }
            else if analog{model.lookDelta(Float((-V13ControllerSample.axis(input.rx)*1.8-gyro.y)*dt*gain),pitch:Float((V13ControllerSample.axis(input.ry)*1.3+gyro.x)*dt*gain*pitchSign),mode:mode)}
            return
        case .gameplay:break
        }
        model.setVehicleHapticController(controller)
        if let action{
            switch action{
            case .settings:resetInput(cancel:true);controllerMenuItem=0;settingsOpen=true;return
            case .map:openMap();return
            case .gear:model.toggleGear();return
            case .perspective:model.togglePerspective()
            case .recenter:model.resetLook()
            case .photo:if V12RuntimeComposition.candidateEnabled{resetInput(cancel:true);photoMode=true;return}
            case .previousMode,.nextMode:return
            case .confirmMode,.walk,.exitVehicle:
                if let next=V14PadModeSelection.target(action,active:mode,cursor:controllerMode){
                    // A rejected request advances the cycle cursor, but the
                    // active highlight always follows the simulation owner.
                    controllerMode=next
                    if next != mode{
                        if model.indoorTitle != nil || (mode == .helicopter && model.altitude>1){return}
                        resetInput();model.requestMode(next);return
                    }
                }
            case .interact:
                if mode == .walk && (model.passengerView.aboard || model.passengerView.canInteract){
                    resetInput();model.requestPassengerAction();return
                }
                if mode == .walk && retail.station != nil && retailEligible{openRetail();return}
                if mode == .walk{
                    let hints=model.visibleParkingHints(now:now,eligible:true)
                    if let ready=hints.first(where:{model.fixedVehicleReadySlots.contains($0.id)}),
                       model.requestFixedVehicle(ready){return}
                    requestContextualInterior();return
                }
                if mode == .orbit{resetInput();model.requestMode(.walk);return}
            default:break
            }
        }
        guard analog else{model.releaseController();return}
        let shoulder=held.contains(.lb)==held.contains(.rb) ? 0.0:held.contains(.rb) ? 1.0:-1.0
        let look=input.rx
        model.sampleController(.init(x:input.lx,z:-input.ly,gas:input.rt,brake:input.lt,look:abs(look)>0.12 ? look:shoulder,pitch:input.ry*pitchSign,cameraGain:gain,gyroYaw:gyro.y,gyroPitch:gyro.x*pitchSign),dt:dt,mode:mode)
    }
    private func updateIndoorGuide(){indoorGuide.update(state:model.pavilionMapState,completed:map.profile.pavilionActivities,basket:retail.basketUnits)}
    private func requestContextualInterior(){
        guard !paused,!photoMode,!environmentOpen,!rideWheel.open,walking,
              !model.retiring,model.requestedMode==nil,
              !model.passengerView.aboard,model.inputSnapshot().legacyControlsAllowed
        else{return}
        resetInput()
        if let sample=model.qualifiedCare{
            guard !paused,!photoMode,!environmentOpen,walking,model.requestedMode==nil,
                  let state=model.pavilionMapState,
                  V15CareAccess.near(room:state.room.rawValue,layout:state.sourceLayout,x:state.x,z:state.z,hospitalRoom:state.hospitalRoom) else{return}
            cityPlay.recoverCare(sample,epoch:model.journal.scope())
        }else if let state=model.pavilionMapState,case .court(let action)=state.interaction{
            guard let evidence=model.qualifiedCourt,evidence.action==action,evidence.fresh(now:ProcessInfo.processInfo.systemUptime,epoch:model.journal.scope()),!paused else{return}
            model.requestInteriorAction(lodgingToken:action.token)
        }else if let state=model.pavilionMapState,case .hospital(let action)=state.interaction{
            guard let evidence=model.qualifiedHospital,evidence.action==action,evidence.fresh(now:ProcessInfo.processInfo.systemUptime,epoch:model.journal.scope()),!paused else{return}
            model.requestInteriorAction(lodgingToken:action.token)
        }else if let state=model.pavilionMapState,case .lodging(let action)=state.interaction{
            guard let evidence=model.qualifiedLodging,evidence.action==action,
                  evidence.fresh(now:ProcessInfo.processInfo.systemUptime,epoch:model.journal.scope()) else{return}
            model.requestInteriorAction(lodgingToken:action.token)
        }else if model.indoorRoom==nil,let evidence=model.qualifiedRetailEntrance{
            guard evidence.fresh(now:ProcessInfo.processInfo.systemUptime,epoch:model.journal.scope()) else{return}
            model.requestInteriorAction(portalID:evidence.portal.id)
        }else{model.requestInteriorAction()}
    }
    private func openRetail(){
        guard retail.begin(eligible:retailEligible) else{return}
        resetInput(cancel:true);model.journal.setSurfacePaused(true)
    }
    private func closeRetail(){retail.close();resetInput(cancel:true)}
    private func openCityPlay(){
        resetInput(cancel:true);settingsOpen=false;cityRailPresented=false
        cityPadGate.reset()
        model.journal.setSurfacePaused(true);cityPlayOpen=true
    }
    private func closeCityPlay(){
        resetInput(cancel:true);cityPlayOpen=false;cityRailPresented=false
        cityPadGate.reset()
        model.journal.setSurfacePaused(phase != .active || settingsOpen || mapOpen || exportPreparing || exporting || exportingPhoto)
    }
    private func openMap(explorationWalk:Bool=false){
        if !mapOpen{
            fixedVehicleMapSnapshot=model.captureFixedVehicleMap(now:ProcessInfo.processInfo.systemUptime)
        }
        startExplorationWalk=explorationWalk
        resetInput(cancel:true);V10HUDMotion.feedback()
        model.journal.setSurfacePaused(true)
        withAnimation(V10HUDMotion.overlay(reduced)){mapOpen=true}
    }
    private func closeMap(){
        // Closing the map starts a new world epoch; no old marker or
        // movement history may masquerade as a current observation.
        map.invalidateTransit()
        fixedVehicleMapSnapshot=nil
        startExplorationWalk=false
        resetInput(cancel:true)
        withAnimation(V10HUDMotion.overlay(reduced)){mapOpen=false}
        // Explicit modal boundary even if SwiftUI coalesces representable
        // updates. Journal's idempotent method preserves freeze ownership.
        model.journal.setSurfacePaused(phase != .active || settingsOpen || exportPreparing || exporting || exportingPhoto)
    }
    private func resetInput(cancel:Bool=false){
        releaseFixedTouch()
        indoorGuide.resetPad()
        if cancel{rideWheel.cancel();wheelController=false;rideHold.reset();model.cancelPendingControls()}else{model.releaseControls()}
        model.setVehicleHapticController(nil)
        lastLookTranslation=0;lastPitchTranslation=0;controlEpoch &+= 1;lastControllerTime=nil;controllerEdges.reset();model.resetNovaEvents();controllerAnalogGate.reset();stopControllerMotion()
    }
}

// Record actual UIKit orientation and layout independently of simctl pixels.
private final class NYCV8LandscapeView: MTKView {
    private let layoutLog=Logger(subsystem:"com.zeostudio.VeilLinkNYC",category:"V8Native")
    var runtimeSession=""
    private var lastLayout=""
    private var requested=false
    private var performanceScale=100
    func setPerformanceScale(_ value:Int){
        let next=[70,85,100].contains(value) ? value:100
        guard next != performanceScale else{return}
        performanceScale=next;autoResizeDrawable=next==100
        applyDrawableScale()
    }
    private func applyDrawableScale(){
        guard bounds.width>0,bounds.height>0 else{return}
        let scale=contentScaleFactor*CGFloat(performanceScale)/100
        let next=CGSize(width:max(1,(bounds.width*scale).rounded(.down)),height:max(1,(bounds.height*scale).rounded(.down)))
        if drawableSize != next{drawableSize=next}
    }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { requested=false; return }
        DispatchQueue.main.async { [weak self] in self?.requestLandscape() }
    }
    private func requestLandscape() {
        guard let scene=window?.windowScene else { return }
        if #available(iOS 16.0,*), !scene.interfaceOrientation.isLandscape, !requested {
            requested=true
            window?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            scene.requestGeometryUpdate(.iOS(interfaceOrientations:.landscapeRight)) { [weak self] error in
                self?.layoutLog.error("V8_LANDSCAPE_REQUEST_FAILED \(error.localizedDescription,privacy:.public)")
            }
        }
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        if performanceScale != 100{applyDrawableScale()}
        guard let scene=window?.windowScene else { return }
        let width=Int(bounds.width),height=Int(bounds.height),orientation=scene.interfaceOrientation.rawValue
        guard width>0 && height>0 else { return }
        let key="\(width)x\(height):\(orientation)"
        if key != lastLayout {
            lastLayout=key
            layoutLog.notice("V8_LAYOUT session=\(self.runtimeSession,privacy:.public) width=\(width,privacy:.public) height=\(height,privacy:.public) orientation=\(orientation,privacy:.public)")
        }
    }
}
private struct NYCV8MetalView: UIViewRepresentable {
    let model: NYCV8PreviewModel
    let paused: Bool
    func makeCoordinator() -> NYCV8Renderer { NYCV8Renderer(model: model) }
    // Read UIKit display state only on the representable's main owner.
    // The governor shares a value snapshot with the render/GPU threads.
    private func sampleCapabilities(_ view:MTKView){
        guard let device=view.device else{model.frameGovernor.setDeviceCapabilities(nil);return}
        let capabilities=V15DeviceCapabilities(
            displayMaximumFPS:(view.window?.screen ?? UIScreen.main).maximumFramesPerSecond,
            physicalMemory:ProcessInfo.processInfo.physicalMemory,
            maximumBufferBytes:UInt64(device.maxBufferLength),
            apple6OrLater:device.supportsFamily(.apple6),
            apple7OrLater:device.supportsFamily(.apple7))
        model.frameGovernor.setDeviceCapabilities(capabilities)
    }
    func makeUIView(context: Context) -> MTKView {
        let view = NYCV8LandscapeView(frame:.zero, device:MTLCreateSystemDefaultDevice())
        view.runtimeSession=model.journal.session
        view.colorPixelFormat = .bgra8Unorm
        view.depthStencilPixelFormat = .depth32Float
        view.clearColor = MTLClearColor(red:0.045,green:0.06,blue:0.08,alpha:1)
        view.clearDepth = 1
        view.preferredFramesPerSecond = 30
        sampleCapabilities(view)
        view.setPerformanceScale(model.frameGovernor.settings().renderScale)
        context.coordinator.setSimulationPaused(paused)
        view.isPaused = paused
        context.coordinator.configure(view)
        return view
    }
    func updateUIView(_ view: MTKView, context: Context) {
        sampleCapabilities(view)
        if paused { view.isPaused = true }
        (view as? NYCV8LandscapeView)?.setPerformanceScale(model.frameGovernor.settings().renderScale)
        context.coordinator.setSimulationPaused(paused)
        if !paused { view.isPaused = false }
    }
    static func dismantleUIView(_ view: MTKView, coordinator: NYCV8Renderer) {
        view.isPaused = true; view.delegate = nil
        coordinator.cancelConfiguration()
        coordinator.setSimulationPaused(true)
    }
}

// Optional graded district receipts. Never infer grade from a box bottom:
// upper setback tiers share the same offset as the ground-floor component.
private struct V15FacadeGrades {
    private struct Manifest: Decodable {
        let schema, status, sourceMassingSHA256, componentReceiptSHA256: String
        let components, recordBytes, componentReceiptBytes: Int
    }
    private struct Component: Decodable {
        let id: UInt32
        let offsetY: Float
        let translatedSHA256: String
    }
    private var components = [UInt32: Component]()

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    init(directory: URL) throws {
        let root = directory.appendingPathComponent("Massing")
        func read(_ name: String, limit: Int) throws -> Data {
            let url = root.appendingPathComponent(name)
            guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                  size > 0, size <= limit else { throw V8PackError.invalid("Facade receipt size") }
            return try Data(contentsOf: url)
        }
        let decoder = JSONDecoder()
        let m = try decoder.decode(Manifest.self, from: read("massing.json", limit: 8 << 20))
        let data = try read("components.json", limit: 32 << 20)
        guard m.schema == "nyc-v15-source-massing.v1", m.status == "candidate-not-active",
              m.sourceMassingSHA256 == "bc8ebcdac956814e853dc72677480abd8b871bc71510843c5ca23dab0dc9da65",
              m.recordBytes == 48, m.componentReceiptBytes == data.count,
              Self.digest(data) == m.componentReceiptSHA256 else {
            throw V8PackError.invalid("Facade receipt provenance")
        }
        let rows = try decoder.decode([Component].self, from: data)
        guard rows.count == m.components, !rows.isEmpty else { throw V8PackError.invalid("Facade count") }
        for row in rows {
            guard row.id <= 0xffffff, row.offsetY.isFinite, abs(row.offsetY) <= 1000,
                  row.translatedSHA256.utf8.count == 64, components[row.id] == nil else {
                throw V8PackError.invalid("Facade component")
            }
            components[row.id] = row
        }
    }

    func apply(to instances: inout [SIMD4<Float>]) {
        for i in stride(from: 0, to: instances.count, by: 3) {
            let c = instances[i], d = instances[i+1], info = instances[i+2]
            let id = UInt32(info.x)
            guard let row = components[id], row.offsetY != 0, c.w < 6 else { continue }
            // Reconstruct the compiler's little-endian II8fIf record on Apple silicon.
            let words: [UInt32] = [id, UInt32(c.w), c.x.bitPattern, c.y.bitPattern, c.z.bitPattern,
                d.x.bitPattern, d.y.bitPattern, d.z.bitPattern, d.w.bitPattern, info.y.bitPattern,
                UInt32(info.z), info.w.bitPattern]
            guard words.withUnsafeBytes({ Self.digest(Data($0)) }) == row.translatedSHA256 else { continue }
            // Only the upload copy after ID deduplication. CPU records retain stable IDs.
            instances[i+2].x = -2048 - row.offsetY
        }
    }
}

/// Exact content identity for the staged near/far pair. Cell order is
/// deliberately not part of the identity, matching the existing renderer's
/// immutable pack semantics; the worker preserves first occurrence order.
private struct V15MassingFrameKey:Equatable{
    let epoch:UInt64
    let near,far:[V8CellID:String]
}
private final class V15MassingAllocation{
    private let release:()->Void
    init(_ release:@escaping()->Void){self.release=release}
    deinit{release()}
}
private struct V15MassingFrameReply{
    let key:V15MassingFrameKey
    let allocation:V15MassingAllocation
    let succeeded,replacedNear:Bool
    let near,far:MTLBuffer?
    let nearCount,farCount,uniqueCount:Int
    let nearIDs:Set<UInt32>
}

private struct V15MeshUploadResult{
    let key:V15MeshUploadKey
    let geometry,attributes,materialTable,materialIDs:MTLBuffer?
    let succeeded:Bool
}
private struct V15MeshUploadReply{
    let epoch:UInt64
    let allocation:V15MassingAllocation
    let results:[V15MeshUploadResult]
}

private final class NYCV8Renderer: NSObject, MTKViewDelegate {
    private let model: NYCV8PreviewModel
    private let runtime:V12RuntimeComposition
    private var simulation:V12SimulationHost{runtime.simulation}
    private lazy var parkingRenderLane=V15ParkingWorldRenderLane(completions:simulation.parkingCompletions)
    // Explicit simulator diagnostic only; normal game spawn and inputs unchanged.
    private let libertyCapture=ProcessInfo.processInfo.arguments.contains("--nyc-v11-liberty-capture")
    private var queue: MTLCommandQueue?
    private var pipeline: MTLRenderPipelineState?
    private var depth: MTLDepthStencilState?
    private var geoPipeline: MTLRenderPipelineState?
    private var lineStore: V8LineStore?
    private var staticStore: V8LineStore?
    private var sceneryStore: V8LineStore?
    private var skylineStore:V8LineStore?
    private var streetStore:V8LineStore?
    private var furnitureRenderer:V9FurnitureRenderer?
    private var streetBuffers=[V8CellID:MTLBuffer]()
    private var skylineBuffer:MTLBuffer?
    private var skylineCount=0
    private var lastSkylineVisible=Set<V8CellID>()
    private var skylineRevisions=[V8CellID:String]()
    private var massingPublishedEpoch:UInt64?
    private var massingContinuityWindow=V15MassingContinuity()
    private let massingWorker=DispatchQueue(label:"nyc.v15.massing-stage",qos:.userInitiated)
    private let massingMailbox=V15MassingMailbox<V15MassingFrameReply>()
    private let meshUploadWorker=DispatchQueue(label:"nyc.v15.mesh-upload",qos:.userInitiated)
    private let meshUploadMailbox=V15MassingMailbox<V15MeshUploadReply>()
    private var sceneryRevisions=[V8CellID:String]()
    private var streetRevisions=[V8CellID:String]()
    private var facadeGrades: V15FacadeGrades?
    private var nearIDs=Set<UInt32>()
    private var expectedUniqueMassing=0
    private var boroughRenderer:V8BoroughRenderer?
    private var terrainRenderer:V8TerrainRenderer?
    private var sceneryBuffers=[V8CellID:MTLBuffer]()
    private var staticPipeline: MTLRenderPipelineState?
    private var marketFrontageCache=V15MarketFrontageCache()
    private var interiorPipeline:MTLRenderPipelineState?
    private var environmentInteriorPipeline:MTLRenderPipelineState?
    private var environmentGlassPipeline:MTLRenderPipelineState?
    private var environmentGlassDepth:MTLDepthStencilState?
    private var cafeCounter:V14InteriorScene?
    private var cafeLoader:V13BootstrapLoader<V14InteriorScene>?
    private var requestedInterior:V14InteriorScene.Key?
    private var failedInterior=[V14InteriorScene.Key]()
    private var interiorAuthored=false
    private var interiorLayout:Int?
    private var interiorRetailStock:V15RetailDisplayStock?
    private var interiorLodgingRoom=false
    private var interiorHospitalRoom:V15HospitalRoom?
    private var interiorCourt=false
    private var interiorSourceRetail=false
    private var cafeRetired=Set<ObjectIdentifier>()
    private var cafeReloadAfter:Double=0
    private func releaseCafe(){
        if let cafeCounter{cafeRetired.formUnion(cafeCounter.resources.map{$0.key});cafeReloadAfter=ProcessInfo.processInfo.systemUptime+5}
        cafeLoader?.cancel();cafeCounter=nil;cafeLoader=nil;requestedInterior=nil
    }
    private var interiorBuffer:MTLBuffer?
    private var interiorRoom:V13InteriorRoom?
    private var interiorVertexCount=0
    private var attributePipeline:MTLRenderPipelineState?
    private var materialPipeline:MTLRenderPipelineState?
    private var harborPipeline:MTLRenderPipelineState?
    private var urbanEnvironment:V11UrbanEnvironment?
    private var streetMaterials:V14StreetMaterials?
    private var sourceArtwork:V13SourceArtwork?
    private var waterWave:V13WaterWave?
    private var steamRenderer:V13SteamRenderer?
    // Selected streamed mesh/material buffers; other renderers remain in device totals.
    private func trackedStreamResources()->[V12ResourceAuthority.TrackedGPUResource]{
        var buffers=Array(streetBuffers.values)
        buffers.append(contentsOf:staticBuffers.values);buffers.append(contentsOf:sceneryBuffers.values)
        buffers.append(contentsOf:staticAttributeBuffers.values);buffers.append(contentsOf:sceneryAttributeBuffers.values)
        buffers.append(contentsOf:staticMaterials.trackedBuffers);buffers.append(contentsOf:sceneryMaterials.trackedBuffers)
        if let massBuffer{buffers.append(massBuffer)}
        if let skylineBuffer{buffers.append(skylineBuffer)}
        if let terrainRenderer{buffers.append(contentsOf:terrainRenderer.trackedBuffers)}
        if let boroughRenderer{buffers.append(contentsOf:boroughRenderer.trackedBuffers)}
        if let interiorBuffer{buffers.append(interiorBuffer)}
        return buffers.map{.init(object:$0 as AnyObject,bytes:$0.length)}+(sedanPilot?.trackedResources ?? [])+(mobilityPilot?.renderer.trackedResources ?? [])+(trafficTaxi?.trackedResources ?? [])+(trafficBus?.trackedResources ?? [])+(trafficSedan?.trackedResources ?? [])+(trafficSUV?.trackedResources ?? [])+roadFleetRenderers.values.flatMap{$0.renderer.trackedResources}+(streetMaterials?.trackedResources ?? [])+(furnitureRenderer?.trackedResources ?? [])+(cafeCounter?.resources ?? [])+parkingRenderLane.trackedResources
    }
    private let staticMaterials=V11MaterialBinding()
    private let sceneryMaterials=V11MaterialBinding()
    private var staticAttributeBuffers=[V8CellID:MTLBuffer]()
    private var sceneryAttributeBuffers=[V8CellID:MTLBuffer]()
    private var skyPipeline:MTLRenderPipelineState?
    private var skyDepth:MTLDepthStencilState?
    private var shadows:V9ShadowRenderer?
    private var hdr:V9HDRRenderer?
    private var staticBuffers = [V8CellID:MTLBuffer]()
    private var staticRevisions=[V8CellID:String]()
    private var massRevisions=[V8CellID:String]()
    private var massBuffer: MTLBuffer?
    private var massCount = 0
    private var lastVisible = Set<V8CellID>()
    private var pressure=V8PressurePolicy()
    private let cacheProfile=V10CacheProfile.selected
    private var memoryPolicy=V10MemoryPolicy()
    private var loadPolicy=V13LoadPolicy()
    private var lastAdmissions=4
    private var visualCoverage=V15VisualCoverageCache()
    private var streamReadPlanner=V15StreamReadPlanner()
    private var retryRenderAt:Double=0
    private var lastStartupBlockLog:Double = -100
    // Rate-limited, session-scoped diagnostics before a command exists.
    // Never fake a GPU receipt or change the startup timeout.
    private func startupBlocked(_ reason:String){
        let phase=model.journal.currentPhase()
        let now=ProcessInfo.processInfo.systemUptime
        if phase == .firstFrame || phase == .running{
            model.journal.noteRenderBlocked(reason,epoch:model.journal.scope(),now:now)
            return
        }
        guard phase != .failed && phase != .suspended else{return}
        guard now-lastStartupBlockLog>=1 else{return};lastStartupBlockLog=now
        let ledger=model.journal.resources.snapshot()
        let headroom=UInt64(os_proc_available_memory())
        logger.notice("V14_STARTUP_BLOCKED session=\(self.model.journal.session,privacy:.public) reason=\(reason,privacy:.public) headroom=\(headroom,privacy:.public) allocationTickets=\(ledger.allocationTickets ?? 0,privacy:.public) reserved=\(ledger.allocationReservedBytes ?? 0,privacy:.public) unfinishedIO=\(ledger.unfinishedIO,privacy:.public) furniture=\(self.furnitureRenderer?.ready == true,privacy:.public) trees=\(self.treeRenderer?.ready == true,privacy:.public) person=\(self.personRenderer?.ready == true,privacy:.public)")
    }
    private func deferResourceFrame(now:Double,urgent:Bool){
        startupBlocked(urgent ? "GPU allocation failed":"GPU allocation deferred")
        if simulation.candidate{
            model.frameGovernor.deferFrame()
            retryRenderAt=max(retryRenderAt,now+0.08)
            if urgent || (memoryHeadroom>0 && memoryHeadroom<128*1024*1024){model.requestTrim()}
        }else{model.requestTrim()}
    }
    private var expandedCache=false
    private var memorySampleTime:Double = -100
    private var memoryHeadroom:UInt64=0
    private var lastMetricLog:CFTimeInterval=0
    private func logFrameMetrics(cpu:Double,gpu:Double,cache:Int,buffers:Int,pressure:UInt32,thermal:Int,candidates:Int,visible:Int) {
        logger.notice("V8_FRAME_METRICS session=\(self.model.journal.session,privacy:.public) cpu_ms=\(cpu,privacy:.public) gpu_ms=\(gpu,privacy:.public) cache_bytes=\(cache,privacy:.public) buffer_bytes=\(buffers,privacy:.public) pressure=\(pressure,privacy:.public) thermal=\(thermal,privacy:.public) candidates=\(candidates,privacy:.public) visible=\(visible,privacy:.public)")
    }
    private var personRenderer:V10PersonRenderer?
    private var actorRenderer:V8ActorRenderer?
    private var sedanPilot:V14VehicleCandidateRenderer?
    private var mobilityPilot:(asset:V14MobilityPilot.Asset,renderer:V14VehicleCandidateRenderer)?
    private var trafficTaxi:V14VehicleCandidateRenderer?
    private var trafficBus:V14VehicleCandidateRenderer?
    private var trafficSedan:V14VehicleCandidateRenderer?
    private var trafficSUV:V14VehicleCandidateRenderer?
    private var roadFleetRenderers=[UInt32:V15RoadRuntimePack.Loaded]()
    private var dynamicVehicleRoot:URL?
    private var dynamicVehicleLibrary:MTLLibrary?
    private let dynamicVehicleSlot=V14DynamicAssetSlot<V14VehicleCandidateRenderer>()
    private var dynamicVehicleKey:String?
    private var dynamicDisplayedKey:String?
    private var dynamicLOD=1
    private var dynamicLODMode:V10MobilityMode?
    private var dynamicLODChangedAt:Double = -100
    private var authoredPolicy:V14AuthoredVehiclePolicy?
    private var retiredVehicleKeys=Set<ObjectIdentifier>()
    private var vehicleCooldown:Double=0
    private func dropDynamicVehicle(){
        let resources=(sedanPilot?.trackedResources ?? [])+(mobilityPilot?.renderer.trackedResources ?? [])
        retiredVehicleKeys.formUnion(resources.map{$0.key})
        sedanPilot=nil;mobilityPilot=nil;dynamicDisplayedKey=nil
    }
    private func acceptDynamicVehicleReply(_ result:Result<V14VehicleCandidateRenderer,Error>,key:String,mode:V10MobilityMode){
        let asset:V14MobilityPilot.Asset? = mode == .bicycle ? .bicycle:mode == .motorcycle ? .motorcycle:mode == .helicopter ? .helicopter:nil
        switch result{
        case .success(let renderer):
            // The worker's verified result replaces the old renderer atomically;
            // its predecessor remains tracked until submitted GPU leases drain.
            dropDynamicVehicle()
            if let asset{mobilityPilot=(asset,renderer)}else{sedanPilot=renderer}
            dynamicDisplayedKey=key
            model.journal.record("v14DynamicVehicle","loaded "+key)
        case .failure(let error):
            let outcome=dynamicDisplayedKey.map{"retained "+$0+" while requesting "} ?? "fallback "
            model.journal.record("v14DynamicVehicle",outcome+key+": "+String(describing:error))
        }
    }
    private func serviceDynamicVehicleReply(){
        guard let key=dynamicVehicleKey,let mode=dynamicLODMode,let result=dynamicVehicleSlot.takeReady(key:key) else{return}
        acceptDynamicVehicleReply(result,key:key,mode:mode)
    }
    private func reconcileDynamicVehicle(active:V10MobilityMode,distance:Float,firstPerson:Bool,pressure:UInt32,now:Double,device:MTLDevice,depthFormat:MTLPixelFormat){
        guard let root=dynamicVehicleRoot,let library=dynamicVehicleLibrary,let policy=authoredPolicy else{return}
        let ledger=model.journal.resources
        let modeChanged=dynamicLODMode != active
        if modeChanged{dynamicLOD=1;dynamicLODMode=active;dynamicLODChangedAt=now-1}
        // In automatic mode retain LOD1 at ordinary chase distance; explicit
        // developer LOD experiment retains original thresholds.
        let chase=active.chaseDistance*(policy.automatic ? 1.5:1)
        let wanted=policy.lod ? V14VehicleDrawPlan.selectLOD(distance:distance,chase:chase,previous:dynamicLOD,pressure:pressure,firstPerson:firstPerson):1
        if wanted != dynamicLOD && (firstPerson || pressure>=1 || now-dynamicLODChangedAt>=1){dynamicLOD=wanted;dynamicLODChangedAt=now}
        let selectedLOD=policy.preferred(mode:active.rawValue,wanted:dynamicLOD,firstPerson:firstPerson,pressure:pressure)
        let lod=selectedLOD ?? 1
        let key=selectedLOD.map{active.rawValue+":"+String($0)}
        if pressure>=2{
            vehicleCooldown=now+3;dynamicVehicleSlot.select(nil);dropDynamicVehicle();dynamicVehicleKey=nil;return
        }
        guard now>=vehicleCooldown else{return}
        let retain=V14DynamicVehicleContinuity.retain(displayed:dynamicDisplayedKey,requested:key,modeChanged:modeChanged,pressure:pressure,firstPerson:firstPerson)
        if dynamicVehicleKey != key{
            if !retain{dropDynamicVehicle()}
            dynamicVehicleSlot.select(key);dynamicVehicleKey=key
        }else if dynamicDisplayedKey != key && !retain{
            dropDynamicVehicle()
        }
        // A return to the already displayed LOD cancels the obsolete worker
        // through select above without reloading the same admitted renderer.
        guard let key,dynamicDisplayedKey != key else{return}
        let drained = !ledger.hasTrackedInFlight(retiredVehicleKeys)
        if drained{retiredVehicleKeys.removeAll()}
        let asset:V14MobilityPilot.Asset? = active == .bicycle ? .bicycle:active == .motorcycle ? .motorcycle:active == .helicopter ? .helicopter:nil
        let vehicle=asset?.rawValue ?? "family-sedan"
        let result=dynamicVehicleSlot.poll(key:key,now:now,mayStart:drained && (pressure==0 || (pressure==1 && lod==2)),admit:{
            ledger.reserveAllocation(bytes:V14SedanPilot.budget,headroom:UInt64(os_proc_available_memory()))
        },load:{
            Result{
                // Outer ticket covers the full worker lifecycle, including
                // decoding and reply handoff; inner loaders reuse that permit.
                let reserved:((Int)->(()->Void)?)? = {_ in {}}
                if lod==2{return try V14MobilityPilot.openLOD2(vehicle:vehicle,root:root.appendingPathComponent("V14VehicleLOD2",isDirectory:true),device:device,library:library,depth:depthFormat,reserve:reserved)}
                if let asset{return try V14MobilityPilot.open(asset:asset,root:root.appendingPathComponent("V14MobilityPilot",isDirectory:true),device:device,library:library,depth:depthFormat,reserve:reserved)}
                return try V14SedanPilot.open(root:root.appendingPathComponent("V14SedanPilot",isDirectory:true),device:device,library:library,depth:depthFormat,reserve:reserved)
            }
        })
        if let result{acceptDynamicVehicleReply(result,key:key,mode:active)}
    }
    private var treeRenderer:V9TreeRenderer?
    private let frames = DispatchSemaphore(value: 2)
    private let drawLock = NSLock()
    private var lastTime: CFTimeInterval?
    private var simulationPaused=false
    func setSimulationPaused(_ paused:Bool) {
        drawLock.lock()
        defer{
            drawLock.unlock()
            if !paused{publishPendingConfiguration()}
        }
        // Reconcile the journal even if UIKit's local flag did not change:
        // a rapid modal open/close may have coalesced representable updates.
        model.journal.setSurfacePaused(paused)
        guard simulationPaused != paused else{return}
        simulationPaused=paused;lastTime=nil;retryRenderAt=0
        if !simulation.candidate {simulation.legacyPause()}
        if paused {parkingRenderLane.suspend(now:ProcessInfo.processInfo.systemUptime);model.frameGovernor.resetCadence();audio.setActive(false);audioMixer.reset();audioElapsed=0}
    }
    private var audio:V12CityAudio{runtime.audio}
    private var audioMixer=V12AudioMixer()
    private var audioElapsed=0.0
    private var streetLights:V9StreetLights?
    private var lastReport: CFTimeInterval = 0
    private let logger = Logger(subsystem:"com.zeostudio.VeilLinkNYC",category:"V8Native")
    private var highestProofCount = 0
    private let proofLock = NSLock()
    private func logFirstMassing(_ instances:Int) {
        proofLock.lock(); defer { proofLock.unlock() }
        guard instances > highestProofCount && (highestProofCount == 0 || instances >= highestProofCount + 100 || (highestProofCount <= 100 && instances > 100)) else { return }
        highestProofCount = instances
        logger.notice("V8_MASSING_GPU_COMPLETED session=\(self.model.journal.session,privacy:.public) instances=\(instances,privacy:.public)")
    }
    private var highestStaticProof = 0
    private func logStatic(_ count:Int) {
        proofLock.lock(); defer { proofLock.unlock() }
        guard count > highestStaticProof && (highestStaticProof == 0 || count >= highestStaticProof+100 || (highestStaticProof <= 100 && count > 100)) else { return }
        highestStaticProof=count
        logger.notice("V8_STATIC_GPU_COMPLETED session=\(self.model.journal.session,privacy:.public) triangles=\(count,privacy:.public)")
    }
    init(model: NYCV8PreviewModel) {
        self.model=model;self.runtime=V12RuntimeComposition(model:model);super.init()
        model.retireSession={[weak self] completion in
            guard let self else{completion(false);return}
            self.retireForRestart(completion:completion)
        }
        model.reevaluateStartup={[weak self] in self?.publishPendingConfiguration()}
        runtime.startHealth{[weak self] fault in
            guard let self else{return}
            let message=fault.domain.message
            self.logger.error("V8_RUNTIME_FAILURE session=\(self.model.journal.session,privacy:.public) reason=\(message,privacy:.public)")
            self.report("FAIL: "+message,scope:fault.epoch)
            DispatchQueue.main.async{[weak model=self.model] in model?.persist()}
        }
    }

    /// User-initiated candidate restart. Keep old owner alive while waiting
    /// for actual callbacks. No semaphore fabrication or cross-session reuse.
    private func retireForRestart(completion:@escaping(Bool)->Void){
        let epoch=model.journal.beginRetirement()
        cancelConfiguration()
        simulation.retire(epoch:epoch)
        audio.retire(epoch:epoch)
        let deadline=ProcessInfo.processInfo.systemUptime+30
        func poll(){
            // All draw mutations are serialized. Drop the five monitored
            // stores only once no draw is encoding; their worker/reply permits
            // remain charged until the actual last reference is released.
            if drawLock.try(){
                if !model.journal.retirementStatus().acknowledged.contains(.render){
                    simulationPaused=true
                    dynamicVehicleSlot.close();dynamicVehicleRoot=nil;dynamicVehicleLibrary=nil;dropDynamicVehicle();trafficTaxi=nil;trafficBus=nil;trafficSedan=nil;trafficSUV=nil;roadFleetRenderers.removeAll()
                    parkingRenderLane.close()
                    lineStore=nil;staticStore=nil;sceneryStore=nil;streetStore=nil;skylineStore=nil
                    boroughRenderer?.close();terrainRenderer?.close();terrainRenderer=nil;boroughRenderer=nil;treeRenderer=nil;personRenderer=nil;actorRenderer=nil;sedanPilot=nil;mobilityPilot=nil;furnitureRenderer=nil;streetLights=nil
                    massingMailbox.close();meshUploadMailbox.close()
                    massBuffer=nil;skylineBuffer=nil;streetBuffers.removeAll();sceneryBuffers.removeAll();staticBuffers.removeAll()
                    staticAttributeBuffers.removeAll();sceneryAttributeBuffers.removeAll();staticMaterials.clear();sceneryMaterials.clear()
                    interiorBuffer=nil;interiorRoom=nil;interiorVertexCount=0;interiorAuthored=false;releaseCafe()
                    model.journal.resources.updateTrackedGPUResident([])
                    streetMaterials?.close();streetMaterials=nil;urbanEnvironment=nil;sourceArtwork=nil;waterWave=nil;steamRenderer=nil;shadows=nil;hdr=nil;queue=nil;pipeline=nil;geoPipeline=nil;staticPipeline=nil;attributePipeline=nil;materialPipeline=nil;harborPipeline=nil;skyPipeline=nil;depth=nil;skyDepth=nil
                    _ = model.journal.acknowledgeRetirement(.render,epoch:epoch)
                }
                drawLock.unlock()
            }
            let status=model.journal.retirementStatus()
            if status.drained {
                model.journal.record("scope","monitored retirement drained; restart admitted")
                model.persist();completion(true);return
            }
            if ProcessInfo.processInfo.systemUptime>=deadline{
                model.journal.record("scope","retirement timeout; old resources retained")
                model.persist();completion(false);return
            }
            DispatchQueue.main.asyncAfter(deadline:.now()+0.1){poll()}
        }
        poll()
    }
    private func report(_ message: String,scope:UInt64?=nil) {
        DispatchQueue.main.async { [weak model] in
            guard let model,scope.map({model.journal.acceptsReport(epoch:$0,terminal:message.hasPrefix("FAIL:"))}) ?? true else{return}
            if model.journal.currentPhase() == .failed && !message.hasPrefix("FAIL:"){return}
            model.status=message
        }
    }
    private func fatal(_ message:String) {
        audio.setActive(false)
        model.journal.transition(.failed,detail:message)
        logger.error("V8_RUNTIME_FAILURE session=\(self.model.journal.session,privacy:.public) reason=\(message,privacy:.public)")
        report("FAIL: "+message)
        DispatchQueue.main.async{[weak model] in model?.persist()}
    }
    private var survey: V15PrimarySurfaceReview?
    private func prepareSurvey(_ root:URL, device:MTLDevice, library:MTLLibrary, depth:MTLPixelFormat) {
        let ledger = model.journal.resources
        report("V15 · Preparing surveyed streets…")
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            do {
                let prepared = try V15PrimarySurfaceReview(root:root,device:device,library:library,depth:depth) {
                    ledger.reserveAllocation(bytes:$0,headroom:UInt64(os_proc_available_memory()))
                }
                guard let self else { return }
                self.drawLock.lock(); defer { self.drawLock.unlock() }
                self.survey = prepared
            } catch {
                DispatchQueue.main.async { [weak self] in self?.fatal("V15 surface preparation: \(error)") }
            }
        }
    }

    /// Use the main HDR targets, facade shader and shadow pass, but never
    /// certify a review frame as an ordinary full-city gameplay receipt.
    private func drawSurvey(_ view: MTKView, epoch: UInt64) throws {
        guard let survey,let queue,let device=view.device,let hdr,let shadows,
              let geoPipeline,let skyPipeline,let skyDepth,let depth,let streetMaterials,
              let urbanEnvironment,let sourceArtwork,let waterWave,
              frames.wait(timeout:.now()) == .success else { return }
        var sent=false
        defer { if !sent { frames.signal() } }
        let journal=model.journal, now=CACurrentMediaTime()
        func reserve(_ bytes:Int)->(() -> Void)? {
            journal.resources.reserveAllocation(bytes:bytes,headroom:UInt64(os_proc_available_memory()))
        }
        streetMaterials.reconcile(pressure:0,now:now,ledger:journal.resources,journal:journal)
        guard let drawable=view.currentDrawable,let pass=view.currentRenderPassDescriptor,
              let command=queue.makeCommandBuffer(),
              let scene=hdr.acquire(device:device,width:drawable.texture.width,height:drawable.texture.height,
                                    reserve:reserve) else { return }
        defer { if !sent { hdr.release(scene) } }
        let aspect=Float(drawable.texture.width)/Float(drawable.texture.height)
        var (params,mode)=try survey.camera(input:model.inputSnapshot(),dt:now-(lastTime ?? now),aspect:aspect){ done in
            guard let fence=queue.makeCommandBuffer() else{return false}
            fence.label="V15 primary halo retirement fence"
            fence.addCompletedHandler{_ in done()}
            fence.commit()
            return true
        }
        lastTime=now
        let args=ProcessInfo.processInfo.arguments
        let hour:Double=args.contains("--nyc-v15-primary-night") ? 23 :
            (args.contains("--nyc-v15-primary-day") ? 13.5 : 17.75)
        var environment=V9Environment.at(hour:hour)
        let lamps=survey.sampleLamps(params:params,environment:environment)
        let light=environment, camera=params
        guard let shadow=shadows.encode(device:device,command:command,params:params,
            buildings:survey.buildings,count:survey.count,staticChunks:[],staticBuffers:[:],
            sceneryChunks:[],sceneryBuffers:[:],legacy:false,environment:environment,
            frameSlot:scene.slot,reserve:reserve,additionalCaster:{ encoder in
                do { try survey.shadow(encoder,params:camera,environment:light); return true }
                catch { return false }
            }) else { throw V15PrimaryUrbanPipelines.Invalid.pipeline }
        pass.colorAttachments[0].texture=scene.texture
        pass.colorAttachments[0].storeAction = .store
        pass.depthAttachment.texture=scene.depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .store
        pass.depthAttachment.clearDepth=1
        guard let e=command.makeRenderCommandEncoder(descriptor:pass) else {
            throw V15PrimaryUrbanPipelines.Invalid.pipeline
        }
        let layerCounts:(paint:Int,street:Int,trees:Int,treeTriangles:Int)
        do {
            defer { e.endEncoding() }
            e.setFragmentTexture(shadow,index:0)
            e.setFragmentTexture(urbanEnvironment.landUse,index:1)
            e.setFragmentTexture(sourceArtwork.billboards,index:3)
            e.setFragmentTexture(waterWave.texture,index:6)
            streetMaterials.bind(e,enabled:true)
            var urban=V12Weather.urbanShader(weather:.zero,landUseAvailable:urbanEnvironment.available)
            var atmosphere=V13Atmosphere.uniform(hour:hour,pressure:0,enabled:true)
            e.setFragmentBytes(&urban,length:16,index:9)
            e.setFragmentBytes(&atmosphere,length:16,index:10)
            e.setFragmentBytes(&environment,length:MemoryLayout<V9Environment>.stride,index:6)
            e.setVertexBytes(&environment,length:MemoryLayout<V9Environment>.stride,index:6)
            // Unresolved street fixtures and vehicles are not ground anchors.
            let zeros=[Float](repeating:0,count:V13SurfaceWater.count)
            zeros.withUnsafeBytes { p in
                for index in [11,13] { e.setFragmentBytes(p.baseAddress!,length:p.count,index:index) }
            }
            lamps.records.withUnsafeBytes{p in e.setFragmentBytes(p.baseAddress!,length:p.count,index:7)}
            waterWave.reflection.withUnsafeBytes { p in e.setFragmentBytes(p.baseAddress!,length:p.count,index:12) }
            e.setDepthStencilState(skyDepth)
            e.setRenderPipelineState(skyPipeline)
            e.setFragmentBytes(&params,length:16,index:1)
            e.setFragmentBytes(&mode,length:16,index:3)
            e.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:3)
            e.setDepthStencilState(depth)
            e.setRenderPipelineState(geoPipeline)
            e.setVertexBytes(&params,length:16,index:1)
            e.setVertexBytes(&mode,length:16,index:3)
            e.setVertexBuffer(survey.buildings,offset:0,index:0)
            e.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:36,instanceCount:survey.count)
            layerCounts=try survey.draw(e,params:params,mode:mode,time:Float(now.truncatingRemainder(dividingBy:3600)))
        }
        guard hdr.composite(command:command,scene:scene.texture,depth:scene.depth,drawable:drawable.texture,
            legacy:false,params:params,mode:mode,pressure:0) else { throw V15PrimaryUrbanPipelines.Invalid.pipeline }
        guard let receipt=journal.beginGPUFrame(epoch:epoch) else { return }
        let semaphore=frames
        let status = now-lastReport >= 0.25
        if status { lastReport=now }
        let elevation=mode.y, localZ=params.y
        let streamReceipt=survey.streamReceipt
        let evidence=survey.performance,phase=survey.framePhase
        let submitted=CACurrentMediaTime()
        let interval=survey.submissionInterval(now:submitted)
        let cpuMS=max(0,(submitted-now)*1000)
        command.addCompletedHandler { [weak self] buffer in
            defer { hdr.release(scene); semaphore.signal() }
            guard journal.finishGPUFrame(receipt,completedSuccessfully:buffer.status == .completed) else { return }
            if buffer.status != .completed {
                DispatchQueue.main.async { [weak self] in self?.fatal("V15 survey GPU failure") }
                return
            }
            evidence.append(.init(intervalMS:interval,encodeMS:cpuMS,
                gpuMS:V15PrimaryFrameEvidence.gpuMilliseconds(start:buffer.gpuStartTime,end:buffer.gpuEndTime),
                phase:phase))
            if status {
                let metrics=evidence.snapshot().receipt
                self?.report(String(format:"V15 · 3×3 · %.2f m NAVD88 · Z %.2f · Paint %d · Street %d · Trees %d · TreeFaces %d · Lamps %d · Left to move / Right to look",
                    elevation,localZ,layerCounts.paint,layerCounts.street,layerCounts.trees,layerCounts.treeTriangles,lamps.count)+" · "+streamReceipt+" · "+metrics,scope:epoch)
            }
        }
        command.present(drawable)
        sent=true
        command.commit()
    }

    // Only immutable Metal pipeline objects cross the compiler lane.
    // All view, journal and simulation changes remain on the original owner.
    private struct CorePipelines {
        let pipeline,geo,staticMesh,interior,attribute,material,harbor,sky:MTLRenderPipelineState
        let environmentInterior,environmentGlass:MTLRenderPipelineState?
        let depth,skyDepth:MTLDepthStencilState
        let environmentGlassDepth:MTLDepthStencilState?
        let shadows:V9ShadowRenderer
        let hdr:V9HDRRenderer
    }
    // These renderers have exclusive ownership until the main-thread
    // publication barrier. Their deferred loaders must not start on the
    // compiler lane or hold resource tickets while a view is suspended.
    // The caller transfers sole ownership of these Metal objects after the
    // same startup ticket and lifecycle barrier as the other renderer suite.
    // Optional asset fallbacks, exact saved-family mask, and diagnostic-only
    // pickup admission are identical to the former main-thread path.
    private struct PreparedStartupVehicles {
        let policy:V14AuthoredVehiclePolicy
        let taxi,bus,sedan,suv:V14VehicleCandidateRenderer?
        let mobilityPilot:(asset:V14MobilityPilot.Asset,renderer:V14VehicleCandidateRenderer)?
        let sedanPilot:V14VehicleCandidateRenderer?
        let fleet:[UInt32:V15RoadRuntimePack.Loaded]
        let roadMask:UInt32
    }
    private static func prepareStartupVehicles(candidate:Bool,arguments:[String],
        continuation:V12CheckpointState?,directory:URL,device:MTLDevice,library:MTLLibrary,
        depthFormat:MTLPixelFormat,reserveBootstrap:((Int)->(() -> Void)?)?,
        journal:V8RuntimeJournal,ticket:V15StartupWorkTicket)throws->PreparedStartupVehicles {
        let policy=V14AuthoredVehiclePolicy.inspect(candidate:candidate,args:arguments,directory:directory)
        journal.record("v14AssetDiscovery","automatic=\(policy.automatic) dynamic=\(policy.dynamic) traffic=\(policy.traffic) present=\(policy.available.sorted().joined(separator:","))")
        var trafficTaxi:V14VehicleCandidateRenderer?
        var trafficBus:V14VehicleCandidateRenderer?
        var trafficSedan:V14VehicleCandidateRenderer?
        var trafficSUV:V14VehicleCandidateRenderer?
        var mobilityPilot:(asset:V14MobilityPilot.Asset,renderer:V14VehicleCandidateRenderer)?
        var sedanPilot:V14VehicleCandidateRenderer?
        var roadFleetRenderers=[UInt32:V15RoadRuntimePack.Loaded]()
        try ticket.check()
        if policy.traffic{
            let trafficRoot=directory.appendingPathComponent("V14TrafficLOD2",isDirectory:true)
            try ticket.check()
            if policy.available.contains("taxi:2"){
                do{trafficTaxi=try V14MobilityPilot.openLOD2(vehicle:"yellow-taxi",root:trafficRoot,device:device,library:library,depth:depthFormat,reserve:reserveBootstrap)}
                catch{journal.record("v14Traffic","taxi fallback: "+String(describing:error))}
            }
            try ticket.check()
            if policy.available.contains("bus:2"){
                do{trafficBus=try V14MobilityPilot.openLOD2(vehicle:"city-bus",root:trafficRoot,device:device,library:library,depth:depthFormat,reserve:reserveBootstrap)}
                catch{journal.record("v14Traffic","bus fallback: "+String(describing:error))}
            }
            try ticket.check()
            if policy.available.contains("sedan:2"){
                do{trafficSedan=try V14MobilityPilot.openLOD2(vehicle:"family-sedan",root:directory.appendingPathComponent("V14VehicleLOD2",isDirectory:true),device:device,library:library,depth:depthFormat,reserve:reserveBootstrap)}
                catch{journal.record("v14Traffic","sedan fallback: "+String(describing:error))}
            }
            try ticket.check()
            if policy.available.contains("suv:2"){
                do{trafficSUV=try V14MobilityPilot.openLOD2(vehicle:"suv",root:directory.appendingPathComponent("V14SUVLOD2",isDirectory:true),device:device,library:library,depth:depthFormat,reserve:reserveBootstrap)}
                catch{journal.record("v14Traffic","SUV fallback: "+String(describing:error))}
            }
        }
        try ticket.check()
        if policy.dynamic{
            journal.record("v14DynamicVehicle","enabled; load on active mode")
        }else if candidate,!arguments.contains("--nyc-v14-disable-authored-vehicles"),let asset=V14MobilityPilot.selection(arguments){
            do{
                let renderer=try V14MobilityPilot.open(asset:asset,root:directory.appendingPathComponent("V14MobilityPilot",isDirectory:true),device:device,library:library,depth:depthFormat,reserve:reserveBootstrap)
                mobilityPilot=(asset,renderer);journal.record("v14MobilityPilot","loaded "+asset.rawValue)
            }catch{mobilityPilot=nil;journal.record("v14MobilityPilot","fallback: "+String(describing:error))}
        }else if candidate && !arguments.contains("--nyc-v14-disable-authored-vehicles") && arguments.contains(V14SedanPilot.argument){
            do{
                sedanPilot=try V14SedanPilot.open(root:directory.appendingPathComponent("V14SedanPilot",isDirectory:true),device:device,library:library,depth:depthFormat,reserve:reserveBootstrap)
                journal.record("v14SedanPilot","loaded")
            }catch{
                sedanPilot=nil;journal.record("v14SedanPilot","fallback: "+String(describing:error))
            }
        }
        // Opt-in only; a saved fleet must retain exactly the same family
        // mask. Old saves do not silently change the identity of live cars.
        try ticket.check()
        var roadMask:UInt32=0
        if candidate,policy.traffic,
           arguments.contains(V15RoadRuntimePack.argument){
            let saved=continuation?.actors?.traffic
            let pickupFlag=arguments.contains(V15PickupTrialPolicy.argument)
            #if targetEnvironment(simulator)
            let pickupPlatform=true
            #else
            let pickupPlatform=false
            #endif
            do{
                let request=try V15PickupTrialPolicy.request(
                    savedMask:saved.map{$0.roadPolicy?.roadFamilyMask ?? 0},
                    flag:pickupFlag,simulator:pickupPlatform)
                roadFleetRenderers=V15RoadRuntimePack.open(directory:directory,device:device,library:library,
                    depth:depthFormat,requested:request.legacyRequest,reserve:reserveBootstrap){message in
                    journal.record("v15RoadFleet",message)
                }
                if request.pickupRequested{
                    let trial=try V15RoadRuntimePack.openPickupTrial(directory:directory,device:device,
                        library:library,depth:depthFormat,fleet:roadFleetRenderers,
                        reserve:reserveBootstrap)
                    roadFleetRenderers[5]=trial.loaded
                    journal.record("v15RoadFleet","explicit simulator pickup trial; combined logical bytes \(trial.combinedResident)")
                }
                let loaded=roadFleetRenderers.keys.reduce(UInt32(0)){$0 | (1<<$1)}
                roadMask=try V15PickupTrialPolicy.resolved(request,loadedMask:loaded)
            }catch{
                roadFleetRenderers.removeAll()
                journal.record("v15RoadFleet","road trial rejected: "+String(describing:error))
                if pickupFlag || saved?.roadPolicy != nil{
                    throw V8PackError.invalid("Requested road fleet unavailable: original checkpoint protected")
                }
            }
            journal.record("v15RoadFleet","qualified NPC mask \(roadMask)")
        }
        if let saved=continuation,saved.requiresRoadPack,
           roadMask != saved.roadMask{
            throw V8PackError.invalid("Saved road fleet unavailable: original checkpoint protected")
        }
        try ticket.check()
        return .init(policy:policy,taxi:trafficTaxi,bus:trafficBus,sedan:trafficSedan,suv:trafficSUV,
            mobilityPilot:mobilityPilot,sedanPilot:sedanPilot,fleet:roadFleetRenderers,roadMask:roadMask)
    }

    private struct PreparedWorldRenderers {
        let steam:V13SteamRenderer
        let furniture:V9FurnitureRenderer
        let borough:V8BoroughRenderer
        let trees:V9TreeRenderer
        let person:V10PersonRenderer
        let actors:V8ActorRenderer
        let facade:V15FacadeGrades?
        let vehicles:PreparedStartupVehicles
        let landmarks:V8PhysicsBridge.PreparedLandmarks
    }
    private struct PreparedStartup {
        let core:CorePipelines
        let environment:V11UrbanEnvironment
        let streetMaterials:V14StreetMaterials
        let artwork:V13SourceArtwork
        let water:V13WaterWave
        let world:PreparedWorldRenderers?
    }
    private static let pipelineCompiler=DispatchQueue(label:"nyc.v15.startup-pipelines",qos:.userInitiated)
    // Main-thread confined. The ticket identity fences late completion after
    // dismantle/reconfigure; no obsolete result can attach to a newer view.
    private var pipelineTicket:V15StartupWorkTicket?
    private var startupPublication=V15StartupPublication<()->Void>()
    func cancelConfiguration(){
        pipelineTicket?.cancel()
        pipelineTicket=nil
        startupPublication.cancel()
    }
    private func publishPendingConfiguration(){
        // UIKit updates and scene-lifecycle notifications both run on the
        // main owner. Their relative order must not affect startup.
        let state=model.journal.startupPublicationState()
        if model.retiring || state == .discard{
            cancelConfiguration();return
        }
        guard let publish=startupPublication.take(state) else{return}
        publish()
    }
    private static func startupMemoryEvidence(device:MTLDevice)->String{
        let footprint=processFootprint().map{String($0)} ?? "unavailable"
        let available=os_proc_available_memory()
        let headroom=available>0 ? String(available):"unavailable"
        return "appFootprintBytes=\(footprint) appHeadroomBytes=\(headroom) metalAllocatedBytes=\(device.currentAllocatedSize)"
    }
    private static func compileCore(device:MTLDevice,library:MTLLibrary,
        depthFormat:MTLPixelFormat,output:MTLPixelFormat,ticket:V15StartupWorkTicket,
        journal:V8RuntimeJournal)throws->CorePipelines{
        try ticket.check()
        func function(_ name:String)throws->MTLFunction{
            guard let f=library.makeFunction(name:name) else{throw V8PackError.invalid("Missing shader "+name)}
            return f
        }
        let desc=MTLRenderPipelineDescriptor()
        desc.colorAttachments[0].pixelFormat = .rgba16Float
        desc.depthAttachmentPixelFormat=depthFormat
        // Preserve descriptor mutations, blend factors, formats and ordering
        // from the prior synchronous configuration. One compilation at a time.
        func compile<T>(_ label:String,_ build:()throws->T)throws->T{
            try ticket.check()
            let start=ProcessInfo.processInfo.systemUptime
            func record(_ state:String,_ elapsed:String=""){
                journal.record("v15PSOCompile","\(state) \(label)"+elapsed+" "+startupMemoryEvidence(device:device))
            }
            record("begin")
            V12DiagnosticArchive.shared.submit(journal.diagnosticSnapshot())
            var outcome="error"
            defer{
                let ms=Int(max(0,ProcessInfo.processInfo.systemUptime-start)*1000)
                record(outcome," elapsedMS=\(ms)")
            }
            let value=try build()
            outcome="discarded"
            try ticket.check()
            outcome="end"
            return value
        }
        func renderPipeline(_ label:String)throws->MTLRenderPipelineState{
            try compile(label){try device.makeRenderPipelineState(descriptor:desc)}
        }
        desc.vertexFunction=try function("nycV8Vertex");desc.fragmentFunction=try function("nycV8Fragment")
        let pipeline=try renderPipeline("scene")
        desc.vertexFunction=try function("nycV8MassVertex");desc.fragmentFunction=try function("nycV8MassFragment")
        let geo=try renderPipeline("massing")
        let staticVS=try function("nycV8StaticVertex"),staticFS=try function("nycV8StaticFragment")
        desc.vertexFunction=staticVS;desc.fragmentFunction=staticFS
        let staticMesh=try renderPipeline("static")
        desc.fragmentFunction=try function("nycV13InteriorFragment")
        let interior=try renderPipeline("interior")
        var environmentInterior:MTLRenderPipelineState?,environmentGlass:MTLRenderPipelineState?
        var environmentGlassDepth:MTLDepthStencilState?
        if let vs=library.makeFunction(name:"nycV14EnvironmentInteriorVertex"),
           let fs=library.makeFunction(name:"nycV14EnvironmentInteriorFragment"){
            desc.vertexFunction=vs;desc.fragmentFunction=fs
            environmentInterior=try? renderPipeline("environmentInterior")
            try ticket.check()
            if let attachment=desc.colorAttachments[0]{
                attachment.isBlendingEnabled=true
                attachment.sourceRGBBlendFactor = .sourceAlpha;attachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
                attachment.sourceAlphaBlendFactor = .one;attachment.destinationAlphaBlendFactor = .oneMinusSourceAlpha
                environmentGlass=try? renderPipeline("environmentGlass")
                attachment.isBlendingEnabled=false
            }
            let gd=MTLDepthStencilDescriptor();gd.depthCompareFunction = .less;gd.isDepthWriteEnabled=false
            environmentGlassDepth=device.makeDepthStencilState(descriptor:gd)
        }
        desc.fragmentFunction=staticFS
        desc.vertexFunction=try function("nycV11AttributeVertex")
        let attribute=try renderPipeline("attribute")
        desc.vertexFunction=try function("nycV11MaterialVertex");desc.fragmentFunction=try function("nycV11MaterialFragment")
        let material=try renderPipeline("material")
        desc.vertexFunction=staticVS;desc.fragmentFunction=try function("nycV11HarborFragment")
        let harbor=try renderPipeline("harbor")
        desc.vertexFunction=try function("nycV9SkyVertex");desc.fragmentFunction=try function("nycV9SkyFragment")
        let sky=try renderPipeline("sky")
        let shadows=try compile("shadowSuite"){try V9ShadowRenderer(device:device,library:library)}
        let hdr=try compile("hdrSuite"){try V9HDRRenderer(device:device,library:library,output:output)}
        let sd=MTLDepthStencilDescriptor();sd.depthCompareFunction = .always;sd.isDepthWriteEnabled=false
        let dd=MTLDepthStencilDescriptor();dd.depthCompareFunction = .less;dd.isDepthWriteEnabled=true
        guard let depth=device.makeDepthStencilState(descriptor:dd),
              let skyDepth=device.makeDepthStencilState(descriptor:sd) else{throw V8PackError.invalid("depth state")}
        return .init(pipeline:pipeline,geo:geo,staticMesh:staticMesh,interior:interior,
            attribute:attribute,material:material,harbor:harbor,sky:sky,
            environmentInterior:environmentInterior,environmentGlass:environmentGlass,
            depth:depth,skyDepth:skyDepth,environmentGlassDepth:environmentGlassDepth,shadows:shadows,hdr:hdr)
    }

    func configure(_ view: MTKView) {
        logger.notice("V8_RUNTIME_SESSION session=\(self.model.journal.session,privacy:.public)")
        model.journal.transition(.metal)
        if libertyCapture {
            guard simulation.restore(x:-1236.689,z:8843.564) else{fatal("Liberty diagnostic observer");return}
        }else if let checkpoint=model.checkpoint {
            guard simulation.restore(x:checkpoint.x,z:checkpoint.z) else {
                fatal("Invalid observer checkpoint");return
            }
            if let c=model.continuation{
                guard simulation.restoreContinuation(c) else{fatal("V3 continuation rejected");return}
                model.journal.record("restoreV3","tick=\(c.tick) mode=\(c.mode); awaiting collision-qualified mobility and actor restore")
            }
            model.journal.record("restore","x=\(checkpoint.x) z=\(checkpoint.z)")
            logger.notice("V8_RUNTIME_RESTORE session=\(self.model.journal.session,privacy:.public) x=\(checkpoint.x,privacy:.public) z=\(checkpoint.z,privacy:.public)")
        }
        guard simulation.ready, let device = view.device, let q = device.makeCommandQueue(),
              let library = device.makeDefaultLibrary() else {
            fatal("native core / Metal device / shader library unavailable"); return
        }
        let directory = Bundle.main.bundleURL.appendingPathComponent("NativeWorld",isDirectory:true)
        // No Metal compiler service waits on the UIKit creation call.
        // The view is not delegated until the complete old startup contract
        // succeeds. An incomplete suite never publishes a render proof.
        cancelConfiguration()
        let ticket=V15StartupWorkTicket(journal:model.journal)
        pipelineTicket=ticket
        let depthFormat=view.depthStencilPixelFormat,output=view.colorPixelFormat
        let began=ProcessInfo.processInfo.systemUptime
        let journal=model.journal,ledger=journal.resources
        let surveyOnly=V15PrimarySurfaceReview.enabled
        let arguments=ProcessInfo.processInfo.arguments
        let useFacade=arguments.contains("--nyc-v15-facade-grades")
        let candidate=simulation.candidate
        // The observer's startup continuation is immutable for this session.
        let continuation=model.continuation
        let reserve:((Int)->V8StreamPermit?)? = simulation.candidate ? {bytes in
            guard let token=ledger.reserveIO(bytes:bytes,headroom:UInt64(os_proc_available_memory())) else{return nil}
            return V8StreamPermit(finished:{ledger.finishIO(token)},released:{ledger.releaseIO(token)})
        }:nil
        let reserveBootstrap:((Int)->(() -> Void)?)? = simulation.candidate ? {bytes in
            ledger.reserveAllocation(bytes:bytes,headroom:UInt64(os_proc_available_memory()))
        }:nil
        journal.record("v15CorePipeline","queued serial compiler")
        V12DiagnosticArchive.shared.submit(journal.diagnosticSnapshot())
        Self.pipelineCompiler.async{ [weak self,weak view] in
            let result:Result<PreparedStartup,Error> = autoreleasepool{
                Result{
                    // These samples cover the app and its Metal device.
                    // Compiler-service memory requires a separate process trace.
                    func stage<T>(_ name:String,_ work:()throws->T)throws->T{
                        try ticket.check()
                        let start=ProcessInfo.processInfo.systemUptime
                        journal.record("v15StartupStage","begin \(name) \(Self.startupMemoryEvidence(device:device))")
                        V12DiagnosticArchive.shared.submit(journal.diagnosticSnapshot())
                        do{
                            let value=try autoreleasepool{try work()}
                            try ticket.check()
                            let ms=Int(max(0,ProcessInfo.processInfo.systemUptime-start)*1000)
                            journal.record("v15StartupStage","end \(name) elapsedMS=\(ms) \(Self.startupMemoryEvidence(device:device))")
                            V12DiagnosticArchive.shared.submit(journal.diagnosticSnapshot())
                            return value
                        }catch{
                            journal.record("v15StartupStage","failure \(name) "+error.localizedDescription)
                            V12DiagnosticArchive.shared.submit(journal.diagnosticSnapshot())
                            throw error
                        }
                    }
                    try stage("offlinePreflight"){
                        if let issue=V15StartupOfflineGate.issue(directory:directory,surveyOnly:surveyOnly){
                            throw V8PackError.invalid(issue)
                        }
                    }
                    let core=try stage("core"){try Self.compileCore(device:device,library:library,depthFormat:depthFormat,output:output,ticket:ticket,journal:journal)}
                    let environment=try stage("landUse"){try V11UrbanEnvironment(device:device,directory:directory)}
                    let materials=try stage("streetMaterialFallback"){try V14StreetMaterials(device:device,directory:directory)}
                    let artwork=try stage("sourceArtwork"){try V13SourceArtwork(device:device,directory:directory)}
                    let water=try stage("waterWave"){try V13WaterWave(device:device,directory:directory)}
                    if surveyOnly{
                        return .init(core:core,environment:environment,streetMaterials:materials,artwork:artwork,water:water,world:nil)
                    }
                    let steam=try stage("steam"){try V13SteamRenderer(device:device,library:library,directory:directory,depthFormat:depthFormat)}
                    let furniture=try stage("furniture"){
                        try V9FurnitureRenderer(device:device,library:library,directory:directory,depth:depthFormat,
                            reserve:reserve,reserveBootstrap:reserveBootstrap,canReload:{keys in !ledger.hasTrackedInFlight(keys)},startBootstrap:false)
                    }
                    let borough=try stage("borough"){
                        try V8BoroughRenderer(device:device,library:library,directory:directory,color:.rgba16Float,depth:depthFormat,reserve:reserve,startOpen:false)
                    }
                    let trees=try stage("trees"){
                        try V9TreeRenderer(device:device,library:library,directory:directory,depth:depthFormat,
                            reserve:reserve,reserveBootstrap:reserveBootstrap,startBootstrap:false)
                    }
                    let person=try stage("person"){
                        try V10PersonRenderer(device:device,library:library,directory:directory,depth:depthFormat,
                            reserve:reserve,reserveBootstrap:reserveBootstrap,startBootstrap:false)
                    }
                    let actors=try stage("actors"){try V8ActorRenderer(device:device,library:library,color:.rgba16Float,depth:depthFormat)}
                    let facade:V15FacadeGrades?
                    if useFacade{facade=try stage("facadeGrades"){try V15FacadeGrades(directory:directory)}}
                    else{facade=nil}
                    let landmarks=try stage("landmarkCollisionIndex"){
                        V8PhysicsBridge.prepareLandmarks(directory:directory)
                    }
                    let vehicles=try stage("authoredVehicles"){
                        try Self.prepareStartupVehicles(candidate:candidate,arguments:arguments,
                            continuation:continuation,directory:directory,device:device,library:library,
                            depthFormat:depthFormat,reserveBootstrap:reserveBootstrap,journal:journal,ticket:ticket)
                    }
                    return .init(core:core,environment:environment,streetMaterials:materials,artwork:artwork,water:water,
                        world:.init(steam:steam,furniture:furniture,borough:borough,trees:trees,person:person,actors:actors,facade:facade,vehicles:vehicles,landmarks:landmarks))
                }
            }
            DispatchQueue.main.async{ [weak self,weak view] in
                guard let self,let view,self.pipelineTicket === ticket else{return}
                self.pipelineTicket=nil
                guard !self.model.retiring else{return}
                let accepted=self.startupPublication.offer{[weak self,weak view] in
                    guard let self,let view,!self.model.retiring else{return}
                    switch result{
                    case .failure(let error):self.fatal("core pipeline "+error.localizedDescription)
                    case .success(let prepared):
                        self.model.journal.transition(.metal)
                        self.model.journal.record("v15CorePipeline","ready elapsedMS=\(Int(max(0,ProcessInfo.processInfo.systemUptime-began)*1000))")
                        self.finishConfiguration(view,device:device,q:q,library:library,directory:directory,prepared:prepared,
                            reserve:reserve)
                    }
                }
                if accepted{self.publishPendingConfiguration()}
            }
        }
    }
    private func finishConfiguration(_ view:MTKView,device:MTLDevice,q:MTLCommandQueue,
        library:MTLLibrary,directory:URL,prepared:PreparedStartup,
        reserve:((Int)->V8StreamPermit?)?){
        let mainBegan=ProcessInfo.processInfo.systemUptime
        defer{
            model.journal.record("v15StartupStage","mainPublish elapsedMS=\(Int(max(0,ProcessInfo.processInfo.systemUptime-mainBegan)*1000))")
            V12DiagnosticArchive.shared.submit(model.journal.diagnosticSnapshot())
        }
        // Delegate is still nil; no draw can observe a partially installed suite.
        let core=prepared.core,world=prepared.world
        pipeline=core.pipeline;geoPipeline=core.geo;staticPipeline=core.staticMesh
        interiorPipeline=core.interior;attributePipeline=core.attribute;materialPipeline=core.material
        harborPipeline=core.harbor;skyPipeline=core.sky
        environmentInteriorPipeline=core.environmentInterior;environmentGlassPipeline=core.environmentGlass
        environmentGlassDepth=core.environmentGlassDepth;depth=core.depth;skyDepth=core.skyDepth
        shadows=core.shadows;hdr=core.hdr
        do {
            urbanEnvironment=prepared.environment
            streetMaterials=prepared.streetMaterials
            sourceArtwork=prepared.artwork
            waterWave=prepared.water
            if V15PrimarySurfaceReview.enabled {
                queue=q
                model.journal.transition(.streaming)
                prepareSurvey(directory,device:device,library:library,depth:view.depthStencilPixelFormat)
                view.delegate=self
                return
            }
            guard let world else{fatal("Prepared world renderer suite missing");return}
            steamRenderer=world.steam
            facadeGrades=world.facade
            if simulation.candidate{parkingRenderLane.configure(root:directory.appendingPathComponent("V15ParkingMetal",isDirectory:true),library:library,depth:view.depthStencilPixelFormat)}
            lineStore = V8LineStore(directory:directory,budget:24*1024*1024,kind:.massing,reserve:reserve)
            staticStore = V8LineStore(directory:directory,budget:32*1024*1024,kind:.staticMesh,reserve:reserve)
            sceneryStore=V8LineStore(directory:directory,budget:32*1024*1024,kind:.scenery,reserve:reserve)
            furnitureRenderer=world.furniture;world.furniture.startBootstrap()
            streetLights=V9StreetLights(directory:directory,reserve:reserve)
            streetStore=V8LineStore(directory:directory,budget:32*1024*1024,kind:.street,reserve:reserve)
            skylineStore=V8LineStore(directory:directory,budget:16*1024*1024,kind:.skyline,reserve:reserve)
            terrainRenderer=V8TerrainRenderer(directory:directory,reserve:reserve)
            boroughRenderer=world.borough;world.borough.startOpening()
            treeRenderer=world.trees;world.trees.startBootstrap()
            personRenderer=world.person;world.person.startBootstrap()
            actorRenderer=world.actors
            // All authored-vehicle preparation completed on the serial
            // startup lane. Publication is a single owner-side transfer;
            // no file read, texture upload or vehicle PSO compile here.
            let vehicles=world.vehicles
            authoredPolicy=vehicles.policy
            trafficTaxi=vehicles.taxi;trafficBus=vehicles.bus
            trafficSedan=vehicles.sedan;trafficSUV=vehicles.suv
            mobilityPilot=vehicles.mobilityPilot;sedanPilot=vehicles.sedanPilot
            roadFleetRenderers=vehicles.fleet
            if vehicles.policy.dynamic{
                dynamicVehicleRoot=directory;dynamicVehicleLibrary=library
            }
            let roadMask=vehicles.roadMask
            if simulation.candidate{
                model.journal.resources.updateTrackedGPUResident(trackedStreamResources())
            }
            model.installRoadFamilyMask(roadMask)
            let simulationBegan=ProcessInfo.processInfo.systemUptime
            simulation.configure(directory:directory,reserve:reserve,roadMask:roadMask,preparedLandmarks:world.landmarks){[weak self] message in self?.fatal(message)}
            model.journal.record("v15StartupStage","mainSimulationConfigure elapsedMS=\(Int(max(0,ProcessInfo.processInfo.systemUptime-simulationBegan)*1000))")
            if ProcessInfo.processInfo.arguments.contains("--nyc-v8-gpu-test") {
                hdr?.verifyScreen(device:device,queue:q){[weak self] pass in
                    guard let self else{return}
                    self.logger.notice("V9_SCREEN_SELFTEST session=\(self.model.journal.session,privacy:.public) pass=\(pass ? 1:0,privacy:.public)")
                    self.model.journal.record("screenSelfTest",pass ? "pass":"fail")
                    if !pass {self.fatal("Screen-space depth and reflection self-test failed")}
                }
                hdr?.verify(device:device,queue:q){[weak self] pass in
                    guard let self else{return}
                    self.logger.notice("V9_HDR_SELFTEST session=\(self.model.journal.session,privacy:.public) pass=\(pass ? 1:0,privacy:.public)")
                    self.model.journal.record("hdrSelfTest",pass ? "pass":"fail")
                    if !pass {self.fatal("HDR tone mapping self-test failed")}
                }
                shadows?.verify(device:device,queue:q){[weak self] pass in
                    guard let self else{return}
                    self.logger.notice("V9_SHADOW_SELFTEST session=\(self.model.journal.session,privacy:.public) pass=\(pass ? 1:0,privacy:.public)")
                    self.model.journal.record("shadowSelfTest",pass ? "pass":"fail")
                    if !pass {self.fatal("Directional shadow self-test failed")}
                }
                boroughRenderer?.verifyCompute(device:device,queue:q){[weak self] pass in
                    guard let self else{return}
                    self.logger.notice("V8_RUNTIME_CULL_SELFTEST session=\(self.model.journal.session,privacy:.public) pass=\(pass ? 1:0,privacy:.public)")
                    self.model.journal.record("gpuSelfTest",pass ? "pass":"fail")
                    if !pass {self.fatal("GPU culling self-test failed")}
                }
            }
            queue = q; view.delegate = self
            model.journal.transition(.streaming)
            simulation.start()
            report("Metal pipeline initialized; reading original massing pack")
            DispatchQueue.main.async{[weak model] in model?.persist()}
        }
    }
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
    func draw(in view: MTKView) {
        drawLock.lock(); defer { drawLock.unlock() }
        let phase=model.journal.currentPhase()
        let frameEpoch=model.journal.scope()
        guard !simulationPaused && phase != .failed && phase != .suspended,model.journal.accepts(frameEpoch) else{return}
        model.journal.noteDrawEntry(epoch:frameEpoch)
        if V15PrimarySurfaceReview.enabled {
            do { try drawSurvey(view,epoch:frameEpoch) }
            catch { fatal("V15 surface draw: \(error)") }
            return
        }
        guard let queue, let geoPipeline, let staticPipeline, let attributePipeline, let materialPipeline, let harborPipeline, let urbanEnvironment, let sourceArtwork, let waterWave, let depth, let lineStore, let staticStore, let sceneryStore, let skylineStore, let streetStore, let device = view.device,
              view.drawableSize.width>0,view.drawableSize.height>0 else {startupBlocked("renderer resources or drawable size unavailable");return }
        // Asset results own allocation reservations until the render owner
        // consumes them. Service that mailbox BEFORE drawable, frame-slot,
        // simulation-snapshot, backoff or allocation gates. Otherwise a full
        // ledger can prevent the frame which would release its own tickets.
        furnitureRenderer?.serviceBootstrap()
        treeRenderer?.serviceBootstrap()
        personRenderer?.serviceBootstrap()
        furnitureRenderer?.serviceAuthoredReplies(start:false)
        serviceDynamicVehicleReply()
        parkingRenderLane.service(ledger:model.journal.resources){model.journal.record("v15Parking",$0)}
        if model.shouldHoldRender(now:ProcessInfo.processInfo.systemUptime){startupBlocked("explicit simulator admission hold");return}
        if simulation.candidate && CACurrentMediaTime()<retryRenderAt{startupBlocked("resource retry backoff");model.frameGovernor.skipRetryTick();return}
        guard frames.wait(timeout:.now()) == .success else {startupBlocked("frame slots busy");model.frameGovernor.skip();return}
        var submitted = false
        defer {
            if !submitted {
                if simulation.candidate{model.journal.resources.updateTrackedGPUResident(trackedStreamResources())}
                frames.signal()
            }
        }
        guard let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let command = queue.makeCommandBuffer() else {startupBlocked("drawable or command unavailable");return}
        command.label="NYC.world-frame"
        let now = CACurrentMediaTime()
        let dt = lastTime.map { now-$0 } ?? 0
        lastTime = now
        let (intent, trim) = model.takeInput()
        let facadeComparison=libertyCapture || ProcessInfo.processInfo.arguments.contains("--nyc-v9-facade-comparison")
        let canMove = !facadeComparison && (phase == .firstFrame || phase == .running) && (!simulation.candidate || model.journal.hasCurrentRenderProof())
        let thermal=ProcessInfo.processInfo.thermalState.rawValue
        if now-memorySampleTime>=1 {
            memorySampleTime=now
            memoryHeadroom=UInt64(os_proc_available_memory())
        }
        let lowHeadroom=memoryHeadroom>0 && memoryHeadroom<128*1024*1024
        let pressureLevel=pressure.update(now:now,memoryWarning:trim || lowHeadroom || (simulation.candidate && model.journal.resources.shouldTrim(epoch:frameEpoch,now:now)),thermal:thermal)
        let lowPower=ProcessInfo.processInfo.isLowPowerModeEnabled
        let preferences=model.frameGovernor.settings()
        let decision=loadPolicy.decide(now:now,thermal:thermal,pressure:pressureLevel,headroom:memoryHeadroom,lowPower:lowPower,settings:preferences)
        let candidate=memoryPolicy.update(now:now,headroom:memoryHeadroom,physical:ProcessInfo.processInfo.physicalMemory,pressure:pressureLevel,allowExpansion:decision.expansion && (model.frameGovernor.capabilities()?.permitsExpandedCache ?? false) && cacheProfile != .standard && !facadeComparison)
        let slots=min(candidate ? 6:4,decision.admissions)
        if candidate != expandedCache || slots != lastAdmissions {
            expandedCache=candidate;lastAdmissions=slots
            func mib(_ low:Int,_ high:Int)->Int{(candidate ? high:low)*1024*1024}
            lineStore.setBudget(mib(24,40),admissions:slots)
            staticStore.setBudget(mib(32,48),admissions:slots)
            sceneryStore.setBudget(mib(32,48),admissions:slots)
            streetStore.setBudget(mib(32,48),admissions:slots)
            skylineStore.setBudget(mib(16,24),admissions:slots)
            model.journal.record("cacheBudget","\(candidate ? "expanded 208 MiB":"standard 136 MiB") admissions=\(slots) reason=\(decision.reason)")
        }
        let trimmed=pressureLevel>=2
        if trimmed && (trafficTaxi != nil || trafficBus != nil || trafficSedan != nil || trafficSUV != nil){trafficTaxi=nil;trafficBus=nil;trafficSedan=nil;trafficSUV=nil;model.journal.record("v14Traffic","pressure eviction until restart")}
        if trimmed && dynamicVehicleRoot != nil{
            vehicleCooldown=now+3;dynamicVehicleSlot.select(nil);dropDynamicVehicle();dynamicVehicleKey=nil
        }
        if trimmed && mobilityPilot != nil{mobilityPilot=nil;model.journal.record("v14MobilityPilot","evicted under pressure; legacy fallback until restart")}
        if trimmed && sedanPilot != nil{
            sedanPilot=nil;model.journal.record("v14SedanPilot","evicted under pressure; legacy fallback until restart")
        }
        let separateSimulation=simulation.candidate
        let frame:V12SimulationFrame?
        if separateSimulation {
            simulation.setPressure(pressureLevel)
            frame=simulation.read(epoch:frameEpoch)
        }else{
            frame=simulation.legacyStep(now:now,dt:dt,intent:intent,canMove:canMove,
                pressureLevel:pressureLevel,facadeComparison:facadeComparison)
        }
        guard let frame else{
            startupBlocked("waiting simulation snapshot")
            let cadence=model.frameGovernor.applyConstraints(canPromote:false,thermal:thermal,pressure:pressureLevel,lowPower:lowPower,reason:"waitingSimulation",admissions:slots)
            if view.preferredFramesPerSecond != cadence.fps{view.preferredFramesPerSecond=cadence.fps}
            return
        }
        let canPromote=canMove && frame.interior==nil && decision.ceiling==60 && !ProcessInfo.processInfo.arguments.contains("--nyc-v8-gpu-test")
        let reason=decision.reason != "adaptive" ? decision.reason:frame.interior != nil ? "interior":canPromote ? "adaptive":"startup"
        let cadence=model.frameGovernor.applyConstraints(canPromote:canPromote,thermal:thermal,pressure:pressureLevel,lowPower:lowPower,reason:reason,admissions:slots)
        if view.preferredFramesPerSecond != cadence.fps{view.preferredFramesPerSecond=cadence.fps}
        if !separateSimulation{model.journal.deviceTrace.simulation(epoch:frameEpoch,tick:frame.tick,mode:frame.active.rawValue,x:frame.stats.x,z:frame.stats.z)}
        if let meshes=simulation.takeMeshes(){actorRenderer?.install(meshes)}
        let active=frame.active,yaw=frame.yaw
        // Release on non-vehicle modes even if interior rendering returns early.
        if !active.powered{reconcileDynamicVehicle(active:active,distance:0,firstPerson:false,pressure:pressureLevel,now:now,device:device,depthFormat:view.depthStencilPixelFormat)}
        let driving=active == .sedan,walking=active == .walk
        let riding=active == .bicycle || active == .motorcycle,flying=active == .helicopter
        let rideMode=active.rideCode
        let stats=frame.stats,drive=frame.drive,walk=frame.walk,ride=frame.ride,flight=frame.flight
        let timeMode=frame.timeMode,weatherUniform=frame.weatherUniform,weatherPhase=frame.weatherPhase
        var environment=frame.environment
        // Camera interpolation/ambient control use render elapsed, not a
        // repeated copy of the last simulation quantum.
        let timestep=separateSimulation && !libertyCapture ? max(0,min(dt,0.1)):frame.timestep
        let demands = frame.tiles.map {
            V8LineStore.Demand(id:V8CellID(x:$0.x,z:$0.z),priority:$0.state)
        }
        let massDemands=visualCoverage.demands(layer:.mass,near:demands,x:stats.x,z:stats.z,radius:flying ? (expandedCache ? 12:10):(expandedCache ? 10:9),pressure:pressureLevel)
        let groundDemands=visualCoverage.demands(layer:.ground,near:demands,x:stats.x,z:stats.z,radius:flying ? (expandedCache ? 10:8):(expandedCache ? 9:7),pressure:pressureLevel)
        // Native velocity is the actual movement vector, including reverse,
        // not camera yaw or requested throttle. Keep original demand sets.
        let nearReadHints=separateSimulation && frame.interior==nil ?
            streamReadPlanner.hints(x:stats.x,z:stats.z,vx:stats.vx,vz:stats.vz,native:demands,pressure:pressureLevel):.init()
        let farReadHints=separateSimulation && frame.interior==nil ?
            streamReadPlanner.hints(x:stats.x,z:stats.z,vx:stats.vx,vz:stats.vz,native:[],pressure:pressureLevel,coarse:true):.init()
        let snapshot = lineStore.reconcile(massDemands,trim:trimmed,readHints:nearReadHints)
        let staticSnapshot = staticStore.reconcile(groundDemands,trim:trimmed,readHints:nearReadHints)
        let scenery=sceneryStore.reconcile(groundDemands,trim:trimmed,readHints:nearReadHints)
        let skyline=skylineStore.reconcile(visualCoverage.demands(layer:.skyline,near:[],x:stats.x,z:stats.z,radius:0,pressure:pressureLevel),trim:trimmed,readHints:farReadHints)
        let skylineVisible=Set(skyline.chunks.map(\.id))
        let street=streetStore.reconcile(visualCoverage.demands(layer:.street,near:demands,x:stats.x,z:stats.z,radius:expandedCache ? 6:4,pressure:pressureLevel),trim:trimmed,readHints:nearReadHints)
        let streetIDs=Set(street.chunks.map(\.id))
        streetBuffers=streetBuffers.filter{streetIDs.contains($0.key)}
        let physicalIDs=Set(demands.filter{$0.priority<=2}.map(\.id))
        let physicalMass=snapshot.chunks.filter{physicalIDs.contains($0.id)}
        let physicalGround=staticSnapshot.chunks.filter{physicalIDs.contains($0.id)}
        let sceneryIDs=Set(scenery.chunks.map(\.id))
        sceneryBuffers=sceneryBuffers.filter{sceneryIDs.contains($0.key)}
        sceneryAttributeBuffers=sceneryAttributeBuffers.filter{sceneryIDs.contains($0.key)}
        sceneryMaterials.retain(sceneryIDs)
        var physicsError=frame.physicsError,installed=frame.installed
        let demand=V12PhysicsDemand(epoch:frameEpoch,massing:physicalMass,ground:physicalGround)
        // Interior frames do not allocate exterior GPU resources. Preserve their
        // existing CPU streaming path; exterior publication follows GPU preparation.
        if separateSimulation && frame.interior != nil {
            physicsError=simulation.offer(demand) ? frame.physicsError:"Candidate physics demand rejected"
        }else if !separateSimulation{
            (physicsError,installed)=simulation.legacyReconcile(massing:physicalMass,ground:physicalGround)
        }
        // Indoor GPU frames cannot use exterior PBR assets. Release their
        // ownership before interior admission; the ledger retains in-flight
        // GPU references until the corresponding completion receipts.
        streetMaterials?.reconcile(pressure:pressureLevel,now:now,ledger:model.journal.resources,journal:model.journal,active:frame.interior==nil)
        if let indoor=frame.interior{
            // Exterior prepared generations cannot become an indoor publication.
            _ = massingMailbox.take();_ = meshUploadMailbox.take();terrainRenderer?.suspendCandidate();boroughRenderer?.suspendCandidate()
            massingContinuityWindow.reset();massingPublishedEpoch=nil
            furnitureRenderer?.suspendAuthored(now:now)
            submitted=drawInterior(indoor,frame:frame,pass:pass,drawable:drawable,command:command,device:device,depth:depth,epoch:frameEpoch,now:now,pressure:pressureLevel,thermal:thermal,cadence:cadence)
            return
        }
        interiorBuffer=nil;interiorRoom=nil;interiorVertexCount=0;interiorAuthored=false;releaseCafe()
        let staticVisible = Set(staticSnapshot.chunks.map(\.id))
        staticBuffers = staticBuffers.filter{staticVisible.contains($0.key)}
        staticAttributeBuffers=staticAttributeBuffers.filter{staticVisible.contains($0.key)}
        staticRevisions=staticRevisions.filter{staticVisible.contains($0.key)}
        let changedStatic=Set(staticSnapshot.chunks.compactMap{chunk in
            staticRevisions[chunk.id].map{$0 != chunk.revision} == true ? chunk.id:nil
        })
        if !changedStatic.isEmpty{
            for id in changedStatic{staticBuffers.removeValue(forKey:id);staticAttributeBuffers.removeValue(forKey:id);staticRevisions.removeValue(forKey:id)}
            // Material descriptor tables are immutable within one opened pack.
            // A changed revision may indicate a replaced pack; rebuild bindings.
            staticMaterials.clear()
        }
        staticMaterials.retain(staticVisible)
        let visible = Set(snapshot.chunks.map(\.id))
        var allocationError = false
        var allocationDeferred=false
        func reserveAllocation(_ bytes:Int)->(() -> Void)?{
            guard simulation.candidate else{return {}}
            guard model.journal.accepts(frameEpoch),let finish=model.journal.resources.reserveAllocation(bytes:bytes,headroom:UInt64(os_proc_available_memory())) else{
                allocationDeferred=true;startupBlocked("allocation denied bytes=\(bytes)");return nil
            }
            return finish
        }
        func admittedBuffer(_ pointer:UnsafeRawPointer,_ bytes:Int)->MTLBuffer?{
            guard let finish=reserveAllocation(bytes) else{return nil}
            defer{finish()}
            return device.makeBuffer(bytes:pointer,length:bytes,options:.storageModeShared)
        }
        var meshUploadPending=false
        if separateSimulation{
            // Evict by immutable layer/cell/revision, not cell ID alone.
            // Never pair a new attribute sidecar with an old geometry buffer.
            streetRevisions=streetRevisions.filter{streetIDs.contains($0.key)}
            sceneryRevisions=sceneryRevisions.filter{sceneryIDs.contains($0.key)}
            for chunk in street.chunks where streetRevisions[chunk.id] != chunk.revision{
                streetBuffers.removeValue(forKey:chunk.id);streetRevisions.removeValue(forKey:chunk.id)
            }
            for chunk in scenery.chunks where sceneryRevisions[chunk.id] != chunk.revision{
                sceneryBuffers.removeValue(forKey:chunk.id);sceneryAttributeBuffers.removeValue(forKey:chunk.id)
                if sceneryRevisions.removeValue(forKey:chunk.id) != nil{sceneryMaterials.clear()}
            }
            let items=V15MeshUploadBatch.items(ground:staticSnapshot.chunks,scenery:scenery.chunks,street:street.chunks)
            let itemByKey=Dictionary(uniqueKeysWithValues:items.map{($0.key,$0)})
            let wanted=Set(itemByKey.keys)
            if let reply=meshUploadMailbox.take(){
                for result in reply.results where V15MeshUploadBatch.accepts(result.key,epoch:reply.epoch,currentEpoch:frameEpoch,wanted:wanted){
                    guard result.succeeded else{allocationError=true;continue}
                    guard let item=itemByKey[result.key] else{continue}
                    if item.needsMaterial{
                        guard let table=result.materialTable,let ids=result.materialIDs else{allocationError=true;continue}
                        let binding=item.layer == .ground ? staticMaterials:sceneryMaterials
                        guard binding.installCandidate(item.chunk,table:table,ids:ids) else{allocationError=true;continue}
                    }
                    let id=result.key.id,revision=result.key.revision
                    switch result.key.layer{
                    case .ground:
                        staticBuffers[id]=result.geometry;staticAttributeBuffers[id]=result.attributes;staticRevisions[id]=revision
                    case .scenery:
                        sceneryBuffers[id]=result.geometry;sceneryAttributeBuffers[id]=result.attributes;sceneryRevisions[id]=revision
                    case .street:
                        streetBuffers[id]=result.geometry;streetRevisions[id]=revision
                    }
                }
                // The allocation lease remains owned by the reply until
                // the actual published buffers are visible to the ledger.
                model.journal.resources.updateTrackedGPUResident(trackedStreamResources())
            }
            var missing=[V15MeshUploadItem]()
            for item in items{
                let id=item.chunk.id,revision=item.chunk.revision
                if item.bytes==0{
                    switch item.layer{
                    case .ground:staticRevisions[id]=revision
                    case .scenery:sceneryRevisions[id]=revision
                    case .street:streetRevisions[id]=revision
                    }
                    continue
                }
                let installedRevision:String?,geometry:Bool,attributes:Bool,materialReady:Bool
                switch item.layer{
                case .ground:
                    installedRevision=staticRevisions[id];geometry=staticBuffers[id] != nil
                    attributes=staticAttributeBuffers[id] != nil
                    materialReady=staticMaterials.candidateReady(item.chunk)
                case .scenery:
                    installedRevision=sceneryRevisions[id];geometry=sceneryBuffers[id] != nil
                    attributes=sceneryAttributeBuffers[id] != nil
                    materialReady=sceneryMaterials.candidateReady(item.chunk)
                case .street:
                    installedRevision=streetRevisions[id];geometry=streetBuffers[id] != nil
                    attributes=true;materialReady=true
                }
                if !V15MeshUploadBatch.ready(item,revision:installedRevision,geometry:geometry,attributes:attributes,material:materialReady){
                    missing.append(item)
                }
            }
            meshUploadPending = !missing.isEmpty
            if meshUploadPending && !allocationError && !meshUploadMailbox.busy{
                let batch=V15MeshUploadBatch.select(missing,physical:physicalIDs)
                // Bound source retention and the complete GPU copies. No
                // new residency allowance and no split of a geometry/attribute pair.
                let groundTables=staticMaterials.candidateTables,sceneryTables=sceneryMaterials.candidateTables
                var residentTables=[V15MeshTableKey:MTLBuffer]()
                for (key,buffer) in groundTables{residentTables[.init(layer:.ground,revision:key)]=buffer}
                for (key,buffer) in sceneryTables{residentTables[.init(layer:.scenery,revision:key)]=buffer}
                // Capture only tables referenced by this bounded batch.
                // An evicted source table can remain alive in the worker,
                // so charge its retained length through reply consumption.
                let requiredTables=V15MeshUploadBatch.tableKeys(batch)
                let initialTables=residentTables.filter{requiredTables.contains($0.key)}
                let charge=V15MeshUploadBatch.reservation(batch,residentTables:Set(initialTables.keys)) +
                    initialTables.values.reduce(0){$0+$1.length}
                if let finish=reserveAllocation(charge){
                    let lease=V15MassingAllocation(finish)
                    let admitted=meshUploadMailbox.start(on:meshUploadWorker){
                        var results=[V15MeshUploadResult](),tables=initialTables
                        for item in batch{
                            let chunk=item.chunk
                            let geometry=chunk.vertices.withUnsafeBufferPointer{pointer->MTLBuffer? in
                                guard let base=pointer.baseAddress,chunk.bytes>0 else{return nil}
                                return device.makeBuffer(bytes:base,length:chunk.bytes,options:.storageModeShared)
                            }
                            let attributes:MTLBuffer?
                            if item.layer != .street && !chunk.attributes.isEmpty{
                                attributes=chunk.attributes.withUnsafeBytes{raw->MTLBuffer? in
                                    guard let base=raw.baseAddress else{return nil}
                                    return device.makeBuffer(bytes:base,length:raw.count,options:.storageModeShared)
                                }
                            }else{attributes=nil}
                            var materialTable:MTLBuffer?,materialIDs:MTLBuffer?
                            if item.needsMaterial,let revision=chunk.materialRevision,
                               chunk.materialIDs.count==chunk.vertices.count/3,!chunk.materialTable.isEmpty{
                                let key=V15MeshTableKey(layer:item.layer,revision:revision)
                                if tables[key]==nil{
                                    let values=chunk.materialTable.flatMap(V11MaterialGPU.encode)
                                    tables[key]=values.withUnsafeBufferPointer{pointer->MTLBuffer? in
                                        guard let base=pointer.baseAddress else{return nil}
                                        return device.makeBuffer(bytes:base,length:pointer.count*16,options:.storageModeShared)
                                    }
                                }
                                materialTable=tables[key]
                                materialIDs=chunk.materialIDs.withUnsafeBufferPointer{pointer->MTLBuffer? in
                                    guard let base=pointer.baseAddress else{return nil}
                                    return device.makeBuffer(bytes:base,length:item.materialIDBytes,options:.storageModeShared)
                                }
                            }
                            let success=(chunk.vertices.isEmpty || geometry != nil) &&
                                (item.layer == .street || chunk.attributes.isEmpty || attributes != nil) &&
                                (!item.needsMaterial || (materialTable != nil && materialIDs != nil))
                            results.append(.init(key:item.key,geometry:success ? geometry:nil,
                                attributes:success ? attributes:nil,materialTable:success ? materialTable:nil,
                                materialIDs:success ? materialIDs:nil,succeeded:success))
                        }
                        return .init(epoch:frameEpoch,allocation:lease,results:results)
                    }
                    if !admitted{allocationDeferred=true}
                }
            }
        }else{
            for chunk in street.chunks where !chunk.vertices.isEmpty && streetBuffers[chunk.id]==nil {
                streetBuffers[chunk.id]=chunk.vertices.withUnsafeBufferPointer{ptr in
                    guard let p=ptr.baseAddress else{return nil}
                    return admittedBuffer(p,chunk.bytes)
                }
                if streetBuffers[chunk.id]==nil {allocationError=true}
            }
            for chunk in staticSnapshot.chunks where !chunk.vertices.isEmpty && staticBuffers[chunk.id] == nil {
                let buffer = chunk.vertices.withUnsafeBufferPointer { ptr -> MTLBuffer? in
                    guard let base = ptr.baseAddress else { return nil }
                    return admittedBuffer(base,chunk.bytes)
                }
                if let buffer { staticBuffers[chunk.id]=buffer } else { allocationError=true }
            }
            for chunk in scenery.chunks where !chunk.vertices.isEmpty && sceneryBuffers[chunk.id]==nil {
                let buffer=chunk.vertices.withUnsafeBufferPointer { ptr -> MTLBuffer? in
                    guard let p=ptr.baseAddress else {return nil}
                    return admittedBuffer(p,chunk.bytes)
                }
                if let buffer {sceneryBuffers[chunk.id]=buffer}else{allocationError=true}
            }
            // Attribute sidecars are immutable and evicted with their geometry.
            for chunk in staticSnapshot.chunks where !chunk.attributes.isEmpty && staticAttributeBuffers[chunk.id]==nil {
                staticAttributeBuffers[chunk.id]=chunk.attributes.withUnsafeBytes{ (raw:UnsafeRawBufferPointer) in
                    guard let base=raw.baseAddress else{return nil}
                    return admittedBuffer(base,raw.count)
                }
                if staticAttributeBuffers[chunk.id]==nil{allocationError=true}
            }
            for chunk in scenery.chunks where !chunk.attributes.isEmpty && sceneryAttributeBuffers[chunk.id]==nil {
                sceneryAttributeBuffers[chunk.id]=chunk.attributes.withUnsafeBytes{ (raw:UnsafeRawBufferPointer) in
                    guard let base=raw.baseAddress else{return nil}
                    return admittedBuffer(base,raw.count)
                }
                if sceneryAttributeBuffers[chunk.id]==nil{allocationError=true}
            }
        }
        // Cross-cell instances share stable IDs. Draw once, even when several
        // intersecting cells are resident. Geometry is immutable in this pack.
        let nextMassRevisions=Dictionary(uniqueKeysWithValues:snapshot.chunks.map{($0.id,$0.revision)})
        let nextSkylineRevisions=Dictionary(uniqueKeysWithValues:skyline.chunks.map{($0.id,$0.revision)})
        let nearChanged=visible != lastVisible || nextMassRevisions != massRevisions
        let farChanged=nearChanged || skylineVisible != lastSkylineVisible || nextSkylineRevisions != skylineRevisions
        var massingContinuity=false
        var coarsePrepared=false
        var terrainPrepared=false,boroughPrepared=false
        let publishCoarseResidency={self.model.journal.resources.updateTrackedGPUResident(self.trackedStreamResources())}
        func prepareCoarseSources(){
            guard separateSimulation,!coarsePrepared else{return}
            coarsePrepared=true
            // Candidate source selection depends on x/z and pressure only.
            // Actual camera is supplied later to the GPU culling encoder.
            let position=SIMD4<Float>(Float(stats.x),Float(stats.z),1,0)
            terrainPrepared=terrainRenderer?.prepareCandidate(device:device,params:position,pressure:pressureLevel,
                epoch:frameEpoch,readHints:farReadHints,reserveGPU:reserveAllocation,publish:publishCoarseResidency) ?? false
            boroughPrepared=boroughRenderer?.prepareSource(device:device,params:position,mode:.zero,pressure:pressureLevel,
                reserveGPU:reserveAllocation,epoch:frameEpoch,readHints:farReadHints,publish:publishCoarseResidency) ?? false
        }
        if separateSimulation{
            let key=V15MassingFrameKey(epoch:frameEpoch,near:nextMassRevisions,far:nextSkylineRevisions)
            var published=false
            if let reply=massingMailbox.take(){
                // Stale resources drop their actual allocation before the
                // reservation releases. Never certify a different generation.
                if reply.key==key && model.journal.accepts(frameEpoch){
                    guard reply.succeeded else{deferResourceFrame(now:now,urgent:true);return}
                    if reply.replacedNear{
                        massBuffer=reply.near;massCount=reply.nearCount;nearIDs=reply.nearIDs
                    }
                    skylineBuffer=reply.far;skylineCount=reply.farCount
                    expectedUniqueMassing=reply.uniqueCount
                    lastVisible=visible;massRevisions=nextMassRevisions
                    lastSkylineVisible=skylineVisible;skylineRevisions=nextSkylineRevisions
                    // Transfer the result into tracked residency before the
                    // mailbox allocation lease is released.
                    model.journal.resources.updateTrackedGPUResident(trackedStreamResources())
                    massingPublishedEpoch=frameEpoch;massingContinuityWindow.reset()
                    published=true
                }
            }
            if !nearChanged && !farChanged{
                massingPublishedEpoch=frameEpoch;massingContinuityWindow.reset()
            }
            if (nearChanged || farChanged) && !published{
                if !massingMailbox.busy{
                    let nearChunks=nearChanged ? snapshot.chunks:[]
                    let farChunks=skyline.chunks
                    let seed=nearChanged ? Set<UInt32>():nearIDs
                    let retainedCount=massCount
                    let bytes=nearChunks.reduce(0){$0+$1.residentBytes}+farChunks.reduce(0){$0+$1.residentBytes}
                    // Bound retained source, output arrays, GPU copy and
                    // estimated ID-table workspace; not a process RSS cap.
                    let charge=max(1,bytes*3+seed.count*32)
                    guard bytes<=64*1024*1024,let finish=reserveAllocation(charge) else{
                        deferResourceFrame(now:now,urgent:!allocationDeferred);return
                    }
                    let lease=V15MassingAllocation(finish),grades=facadeGrades
                    let admitted=massingMailbox.start(on:massingWorker){
                        var nearBuffer:MTLBuffer?
                        var nearCount=retainedCount
                        var ids=seed
                        func upload(_ vertices:inout [SIMD4<Float>])->MTLBuffer?{
                            guard !vertices.isEmpty else{return nil}
                            grades?.apply(to:&vertices)
                            return vertices.withUnsafeBufferPointer{pointer in
                                guard let base=pointer.baseAddress else{return nil}
                                return device.makeBuffer(bytes:base,length:pointer.count*MemoryLayout<SIMD4<Float>>.stride,options:.storageModeShared)
                            }
                        }
                        if nearChanged{
                            let prepared=V15MassingAssembly.build(nearChunks)
                            var vertices=prepared.vertices
                            ids=prepared.ids;nearCount=vertices.count/3
                            nearBuffer=upload(&vertices)
                            if nearCount>0 && nearBuffer==nil{
                                return .init(key:key,allocation:lease,succeeded:false,replacedNear:true,
                                    near:nil,far:nil,nearCount:0,farCount:0,uniqueCount:0,nearIDs:[])
                            }
                        }
                        let prepared=V15MassingAssembly.build(farChunks,excluding:ids)
                        var vertices=prepared.vertices
                        let farCount=vertices.count/3
                        let farBuffer=upload(&vertices)
                        let success=farCount==0 || farBuffer != nil
                        return .init(key:key,allocation:lease,succeeded:success,replacedNear:nearChanged,
                            near:success ? nearBuffer:nil,far:farBuffer,nearCount:nearCount,
                            farCount:farCount,uniqueCount:prepared.ids.count,nearIDs:ids)
                    }
                    if !admitted{deferResourceFrame(now:now,urgent:false);return}
                }
                // Admit near resources first, then service independent outer
                // lanes even if this attempt cannot publish the near generation.
                prepareCoarseSources()
                // Do not stop drawing simply because optional massing
                // is being assembled. Continue with the complete prior
                // pair only while current physical coverage is exact.
                // Do not offer or certify any new collision generation
                // based on this temporary presentation.
                let insideWindow=massingContinuityWindow.window(now:now)
                let groundVersions=Dictionary(uniqueKeysWithValues:physicalGround.map{($0.id,$0.revision)})
                massingContinuity=insideWindow && !lowPower && !allocationDeferred && !allocationError &&
                    V15MassingContinuity.eligible(epoch:frameEpoch,committedEpoch:massingPublishedEpoch,
                        hasProof:model.journal.hasCurrentRenderProof(),pressure:pressureLevel,thermal:thermal,
                        diagnostic:facadeComparison || ProcessInfo.processInfo.arguments.contains("--nyc-v8-gpu-test"),
                        physicsHealthy:frame.physicsError==nil && physicalIDs.isSubset(of:installed),
                        physical:physicalIDs,desiredNear:nextMassRevisions,desiredFar:nextSkylineRevisions,
                        committedNear:massRevisions,committedFar:skylineRevisions,
                        desiredGround:groundVersions,installed:frame.physicsVersions)
                if !massingContinuity{
                    if allocationDeferred || allocationError{deferResourceFrame(now:now,urgent:!allocationDeferred);return}
                    startupBlocked("waiting massing generation")
                    model.frameGovernor.skipRetryTick()
                    return
                }
            }
        }else{
            if nearChanged || farChanged {
                // Prepare both generations before publishing the exclusion IDs.
                var nextNearIDs=nearIDs,nextMass=massBuffer,nextMassCount=massCount
                var nextSkyline=skylineBuffer,nextSkylineCount=skylineCount
                var nextExpected=expectedUniqueMassing
                if nearChanged {
                    let prepared=V15MassingAssembly.build(snapshot.chunks)
                    var instances=prepared.vertices
                    nextNearIDs=prepared.ids;nextMassCount=instances.count/3
                    if instances.isEmpty{nextMass=nil}
                    else{
                        facadeGrades?.apply(to: &instances)
                        guard let uploaded=instances.withUnsafeBufferPointer({ptr -> MTLBuffer? in
                            guard let base=ptr.baseAddress else{return nil}
                            return admittedBuffer(base,ptr.count*MemoryLayout<SIMD4<Float>>.stride)
                        }) else{deferResourceFrame(now:now,urgent:!allocationDeferred);return}
                        nextMass=uploaded
                    }
                }
                if farChanged {
                    let prepared=V15MassingAssembly.build(skyline.chunks,excluding:nextNearIDs)
                    var far=prepared.vertices
                    nextExpected=prepared.ids.count;nextSkylineCount=far.count/3
                    if far.isEmpty{nextSkyline=nil}
                    else{
                        facadeGrades?.apply(to: &far)
                        guard let uploaded=far.withUnsafeBufferPointer({ptr -> MTLBuffer? in
                            guard let base=ptr.baseAddress else{return nil}
                            return admittedBuffer(base,ptr.count*16)
                        }) else{deferResourceFrame(now:now,urgent:!allocationDeferred);return}
                        nextSkyline=uploaded
                    }
                }
                massBuffer=nextMass;massCount=nextMassCount;nearIDs=nextNearIDs;lastVisible=visible;massRevisions=nextMassRevisions
                skylineBuffer=nextSkyline;skylineCount=nextSkylineCount;lastSkylineVisible=skylineVisible
                expectedUniqueMassing=nextExpected;skylineRevisions=nextSkylineRevisions
            }
        }
        prepareCoarseSources()
        if meshUploadPending{
            if allocationDeferred || allocationError{deferResourceFrame(now:now,urgent:!allocationDeferred);return}
            startupBlocked("waiting exact mesh upload")
            model.frameGovernor.skipRetryTick();return
        }
        // Preallocate physical static material resources before requesting native
        // installation. Existing far-only draw bindings may still be lazy.
        if separateSimulation{
            for chunk in physicalGround where !chunk.materialIDs.isEmpty{
                if !chunk.attributes.isEmpty && !staticMaterials.candidateReady(chunk){allocationError=true}
            }
        }
        if allocationDeferred || (simulation.candidate && allocationError){deferResourceFrame(now:now,urgent:!allocationDeferred);return}
        for chunk in staticSnapshot.chunks where chunk.vertices.isEmpty || (staticBuffers[chunk.id] != nil && (chunk.attributes.isEmpty || staticAttributeBuffers[chunk.id] != nil)){
            staticRevisions[chunk.id]=chunk.revision
        }
        let massByID=Dictionary(uniqueKeysWithValues:physicalMass.map{($0.id,$0.revision)})
        let groundByID=Dictionary(uniqueKeysWithValues:physicalGround.map{($0.id,$0.revision)})
        let pairs=V15PublicationGate.pairs(massing:massByID,ground:groundByID)
        let readyActorCells:Set<V8CellID>
        if separateSimulation{
            guard physicalGround.allSatisfy({staticRevisions[$0.id]==$0.revision}),
                  physicalMass.allSatisfy({massRevisions[$0.id]==$0.revision}) else{
                deferResourceFrame(now:now,urgent:false);return
            }
            if !massingContinuity{
                physicsError=simulation.offer(demand) ? frame.physicsError:"Candidate physics demand rejected"
            }
            readyActorCells=V15PublicationGate.matching(expected:pairs,installed:frame.physicsVersions).intersection(installed)
            // A recently installed contact cell may outlive the current
            // physical demand. Check the submitted layers independently,
            // even when only one layer has decoded or been retained.
            if V15PublicationGate.hasStale(massing:massRevisions,ground:staticRevisions,
                                           installed:frame.physicsVersions){
                startupBlocked("waiting for matching visual and contact revisions")
                model.frameGovernor.skipRetryTick();return
            }
        }else{readyActorCells=Set(pairs.keys).intersection(installed)}
        let aspect = Float(max(1,view.drawableSize.width)/max(1,view.drawableSize.height))
        let firstPerson=active != .orbit && frame.firstPerson
        // Candidate camera uses the exact same frame's collision probe and pose.
        // Never synchronously dispatch a native query from the render thread.
        let camera:V12CameraSnapshot
        if separateSimulation {
            guard let sampled=frame.camera else{startupBlocked("waiting candidate camera");return}
            camera=sampled
        }else{camera=simulation.legacyCamera(frame,dt:timestep)}
        var params=SIMD4<Float>(Float(stats.x),Float(stats.z),aspect,camera.yaw)
        let cameraDistance=camera.distance
        if active.powered{reconcileDynamicVehicle(active:active,distance:cameraDistance,firstPerson:firstPerson,pressure:pressureLevel,now:now,device:device,depthFormat:view.depthStencilPixelFormat)}
        var cameraMode=SIMD4<Float>(flying ? 3:walking || riding ? 2:driving ? 1:0,Float(flying ? flight.altitude:riding ? ride.groundY:walking ? walk.groundY:drive.groundY),cameraDistance,V14CameraPitch.encode(camera.pitch,legacy:ProcessInfo.processInfo.arguments.contains("--nyc-v8-legacy-facade")))
        let usePilotCockpit=frame.roadFamily==0 && driving && firstPerson && cameraDistance<0 && drive.ready != 0 && !facadeComparison && !libertyCapture && cameraMode.w<0.5 && sedanPilot != nil && ProcessInfo.processInfo.arguments.contains(V14SedanPilot.cockpitArgument)
        if driving && firstPerson{cameraMode.x=V13SedanCamera.encode(heading:drive.heading)}
        if usePilotCockpit{cameraMode.z = -V13SedanCamera.pilotEyeHeight}
        if libertyCapture {
            params.w=1.291
            cameraMode=SIMD4<Float>(3,45,115,cameraMode.w>0.5 ? 1:0)
        }
        // Legacy compatibility only; candidate audio is produced by SimulationHost.
        if !separateSimulation {
        let enableAudio=canMove && model.wantsSound() && !ProcessInfo.processInfo.arguments.contains("--nyc-v8-gpu-test")
        audio.setActive(enableAudio,epoch:frameEpoch)
        if enableAudio {
            audioElapsed+=timestep
            if audioElapsed>=0.1-1e-10 {
                audioElapsed=max(0,audioElapsed-0.1)
                let angle=Double(params.w),d=Double(cameraMode.z)
                let offset=active == .orbit ? 110:d<0 ? 0:max(active == .sedan ? 2.5:1.5,d)
                let eyeY=active == .orbit ? 75:Double(cameraMode.y)+(d<0 ? -d:active == .sedan ? max(2.8,offset*0.5):max(1.8,offset*0.4))
                let playerSpeed=flying ? hypot(stats.vx,stats.vz):riding ? ride.speed:walking ? walk.speed:abs(drive.speed)
                let kind=flying ? 2:active == .sedan || active == .motorcycle ? 1:0
                let seat=V13SedanCamera.isSeat(cameraMode) ? V13SedanCamera.offset(encoded:cameraMode.x):SIMD2<Float>.zero
                audio.submit(audioMixer.sample(sources:frame.actors.audioSources,
                    x:stats.x+sin(angle)*offset+Double(seat.x),y:eyeY,z:stats.z+cos(angle)*offset+Double(seat.y),yaw:angle,
                    playerSpeed:playerSpeed,playerKind:kind,walking:walking,walkDistance:walk.distance,
                    rain:Double(weatherUniform.y)*V13Atmosphere.coverage(x:stats.x,z:stats.z,time:Double(weatherUniform.x))*((driving && firstPerson) || frame.roofCovered ? 0.25:1),pressure:pressureLevel,zone:(driving && firstPerson) || (flying && firstPerson) ? .cabin:.outdoor,synchronizedFootsteps:walking && !firstPerson && cameraMode.w<0.5 && !facadeComparison),epoch:frameEpoch)
            }
        }else{audio.setActive(false,epoch:frameEpoch);audioMixer.reset();audioElapsed=0}
        }
        if separateSimulation{
            if let failure=terrainRenderer?.openFailure ?? boroughRenderer?.openFailure{fatal(failure);return}
            if let fault=boroughRenderer?.error,fault=="Borough conflicting source instance records"{fatal(fault);return}
            if !terrainPrepared || !boroughPrepared{
                let pending=(terrainRenderer?.uploadPending==true || boroughRenderer?.sourcePending==true)
                if allocationDeferred || !pending{deferResourceFrame(now:now,urgent:!allocationDeferred);return}
                startupBlocked("waiting exact outer sources")
                model.frameGovernor.skipRetryTick();return
            }
        }
        guard let hdr,let scene=hdr.acquire(device:device,width:drawable.texture.width,height:drawable.texture.height,reserve:reserveAllocation) else {
            if allocationDeferred {deferResourceFrame(now:now,urgent:false);return}
            fatal("HDR scene allocation failed");return
        }
        defer {if !submitted {hdr.release(scene)}}
        pass.colorAttachments[0].texture=scene.texture
        pass.colorAttachments[0].storeAction = .store
        pass.depthAttachment.texture=scene.depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .store
        pass.depthAttachment.clearDepth=1
        let boroughDraw:V8BoroughRenderer.Draw?
        if separateSimulation{
            boroughDraw=boroughRenderer?.encodePrepared(device:device,command:command,params:params,mode:cameraMode,
                frameSlot:scene.slot,reserveGPU:reserveAllocation)
        }else{
            boroughDraw=boroughRenderer?.prepare(device:device,command:command,params:params,mode:cameraMode,pressure:pressureLevel,
                frameSlot:scene.slot,reserveGPU:reserveAllocation,readHints:farReadHints)
        }
        if separateSimulation,let fault=boroughRenderer?.error{
            if fault.contains("GPU allocation failed") || fault=="Borough compute scratch allocation failed"{
                deferResourceFrame(now:now,urgent:!allocationDeferred);return
            }
        }
        if allocationDeferred{deferResourceFrame(now:now,urgent:false);return}
        // The same simulation snapshot and authored joint overrides feed both
        // the caster and the visible mesh; never publish a mismatched frame.
        let pilotAllowed = !facadeComparison && !libertyCapture && cameraMode.w<0.5
        let roadPlayer=frame.roadFamily==0 ? nil:roadFleetRenderers[frame.roadFamily]?.renderer
        if frame.roadFamily != 0 && roadPlayer==nil{fatal("Active road trial model unavailable");return}
        let sedanFramePilot=driving && (!firstPerson || usePilotCockpit) && drive.ready != 0 && pilotAllowed ? (roadPlayer ?? sedanPilot):nil
        let selectedMobility=mobilityPilot?.asset
        let mobilityMatches=(selectedMobility == .bicycle && active == .bicycle && ride.ready != 0) || (selectedMobility == .motorcycle && active == .motorcycle && ride.ready != 0) || (selectedMobility == .helicopter && flying && flight.ready != 0)
        let mobilityFramePilot=pilotAllowed && !firstPerson && mobilityMatches ? mobilityPilot?.renderer:nil
        let pilot=sedanFramePilot ?? mobilityFramePilot
        let pilotIsMobility=mobilityFramePilot != nil
        let ordinaryPilotPose=pilotIsMobility ? (flying ? V14MobilityPilot.pose(heading:flight.heading,y:flight.altitude,roll:flight.roll,pitch:flight.pitch):V14MobilityPilot.pose(heading:ride.heading,y:ride.groundY,roll:-ride.lean)):V14SedanPilot.pose(heading:drive.heading,groundY:drive.groundY)
        let pilotPose=roadPlayer != nil ? V14MobilityPilot.pose(heading:drive.heading,y:drive.groundY+frame.driveDynamics.heave,roll:frame.driveDynamics.roll,pitch:frame.driveDynamics.pitch):ordinaryPilotPose
        var pilotJoints=[Int:V14VehicleDrawPlan.Matrix]()
        func disablePilot(_ reason:String){
            if roadPlayer != nil{fatal("Road trial model: "+reason)}
            else if dynamicVehicleRoot != nil{dynamicVehicleSlot.failCurrent();dropDynamicVehicle();model.journal.record("v14DynamicVehicle",reason)}
            else if pilotIsMobility{mobilityPilot=nil;model.journal.record("v14MobilityPilot",reason)}
            else{sedanPilot=nil;model.journal.record("v14SedanPilot",reason)}
        }
        if let pilot{
            do{
                if roadPlayer != nil{pilotJoints=try pilot.roadWheelOverrides(steering:frame.driveDynamics.steering,wheel:frame.driveDynamics.wheel)}
                else if pilotIsMobility,let asset=selectedMobility{
                    pilotJoints=try pilot.mobilityOverrides(asset:asset,wheel:ride.wheel,crank:ride.crank,rotor:flight.rotor)
                }else{
                    pilotJoints=try pilot.sedanOverrides(steering:Float(frame.driveDynamics.steering),wheel:Float(frame.driveDynamics.wheel),pitch:Double(frame.driveDynamics.pitch),roll:Double(frame.driveDynamics.roll),heave:Double(frame.driveDynamics.heave))
                }
            }catch{disablePilot("joint fallback: "+String(describing:error));return}
        }
        let preparedTraffic=actorRenderer?.prepareAuthoredTraffic(presentation:frame.actors,stats:stats,ready:readyActorCells,params:params,taxi:trafficTaxi != nil && pilotAllowed && pressureLevel==0,bus:trafficBus != nil && pilotAllowed && pressureLevel==0,sedan:trafficSedan != nil && pilotAllowed && pressureLevel==0,suv:trafficSUV != nil && pilotAllowed && pressureLevel==0,road:pilotAllowed ? Set(roadFleetRenderers.keys):[])
        var trafficBatches:[(V14VehicleCandidateRenderer,[V14VehicleDrawPlan.TrafficInstance])]=[
            trafficTaxi.map{($0,preparedTraffic?.taxis ?? [])},
            trafficBus.map{($0,preparedTraffic?.buses ?? [])},
            trafficSedan.map{($0,preparedTraffic?.sedans ?? [])},
            trafficSUV.map{($0,preparedTraffic?.suvs ?? [])}
        ].compactMap{$0}
        let newRoadBatches=roadFleetRenderers.keys.sorted().compactMap{family -> (V14VehicleCandidateRenderer,[V14VehicleDrawPlan.TrafficInstance])? in
            guard let loaded=roadFleetRenderers[family],let poses=preparedTraffic?.roads[family],!poses.isEmpty else{return nil}
            return (loaded.renderer,poses)
        }
        trafficBatches.append(contentsOf:newRoadBatches)
        let replacedRoadIDs=Set(newRoadBatches.flatMap{$0.1.map(\.id)})
        for parked in frame.roadFleet.cars where parked.roadFamily != 0 && pilotAllowed{
            guard
           readyActorCells.contains(V8CellID(x:Int32(floor(parked.x/64)),z:Int32(floor(parked.z/64)))),
           hypot(parked.x-stats.x,parked.z-stats.z)<=175 else{continue}
            guard let loaded=roadFleetRenderers[parked.roadFamily] else{fatal("Parked road trial model unavailable");return}
            let item=V14VehicleDrawPlan.TrafficInstance(id:UInt32.max-1-parked.roadFamily,
                pose:SIMD4(Float(parked.x)-params.x,Float(parked.y),Float(parked.z)-params.y,Float.pi-Float(parked.heading)),
                phase:0,brake:0,paint:model.selectedPaints()[.sedan].rawValue,surfaceAngles:.zero)
            trafficBatches.append((loaded.renderer,[item]))
        }
        // Bounded low-beam approximation uses the same immutable traffic poses.
        var roadLightCandidates=[(pose:SIMD4<Float>,front:Float)]()
        for v in preparedTraffic?.taxis ?? []{roadLightCandidates.append((v.pose,2.5))}
        for v in preparedTraffic?.sedans ?? []{roadLightCandidates.append((v.pose,2.4))}
        for v in preparedTraffic?.suvs ?? []{roadLightCandidates.append((v.pose,2.2))}
        for v in preparedTraffic?.buses ?? []{roadLightCandidates.append((v.pose,6))}
        if driving && drive.ready != 0 && pilotAllowed{
            roadLightCandidates.append((SIMD4(0,Float(drive.groundY),0,Float.pi-Float(drive.heading)),2.4))
        }
        let roadLights=V14VehicleDrawPlan.roadLights(roadLightCandidates,enabled:authoredPolicy?.traffic==true && pilotAllowed && pressureLevel==0 && environment.state.x>0.35)
        let parkingFrame:V15ParkingMetalFrameEncoder?
        do{
            let activeParking=separateSimulation && pilotAllowed && frame.interior==nil ? frame.parkingScene:nil
            let parkingCells=Set(readyActorCells.map{V15ParkingCell(x:Int($0.x),z:Int($0.z))})
            parkingFrame=try parkingRenderLane.prepare(snapshot:activeParking,scope:frameEpoch,sceneTick:frame.tick,now:now,
                pressure:pressureLevel,resident:parkingCells,originX:Double(params.x),originZ:Double(params.y),
                device:device,command:command,ledger:model.journal.resources,reserve:{[journal=model.journal] bytes in
                    guard journal.accepts(frameEpoch) else{return nil}
                    return journal.resources.reserveAllocation(bytes:bytes,headroom:UInt64(os_proc_available_memory()))
                }){model.journal.record("v15Parking",$0)}
        }catch{
            // Preparation has not encoded any parking draw. Quarantine
            // this optional lane and continue the mandatory city command.
            parkingRenderLane.suspend(now:now)
            model.journal.record("v15Parking","frame preparation rejected: \(error)")
            parkingFrame=nil
        }
        var parkingShadowError:String?
        var pilotShadowError:String?,trafficShadowError:String?
        let additionalCaster:((MTLRenderCommandEncoder)->Bool)? = {e in
            if let pilot{
                do{try pilot.drawShadow(encoder:e,pose:pilotPose,overrides:pilotJoints)}
                catch{pilotShadowError=String(describing:error);return false}
            }
            do{try parkingFrame?.drawShadow(encoder:e)}catch{parkingShadowError=String(describing:error);return false}
            do{
                for (renderer,instances) in trafficBatches where !instances.isEmpty{try renderer.drawTrafficShadow(encoder:e,instances:instances)}
                return true
            }catch{trafficShadowError=String(describing:error);return false}
        }
        let shadowEncodeStart=CACurrentMediaTime()
        var shadowSubmission=V9ShadowRenderer.SubmissionStats()
        guard let shadow=shadows?.encode(device:device,command:command,params:params,buildings:massBuffer,count:massCount,
            staticChunks:staticSnapshot.chunks,staticBuffers:staticBuffers,sceneryChunks:scenery.chunks,sceneryBuffers:sceneryBuffers,
            legacy:cameraMode.w>0.5,environment:environment,frameSlot:scene.slot,reserve:reserveAllocation,shadowSize:preferences.shadowSize,additionalCaster:additionalCaster,report:{shadowSubmission=$0}) else {
            if let parkingShadowError{parkingRenderLane.suspend(now:now);model.journal.record("v15Parking","shadow rejected: "+parkingShadowError);return}
            if let pilotShadowError{disablePilot("shadow fallback: "+pilotShadowError);return}
            if let trafficShadowError{trafficTaxi=nil;trafficBus=nil;trafficSedan=nil;trafficSUV=nil;roadFleetRenderers.removeAll();model.journal.record("v14Traffic","shadow fallback: "+trafficShadowError);return}
            if allocationDeferred{deferResourceFrame(now:now,urgent:false);return}
            fatal("Shadow depth target allocation or encoding failed");return
        }
        let shadowEncodeMS=(CACurrentMediaTime()-shadowEncodeStart)*1000
        let sceneEncodeStart=CACurrentMediaTime()
        guard let encoder = command.makeRenderCommandEncoder(descriptor:pass) else {startupBlocked("render encoder unavailable");return}
        encoder.label="NYC.exterior-color"
        encoder.setFragmentTexture(shadow,index:0)
        encoder.setFragmentBytes(&environment,length:MemoryLayout<V9Environment>.stride,index:6)
        encoder.setFragmentTexture(urbanEnvironment.landUse,index:1)
        roadLights.withUnsafeBufferPointer{p in if let base=p.baseAddress{encoder.setFragmentBytes(base,length:p.count*16,index:13)}}
        streetMaterials?.bind(encoder,enabled:!facadeComparison && !libertyCapture && pressureLevel==0)
        encoder.setFragmentTexture(sourceArtwork.billboards,index:3)
        encoder.setFragmentTexture(sourceArtwork.plates,index:4)
        encoder.setFragmentTexture(sourceArtwork.stores,index:5)
        encoder.setFragmentTexture(waterWave.texture,index:6)
        waterWave.reflection.withUnsafeBufferPointer{p in
            if let a=p.baseAddress{encoder.setFragmentBytes(a,length:p.count*16,index:12)}
        }
        var urban=V12Weather.urbanShader(weather:weatherUniform,landUseAvailable:urbanEnvironment.available)
        encoder.setFragmentBytes(&urban,length:16,index:9)
        var atmosphere=V13Atmosphere.uniform(hour:frame.worldHour,pressure:pressureLevel,enabled:!facadeComparison)
        // w carries the observer coverage used by the CPU light snapshot.
        atmosphere.w=Float(V13Atmosphere.coverage(x:stats.x,z:stats.z,time:Double(weatherUniform.x)))
        encoder.setFragmentBytes(&atmosphere,length:16,index:10)
        frame.surfaceWater.values.withUnsafeBufferPointer{p in
            if let a=p.baseAddress{encoder.setFragmentBytes(a,length:p.count*MemoryLayout<Float>.stride,index:11)}
        }
        let lamps=streetLights?.sample(params:params,mode:cameraMode,environment:environment,pressure:pressureLevel) ?? Array(repeating:SIMD4<Float>.zero,count:36)
        lamps.withUnsafeBufferPointer{ptr in
            if let p=ptr.baseAddress {encoder.setFragmentBytes(p,length:ptr.count*16,index:7)}
        }
        let lampCount=streetLights?.count ?? 0
        encoder.setVertexBytes(&environment,length:MemoryLayout<V9Environment>.stride,index:6)
        if cameraMode.w < 0.5,let skyPipeline,let skyDepth {
            encoder.setDepthStencilState(skyDepth)
            encoder.setRenderPipelineState(skyPipeline)
            encoder.setFragmentBytes(&params,length:16,index:1)
            encoder.setFragmentBytes(&cameraMode,length:16,index:3)
            encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:3)
        }
        encoder.setDepthStencilState(depth)
        encoder.setRenderPipelineState(geoPipeline)
        encoder.setVertexBytes(&cameraMode,length:MemoryLayout<SIMD4<Float>>.stride,index:3)
        let count3D = massCount+skylineCount
        if let buffer = massBuffer, massCount > 0 {
            encoder.setVertexBuffer(buffer,offset:0,index:0)
            encoder.setVertexBytes(&params,length:MemoryLayout<SIMD4<Float>>.stride,index:1)
            encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:36,instanceCount:massCount)
        }
        if let buffer=skylineBuffer,skylineCount>0 {
            encoder.setVertexBuffer(buffer,offset:0,index:0)
            encoder.setVertexBytes(&params,length:16,index:1)
            encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:36,instanceCount:skylineCount)
        }
        if let boroughDraw {boroughRenderer?.draw(boroughDraw,encoder:encoder,params:params,mode:cameraMode)}
        let boroughCount=boroughDraw?.candidates ?? 0
        let paintSettings=model.selectedPaints()
        let actors=actorRenderer?.draw(device:device,encoder:encoder,stats:stats,drive:drive,dynamics:frame.driveDynamics,driving:driving && (!firstPerson || usePilotCockpit),firstPersonSedan:driving && firstPerson && !usePilotCockpit,externalPlayerSedan:sedanFramePilot != nil,parked:facadeComparison ? nil:frame.roadFleet.car(0),presentation:frame.actors,
            ready:readyActorCells,params:params,mode:cameraMode,showSignals:!facadeComparison,playerPaint:paintSettings[.sedan].rawValue,reserveGPU:reserveAllocation,authoredTaxiIDs:Set(preparedTraffic?.taxis.map{$0.id} ?? []),authoredBusIDs:Set(preparedTraffic?.buses.map{$0.id} ?? []),authoredSedanIDs:Set(preparedTraffic?.sedans.map{$0.id} ?? []).union(replacedRoadIDs),authoredSUVIDs:Set(preparedTraffic?.suvs.map{$0.id} ?? [])) ?? 0
        // Two bounded instance batches; transparent draws are deferred until
        // after the world opaque queue. No per-vehicle asset or physics state.
        let trafficEye=V14SedanPilot.eye(params:params,mode:cameraMode)
        var trafficTriangles=0
        if let parkingFrame{
            do{
                encoder.setFragmentTexture(shadow,index:0)
                encoder.setFragmentBytes(&environment,length:MemoryLayout<V9Environment>.stride,index:6)
                try parkingFrame.drawOpaque(encoder:encoder,params:params,mode:cameraMode,camera:trafficEye)
                encoder.setDepthStencilState(depth)
            }catch{encoder.endEncoding();parkingRenderLane.suspend(now:now);model.journal.record("v15Parking","opaque rejected: \(error)");return}
        }
        do{
            encoder.setFragmentTexture(shadow,index:0)
            encoder.setFragmentBytes(&environment,length:MemoryLayout<V9Environment>.stride,index:6)
            for (renderer,poses) in trafficBatches where !poses.isEmpty{
                trafficTriangles+=try renderer.draw(encoder:encoder,pose:matrix_identity_float4x4,params:params,mode:cameraMode,camera:trafficEye,overrides:[:],transparent:false,instances:poses)
            }
            encoder.setDepthStencilState(depth)
        }catch{
            encoder.endEncoding();trafficTaxi=nil;trafficBus=nil;trafficSedan=nil;trafficSUV=nil;roadFleetRenderers.removeAll()
            model.journal.record("v14Traffic","opaque fallback: "+String(describing:error));return
        }
        // Restore static-scene bindings, retaining the original long-period
        // harbor clock rather than imposing the shorter precipitation clock.
        encoder.setFragmentTexture(shadow,index:0)
        encoder.setFragmentTexture(urbanEnvironment.landUse,index:1)
        encoder.setFragmentBytes(&environment,length:MemoryLayout<V9Environment>.stride,index:6)
        var staticUrban=urban
        staticUrban.x=facadeComparison ? 0:Float(frame.seconds.truncatingRemainder(dividingBy:86400))
        encoder.setFragmentBytes(&staticUrban,length:16,index:9)
        lamps.withUnsafeBufferPointer{ptr in
            if let p=ptr.baseAddress{encoder.setFragmentBytes(p,length:ptr.count*16,index:7)}
        }
        // Vehicle materials can change fragment bindings on the same encoder.
        // Restore the full road/sidewalk PBR state before the static draw.
        streetMaterials?.bind(encoder,enabled:!facadeComparison && !libertyCapture && pressureLevel==0)
        // Restore shared camera buffers after actor bindings.
        encoder.setVertexBytes(&cameraMode,length:16,index:3)
        // Static/scenery/street share camera constants. Preserve geometry
        // order and per-cell bindings; suppress only redundant state changes.
        var meshPipelineKind = -1,meshPipelineChanges=0,meshDraws=0
        func selectMeshPipeline(_ kind:Int){
            guard meshPipelineKind != kind else{return}
            meshPipelineKind=kind;meshPipelineChanges+=1
            encoder.setRenderPipelineState(kind==2 ? materialPipeline:kind==1 ? attributePipeline:staticPipeline)
        }
        selectMeshPipeline(0)
        encoder.setVertexBytes(&params,length:16,index:1)
        var staticTriangles = 0
        for chunk in staticSnapshot.chunks {
            guard let buffer=staticBuffers[chunk.id] else { continue }
            if !chunk.attributes.isEmpty {
                guard let attributes=staticAttributeBuffers[chunk.id] else{continue}
                if !chunk.materialIDs.isEmpty {
                    let materialBound=separateSimulation ? staticMaterials.bindCandidate(chunk,encoder:encoder):staticMaterials.bind(chunk,device:device,encoder:encoder,reserve:reserveAllocation)
                    guard materialBound else{allocationError=true;continue}
                    selectMeshPipeline(2)
                }else{selectMeshPipeline(1)}
                encoder.setVertexBuffer(attributes,offset:0,index:4)
            }else{selectMeshPipeline(0)}
            var origin=SIMD2<Float>(Float(chunk.id.x)*64,Float(chunk.id.z)*64)
            encoder.setVertexBuffer(buffer,offset:0,index:0)
            encoder.setVertexBytes(&origin,length:MemoryLayout<SIMD2<Float>>.stride,index:2)
            encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:chunk.vertices.count);meshDraws+=1
            staticTriangles += chunk.vertices.count/3
        }
        // Only secondary opaque mesh queues: retain the full static ground
        // submission proof, physics, cache residency and shadow caster set.
        // Diagnostic opt-out supports exact same-route visual A/B capture.
        let meshCullEnabled = !facadeComparison && !libertyCapture && !ProcessInfo.processInfo.arguments.contains("--nyc-v15-no-mesh-frustum")
        let meshFrustum=V8ViewFrustum(params:params,mode:cameraMode)
        var meshFrustumCulled=0,meshFrustumTriangles=0
        var sceneryTriangles=0
        for chunk in scenery.chunks {
            if meshCullEnabled && meshFrustum.excludesMesh(chunk){
                meshFrustumCulled+=1;meshFrustumTriangles+=chunk.vertices.count/3;continue
            }
            guard let buffer=sceneryBuffers[chunk.id] else {continue}
            if !chunk.attributes.isEmpty {
                guard let attributes=sceneryAttributeBuffers[chunk.id] else{continue}
                if !chunk.materialIDs.isEmpty {
                    let materialBound=separateSimulation ? sceneryMaterials.bindCandidate(chunk,encoder:encoder):sceneryMaterials.bind(chunk,device:device,encoder:encoder,reserve:reserveAllocation)
                    guard materialBound else{allocationError=true;continue}
                    selectMeshPipeline(2)
                }else{selectMeshPipeline(1)}
                encoder.setVertexBuffer(attributes,offset:0,index:4)
            }else{selectMeshPipeline(0)}
            var origin=SIMD2<Float>(Float(chunk.id.x)*64,Float(chunk.id.z)*64)
            encoder.setVertexBuffer(buffer,offset:0,index:0)
            encoder.setVertexBytes(&origin,length:8,index:2)
            encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:chunk.vertices.count);meshDraws+=1
            sceneryTriangles += chunk.vertices.count/3
        }
        selectMeshPipeline(0)
        var streetTriangles=0
        for chunk in street.chunks {
            if meshCullEnabled && meshFrustum.excludesMesh(chunk){
                meshFrustumCulled+=1;meshFrustumTriangles+=chunk.vertices.count/3;continue
            }
            guard let buffer=streetBuffers[chunk.id] else{continue}
            var origin=SIMD2<Float>(Float(chunk.id.x)*64,Float(chunk.id.z)*64)
            encoder.setVertexBuffer(buffer,offset:0,index:0)
            encoder.setVertexBytes(&origin,length:8,index:2)
            encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:chunk.vertices.count);meshDraws+=1
            streetTriangles += chunk.vertices.count/3
        }
        // Reuse the parallel discovery owner's verified resident portal
        // list; the renderer has no native world access and no new buffers.
        if simulation.candidate,walking,!facadeComparison,!libertyCapture,pressureLevel==0{
            let ready=frame.retailNearby.filter{portal in
                guard let approach=portal.approachCell else{return false}
                return readyActorCells.contains(V8CellID(x:portal.cell.x,z:portal.cell.z)) &&
                    readyActorCells.contains(V8CellID(x:approach.x,z:approach.z))
            }
            selectMeshPipeline(0)
            for frontage in marketFrontageCache.update(ready){
                var origin=frontage.origin
                encoder.setVertexBytes(&origin,length:8,index:2)
                frontage.vertices.withUnsafeBufferPointer{pointer in
                    if let base=pointer.baseAddress{
                        encoder.setVertexBytes(base,length:pointer.count*16,index:0)
                        encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:pointer.count)
                    }
                }
                meshDraws+=1;streetTriangles+=frontage.triangles
            }
        }else{marketFrontageCache.clear()}
        let terrainTriangles=terrainRenderer?.draw(device:device,encoder:encoder,params:params,mode:cameraMode,pressure:pressureLevel,staticPipeline:staticPipeline,attributePipeline:attributePipeline,materialPipeline:materialPipeline,reserveGPU:reserveAllocation,readHints:farReadHints,candidate:separateSimulation) ?? 0
        encoder.setRenderPipelineState(staticPipeline)
        // Original harbor plane at y=-2.2; draw only observer-local portion.
        // Source-scale analytic waves; no shoreline geometry or physics change.
        encoder.setRenderPipelineState(harborPipeline)
        let loX=max(-30000.0,stats.x-1200),hiX=min(30000.0,stats.x+1200)
        let loZ=max(-30050.0,stats.z-1200),hiZ=min(29950.0,stats.z+1200)
        if loX<hiX && loZ<hiZ {
            let a=Float(loX-stats.x),b=Float(hiX-stats.x),c=Float(loZ-stats.z),e=Float(hiZ-stats.z),rgb=Float(0x355a70)
            let sea=[SIMD4<Float>(a,-2.2,c,rgb),SIMD4<Float>(a,-2.2,e,rgb),SIMD4<Float>(b,-2.2,c,rgb),
                     SIMD4<Float>(b,-2.2,c,rgb),SIMD4<Float>(a,-2.2,e,rgb),SIMD4<Float>(b,-2.2,e,rgb)]
            var origin=SIMD2<Float>(Float(stats.x),Float(stats.z))
            encoder.setVertexBytes(&params,length:16,index:1)
            encoder.setVertexBytes(&origin,length:8,index:2)
            sea.withUnsafeBufferPointer{ptr in
                if let p=ptr.baseAddress {
                    encoder.setVertexBytes(p,length:ptr.count*16,index:0)
                    encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:6)
                }
            }
        }
        encoder.setRenderPipelineState(staticPipeline)
        let streetSignalSamples:[V14StreetSignalSample]=facadeComparison ? []:frame.actors.signals.compactMap{p in
            // Signal authority is independent of visual/physics cell residency.
            guard p.x.isFinite,p.z.isFinite else{return nil}
            return .init(x:p.x,z:p.z,dx:p.dx,dz:p.dz,state:p.state)
        }
        let furnitureTriangles=furnitureRenderer?.draw(encoder:encoder,params:params,mode:cameraMode,pressure:pressureLevel,signals:streetSignalSamples) ?? 0
        let furnitureInstances=furnitureRenderer?.instanceCount ?? 0
        let synchronizedSignals=furnitureRenderer?.synchronizedSignalCount ?? 0
        let authoredHydrants=furnitureRenderer?.authoredHydrantCount ?? 0,authoredLamps=furnitureRenderer?.authoredLampCount ?? 0
        let authoredPropReady=furnitureRenderer?.authoredReady ?? 0
        let authoredSignalHeads=furnitureRenderer?.authoredSignalCount ?? 0
        let authoredEscapeGuards=furnitureRenderer?.authoredEscapeCount ?? 0
        let authoredEscapePlatforms=furnitureRenderer?.authoredEscapePlatforms ?? 0
        let authoredEscapeFlights=furnitureRenderer?.authoredEscapeFlights ?? 0
        let authoredEscapeLadders=furnitureRenderer?.authoredEscapeLadders ?? 0
        let authoredSubway=furnitureRenderer?.authoredSubwayCount ?? 0
        let authoredSurface=furnitureRenderer?.authoredSurfaceCount ?? 0
        let authoredStanding=furnitureRenderer?.authoredStandingCount ?? 0
        let authoredTraffic=trafficBatches.reduce(0){$0+$1.1.count}
        let authoredPlayer=pilot != nil ? 1:0
        let authoredRoads=streetMaterials?.authoredReady==true && !facadeComparison && !libertyCapture && pressureLevel==0 ? 1:0
        streetTriangles+=furnitureTriangles
        let trees=treeRenderer?.draw(device:device,encoder:encoder,params:params,mode:cameraMode,time:facadeComparison ? 0:Float(frame.seconds.truncatingRemainder(dividingBy:3600)),pressure:pressureLevel,reserveGPU:reserveAllocation) ?? 0
        let treeTriangles=treeRenderer?.triangleCount ?? 0
        let taxiCount=actorRenderer?.taxiCount ?? 0
        let brakeCount=actorRenderer?.brakeCount ?? 0
        let personTriangles=personRenderer?.draw(encoder:encoder,params:params,mode:cameraMode,walk:walk,visible:walking && walk.ready != 0 && !firstPerson,dt:timestep) ?? 0
        let contactGain=personRenderer?.landedGain ?? 0
        let contactEncodedAt=ProcessInfo.processInfo.systemUptime
        // The captured Manhattan sidewalk tracks are ground-level. Only
        // draw in resident physics cells, using the same original person mesh.
        let pedestrianTriangles=personRenderer?.drawCrowd(encoder:encoder,params:params,mode:cameraMode,
            poses:facadeComparison ? []:frame.actors.pedestrians,ready:readyActorCells,dt:timestep,environment:environment,shadow:shadow) ?? 0
        streetTriangles+=pedestrianTriangles
        var rideTriangles=personRenderer?.drawRide(encoder:encoder,params:params,mode:cameraMode,ride:ride,motor:rideMode==2,visible:riding && ride.ready != 0,paint:paintSettings[rideMode==2 ? .motorcycle:.bicycle].rawValue,externalVehicle:pilotIsMobility && riding) ?? 0
        var heliTriangles=personRenderer?.drawFlight(encoder:encoder,params:params,mode:cameraMode,flight:flight,visible:flying && !pilotIsMobility,paint:paintSettings[.helicopter].rawValue) ?? 0
        streetTriangles+=personRenderer?.drawParked(encoder:encoder,params:params,mode:cameraMode,vehicles:facadeComparison ? []:frame.parkedVehicles,ready:readyActorCells,paints:paintSettings) ?? 0
        encoder.setFragmentBytes(&environment,length:MemoryLayout<V9Environment>.stride,index:6)
        if let pilot{
            do{
                encoder.setFragmentTexture(shadow,index:0)
                let pose=pilotPose,joints=pilotJoints
                let eye=V14SedanPilot.eye(params:params,mode:cameraMode)
                let paint:Int?=pilotIsMobility ? nil:paintSettings[.sedan].rawValue
                let opaque=try pilot.draw(encoder:encoder,pose:pose,params:params,mode:cameraMode,camera:eye,overrides:joints,transparent:false,paint:paint,night:environment.state.x,brake:actorRenderer?.playerBrakeIndicator ?? 0)
                let glass=try pilot.draw(encoder:encoder,pose:pose,params:params,mode:cameraMode,camera:eye,overrides:joints,transparent:true,paint:paint,night:environment.state.x,brake:actorRenderer?.playerBrakeIndicator ?? 0)
                if pilotIsMobility && riding{rideTriangles+=opaque+glass}
                else if pilotIsMobility && flying{heliTriangles+=opaque+glass}
                else{streetTriangles+=opaque+glass}
                encoder.setDepthStencilState(depth)
            }catch{
                // Do not commit a partially encoded replacement frame.
                encoder.endEncoding();disablePilot("draw fallback: "+String(describing:error))
                return
            }
        }
        do{
            // Compute observer distances once; preserve the same back-to-front
            // ordering and do not enqueue a glass pass for an opaque-only asset.
            let glass=trafficBatches.filter{$0.0.hasTransparentDraws}.flatMap{batch in
                batch.1.map{instance in
                    let p=instance.pose
                    return (batch.0,p,simd_length_squared(SIMD3<Float>(p.x,p.y,p.z)-trafficEye))
                }
            }.sorted{$0.2>$1.2}
            if !glass.isEmpty{
                encoder.setFragmentTexture(shadow,index:0)
                encoder.setFragmentBytes(&environment,length:MemoryLayout<V9Environment>.stride,index:6)
            }
            for (renderer,p,_) in glass{
                let c=cos(p.w),s=sin(p.w)
                let pose=simd_float4x4(columns:(SIMD4(c,0,-s,0),SIMD4(0,1,0,0),SIMD4(s,0,c,0),SIMD4(p.x,p.y,p.z,1)))
                trafficTriangles+=try renderer.draw(encoder:encoder,pose:pose,params:params,mode:cameraMode,camera:trafficEye,overrides:[:],transparent:true)
            }
            streetTriangles+=trafficTriangles
            encoder.setDepthStencilState(depth)
        }catch{
            encoder.endEncoding();trafficTaxi=nil;trafficBus=nil;trafficSedan=nil;trafficSUV=nil;roadFleetRenderers.removeAll()
            model.journal.record("v14Traffic","glass fallback: "+String(describing:error));return
        }
        if let parkingFrame{
            do{
                encoder.setFragmentTexture(shadow,index:0)
                encoder.setFragmentBytes(&environment,length:MemoryLayout<V9Environment>.stride,index:6)
                try parkingFrame.drawTransparent(encoder:encoder,params:params,mode:cameraMode,camera:trafficEye)
                streetTriangles+=parkingFrame.triangles
                encoder.setDepthStencilState(depth)
            }catch{encoder.endEncoding();parkingRenderLane.suspend(now:now);model.journal.record("v15Parking","transparent rejected: \(error)");return}
        }
        if !facadeComparison{streetTriangles+=actorRenderer?.drawContactShadows(encoder:encoder,params:params,mode:cameraMode) ?? 0}
        if !facadeComparison{streetTriangles+=steamRenderer?.drawShafts(encoder:encoder,params:params,mode:cameraMode,time:frame.seconds) ?? 0}
        actorRenderer?.drawBusGlazing(encoder:encoder,params:params,mode:cameraMode)
        if frame.roadFamily==0 && driving && firstPerson && !usePilotCockpit && !facadeComparison{actorRenderer?.drawCockpitGlazing(encoder:encoder,params:params,mode:cameraMode,drive:drive,dynamics:frame.driveDynamics)}
        if !facadeComparison{streetTriangles+=actorRenderer?.drawLampFlares(encoder:encoder,params:params,mode:cameraMode,height:scene.texture.height,night:environment.state.x) ?? 0}
        let steamPuffs=facadeComparison ? 0:(steamRenderer?.draw(encoder:encoder,params:params,mode:cameraMode,time:frame.seconds) ?? 0)
        streetTriangles+=steamPuffs*2
        encoder.endEncoding()
        // A failed GPU allocation is not a valid partial world frame.
        if allocationDeferred || (simulation.candidate && allocationError){
            deferResourceFrame(now:now,urgent:!allocationDeferred);return
        }
        let sceneEncodeMS=(CACurrentMediaTime()-sceneEncodeStart)*1000
        let compositeStart=CACurrentMediaTime()
        guard hdr.composite(command:command,scene:scene.texture,depth:scene.depth,drawable:drawable.texture,legacy:cameraMode.w>0.5,params:params,mode:cameraMode,pressure:pressureLevel,weather:weatherUniform,roofCovered:frame.roofCovered) else {fatal("HDR composite encoding failed");return}
        let compositeEncodeMS=(CACurrentMediaTime()-compositeStart)*1000
        let shouldReport = now-lastReport >= (cadence.fps==30 && (lowPower || decision.reason=="thermal" || preferences.profile == .endurance) ? 0.5:0.25)
        if shouldReport {
            lastReport = now
            let speed=Int((flying ? hypot(stats.vx,stats.vz):riding ? ride.speed:walking ? walk.speed:abs(drive.speed))*3.6)
            let pose=V10MapPose(x:stats.x,z:stats.z,heading:flying ? flight.heading:riding ? ride.heading:walking ? walk.heading:driving ? drive.heading : -Double(yaw))
            let motionSpeed=flying ? hypot(stats.vx,stats.vz):riding ? ride.speed:abs(drive.speed)
            let motionBlocked=flying ? flight.blocked:riding ? ride.blocked:drive.blocked
            let slip=driving ? frame.driveDynamics.slip:0
            let heave=driving ? frame.driveDynamics.heave:0
            DispatchQueue.main.async { [weak model] in
                model?.speedKPH=speed;model?.mapPose=pose;model?.altitude=flying ? Int(flight.altitude.rounded(.up)):0
                model?.flightVertical=flying ? flight.verticalSpeed:0
                model?.flightStatus=flight.blocked==0 ? "Clear":flight.blocked==1 ? "Streaming…":flight.blocked==2 ? "Clearance blocked":"No landing surface"
                model?.sampleVehicleHaptics(mode:active,now:now,speed:motionSpeed,blocked:motionBlocked,slip:slip,heave:heave)
            }
        }
        let errors:[String?]=[snapshot.error,staticSnapshot.error,scenery.error,skyline.error,street.error,
            boroughRenderer?.error,terrainRenderer?.error,physicsError,actorRenderer?.error,personRenderer?.error,treeRenderer?.error,streetLights?.error,furnitureRenderer?.error,
            allocationError ? "Metal buffer allocation failed" : nil]
        let faults=V15FrameFaultDomains(visual:errors,actor:frame.actorError)
        let issue=faults.fullIssue
        // Independent renderer allocation failures must not publish a
        // partial candidate scene. Other data faults remain diagnostic.
        if simulation.candidate,(errors+[frame.actorError]).compactMap({$0}).contains(where:{
            $0.contains("GPU allocation failed") || $0=="Tree instance allocation" || $0=="Borough compute scratch allocation failed"
        }){deferResourceFrame(now:now,urgent:true);return}
        let openingErrors=[snapshot.openFailure,staticSnapshot.openFailure,scenery.openFailure,skyline.openFailure,street.openFailure,boroughRenderer?.openFailure,terrainRenderer?.openFailure]
        if let openingError=openingErrors.compactMap({$0}).first {fatal(openingError)}
        let resourcesReady = !massingContinuity && (!separateSimulation || Set(pairs.keys).isSubset(of:readyActorCells)) && snapshot.activeReady && staticSnapshot.activeReady && scenery.opened && skyline.opened && street.activeReady &&
            boroughRenderer?.opened == true && terrainRenderer?.opened == true && actorRenderer?.ready == true && personRenderer?.ready == true && treeRenderer?.ready == true && streetLights?.ready == true && furnitureRenderer?.ready == true
        let drivingStatus = ["clear","waiting for cells","building collision","no ground"]
        let motion = driving ? " / \(Int(abs(drive.speed)*3.6)) km/h / \(drivingStatus[min(Int(drive.blocked),3)])" : ""
        let detail = "visual cells \(snapshot.chunks.count)/\(massDemands.filter{$0.priority<=2}.count) / physics cells \(physicalIDs.count) / skyline \(skylineCount) / instances \(count3D) / triangles \(staticTriangles) / borough candidates \(boroughCount) / street \(streetTriangles) / scenery \(sceneryTriangles) / terrain \(terrainTriangles) / trees \(trees) / taxis \(taxiCount) / actors \(actors) / I/O \(snapshot.pending+staticSnapshot.pending+scenery.pending)" + motion
        let message = issue.map { faults.visualIssue == nil && faults.recoverableActor != nil ? "WARN: NPC simulation held · \($0)" : "FAIL: \($0)" } ?? ((massingContinuity ? "Continuity presentation / " : !resourcesReady ? "Preparing required resources / " : count3D > 0 ? "GPU submitted original massing / " : "No original massing yet / ") + detail)
        let logMetrics=now-lastMetricLog>=1
        if logMetrics && !resourcesReady{
            logger.notice("V14_BOOTSTRAP_PENDING session=\(self.model.journal.session,privacy:.public) mass=\(snapshot.activeReady) static=\(staticSnapshot.activeReady) scenery=\(scenery.opened) skyline=\(skyline.opened) street=\(street.activeReady) borough=\(self.boroughRenderer?.opened == true) terrain=\(self.terrainRenderer?.opened == true) actors=\(self.actorRenderer?.ready == true) person=\(self.personRenderer?.ready == true) trees=\(self.treeRenderer?.ready == true) lights=\(self.streetLights?.ready == true) furniture=\(self.furnitureRenderer?.ready == true) issue=\(issue ?? "none",privacy:.public)")
        }
        let needResourceMetrics=logMetrics || shouldReport
        let nearCPU=snapshot.bytes+staticSnapshot.bytes+scenery.bytes+skyline.bytes+street.bytes
        let coarseCPU=parkingRenderLane.cpuBytes+(boroughRenderer?.cpuBytes ?? 0)+(terrainRenderer?.cpuBytes ?? 0)+(treeRenderer?.cpuBytes ?? 0)+(sedanPilot?.cpuBytes ?? 0)+(mobilityPilot?.renderer.cpuBytes ?? 0)+(trafficTaxi?.cpuBytes ?? 0)+(trafficBus?.cpuBytes ?? 0)+(trafficSedan?.cpuBytes ?? 0)+(trafficSUV?.cpuBytes ?? 0)+roadFleetRenderers.values.reduce(0){$0+$1.renderer.cpuBytes}
        let cpuBytes=nearCPU+coarseCPU
        // These totals only feed the periodic report/ledger. Avoid scanning
        // all cache dictionaries on every 60 Hz frame.
        var nearGPU=0,coarseGPU=0,hdrBytes=0,gpuBytes=0
        if needResourceMetrics{
            let staticGPU=staticBuffers.values.reduce(0){$0+$1.length}+staticAttributeBuffers.values.reduce(0){$0+$1.length}+staticMaterials.bytes
            let sceneryGPU=sceneryBuffers.values.reduce(0){$0+$1.length}+sceneryAttributeBuffers.values.reduce(0){$0+$1.length}+sceneryMaterials.bytes
            let streetGPU=streetBuffers.values.reduce(0){$0+$1.length}
            let massGPU=(massBuffer?.length ?? 0)+(skylineBuffer?.length ?? 0)
            nearGPU=massGPU+staticGPU+sceneryGPU+streetGPU+urbanEnvironment.bytes+sourceArtwork.bytes+waterWave.bytes+(steamRenderer?.bytes ?? 0)+(streetMaterials?.bytes ?? 0)
            let terrainGPU=(boroughRenderer?.gpuBytes ?? 0)+(terrainRenderer?.gpuBytes ?? 0)
            let actorGPU=(treeRenderer?.gpuBytes ?? 0)+(actorRenderer?.gpuBytes ?? 0)+(furnitureRenderer?.gpuBytes ?? 0)
            coarseGPU=terrainGPU+actorGPU+(personRenderer?.gpuBytes ?? 0)+(sedanPilot?.residentBytes ?? 0)+(mobilityPilot?.renderer.residentBytes ?? 0)+(trafficTaxi?.residentBytes ?? 0)+(trafficBus?.residentBytes ?? 0)+(trafficSedan?.residentBytes ?? 0)+(trafficSUV?.residentBytes ?? 0)+roadFleetRenderers.values.reduce(0){$0+$1.renderer.residentBytes}
            coarseGPU+=parkingRenderLane.residentBytes
            hdrBytes=hdr.allocatedBytes();gpuBytes=nearGPU+coarseGPU+(shadows?.allocatedBytes ?? 0)+hdrBytes
        }
        let metalAllocated=logMetrics ? Int(device.currentAllocatedSize):0
        let headroom=memoryHeadroom
        let cacheLimit=expandedCache ? 208:136
        if logMetrics {lastMetricLog=now}
        let nearIO=snapshot.pending+staticSnapshot.pending+scenery.pending+skyline.pending+street.pending
        let coarseIO=(boroughRenderer?.pending ?? 0)+(terrainRenderer?.pending ?? 0)
        let additionalIO=(treeRenderer?.pending ?? 0)+(furnitureRenderer?.pending ?? 0)
        let captureIO=nearIO+coarseIO+additionalIO
        if logMetrics {
            _ = model.journal.resources.observe(.init(nearCPU:nearCPU,coarseCPU:coarseCPU,nearGPU:nearGPU,coarseGPU:coarseGPU,hdr:hdrBytes,shadow:shadows?.allocatedBytes ?? 0,metalAllocated:metalAllocated,headroom:Int(clamping:headroom),nearBudget:cacheLimit*1024*1024,pendingIO:captureIO,epoch:frameEpoch,timestamp:now))
        }
        let captureLegacy=cameraMode.w>0.5 ? 1:0
        let libertyTriangles=terrainRenderer?.libertyTriangles ?? 0
        let libertyPending=terrainRenderer?.pending ?? -1
        let libertyReady=libertyCapture && terrainRenderer?.opened == true && libertyTriangles>1806 && libertyPending==0 && pressureLevel==0
        let captureYaw=params.w
        let savedObserver=V8ObserverCheckpoint(x:stats.x,z:stats.z,yaw:Double(params.w),roadFleet:frame.roadFleet,parkedVehicles:frame.parkedVehicles.isEmpty ? nil:frame.parkedVehicles)
        let completedStatic = staticTriangles
        // Expected geometry derives from the same validated resident chunks
        // selected for this frame, not a global Midtown instance threshold.
        let expectedMassing=expectedUniqueMassing
        let continuityPresentation=massingContinuity
        let expectedStatic=staticSnapshot.chunks.reduce(0){$0+$1.vertices.count/3}
        let expectedTerrain=terrainRenderer?.expectedTriangles ?? 0
        let terrainReady=terrainRenderer?.activeReady == true
        let proofWidth=drawable.texture.width,proofHeight=drawable.texture.height
        let proofBuild=Bundle.main.object(forInfoDictionaryKey:"NYCBuildCommit") as? String ?? ""
        let hasLines = count3D > 0
        let semaphore = frames
        guard let receipt=model.journal.beginGPUFrame(epoch:frameEpoch) else{startupBlocked("GPU journal admission denied");return}
        let journal=model.journal
        let photo=separateSimulation && !libertyCapture && !facadeComparison && resourcesReady && issue==nil ?
            encodePhoto(device:device,command:command,hdr:hdr,scene:scene,legacy:cameraMode.w>0.5,
                params:params,mode:cameraMode,pressure:pressureLevel,weather:weatherUniform,roofCovered:frame.roofCovered):nil
        let tracked=simulation.candidate ? trackedStreamResources():[]
        if simulation.candidate{journal.resources.updateTrackedGPUResident(tracked)}
        guard journal.resources.admit(id:receipt.id,epoch:receipt.epoch,bytes:scene.bytes+(photo?.allocationBytes ?? 0),tracked:tracked) else{
            if let photo{completePhoto(photo,qualified:false,epoch:receipt.epoch)}
            _ = journal.finishGPUFrame(receipt)
            let invalid=tracked.filter{$0.bytes<=0 || $0.bytes>256*1024*1024}
            let leaseState=journal.resources.snapshot()
            let grouped=Dictionary(grouping:tracked,by:{$0.key})
            let conflicts=grouped.values.filter{Set($0.map{$0.bytes}).count>1}.count
            logger.error("V14_GPU_ADMISSION_REJECTED session=\(journal.session,privacy:.public) tracked=\(tracked.count,privacy:.public) invalid=\(invalid.count,privacy:.public) conflicts=\(conflicts,privacy:.public) leases=\(leaseState.leases,privacy:.public) sceneBytes=\(scene.bytes,privacy:.public)")
            fatal("GPU resource ledger admission mismatch");return
        }
        let cpuMS=(CACurrentMediaTime()-now)*1000
        let reportedGPUBytes=gpuBytes
        // Capture immutable evidence before the asynchronous completion.
        // The three CPU timings are encoder costs, NOT individual GPU times.
        let parkingSeal=try? parkingFrame?.sealForOwner()
        let parkingInbox=simulation.parkingCompletions
        let legacyDiagnosticTerrain=libertyCapture ? (libertyReady ? libertyTriangles:0):nil
        command.addCompletedHandler { [weak self] cb in
            defer { hdr.release(scene);_ = journal.resources.release(id:receipt.id,epoch:receipt.epoch);semaphore.signal() }
            // Read indirect GPU counts before releasing this frame slot.
            let candidateResult:(accepted:Bool,first:Bool,qualified:Bool,newEpoch:Bool)?
            if separateSimulation && cb.status == .completed {
                let evidence=V8RuntimeJournal.SceneEvidence(build:proofBuild,session:journal.session,epoch:frameEpoch,tick:frame.tick,
                    width:proofWidth,height:proofHeight,x:stats.x,z:stats.z,altitude:flying ? flight.altitude:0,
                    flying:flying,resourcesReady:resourcesReady,terrainReady:terrainReady,
                    expectedMassing:expectedMassing,encodedMassing:count3D,expectedStatic:expectedStatic,encodedStatic:completedStatic,
                    expectedTerrain:expectedTerrain,encodedTerrain:terrainTriangles,boroughVisible:boroughDraw?.completedCount ?? 0)
                candidateResult=journal.completeScene(receipt,evidence:evidence,issue:faults.visualIssue)
            }else{candidateResult=nil}
            let legacyResult:(accepted:Bool,first:Bool)?
            if !separateSimulation && cb.status == .completed{
                legacyResult=journal.completeLegacyScene(receipt,massing:count3D,triangles:completedStatic,
                    issue:faults.visualIssue,resourcesReady:resourcesReady,
                    diagnosticTerrain:legacyDiagnosticTerrain)
            }else{legacyResult=nil}
            let accepted=candidateResult?.accepted ?? legacyResult?.accepted ?? journal.finishGPUFrame(receipt)
            guard let self else{return}
            if let photo{self.completePhoto(photo,qualified:accepted && cb.status == .completed && candidateResult?.qualified==true,epoch:frameEpoch)}
            guard accepted else{return}
            if candidateResult?.qualified==true,faults.allowsSimulationDependentEvidence,journal.accepts(frameEpoch),let completion=parkingSeal?(cb){
                _ = parkingInbox.offer(scope:frameEpoch,frame:completion.frame,value:completion)
            }
            if cb.status != .completed {
                let detail="GPU \(cb.error?.localizedDescription ?? "command error")"
                if journal.scopedFailure(detail,epoch:frameEpoch){
                    self.audio.setActive(false)
                    self.logger.error("V8_RUNTIME_FAILURE session=\(journal.session,privacy:.public) reason=\(detail,privacy:.public)")
                    V12DiagnosticArchive.shared.submit(journal.diagnosticSnapshot())
                    self.report("FAIL: "+detail)
                    DispatchQueue.main.async{[weak model=self.model] in model?.persist()}
                }
            }
            else {
                guard journal.accepts(frameEpoch) else{return}
                let first=candidateResult?.first ?? legacyResult?.first ?? false
                if first {
                    self.logger.notice("V8_RUNTIME_FIRST_FRAME session=\(journal.session,privacy:.public) massing=\(count3D,privacy:.public) static=\(completedStatic,privacy:.public)")
                }
                if contactGain>0 && resourcesReady && issue==nil && canMove && !facadeComparison{
                    self.audio.submitContact(gain:contactGain,receipt:receipt.id,epoch:frameEpoch,encodedAt:contactEncodedAt)
                }
                if hasLines && issue == nil { self.logFirstMassing(count3D) }
                if completedStatic > 0 && issue == nil { self.logStatic(completedStatic) }
                let boroughVisible=boroughDraw?.completedCount ?? 0
                let gpuMS=cb.gpuEndTime>cb.gpuStartTime ? (cb.gpuEndTime-cb.gpuStartTime)*1000 : -1
                self.model.frameGovernor.complete(cpu:cpuMS,gpu:gpuMS,thermal:thermal,pressure:pressureLevel,canPromote:canPromote && (resourcesReady || (continuityPresentation && cadence.fps==60)) && issue==nil,generation:cadence.generation)
                self.model.frameEvidence.complete(epoch:receipt.epoch,frame:receipt.id,cpuMS:cpuMS,gpuMS:gpuMS)
                journal.deviceTrace.frame(cpuMS:cpuMS,gpuMS:gpuMS,pressure:pressureLevel)
                if logMetrics {
                    let pacing=self.model.frameGovernor.snapshot()
                    self.logger.notice("V10_A15_RUNTIME session=\(journal.session,privacy:.public) target=\(pacing.targetFPS,privacy:.public) submitted=\(pacing.submitted,privacy:.public) completed=\(pacing.completed,privacy:.public) backpressure=\(pacing.backpressure,privacy:.public) metal_allocated=\(metalAllocated,privacy:.public) headroom=\(headroom,privacy:.public) near_budget_mib=\(cacheLimit,privacy:.public)")
                    journal.record("a15","target=\(pacing.targetFPS) submitted=\(pacing.submitted) completed=\(pacing.completed) backpressure=\(pacing.backpressure) metal=\(metalAllocated) headroom=\(headroom) nearMiB=\(cacheLimit)")
                    journal.recordRenderPass(.init(shadowCPUms:shadowEncodeMS,sceneCPUms:sceneEncodeMS,
                        compositeCPUms:compositeEncodeMS,gpuCommandMS:gpuMS,shadowConsidered:shadowSubmission.meshConsidered,
                        shadowCulled:shadowSubmission.meshCulled,shadowDraws:shadowSubmission.meshDraws,
                        shadowTriangles:shadowSubmission.meshTriangles,shadowMass:shadowSubmission.massInstances,
                        meshDraws:meshDraws,meshPipelineChanges:meshPipelineChanges,meshFrustumCulled:meshFrustumCulled,
                        meshFrustumTriangles:meshFrustumTriangles,meshCullEnabled:meshCullEnabled,
                        visualFault:faults.visualIssue != nil,massingContinuity:continuityPresentation,
                        actorRejected:faults.recoverableActor),receipt:receipt)
                }
                if logMetrics && resourcesReady && issue==nil {
                    self.logger.notice("V10_FLIGHT_COMPLETED session=\(journal.session,privacy:.public) triangles=\(heliTriangles,privacy:.public) altitude=\(flight.altitude,privacy:.public)")
                    self.logger.notice("V10_RIDE_COMPLETED session=\(journal.session,privacy:.public) mode=\(rideMode,privacy:.public) triangles=\(rideTriangles,privacy:.public) speed=\(ride.speed,privacy:.public)")
                    self.logger.notice("V10_WALK_COMPLETED session=\(journal.session,privacy:.public) triangles=\(personTriangles,privacy:.public) distance=\(walk.distance,privacy:.public)")
                    self.logger.notice("V9_VEHICLES_COMPLETED session=\(journal.session,privacy:.public) actors=\(actors,privacy:.public) taxis=\(taxiCount,privacy:.public) brakes=\(brakeCount,privacy:.public)")
                    self.logger.notice("V9_TREES_COMPLETED session=\(journal.session,privacy:.public) instances=\(trees,privacy:.public) triangles=\(treeTriangles,privacy:.public)")
                    self.logger.notice("V9_FURNITURE_COMPLETED session=\(journal.session,privacy:.public) instances=\(furnitureInstances,privacy:.public) triangles=\(furnitureTriangles,privacy:.public) synchronizedSignals=\(synchronizedSignals,privacy:.public)")
                    self.logger.notice("V9_STREET_COMPLETED session=\(journal.session,privacy:.public) triangles=\(streetTriangles,privacy:.public)")
                }
                if logMetrics && resourcesReady && issue==nil && !facadeComparison{
                    self.logger.notice("V14_STREET_GPU_COMPLETED session=\(journal.session,privacy:.public) synchronizedSignals=\(synchronizedSignals,privacy:.public) furniture=\(furnitureInstances,privacy:.public) traffic=\(authoredTraffic,privacy:.public) player=\(authoredPlayer,privacy:.public) hydrants=\(authoredHydrants,privacy:.public) lamps=\(authoredLamps,privacy:.public) propReady=\(authoredPropReady,privacy:.public) sourceSignalHeads=\(authoredSignalHeads,privacy:.public) escapeGuards=\(authoredEscapeGuards,privacy:.public) escapePlatforms=\(authoredEscapePlatforms,privacy:.public) escapeFlights=\(authoredEscapeFlights,privacy:.public) escapeLadders=\(authoredEscapeLadders,privacy:.public) subwayEntrances=\(authoredSubway,privacy:.public) surfaceProps=\(authoredSurface,privacy:.public) standingProps=\(authoredStanding,privacy:.public) roadMaps=\(authoredRoads,privacy:.public)")
                }
                if self.libertyCapture && logMetrics && libertyReady && issue==nil {
                    self.logger.notice("V11_LIBERTY_CAPTURE session=\(journal.session,privacy:.public) legacy=\(captureLegacy,privacy:.public) x=\(savedObserver.x,privacy:.public) z=\(savedObserver.z,privacy:.public) yaw=\(captureYaw,privacy:.public) terrain=\(terrainTriangles,privacy:.public) liberty=\(libertyTriangles,privacy:.public) io=\(libertyPending,privacy:.public) pressure=\(pressureLevel,privacy:.public)")
                }
                if facadeComparison && !self.libertyCapture && logMetrics && resourcesReady && issue==nil {
                    self.logger.notice("V9_FACADE_CAPTURE session=\(journal.session,privacy:.public) legacy=\(captureLegacy,privacy:.public) x=\(savedObserver.x,privacy:.public) z=\(savedObserver.z,privacy:.public) yaw=\(captureYaw,privacy:.public) mass=\(count3D,privacy:.public) static=\(completedStatic,privacy:.public) borough=\(boroughVisible,privacy:.public) scenery=\(sceneryTriangles,privacy:.public) terrain=\(terrainTriangles,privacy:.public) actors=\(actors,privacy:.public) io=\(captureIO,privacy:.public) pressure=\(pressureLevel,privacy:.public)")
                }
                if logMetrics {self.logFrameMetrics(cpu:cpuMS,gpu:gpuMS,cache:cpuBytes,buffers:reportedGPUBytes,pressure:pressureLevel,thermal:thermal,candidates:boroughCount,visible:boroughVisible)}
                if first || logMetrics || candidateResult?.newEpoch==true {
                    if let visual=faults.visualIssue {journal.record("resource",visual)}
                    if let actor=faults.actorIssue {journal.record("v15ActorFrame","actorIssue detail: "+actor)}
                    if logMetrics {
                        self.model.performance.append(.init(cpuMS:cpuMS,gpuMS:gpuMS,completedFrames:journal.snapshot().frames,cacheBytes:cpuBytes,bufferBytes:reportedGPUBytes,pressure:pressureLevel,thermal:thermal,time:now))
                        journal.record("coverage","visual=\(snapshot.chunks.count) ground=\(staticSnapshot.chunks.count) physics=\(physicalIDs.count)")
                        journal.record("environment","\(timeMode.rawValue) weather=\(weatherPhase) rain=\(weatherUniform.y) cloud=\(weatherUniform.z) retainedWater=\(weatherUniform.w) lamps=\(lampCount)")
                        journal.record("frame","cpu=\(cpuMS) gpu=\(gpuMS) cache=\(cpuBytes) buffers=\(reportedGPUBytes) visible=\(boroughVisible)/\(boroughCount) pressure=\(pressureLevel)")}
                    let safeCheckpoint:V8ObserverCheckpoint? = frame.mobilityFence.allowed && !frame.roadTrialUnsaved && !frame.passenger.aboard && !self.libertyCapture && resourcesReady && issue==nil && (candidateResult?.qualified ?? (count3D>100 && completedStatic>100)) && journal.snapshot().phase != .suspended && journal.snapshot().phase != .failed ? savedObserver:nil
                    let continuation=safeCheckpoint != nil ? frame.continuation:nil
                    DispatchQueue.main.async{[weak model=self.model] in
                        if resourcesReady && issue==nil{model?.publishRenderedWeather(weatherPhase,epoch:frameEpoch)}
                        // The full atomic V3 state owns road-family identity.
                        // Never publish an observer-only record for that fleet.
                        model?.persist(checkpoint:continuation?.requiresRoadPack == true ? nil:safeCheckpoint,scope:frameEpoch,mobilityFence:frame.mobilityFence)
                        if let continuation{model?.persistV3(continuation,receipt:receipt,mobilityFence:frame.mobilityFence)}
                    }
                }
                if shouldReport {
                    if resourcesReady && issue==nil && (candidateResult?.qualified ?? (count3D>100 && completedStatic>100)){
                        DispatchQueue.main.async{[weak model=self.model] in
                            guard let model,model.journal.accepts(frameEpoch) else{return}
                            model.publishOwnedRoadFamily(frame.active == .sedan ? frame.roadFamily:nil,parked:frame.roadFleet.cars.map(\.roadFamily))
                            model.publishRoadTelemetry(.init(epoch:frameEpoch,frame:receipt.id,observedAt:now,
                                reading:frame.active == .sedan && !facadeComparison && !self.libertyCapture ? frame.roadTelemetry:nil))
                            let speed=frame.passenger.aboard ? frame.passenger.speed:active == .sedan ? abs(drive.speed):riding ? abs(ride.speed):walking ? abs(walk.speed):0
                            model.publishPassenger(frame.passenger,epoch:frameEpoch)
                            if separateSimulation{
                                let parkingHints = !facadeComparison && !self.libertyCapture && walking &&
                                    !frame.passenger.aboard && frame.interior==nil ? frame.parkingHints:[]
                                model.publishParkingHUD(.init(scope:frameEpoch,frame:receipt.id,
                                    observedAt:now,hints:parkingHints))
                                model.publishFixedVehicle(frame.fixedVehicleStatus,
                                    ready:frame.fixedVehicleReadySlots.intersection(Set(parkingHints.map(\.id))),
                                    scope:frameEpoch,frame:receipt.id,now:now)
                                model.publishFixedVehicleMap(!facadeComparison && !self.libertyCapture ? frame.fixedVehicleMap:nil,
                                    scope:frameEpoch,frame:receipt.id,now:now)
                            }
                            var visit=V13VisitSample(epoch:frameEpoch,frame:receipt.id,x:stats.x,z:stats.z,speed:speed,mode:frame.passenger.aboard ? "busPassenger":active.rawValue,indoors:false)
                            // Source is the completed, qualified native world
                            // frame, never the controller or displayed speed.
                            if separateSimulation,!self.libertyCapture,!facadeComparison,
                               active == .sedan,!frame.passenger.aboard,
                               frame.mobilityFence.allowed,frame.continuation != nil,
                               drive.ready != 0,frame.seconds.isFinite,frame.seconds>=0{
                                if drive.blocked==UInt32(NYC_DRIVE_CLEAR){
                                    visit.gameStatus = .init(contact:.clear,gameSeconds:frame.seconds)
                                }else if drive.blocked==UInt32(NYC_DRIVE_COLLISION){
                                    visit.gameStatus = .init(contact:.blocked,gameSeconds:frame.seconds)
                                }
                            }
                            let entrance:V15RetailPortal? = {
                                guard !self.libertyCapture,!facadeComparison,walking,!frame.passenger.aboard,
                                      let portal=frame.retailEntrance,let approach=portal.approachCell,
                                      readyActorCells.contains(V8CellID(x:portal.cell.x,z:portal.cell.z)),
                                      readyActorCells.contains(V8CellID(x:approach.x,z:approach.z)) else{return nil}
                                return portal
                            }()
                            let nearby:[V15RetailPortal] = !self.libertyCapture && !facadeComparison && walking && !frame.passenger.aboard ? frame.retailNearby.filter{portal in
                                guard let approach=portal.approachCell else{return false}
                                return readyActorCells.contains(V8CellID(x:portal.cell.x,z:portal.cell.z)) &&
                                       readyActorCells.contains(V8CellID(x:approach.x,z:approach.z))
                            }:[]
                            let civilian:V15CivilianAreaObservation? = {
                                guard separateSimulation,!self.libertyCapture,!facadeComparison,walking,
                                      !frame.passenger.aboard,let source=frame.actors.civilian,source.valid else{return nil}
                                let observer=SIMD2(stats.x,stats.z)
                                let cells=Set(readyActorCells.map{V15CivilianAreaCell(x:$0.x,z:$0.z)})
                                let result=V15CivilianAreaObservation(epoch:receipt.epoch,frame:receipt.id,
                                    observedAt:ProcessInfo.processInfo.systemUptime,observer:observer,
                                    worldHour:frame.worldHour,snapshot:source,
                                    visible:source.qualified(observer:observer,ready:cells),
                                    feed:V15CivilianEventFeed(snapshot:source,observer:observer,ready:cells))
                                return result.valid ? result:nil
                            }()
                            model.publishInterior(nil,notice:frame.interiorNotice,receipt:receipt,visit:self.libertyCapture || facadeComparison ? nil:visit,transit:frame.actors.transitVehicles,passenger:frame.passenger.rideEvidence,retailEntrance:entrance,retailNearby:nearby,civilian:civilian,transitObservedAt:now)
                        }
                    }
                    self.report((hasLines && issue == nil ? message.replacingOccurrences(of:"GPU submitted",with:"GPU completed") : message) +
                        String(format:" / pressure \(pressureLevel) / borough visible %d / CPU %.1f ms GPU %.1f ms / cache %.1f MiB buffers %.1f MiB",boroughVisible,cpuMS,gpuMS,Double(cpuBytes)/1048576,Double(reportedGPUBytes)/1048576),scope:frameEpoch)
                }
            }
        }
        // Metal presentation time is distinct from command-buffer completion.
        // Simulator Metal does not expose this device presentation API.
        // Leave presentation evidence unavailable there; never substitute GPU completion.
        #if os(iOS) && !targetEnvironment(simulator)
        let presentationToken=journal.deviceTrace.registerPresentation()
        let startupPresentationRegistered=journal.registerStartupPresentation(receipt)
        let presentationHealthRegistered=journal.registerPresentationHealth(receipt)
        let presentationTarget=cadence.fps
        drawable.addPresentedHandler{[weak model=self.model] d in
            guard journal.accepts(receipt.epoch) else{return}
            let time=d.presentedTime
            if startupPresentationRegistered,
               journal.observeStartupPresentation(receipt,time:time){
                V12DiagnosticArchive.shared.submit(journal.diagnosticSnapshot())
            }
            guard presentationHealthRegistered else{return}
            let observation=journal.observePresentationHealth(receipt,time:time)
            guard observation.accepted else{return}
            if observation.recovered{
                V12DiagnosticArchive.shared.submit(journal.diagnosticSnapshot())
            }
            // A lifecycle change between callbacks and handoff invalidates
            // the old observation for the current HUD or QA window.
            guard journal.accepts(receipt.epoch) else{return}
            model?.recordHUDPresentation(time:time)
            model?.frameEvidence.present(epoch:receipt.epoch,frame:receipt.id,time:time)
            if let token=presentationToken{
                journal.deviceTrace.presented(token:token,epoch:receipt.epoch,frame:receipt.id,time:time,targetFPS:presentationTarget)
            }
        }
        #endif
        command.present(drawable)
        submitted = true
        model.frameGovernor.submit()
        command.commit()
    }

    private func encodePhoto(device:MTLDevice,command:MTLCommandBuffer,hdr:V9HDRRenderer,scene:V9HDRRenderer.Lease,legacy:Bool,
                             params:SIMD4<Float>,mode:SIMD4<Float>,pressure:UInt32,weather:SIMD4<Float>,roofCovered:Bool)->V13PhotoCapture?{
        guard let token=model.takePhotoRequest() else{return nil}
        let capture=V13PhotoCapture.encode(token:token,device:device,command:command,hdr:hdr,scene:scene,legacy:legacy,params:params,mode:mode,
            pressure:pressure,weather:weather,roofCovered:roofCovered,reserve:{[journal=model.journal] bytes in
                journal.resources.reserveAllocation(bytes:bytes,headroom:UInt64(os_proc_available_memory()))
            })
        if capture==nil{DispatchQueue.main.async{[weak model=self.model] in model?.finishPhoto(token:token,url:nil,message:"Photo allocation unavailable")}}
        return capture
    }
    private func completePhoto(_ capture:V13PhotoCapture,qualified:Bool,epoch:UInt64){
        guard qualified,model.journal.accepts(epoch) else{
            DispatchQueue.main.async{[weak model=self.model] in model?.finishPhoto(token:capture.token,url:nil,message:"Photo scene not qualified")};return
        }
        DispatchQueue.global(qos:.utility).async{[weak model=self.model] in
            guard let model else{return}
            let result=Result{try capture.save()}
            DispatchQueue.main.async{
                switch result{
                case .success(let url):
                    guard model.journal.accepts(epoch) else{try? FileManager.default.removeItem(at:url);model.finishPhoto(token:capture.token,url:nil,message:"Photo session expired");return}
                    model.finishPhoto(token:capture.token,url:url,message:"PNG saved")
                case .failure(let error):model.finishPhoto(token:capture.token,url:nil,message:"Photo: "+String(describing:error))
                }
            }
        }
    }
    // Interior render has its own genuine scene evidence. Outdoor demands
    // were reconciled above, but no exterior GPU pass or shadow pass is
    // encoded while inside. The caller holds the same draw lock/frame slot.
    private func drawInterior(_ indoor:V13InteriorState,frame:V12SimulationFrame,pass:MTLRenderPassDescriptor,drawable:CAMetalDrawable,command:MTLCommandBuffer,device:MTLDevice,depth:MTLDepthStencilState,epoch:UInt64,now:Double,pressure:UInt32,thermal:Int,cadence:V10FrameGovernor.Cadence)->Bool{
        guard indoor.valid,let interiorPipeline,let hdr else{fatal("Invalid interior resources");return false}
        func reserveAllocation(_ bytes:Int)->(() -> Void)?{
            guard simulation.candidate else{return {}}
            guard model.journal.accepts(epoch) else{return nil}
            return model.journal.resources.reserveAllocation(bytes:bytes,headroom:UInt64(os_proc_available_memory()))
        }
        let key=V14InteriorScene.Key(room:indoor.room,layout:indoor.sourceLayout,directRetail:indoor.directRetail,hospitalRoom:indoor.hospitalRoom,court:indoor.courtActive)
        let desired=key.active ? key:nil
        if pressure>0 || desired != requestedInterior{releaseCafe()}
        if let desired,pressure==0,environmentInteriorPipeline != nil,environmentGlassPipeline != nil,environmentGlassDepth != nil,
           !failedInterior.contains(desired),cafeCounter==nil,
           ProcessInfo.processInfo.systemUptime>=cafeReloadAfter && !model.journal.resources.hasTrackedInFlight(cafeRetired){
            cafeRetired.removeAll(keepingCapacity:true)
            if cafeLoader==nil{
                let world=Bundle.main.bundleURL.appendingPathComponent("NativeWorld",isDirectory:true)
                if FileManager.default.fileExists(atPath:world.appendingPathComponent("V14Environment/GPU/GPU_TEXTURE_MANIFEST.json").path){
                    let journal=model.journal,candidate=simulation.candidate
                    requestedInterior=desired
                    cafeLoader=V13BootstrapLoader(candidate:candidate,estimate:{.success(64*1024*1024)},admit:{bytes in
                        guard candidate else{return {}}
                        guard journal.accepts(epoch) else{return nil}
                        return journal.resources.reserveAllocation(bytes:bytes,headroom:UInt64(os_proc_available_memory()))
                    },load:{Result{try V14InteriorScene(device:device,world:world,key:desired)}})
                }else{failedInterior.append(desired)}
            }
            if let result=cafeLoader?.poll(){cafeLoader=nil;switch result{
                case .success(let counter):cafeCounter=counter
                case .failure(let error):failedInterior.append(desired);logger.error("V14_INTERIOR_ASSET_REJECTED \(String(describing:error),privacy:.public)")
            }}
        }
        let authored=pressure==0 && desired != nil && cafeCounter?.key==desired && environmentInteriorPipeline != nil && environmentGlassPipeline != nil && environmentGlassDepth != nil
        let retailStock=indoor.room == .cafe && indoor.sourceLayout==15 ? model.retailStockSnapshot():nil
        let sourceRetail=authored && cafeCounter?.replacesRetailEquipment==true
        let careFixture=authored && cafeCounter?.hasCareFixture==true
        if interiorCourt != indoor.courtActive || interiorHospitalRoom != indoor.hospitalRoom || interiorSourceRetail != sourceRetail || interiorRoom != indoor.room || interiorLayout != indoor.sourceLayout || interiorRetailStock != retailStock || interiorLodgingRoom != indoor.lodgingRoom || interiorBuffer==nil || interiorAuthored != authored{
            let vertices=indoor.courtGrid?.markers(fallback:!authored) ?? indoor.hospitalGrid?.markers(fallback:!authored) ?? V13InteriorState.mesh(indoor.room,authoredCafe:authored && indoor.room == .cafe,sourceLayout:indoor.sourceLayout,sourceReady:authored,retailStock:retailStock,lodgingRoom:indoor.lodgingRoom,sourceRetail:sourceRetail)
            let bytes=vertices.count*MemoryLayout<SIMD4<Float>>.stride
            guard vertices.count%3==0,vertices.count/3>0,vertices.count/3<=4096,let finish=reserveAllocation(bytes) else{model.requestTrim();return false}
            defer{finish()}
            guard let buffer=vertices.withUnsafeBufferPointer({p->MTLBuffer? in
                guard let base=p.baseAddress else{return nil}
                return device.makeBuffer(bytes:base,length:bytes,options:.storageModeShared)
            }) else{model.requestTrim();return false}
            interiorBuffer=buffer;interiorCourt=indoor.courtActive;interiorHospitalRoom=indoor.hospitalRoom;interiorRoom=indoor.room;interiorLayout=indoor.sourceLayout;interiorRetailStock=retailStock;interiorLodgingRoom=indoor.lodgingRoom;interiorSourceRetail=sourceRetail;interiorVertexCount=vertices.count;interiorAuthored=authored
        }
        guard let buffer=interiorBuffer,buffer.length==interiorVertexCount*16,
              let scene=hdr.acquire(device:device,width:drawable.texture.width,height:drawable.texture.height,reserve:reserveAllocation) else{model.requestTrim();return false}
        var sent=false
        defer{if !sent{hdr.release(scene)}}
        pass.colorAttachments[0].texture=scene.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor=MTLClearColorMake(0.10,0.13,0.16,1)
        pass.colorAttachments[0].storeAction = .store
        pass.depthAttachment.texture=scene.depth;pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .store;pass.depthAttachment.clearDepth=1
        guard let encoder=command.makeRenderCommandEncoder(descriptor:pass) else{return false}
        var params=SIMD4<Float>(Float(indoor.x),Float(indoor.z),Float(drawable.texture.width)/Float(drawable.texture.height),frame.yaw)
        var mode=SIMD4<Float>(2,indoor.room.floor,-1.65,V14CameraPitch.encode(frame.viewPitch,legacy:false)),origin=SIMD2<Float>.zero
        encoder.setRenderPipelineState(interiorPipeline);encoder.setDepthStencilState(depth);encoder.setCullMode(.none)
        encoder.setVertexBuffer(buffer,offset:0,index:0)
        encoder.setVertexBytes(&params,length:16,index:1);encoder.setVertexBytes(&origin,length:8,index:2);encoder.setVertexBytes(&mode,length:16,index:3)
        let extra=authored ? (cafeCounter?.vertices ?? 0)/3:0
        let expected=interiorVertexCount/3+extra+(authored ? (cafeCounter?.retailLabelTriangles ?? 0):0)
        encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:interiorVertexCount)
        var submittedSource=0,submittedLabels=0
        if authored,let counter=cafeCounter,let p=environmentInteriorPipeline,let glass=environmentGlassPipeline,let glassDepth=environmentGlassDepth{
            submittedSource=counter.draw(encoder:encoder,pipeline:p,glass:glass,depth:depth,glassDepth:glassDepth,params:params,mode:mode)
            submittedLabels=counter.drawRetailLabels(encoder:encoder,depth:depth,params:params,mode:mode)
        }
        encoder.endEncoding()
        let encoded=interiorVertexCount/3+submittedSource+submittedLabels
        let labelTriangles=submittedLabels
        guard hdr.composite(command:command,scene:scene.texture,depth:scene.depth,drawable:drawable.texture,legacy:false,params:params,mode:mode,pressure:pressure,weather:.zero,roofCovered:true) else{fatal("Indoor HDR composite failed");return false}
        let journal=model.journal,semaphore=frames
        guard let receipt=journal.beginGPUFrame(epoch:epoch) else{return false}
        let candidate=simulation.candidate
        let faults=V15FrameFaultDomains(visual:[frame.physicsError],actor:frame.actorError)
        let photo=candidate && faults.allowsSimulationDependentEvidence ? encodePhoto(device:device,command:command,hdr:hdr,scene:scene,legacy:false,params:params,mode:mode,pressure:pressure,weather:.zero,roofCovered:true):nil
        let tracked=simulation.candidate ? trackedStreamResources():[]
        if simulation.candidate{journal.resources.updateTrackedGPUResident(tracked)}
        guard journal.resources.admit(id:receipt.id,epoch:receipt.epoch,bytes:scene.bytes+(photo?.allocationBytes ?? 0),tracked:tracked) else{
            if let photo{completePhoto(photo,qualified:false,epoch:receipt.epoch)}
            _=journal.finishGPUFrame(receipt);fatal("Indoor GPU ledger admission failed");return false
        }
        let build=Bundle.main.object(forInfoDictionaryKey:"NYCBuildCommit") as? String ?? ""
        let width=drawable.texture.width,height=drawable.texture.height
        let observer=V8ObserverCheckpoint(x:frame.stats.x,z:frame.stats.z,yaw:Double(frame.yaw),roadFleet:frame.roadFleet,parkedVehicles:frame.parkedVehicles.isEmpty ? nil:frame.parkedVehicles)
        let cpuMS=(CACurrentMediaTime()-now)*1000
        let sample=now-lastMetricLog>=1
        if sample{lastMetricLog=now}
        let publish=now-lastReport>=0.25
        if publish{lastReport=now}
        // Candidate audio belongs exclusively to the simulation owner.
        if !candidate{audio.setActive(false,epoch:epoch)}
        command.addCompletedHandler{[weak self] cb in
            defer{hdr.release(scene);_=journal.resources.release(id:receipt.id,epoch:receipt.epoch);semaphore.signal()}
            guard let self else{_=journal.finishGPUFrame(receipt);return}
            guard cb.status == .completed else{
                if let photo{self.completePhoto(photo,qualified:false,epoch:epoch)}
                if journal.finishGPUFrame(receipt),journal.scopedFailure("Indoor GPU command failed",epoch:epoch){self.report("FAIL: Indoor GPU command failed",scope:epoch)}
                return
            }
            let qualified:Bool,newEpoch:Bool
            if candidate{
                let evidence=V8RuntimeJournal.SceneEvidence(build:build,session:journal.session,epoch:epoch,tick:frame.tick,
                    width:width,height:height,x:observer.x,z:observer.z,altitude:0,flying:false,resourcesReady:true,terrainReady:false,
                    expectedMassing:0,encodedMassing:0,expectedStatic:0,encodedStatic:0,expectedTerrain:0,encodedTerrain:0,boroughVisible:0,
                    interiorRoom:indoor.room.rawValue,interiorTriangles:encoded,expectedInteriorTriangles:expected)
                let result=journal.completeScene(receipt,evidence:evidence,issue:faults.visualIssue)
                qualified=result.accepted && result.qualified;newEpoch=result.newEpoch
            }else{qualified=journal.finishGPUFrame(receipt,completedSuccessfully:true) && faults.visualIssue==nil;newEpoch=false}
            if let photo{self.completePhoto(photo,qualified:qualified,epoch:epoch)}
            guard qualified,journal.accepts(epoch) else{return}
            let gpuMS=cb.gpuEndTime>cb.gpuStartTime ? (cb.gpuEndTime-cb.gpuStartTime)*1000 : -1
            self.model.frameGovernor.complete(cpu:cpuMS,gpu:gpuMS,thermal:thermal,pressure:pressure,canPromote:false,generation:cadence.generation)
            self.model.frameEvidence.complete(epoch:receipt.epoch,frame:receipt.id,cpuMS:cpuMS,gpuMS:gpuMS)
            journal.deviceTrace.frame(cpuMS:cpuMS,gpuMS:gpuMS,pressure:pressure)
            if sample || newEpoch{
                journal.record("interiorFrame","room=\(indoor.room.rawValue) triangles=\(encoded) labels=\(labelTriangles) exteriorDraws=0")
                self.logger.notice("V14_INTERIOR_GPU_COMPLETED session=\(journal.session,privacy:.public) room=\(indoor.room.rawValue,privacy:.public) sourceTriangles=\(submittedSource,privacy:.public)")
                DispatchQueue.main.async{[weak model=self.model] in
                    guard let model,model.journal.accepts(epoch) else{return}
                    model.persist(checkpoint:!faults.allowsSimulationDependentEvidence || !frame.mobilityFence.allowed || frame.roadTrialUnsaved || frame.continuation?.requiresRoadPack == true ? nil:observer,scope:epoch,mobilityFence:frame.mobilityFence)
                    if faults.allowsSimulationDependentEvidence,let continuation=frame.continuation{model.persistV3(continuation,receipt:receipt,mobilityFence:frame.mobilityFence)}
                }
            }
            if publish{
                if !faults.allowsSimulationDependentEvidence{
                    self.report("WARN: NPC simulation held · "+(faults.actorIssue ?? "simulation evidence unavailable"),scope:epoch)
                    return
                }
                DispatchQueue.main.async{[weak model=self.model] in
                    guard let model,model.journal.accepts(epoch) else{return}
                    var visit=V13VisitSample(epoch:epoch,frame:receipt.id,x:frame.stats.x,z:frame.stats.z,speed:0,mode:frame.active.rawValue,indoors:true,pavilionUsed:indoor.used)
                    if candidate{
                        visit.indoorDiscovery=V15IndoorDiscovery.observed(layout:indoor.sourceLayout,
                            directMarket:indoor.directRetail,portal:indoor.retailPortalID,
                            authored:authored && submittedSource>0)
                    }
                    if model.publishInterior(indoor,notice:frame.interiorNotice,receipt:receipt,visit:visit,retailReady:authored && submittedSource>0 && indoor.room == .cafe && indoor.sourceLayout==15,retailSeconds:frame.seconds,lodgingReady:authored && submittedSource>0,careReady:careFixture && submittedSource>0,hospitalReady:authored && submittedSource>0,courtReady:authored && submittedSource>0){
                        model.speedKPH=0
                        model.publishInteriorGPUProbe(room:indoor.room.rawValue,sourceTriangles:submittedSource,receipt:receipt)
                    }
                }
                self.report("GPU completed interior · \(indoor.room.title) · \(encoded) triangles",scope:epoch)
            }
        }
        // Simulator Metal does not expose this device presentation API.
        // Leave presentation evidence unavailable there; never substitute GPU completion.
        #if os(iOS) && !targetEnvironment(simulator)
        let presentationToken=journal.deviceTrace.registerPresentation()
        let startupPresentationRegistered=journal.registerStartupPresentation(receipt)
        let presentationHealthRegistered=journal.registerPresentationHealth(receipt)
        let presentationTarget=cadence.fps
        drawable.addPresentedHandler{[weak model=self.model] d in
            guard journal.accepts(receipt.epoch) else{return}
            let time=d.presentedTime
            if startupPresentationRegistered,
               journal.observeStartupPresentation(receipt,time:time){
                V12DiagnosticArchive.shared.submit(journal.diagnosticSnapshot())
            }
            guard presentationHealthRegistered else{return}
            let observation=journal.observePresentationHealth(receipt,time:time)
            guard observation.accepted else{return}
            if observation.recovered{
                V12DiagnosticArchive.shared.submit(journal.diagnosticSnapshot())
            }
            // A lifecycle change between callbacks and handoff invalidates
            // the old observation for the current HUD or QA window.
            guard journal.accepts(receipt.epoch) else{return}
            model?.recordHUDPresentation(time:time)
            model?.frameEvidence.present(epoch:receipt.epoch,frame:receipt.id,time:time)
            if let token=presentationToken{
                journal.deviceTrace.presented(token:token,epoch:receipt.epoch,frame:receipt.id,time:time,targetFPS:presentationTarget)
            }
        }
        #endif
        command.present(drawable);sent=true;model.frameGovernor.submit();command.commit()
        return true
    }

}
