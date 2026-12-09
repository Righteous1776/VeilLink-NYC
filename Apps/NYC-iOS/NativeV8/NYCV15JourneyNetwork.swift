import Foundation

/// Route identity is derived from the same admitted service legs as traffic.
struct V15JourneyLeg: Identifiable, Equatable {
    struct Key: Hashable, Comparable {
        let service: Int
        let reversed: Bool

        static func < (lhs: Self, rhs: Self) -> Bool {
            if lhs.service != rhs.service { return lhs.service < rhs.service }
            return !lhs.reversed && rhs.reversed
        }
    }

    let id: Key
    let lineNumber: Int
    let origin: V15TransitGuide.Station
    let destination: V15TransitGuide.Station
    let points: [SIMD2<Double>]
    let meters: Double

    init(service: V15TransitGuide.Service, number: Int, reversed: Bool) {
        let direction = service.direction(reversed: reversed)
        id = .init(service: service.id, reversed: reversed)
        lineNumber = number
        origin = direction.origin
        destination = direction.destination
        points = direction.points
        meters = direction.meters
    }
}

/// Straight-line estimates only; the existing map road router is independent.
struct V15JourneyPlan: Identifiable, Equatable {
    let from: SIMD2<Double>
    let to: SIMD2<Double>
    let legs: [V15JourneyLeg]
    let access: Double
    let transfers: [Double]
    let exit: Double

    var id: [V15JourneyLeg.Key] { legs.map(\.id) }
    var transferCount: Int { max(0, legs.count - 1) }
    var accessMeters: Double { access + transfers.reduce(0,+) + exit }
    var roadMeters: Double { legs.reduce(0) { $0 + $1.meters } }

    var valid: Bool {
        guard (1...3).contains(legs.count),
              Set(legs.map { $0.id.service }).count == legs.count,
              transfers.count == legs.count - 1,
              V15JourneyNetwork.valid(from), V15JourneyNetwork.valid(to),
              [access,exit].allSatisfy({$0.isFinite && $0 >= 0}),
              transfers.allSatisfy({$0.isFinite && $0 >= 0}),
              legs.allSatisfy({$0.meters.isFinite && $0.meters > 0}) else { return false }
        guard abs(V15TransitGuide.distance(from, legs[0].origin.position)-access)<0.001,
              abs(V15TransitGuide.distance(to, legs[legs.count-1].destination.position)-exit)<0.001 else { return false }
        for i in transfers.indices {
            if abs(V15TransitGuide.distance(legs[i].destination.position, legs[i+1].origin.position)-transfers[i])>=0.001 {
                return false
            }
        }
        return true
    }
}

enum V15JourneyOrder: String, CaseIterable, Hashable {
    case leastAccess
    case fewestTransfers
    case shortestRide

    func precedes(_ a: V15JourneyPlan, _ b: V15JourneyPlan) -> Bool {
        let av: [Double]
        let bv: [Double]
        switch self {
        case .leastAccess:
            av = [a.accessMeters, Double(a.transferCount), a.roadMeters]
            bv = [b.accessMeters, Double(b.transferCount), b.roadMeters]
        case .fewestTransfers:
            av = [Double(a.transferCount), a.accessMeters, a.roadMeters]
            bv = [Double(b.transferCount), b.accessMeters, b.roadMeters]
        case .shortestRide:
            av = [a.roadMeters, a.accessMeters, Double(a.transferCount)]
            bv = [b.roadMeters, b.accessMeters, Double(b.transferCount)]
        }
        for i in av.indices where av[i] != bv[i] { return av[i] < bv[i] }
        return a.id.lexicographicallyPrecedes(b.id)
    }
}

struct V15JourneyLimits {
    var access = 800.0
    var transfer = 300.0
    var rides = 3
    var alternatives = 5

    var valid: Bool {
        access.isFinite && (25...2000).contains(access) &&
        transfer.isFinite && (0...1000).contains(transfer) &&
        (1...3).contains(rides) && (1...12).contains(alternatives)
    }
}

/// Enumerates bounded combinations of at most 64 directed legs. Retains
/// only the best N candidates and never adds a simulated vehicle or stop.
struct V15JourneyNetwork {
    let legs: [V15JourneyLeg]

