import Foundation

/// Diagnostic contact sample copied from the installed surveyed native
/// surface. A missing probe or a mixed legacy/survey edge is not flat ground.
struct V15TransitGround: Equatable {
    let center: Double
    let forwardGrade: Double?
    let crossGrade: Double?

    var valid: Bool {
        center.isFinite && abs(center) <= 10_000 &&
        [forwardGrade, crossGrade].allSatisfy { value in
            value.map { $0.isFinite && abs($0) <= 10_000 } ?? true
        }
    }

    static func sample(position: SIMD2<Double>, heading: Double,
                       contact: (SIMD2<Double>) -> Double?) -> Self? {
        guard V15JourneyNetwork.valid(position), heading.isFinite else { return nil }
        func checked(_ point: SIMD2<Double>) -> Double? {
            guard let height = contact(point), height.isFinite, abs(height) <= 10_000 else { return nil }
            return height
        }
        guard let center = checked(position) else { return nil }
        // Traffic heading uses the same forward convention as the bus door transform.
        let forward = SIMD2(sin(heading), -cos(heading))
        let right = SIMD2(cos(heading), sin(heading))
        func grade(_ axis: SIMD2<Double>, _ distance: Double) -> Double? {
            guard let a = checked(position - axis * distance),
                  let b = checked(position + axis * distance) else { return nil }
            return (b - a) / (2 * distance)
        }
        let value = Self(center: center, forwardGrade: grade(forward, 2),
                         crossGrade: grade(right, 0.75))
        return value.valid ? value : nil
    }
}

/// Copy-only snapshot from the authoritative native traffic owner.
struct V15TransitVehicle: Identifiable, Equatable {
    let id:UInt32
    let position:SIMD2<Double>
    let heading:Double
    let speed:Double
    let originLane:Int
    let destinationLane:Int
    let currentLane:Int
    let routeCursor:Int
    let routeCount:Int
    let dwell:UInt32
    let door:Double
    var surveyedGround:V15TransitGround? = nil

    var valid:Bool{
        guard id>0,V15JourneyNetwork.valid(position),heading.isFinite,
              speed.isFinite,speed>=0,speed<=100,
              originLane>=0,destinationLane>=0,currentLane>=0,originLane != destinationLane,
              (2...512).contains(routeCount),(0..<routeCount).contains(routeCursor),
              dwell<=80,door.isFinite,(0...1).contains(door),
              surveyedGround?.valid != false else{return false}
        if routeCursor==0 && currentLane != originLane{return false}
        if routeCursor==routeCount-1 && currentLane != destinationLane{return false}
        return true
    }

    var readyAtOrigin:Bool{
        valid && currentLane==originLane && routeCursor==0 &&
        dwell>=10 && dwell<=70 && door>=0.999 && speed<=0.01
    }

    var readyAtDestination:Bool{
        valid && currentLane==destinationLane && routeCursor==routeCount-1 &&
        dwell>=10 && dwell<=70 && door>=0.999 && speed<=0.01
    }

    var doorPosition:SIMD2<Double>{
        let angle=Double.pi-heading
        return position+SIMD2(-1.45*cos(angle)+4.86*sin(angle),
                               1.45*sin(angle)+4.86*cos(angle))
    }

    func matches(_ leg:V15JourneyLeg)->Bool{
        originLane==leg.origin.lane && destinationLane==leg.destination.lane
    }
}

struct V15TransitObservation:Equatable{
    let epoch:UInt64
    let frame:UInt64
    let vehicles:[V15TransitVehicle]
    // The production renderer supplies the monotonic frame capture time.
    // Legacy fixtures may omit it; no wall-clock or new receipt is invented.
    var observedAt:Double?=nil

    var valid:Bool{
        (observedAt.map{$0.isFinite && $0>=0} ?? true) &&
        epoch>0 && frame>0 && vehicles.count<=48 && Set(vehicles.map(\.id)).count==vehicles.count &&
        vehicles.allSatisfy(\.valid)
    }

    func vehicles(for leg:V15JourneyLeg)->[V15TransitVehicle]{
        vehicles.filter{$0.matches(leg)}
    }

