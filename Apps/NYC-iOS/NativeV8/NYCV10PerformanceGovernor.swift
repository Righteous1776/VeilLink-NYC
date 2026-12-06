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
        let adaptiveFPS:Int?
        let submitted,completed,backpressure:UInt64
    }
    private let lock=NSLock()
    private var policy=V10FramePolicy()
    struct Cadence {let fps:Int;let generation:UInt64}
    private var promotionAllowed=false
    private var generation:UInt64=0
    private var effectiveFPS=30
    private var submitted:UInt64=0,completed:UInt64=0,backpressure:UInt64=0
    // Render owner applies constraints before setting the MTKView cadence.
    // Older completion evidence cannot promote a new constraint generation.
    func applyConstraints(canPromote:Bool,thermal:Int,pressure:UInt32,lowPower:Bool)->Cadence{
        lock.lock();defer{lock.unlock()}
        let allowed=canPromote && thermal<2 && pressure==0 && !lowPower
        if allowed != promotionAllowed{
            promotionAllowed=allowed;generation &+= 1;policy.reset()
        }
        if !allowed{policy.reset()}
        effectiveFPS=allowed ? policy.fps:30
        return .init(fps:effectiveFPS,generation:generation)
    }
    func submit(){lock.lock();submitted &+= 1;lock.unlock()}
    func skip(){lock.lock();backpressure &+= 1;lock.unlock()}
    func complete(cpu:Double,gpu:Double,thermal:Int,pressure:UInt32,canPromote:Bool,generation evidence:UInt64?=nil){
        lock.lock();defer{lock.unlock()}
        completed &+= 1
        if let evidence,evidence != generation{return}
        policy.observe(cpu:cpu,gpu:gpu,thermal:thermal,pressure:pressure,canPromote:canPromote && (evidence==nil || promotionAllowed))
    }
    func resetCadence(){
        lock.lock();defer{lock.unlock()}
        policy.reset();promotionAllowed=false;effectiveFPS=30;generation &+= 1
    }
    func snapshot()->Snapshot {
        lock.lock();defer{lock.unlock()}
        return .init(targetFPS:effectiveFPS,adaptiveFPS:policy.fps,submitted:submitted,completed:completed,backpressure:backpressure)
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
