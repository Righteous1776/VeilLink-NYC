import Foundation

struct V13PedestrianObstacle {
    let x,z,radius:Double
    // Six road-family slots and three other parked ride slots. The native
    // traffic snapshot has ten circles including the controlled player.
    static let parkedCapacity=9
    var valid:Bool{x.isFinite && z.isFinite && abs(x)<=1_000_000 && abs(z)<=1_000_000 && radius.isFinite && radius>0 && radius<=8}
    func contains(_ px:Double,_ pz:Double)->Bool {hypot(px-x,pz-z)<radius+0.55}
    func approaches(_ px:Double,_ pz:Double,fromX:Double,fromZ:Double)->Bool{
        // Sweep the complete bounded displacement. Endpoint-only distance
        // misses a chord that clips a circular footprint and exits again.
        let ox=fromX-x,oz=fromZ-z,dx=px-fromX,dz=pz-fromZ
        let lengthSquared=dx*dx+dz*dz
        guard lengthSquared>1e-16 else{return false}
        let before=hypot(ox,oz)
        let threshold=min(before,radius+0.55)
        let t=max(0,min(1,-(ox*dx+oz*dz)/lengthSquared))
        let closest=hypot(ox+t*dx,oz+t*dz)
        // A pre-existing overlap may leave tangentially or outward, but
        // may not deepen even transiently during the movement.
        return closest<threshold-1e-8
    }
}
/// Same-tick reservations supplement the immutable start-of-tick
/// pedestrian neighborhood. They prevent two accepted movements from
/// claiming conflicting local space before either is published.
/// All coordinates and bounds are in the fictional game simulation.
struct V15PedestrianTickReservations {
    static let separation=0.65
    static let maximumMove=0.6
    static let capacity=96

    struct Movement: Equatable {
        let actor:UInt32
        let start,end:SIMD2<Double>
        var valid:Bool{
            actor>0 && [start.x,start.y,end.x,end.y].allSatisfy({
                $0.isFinite && abs($0)<=1_000_000
            }) && hypot(end.x-start.x,end.y-start.y)<=V15PedestrianTickReservations.maximumMove
        }
    }

    private struct Cell:Hashable{
        let x,z:Int
        init(_ point:SIMD2<Double>){
            x=Int(floor(point.x/2))
            z=Int(floor(point.y/2))
        }
        init(x:Int,z:Int){self.x=x;self.z=z}
    }

    private var moves=[UInt32:Movement]()
    private var cells=[Cell:Set<UInt32>]()
    private(set) var checks:UInt64=0
    private(set) var rejected:UInt64=0
    var count:Int{moves.count}

    /// Closest separation if both actors interpolate their bounded
    /// displacement over the same game tick. This is not a new physics
    /// solver or an authority to cross a street.
    static func minimumSeparation(_ a:Movement,_ b:Movement)->Double?{
        guard a.valid,b.valid,a.actor != b.actor else{return nil}
        let initial=a.start-b.start
        let relative=(a.end-a.start)-(b.end-b.start)
        let denom=relative.x*relative.x+relative.y*relative.y
        let time=denom>1e-12 ?
            max(0,min(1,-(initial.x*relative.x+initial.y*relative.y)/denom)):0
        let at=initial+relative*time
        return hypot(at.x,at.y)
    }

    private func conflicting(_ candidate:Movement,_ existing:Movement)->Bool{
        guard let distance=Self.minimumSeparation(candidate,existing) else{return true}
        let before=hypot(candidate.start.x-existing.start.x,candidate.start.y-existing.start.y)
        let after=hypot(candidate.end.x-existing.end.x,candidate.end.y-existing.end.y)
        // Existing overlapping legacy positions may separate. Never
        // increase an existing overlap or create a new one.
        if before<Self.separation{
            return distance<before-1e-8 || after<before-1e-8
        }
        return distance<Self.separation-1e-8
    }

    /// Validate against previously committed movement candidates. Start
    /// cells are sufficient: both displacements are at most .6 game m.
    /// No mutation other than counters until the full move is accepted.
    mutating func permits(_ candidate:Movement)->Bool{
        guard candidate.valid,moves[candidate.actor] != nil || count<Self.capacity else{
            rejected &+= 1
            return false
        }
        let center=Cell(candidate.start)
        for x in (center.x-1)...(center.x+1){
            for z in (center.z-1)...(center.z+1){
                for actor in (cells[Cell(x:x,z:z)] ?? []).sorted() where actor != candidate.actor{
                    guard let existing=moves[actor] else{continue}
                    checks &+= 1
                    if conflicting(candidate,existing){
                        rejected &+= 1
                        return false
                    }
                }
            }
        }
        return true
    }

    /// Atomic replacement for a route-end transfer; a rejected adjustment
    /// preserves the original accepted curb reservation.
    @discardableResult
    mutating func reserve(_ candidate:Movement)->Bool{
        if let existing=moves[candidate.actor],existing.start != candidate.start{
            rejected &+= 1
            return false
        }
        guard permits(candidate) else{return false}
        moves[candidate.actor]=candidate
        cells[Cell(candidate.start),default:[]].insert(candidate.actor)
        return true
    }

    func accepted(_ actor:UInt32)->Movement?{moves[actor]}
}

struct V12PedestrianPose {
    let id:UInt32
    let x,z,heading,speed,distance:Double
    var elevation:Double=0
    var inTransit:Bool=false
    var groundOffset:Double=0
    var supportBusID:UInt32?=nil
    var supportBlend:Double=1
}
// Render-only transfer path; authoritative ownership changes at admission.
// A snapshot retains the same actor ID until the 0.8 s transition ends.
struct V13TransitMotion {
    let id,bus:UInt32
    let tick:UInt64
    let boarding:Bool
    let ax,az,bx,bz,distance:Double
    // Fixed standing slots in the central aisle, synchronized with cabin mesh.
    // Render pose only; no road collision or independent simulated actor.
    static func onboard(_ rider:V12PedestrianCheckpoint.Passenger,busX:Double,busZ:Double,heading:Double)->V12PedestrianPose?{
        guard let seat=rider.seat,(0..<12).contains(seat) else{return nil}
        let x=seat%2==0 ? -0.10:0.10
        let z = -4.55+Double(seat)*0.70
        let angle=Double.pi-heading
        return .init(id:rider.id,x:busX+x*cos(angle)+z*sin(angle),
                     z:busZ-x*sin(angle)+z*cos(angle),heading:heading,speed:0,
                     distance:rider.distance,elevation:0.49,inTransit:true,supportBusID:rider.bus)
    }
    static func compose(street:[V12PedestrianPose],motions:[Self],tick:UInt64,fraction:Double)->[V12PedestrianPose]{
        var output=street
        for m in motions{
            guard tick>=m.tick,tick-m.tick<8 else{continue}
            let t=max(0,min(1,(Double(tick-m.tick)+fraction)/8))
            let live=street.first{$0.id==m.id}
            // An alighting actor blends toward its current authoritative
            // sidewalk pose, not toward a stale landing position.
            if !m.boarding && live==nil{continue}
            if m.boarding && live != nil{continue}
            let bx=live?.x ?? m.bx,bz=live?.z ?? m.bz
            let dx=bx-m.ax,dz=bz-m.az
            let length=hypot(dx,dz)
            let blend=m.boarding ? max(0,(t-0.65)/0.35):max(0,1-t/0.35)
            let rise=blend*0.62
            let pose=V12PedestrianPose(id:m.id,x:m.ax+dx*t,z:m.az+dz*t,
                heading:atan2(dx,-dz),speed:min(1.6,length/0.8),distance:m.distance+length*t,elevation:rise,inTransit:true,
                supportBusID:blend>0 ? m.bus:nil,supportBlend:blend)
            output.removeAll{$0.id==m.id}
            output.append(pose)
        }
        return output
    }
}
struct V12PedestrianRoute {
    let ax,az,bx,bz,length:Double
    let spawnable:Bool
    let crossing:Bool
    let links:[Int]
}
// Copied transit service point. The door positions use source bus geometry.
struct V13TransitService {
    let bus:UInt32
    let token:UInt64
    let doorX,doorZ:Double
}
// Original boroughs.js land-use channels: park, industry, suburb, marsh.
// The mapped bytes are shared immutable source data, not a second GPU texture.
struct V13PopulationLandUse {
    struct Sample {
        let park,industry,suburb,marsh:Double
        // Blend source channels rather than force an arbitrary district boundary.
        func activity(phase:Int)->Double{
            let values:[Double]
            switch phase {
            case 0:values=[0.58,0.92,0.78,0.40]
            case 1:values=[1.0,0.68,0.65,0.40]
            case 2:values=[0.96,0.45,0.88,0.40]
            default:values=[0.42,0.40,0.75,0.40]
            }
            let weights=[park,industry,suburb,marsh]
            let sum=weights.reduce(0,+)
            let weighted=zip(weights,values).reduce(0.0){$0+$1.0*$1.1}
            return (max(0,1-sum)+weighted)/max(1,sum)
        }
    }
    static let width=1024,height=1664
    let data:Data
    init?(data:Data){
        guard data.count==Self.width*Self.height*4 else{return nil}
        self.data=data
    }
    func sample(x:Double,z:Double)->Sample?{
        guard x.isFinite,z.isFinite,x >= -14000,x < 18000,z >= -24000,z < 28000 else{return nil}
        let i=min(Self.width-1,Int((x+14000)/32000*Double(Self.width)))
        let j=min(Self.height-1,Int((z+24000)/52000*Double(Self.height)))
        let o=data.startIndex+(j*Self.width+i)*4
        return .init(park:Double(data[o])/255,industry:Double(data[o+1])/255,
                     suburb:Double(data[o+2])/255,marsh:Double(data[o+3])/255)
    }
}
// Stylized world-time schedule, not actual Census or observed NYC footfall.
struct V13PopulationPolicy {
    let phase:Int
    let demand:Double
    init(hour:Double){
        let h=hour.isFinite ? (hour.truncatingRemainder(dividingBy:24)+24).truncatingRemainder(dividingBy:24):13.5
        if h>=6 && h<10 {phase=0;demand=0.95}      // commute
        else if h>=10 && h<16 {phase=1;demand=0.86} // errands
        else if h>=16 && h<21 {phase=2;demand=1.0} // evening
        else {phase=3;demand=0.36}                 // late night
    }
    func target(cap:Int,streetDensity:Double)->Int{
        Int((Double(max(0,min(96,cap)))*demand*max(0.40,min(1,streetDensity))).rounded())
    }
}
final class V12PedestrianSimulation {
    private struct Person { var id:UInt32;var route:Int;var s,speed,distance:Double;var visits:UInt32=0;var deferred=0.0;var itinerary:V12PedestrianCheckpoint.Itinerary? = nil }
    private let routes:[V12PedestrianRoute]
    private let landUse:V13PopulationLandUse?
    private var cells:[V12SimulationCell:[Int]]=[:]
    private var people:[Person]=[]
    private var passengers:[V12PedestrianCheckpoint.Passenger]=[]
    // A real player reserves one of the existing twelve cabin slots.
    // Ephemeral ownership; never include the reservation in NPC checkpoints.
    private var playerReservation:(bus:UInt32,seat:Int)?
    var reservedPlayerSeat:Int?{playerReservation?.seat}

