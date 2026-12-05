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
    struct Event:Codable {let elapsedMS:Int;let kind:String;let detail:String}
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
    private let capacity=128
    private func elapsed()->Int {Int(max(0,ProcessInfo.processInfo.systemUptime-start)*1000)}
    private func append(_ kind:String,_ detail:String) {
        if events.count==capacity {events.removeFirst();dropped+=1}
        events.append(Event(elapsedMS:elapsed(),kind:String(kind.prefix(40)),detail:String(detail.prefix(320))))
    }
    func transition(_ next:Phase,detail:String="") {
        lock.lock();defer{lock.unlock()}
        guard phase != .failed, phase != next else{return}
        // A late GPU completion must never revive a failed or suspended session.
        if next == .suspended {beforeSuspend=phase}
        else if phase == .suspended && next != .failed {return}
        phase=next;append("phase",next.rawValue+" "+detail)
    }
    func resume() {
        lock.lock();defer{lock.unlock()}
        guard phase == .suspended else{return}
        phase=beforeSuspend;append("phase","resume "+phase.rawValue)
    }
    func record(_ kind:String,_ detail:String) {
        lock.lock();defer{lock.unlock()};append(kind,detail)
    }
    @discardableResult func completed(massing:Int,triangles:Int,issue:String?,resourcesReady:Bool=true,diagnosticTerrain:Int?=nil)->Bool {
        lock.lock();defer{lock.unlock()}
        guard phase != .failed && phase != .suspended else{return false}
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
