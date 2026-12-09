import Foundation

struct V15WalkAccess: Equatable, Identifiable {
    enum Kind: Equatable {
        case departure
        case transfer(Int)
        case arrival
    }
    enum Outcome: Equatable {
        case routed(V15WalkRoute)
        case sameLocation
        case unavailable(V15WalkFault)
    }
    let id: Int
    let kind: Kind
    let from: SIMD2<Double>
    let to: SIMD2<Double>
    let outcome: Outcome

    var straightMeters: Double {
        V15TransitGuide.distance(from, to)
    }

    var networkMeters: Double? {
        switch outcome {
        case .routed(let route): return route.networkMeters
        case .sameLocation: return 0
        case .unavailable: return nil
        }
    }

    var connectorMeters: Double? {
        switch outcome {
        case .routed(let route): return route.connectorMeters
        case .sameLocation: return straightMeters
        case .unavailable: return nil
        }
    }

    var crossings: Int? {
        switch outcome {
        case .routed(let route): return route.crossingCount
        case .sameLocation: return 0
        case .unavailable: return nil
        }
    }

    var valid: Bool {
        guard id >= 0, V15JourneyNetwork.valid(from), V15JourneyNetwork.valid(to) else {
            return false
        }
        switch outcome {
        case .routed(let route):
            return route.valid && route.from == from && route.to == to
        case .sameLocation:
            return straightMeters <= 0.25
        case .unavailable:
            return true
        }
    }
}

struct V15WalkItinerary: Equatable {
    let journey: V15JourneyPlan
    let graph: V15WalkGraphStats
    let access: [V15WalkAccess]
    let avoidsCrossings: Bool

    var routedCount: Int {
        access.filter { $0.networkMeters != nil }.count
    }
    var allRouted: Bool {
        access.count == journey.legs.count + 1 && routedCount == access.count
    }
    var networkMeters: Double? {
        guard allRouted else { return nil }
        return access.compactMap(\.networkMeters).reduce(0, +)
    }
    var connectorMeters: Double? {
        guard allRouted else { return nil }
        return access.compactMap(\.connectorMeters).reduce(0, +)
    }
    var crossingCount: Int? {
        guard allRouted else { return nil }
        return access.compactMap(\.crossings).reduce(0, +)
    }
    var totalAccessEstimate: Double? {
        guard let networkMeters, let connectorMeters else { return nil }
        return networkMeters + connectorMeters
    }

    var valid: Bool {
        guard journey.valid, access.count == journey.legs.count + 1,
              access.indices.allSatisfy({ access[$0].id == $0 && access[$0].valid }),
              let first = access.first, let last = access.last,
              first.kind == .departure, last.kind == .arrival,
              first.from == journey.from,
              first.to == journey.legs.first?.origin.position,
              last.from == journey.legs.last?.destination.position,
              last.to == journey.to else {
            return false
        }
        for index in journey.transfers.indices {
            let edge = access[index + 1]
            guard edge.kind == .transfer(index + 1),
                  edge.from == journey.legs[index].destination.position,
                  edge.to == journey.legs[index + 1].origin.position else {
                return false
            }
        }
        return true
    }

    func matches(_ plan: V15JourneyPlan) -> Bool {
        journey == plan
    }

    static func build(journey: V15JourneyPlan, graph: V15WalkGraph,
                      avoidCrossings: Bool, cancellation: V15WalkCancellation? = nil,
                      limits: V15WalkLimits? = nil) throws -> Self {
        guard journey.valid, let first = journey.legs.first,
              let last = journey.legs.last else {
            throw V15WalkFault.invalidGeometry
        }
        var policy = limits ?? graph.limits
        policy.crossingPenalty = avoidCrossings ? 75 : 0
        guard policy.valid else {
            throw V15WalkFault.budget
        }
        var requests: [(V15WalkAccess.Kind, SIMD2<Double>, SIMD2<Double>)] = [
            (.departure, journey.from, first.origin.position)
        ]
        for index in journey.transfers.indices {
            requests.append((.transfer(index + 1),
                             journey.legs[index].destination.position,
                             journey.legs[index + 1].origin.position))
        }
        requests.append((.arrival, last.destination.position, journey.to))
        var access: [V15WalkAccess] = []
        for (index, request) in requests.enumerated() {
            try cancellation?.check()
            let outcome: V15WalkAccess.Outcome
            if V15TransitGuide.distance(request.1, request.2) <= 0.25 {
                outcome = .sameLocation
            } else {
                do {
                    outcome = .routed(try graph.route(from: request.1, to: request.2,
                                                        limits: policy, cancellation: cancellation))
                } catch V15WalkFault.cancelled {
                    throw V15WalkFault.cancelled
                } catch let fault as V15WalkFault {
                    outcome = .unavailable(fault)
                }
            }
            access.append(.init(id: index, kind: request.0, from: request.1,
                                to: request.2, outcome: outcome))
        }
        let value = Self(journey: journey, graph: graph.stats, access: access,
                         avoidsCrossings: avoidCrossings)
        guard value.valid else {
            throw V15WalkFault.invalidGeometry
        }
        return value
    }
}