    func occupiedCabinSlots(bus:UInt32)->Set<Int>{
        var used=Set(passengers.filter{$0.bus==bus}.compactMap(\.seat))
        if let reservation=playerReservation,reservation.bus==bus{used.insert(reservation.seat)}
        return used
    }

    func availablePlayerSeat(bus:UInt32)->Int?{
        guard bus>0,playerReservation==nil else{return nil}
        // Prefer the front of the aisle to keep the player's transfer short.
        let occupied=occupiedCabinSlots(bus:bus)
        return (0..<12).reversed().first{!occupied.contains($0)}
    }

    func reservePlayerSeat(bus:UInt32)->Int?{
        guard let seat=availablePlayerSeat(bus:bus) else{return nil}
        playerReservation=(bus,seat)
        return seat
    }

    @discardableResult
    func releasePlayerSeat(bus:UInt32,seat:Int)->Bool{
        guard let reservation=playerReservation,reservation.bus==bus,reservation.seat==seat else{return false}
        playerReservation=nil
        return true
    }

    /// Use actual admitted sidewalk segments, not an arbitrary offset in
    /// the road. Candidate positions still require native collision checks.
    func passengerCurbCandidates(doorX:Double,doorZ:Double)->[SIMD2<Double>]{
        guard doorX.isFinite,doorZ.isFinite,abs(doorX)<=1e6,abs(doorZ)<=1e6 else{return []}
        let c=Self.cell(doorX,doorZ)
        var routeIDs=Set<Int>()
        for dx in -1...1{for dz in -1...1{
            routeIDs.formUnion(cells[.init(x:c.x+Int32(dx),z:c.z+Int32(dz))] ?? [])
        }}
        var candidates:[(route:Int,s:Double,p:SIMD2<Double>,d:Double)]=[]
        for id in routeIDs.sorted().prefix(512){
            let r=routes[id]
            guard r.spawnable,!r.crossing,r.length.isFinite,r.length>0 else{continue}
            let dx=r.bx-r.ax,dz=r.bz-r.az
            let projected=max(0,min(r.length,((doorX-r.ax)*dx+(doorZ-r.az)*dz)/r.length))
            for offset in [0.0,-0.45,0.45,-0.9,0.9,-1.5,1.5]{
                let s=max(0,min(r.length,projected+offset))
                let f=s/r.length
                let p=SIMD2(r.ax+dx*f,r.az+dz*f)
                let d=hypot(p.x-doorX,p.y-doorZ)
                guard d<=2.5 else{continue}
                candidates.append((id,s,p,d))
            }
        }
        candidates.sort{
            if $0.d != $1.d{return $0.d<$1.d}
            if $0.route != $1.route{return $0.route<$1.route}
            return $0.s<$1.s
        }
        var result:[SIMD2<Double>]=[]
        for row in candidates{
            guard !result.contains(where:{hypot($0.x-row.p.x,$0.y-row.p.y)<0.1}) else{continue}
            result.append(row.p)
            if result.count==12{break}
        }
        return result
    }
    private(set) var boarded=0
    private(set) var alighted=0
    private(set) var retiredPassengers=0
    private(set) var transitMotions:[V13TransitMotion]=[]
    var passengerCount:Int {passengers.count}
    var onboardPassengers:[V12PedestrianCheckpoint.Passenger] {passengers}
    private var accumulator=0.0
    private var nextID:UInt32=1
    private var cursor=0
    private var candidateCell:V12SimulationCell?
    private var candidates:[Int]=[]
    private var tick:UInt64=0
    private var itineraryOwner=0
    private(set) var scheduledTarget=0
    private(set) var plannedTrips:UInt64=0
    private(set) var arrivals:UInt64=0
    var scheduledPeople:Int {people.filter{$0.itinerary != nil}.count}
    private var poseCache:[V12PedestrianPose]=[]
    private(set) var nearUpdates:UInt64=0
    private(set) var farUpdates:UInt64=0
    private(set) var avoidanceChecks:UInt64=0
    private(set) var candidateRebuilds:UInt64=0
    private(set) var candidateChecks:UInt64=0
    static let admissionScanLimit=128
    // Two-metre bins cover the entire separation test via a 3x3 query.
    private static func neighborCell(_ x:Double,_ z:Double)->V12SimulationCell {
        .init(x:Int32(floor(x/2)),z:Int32(floor(z/2)))
    }
    private(set) var reservationChecks:UInt64=0
    private(set) var reservationConflicts:UInt64=0
    private(set) var headOnYields:UInt64=0
    private(set) var junctionYields:UInt64=0
    private(set) var followingLimited:UInt64=0
    private(set) var followingHeld:UInt64=0
    private(set) var spawned=0
    private(set) var retired=0
    private(set) var transitions=0
    private(set) var crossingEntries:UInt64=0
    private(set) var crossingWaits:UInt64=0
    var crossingCount:Int {people.reduce(0){$0+(routes[$1.route].crossing ? 1:0)}}
    // Ordinary streaming retirement must precede lease renewal: a distant
    // stale crossing must not veto the tick which would have removed it.
    @discardableResult func retireOutsideObserver(x:Double,z:Double)->Int {
        guard x.isFinite,z.isFinite,abs(x)<=1_000_000,abs(z)<=1_000_000 else{return 0}
        let before=people.count
        let departed=people.filter{let p=pose($0);return hypot(p.x-x,p.z-z)>176}
        for person in departed {civilianEvents.end(actor:person.id,reason:.streamedOut,tick:tick)}
        people.removeAll{let p=pose($0);return hypot(p.x-x,p.z-z)>176}
        let count=before-people.count
        if count>0{retired+=count;poseCache=people.map{pose($0)}}
        return count
    }
    // Stable unique route order for one atomic renewal in the native owner.
    // Multiple people on the same route share one geometric reservation.
    var activeCrossingRoutes:[V12PedestrianRoute] {
        Set(people.map(\.route)).sorted().compactMap{routes[$0].crossing ? routes[$0]:nil}
    }
    struct CrossingSegment:Equatable{
        let ax,az,bx,bz:Double
        init(_ r:V12PedestrianRoute){ax=r.ax;az=r.az;bx=r.bx;bz=r.bz}
        init(ax:Double,az:Double,bx:Double,bz:Double){self.ax=ax;self.az=az;self.bx=bx;self.bz=bz}
    }
    /// Only forward route progress may release a crossing prefix. Use the
    /// rearmost actor, not the leading actor or an average. Keep an extra
    /// half meter behind that actor in addition to the native corridor's
    /// unchanged 2.8 m expansion. No route ownership or actor pose changes.
    /// Full crossing entry continues through the original signal/native
    /// admission, so a new actor can never inherit a shortened reservation.
    var remainingCrossingSegments:[CrossingSegment]{remainingCrossingSegments(for:people)}
    private func remainingCrossingSegments(for population:[Person])->[CrossingSegment]{
        var earliest=[Int:Double]()
        for person in population where routes[person.route].crossing{
            earliest[person.route]=min(earliest[person.route] ?? person.s,person.s)
        }
        return earliest.keys.sorted().map{index in
            let r=routes[index],progress=earliest[index]!
            guard progress.isFinite,progress>=0,progress<=r.length,r.length>=0.02 else{return .init(r)}
            let released=max(0,min(progress-0.5,r.length-0.02))
            // Keep exact source endpoints for unchanged reservations.
            guard released>0 else{return .init(r)}
            let f=released/r.length
            return .init(ax:r.ax+(r.bx-r.ax)*f,az:r.az+(r.bz-r.az)*f,bx:r.bx,bz:r.bz)
        }
    }
    // Keep the per-route interface for independent fixture validation.
    func reserveActiveCrossings(_ reserve:(V12PedestrianRoute)->Bool)->Bool {
        for route in activeCrossingRoutes {
            if !reserve(route) {return false}
        }
        return true
    }
    // Recover actors at an exact authored endpoint of a conflicting
    // crossing. Entry rollback is opt-in for the live simulation owner:
    // the actor has not advanced along the crossing at all and can own
    // an original incoming sidewalk ending at that same point.
    // Both cases are zero-displacement route ownership corrections,
    // not despawns, jumps or new crossing admissions.
    // The native replacement callback must be an atomic all-or-nothing
    // operation. No Swift state changes until that transaction succeeds.
    @discardableResult func recoverCompletedCrossings(
        available:(V12PedestrianRoute)->Bool,
        curbClear:(Double,Double)->Bool,
        renew:([V12PedestrianRoute])->Bool,
        allowEntryRollback:Bool=false
    )->Int{
        guard let plan=endpointProposal(available:available,curbClear:curbClear,
                                         allowEntryRollback:allowEntryRollback,strict:true),
              plan.corrected>0,renew(crossingRoutes(for:plan.people)) else{return 0}
        publishCrossingCorrection(plan.people,count:plan.corrected)
        return plan.corrected
    }
    private func crossingRoutes(for population:[Person])->[V12PedestrianRoute]{
        Set(population.map(\.route)).sorted().compactMap{routes[$0].crossing ? routes[$0]:nil}
    }
    private func publishCrossingCorrection(_ population:[Person],count:Int){
        guard count>0 else{return}
        people=population
        poseCache=people.map{pose($0)}
        transitions+=count
    }
    private func endpointProposal(available:(V12PedestrianRoute)->Bool,
                                  curbClear:(Double,Double)->Bool,
                                  allowEntryRollback:Bool,strict:Bool)->(people:[Person],corrected:Int)?{
        let active=Set(people.map(\.route)).sorted().filter{routes[$0].crossing}
        let blocked=Set(active.filter{!available(routes[$0])})
        let positions=people.map{pose($0)}
        var proposed=people
        var corrected=0
        for i in people.indices where blocked.contains(people[i].route){
            // An unresolved actor stays exactly where it is. Legacy
            // strict callers still reject the entire endpoint proposal.
            guard let p=correctedEndpoint(at:i,positions:positions,
                curbClear:curbClear,allowEntryRollback:allowEntryRollback) else{
                if strict{return nil}
                continue
            }
            proposed[i]=p;corrected+=1
        }
        return (proposed,corrected)
    }
    private func correctedEndpoint(at i:Int,positions:[V12PedestrianPose],
                                   curbClear:(Double,Double)->Bool,
                                   allowEntryRollback:Bool)->Person?{
        let position=positions[i]
        var p=people[i]
        let r=routes[p.route]
        // Reject even tiny relocation, mid-crossing actors, occupied
        // curb positions and other nearby pedestrians. Source route
        // links, not spatial proximity alone, authorize a transfer.
        let atExit=p.s==r.length && position.x==r.bx && position.z==r.bz
        let atEntry=allowEntryRollback && p.s==0 && position.x==r.ax && position.z==r.az
        guard atExit || atEntry else{return nil}
        let x=position.x,z=position.z
        guard curbClear(x,z),
              !positions.contains(where:{$0.id != p.id && hypot($0.x-x,$0.z-z)<0.65})
        else{return nil}
        if atExit{
            let links=r.links.sorted().filter{
                let n=routes[$0]
                return n.spawnable && !n.crossing && n.ax==r.bx && n.az==r.bz
            }
            guard let first=links.first else{return nil}
            let planned=p.itinerary.flatMap{$0.path.count>1 ? $0.path[1]:nil}
            let next=planned.flatMap{links.contains($0) ? $0:nil} ?? first
            p.route=next;p.s=0;p.visits &+= 1
            if var plan=p.itinerary{
                if plan.path.count>1 && plan.path[1]==next{plan.path.removeFirst()}
                else{plan.path=[];plan.dwell=0;plan.retry=tick}
                p.itinerary=plan
            }
        }else{
            // The existing spawnable-route spatial index includes
            // endpoints. Require an exact directed incoming link,
            // and verify the actual computed endpoint before publish.
            let incoming=(cells[Self.cell(x,z)] ?? []).filter{index in
                let n=routes[index]
                return n.spawnable && !n.crossing && n.bx==x && n.bz==z &&
                    n.links.contains(p.route)
            }.sorted()
            guard let predecessor=incoming.first else{return nil}
            p.route=predecessor;p.s=routes[predecessor].length
            // This is a rollback before any crossing displacement,
            // not a new visit or a rewind of accumulated distance.
            if var plan=p.itinerary{
                plan.path=[];plan.dwell=0;plan.retry=tick;p.itinerary=plan
            }
        }
        p.speed=0;p.deferred=0
        let correctedPose=pose(p)
        guard correctedPose.x==x,correctedPose.z==z else{return nil}

        return p
    }
    struct CrossingRecovery:Equatable{
        let accepted:Bool
        let corrected:Int
        let shortened:Bool
    }
    /// The full renewal has already failed. Combine independently safe
    /// zero-displacement endpoint corrections with the remaining corridor
    /// of every still-crossing actor in one native replacement transaction.
    /// Mid-crossing and occupied-curb actors are never relocated or erased;
    /// their current route remains protected by its full or suffix lease.
    /// Every failed native replacement must retain its old complete set.
    func recoverMixedCrossings(available:(V12PedestrianRoute)->Bool,
                               curbClear:(Double,Double)->Bool,
                               renew:([CrossingSegment])->Bool)->CrossingRecovery{
        let failed=CrossingRecovery(accepted:false,corrected:0,shortened:false)
        let originalFull=crossingRoutes(for:people).map{CrossingSegment($0)}
        let originalRemaining=remainingCrossingSegments
        guard let plan=endpointProposal(available:available,curbClear:curbClear,
                                         allowEntryRollback:true,strict:false) else{return failed}
        let full=crossingRoutes(for:plan.people).map{CrossingSegment($0)}
        let suffix=remainingCrossingSegments(for:plan.people)
        // Preserve the complete corridor whenever endpoint correction
        // alone is sufficient. Only release a proven traversed prefix.
        if plan.corrected>0,renew(full){
            publishCrossingCorrection(plan.people,count:plan.corrected)
            return .init(accepted:true,corrected:plan.corrected,shortened:false)
        }
        if suffix != full,renew(suffix){
            publishCrossingCorrection(plan.people,count:plan.corrected)
            return .init(accepted:true,corrected:plan.corrected,shortened:true)
        }
        // If the combined proposal failed, a pure suffix recovery may
        // still be possible. Do not submit duplicate corridor sets.
        if plan.corrected>0,originalRemaining != originalFull,
           originalRemaining != full,originalRemaining != suffix,
           renew(originalRemaining){
            return .init(accepted:true,corrected:0,shortened:true)
        }
        return failed
    }
    static let capacity=96
    init(rows:[[Double]],landUse:V13PopulationLandUse?=nil) throws {
        self.landUse=landUse
        enum Invalid:Error {case routes}
        guard rows.count>=2,rows.count<=500_000 else{throw Invalid.routes}
        var decoded:[V12PedestrianRoute]=[]
        for (i,r) in rows.enumerated() {
            guard r.count>=6,r.count<=512,r.prefix(4).allSatisfy({$0.isFinite && abs($0)<=1_000_000}),
                  r[4]==0 || r[4]==1 || r[4]==2 else{throw Invalid.routes}
            let length=hypot(r[2]-r[0],r[3]-r[1])
            guard length>=0.009,length<=10_000,(r[4] != 2 || length<=64) else{throw Invalid.routes}
            var links:[Int]=[]
            for v in r.dropFirst(5){
                guard v.isFinite,v>=0,v<Double(rows.count),v.rounded()==v else{throw Invalid.routes}
                let j=Int(v),n=rows[j]
                guard j != i,n.count>=4,hypot(r[2]-n[0],r[3]-n[1])<=0.05 else{throw Invalid.routes}
                links.append(j)
            }
            decoded.append(.init(ax:r[0],az:r[1],bx:r[2],bz:r[3],length:length,spawnable:r[4]==1,crossing:r[4]==2,links:links))
        }
        routes=decoded
        var memberships=0
        for (i,r) in routes.enumerated() where r.spawnable {
            let steps=max(1,Int(ceil(r.length/32)))
            var seen=Set<V12SimulationCell>()
            for k in 0...steps {
                let f=Double(k)/Double(steps)
                seen.insert(Self.cell(r.ax+(r.bx-r.ax)*f,r.az+(r.bz-r.az)*f))
            }
            memberships+=seen.count
            guard memberships<=4_000_000 else{throw Invalid.routes}
            for c in seen {cells[c,default:[]].append(i)}
        }
    }
    private static func cell(_ x:Double,_ z:Double)->V12SimulationCell {
        .init(x:Int32(floor(x/64)),z:Int32(floor(z/64)))
    }
    private func pose(_ p:Person)->V12PedestrianPose {
        let r=routes[p.route],f=p.s/r.length
        return .init(id:p.id,x:r.ax+(r.bx-r.ax)*f,z:r.az+(r.bz-r.az)*f,heading:atan2(r.bx-r.ax,-(r.bz-r.az)),speed:p.speed,distance:p.distance)
    }
    var poses:[V12PedestrianPose] {poseCache}
    func capture()->V12PedestrianCheckpoint {
        let scheduler:V12PedestrianCheckpoint.Scheduler? = candidateCell != nil || itineraryOwner != 0 ?
            .init(owner:itineraryOwner,cursor:cursor,cellX:candidateCell?.x,cellZ:candidateCell?.z):nil
        return .init(people:people.map{.init(id:$0.id,route:$0.route,s:$0.s,speed:$0.speed,distance:$0.distance,visits:$0.visits,deferred:$0.deferred,itinerary:$0.itinerary)},passengers:passengers.isEmpty ? nil:passengers,scheduler:scheduler,nextID:nextID,tick:tick)
    }
    func canRestore(_ state:V12PedestrianCheckpoint)->Bool {
        guard state.valid else{return false}
        if let scheduler=state.scheduler,let x=scheduler.cellX,let z=scheduler.cellZ{
            let count=candidateRoutes(.init(x:x,z:z)).count
            guard scheduler.cursor<max(1,count) else{return false}
        }
        return state.people.allSatisfy{p in
            guard p.route<routes.count,p.s<=routes[p.route].length+1e-8 else{return false}
            guard let plan=p.itinerary else{return true}
            if plan.path.isEmpty{return plan.dwell==0}
            guard plan.path.first==p.route,plan.path.allSatisfy({$0<routes.count}),
                  let goal=plan.path.last,routes[goal].spawnable,!routes[goal].crossing else{return false}
            if plan.dwell>0 && (plan.path.count != 1 || routes[p.route].crossing || p.s+1e-8<routes[p.route].length*0.5){return false}
            return zip(plan.path,plan.path.dropFirst()).allSatisfy{routes[$0.0].links.contains($0.1)}
        }
    }
    @discardableResult func restore(_ state:V12PedestrianCheckpoint)->Bool {
        guard playerReservation==nil,canRestore(state) else{return false}
        people=state.people.map{.init(id:$0.id,route:$0.route,s:$0.s,speed:$0.speed,distance:$0.distance,visits:$0.visits,deferred:$0.deferred,itinerary:$0.itinerary)}
        passengers=state.passengers ?? []
        // Old records omitted slots. Allocate once, then preserve across saves.
        for i in passengers.indices where passengers[i].seat==nil{
            let bus=passengers[i].bus
            let occupied=Set(passengers.filter{$0.bus==bus}.compactMap(\.seat))
            passengers[i].seat=(0..<12).first{!occupied.contains($0)}
        }
        transitMotions.removeAll(keepingCapacity:true)
        tick=state.tick;nextID=state.nextID;accumulator=0;cursor=state.scheduler?.cursor ?? 0;itineraryOwner=state.scheduler?.owner ?? 0
        candidateCell=nil;candidates=[]
        if let x=state.scheduler?.cellX,let z=state.scheduler?.cellZ{
            let cell=V12SimulationCell(x:x,z:z)
            candidateCell=cell;candidates=candidateRoutes(cell)
        }
        poseCache=people.map{pose($0)}
        _ = civilianEvents.restore(civilianActivities,tick:tick)
        return true
    }
    // Transfer only at a validated sidewalk near a fully open stopped bus.
    // Identity moves between street and onboard collections, never duplicates.
    // No off-route walking or road teleport: the short door threshold is abstract.
    func exchangeTransit(_ services:[V13TransitService],liveBuses:Set<UInt32>,trafficTick:UInt64){
        let oldCount=passengers.count
        passengers.removeAll{!liveBuses.contains($0.bus)}
        retiredPassengers+=oldCount-passengers.count
        transitMotions.removeAll{!liveBuses.contains($0.bus) || trafficTick<$0.tick || trafficTick-$0.tick>=8}
        var exchanged=Set<UInt32>()
        for service in services.sorted(by:{$0.bus<$1.bus}){
            guard liveBuses.contains(service.bus),service.doorX.isFinite,service.doorZ.isFinite,
                  abs(service.doorX)<=1_000_000,abs(service.doorZ)<=1_000_000 else{continue}
            let c=Self.cell(service.doorX,service.doorZ)
            var candidates=Set<Int>()
            for dx in -1...1 {for dz in -1...1 {
                candidates.formUnion(cells[.init(x:c.x+Int32(dx),z:c.z+Int32(dz))] ?? [])
            }}
            var best:(route:Int,s:Double,d:Double)?
            // Limit query work; prefer nearest point on validated sidewalk.
            for id in candidates.sorted().prefix(512){
                let r=routes[id]
                let t=max(0,min(1,((service.doorX-r.ax)*(r.bx-r.ax)+(service.doorZ-r.az)*(r.bz-r.az))/(r.length*r.length)))
                let d=hypot(r.ax+(r.bx-r.ax)*t-service.doorX,r.az+(r.bz-r.az)*t-service.doorZ)
                if d<=2.5 && d<(best?.d ?? .infinity){best=(id,t*r.length,d)}
            }
            guard let curb=best else{continue}
            // At most one transfer each second per bus. Disembarking precedes boarding.
            guard (trafficTick+UInt64(service.bus))%10==0 else{continue}
            if let i=passengers.firstIndex(where:{$0.bus==service.bus && $0.stopToken != service.token && trafficTick >= $0.boardedAt+100}){
                let rider=passengers[i]
                let p=Person(id:rider.id,route:curb.route,s:curb.s,speed:0,distance:rider.distance,visits:rider.visits)
                let q=pose(p)
                if !people.contains(where:{let o=pose($0);return hypot(o.x-q.x,o.z-q.z)<0.8}){
                    passengers.remove(at:i);people.append(p);exchanged.insert(p.id);alighted+=1
                    transitMotions.append(.init(id:p.id,bus:service.bus,tick:trafficTick,boarding:false,
                        ax:service.doorX,az:service.doorZ,bx:q.x,bz:q.z,distance:rider.distance))
                    continue
                }
            }
            guard occupiedCabinSlots(bus:service.bus).count<12 else{continue}
            let eligible=people.indices.filter{i in
                let p=people[i],q=pose(p)
                return !exchanged.contains(p.id) && routes[p.route].spawnable && !routes[p.route].crossing &&
                    hypot(q.x-service.doorX,q.z-service.doorZ)<=2.5 && p.id%3==service.bus%3 && !transitMotions.contains{$0.id==p.id}
            }.sorted{people[$0].id<people[$1].id}
            if let i=eligible.first{
                let p=people.remove(at:i),q=pose(p)
                civilianEvents.end(actor:p.id,reason:.boarded,tick:tick)
                transitMotions.append(.init(id:p.id,bus:service.bus,tick:trafficTick,boarding:true,
                    ax:q.x,az:q.z,bx:service.doorX,bz:service.doorZ,distance:p.distance))
                let occupied=occupiedCabinSlots(bus:service.bus)
                let seat=(0..<12).first{!occupied.contains($0)}
                passengers.append(.init(id:p.id,bus:service.bus,boardedAt:trafficTick,stopToken:service.token,distance:p.distance,visits:p.visits,seat:seat))
                exchanged.insert(p.id);boarded+=1
            }
        }
        poseCache=people.map{pose($0)}
    }
    // Spatial demand from original sidewalk route coverage, not invented
    // administrative district labels. Bounded nine-cell lookup.
    private func candidateRoutes(_ c:V12SimulationCell)->[Int]{
        var unique=Set<Int>()
        for dx in -2...2 {for dz in -2...2 {
            unique.formUnion(cells[.init(x:c.x+Int32(dx),z:c.z+Int32(dz))] ?? [])
        }}
        return unique.sorted()
    }
    private func density(_ x:Double,_ z:Double,phase:Int?=nil)->Double{
        let c=Self.cell(x,z)
        var total=0
        for dx in -1...1 {for dz in -1...1{
            total+=min(32,cells[.init(x:c.x+Int32(dx),z:c.z+Int32(dz))]?.count ?? 0)
        }}
        let street=min(1,0.40+Double(total)/100)
        guard let phase,let sample=landUse?.sample(x:x,z:z) else{return street}
        return max(0.40,street*sample.activity(phase:phase))
    }
    private(set) var civilianEvents=V15CivilianEventJournal()
    private(set) var itineraryExpanded:UInt64=0
    private(set) var itineraryDiscovered:UInt64=0
    var civilianActivities:[V15CivilianActivity]{
        V15CivilianActivity.snapshot(capture(),routes:routes)
    }
    struct CivilianSnapshotKey:Equatable{
        let tick:UInt64
        let boarded:Int
        let alighted:Int
        let retired:Int
        let retiredPassengers:Int
        let eventSequence:UInt64
    }
    var civilianSnapshotKey:CivilianSnapshotKey{
        .init(tick:tick,boarded:boarded,alighted:alighted,retired:retired,
              retiredPassengers:retiredPassengers,eventSequence:civilianEvents.sequence)
    }
    var civilianLocalSnapshot:V15CivilianLocalSnapshot{
        let state=capture()
        return .init(tick:state.tick,destinations:V15CivilianDestinationIndex.snapshot(state:state,routes:routes),
            events:civilianEvents.totals,scheduled:scheduledPeople,population:state.people.count+(state.passengers?.count ?? 0),
            onboard:state.passengers?.count ?? 0,plannedTrips:plannedTrips,arrived:arrivals,
            eventFeed:V15CivilianEventGroup.snapshot(receipts:civilianEvents.recent,routes:routes))
    }
    private func planOne(_ policy:V13PopulationPolicy,rain:Double){
        guard !people.isEmpty else{return}
        var goals=[Int:Int]()
        for person in people{
            if let goal=person.itinerary?.path.last{goals[goal,default:0]+=1}
        }
        for k in 0..<people.count{
            let i=(itineraryOwner+k)%people.count,p=people[i]
            if routes[p.route].crossing{continue}
            if let old=p.itinerary,old.dwell>0 || (old.phase==policy.phase && (!old.path.isEmpty || tick<old.retry)){continue}
            guard let intent=V15CivilianIntent.make(id:p.id,visits:p.visits,phase:policy.phase,rain:rain) else{continue}
            let origin=pose(p)
            let result=V15CivilianRoutePlanner.plan(
                .init(actor:p.id,route:p.route,offset:p.s,origin:SIMD2(origin.x,origin.z),intent:intent,rain:rain),
                routes:routes,occupiedGoals:goals,
                landUse:{ [self] x,z in landUse?.sample(x:x,z:z) },
                density:{ [self] x,z in density(x,z,phase:policy.phase) })
            itineraryExpanded &+= UInt64(result.expanded)
            itineraryDiscovered &+= UInt64(result.discovered)
            people[i].itinerary = .init(phase:policy.phase,path:result.path,dwell:0,retry:tick+50)
            if result.found{plannedTrips &+= 1}
            itineraryOwner=(i+1)%people.count
            return
        }
    }
    func advance(x:Double,z:Double,dt:Double,target:Int,playerRadius:Double=0,hour:Double?=nil,rain:Double=0,parkedObstacles:[V13PedestrianObstacle]=[],reserveCrossing:(V12PedestrianRoute)->Bool={_ in false}) {
        guard x.isFinite,z.isFinite,abs(x)<=1_000_000,abs(z)<=1_000_000,dt.isFinite,dt>0 else{return}
        accumulator+=min(dt,0.1)
        while accumulator>=0.1-1e-10 {
            accumulator=max(0,accumulator-0.1)
            let policy=hour.map{V13PopulationPolicy(hour:$0)}
            let cap=max(0,min(Self.capacity,target))
            let demand=policy.map{$0.target(cap:cap,streetDensity:density(x,z,phase:$0.phase))} ?? cap
            scheduledTarget=demand
            step(x:x,z:z,target:demand,playerRadius:playerRadius.isFinite ? max(0,min(6.5,playerRadius)):0,policy:policy,rain:rain.isFinite ? max(0,min(1,rain)):0,parkedObstacles:Array(parkedObstacles.filter{$0.valid}.prefix(V13PedestrianObstacle.parkedCapacity)),reserveCrossing:reserveCrossing)
        }
    }
    private func step(x:Double,z:Double,target:Int,playerRadius:Double,policy:V13PopulationPolicy?,rain:Double,parkedObstacles:[V13PedestrianObstacle],reserveCrossing:(V12PedestrianRoute)->Bool) {
        tick &+= 1
        retireOutsideObserver(x:x,z:z)
        if let policy{
            // Gradual, off-near-field retirement after demand declines.
            if tick%10==0 && people.count+passengers.count>target,
               let i=people.indices.filter({i in
                   let p=people[i],q=pose(p)
                   return routes[p.route].spawnable && hypot(q.x-x,q.z-z)>130
               }).max(by:{a,b in
                   let p=pose(people[a]),q=pose(people[b])
                   return hypot(p.x-x,p.z-z)<hypot(q.x-x,q.z-z)
               }){
                civilianEvents.end(actor:people[i].id,reason:.streamedOut,tick:tick)
                people.remove(at:i);retired+=1
            }
            planOne(policy,rain:rain)
        }
        // Immutable start positions plus same-tick movement reservations.
        // The rotating order is derived from the checkpointed tick, so
        // competing actors get deterministic priority across save/restore.
        let old=people.map{pose($0)}
        let oldRoutes=people.map(\.route)
        let oldProgress=people.map(\.s)
        var reservations=V15PedestrianTickReservations()
        defer{
            reservationChecks &+= reservations.checks
            reservationConflicts &+= reservations.rejected
        }
        var neighbors:[V12SimulationCell:[Int]]=[:]
        for (i,p) in old.enumerated(){neighbors[Self.neighborCell(p.x,p.z),default:[]].append(i)}
        func occupied(_ px:Double,_ pz:Double,_ id:UInt32)->Bool{
            let c=Self.neighborCell(px,pz)
            for dx in -1...1 {for dz in -1...1 {
                for j in neighbors[.init(x:c.x+Int32(dx),z:c.z+Int32(dz))] ?? [] {
                    let o=old[j]
                    if o.id==id{continue}
                    avoidanceChecks &+= 1
                    if hypot(o.x-px,o.z-pz)<0.65{return true}
                }
            }}
            return false
        }
        // Follow actors on the same authored sidewalk without requesting
        // the whole preferred step when only a fraction of it is clear.
        // Use start-of-tick longitudinal positions (never a previously
        // mutated Person) and stable IDs for coincident legacy checkpoints.
        // Crossing corridors, other tracks, opposing directions and
        // route-end ownership continue through the existing checks.
        func followingLimit(_ i:Int,proposed:Double)->Double{
            let actor=old[i],from=oldProgress[i]
            let c=Self.neighborCell(actor.x,actor.z)
            var result=proposed
            for dx in -1...1{for dz in -1...1{
                for j in neighbors[.init(x:c.x+Int32(dx),z:c.z+Int32(dz))] ?? []{
                    guard j != i,oldRoutes[j]==oldRoutes[i] else{continue}
                    let lead=oldProgress[j]
                    guard lead>from || (lead==from && old[j].id<actor.id) else{continue}
                    avoidanceChecks &+= 1
                    result=min(result,max(from,lead-V15PedestrianTickReservations.separation))
                }
            }}
            return result
        }
        // Compare the bounded segment to immutable neighbor positions.
        // A legacy overlap may improve gradually, but not get any worse.
        func blockingNeighbors(_ movement:V15PedestrianTickReservations.Movement)->[Int]{
            let c=Self.neighborCell(movement.start.x,movement.start.y)
            var blocked:[Int]=[]
            let separation=V15PedestrianTickReservations.separation
            for dx in -1...1{for dz in -1...1{
                for j in neighbors[.init(x:c.x+Int32(dx),z:c.z+Int32(dz))] ?? []{
                    let o=old[j]
                    if o.id==movement.actor{continue}
                    avoidanceChecks &+= 1
                    let position=SIMD2(o.x,o.z)
                    let stationary=V15PedestrianTickReservations.Movement(actor:o.id,start:position,end:position)
                    guard let minimum=V15PedestrianTickReservations.minimumSeparation(movement,stationary) else{
                        blocked.append(j);continue
                    }
                    let before=hypot(movement.start.x-o.x,movement.start.y-o.z)
                    let after=hypot(movement.end.x-o.x,movement.end.y-o.z)
                    if before<separation{
                        if minimum<before-1e-8 || after<=before+1e-8{blocked.append(j)}
                    }else if minimum<separation-1e-8{blocked.append(j)}
                }
            }}
            return blocked
        }
        let playerObstacle=playerRadius>0 ? V13PedestrianObstacle(x:x,z:z,radius:playerRadius):nil
        let first=people.isEmpty ? 0:Int(tick % UInt64(people.count))
        for offset in people.indices {
            let i=(first+offset)%people.count
            var p=people[i]
            let preferred=1.0+Double(p.id%9)*0.08
            let r=routes[p.route],point=old[i]
            if policy != nil,var plan=p.itinerary,plan.path.count==1,plan.path.first==p.route,
               p.s>=r.length*0.5 && !r.crossing {
                if plan.dwell==0 {
                    let purpose=V15CivilianIntent.make(id:p.id,visits:p.visits,phase:plan.phase,rain:0)?.purpose
                    // Stable per-purpose dwell length; existing in-progress
                    // checkpoint dwell values are left unchanged.
                    plan.dwell=min(90,(purpose?.dwellTicks ?? 20)+Int(p.id%11))
                    arrivals &+= 1
                    if let purpose {
                        _ = civilianEvents.begin(.init(
                            id:.init(actor:p.id,visits:p.visits,route:p.route,phase:plan.phase),
                            purpose:purpose,position:SIMD2(point.x,point.z),
                            remainingTicks:plan.dwell),tick:tick)
                    }
                }
                plan.dwell-=1
                if plan.dwell==0{
                    civilianEvents.end(actor:p.id,reason:.completed,tick:tick)
                    plan.path=[];plan.retry=tick
                }
                p.itinerary=plan;p.speed=0;p.deferred=0;people[i]=p;continue
            }
            // Near actors retain 10 Hz. Outside 128 m, stagger alternate
            // ticks by ID; never accumulate more than one deferred quantum.
            let far = !r.crossing && hypot(point.x-x,point.z-z)>128
            if far && (tick &+ UInt64(p.id))%2 != 0 {
                p.deferred=0.1;people[i]=p;continue
            }
            let elapsed=far ? 0.1+p.deferred:0.1
            p.deferred=0
            if far {farUpdates &+= 1}else{nearUpdates &+= 1}
            let finalGoal=policy != nil && p.itinerary?.path == [p.route] && !r.crossing
            let limit=finalGoal ? max(p.s,r.length*0.5):r.length
            let desired=min(limit,p.s+preferred*elapsed)
            let proposed=r.spawnable && !r.crossing ? followingLimit(i,proposed:desired):desired
            if proposed<desired-1e-8{
                followingLimited &+= 1
                if proposed<=p.s+1e-8{followingHeld &+= 1}
            }
            let f=proposed/r.length,px=r.ax+(r.bx-r.ax)*f,pz=r.az+(r.bz-r.az)*f
            let approachingPlayer=playerObstacle?.approaches(px,pz,fromX:point.x,fromZ:point.z) ?? false
            let approachingParked=parkedObstacles.contains{$0.approaches(px,pz,fromX:point.x,fromZ:point.z)}
            let start=SIMD2(point.x,point.z)
            let motion=V15PedestrianTickReservations.Movement(actor:p.id,start:start,end:SIMD2(px,pz))
            let blocked=blockingNeighbors(motion)
            if approachingPlayer || approachingParked || !blocked.isEmpty ||
                !reservations.reserve(motion) {
                p.speed=0
                // Fixed sidewalk tracks can deadlock head-on or at an
                // exact shared corner. Only the higher stable ID may yield,
                // on an explicitly linked exact reverse; crossing ownership
                // and same-direction following are never reversed.
                if !approachingPlayer,!approachingParked,r.spawnable,!r.crossing,
                   let reverse=r.links.first(where:{index in
                       let n=routes[index]
                       return n.spawnable && !n.crossing &&
                           n.ax==r.bx && n.az==r.bz && n.bx==r.ax && n.bz==r.az
                   }){
                    let headOn=blocked.contains{j in
                        guard oldRoutes[j]==reverse,old[j].id<p.id else{return false}
                        let dx=old[j].x-point.x,dz=old[j].z-point.z
                        return dx*(r.bx-r.ax)+dz*(r.bz-r.az)>0
                    }
                    let corner = !headOn && r.length-p.s<=1.25 && blocked.contains{j in
                        guard old[j].id<p.id,oldRoutes[j] != p.route,oldRoutes[j] != reverse else{return false}
                        let incoming=routes[oldRoutes[j]]
                        guard incoming.spawnable,!incoming.crossing,
                              incoming.bx==r.bx,incoming.bz==r.bz,
                              hypot(old[j].x-incoming.bx,old[j].z-incoming.bz)<=1.25 else{return false}
                        // A real shared corner, not a queue on coincident
                        // or parallel same-direction route geometry.
                        let alignment=((r.bx-r.ax)*(incoming.bx-incoming.ax) +
                            (r.bz-r.az)*(incoming.bz-incoming.az))/(r.length*incoming.length)
                        return alignment<0.85
                    }
                    if headOn || corner{
                        var retreat=p
                        retreat.route=reverse
                        let n=routes[reverse],offset=max(0,min(n.length,n.length-p.s))
                        retreat.s=min(n.length,offset+preferred*elapsed)
                        let moved=retreat.s-offset
                        let q=pose(retreat)
                        let retreatMotion=V15PedestrianTickReservations.Movement(
                            actor:p.id,start:start,end:SIMD2(q.x,q.z))
                        let playerBlocked=playerObstacle?.approaches(q.x,q.z,fromX:point.x,fromZ:point.z) ?? false
                        let parkedBlocked=parkedObstacles.contains{
                            $0.approaches(q.x,q.z,fromX:point.x,fromZ:point.z)
                        }
                        if moved>1e-8,!playerBlocked,!parkedBlocked,
                           blockingNeighbors(retreatMotion).isEmpty,reservations.reserve(retreatMotion){
                            retreat.speed=moved/elapsed;retreat.distance+=moved
                            retreat.visits &+= 1;retreat.itinerary=nil
                            p=retreat;transitions+=1
                            if headOn{headOnYields &+= 1}else{junctionYields &+= 1}
                        }
                    }
                }
            } else {
                let moved=proposed-p.s;p.s=proposed;p.speed=moved/elapsed;p.distance+=moved
                if p.s>=r.length-1e-8 {
                    // Stable local intent: vary the preferred travel direction
                    // per actor and visit group, without a per-frame random source.
                    let phase=Double((UInt64(p.id)*37+UInt64(p.visits/8)*53)%360)*Double.pi/180
                    let offset=Int((UInt64(p.id)+UInt64(p.visits))%UInt64(r.links.count))
                    var next=r.links[offset],best = -Double.infinity
                    for j in 0..<r.links.count {
                        let id=r.links[(offset+j)%r.links.count],n=routes[id]
                        let ux=(n.bx-n.ax)/n.length,uz=(n.bz-n.az)/n.length
                        let back=ux*(r.bx-r.ax)/r.length+uz*(r.bz-r.az)/r.length
                        let score=ux*cos(phase)+uz*sin(phase)-(back < -0.8 ? 1.5:0)
                        if score>best {best=score;next=id}
                    }
                    if policy != nil,let plan=p.itinerary,plan.path.count>1,plan.path.first==p.route,
                       r.links.contains(plan.path[1]){next=plan.path[1]}
                    let n=routes[next]
                    let transfer=V15PedestrianTickReservations.Movement(
                        actor:p.id,start:start,end:SIMD2(n.ax,n.az))
                    let transferPlayerBlocked=playerObstacle?.approaches(n.ax,n.az,fromX:px,fromZ:pz) ?? false
                    let blockedTransfer=occupied(n.ax,n.az,p.id) ||
                        !blockingNeighbors(transfer).isEmpty ||
                        !reservations.permits(transfer)
                    if blockedTransfer || transferPlayerBlocked || parkedObstacles.contains(where:{$0.approaches(n.ax,n.az,fromX:px,fromZ:pz)}){p.speed=0}
                    else if n.crossing {
                        // No opposing pedestrians on the same directed track pair.
                        let opposing=people.contains{q in
                            guard q.id != p.id else{return false}
                            let o=routes[q.route]
                            return o.crossing && hypot(n.ax-o.bx,n.az-o.bz)<0.05 &&
                                hypot(n.bx-o.ax,n.bz-o.az)<0.05
                        }
                        if opposing || occupied(n.bx,n.bz,p.id) || !reserveCrossing(n) {
                            p.speed=0;crossingWaits &+= 1
                        }else if reservations.reserve(transfer){
                            p.route=next;p.s=0;p.visits &+= 1;transitions+=1;crossingEntries &+= 1
                        }else{p.speed=0;crossingWaits &+= 1}
                    }else if reservations.reserve(transfer){
                        p.route=next;p.s=0;p.visits &+= 1;transitions+=1
                    }else{p.speed=0}
                }
            }
            if p.route != people[i].route,var plan=p.itinerary {
                if plan.path.count>1 && plan.path[1]==p.route{plan.path.removeFirst()}
                else{plan.path=[];plan.dwell=0;plan.retry=tick}
                p.itinerary=plan
            }
            people[i]=p
        }
        defer{poseCache=people.map{pose($0)}}
        guard people.count+passengers.count<target else{return}
        let c=Self.cell(x,z)
        if candidateCell != c {
            candidates=candidateRoutes(c)
            candidateCell=c;candidateRebuilds &+= 1
            cursor=0
        }
        guard !candidates.isEmpty else{return}
        let start=cursor%candidates.count
        var added=0,scanned=0
        for j in 0..<min(candidates.count,Self.admissionScanLimit) where added<2 && people.count+passengers.count<target {
            scanned+=1;candidateChecks &+= 1
            let id=candidates[(start+j)%candidates.count],r=routes[id]
            let t=max(0,min(1,((x-r.ax)*(r.bx-r.ax)+(z-r.az)*(r.bz-r.az))/(r.length*r.length)))
            let s=max(0.05,min(r.length-0.05,t*r.length+55))
            guard r.length>0.2 else{continue}
            let p=Person(id:nextID,route:id,s:s,speed:0,distance:0),q=pose(p)
            let d=hypot(q.x-x,q.z-z)
            guard d>=35,d<=130,!parkedObstacles.contains(where:{$0.contains(q.x,q.z)}),!people.contains(where:{let o=pose($0);return hypot(o.x-q.x,o.z-q.z)<1.4}) else{continue}
            if let policy,let sample=landUse?.sample(x:q.x,z:q.z){
                // Deterministic spatial thinning; no repeated random state.
                let hash=(UInt64(nextID)*2654435761+UInt64(id)*2246822519+tick)%1000
                if Double(hash)/1000 >= sample.activity(phase:policy.phase){continue}
            }
            people.append(p);spawned+=1;added+=1;nextID &+= 1
        }
        cursor=(start+max(1,scanned))%candidates.count
    }
}

 // MARK: - V15 bounded civilian itinerary authority

