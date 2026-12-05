import Foundation

struct V12ParkedSedan: Codable, Equatable {
    let x,z,y,heading:Double
    var valid:Bool {x.isFinite && z.isFinite && y.isFinite && heading.isFinite &&
        abs(x)<=1_000_000 && abs(z)<=1_000_000 && y >= -0.1 && y<=0.5 && abs(heading)<=Double.pi+0.001}
}
struct V13ParkedVehicle:Codable,Equatable {
    let mode:String
    let x,z,y,heading,wheel,crank,rotor:Double
    var id:UInt32 {mode=="bicycle" ? 2:mode=="motorcycle" ? 3:4}
    var radius:Double {mode=="helicopter" ? 6.5:mode=="motorcycle" ? 1.2:0.8}
    var valid:Bool{
        ["bicycle","motorcycle","helicopter"].contains(mode) &&
        [x,z,y,heading,wheel,crank,rotor].allSatisfy{$0.isFinite} &&
        abs(x)<=1_000_000 && abs(z)<=1_000_000 && (-0.1...0.5).contains(y) &&
        [heading,wheel,crank,rotor].allSatisfy{abs($0)<=Double.pi+0.001} &&
        (mode != "helicopter" || y>=0.25)
    }
}
struct V8ObserverCheckpoint: Codable, Equatable {
    let schema:Int
    let x,z,yaw:Double
    let parked:V12ParkedSedan?
    let parkedVehicles:[V13ParkedVehicle]?
    init(x:Double,z:Double,yaw:Double,parked:V12ParkedSedan?=nil,parkedVehicles:[V13ParkedVehicle]?=nil) { schema=1;self.x=x;self.z=z;self.yaw=yaw;self.parked=parked;self.parkedVehicles=parkedVehicles }
    var valid:Bool {
        let slots=parkedVehicles ?? []
        guard schema==1,x.isFinite,z.isFinite,yaw.isFinite,abs(x)<=1_000_000,abs(z)<=1_000_000,abs(yaw)<=Double.pi+0.001,
              (parked?.valid ?? true),slots.count<=3,Set(slots.map{$0.mode}).count==slots.count,slots.allSatisfy({$0.valid}) else{return false}
        var circles=slots.map{($0.x,$0.z,$0.radius)}
        if let parked{circles.append((parked.x,parked.z,2.35))}
        for i in circles.indices {for j in circles.indices where j>i {
            if hypot(circles[i].0-circles[j].0,circles[i].1-circles[j].1)<circles[i].2+circles[j].2{return false}
        }}
        return true
    }
    static func decode(_ data:Data?) -> Self? {
        guard let data,data.count<=4096,let value=try? JSONDecoder().decode(Self.self,from:data),value.valid else{return nil}
        return value
    }
}
/// Source-side unique massing identities, shared across near and skyline
/// chunks. Each source ID contributes exactly one expected encoded instance.
struct V12MassingCoverage {
    private(set) var ids=Set<UInt32>()
    init(ids:Set<UInt32>=[]){self.ids=ids}
    @discardableResult mutating func include(_ id:UInt32)->Bool{ids.insert(id).inserted}
    var count:Int{ids.count}
}
/// Single-session journal. GPU callbacks and UI can call it concurrently.
/// Bounded ring of short events, no device identifiers or network calls.
final class V8RuntimeJournal {
    enum Phase:String,Codable {case boot,metal,streaming,firstFrame,running,suspended,failed}
    struct Event:Codable {
        let elapsedMS:Int;let kind:String;let detail:String
        // Optional for schema-1 diagnostic exports from older installs.
        let sequence:UInt64?
        let epoch:UInt64?
    }
    struct Diagnostics:Codable {
        let schema:Int
        let session:String
        let epoch:UInt64
        let normal,critical:[Event]
        let firstFault:Event?
        let droppedNormal,droppedCritical,staleCallbacks:UInt64
        let gpuOutstanding:Int
        let resources:V12ResourceAuthority.Snapshot
        let simulationHeartbeat:Double?
        let simulationFreezeEpoch,renderProofEpoch:UInt64?
        let pendingFreezeEpoch:UInt64?
        let retirement:RetirementStatus
        let lastSceneEvidence:SceneEvidence?
        let lastSceneReceipt:UInt64?
    }
    /// Encoded geometry from this command, never a CPU-only readiness claim.
    /// Counts certify geometry submission/completion, not pixel visibility.
    struct SceneEvidence:Codable {
        let build,session:String
        let epoch,tick:UInt64
        let width,height:Int
        let x,z,altitude:Double
        let flying,resourcesReady,terrainReady:Bool
        let expectedMassing,encodedMassing,expectedStatic,encodedStatic:Int
        let expectedTerrain,encodedTerrain,boroughVisible:Int
        var classification:String? {
            guard build.utf8.count==40,build.allSatisfy({"0123456789abcdef".contains($0)}),
                  width>0,height>0,width<=16384,height<=16384,x.isFinite,z.isFinite,altitude.isFinite,
                  abs(x)<=1_000_000,abs(z)<=1_000_000,resourcesReady else{return nil}
            let counts=[expectedMassing,encodedMassing,expectedStatic,encodedStatic,expectedTerrain,encodedTerrain,boroughVisible]
            guard counts.allSatisfy({$0>=0 && $0<=100_000_000}),encodedMassing==expectedMassing,encodedStatic==expectedStatic,
                  encodedTerrain==expectedTerrain else{return nil}
            if encodedMassing>100 && encodedStatic>100{return "urban"}
            // Require real non-water world geometry, not the analytic harbor
            // plane, sky, actors, HUD or a successful empty command.
            guard terrainReady,encodedStatic>0 || encodedTerrain>0 else{return nil}
            return flying && altitude>=20 ? "airborne-land":"sparse-land"
        }
    }
    struct GPUReceipt:Equatable {
        let epoch,id:UInt64
    }
    struct Snapshot:Codable {
        let schema:Int;let session:String;let phase:Phase;let firstFrameMS:Int?
        let frames:UInt64;let dropped:UInt64;let events:[Event]
    }
    private let lock=NSLock()
    private let start=ProcessInfo.processInfo.systemUptime
    let session=UUID().uuidString
    private var phase:Phase = .boot
    private var beforeSuspend:Phase = .boot
    private var firstFrameMS:Int?
    private var frames:UInt64=0,dropped:UInt64=0
    private var events=[Event]()
    private let capacity=128 // compatibility projection
    private var normal=[Event](),critical=[Event]()
    private var firstFault:Event?
    private var sequence:UInt64=0,epoch:UInt64=0
    private var droppedNormal:UInt64=0,droppedCritical:UInt64=0,staleCallbacks:UInt64=0
    private var surfacePaused=false
    enum RetirementOwner:String,CaseIterable,Codable {case simulation,audio,render}
    struct RetirementStatus:Codable {
        let epoch:UInt64?
        let acknowledged:[RetirementOwner]
        let gpuOutstanding,leases,ioTickets:Int
        var drained:Bool {epoch != nil && acknowledged.count==RetirementOwner.allCases.count && gpuOutstanding==0 && leases==0 && ioTickets==0}
    }
    private var lastSceneEvidence:SceneEvidence?
    private var lastSceneReceipt:UInt64?
    private var retirementEpoch:UInt64?
    private var retirementACK=Set<RetirementOwner>()
    func beginRetirement()->UInt64{
        lock.lock();defer{lock.unlock()}
        if let retirementEpoch{return retirementEpoch}
        epoch &+= 1;retirementEpoch=epoch;pendingFreezeEpoch=nil
        resources.closeAdmission()
        append("scope","retirement requested epoch \(epoch)")
        return epoch
    }
    @discardableResult func acknowledgeRetirement(_ owner:RetirementOwner,epoch value:UInt64)->Bool{
        lock.lock();defer{lock.unlock()}
        guard retirementEpoch==value,retirementACK.insert(owner).inserted else{return false}
        append("scope","retirement ACK \(owner.rawValue) epoch \(value)")
        return true
    }
    private func retirementStatusLocked()->RetirementStatus{
        let sample=resources.snapshot()
        return .init(epoch:retirementEpoch,acknowledged:RetirementOwner.allCases.filter{retirementACK.contains($0)},gpuOutstanding:outstanding.count,leases:sample.leases,ioTickets:sample.ioTickets)
    }
    func retirementStatus()->RetirementStatus{lock.lock();defer{lock.unlock()};return retirementStatusLocked()}
    private var nextGPU:UInt64=0
    private var outstanding:[UInt64:GPUReceipt]=[:]
    private var lastGPUProgress:Double?
    private let gpuStallSeconds=15.0
    let resources=V12ResourceAuthority()
    let deviceTrace=V12DeviceTrace()
    private var simulationHeartbeat:Double?
    private var simulationExpected=false
    private var simulationEpoch:UInt64?
    private var simulationFreezeEpoch,renderProofEpoch:UInt64?
    // An actual owner boundary must acknowledge every pause transaction,
    // including a pause/resume entirely between two simulation pulses.
    private var pendingFreezeEpoch:UInt64?
    private var proofWatchEpoch:UInt64?
    private var proofWatchStart:Double?
    private var resumeProofFault=false
    func eligibleForRecovery()->Bool{
        lock.lock();defer{lock.unlock()}
        return phase == .failed && resumeProofFault && retirementEpoch==nil && firstFrameMS != nil
    }
    private var ioEpoch:UInt64?
    private var ioGraceStart:Double=0
    func freezeRequest()->UInt64?{
        lock.lock();defer{lock.unlock()};return pendingFreezeEpoch
    }
    // Called exclusively on the serial simulation owner, between pulses.
    @discardableResult func acknowledgeSimulationFreeze(epoch value:UInt64)->Bool{
        lock.lock();defer{lock.unlock()}
        guard simulationExpected,pendingFreezeEpoch==value else{return false}
        pendingFreezeEpoch=nil
        simulationFreezeEpoch=value
        append("scope","simulation frozen at epoch \(value)")
        return true
    }
    func waitingForResumeProof()->Bool{
        lock.lock();defer{lock.unlock()}
        return simulationExpected && firstFrameMS != nil && renderProofEpoch != epoch
    }
    func checkResumeProofStall(now:Double)->Bool{
        lock.lock();defer{lock.unlock()}
        guard retirementEpoch==nil,simulationExpected,now.isFinite,!surfacePaused,phase != .suspended,phase != .failed,
              pendingFreezeEpoch==nil,firstFrameMS != nil,renderProofEpoch != epoch else{
            proofWatchEpoch=nil;proofWatchStart=nil;return false
        }
        if proofWatchEpoch != epoch {proofWatchEpoch=epoch;proofWatchStart=now;return false}
        guard let since=proofWatchStart,now-since>=30 else{return false}
        phase = .failed;resumeProofFault=true
        append("phase","failed resume: no qualifying current-epoch GPU proof within 30 active seconds")
        return true
    }
    func hasCurrentRenderProof()->Bool{
        lock.lock();defer{lock.unlock()}
        return renderProofEpoch==epoch && retirementEpoch==nil && pendingFreezeEpoch==nil && !surfacePaused && phase != .suspended && phase != .failed
    }
    func checkIOStall(now:Double)->Bool{
        lock.lock();defer{lock.unlock()}
        guard retirementEpoch==nil,simulationExpected,now.isFinite,!surfacePaused,phase != .suspended,phase != .failed else{return false}
        if ioEpoch != epoch {ioEpoch=epoch;ioGraceStart=now}
        guard let oldest=resources.oldestUnfinishedIO(),now-max(oldest,ioGraceStart)>=45 else{return false}
        phase = .failed;append("phase","failed monitored streaming IO no completion within 45 active seconds")
        return true
    }
    func expectSimulation(now:Double=ProcessInfo.processInfo.systemUptime){
        lock.lock();defer{lock.unlock()}
        simulationExpected=true;simulationEpoch=epoch;simulationHeartbeat=now
        if surfacePaused || phase == .suspended {pendingFreezeEpoch=epoch}
    }
    func pulseSimulation(epoch value:UInt64,now:Double=ProcessInfo.processInfo.systemUptime){
        lock.lock();defer{lock.unlock()}
        guard simulationExpected,value==epoch,!surfacePaused,phase != .suspended,phase != .failed,now.isFinite else{return}
        simulationEpoch=value;simulationHeartbeat=now
    }
    func checkSimulationStall(now:Double)->Bool{
        lock.lock();defer{lock.unlock()}
        guard retirementEpoch==nil,simulationExpected,now.isFinite,!surfacePaused,phase != .suspended,phase != .failed else{return false}
        // A fresh active epoch receives a full timeout grace interval.
        if simulationEpoch != epoch {simulationEpoch=epoch;simulationHeartbeat=now;return false}
        guard let last=simulationHeartbeat,now-last>=15 else{return false}
        phase = .failed;append("phase","failed SimulationHost no published progress for 15 active seconds")
        return true
    }
    func diagnosticSnapshot()->Diagnostics {
        lock.lock();defer{lock.unlock()}
        return .init(schema:3,session:session,epoch:epoch,normal:normal,critical:critical,firstFault:firstFault,
                     droppedNormal:droppedNormal,droppedCritical:droppedCritical,staleCallbacks:staleCallbacks,gpuOutstanding:outstanding.count,resources:resources.snapshot(),simulationHeartbeat:simulationHeartbeat,simulationFreezeEpoch:simulationFreezeEpoch,renderProofEpoch:renderProofEpoch,pendingFreezeEpoch:pendingFreezeEpoch,retirement:retirementStatusLocked(),lastSceneEvidence:lastSceneEvidence,lastSceneReceipt:lastSceneReceipt)
    }
    func scope()->UInt64 {lock.lock();defer{lock.unlock()};return epoch}
    func accepts(_ value:UInt64)->Bool {
        lock.lock();defer{lock.unlock()}
        return value==epoch && retirementEpoch==nil && pendingFreezeEpoch==nil && !surfacePaused && phase != .suspended && phase != .failed
    }
    // Surface/modal and app lifecycle both invalidate old frame evidence.
    // Outstanding GPU receipts remain owned until real callbacks arrive.
    func setSurfacePaused(_ paused:Bool,now:Double=ProcessInfo.processInfo.systemUptime) {
        lock.lock();defer{lock.unlock()}
        guard retirementEpoch==nil,surfacePaused != paused else{return}
        surfacePaused=paused;epoch &+= 1;lastGPUProgress=outstanding.isEmpty ? nil:now
        if paused && simulationExpected {pendingFreezeEpoch=epoch}
        append("scope",paused ? "surface paused":"surface resumed")
    }
    func beginGPUFrame(epoch value:UInt64,now:Double=ProcessInfo.processInfo.systemUptime)->GPUReceipt? {
        lock.lock();defer{lock.unlock()}
        guard value==epoch,retirementEpoch==nil,pendingFreezeEpoch==nil,!surfacePaused,phase != .suspended,phase != .failed,outstanding.count<2,now.isFinite else{return nil}
        nextGPU &+= 1
        let receipt=GPUReceipt(epoch:value,id:nextGPU)
        if outstanding.isEmpty{lastGPUProgress=now}
        outstanding[receipt.id]=receipt
        return receipt
    }
    @discardableResult func finishGPUFrame(_ receipt:GPUReceipt,now:Double=ProcessInfo.processInfo.systemUptime)->Bool {
        lock.lock();defer{lock.unlock()}
        guard outstanding[receipt.id]==receipt else{return false}
        outstanding.removeValue(forKey:receipt.id)
        lastGPUProgress=outstanding.isEmpty ? nil:now
        let current=receipt.epoch==epoch && retirementEpoch==nil && pendingFreezeEpoch==nil && !surfacePaused && phase != .suspended && phase != .failed
        if !current {staleCallbacks &+= 1}
        return current
    }
    /// Candidate successful GPU completion: consume the exact receipt and
    /// qualify its evidence atomically. A stale or duplicate callback cannot
    /// advance frame counters, certify a scene, or revive a retired session.
    func completeScene(_ receipt:GPUReceipt,evidence:SceneEvidence,issue:String?,now:Double=ProcessInfo.processInfo.systemUptime)->(accepted:Bool,first:Bool,qualified:Bool,newEpoch:Bool){
        lock.lock();defer{lock.unlock()}
        guard outstanding[receipt.id]==receipt else{return (false,false,false,false)}
        outstanding.removeValue(forKey:receipt.id)
        lastGPUProgress=outstanding.isEmpty ? nil:now
        guard receipt.epoch==epoch,retirementEpoch==nil,pendingFreezeEpoch==nil,!surfacePaused,phase != .suspended,phase != .failed else{
            staleCallbacks &+= 1;return (false,false,false,false)
        }
        frames+=1
        guard evidence.epoch==receipt.epoch,evidence.session==session,issue==nil,let scene=evidence.classification else{
            // Bounded diagnostic output; preserve evidence on startup/reproof
            // even when successful GPU commands do not qualify.
            if renderProofEpoch != epoch && (frames==1 || frames%60==0) {
                append("sceneProof","rejected ready=\(evidence.resourcesReady) terrainReady=\(evidence.terrainReady) mass=\(evidence.encodedMassing)/\(evidence.expectedMassing) static=\(evidence.encodedStatic)/\(evidence.expectedStatic) terrain=\(evidence.encodedTerrain)/\(evidence.expectedTerrain) buildLength=\(evidence.build.utf8.count) issue=\(issue ?? "none")")
            }
            return (true,false,false,false)
        }
        // Out-of-order completions may retire their own leases but never
        // replace a newer proof record.
        if lastSceneReceipt.map({receipt.id>$0}) ?? true {
            lastSceneEvidence=evidence;lastSceneReceipt=receipt.id
        }
        let newEpoch=renderProofEpoch != epoch
        if newEpoch {
            renderProofEpoch=epoch
            append("scope","qualifying scene \(scene) epoch \(epoch) receipt \(receipt.id) tick \(evidence.tick)")
        }
        if firstFrameMS==nil {
            firstFrameMS=elapsed();phase = .firstFrame
            append("firstFrame","scene=\(scene) massing=\(evidence.encodedMassing) static=\(evidence.encodedStatic) terrain=\(evidence.encodedTerrain)")
            return (true,true,true,newEpoch)
        }
        if phase == .firstFrame {phase = .running;append("phase","running")}
        return (true,false,true,newEpoch)
    }
    // Called from a separate monotonic timer; do not free Metal leases or
    // attempt recovery when a GPU command has not actually completed.
    func checkGPUStall(now:Double)->Bool {
        lock.lock();defer{lock.unlock()}
        guard retirementEpoch==nil,now.isFinite,!surfacePaused,phase != .suspended,phase != .failed,
              !outstanding.isEmpty,let lastGPUProgress,now-lastGPUProgress>=gpuStallSeconds else{return false}
        phase = .failed
        append("phase","failed GPU no completion for 15 active seconds; outstanding=\(outstanding.count)")
        return true
    }
    @discardableResult func scopedFailure(_ detail:String,epoch value:UInt64)->Bool {
        lock.lock();defer{lock.unlock()}
        guard retirementEpoch==nil,value==epoch,!surfacePaused,phase != .suspended,phase != .failed else{return false}
        phase = .failed;append("phase","failed "+detail);return true
    }
    private func elapsed()->Int {Int(max(0,ProcessInfo.processInfo.systemUptime-start)*1000)}
    private func append(_ kind:String,_ detail:String) {
        if events.count==capacity {events.removeFirst();dropped+=1}
        sequence &+= 1
        let row=Event(elapsedMS:elapsed(),kind:String(decoding:kind.utf8.prefix(40),as:UTF8.self),detail:String(decoding:detail.utf8.prefix(320),as:UTF8.self),sequence:sequence,epoch:epoch)
        events.append(row)
        let fault=kind=="phase" && detail.hasPrefix("failed")
        if fault && firstFault==nil{firstFault=row}
        if fault || ["phase","scope","restore","launch","gpuSelfTest","screenSelfTest","hdrSelfTest","shadowSelfTest"].contains(kind){
            if critical.count==128{critical.removeFirst();droppedCritical &+= 1}
            critical.append(row)
        }else{
            if normal.count==1024{normal.removeFirst();droppedNormal &+= 1}
            normal.append(row)
        }
    }
    func transition(_ next:Phase,detail:String="") {
        lock.lock();defer{lock.unlock()}
        guard retirementEpoch==nil,phase != .failed, phase != next else{return}
        // A late GPU completion must never revive a failed or suspended session.
        if next == .suspended {beforeSuspend=phase;epoch &+= 1;lastGPUProgress=nil;if simulationExpected{pendingFreezeEpoch=epoch}}
        else if phase == .suspended && next != .failed {return}
        phase=next;append("phase",next.rawValue+" "+detail)
    }
    func resume() {
        lock.lock();defer{lock.unlock()}
        guard retirementEpoch==nil,phase == .suspended else{return}
        epoch &+= 1;lastGPUProgress=outstanding.isEmpty ? nil:ProcessInfo.processInfo.systemUptime
        phase=beforeSuspend;append("phase","resume "+phase.rawValue)
    }
    func record(_ kind:String,_ detail:String) {
        lock.lock();defer{lock.unlock()};append(kind,detail)
    }
    @discardableResult func completed(massing:Int,triangles:Int,issue:String?,resourcesReady:Bool=true,diagnosticTerrain:Int?=nil,scope:UInt64?=nil)->Bool {
        lock.lock();defer{lock.unlock()}
        guard phase != .failed && phase != .suspended,retirementEpoch==nil,pendingFreezeEpoch==nil,!surfacePaused,scope.map({$0==epoch}) ?? true else{return false}
        frames+=1
        let qualifying=diagnosticTerrain.map{$0>1806} ?? (resourcesReady && massing>100 && triangles>100)
        guard issue==nil,qualifying else{return false}
        if renderProofEpoch != epoch {renderProofEpoch=epoch;append("scope","qualifying GPU frame epoch \(epoch)")}
        if firstFrameMS==nil {
            firstFrameMS=elapsed();phase = .firstFrame
            append("firstFrame",diagnosticTerrain.map{"diagnostic terrain=\($0)"} ?? "massing=\(massing) static=\(triangles)")
            return true
        }
        if phase == .firstFrame {phase = .running;append("phase","running")}
        return false
    }
    // Atomic with GPU completion; a deadline racing a valid first frame
    // cannot turn that successfully started session into a failure.
    @discardableResult func expireStartup()->Bool {
        lock.lock();defer{lock.unlock()}
        guard retirementEpoch==nil,firstFrameMS==nil,phase != .failed,phase != .suspended else{return false}
        phase = .failed
        append("phase","failed startup deadline; no qualifying frame")
        return true
    }
    func currentPhase()->Phase {lock.lock();defer{lock.unlock()};return phase}
    func snapshot()->Snapshot {
        lock.lock();defer{lock.unlock()}
        return Snapshot(schema:1,session:session,phase:phase,firstFrameMS:firstFrameMS,frames:frames,dropped:dropped,events:events)
    }
}

