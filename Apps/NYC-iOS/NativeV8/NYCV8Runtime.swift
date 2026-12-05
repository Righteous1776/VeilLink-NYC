import Foundation

struct V12ParkedSedan: Codable, Equatable {
    let x,z,y,heading:Double
    var valid:Bool {x.isFinite && z.isFinite && y.isFinite && heading.isFinite &&
        abs(x)<=1_000_000 && abs(z)<=1_000_000 && y >= -0.1 && y<=0.5 && abs(heading)<=Double.pi+0.001}
}
struct V8ObserverCheckpoint: Codable, Equatable {
    let schema:Int
    let x,z,yaw:Double
    let parked:V12ParkedSedan?
    init(x:Double,z:Double,yaw:Double,parked:V12ParkedSedan?=nil) { schema=1;self.x=x;self.z=z;self.yaw=yaw;self.parked=parked }
    var valid:Bool { schema==1 && x.isFinite && z.isFinite && yaw.isFinite && abs(x)<=1_000_000 && abs(z)<=1_000_000 && abs(yaw)<=Double.pi+0.001 && (parked?.valid ?? true) }
    static func decode(_ data:Data?) -> Self? {
        guard let data,data.count<=1024,let value=try? JSONDecoder().decode(Self.self,from:data),value.valid else{return nil}
        return value
    }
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
    private var nextGPU:UInt64=0
    private var outstanding:[UInt64:GPUReceipt]=[:]
    private var lastGPUProgress:Double?
    private let gpuStallSeconds=15.0
    func diagnosticSnapshot()->Diagnostics {
        lock.lock();defer{lock.unlock()}
        return .init(schema:3,session:session,epoch:epoch,normal:normal,critical:critical,firstFault:firstFault,
                     droppedNormal:droppedNormal,droppedCritical:droppedCritical,staleCallbacks:staleCallbacks,gpuOutstanding:outstanding.count)
    }
    func scope()->UInt64 {lock.lock();defer{lock.unlock()};return epoch}
    func accepts(_ value:UInt64)->Bool {
        lock.lock();defer{lock.unlock()}
        return value==epoch && !surfacePaused && phase != .suspended && phase != .failed
    }
    // Surface/modal and app lifecycle both invalidate old frame evidence.
    // Outstanding GPU receipts remain owned until real callbacks arrive.
    func setSurfacePaused(_ paused:Bool,now:Double=ProcessInfo.processInfo.systemUptime) {
        lock.lock();defer{lock.unlock()}
        guard surfacePaused != paused else{return}
        surfacePaused=paused;epoch &+= 1;lastGPUProgress=outstanding.isEmpty ? nil:now
        append("scope",paused ? "surface paused":"surface resumed")
    }
    func beginGPUFrame(epoch value:UInt64,now:Double=ProcessInfo.processInfo.systemUptime)->GPUReceipt? {
        lock.lock();defer{lock.unlock()}
        guard value==epoch,!surfacePaused,phase != .suspended,phase != .failed,outstanding.count<2,now.isFinite else{return nil}
        nextGPU &+= 1
        let receipt=GPUReceipt(epoch:value,id:nextGPU)
        if outstanding.isEmpty{lastGPUProgress=now}
        outstanding[receipt.id]=receipt
        return receipt
    }
    @discardableResult func finishGPUFrame(_ receipt:GPUReceipt,now:Double=ProcessInfo.processInfo.systemUptime)->Bool {
        lock.lock();defer{lock.unlock()}
        guard outstanding.removeValue(forKey:receipt.id)==receipt else{return false}
        lastGPUProgress=outstanding.isEmpty ? nil:now
        let current=receipt.epoch==epoch && !surfacePaused && phase != .suspended && phase != .failed
        if !current {staleCallbacks &+= 1}
        return current
    }
    // Called from a separate monotonic timer; do not free Metal leases or
    // attempt recovery when a GPU command has not actually completed.
    func checkGPUStall(now:Double)->Bool {
        lock.lock();defer{lock.unlock()}
        guard now.isFinite,!surfacePaused,phase != .suspended,phase != .failed,
              !outstanding.isEmpty,let lastGPUProgress,now-lastGPUProgress>=gpuStallSeconds else{return false}
        phase = .failed
        append("phase","failed GPU no completion for 15 active seconds; outstanding=\(outstanding.count)")
        return true
    }
    @discardableResult func scopedFailure(_ detail:String,epoch value:UInt64)->Bool {
        lock.lock();defer{lock.unlock()}
        guard value==epoch,!surfacePaused,phase != .suspended,phase != .failed else{return false}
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
        guard phase != .failed, phase != next else{return}
        // A late GPU completion must never revive a failed or suspended session.
        if next == .suspended {beforeSuspend=phase;epoch &+= 1;lastGPUProgress=nil}
        else if phase == .suspended && next != .failed {return}
        phase=next;append("phase",next.rawValue+" "+detail)
    }
    func resume() {
        lock.lock();defer{lock.unlock()}
        guard phase == .suspended else{return}
        epoch &+= 1;lastGPUProgress=outstanding.isEmpty ? nil:ProcessInfo.processInfo.systemUptime
        phase=beforeSuspend;append("phase","resume "+phase.rawValue)
    }
    func record(_ kind:String,_ detail:String) {
        lock.lock();defer{lock.unlock()};append(kind,detail)
    }
    @discardableResult func completed(massing:Int,triangles:Int,issue:String?,resourcesReady:Bool=true,diagnosticTerrain:Int?=nil,scope:UInt64?=nil)->Bool {
        lock.lock();defer{lock.unlock()}
        guard phase != .failed && phase != .suspended,!surfacePaused,scope.map({$0==epoch}) ?? true else{return false}
        frames+=1
        let qualifying=diagnosticTerrain.map{$0>1806} ?? (resourcesReady && massing>100 && triangles>100)
        guard issue==nil,qualifying else{return false}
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
        guard firstFrameMS==nil,phase != .failed,phase != .suspended else{return false}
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
