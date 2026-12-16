#if canImport(Metal)
import Foundation

/// Cross-sector walk integration for the isolated joint world. Combines
/// source-derived observer coordinates, directional demand and the actual
/// native collision movement. This is not a production player attachment;
/// no checkpoint, vehicle or legacy-world ownership is modified.
final class V15RegionalWalkSession {
    typealias Owner=V15RegionalJointOwner
    typealias Key=Owner.Key
    typealias Planner=V15RegionalDemandPlanner
    enum Status:Equatable {
        case waiting,walking,blocked,held,suspended
    }
    struct Input:Equatable {
        let x,z:Double
        let seconds:Double
        let now:Double
    }
    struct Update {
        let status:Status
        let observer:Owner.Observer
        let residency:V15RegionalStreamSession.Status
        let generation:UInt64
    }
    struct Metrics {
        var nativeSteps:UInt64=0
        var waitingSteps:UInt64=0
        var blockedSteps:UInt64=0
        var crossedCells:UInt64=0
        var distance:Double=0
    }
    let stream:V15RegionalStreamSession
    private(set) var metrics=Metrics()
    private var lastTime:Double?
    init(stream:V15RegionalStreamSession){self.stream=stream}
    func update(_ input:Input,occupied:Set<Key>=[])->Update?{
        let owner=stream.owner
        guard let before=owner.observer else{return nil}
        guard input.x.isFinite,input.z.isFinite,abs(input.x)<=1,abs(input.z)<=1,
              input.seconds.isFinite,input.seconds>0,input.seconds<=0.1,
              input.now.isFinite,input.now>=0,lastTime.map({input.now >= $0}) ?? true,
              let footprint=Owner.observerFootprint(x:before.x,z:before.z) else{return nil}
        lastTime=input.now
        let plan=Planner.Observation(x:before.x,z:before.z,
            vx:before.vx,vz:before.vz,radius:0.30,
            occupied:occupied.union(owner.snapshot==nil ? []:footprint),
            epoch:owner.epoch,now:input.now)
        let residency=stream.update(plan)
        if owner.suspended || owner.stopped{
            return .init(status:.suspended,observer:before,residency:residency,generation:owner.generation)
        }
        if case .held=residency{
            metrics.waitingSteps+=1
            return .init(status:.held,observer:before,residency:residency,generation:owner.generation)
        }
        guard owner.snapshot?.epoch==owner.epoch,
              let after=owner.walk(x:input.x,z:input.z,seconds:input.seconds) else{
            metrics.waitingSteps+=1
            return .init(status:.waiting,observer:before,residency:residency,generation:owner.generation)
        }
        metrics.nativeSteps+=1
        let distance=hypot(after.x-before.x,after.z-before.z)
        metrics.distance+=distance
        let changed=floor(before.x/64) != floor(after.x/64) || floor(before.z/64) != floor(after.z/64)
        if changed{metrics.crossedCells+=1}
        let status:Status
        if distance>0{status = .walking}
        else if hypot(input.x,input.z)>0.02{metrics.blockedSteps+=1;status = .blocked}
        else{status = .waiting}
        return .init(status:status,observer:after,residency:residency,generation:owner.generation)
    }
    func resetInputClock(){lastTime=nil}
}
#endif