    func status(for leg:V15JourneyLeg)->V15TransitStopStatus{
        let rows=vehicles(for:leg)
        let open=rows.filter(\.readyAtOrigin)
        if !open.isEmpty{return .openDoors(open.count)}
        let stopped=rows.filter{$0.routeCursor==0 && $0.currentLane==leg.origin.lane && $0.dwell>0}
        if !stopped.isEmpty{return .atStop(stopped.count)}
        if !rows.isEmpty{return .localService(rows.count)}
        return .noVisibleService
    }

    /// Candidate only. The real native player owner must still verify contact,
    /// mobility state, seat capacity and lifecycle before a physical attachment.
    func boardingCandidate(for leg:V15JourneyLeg,player:SIMD2<Double>,maximumDistance:Double=4)->V15TransitVehicle?{
        guard valid,V15JourneyNetwork.valid(player),maximumDistance.isFinite,
              (0...10).contains(maximumDistance) else{return nil}
        return vehicles(for:leg).filter{
            $0.readyAtOrigin && V15TransitGuide.distance($0.doorPosition,player)<=maximumDistance
        }.min{
            let a=V15TransitGuide.distance($0.doorPosition,player)
            let b=V15TransitGuide.distance($1.doorPosition,player)
            return a==b ? $0.id<$1.id:a<b
        }
    }
}

enum V15TransitStopStatus:Equatable{
    case unobserved
    case noVisibleService
    case localService(Int)
    case atStop(Int)
    case openDoors(Int)
}

/// Reject out-of-order render receipts and stale observations. An empty local
/// observation is not evidence that the city's service has stopped operating.
struct V15TransitLiveState{
    private(set) var observation:V15TransitObservation?
    private(set) var receivedAt:TimeInterval?
    private(set) var lastEpoch:UInt64?
    private(set) var lastFrame:UInt64=0
    private(set) var history=V15TransitHistory()
    private var timeFloor:Double = -1

    @discardableResult
    mutating func accept(_ sample:V15TransitObservation,at time:TimeInterval)->Bool{
        guard sample.valid,time.isFinite,time>=0 else{return false}
        let captured=sample.observedAt ?? time
        // A delayed main-queue callback must not extend source freshness.
        guard captured<=time,time-captured<=V15TransitHistory.maximumFreshness else{return false}
        if let lastEpoch{
            guard sample.epoch>lastEpoch || (sample.epoch==lastEpoch && sample.frame>lastFrame) else{return false}
        }
        guard captured>=timeFloor else{return false}
        guard history.accept(sample,at:captured) else{return false}
        timeFloor=captured
        lastEpoch=sample.epoch
        lastFrame=sample.frame
        observation=sample
        receivedAt=captured
        return true
    }

    mutating func invalidate(){
        observation=nil
        receivedAt=nil
        history.invalidate()
    }

    /// Expiry actively retires the published observation and its history,
    /// without lowering the epoch/frame high-water marks. A clock error
    /// cannot extend the life of an already published observation.
    @discardableResult
    mutating func expire(at time:TimeInterval,timeout:TimeInterval=2)->Bool{
        guard observation != nil,current(at:time,timeout:timeout)==nil else{return false}
        invalidate()
        return true
    }

    func current(at time:TimeInterval,timeout:TimeInterval=2)->V15TransitObservation?{
        guard let receivedAt,time.isFinite,timeout.isFinite,timeout>0,
              time>=receivedAt,time-receivedAt<=timeout else{return nil}
        return observation
    }
}


// MARK: - Directed live shuttle progress

/// Linear reference to the actual installed route polyline. This is a
/// local geometric observation, not timetable prediction or a boarding
/// authorization. A missing or ambiguous projection stays unknown.
struct V15TransitRouteGeometry {
    static let maximumPoints = 6645
    static let maximumOffset = 12.0
    static let terminalRadius = 25.0

    struct Segment {
        let index: Int
        let start: SIMD2<Double>
        let end: SIMD2<Double>
        let unit: SIMD2<Double>
        let length: Double
        let startMeters: Double
    }

    struct Projection: Equatable {
        let meters: Double
        let offset: Double
        let segment: Int
        let fraction: Double
        let point: SIMD2<Double>
        let alignment: Double?

        var valid: Bool {
            meters.isFinite && meters >= 0 &&
            offset.isFinite && offset >= 0 &&
            segment >= 0 &&
            fraction.isFinite && (0...1).contains(fraction) &&
            V15JourneyNetwork.valid(point) &&
            (alignment.map { $0.isFinite && abs($0) <= 1.000001 } ?? true)
        }
    }