/// Game-world activity profiles. These are fictional behavioral archetypes,
/// not demographic classifications or real city population statistics.
enum V15CivilianPurpose: Int, CaseIterable, Codable {
    case commute
    case errands
    case recreation
    case neighborhood
    case returnHome
    case eveningWalk

    var desiredDistance: Double {
        switch self {
        case .commute: return 108
        case .errands: return 56
        case .recreation: return 82
        case .neighborhood: return 42
        case .returnHome: return 70
        case .eveningWalk: return 38
        }
    }

    var crossingCost: Double {
        switch self {
        case .commute: return 5
        case .errands: return 10
        case .recreation: return 18
        case .neighborhood: return 20
        case .returnHome: return 9
        case .eveningWalk: return 22
        }
    }

    var dwellTicks: Int {
        switch self {
        case .commute: return 20
        case .errands: return 35
        case .recreation: return 55
        case .neighborhood: return 40
        case .returnHome: return 45
        case .eveningWalk: return 65
        }
    }

    func landAffinity(_ sample: V13PopulationLandUse.Sample?) -> Double {
        guard let sample else { return 0.5 }
        let weights: [Double]
        switch self {
        case .commute: weights = [0.3, 1.0, 0.45, 0.1]
        case .errands: weights = [0.5, 0.55, 0.8, 0.1]
        case .recreation: weights = [1.0, 0.15, 0.5, 0.1]
        case .neighborhood: weights = [0.6, 0.15, 1.0, 0.1]
        case .returnHome: weights = [0.35, 0.2, 1.0, 0.1]
        case .eveningWalk: weights = [0.85, 0.1, 0.8, 0.1]
        }
        let channels = [sample.park, sample.industry, sample.suburb, sample.marsh]
        guard channels.allSatisfy({ $0.isFinite && (0...1).contains($0) }) else { return 0.5 }
        let total = channels.reduce(0, +)
        let weighted = zip(channels, weights).reduce(0.0) { $0 + $1.0 * $1.1 }
        return (max(0, 1-total)*0.5 + weighted)/max(1, total)
    }
}

