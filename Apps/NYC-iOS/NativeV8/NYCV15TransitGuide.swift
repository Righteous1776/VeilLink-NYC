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