// Time spent in background or large timer gaps cannot consume the deadline.
// The timeout is a recoverable diagnostic gate, not evidence of rendering.
struct V8StartupWatchdog {
    private var elapsed:Double=0
    private var previous:Double?
    mutating func sample(now:Double,active:Bool,ready:Bool)->Bool {
        guard now.isFinite else{return false}
        if ready {previous=nil;elapsed=0;return false}
        guard active else{previous=nil;return false}
        if let previous {elapsed += min(2,max(0,now-previous))}
        previous=now
        return elapsed>=60
    }
}

/// Bounded asynchronous diagnostics archive. One latest snapshot per session,
/// at most five files. Legacy observer storage is intentionally unchanged.
final class V12DiagnosticArchive {
    static let shared=V12DiagnosticArchive()
    private let lock=NSLock()
    private let queue=DispatchQueue(label:"nyc.native.diagnostics",qos:.utility)
    private var pending:[V8RuntimeJournal.Diagnostics]=[]
    private var scheduled=false
    private let folder:URL
    private init(){
        folder=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("NYC-Native-Diagnostics",isDirectory:true)
    }
    func submit(_ snapshot:V8RuntimeJournal.Diagnostics){
        lock.lock()
        pending.removeAll{$0.session==snapshot.session}
        pending.append(snapshot)
        if pending.count>5{pending.removeFirst(pending.count-5)}
        if scheduled{lock.unlock();return}
        scheduled=true;lock.unlock()
        queue.async{self.drain()}
    }
    private func drain(){
        while true {
            lock.lock()
            guard !pending.isEmpty else{scheduled=false;lock.unlock();return}
            let next=pending.removeFirst();lock.unlock()
            do{
                let fm=FileManager.default
                try fm.createDirectory(at:folder,withIntermediateDirectories:true)
                let data=try JSONEncoder().encode(next)
                guard data.count<=2*1024*1024 else{continue}
                try data.write(to:folder.appendingPathComponent(next.session+".json"),options:.atomic)
                let files=try fm.contentsOfDirectory(at:folder,includingPropertiesForKeys:[.contentModificationDateKey]).filter{$0.pathExtension=="json" && UUID(uuidString:$0.deletingPathExtension().lastPathComponent) != nil}
                let sorted=files.sorted{a,b in
                    let x=(try? a.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    let y=(try? b.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    return x>y
                }
                for url in sorted.dropFirst(5){try fm.removeItem(at:url)}
            }catch{
                // Memory snapshot is still exportable; storage failure is
                // visible without recursively enqueuing diagnostic writes.
                lock.lock();storageError=String(error.localizedDescription.prefix(200));lock.unlock()
            }
        }
    }
    private var storageError:String?
    func error()->String?{lock.lock();defer{lock.unlock()};return storageError}
}

/// Session-wide accounting of observed resource ownership. GPU leases refer
/// to a subset of Metal allocation, not additional bytes. CPU cache sizes are
/// payload estimates, not RSS. Never add these fields to infer physical RAM.
final class V12ResourceAuthority {
    struct Sample:Codable,Equatable {
        let nearCPU,coarseCPU,nearGPU,coarseGPU,hdr,shadow,metalAllocated,headroom,nearBudget,pendingIO:Int
        let epoch:UInt64
        let timestamp:Double
        var valid:Bool{
            timestamp.isFinite && timestamp>=0 &&
            [nearCPU,coarseCPU,nearGPU,coarseGPU,hdr,shadow,metalAllocated,headroom,nearBudget,pendingIO].allSatisfy{$0>=0 && $0<=Int.max/16}
        }
    }
    struct Snapshot:Codable {
        let sample:Sample?
        let leases,leasedBytes,peakLeasedBytes:Int
        let peakMetalAllocated,peakNearCPU:Int
        let rejected,duplicateReleases:UInt64
        let trimRecommended:Bool
        let ioTickets,ioBytes,peakIOBytes,unfinishedIO:Int
        let ioDenied,allocationApproved,allocationDenied:UInt64
    }
    private struct Lease {let epoch:UInt64;let bytes:Int}
    private let lock=NSLock()
    private var sample:Sample?
    private var leases:[UInt64:Lease]=[:]
    private var peakLeasedBytes=0,peakMetalAllocated=0,peakNearCPU=0
    private var rejected:UInt64=0,duplicateReleases:UInt64=0
    private struct IOEntry {let bytes:Int;let admitted:Double;var finished:Bool}
    private var io:[UInt64:IOEntry]=[:]
    private var nextIO:UInt64=0,ioDenied:UInt64=0,allocationApproved:UInt64=0,allocationDenied:UInt64=0
    private var peakIOBytes=0
    // Bounds decoded payload in transit, not temporary decoder allocation or RSS.
    private let ioBudget=64*1024*1024
    private var admissionClosed=false
    func closeAdmission(){lock.lock();defer{lock.unlock()};admissionClosed=true}
    func reserveIO(bytes:Int,now:Double=ProcessInfo.processInfo.systemUptime)->UInt64?{
        lock.lock();defer{lock.unlock()}
        let used=io.values.reduce(0){$0+$1.bytes}
        guard !admissionClosed,now.isFinite,now>=0,bytes>=0,bytes<=ioBudget-used,io.count<40,nextIO<UInt64.max else{ioDenied &+= 1;return nil}
        nextIO+=1;io[nextIO]=IOEntry(bytes:bytes,admitted:now,finished:false)
        peakIOBytes=max(peakIOBytes,used+bytes);return nextIO
    }
    func finishIO(_ token:UInt64){lock.lock();defer{lock.unlock()};if var entry=io[token]{entry.finished=true;io[token]=entry}}
    func releaseIO(_ token:UInt64){lock.lock();defer{lock.unlock()};io.removeValue(forKey:token)}
    func oldestUnfinishedIO()->Double?{
        lock.lock();defer{lock.unlock()};return io.values.filter{!$0.finished}.map(\.admitted).min()
    }
    // Synchronous allocation preflight: never counts this as allocated RAM.
    // A zero OS headroom reading is unknown, not evidence of exhaustion.
    func authorizeAllocation(bytes:Int,headroom:UInt64)->Bool{
        lock.lock();defer{lock.unlock()}
        let ok = !admissionClosed && bytes>0 && bytes<=256*1024*1024 && (headroom==0 || headroom>=UInt64(bytes)+64*1024*1024)
        if ok {allocationApproved &+= 1}else{allocationDenied &+= 1}
        return ok
    }
    @discardableResult func observe(_ value:Sample)->Bool {
        lock.lock();defer{lock.unlock()}
        guard value.valid,sample.map({value.epoch >= $0.epoch && value.timestamp >= $0.timestamp}) ?? true else{rejected &+= 1;return false}
        sample=value;peakMetalAllocated=max(peakMetalAllocated,value.metalAllocated);peakNearCPU=max(peakNearCPU,value.nearCPU)
        return true
    }
    @discardableResult func admit(id:UInt64,epoch:UInt64,bytes:Int)->Bool{
        lock.lock();defer{lock.unlock()}
        guard !admissionClosed,id>0,bytes>0,bytes<=Int.max/16,leases.count<2,leases[id]==nil else{rejected &+= 1;return false}
        leases[id]=Lease(epoch:epoch,bytes:bytes)
        peakLeasedBytes=max(peakLeasedBytes,leases.values.reduce(0){$0+$1.bytes})
        return true
    }
    @discardableResult func release(id:UInt64,epoch:UInt64)->Bool{
        lock.lock();defer{lock.unlock()}
        guard leases[id]?.epoch==epoch else{duplicateReleases &+= 1;return false}
        leases.removeValue(forKey:id);return true
    }
    func snapshot()->Snapshot{
        lock.lock();defer{lock.unlock()}
        let trim=sample.map{$0.nearCPU>$0.nearBudget || ($0.headroom>0 && $0.headroom<128*1024*1024)} ?? false
        return .init(sample:sample,leases:leases.count,leasedBytes:leases.values.reduce(0){$0+$1.bytes},peakLeasedBytes:peakLeasedBytes,
                     peakMetalAllocated:peakMetalAllocated,peakNearCPU:peakNearCPU,rejected:rejected,duplicateReleases:duplicateReleases,trimRecommended:trim,ioTickets:io.count,ioBytes:io.values.reduce(0){$0+$1.bytes},peakIOBytes:peakIOBytes,unfinishedIO:io.values.filter{!$0.finished}.count,ioDenied:ioDenied,allocationApproved:allocationApproved,allocationDenied:allocationDenied)
    }
}

/// Root-owned policy survives replacement of the SwiftUI session. All calls
/// on main. Active elapsed time never includes suspension or large timer gaps.
final class V12RecoveryBudget {
    private var previous:Double?
    private var activeSeconds=0.0
    private var healthySeconds=0.0
    private var attempts:[Double]=[]
    private var episodeAttempted=false
    func sample(now:Double,active:Bool,healthy:Bool){
        guard now.isFinite,active else{previous=nil;return}
        let delta=previous.map{max(0,min(2,now-$0))} ?? 0
        previous=now;activeSeconds+=delta
        attempts.removeAll{activeSeconds-$0>=600}
        if healthy {
            healthySeconds+=delta
            if healthySeconds>=60 {episodeAttempted=false}
        }else{healthySeconds=0}
    }
    func claim(active:Bool,eligible:Bool,checkpoint:Bool,headroom:UInt64)->Bool{
        guard active,eligible,checkpoint,headroom>=768*1024*1024,!episodeAttempted,attempts.count<2 else{return false}
        episodeAttempted=true;healthySeconds=0;attempts.append(activeSeconds)
        return true
    }
    var count:Int{attempts.count}
}

/// Release selection is resolved once at process launch. Diagnostic and
/// explicit legacy arguments override both candidate flag and preference.
enum V12RuntimeSelection {
    static let preferenceKey="NYC.V12.Candidate.NextLaunch"
    static func candidate(arguments:[String],preference:Bool,optInAvailable:Bool)->Bool{
        let exclusions=["--nyc-v12-legacy-runtime","--nyc-v9-facade-comparison","--nyc-v11-liberty-capture","--nyc-v8-gpu-test"]
        if exclusions.contains(where:{arguments.contains($0)}){return false}
        return arguments.contains("--nyc-v12-simulation-candidate") || (optInAvailable && preference)
    }
}

/// Session-scoped, opt-in offline device QA recorder. Completed-command
/// distributions are 0.5 ms buckets, 250 ms overflow; no frame-sized data.
/// At most 7200 interval samples. No personal identifiers or route names.
final class V12DeviceTrace {
    struct Histogram:Codable {
        private(set) var bins=Array(repeating:0,count:501)
        private(set) var count=0
        mutating func add(_ ms:Double){
            guard ms.isFinite,ms>=0 else{return}
            let i=Int(min(500,ceil(ms*2)));bins[i]+=1;count+=1
        }
        func percentile(_ p:Double)->Double?{
            guard count>0 else{return nil}
            let rank=max(1,Int(ceil(Double(count)*p)));var sum=0
            for (i,n) in bins.enumerated(){sum+=n;if sum>=rank{return Double(i)/2}}
            return nil
        }
    }
    struct Audio:Codable {
        let epoch:UInt64
        let outputTypes:[String]
        let routeSpatial,headTrackingRequested,engineRunning,wanted,interrupted:Bool
    }
    struct Interval:Codable {
        let elapsed,duration:Double
        let active,continuous:Bool
        let epoch:UInt64
        let phase,mode:String
        let tick:UInt64?
        let completed,submitted,backpressure:UInt64
        let completedFPS,cpuP50,cpuP95,cpuP99,gpuP50,gpuP95,gpuP99:Double?
        let cpuCount,gpuCount:Int
        let headroom,footprint:UInt64?
        let metalAllocated,cacheBytes:Int?
        let thermal:Int
        let pressure:UInt32?
        let audio:Audio?
        let travelMeters:[String:Double]
    }
    struct Report:Codable {
        let schema:Int
        let recording:Bool
        let samples:[Interval]
        let cpu,gpu:Histogram
        let capacityReached:Bool
    }
    private let lock=NSLock()
    private var recording=false,capacityReached=false
    private var began:Double?,last:Double?,lastActive=false,lastEpoch:UInt64?
    private var intervals=[Interval]()
    private var cpu=Histogram(),gpu=Histogram(),totalCPU=Histogram(),totalGPU=Histogram()
    private var latestAudio:Audio?
    private var motion:(epoch:UInt64,tick:UInt64,mode:String,x:Double,z:Double)?
    private var distances=[String:Double]()
    private var lastPressure:UInt32?
    var isRecording:Bool{lock.lock();defer{lock.unlock()};return recording}
    func start(now:Double){
        lock.lock();defer{lock.unlock()}
        guard now.isFinite,!recording else{return}
        recording=true;capacityReached=false;began=now;last=nil;lastActive=false;lastEpoch=nil
        intervals.removeAll(keepingCapacity:true);cpu=Histogram();gpu=Histogram();totalCPU=Histogram();totalGPU=Histogram()
        motion=nil;distances.removeAll();lastPressure=nil
    }
    func stop(){lock.lock();defer{lock.unlock()};recording=false}
    func frame(cpuMS:Double,gpuMS:Double,pressure:UInt32){
        lock.lock();defer{lock.unlock()};guard recording else{return}
        cpu.add(cpuMS);gpu.add(gpuMS);totalCPU.add(cpuMS);totalGPU.add(gpuMS);lastPressure=pressure
    }
    func simulation(epoch:UInt64,tick:UInt64,mode:String,x:Double,z:Double){
        lock.lock();defer{lock.unlock()}
        guard recording,x.isFinite,z.isFinite,["orbit","walk","sedan","bicycle","motorcycle","helicopter"].contains(mode) else{return}
        if let prior=motion {
            guard epoch>=prior.epoch else{return}
            if epoch==prior.epoch {
                guard tick>=prior.tick else{return}
                if tick>prior.tick,mode==prior.mode {
                    let step=hypot(x-prior.x,z-prior.z)
                    // Discontinuities are not travel evidence.
                    if step.isFinite,step<=100{distances[mode,default:0]+=step}
                }
            }
        }
        motion=(epoch,tick,mode,x,z)
    }
    func audio(_ state:Audio){lock.lock();defer{lock.unlock()};latestAudio=state}
    func sample(now:Double,active:Bool,epoch:UInt64,phase:String,mode:String,completed:UInt64,submitted:UInt64,backpressure:UInt64,headroom:UInt64?,footprint:UInt64?,metalAllocated:Int?,cacheBytes:Int?,thermal:Int){
        lock.lock();defer{lock.unlock()}
        guard recording,let began,now.isFinite,now>=began else{return}
        if let last,now<=last{return}
        let duration=last.map{now-$0} ?? 0
        let continuous=active && lastActive && lastEpoch==epoch && duration>0 && duration<=2.5
        var fps:Double?
        if continuous,let prior=intervals.last,completed>=prior.completed{fps=Double(completed-prior.completed)/duration}
        intervals.append(.init(elapsed:now-began,duration:duration,active:active,continuous:continuous,epoch:epoch,phase:phase,mode:mode,
            tick:motion?.epoch==epoch ? motion?.tick:nil,completed:completed,submitted:submitted,backpressure:backpressure,
            completedFPS:fps,cpuP50:cpu.percentile(0.5),cpuP95:cpu.percentile(0.95),cpuP99:cpu.percentile(0.99),
            gpuP50:gpu.percentile(0.5),gpuP95:gpu.percentile(0.95),gpuP99:gpu.percentile(0.99),cpuCount:cpu.count,gpuCount:gpu.count,
            headroom:headroom,footprint:footprint,metalAllocated:metalAllocated,cacheBytes:cacheBytes,thermal:thermal,pressure:lastPressure,
            audio:latestAudio?.epoch==epoch ? latestAudio:nil,travelMeters:distances))
        last=now;lastActive=active;lastEpoch=epoch;cpu=Histogram();gpu=Histogram();lastPressure=nil
        if intervals.count>=7200{recording=false;capacityReached=true}
    }
    func report()->Report{
        lock.lock();defer{lock.unlock()}
        return .init(schema:1,recording:recording,samples:intervals,cpu:totalCPU,gpu:totalGPU,capacityReached:capacityReached)
    }
}