    enum Rejection: String, Equatable {
        case wrongDirection
        case invalidVehicle
        case offRoute
        case ambiguous
        case opposedHeading
        case invalidTerminal
    }

    enum Match: Equatable {
        case located(Projection)
        case rejected(Rejection)
    }

    /// Bounded spatial acceleration of the exact existing geometric
    /// search. Every segment whose projection could be within maximumOffset
    /// appears in the point's bucket or in the global fallback list.
    private struct ProjectionIndex {
        struct Cell: Hashable {
            let x:Int
            let z:Int

            init(_ point:SIMD2<Double>) {
                x=Int(floor(point.x/64))
                z=Int(floor(point.y/64))
            }
            init(x:Int,z:Int){self.x=x;self.z=z}
        }

        static let maximumReferences=65_536
        static let maximumCellsPerSegment=128
        let buckets:[Cell:[Int]]
        let global:[Int]
        let segmentCount:Int

        init(_ segments:[Segment]) {
            var buckets=[Cell:[Int]]()
            var global=[Int]()
            var references=0
            let pad=V15TransitRouteGeometry.maximumOffset+1e-6
            for (ordinal,row) in segments.enumerated() {
                let lo=Cell(SIMD2(min(row.start.x,row.end.x)-pad,min(row.start.y,row.end.y)-pad))
                let hi=Cell(SIMD2(max(row.start.x,row.end.x)+pad,max(row.start.y,row.end.y)+pad))
                let cells=(hi.x-lo.x+1)*(hi.z-lo.z+1)
                // Long or very diagonal segments are still searched exactly,
                // but they cannot expand the hash table without bound.
                if cells>Self.maximumCellsPerSegment ||
                    cells>Self.maximumReferences-references {
                    global.append(ordinal)
                    continue
                }
                for x in lo.x...hi.x {
                    for z in lo.z...hi.z {
                        buckets[Cell(x:x,z:z),default:[]].append(ordinal)
                    }
                }
                references+=cells
            }
            self.buckets=buckets
            self.global=global
            segmentCount=segments.count
        }

        func candidates(_ point:SIMD2<Double>)->[Int] {
            let local=buckets[Cell(point)] ?? []
            if global.isEmpty{return local}
            if local.isEmpty{return global}
            // Both lists contain increasing, disjoint source ordinals.
            // Preserve source ordering for deterministic exact ties.
            var result=[Int]()
            result.reserveCapacity(local.count+global.count)
            var i=0,j=0
            while i<local.count && j<global.count {
                if local[i]<global[j]{result.append(local[i]);i+=1}
                else{result.append(global[j]);j+=1}
            }
            if i<local.count{result.append(contentsOf:local[i...])}
            if j<global.count{result.append(contentsOf:global[j...])}
            return result
        }
    }

    let leg: V15JourneyLeg
    let segments: [Segment]
    let total: Double
    private let projectionIndex:ProjectionIndex

    init?(_ leg: V15JourneyLeg) {
        guard (2...Self.maximumPoints).contains(leg.points.count),
              leg.origin.lane != leg.destination.lane,
              leg.meters.isFinite, leg.meters > 0,
              leg.points.allSatisfy(V15JourneyNetwork.valid),
              let first=leg.points.first,let last=leg.points.last,
              V15TransitGuide.distance(first,leg.origin.position)<=Self.terminalRadius,
              V15TransitGuide.distance(last,leg.destination.position)<=Self.terminalRadius else { return nil }
        var rows=[Segment]()
        var meters=0.0
        for i in 0..<(leg.points.count-1) {
            let start=leg.points[i]
            let end=leg.points[i+1]
            let delta=end-start
            let length=hypot(delta.x,delta.y)
            // Duplicate consecutive vertices occur at connector boundaries.
            // Ignore those without manufacturing distance or direction.
            if length<1e-8 { continue }
            guard length.isFinite, length<=10_000 else { return nil }
            let unit=delta/length
            rows.append(.init(index:i,start:start,end:end,unit:unit,
                              length:length,startMeters:meters))
            meters+=length
        }
        guard !rows.isEmpty, meters.isFinite, meters<=2_000_000,
              abs(meters-leg.meters)<=max(0.001,meters*1e-9) else { return nil }
        self.leg=leg
        segments=rows
        total=meters
        projectionIndex=ProjectionIndex(rows)
    }