struct V15CivilianIntent: Equatable {
    let purpose: V15CivilianPurpose
    let heading: Double
    let desiredDistance: Double
    let crossingPenalty: Double
    let maxWalkingDistance: Double
    let phase: Int

    /// Hash only stable, checkpointed identity. No system RNG, wall clock,
    /// process hash seed, or dictionary order influences a saved itinerary.
    static func hash(_ id: UInt32, _ visits: UInt32, _ phase: Int) -> UInt64 {
        var x = UInt64(id) &* 0x9e3779b97f4a7c15
        x ^= UInt64(visits) &* 0xbf58476d1ce4e5b9
        x ^= UInt64(clamping:phase) &* 0x94d049bb133111eb
        x ^= x >> 30
        x = x &* 0xbf58476d1ce4e5b9
        x ^= x >> 27
        x = x &* 0x94d049bb133111eb
        return x ^ (x >> 31)
    }

    static func make(id: UInt32, visits: UInt32, phase: Int, rain: Double) -> Self? {
        guard id > 0, (0...3).contains(phase), rain.isFinite, (0...1).contains(rain) else { return nil }
        let seed = hash(id, visits/4, phase)
        let bucket = Int(hash(id, 0, phase) % 100)
        let purpose: V15CivilianPurpose
        switch phase {
        case 0:
            purpose = bucket < 65 ? .commute : bucket < 85 ? .errands : .neighborhood
        case 1:
            purpose = bucket < 45 ? .errands : bucket < 80 ? .recreation : .neighborhood
        case 2:
            purpose = bucket < 55 ? .returnHome : bucket < 80 ? .recreation : .errands
        default:
            purpose = bucket < 65 ? .returnHome : bucket < 85 ? .neighborhood : .eveningWalk
        }
        let variation = 0.85 + Double((seed >> 8) % 31)/100
        let desired = max(20, purpose.desiredDistance * variation * (1-0.25*rain))
        return .init(purpose: purpose,
                     heading: Double((seed >> 20)%360)*Double.pi/180,
                     desiredDistance: desired,
                     crossingPenalty: purpose.crossingCost * (1+rain),
                     maxWalkingDistance: 260 - 70*rain,
                     phase: phase)
    }

