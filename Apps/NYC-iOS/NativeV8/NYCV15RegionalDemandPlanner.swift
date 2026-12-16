#if canImport(Metal)
import Foundation
import Metal

/// Immutable coverage policy for a rolling connected region. Coordinates
/// are world meters, not screen pixels. Only cells qualified by the
/// original source catalog enter a demand; missing support is reported
/// separately and never replaced by generated flat geometry.
struct V15RegionalDemandPlanner {
    typealias Key=V15RegionalCandidateCatalog.Key
    enum Hold:Equatable {
        case invalidObservation,primaryBoundary,missingCoverage,disconnected,occupiedLimit
    }
    struct Observation:Equatable{
        let x,z,vx,vz,radius:Double
        let occupied:Set<Key>
        let epoch:UInt64
        let now:Double
    }
    struct Plan:Equatable {
        let epoch:UInt64
        let keys:[Key]
        let required:Set<Key>
        let occupied:Set<Key>
        let missing:Set<Key>
        let hold:Hold?
        var admissible:Bool{hold==nil && !keys.isEmpty}
        var identity:Set<Key>{Set(keys)}
    }
    let available:Set<Key>
    let primary:Set<Key>
    let maximumCells:Int
    let lookahead:Double
    init(available:Set<Key>,primary:Set<Key>,maximumCells:Int=9,lookahead:Double=2){
        self.available=Set(available.filter{$0.valid}).subtracting(primary)
        self.primary=primary
        self.maximumCells=min(9,max(1,maximumCells))
        self.lookahead=lookahead.isFinite ? min(3,max(0,lookahead)):2
    }
    private static func key(_ x:Double,_ z:Double)->Key?{
        guard x.isFinite,z.isFinite,x >= -1536,x<1536,z >= -1536,z<1536 else{return nil}
        return .init(x:Int(floor(x/64)),z:Int(floor(z/64)))
    }
    private static func neighbors(_ key:Key)->[Key]{
        [.init(x:key.x-1,z:key.z),.init(x:key.x+1,z:key.z),
         .init(x:key.x,z:key.z-1),.init(x:key.x,z:key.z+1)]
    }
    private static func distance(_ a:Key,_ b:Key)->Int{
        abs(a.x-b.x)+abs(a.z-b.z)
    }
    private func footprint(x:Double,z:Double,radius:Double)->Set<Key>?{
        guard let lo=Self.key(x-radius,z-radius),let hi=Self.key(x+radius,z+radius) else{return nil}
        var result=Set<Key>()
        for a in lo.x...hi.x{for b in lo.z...hi.z{result.insert(.init(x:a,z:b))}}
        return result
    }
    /// Deterministic shortest path within qualified source coverage.
    /// The complete 48x48 grid bounds work. Tie order is stable.
    private func path(from start:Set<Key>,to target:Key)->[Key]?{
        guard available.contains(target),!start.isEmpty else{return nil}
        if start.contains(target){return []}
        let roots=start.sorted{($0.x,$0.z)<($1.x,$1.z)}
        var seen=start,queue=roots,cursor=0,parents=[Key:Key]()
        while cursor<queue.count{
            let current=queue[cursor];cursor+=1
            for n in Self.neighbors(current) where available.contains(n) && seen.insert(n).inserted{
                parents[n]=current
                if n==target{
                    var result=[n],p=n
                    while let previous=parents[p],!start.contains(previous){
                        result.append(previous);p=previous
                    }
                    return Array(result.reversed())
                }
                queue.append(n)
            }
        }
        return nil
    }
    func plan(_ observation:Observation,committed:Set<Key>)->Plan{
        let o=observation
        func denied(_ reason:Hold,required:Set<Key>=[],missing:Set<Key>=[])->Plan{
            .init(epoch:o.epoch,keys:[],required:required,occupied:o.occupied,missing:missing,hold:reason)
        }
        guard o.epoch>0,o.now.isFinite,o.now>=0,
              [o.x,o.z,o.vx,o.vz,o.radius].allSatisfy(\.isFinite),
              abs(o.vx)<=300,abs(o.vz)<=300,(0...4).contains(o.radius),
              o.occupied.count<=9,o.occupied.allSatisfy({$0.valid}),
              committed.count<=9,committed.isSubset(of:available),
              let center=Self.key(o.x,o.z),
              let foot=footprint(x:o.x,z:o.z,radius:o.radius) else{return denied(.invalidObservation)}
        let required=foot.union(o.occupied)
        if !required.isDisjoint(with:primary){return denied(.primaryBoundary,required:required,missing:required.intersection(primary))}
        let missing=required.subtracting(available)
        guard missing.isEmpty else{return denied(.missingCoverage,required:required,missing:missing)}
        guard required.count<=maximumCells else{return denied(.occupiedLimit,required:required)}
        var selected:Set<Key>=[center]
        // Connect all occupied/footprint cells through real source keys.
        for target in required.sorted(by:{(Self.distance($0,center),$0.x,$0.z)<(Self.distance($1,center),$1.x,$1.z)}){
            guard let route=path(from:selected,to:target) else{return denied(.disconnected,required:required)}
            selected.formUnion(route)
            guard selected.count<=maximumCells else{return denied(.occupiedLimit,required:required)}
        }
        // A changed demand must retain a current cell or share a real
        // cardinal boundary. This forbids distant jumps across holes.
        if !committed.isEmpty && selected.isDisjoint(with:committed) &&
            !selected.contains(where:{k in Self.neighbors(k).contains(where:committed.contains)}){
            guard let nearest=committed.sorted(by:{(Self.distance($0,center),$0.x,$0.z)<(Self.distance($1,center),$1.x,$1.z)}).first,
                  let route=path(from:selected,to:nearest) else{return denied(.disconnected,required:required)}
            selected.formUnion(route)
            guard selected.count<=maximumCells else{return denied(.disconnected,required:required)}
        }
        // Directional prefetch is optional. Never evict required cells
        // for the speculative target, and never bridge through a hole.
        let px=o.x+o.vx*lookahead,pz=o.z+o.vz*lookahead
        let predicted=Self.key(px,pz) ?? center
        func rank(_ key:Key)->(Int,Int,Int,Int){
            (Self.distance(key,predicted),Self.distance(key,center),key.x,key.z)
        }
        while selected.count<maximumCells{
            let border=Set(selected.flatMap(Self.neighbors)).intersection(available).subtracting(selected)
            guard let next=border.min(by:{rank($0)<rank($1)}) else{break}
            // Keep the candidate within a bounded local neighborhood.
            guard Self.distance(next,center)<=3 else{break}
            selected.insert(next)
        }
        return .init(epoch:o.epoch,keys:selected.sorted{($0.x,$0.z)<($1.x,$1.z)},
            required:required,occupied:o.occupied,missing:[],hold:nil)
    }
}