    private func projection(_ p: SIMD2<Double>, _ segment: Segment,
                            forward: SIMD2<Double>?) -> Projection {
        let delta=p-segment.start
        let along=delta.x*segment.unit.x+delta.y*segment.unit.y
        let clipped=max(0,min(segment.length,along))
        let point=segment.start+segment.unit*clipped
        let offset=V15TransitGuide.distance(point,p)
        let alignment=forward.map { $0.x*segment.unit.x+$0.y*segment.unit.y }
        return .init(meters:segment.startMeters+clipped,offset:offset,
                     segment:segment.index,fraction:clipped/segment.length,
                     point:point,alignment:alignment)
    }

    private static func precedes(_ a:Projection,_ b:Projection)->Bool {
        if a.offset != b.offset { return a.offset < b.offset }
        if a.alignment != b.alignment { return (a.alignment ?? 0) > (b.alignment ?? 0) }
        if a.meters != b.meters { return a.meters < b.meters }
        return a.segment < b.segment
    }

    func point(at meters: Double) -> SIMD2<Double>? {
        guard meters.isFinite,(0...total).contains(meters) else { return nil }
        if meters==total { return segments.last?.end }
        var low=0
        var high=segments.count
        while low<high {
            let mid=(low+high)/2
            let row=segments[mid]
            if row.startMeters+row.length<=meters { low=mid+1 }
            else { high=mid }
        }
        guard segments.indices.contains(low) else { return nil }
        let row=segments[low]
        return row.start+row.unit*max(0,min(row.length,meters-row.startMeters))
    }

    func locate(_ vehicle: V15TransitVehicle) -> Match {
        locate(vehicle,indexed:true)
    }

    // Test-visible reference path; production uses the bounded index.
    func locate(_ vehicle: V15TransitVehicle,indexed:Bool) -> Match {
        guard vehicle.valid else { return .rejected(.invalidVehicle) }
        guard vehicle.matches(leg) else { return .rejected(.wrongDirection) }

        // Native directed terminal state is stronger than overlapping
        // polyline geometry, but it must still be physically near that stop.
        if vehicle.dwell>0 && vehicle.speed<=0.01 {
            let atStart=vehicle.routeCursor==0 && vehicle.currentLane==leg.origin.lane
            let atEnd=vehicle.routeCursor==vehicle.routeCount-1 && vehicle.currentLane==leg.destination.lane
            if atStart || atEnd {
                let station=atStart ? leg.origin:leg.destination
                let gap=V15TransitGuide.distance(vehicle.position,station.position)
                guard gap<=Self.terminalRadius,
                      let row=atStart ? segments.first:segments.last else { return .rejected(.invalidTerminal) }
                let p=atStart ? row.start:row.end
                return .located(.init(meters:atStart ? 0:total,
                    offset:V15TransitGuide.distance(vehicle.position,p),
                    segment:row.index,fraction:atStart ? 0:1,
                    point:p,alignment:nil))
            }
        }

        let forward: SIMD2<Double>? = vehicle.speed>=0.5 ?
            SIMD2(sin(vehicle.heading),-cos(vehicle.heading)):nil
        let ordinals=indexed ? projectionIndex.candidates(vehicle.position):Array(segments.indices)
        var nearby=[Projection]()
        nearby.reserveCapacity(min(ordinals.count,64))
        for ordinal in ordinals {
            let segment=segments[ordinal]
            let sample=projection(vehicle.position,segment,forward:forward)
            if sample.valid && sample.offset<=Self.maximumOffset {
                nearby.append(sample)
            }
        }
        guard !nearby.isEmpty else { return .rejected(.offRoute) }
        let facing=nearby.filter { ($0.alignment ?? 1) >= 0.15 }
        guard !facing.isEmpty else { return .rejected(.opposedHeading) }
        guard let best=facing.min(by:Self.precedes) else { return .rejected(.offRoute) }

        // A close geometric tie between distant portions of a looping
        // path is not reliable progress. Adjacent sampled segments at a
        // corner are not ambiguous merely because they share a vertex.
        let tolerance=1.5
        let separated=max(18.0,total*0.025)
        if facing.contains(where:{ other in
            abs(other.meters-best.meters)>separated &&
            other.offset<=best.offset+tolerance &&
            abs((other.alignment ?? 0)-(best.alignment ?? 0))<=0.25
        }) { return .rejected(.ambiguous) }
        return .located(best)
    }
}