    var valid: Bool {
        (0...3).contains(phase) && heading.isFinite &&
        desiredDistance.isFinite && (20...160).contains(desiredDistance) &&
        crossingPenalty.isFinite && (0...60).contains(crossingPenalty) &&
        maxWalkingDistance.isFinite && (120...300).contains(maxWalkingDistance)
    }
}

/// Planner uses only admitted directed sidewalk links. It chooses a goal;
/// the existing movement owner still controls separation, crossing leases,
/// and actual movement. A route is never a grant to cross a street.
enum V15CivilianRoutePlanner {
    static let expansionLimit = 128
    static let discoveryLimit = 256
    static let pathLimit = 64

    struct Query {
        let actor: UInt32
        let route: Int
        let offset: Double
        let origin: SIMD2<Double>
        let intent: V15CivilianIntent
        let rain: Double

        var valid: Bool {
            actor > 0 && route >= 0 && offset.isFinite && offset >= 0 &&
            origin.x.isFinite && origin.y.isFinite && abs(origin.x) <= 1e6 &&
            abs(origin.y) <= 1e6 && intent.valid && rain.isFinite &&
            (0...1).contains(rain)
        }
    }

    struct Result: Equatable {
        let path: [Int]
        let goal: Int?
        let walkMeters: Double
        let crossings: Int
        let score: Double?
        let expanded: Int
        let discovered: Int