/// Serial owner-side streaming controller. IO and uploads run on the
/// joint owner's existing worker. No synchronous wait or artificial
/// world tick is used to finish a resource transition.
final class V15RegionalStreamSession {
    typealias Owner=V15RegionalJointOwner
    typealias Planner=V15RegionalDemandPlanner
    typealias Key=Planner.Key
    enum Status:Equatable{
        case idle,held(Planner.Hold),preparing,waitingForGPU,waitingForOccupancy,ready,failed,suspended
    }
    struct Metrics {
        var observations:UInt64=0
        var starts:UInt64=0
        var commits:UInt64=0
        var discarded:UInt64=0
        var failures:UInt64=0
        var coalesced:UInt64=0
    }
    let owner:Owner
    private let planner:Planner
    private var desired:Planner.Plan?
    private var demand:Owner.Demand?
    private var prepared:Owner.Prepared?
    private var lastTime:Double?
    private var retryAt:Double=0
    private var lastFailureKeys:Set<Key>?
    private(set) var status:Status = .idle
    private(set) var metrics=Metrics()
    private(set) var lastPlan:Planner.Plan?
    init(owner:Owner,planner:Planner){self.owner=owner;self.planner=planner}
    private func clearPending(){
        owner.cancelDemand();demand=nil;prepared=nil;desired=nil
    }
    private func drain(){
        switch owner.pollPreparation(){
        case .idle,.working:break
        case .discarded:metrics.discarded+=1
        case .ready(let value):prepared=value
        case .failed:
            metrics.failures+=1
            lastFailureKeys=desired?.identity
            retryAt=(lastTime ?? 0)+0.25
            demand=nil;prepared=nil;status = .failed
        }
    }
    /// Call from the existing serial world scheduler, with measured
    /// observer state and exact occupied cells. No invented actor lease.
    @discardableResult func update(_ observation:Planner.Observation)->Status{
        metrics.observations+=1
        // Always drain the actual worker before permitting another start.
        drain()
        guard !owner.stopped,!owner.suspended,observation.epoch==owner.epoch else{
            clearPending();status = .suspended;return status
        }
        guard observation.now.isFinite,observation.now>=0,
              lastTime.map({observation.now >= $0}) ?? true else{
            clearPending();status = .held(.invalidObservation);return status
        }
        lastTime=observation.now
        let current=owner.snapshot
        let plan=planner.plan(observation,committed:current?.keys ?? [])
        lastPlan=plan
        guard plan.admissible else{
            clearPending();status = .held(plan.hold ?? .missingCoverage);return status
        }
        if current?.epoch==observation.epoch,current?.keys==plan.identity{
            if desired != nil{clearPending()}
            status = .ready;return status
        }
        if desired?.identity != plan.identity || desired?.epoch != plan.epoch{
            clearPending()
            desired=plan
            demand=owner.request(plan.keys)
            lastFailureKeys=nil;retryAt=0
        }else{
            // Occupied cells are live constraints, not a reason to
            // duplicate the same resource payload.
            desired=plan;metrics.coalesced+=1
        }
        if let value=prepared{
            do{
                _=try owner.commit(value,occupied:observation.occupied)
                metrics.commits+=1;prepared=nil;demand=nil;desired=nil
                status = .ready
            }catch Owner.Failure.busy{status = .waitingForGPU}
            catch Owner.Failure.occupied{status = .waitingForOccupancy}
            catch{
                metrics.failures+=1;lastFailureKeys=plan.identity;retryAt=observation.now+0.25
                owner.cancelDemand();prepared=nil;demand=nil;status = .failed
            }
            return status
        }
        guard !owner.preparationInFlight else{status = .preparing;return status}
        if lastFailureKeys==plan.identity,observation.now<retryAt{status = .failed;return status}
        if demand==nil{demand=owner.request(plan.keys)}
        guard let demand else{status = .failed;return status}
        if owner.beginPreparation(demand){metrics.starts+=1;status = .preparing}
        else{status = .failed}
        return status
    }
    @discardableResult func suspend(nextEpoch:UInt64)->Bool{
        guard owner.suspend(nextEpoch:nextEpoch) else{return false}
        clearPending();lastTime=nil;lastFailureKeys=nil;retryAt=0;status = .suspended
        return true
    }
    @discardableResult func resume(epoch:UInt64)->Bool{
        drain()
        guard owner.resume(epoch:epoch) else{return false}
        status = .idle;return true
    }
    /// Explicit poll during a suspended period; no new demand starts.
    func drainRetiredPreparation(){drain()}
    @discardableResult func stop()->Bool{
        clearPending();drain()
        guard owner.stop() else{return false}
        status = .suspended;return true
    }
}
#endif
