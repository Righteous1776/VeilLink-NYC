import Foundation

// Cadence requests, not measured FPS guarantees. No resolution or shader changes.
struct V10FramePolicy {
    private(set) var fps=30
    private var good=0,bad=0
    mutating func observe(cpu:Double,gpu:Double,thermal:Int,pressure:UInt32,canPromote:Bool) {
        if thermal>=2 || pressure>0 || !canPromote {fps=30;good=0;bad=0;return}
        // Missing GPU timings must not count toward a continuous promotion window.
        guard cpu.isFinite,gpu.isFinite,cpu>=0,gpu>=0 else{good=0;return}
        if fps==30 {
            good = max(cpu,gpu)<=12 ? good+1:0
            if good>=120 {fps=60;good=0;bad=0}
        } else {
            bad = max(cpu,gpu)>17 ? bad+1:0
            if bad>=12 {fps=30;good=0;bad=0}
        }
    }
    mutating func reset(){self=Self()}
}

final class V10FrameGovernor {
    struct Snapshot:Codable {
        let targetFPS:Int
        let submitted,completed,backpressure:UInt64
    }
    private let lock=NSLock()
    private var policy=V10FramePolicy()
    private var submitted:UInt64=0,completed:UInt64=0,backpressure:UInt64=0
    func submit(){lock.lock();submitted &+= 1;lock.unlock()}
    func skip(){lock.lock();backpressure &+= 1;lock.unlock()}
    func complete(cpu:Double,gpu:Double,thermal:Int,pressure:UInt32,canPromote:Bool){
        lock.lock();defer{lock.unlock()}
        completed &+= 1
        policy.observe(cpu:cpu,gpu:gpu,thermal:thermal,pressure:pressure,canPromote:canPromote)
    }
    func resetCadence(){lock.lock();policy.reset();lock.unlock()}
    func snapshot()->Snapshot {
        lock.lock();defer{lock.unlock()}
        return .init(targetFPS:policy.fps,submitted:submitted,completed:completed,backpressure:backpressure)
    }
}

// Conservative hysteresis on actual process headroom; not a jetsam limit.
struct V10MemoryPolicy {
    private(set) var expanded=false
    private var goodSince:Double?
    mutating func update(now:Double,headroom:UInt64,physical:UInt64,pressure:UInt32,allowExpansion:Bool)->Bool {
        let mib:UInt64=1_048_576
        if !allowExpansion || physical<5*1024*mib || pressure>0 || headroom==0 || headroom<384*mib {
            expanded=false;goodSince=nil;return expanded
        }
        guard headroom>=768*mib else {goodSince=nil;return expanded}
        if goodSince==nil {goodSince=now}
        if let start=goodSince,now-start>=5 {expanded=true}
        return expanded
    }
}