        var found: Bool { goal != nil && path.count > 1 }
        var valid: Bool {
            expanded >= 0 && expanded <= expansionLimit &&
            discovered >= expanded && discovered <= discoveryLimit &&
            path.count <= pathLimit && Set(path).count == path.count &&
            crossings >= 0 && walkMeters.isFinite && walkMeters >= 0 &&
            score.map { $0.isFinite } != false &&
            (goal == nil ? path.isEmpty : path.last == goal)
        }
    }

    private struct Record {
        let id: Int
        let parent: Int?
        let distance: Double
        let cost: Double
        let crossings: Int
        let depth: Int
    }

    private struct Choice {
        let id: Int
        let score: Double
        let distance: Double
        let crossings: Int
    }

    private static func better(_ a: Record, than b: Record) -> Bool {
        if a.cost != b.cost { return a.cost < b.cost }
        if a.distance != b.distance { return a.distance < b.distance }
        if a.crossings != b.crossings { return a.crossings < b.crossings }
        if a.depth != b.depth { return a.depth < b.depth }
        if a.id != b.id { return a.id < b.id }
        return (a.parent ?? -1) < (b.parent ?? -1)
    }

    private static func betterGoal(_ a: Choice, than b: Choice) -> Bool {
        if a.score != b.score { return a.score > b.score }
        if a.crossings != b.crossings { return a.crossings < b.crossings }
        if a.distance != b.distance { return a.distance < b.distance }
        return a.id < b.id
    }

    private static func usable(_ r: V12PedestrianRoute) -> Bool {
        [r.ax, r.az, r.bx, r.bz, r.length].allSatisfy { $0.isFinite } &&
        r.length > 0 && r.length <= 10_000 && r.links.count <= 507 &&
        abs(r.ax) <= 1e6 && abs(r.az) <= 1e6 &&
        abs(r.bx) <= 1e6 && abs(r.bz) <= 1e6
    }

