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

    var valid:Bool{
        frame>0 && vehicles.count<=48 && Set(vehicles.map(\.id)).count==vehicles.count &&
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

    @discardableResult
    mutating func accept(_ sample:V15TransitObservation,at time:TimeInterval)->Bool{
        guard sample.valid,time.isFinite,time>=0 else{return false}
        if let lastEpoch{
            guard sample.epoch>lastEpoch || (sample.epoch==lastEpoch && sample.frame>lastFrame) else{return false}
        }
        if let receivedAt,time<receivedAt{return false}
        lastEpoch=sample.epoch
        lastFrame=sample.frame
        observation=sample
        receivedAt=time
        return true
    }

    mutating func invalidate(){
        observation=nil
        receivedAt=nil
    }

    func current(at time:TimeInterval,timeout:TimeInterval=2)->V15TransitObservation?{
        guard let receivedAt,time.isFinite,timeout.isFinite,timeout>0,
              time>=receivedAt,time-receivedAt<=timeout else{return nil}
        return observation
    }
}