/// Small, copy-only view of an exact qualified transit observation.
/// Missing or ambiguous geometry never claims a live arrival time.
struct V15TransitLineReport: Equatable {
    enum Stage: String, Equatable {
        case departureOpen
        case departureClosed
        case travelling
        case arrivalOpen
        case arrivalClosed
        case stoppedEnRoute
    }

    struct Vehicle: Equatable, Identifiable {
        let id: UInt32
        let stage: Stage
        let distanceAlong: Double?
        let distanceRemaining: Double?
        let progress: Double?
        let playerToDoor: Double?
        let speed: Double
        let rejection: V15TransitRouteGeometry.Rejection?
        let position: SIMD2<Double>

        var hasLocation: Bool {
            distanceAlong != nil && distanceRemaining != nil && progress != nil
        }
    }

    let observed: Bool
    let frame: UInt64?
    let epoch: UInt64?
    let totalVehicles: Int
    let openAtDeparture: Int
    let openAtArrival: Int
    let travelling: Int
    let unlocated: Int
    let omitted: Int
    let routeLength: Double?
    let vehicles: [Vehicle]

    private static func stage(_ bus:V15TransitVehicle)->Stage {
        if bus.readyAtOrigin { return .departureOpen }
        if bus.readyAtDestination { return .arrivalOpen }
        if bus.dwell>0 && bus.routeCursor==0 && bus.speed<=0.01 { return .departureClosed }
        if bus.dwell>0 && bus.routeCursor==bus.routeCount-1 && bus.speed<=0.01 { return .arrivalClosed }
        if bus.speed<0.5 { return .stoppedEnRoute }
        return .travelling
    }

    static func report(leg: V15JourneyLeg, observation: V15TransitObservation?,
                       player: SIMD2<Double>, limit: Int = 8) -> Self {
        guard let observation,observation.valid,V15JourneyNetwork.valid(player),
              (1...8).contains(limit) else {
            return .init(observed:false,frame:nil,epoch:nil,totalVehicles:0,
                         openAtDeparture:0,openAtArrival:0,travelling:0,
                         unlocated:0,omitted:0,routeLength:nil,vehicles:[])
        }
        let candidates=observation.vehicles(for:leg)
        let geometry=V15TransitRouteGeometry(leg)
        // Prefer boarding context, then the nearest local bus. Bound the
        // number of full geometry scans independently of population count.
        let sorted=candidates.sorted { lhs,rhs in
            if lhs.readyAtOrigin != rhs.readyAtOrigin { return lhs.readyAtOrigin }
            let a=V15TransitGuide.distance(player,lhs.position)
            let b=V15TransitGuide.distance(player,rhs.position)
            if a != b { return a<b }
            return lhs.id<rhs.id
        }
        var rows=[Vehicle]()
        for bus in sorted.prefix(limit) {
            let match=geometry?.locate(bus)
            let progress: Double?
            let along: Double?
            let remaining: Double?
            let error: V15TransitRouteGeometry.Rejection?
            if case .located(let p)?=match,let geometry {
                along=max(0,min(geometry.total,p.meters))
                remaining=geometry.total-along!
                progress=along!/geometry.total
                error=nil
            } else {
                along=nil
                remaining=nil
                progress=nil
                if case .rejected(let reason)?=match { error=reason }
                else { error=nil }
            }
            let status=stage(bus)
            let doorDistance=status == .departureOpen || status == .arrivalOpen ?
                V15TransitGuide.distance(player,bus.doorPosition):nil
            rows.append(.init(id:bus.id,stage:status,distanceAlong:along,
                              distanceRemaining:remaining,progress:progress,
                              playerToDoor:doorDistance,speed:bus.speed,rejection:error,
                              position:bus.position))
        }
        return .init(observed:true,frame:observation.frame,epoch:observation.epoch,
                     totalVehicles:candidates.count,
                     openAtDeparture:candidates.filter(\.readyAtOrigin).count,
                     openAtArrival:candidates.filter(\.readyAtDestination).count,
                     travelling:candidates.filter{stage($0) == .travelling}.count,
                     unlocated:rows.filter{!$0.hasLocation}.count,
                     omitted:candidates.count-rows.count,routeLength:geometry?.total,
                     vehicles:rows)
    }

