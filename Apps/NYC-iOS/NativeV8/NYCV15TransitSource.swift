import Foundation

extension V15TransitGuide {
    init(data: Data, router: V10RoadRouter, stops: [V14SimulatedBusStop]) throws {
        let distances = Dictionary(stops.map { ($0.lane, $0.distanceAlongLane) }, uniquingKeysWith: { first, _ in first })
        let stations = stops.map { Station(lane: $0.lane, position: $0.position) }
        try self.init(actorIndex: data, stations: stations) { laneIDs in
            guard let first = laneIDs.first, let last = laneIDs.last,
                  let departure = distances[first], let arrival = distances[last] else { return nil }
            return router.transitPath(laneIDs: laneIDs, departure: departure, arrival: arrival)
        }
    }
}