    static func plan(
        _ q: Query,
        routes: [V12PedestrianRoute],
        occupiedGoals: [Int:Int],
        landUse: (Double, Double) -> V13PopulationLandUse.Sample?,
        density: (Double, Double) -> Double
    ) -> Result {
        let empty = Result(path: [], goal: nil, walkMeters: 0, crossings: 0,
                           score: nil, expanded: 0, discovered: 0)
        guard q.valid, routes.indices.contains(q.route), usable(routes[q.route]),
              !routes[q.route].crossing, q.offset <= routes[q.route].length else { return empty }

        // Every edge has positive cost. Settle lowest total cost first;
        // the bounded frontier avoids a global city graph traversal.
        let initial = Record(id: q.route, parent: nil, distance: 0,
                             cost: 0, crossings: 0, depth: 1)
        var best: [Int:Record] = [q.route:initial]
        var frontier: [Int:Record] = [q.route:initial]
        var settled = Set<Int>()
        var choice: Choice?
        let headingX = cos(q.intent.heading)
        let headingZ = sin(q.intent.heading)

        while settled.count < expansionLimit,
              let current = frontier.values.min(by: { better($0, than: $1) }) {
            frontier.removeValue(forKey:current.id)
            guard settled.insert(current.id).inserted else { continue }
            let r = routes[current.id]
            let midpointX = (r.ax+r.bx)*0.5
            let midpointZ = (r.az+r.bz)*0.5
            let dx = midpointX-q.origin.x
            let dz = midpointZ-q.origin.y
            let direct = hypot(dx,dz)
            // Record distance to entry of this segment, then its midpoint.
            let walk = current.distance+r.length*0.5
            if current.id != q.route, r.spawnable, !r.crossing,
               direct >= 18, direct <= 160, walk <= q.intent.maxWalkingDistance {
                let demand = density(midpointX,midpointZ)
                let affinity = q.intent.purpose.landAffinity(landUse(midpointX,midpointZ))
                let safeDemand = demand.isFinite ? min(1,max(0,demand)) : 0.5
                let occupancy = min(12,max(0,occupiedGoals[current.id] ?? 0))
                let heading = (dx*headingX+dz*headingZ)/direct
                let distanceLoss = abs(walk-q.intent.desiredDistance)/120
                let detour = max(0,walk-direct)/160
                let crossingLoss = Double(current.crossings)*q.intent.crossingPenalty/120
                let score = heading*0.28 + affinity*0.65 + safeDemand*0.24
                    - distanceLoss - detour - crossingLoss - Double(occupancy)*0.18
                let candidate = Choice(id:current.id,score:score,distance:walk,crossings:current.crossings)
                if choice.map({ betterGoal(candidate, than:$0) }) ?? true { choice=candidate }
            }
            guard current.depth < pathLimit else { continue }
            let travel = current.id == q.route ? r.length-q.offset : r.length
            let nextDistance = current.distance+travel
            guard nextDistance <= q.intent.maxWalkingDistance else { continue }
            // Sorted links and total comparison make equal-cost results stable.
            for next in Set(r.links).sorted() {
                guard routes.indices.contains(next), !settled.contains(next),
                      usable(routes[next]) else { continue }
                let n = routes[next]
                guard hypot(r.bx-n.ax,r.bz-n.az) <= 0.05 else { continue }
                let crossing = n.crossing ? 1 : 0
                let cost = current.cost+max(0.001,travel)+Double(crossing)*q.intent.crossingPenalty
                let record = Record(id:next,parent:current.id,distance:nextDistance,
                                    cost:cost,crossings:current.crossings+crossing,depth:current.depth+1)
                if let previous=best[next] {
                    guard better(record,than:previous) else { continue }
                } else if best.count >= discoveryLimit { continue }
                best[next]=record
                frontier[next]=record
            }
        }

        guard let choice else {
            return .init(path:[],goal:nil,walkMeters:0,crossings:0,score:nil,
                         expanded:settled.count,discovered:best.count)
        }
        var chain=[Int]()
        var seen=Set<Int>()
        var cursor:Int?=choice.id
        while let id=cursor,chain.count<pathLimit,seen.insert(id).inserted {
            chain.append(id)
            cursor=best[id]?.parent
        }
        guard chain.last==q.route, cursor==nil else {
            return .init(path:[],goal:nil,walkMeters:0,crossings:0,score:nil,
                         expanded:settled.count,discovered:best.count)
        }
        return .init(path:Array(chain.reversed()),goal:choice.id,
                     walkMeters:choice.distance,crossings:choice.crossings,score:choice.score,
                     expanded:settled.count,discovered:best.count)
    }
}

/// Copy-only local activity records. No additional actors, collision
/// objects, or independent simulation clock. Active records are rebuilt
/// from the exact saved itinerary and expire with its committed dwell.
struct V15CivilianActivity: Equatable, Identifiable {
    struct ID: Hashable {
        let actor: UInt32
        let visits: UInt32
        let route: Int
        let phase: Int
    }

    let id: ID
    let purpose: V15CivilianPurpose
    let position: SIMD2<Double>
    let remainingTicks: Int

    var valid: Bool {
        id.actor > 0 && id.route >= 0 && (0...3).contains(id.phase) &&
        position.x.isFinite && position.y.isFinite &&
        abs(position.x)<=1e6 && abs(position.y)<=1e6 &&
        (1...90).contains(remainingTicks)
    }

    static func snapshot(_ state: V12PedestrianCheckpoint,
                         routes: [V12PedestrianRoute]) -> [Self] {
        guard state.valid else { return [] }
        return state.people.compactMap { p -> Self? in
            guard let itinerary=p.itinerary, itinerary.dwell>0,
                  itinerary.path==[p.route],routes.indices.contains(p.route),
                  let intent=V15CivilianIntent.make(id:p.id,visits:p.visits,
                                                   phase:itinerary.phase,rain:0) else { return nil }
            let r=routes[p.route]
            guard r.spawnable,!r.crossing,r.length>0,
                  p.s>=r.length*0.5-1e-8,p.s<=r.length+1e-8 else { return nil }
            let f=p.s/r.length
            let result=Self(id:.init(actor:p.id,visits:p.visits,route:p.route,phase:itinerary.phase),
                            purpose:intent.purpose,
                            position:SIMD2(r.ax+(r.bx-r.ax)*f,r.az+(r.bz-r.az)*f),
                            remainingTicks:itinerary.dwell)
            return result.valid ? result:nil
        }.sorted { $0.id.actor < $1.id.actor }
    }
}


/// Bounded lifecycle receipts for actual civilian dwell events. A restore
/// rebuilds active IDs without replaying historical start/arrival effects.
/// Ending an event requires an explicit simulation-owner transition.
struct V15CivilianEventJournal {
    enum Reason: String, Equatable, Hashable {
        case began
        case completed
        case streamedOut
        case boarded
    }
    struct Receipt: Equatable {
        let id: V15CivilianActivity.ID
        let purpose: V15CivilianPurpose
        let reason: Reason
        let tick: UInt64
        let sequence: UInt64
    }
    struct Totals: Equatable {
        var began: UInt64=0
        var completed: UInt64=0
        var streamedOut: UInt64=0
        var boarded: UInt64=0
    }
    static let historyLimit=64
    private(set) var active=[V15CivilianActivity.ID:V15CivilianPurpose]()
    private(set) var recent=[Receipt]()
    private(set) var totals=Totals()
    private(set) var sequence:UInt64=0
    private(set) var lastTick:UInt64=0

    private mutating func append(_ id:V15CivilianActivity.ID,_ purpose:V15CivilianPurpose,
                                 reason:Reason,tick:UInt64) {
        sequence+=1
        lastTick=tick
        switch reason {
        case .began: totals.began+=1
        case .completed: totals.completed+=1
        case .streamedOut: totals.streamedOut+=1
        case .boarded: totals.boarded+=1
        }
        recent.append(.init(id:id,purpose:purpose,reason:reason,tick:tick,sequence:sequence))
        if recent.count>Self.historyLimit {recent.removeFirst(recent.count-Self.historyLimit)}
    }

    @discardableResult
    mutating func restore(_ activities:[V15CivilianActivity],tick:UInt64)->Bool {
        guard activities.count<=V12PedestrianSimulation.capacity,
              activities.allSatisfy(\.valid),
              Set(activities.map(\.id)).count==activities.count,
              Set(activities.map{$0.id.actor}).count==activities.count else {return false}
        active=Dictionary(uniqueKeysWithValues:activities.map{($0.id,$0.purpose)})
        recent=[]
        totals=Totals()
        sequence=0
        lastTick=tick
        return true
    }

    @discardableResult
    mutating func begin(_ activity:V15CivilianActivity,tick:UInt64)->Bool {
        guard activity.valid,tick>=lastTick,sequence<UInt64.max,
              active.count<V12PedestrianSimulation.capacity,
              !active.keys.contains(where:{$0.actor==activity.id.actor}) else {return false}
        active[activity.id]=activity.purpose
        append(activity.id,activity.purpose,reason:.began,tick:tick)
        return true
    }

    @discardableResult
    mutating func end(actor:UInt32,reason:Reason,tick:UInt64)->Bool {
        guard reason != .began,tick>=lastTick,sequence<UInt64.max,
              let id=active.keys.first(where:{$0.actor==actor}),
              let purpose=active.removeValue(forKey:id) else {return false}
        append(id,purpose,reason:reason,tick:tick)
        return true
    }

    func consistent(with activities:[V15CivilianActivity])->Bool {
        guard activities.count==active.count,
              Set(activities.map(\.id)).count==activities.count else {return false}
        return activities.allSatisfy{active[$0.id]==$0.purpose}
    }
}


// MARK: - Main-world local civilian destination observation

/// A destination is a midpoint of an existing admitted sidewalk segment.
/// It is never a generated real address, new spawn or player reward.
struct V15CivilianDestination:Equatable,Identifiable {
    let route:Int
    let position:SIMD2<Double>
    let approaching:Int
    let dwelling:Int
    let purposes:[Int:Int]

    var id:Int{route}
    var population:Int{approaching+dwelling}
    var valid:Bool{
        (0..<500_000).contains(route) &&
        position.x.isFinite && position.y.isFinite &&
        abs(position.x)<=1e6 && abs(position.y)<=1e6 &&
        (0...96).contains(approaching) && (0...96).contains(dwelling) &&
        (1...96).contains(population) &&
        purposes.keys.allSatisfy{V15CivilianPurpose(rawValue:$0) != nil} &&
        purposes.values.allSatisfy{(1...96).contains($0)} &&
        purposes.values.reduce(0,+)==population
    }

    var dominant:V15CivilianPurpose?{
        let ordered=purposes.sorted{
            if $0.value != $1.value{return $0.value>$1.value}
            return $0.key<$1.key
        }
        return ordered.first.flatMap{V15CivilianPurpose(rawValue:$0.key)}
    }
}

/// Pure aggregation; individual actor identity stays inside the simulation.
/// A UI row describes a local sidewalk area, not tracking an individual NPC.
enum V15CivilianDestinationIndex {
    struct Accumulator{
        var approaching=0
        var dwelling=0
        var purposes=[Int:Int]()

        mutating func add(purpose:V15CivilianPurpose,dwell:Bool){
            if dwell{dwelling+=1}else{approaching+=1}
            purposes[purpose.rawValue,default:0]+=1
        }
    }

    static func snapshot(state:V12PedestrianCheckpoint,
                         routes:[V12PedestrianRoute])->[V15CivilianDestination]{
        guard state.valid else{return []}
        var groups=[Int:Accumulator]()
        for person in state.people{
            guard let plan=person.itinerary,
                  !plan.path.isEmpty,plan.path.first==person.route,
                  plan.path.allSatisfy({routes.indices.contains($0)}),
                  zip(plan.path,plan.path.dropFirst()).allSatisfy({routes[$0.0].links.contains($0.1)}),
                  let goal=plan.path.last,let purpose=V15CivilianIntent.make(
                    id:person.id,visits:person.visits,phase:plan.phase,rain:0)?.purpose else{continue}
            let source=routes[goal]
            guard source.spawnable,!source.crossing,source.length.isFinite,source.length>0 else{continue}
            let dwelling=plan.dwell>0
            if dwelling{
                guard plan.path.count==1,person.s>=source.length*0.5-1e-8,
                      person.s<=source.length+1e-8 else{continue}
            }
            groups[goal,default:.init()].add(purpose:purpose,dwell:dwelling)
        }
        return groups.keys.sorted().compactMap{route in
            guard let row=groups[route] else{return nil}
            let r=routes[route]
            let result=V15CivilianDestination(route:route,
                position:SIMD2((r.ax+r.bx)*0.5,(r.az+r.bz)*0.5),
                approaching:row.approaching,dwelling:row.dwelling,purposes:row.purposes)
            return result.valid ? result:nil
        }
    }
}

struct V15CivilianAreaCell:Hashable{
    let x:Int32
    let z:Int32

    init?(_ position:SIMD2<Double>){
        guard position.x.isFinite,position.y.isFinite,
              abs(position.x)<=1e6,abs(position.y)<=1e6 else{return nil}
        x=Int32(floor(position.x/64))
        z=Int32(floor(position.y/64))
    }