    var boardingApproach: Vehicle? {
        vehicles.filter {
            $0.stage == .departureOpen && $0.hasLocation &&
            ($0.playerToDoor ?? .infinity)<=4
        }.min {
            if $0.playerToDoor != $1.playerToDoor {
                return ($0.playerToDoor ?? .infinity)<($1.playerToDoor ?? .infinity)
            }
            return $0.id<$1.id
        }
    }
}


// MARK: - Bounded local service observation history

/// Reception timestamps are monotonic UI observation times, not game time.
/// Never infer a timetable, ETA, traffic speed or a native boarding lease.
struct V15TransitHistory: Equatable {
    struct Sample: Equatable {
        let observation: V15TransitObservation
        let receivedAt: Double

        var valid: Bool {
            observation.valid && receivedAt.isFinite && receivedAt >= 0
        }
    }

    static let maximumSamples = 12
    static let maximumWindow: Double = 8
    static let maximumGap: Double = 2
    static let maximumFreshness: Double = 2
    private(set) var samples: [Sample] = []
    private var epoch: UInt64 = 0
    private var frame: UInt64 = 0
    private var timeFloor: Double = -1

    @discardableResult
    mutating func accept(_ observation: V15TransitObservation, at time: Double) -> Bool {
        let next = Sample(observation: observation, receivedAt: time)
        guard next.valid, time >= timeFloor,
              observation.epoch > epoch ||
                (observation.epoch == epoch && observation.frame > frame) else {
            return false
        }
        // A new world or extended interruption cannot continue a local
        // movement chain across unseen scene transitions.
        if observation.epoch != epoch ||
            (samples.last.map { time - $0.receivedAt > Self.maximumGap } ?? false) {
            samples.removeAll(keepingCapacity: true)
        }
        epoch = observation.epoch
        frame = observation.frame
        timeFloor = time

        // Keep the exact latest snapshot. Identical reception timestamps
        // offer no independently measured observation interval.
        if samples.last?.receivedAt == time {
            // Do not drop an intervening empty/mismatched observation to
            // falsely join two runs. Start again at this exact receipt.
            samples.removeAll(keepingCapacity: true)
        }
        samples.append(next)
        samples.removeAll { time - $0.receivedAt > Self.maximumWindow }
        if samples.count > Self.maximumSamples {
            samples.removeFirst(samples.count - Self.maximumSamples)
        }
        return true
    }

    mutating func invalidate() {
        // Retain ordering floors so a delayed callback cannot resurrect a
        // cleared observation, even when the sample array is empty.
        samples.removeAll(keepingCapacity: true)
    }

    func current(at time: Double, matching observation: V15TransitObservation?) -> [Sample] {
        guard let observation, observation.valid, time.isFinite,
              let latest = samples.last,
              latest.observation == observation,
              time >= latest.receivedAt,
              time - latest.receivedAt <= Self.maximumFreshness else { return [] }
        return samples
    }
}

/// Qualify a contiguous chain for each locally observed game bus, using
/// the installed directed route geometry. A disappearance, route change,
/// ambiguous projection or inconsistent cursor breaks continuity.
struct V15TransitMovementReport: Equatable {
    enum Trend: String, Equatable {
        case advancing
        case littleChange
    }

    struct Row: Equatable, Identifiable {
        let id: UInt32
        let sampleCount: Int
        let firstFrame: UInt64
        let lastFrame: UInt64
        let windowSeconds: Double
        let advanceMeters: Double
        let trend: Trend

        var valid: Bool {
            id > 0 && (2...V15TransitHistory.maximumSamples).contains(sampleCount) &&
            firstFrame > 0 && lastFrame > firstFrame &&
            windowSeconds.isFinite && windowSeconds >= 0.1 &&
            windowSeconds <= V15TransitHistory.maximumWindow &&
            advanceMeters.isFinite && advanceMeters >= 0 &&
            advanceMeters <= 2_000_000 &&
            trend == (advanceMeters >= 2 ? .advancing : .littleChange)
        }
    }

    private struct Located {
        let bus: V15TransitVehicle
        let frame: UInt64
        let time: Double
        let meters: Double
    }

