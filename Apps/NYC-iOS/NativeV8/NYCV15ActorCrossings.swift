#if canImport(NYCRoadCore)
import NYCRoadCore
#endif

/// Shared by the simulation owner and the Swift/native integration test.
/// Callers serialize access to both populations on the simulation owner.
enum V15ActorCrossings {
    static func renew(traffic: OpaquePointer, pedestrians: V12PedestrianSimulation?)
        -> V12PedestrianSimulation.CrossingRecovery {
        func replace(_ segments: [V12PedestrianSimulation.CrossingSegment]) -> Bool {
            let corridors = segments.map {
                NYCTrafficCrossingSegment(ax: $0.ax, az: $0.az, bx: $0.bx, bz: $0.bz)
            }
            return corridors.withUnsafeBufferPointer {
                nyc_traffic_replace_crossings(traffic, $0.baseAddress, UInt32($0.count)) != 0
            }
        }

        // Full routes take precedence, and every failed replacement retains
        // the previous native set before trying a partial-route recovery.
        let routes = pedestrians?.activeCrossingRoutes ?? []
        if replace(routes.map(V12PedestrianSimulation.CrossingSegment.init)) {
            return .init(accepted: true, corrected: 0, shortened: false)
        }
        guard let pedestrians else {
            return .init(accepted: false, corrected: 0, shortened: false)
        }
        return pedestrians.recoverMixedCrossings(
            available: {
                nyc_traffic_crossing_available(traffic, $0.ax, $0.az, $0.bx, $0.bz) != 0
            },
            curbClear: { nyc_traffic_curb_clear(traffic, $0, $1) != 0 },
            renew: replace)
    }

    static func enter(traffic: OpaquePointer, route: V12PedestrianRoute) -> Bool {
        nyc_traffic_try_crossing_entry(traffic, route.ax, route.az, route.bx, route.bz) != 0
    }
}