    init(x:Int32,z:Int32){
        self.x=x
        self.z=z
    }
}

/// Value-only copy from the simulation owner. The renderer must qualify
/// actual resident cells before the UI may navigate to a destination.
struct V15CivilianLocalSnapshot:Equatable{
    let tick:UInt64
    let destinations:[V15CivilianDestination]
    let events:V15CivilianEventJournal.Totals
    let scheduled:Int
    let population:Int
    let onboard:Int
    let plannedTrips:UInt64
    let arrived:UInt64
    var eventFeed:[V15CivilianEventGroup]=[]

    var valid:Bool{
        (0...96).contains(population) && (0...population).contains(onboard) &&
        (0...population-onboard).contains(scheduled) &&
        destinations.count<=96 && destinations.allSatisfy(\.valid) &&
        Set(destinations.map(\.route)).count==destinations.count &&
        destinations.reduce(0){$0+$1.population}<=scheduled &&
        eventFeed.count<=64 && eventFeed.allSatisfy{$0.valid && $0.tick<=tick} &&
        Set(eventFeed.map(\.id)).count==eventFeed.count &&
        events.completed<=(events.began>UInt64.max-96 ? UInt64.max:events.began+96) &&
        events.streamedOut<=(events.began>UInt64.max-96 ? UInt64.max:events.began+96) &&
        events.boarded<=(events.began>UInt64.max-96 ? UInt64.max:events.began+96)
    }

    /// Filter strictly by the same matched render/collision cell receipt.
    func qualified(observer:SIMD2<Double>,ready:Set<V15CivilianAreaCell>)->[V15CivilianDestination]{
        guard valid,V15CivilianAreaCell(observer) != nil else{return []}
        return destinations.filter{ row in
            guard let cell=V15CivilianAreaCell(row.position),ready.contains(cell) else{return false}
            return hypot(row.position.x-observer.x,row.position.y-observer.y)<=175
        }
    }
}

/// A short-lived GPU-qualified snapshot, not a second simulation owner.
/// Observations are consumed in monotonically increasing presentation order.
struct V15CivilianAreaObservation:Equatable{
    let epoch:UInt64
    let frame:UInt64
    let observedAt:Double
    let observer:SIMD2<Double>
    let worldHour:Double
    let snapshot:V15CivilianLocalSnapshot
    let visible:[V15CivilianDestination]
    var feed:V15CivilianEventFeed?=nil

    var valid:Bool{
        epoch>0 && frame>0 && observedAt.isFinite && observedAt>=0 &&
        V15CivilianAreaCell(observer) != nil &&
        worldHour.isFinite && (0...24).contains(worldHour) &&
        snapshot.valid && (feed.map{$0.valid && $0.tick==snapshot.tick &&
            $0.groups.allSatisfy{snapshot.eventFeed.contains($0) &&
                hypot($0.position.x-observer.x,$0.position.y-observer.y)<=175}} ?? true) &&
        visible.count<=snapshot.destinations.count &&
        Set(visible.map(\.route)).count==visible.count &&
        visible.allSatisfy{row in
            snapshot.destinations.contains(row) &&
            hypot(row.position.x-observer.x,row.position.y-observer.y)<=175
        }
    }

    func fresh(now:Double,scope:UInt64,maximumAge:Double=2.5)->Bool{
        valid && scope==epoch && now.isFinite && maximumAge.isFinite &&
        maximumAge>0 && maximumAge<=5 && now>=observedAt &&
        now-observedAt<=maximumAge
    }

    enum Sort:String,CaseIterable,Hashable{
        case nearest
        case active
        case approaching
    }

    struct Row:Equatable,Identifiable{
        let destination:V15CivilianDestination
        let distance:Double
        var id:Int{destination.route}
    }

    func rows(observer:SIMD2<Double>,sort:Sort,limit:Int=12)->[Row]{
        guard valid,V15CivilianAreaCell(observer) != nil,(1...16).contains(limit) else{return []}
        let result=visible.compactMap{destination->Row? in
            let distance=hypot(destination.position.x-observer.x,destination.position.y-observer.y)
            guard distance<=175 else{return nil}
            return .init(destination:destination,distance:distance)
        }.sorted{lhs,rhs in
            switch sort{
            case .nearest:break
            case .active:
                if lhs.destination.dwelling != rhs.destination.dwelling{
                    return lhs.destination.dwelling>rhs.destination.dwelling
                }
            case .approaching:
                if lhs.destination.approaching != rhs.destination.approaching{
                    return lhs.destination.approaching>rhs.destination.approaching
                }
            }
            if lhs.distance != rhs.distance{return lhs.distance<rhs.distance}
            return lhs.id<rhs.id
        }
        return Array(result.prefix(limit))
    }

    var purposes:[Int:Int]{
        var result=[Int:Int]()
        for row in visible{
            for (key,value) in row.purposes{result[key,default:0]+=value}
        }
        return result
    }
}

struct V15CivilianAreaMailbox{
    private(set) var observation:V15CivilianAreaObservation?
    private var epoch:UInt64=0
    private var frame:UInt64=0

    @discardableResult
    mutating func accept(_ next:V15CivilianAreaObservation)->Bool{
        guard next.valid,next.epoch>epoch || (next.epoch==epoch && next.frame>frame) else{return false}
        epoch=next.epoch
        frame=next.frame
        observation=next
        return true
    }

    /// Consume an unqualified presentation too: an older asynchronous
    /// completion must not resurrect a now-invalid observation.
    @discardableResult
    mutating func invalidate(epoch nextEpoch:UInt64,frame nextFrame:UInt64)->Bool{
        guard nextEpoch>0,nextFrame>0,
              nextEpoch>epoch || (nextEpoch==epoch && nextFrame>frame) else{return false}
        epoch=nextEpoch
        frame=nextFrame
        observation=nil
        return true
    }

    func current(now:Double,scope:UInt64)->V15CivilianAreaObservation?{
        guard let observation,observation.fresh(now:now,scope:scope) else{return nil}
        return observation
    }

    /// Navigation is to the static observed sidewalk midpoint only. Recheck
    /// scope, exact frame, row identity, distance and observed position.
    func destination(route:Int,observed:V15CivilianAreaObservation,player:SIMD2<Double>,
                     now:Double,scope:UInt64)->SIMD2<Double>?{
        guard let current=current(now:now,scope:scope),
              observed.fresh(now:now,scope:scope) else{return nil}
        return current.revalidate(route:route,against:observed,player:player)
    }
}


/// Aggregate receipts by location and committed tick. Actor identifiers
/// are deliberately not exposed to the presentation or navigation layer.
struct V15CivilianEventGroup:Equatable,Identifiable{
    struct ID:Hashable{
        let route:Int
        let tick:UInt64
        let purpose:V15CivilianPurpose
        let reason:V15CivilianEventJournal.Reason
    }

    let id:ID
    let position:SIMD2<Double>
    let count:Int
    let lastSequence:UInt64

    var tick:UInt64{id.tick}
    var valid:Bool{
        (0..<500_000).contains(id.route) &&
        V15CivilianAreaCell(position) != nil &&
        (1...96).contains(count) &&
        lastSequence>0
    }

    static func snapshot(receipts:[V15CivilianEventJournal.Receipt],
                         routes:[V12PedestrianRoute])->[Self]{
        guard receipts.count<=64 else{return []}
        var grouped=[ID:(count:Int,sequence:UInt64)]()
        var previous:UInt64=0
        for receipt in receipts{
            guard receipt.sequence>previous else{return []}
            previous=receipt.sequence
            let route=receipt.id.route
            guard routes.indices.contains(route),routes[route].spawnable,!routes[route].crossing else{continue}
            let key=ID(route:route,tick:receipt.tick,purpose:receipt.purpose,reason:receipt.reason)
            let old=grouped[key] ?? (0,0)
            grouped[key]=(old.count+1,receipt.sequence)
        }
        return grouped.compactMap{key,value -> Self? in
            let route=routes[key.route]
            let group=Self(id:key,position:SIMD2((route.ax+route.bx)*0.5,(route.az+route.bz)*0.5),
                           count:value.count,lastSequence:value.sequence)
            return group.valid ? group:nil
        }.sorted{$0.lastSequence>$1.lastSequence}
    }
}

/// The local feed has its own short-lived presentation fence. Historical
/// simulation receipts may be inspected but never reused as an action.
struct V15CivilianEventFeed:Equatable{
    let groups:[V15CivilianEventGroup]
    let tick:UInt64

    static let maximumAgeTicks:UInt64=300
    static let maximumRows=12

    init(snapshot:V15CivilianLocalSnapshot,observer:SIMD2<Double>,
         ready:Set<V15CivilianAreaCell>){
        tick=snapshot.tick
        guard snapshot.valid,V15CivilianAreaCell(observer) != nil else{groups=[];return}
        groups=Array(snapshot.eventFeed.filter{event in
            guard event.tick<=snapshot.tick,
                  snapshot.tick-event.tick<=Self.maximumAgeTicks,
                  let cell=V15CivilianAreaCell(event.position),ready.contains(cell) else{return false}
            return hypot(event.position.x-observer.x,event.position.y-observer.y)<=175
        }.sorted{$0.lastSequence>$1.lastSequence}.prefix(Self.maximumRows))
    }

    var valid:Bool{
        groups.count<=Self.maximumRows &&
        Set(groups.map(\.id)).count==groups.count &&
        groups.allSatisfy{$0.valid && $0.tick<=tick && tick-$0.tick<=Self.maximumAgeTicks} &&
        zip(groups,groups.dropFirst()).allSatisfy{$0.0.lastSequence>$0.1.lastSequence}
    }

    func elapsed(_ group:V15CivilianEventGroup)->Double?{
        guard valid,groups.contains(group) else{return nil}
        return Double(tick-group.tick)*0.1
    }

    func count(reason:V15CivilianEventJournal.Reason)->Int{
        groups.filter{$0.id.reason==reason}.reduce(0){$0+$1.count}
    }

    func filtered(_ reason:V15CivilianEventJournal.Reason?)->[V15CivilianEventGroup]{
        guard let reason else{return groups}
        return groups.filter{$0.id.reason==reason}
    }
}

extension V15CivilianAreaObservation{
    /// Stable area selection tolerates newer receipts from the same scope
    /// if the currently admitted static destination has not changed.
    func revalidate(route:Int,against older:Self,player:SIMD2<Double>)->SIMD2<Double>?{
        guard valid,older.valid,epoch==older.epoch,frame>=older.frame,
              V15CivilianAreaCell(player) != nil,
              let before=older.visible.first(where:{$0.route==route}),
              let now=visible.first(where:{$0.route==route}),
              now.position==before.position,
              hypot(now.position.x-player.x,now.position.y-player.y)<=175 else{return nil}
        return now.position
    }
}