    let epoch: UInt64
    let frame: UInt64
    let rows: [Row]

    func row(for id: UInt32) -> Row? { rows.first { $0.id == id } }

    /// Reject unrelated or reordered sample collections. This function
    /// accepts only the bounded copy of already qualified native observations.
    private static func validChain(_ history: [V15TransitHistory.Sample],
                                   current: V15TransitObservation) -> Bool {
        guard (2...V15TransitHistory.maximumSamples).contains(history.count),
              let first = history.first, let last = history.last,
              last.observation == current,
              last.receivedAt - first.receivedAt <= V15TransitHistory.maximumWindow,
              history.allSatisfy({ $0.valid && $0.observation.epoch == current.epoch }) else {
            return false
        }
        return zip(history,history.dropFirst()).allSatisfy { pair in
            let gap = pair.1.receivedAt - pair.0.receivedAt
            return pair.1.observation.frame > pair.0.observation.frame &&
                gap > 0 && gap <= V15TransitHistory.maximumGap
        }
    }

    private static func locate(id: UInt32, sample: V15TransitHistory.Sample,
                               geometry: V15TransitRouteGeometry) -> Located? {
        guard let bus = sample.observation.vehicles.first(where: { $0.id == id }),
              case .located(let point) = geometry.locate(bus),
              point.valid else { return nil }
        return .init(bus: bus, frame: sample.observation.frame,
                     time: sample.receivedAt, meters: point.meters)
    }

    private static func continues(_ earlier: Located, _ later: Located) -> Bool {
        let a = earlier.bus, b = later.bus
        let gap = later.time - earlier.time
        guard gap > 0, gap <= V15TransitHistory.maximumGap,
              a.id == b.id,
              a.originLane == b.originLane, a.destinationLane == b.destinationLane,
              a.routeCount == b.routeCount, b.routeCursor >= a.routeCursor,
              later.frame > earlier.frame else { return false }
        // Projection noise may move a point slightly backwards. Larger
        // reversals or discontinuities mean the chain cannot be confirmed.
        let advance = later.meters - earlier.meters
        let displacement = V15TransitGuide.distance(a.position,b.position)
        return advance >= -1.5 && advance <= 100 * gap + 10 &&
            displacement <= 100 * gap + 10
    }

    private static func movement(id: UInt32, history: [V15TransitHistory.Sample],
                                 geometry: V15TransitRouteGeometry) -> Row? {
        guard let latest = history.last,
              let end = locate(id: id, sample: latest, geometry: geometry) else { return nil }
        var start = end
        var count = 1
        // Stop at the first broken link. Never jump over an absent bus,
        // missing projection or a previous directed trip with the same ID.
        for sample in history.dropLast().reversed() {
            guard let before = locate(id: id, sample: sample, geometry: geometry),
                  continues(before,start) else { break }
            start = before
            count += 1
        }
        let elapsed = end.time - start.time
        let advance = max(0,end.meters - start.meters)
        let row = Row(id: id, sampleCount: count,
                      firstFrame: start.frame, lastFrame: end.frame,
                      windowSeconds: elapsed, advanceMeters: advance,
                      trend: advance >= 2 ? .advancing : .littleChange)
        return row.valid ? row : nil
    }

    static func make(leg: V15JourneyLeg, observation: V15TransitObservation?,
                     history: [V15TransitHistory.Sample], player: SIMD2<Double>,
                     limit: Int = 8) -> Self? {
        guard let observation, observation.valid,
              V15JourneyNetwork.valid(player), (1...8).contains(limit),
              validChain(history,current:observation),
              let geometry = V15TransitRouteGeometry(leg) else { return nil }
        // Same selection order as the existing visible line report; CPU
        // work remains bounded by eight buses and twelve snapshots.
        let candidates = observation.vehicles(for: leg).sorted { a,b in
            if a.readyAtOrigin != b.readyAtOrigin { return a.readyAtOrigin }
            let da = V15TransitGuide.distance(a.position,player)
            let db = V15TransitGuide.distance(b.position,player)
            return da == db ? a.id < b.id : da < db
        }
        let rows = candidates.prefix(limit).compactMap {
            movement(id:$0.id,history:history,geometry:geometry)
        }
        return .init(epoch:observation.epoch,frame:observation.frame,rows:rows)
    }
}
