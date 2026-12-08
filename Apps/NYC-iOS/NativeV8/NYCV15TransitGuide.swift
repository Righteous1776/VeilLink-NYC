import Foundation

/// Static shuttle service from the same directed legs used by native traffic.
/// Lane IDs identify stations within the installed actor pack.
struct V15TransitGuide {
    struct Station: Equatable {
        let lane: Int
        let position: SIMD2<Double>
    }

    struct Direction {
        let origin: Station
        let destination: Station
        let points: [SIMD2<Double>]
        /// Length along the authored sampled road path, not a live trip estimate.
        let meters: Double

        init(origin: Station, destination: Station, points: [SIMD2<Double>]) {
            self.origin = origin
            self.destination = destination
            self.points = points
            self.meters = zip(points, points.dropFirst()).reduce(0.0) { sum, pair in
                let delta = pair.1 - pair.0
                return sum + hypot(delta.x, delta.y)
            }
        }
    }

    struct Service: Identifiable {
        let outbound: Direction
        let inbound: Direction

        var id: Int { outbound.origin.lane }

        func direction(reversed: Bool) -> Direction { reversed ? inbound : outbound }
    }

    struct Nearby {
        let serviceID: Int
        let reversed: Bool
        let meters: Double
    }

    struct Journey {
        let service: Service
        let reversed: Bool
        let accessMeters: Double
        let exitMeters: Double
        var direction: Direction { service.direction(reversed: reversed) }
    }

    /// Offline geometric suggestion only: no pedestrian routing, schedule, transfers or boarding.
    /// Prefer the smallest combined endpoint access distance; break ties by ride length and stable service order.
    func directJourney(from origin: SIMD2<Double>, to target: SIMD2<Double>, maximumAccess: Double = 800) -> Journey? {
        guard Self.valid(origin), Self.valid(target), maximumAccess.isFinite,
              maximumAccess > 0, maximumAccess <= 10_000 else { return nil }
        let direct = Self.distance(origin, target)
        guard direct > 0 else { return nil }
        var best: Journey?
        for service in services {
            for reversed in [false, true] {
                let direction = service.direction(reversed: reversed)
                let access = Self.distance(origin, direction.origin.position)
                let exit = Self.distance(target, direction.destination.position)
                let combined = access + exit
                guard access <= maximumAccess, exit <= maximumAccess,
                      combined < direct, direction.meters > 0 else { continue }
                let candidate = Journey(service: service, reversed: reversed, accessMeters: access, exitMeters: exit)
                if let current = best {
                    let currentAccess = current.accessMeters + current.exitMeters
                    if combined > currentAccess ||
                       (combined == currentAccess && direction.meters >= current.direction.meters) { continue }
                }
                best = candidate
            }
        }
        return best
    }

    static func distance(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Double {
        let delta = a - b
        return hypot(delta.x, delta.y)
    }

    enum Invalid: Error {
        case serviceCount, station, endpoints, leg, path
    }

    private struct Source: Decodable {
        let transitLines: [[Int]]?
    }

    let services: [Service]
    let servedLanes: Set<Int>

    init(actorIndex: Data, stations: [Station], path: ([Int]) -> [SIMD2<Double>]?) throws {
        let source = try JSONDecoder().decode(Source.self, from: actorIndex)
        try self.init(legs: source.transitLines, stations: stations, path: path)
    }

    init(
        legs: [[Int]]?, stations: [Station],
        path: ([Int]) -> [SIMD2<Double>]?
    ) throws {
        guard let legs else {
            services = []
            servedLanes = []
            return
        }
        guard (2...64).contains(legs.count), legs.count.isMultiple(of: 2) else {
            throw Invalid.serviceCount
        }

        var stationsByLane: [Int: Station] = [:]
        for station in stations {
            guard station.lane >= 0, Self.valid(station.position), stationsByLane[station.lane] == nil else {
                throw Invalid.station
            }
            stationsByLane[station.lane] = station
        }

        var departures: [Int: [Int]] = [:]
        for leg in legs {
            guard (2...512).contains(leg.count), Set(leg).count == leg.count,
                  leg.allSatisfy({ $0 >= 0 }), let first = leg.first, let last = leg.last else {
                throw Invalid.leg
            }
            guard stationsByLane[first] != nil, stationsByLane[last] != nil, departures[first] == nil else {
                throw Invalid.endpoints
            }
            departures[first] = leg
        }

        var services: [Service] = []
        for first in departures.keys.sorted() {
            guard let leg = departures[first], let last = leg.last,
                  let returnLeg = departures[last], returnLeg.last == first,
                  !leg.dropFirst().dropLast().contains(where: { departures[$0] != nil }) else {
                throw Invalid.endpoints
            }
            guard first < last else { continue }
            guard let origin = stationsByLane[first], let destination = stationsByLane[last],
                  let outbound = path(leg), let inbound = path(returnLeg),
                  Self.valid(outbound), Self.valid(inbound) else {
                throw Invalid.path
            }
            services.append(Service(
                outbound: Direction(origin: origin, destination: destination, points: outbound),
                inbound: Direction(origin: destination, destination: origin, points: inbound)
            ))
        }
        self.services = services
        servedLanes = Set(departures.keys)
    }

    func nearest(to point: SIMD2<Double>) -> Nearby? {
        guard Self.valid(point) else { return nil }
        var nearest: Nearby?
        for service in services {
            for reversed in [false, true] {
                let delta = service.direction(reversed: reversed).origin.position - point
                let meters = hypot(delta.x, delta.y)
                if nearest.map({ meters < $0.meters }) ?? true {
                    nearest = Nearby(serviceID: service.id, reversed: reversed, meters: meters)
                }
            }
        }
        return nearest
    }

    private static func valid(_ point: SIMD2<Double>) -> Bool {
        abs(point.x) <= 1_000_000 && abs(point.y) <= 1_000_000
    }

    private static func valid(_ path: [SIMD2<Double>]) -> Bool {
        // The router supplies at most 13 samples per connector and one point at each stop.
        (2...6_645).contains(path.count) && path.allSatisfy(valid)
    }
}