    init(_ guide: V15TransitGuide) {
        legs = guide.services.enumerated().flatMap { index, service in
            [false,true].map { V15JourneyLeg(service:service,number:index+1,reversed:$0) }
        }.filter { $0.meters.isFinite && $0.meters > 0 }
    }

    static func valid(_ p: SIMD2<Double>) -> Bool {
        p.x.isFinite && p.y.isFinite && abs(p.x)<=1e6 && abs(p.y)<=1e6
    }

    func plan(from: SIMD2<Double>, to: SIMD2<Double>,
              limits: V15JourneyLimits = .init(), order: V15JourneyOrder = .leastAccess) -> [V15JourneyPlan] {
        guard Self.valid(from),Self.valid(to),limits.valid,(1...64).contains(legs.count) else { return [] }
        let direct=V15TransitGuide.distance(from,to)
        guard direct>0 else{return []}
        let access=legs.map{V15TransitGuide.distance(from,$0.origin.position)}
        let exit=legs.map{V15TransitGuide.distance(to,$0.destination.position)}
        let edges=legs.map { first in
            legs.indices.compactMap { i -> (Int,Double)? in
                guard legs[i].id.service != first.id.service else{return nil}
                let d=V15TransitGuide.distance(first.destination.position,legs[i].origin.position)
                return d<=limits.transfer ? (i,d):nil
            }
        }
        var best:[V15JourneyPlan]=[]
        func insert(_ candidate:V15JourneyPlan) {
            if best.count==limits.alternatives,let last=best.last,!order.precedes(candidate,last){return}
            let i=best.firstIndex{order.precedes(candidate,$0)} ?? best.count
            best.insert(candidate,at:i)
            if best.count>limits.alternatives{best.removeLast()}
        }
        func search(_ route:[Int],_ total:Double,_ transfer:[Double]) {
            guard let first=route.first,let last=route.last,total<direct else{return}
            if exit[last]<=limits.access,total+exit[last]<direct {
                let candidate=V15JourneyPlan(from:from,to:to,legs:route.map{legs[$0]},
                    access:access[first],transfers:transfer,exit:exit[last])
                if candidate.valid{insert(candidate)}
            }
            guard route.count<limits.rides else{return}
            for (next,d) in edges[last] {
                guard !route.contains(where:{legs[$0].id.service==legs[next].id.service}) else{continue}
                search(route+[next],total+d,transfer+[d])
            }
        }
        for i in legs.indices where access[i]<=limits.access {
            search([i],access[i],[])
        }
        return best
    }
}

/// Map preview bounds use all route geometry and endpoints, not only the
/// first stop. Fit uses the actual viewport and a bounded scale.
struct V15JourneyBounds: Equatable {
    let center: SIMD2<Double>
    let width: Double
    let height: Double

    init?(_ plan: V15JourneyPlan) {
        guard plan.valid else { return nil }
        let points = plan.legs.flatMap { $0.points + [$0.origin.position, $0.destination.position] }
        self.init(points: [plan.from, plan.to] + points)
    }

    init?(points: [SIMD2<Double>]) {
        guard let first = points.first, V15JourneyNetwork.valid(first) else { return nil }
        var minX = first.x, maxX = first.x, minZ = first.y, maxZ = first.y
        for point in points.dropFirst() {
            guard V15JourneyNetwork.valid(point) else { return nil }
            minX = min(minX, point.x); maxX = max(maxX, point.x)
            minZ = min(minZ, point.y); maxZ = max(maxZ, point.y)
        }
        center = SIMD2((minX + maxX) / 2, (minZ + maxZ) / 2)
        width = max(1, maxX - minX)
        height = max(1, maxZ - minZ)
    }

    func scale(viewWidth:Double,viewHeight:Double,padding:Double=60)->Double?{
        guard viewWidth.isFinite,viewHeight.isFinite,padding.isFinite,padding>=0,
              viewWidth>padding*2,viewHeight>padding*2 else{return nil}
        return max(0.015,min(2,min((viewWidth-2*padding)/width,(viewHeight-2*padding)/height)))
    }
}
