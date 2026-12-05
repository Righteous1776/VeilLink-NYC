import Foundation

/// Deterministic policy with monotonic timestamps. A memory warning retains
/// only the active cells for 30 seconds. Thermal escalation is immediate;
/// recovery is delayed to avoid oscillation. No asset or mesh mutation.
struct V8PressurePolicy {
    private(set) var level:UInt32=0
    private var holdUntil:Double=0
    private var recoverySince:Double?
    mutating func update(now:Double,memoryWarning:Bool,thermal:Int)->UInt32 {
        if memoryWarning {holdUntil=max(holdUntil,now+30)}
        let target:UInt32=now<holdUntil || thermal>=3 ? 2 : thermal>=2 ? 1:0
        if target>level {level=target;recoverySince=nil}
        else if target<level {
            if recoverySince==nil {recoverySince=now}
            if let since=recoverySince,now-since>=10 {level=target;recoverySince=nil}
        } else {recoverySince=nil}
        return level
    }
}
