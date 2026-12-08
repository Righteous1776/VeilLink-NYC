import Foundation

typealias Guide = V15TransitGuide

let stations: [Guide.Station] = [
    .init(lane: 2, position: SIMD2(0, 0)),
    .init(lane: 5, position: SIMD2(50, 0)),
    .init(lane: 7, position: SIMD2(100, 0)),
    .init(lane: 9, position: SIMD2(0, 100)),
    .init(lane: 11, position: SIMD2(100, 100))
]
let paths: [[Int]: [SIMD2<Double>]] = [
    [2, 5, 7]: [SIMD2(0, 0), SIMD2(50, 4), SIMD2(100, 0)],
    [7, 6, 2]: [SIMD2(100, 0), SIMD2(50, -4), SIMD2(0, 0)],
    [9, 11]: [SIMD2(0, 100), SIMD2(100, 100)],
    [11, 9]: [SIMD2(100, 100), SIMD2(0, 100)]
]
let data = Data("""
{"schema":"nyc-native-actors.v2","transitLines":[[11,9],[7,6,2],[9,11],[2,5,7]]}
""".utf8)
let guide = try Guide(actorIndex: data, stations: stations) { paths[$0] }
precondition(guide.services.map(\.id) == [2, 9])
precondition(guide.servedLanes == [2, 7, 9, 11])
let service = guide.services[0]
precondition(service.outbound.origin.lane == 2 && service.outbound.destination.lane == 7)
precondition(service.inbound.origin.lane == 7 && service.inbound.destination.lane == 2)
precondition(service.direction(reversed: false).points[1] == SIMD2(50, 4))
precondition(service.direction(reversed: true).points[1] == SIMD2(50, -4))
let nearReturn = guide.nearest(to: SIMD2(97, 4))
precondition(nearReturn?.serviceID == 2 && nearReturn?.reversed == true && nearReturn?.meters == 5)
let tie = guide.nearest(to: SIMD2(0, 50))
precondition(tie?.serviceID == 2 && tie?.reversed == false)
precondition(guide.nearest(to: SIMD2(.nan, 0)) == nil)
precondition(guide.nearest(to: SIMD2(1_000_001, 0)) == nil)

// Actual sampled length includes curvature; endpoint distances remain explicitly geometric.
precondition(abs(service.outbound.meters - 2 * hypot(50, 4)) < 0.000001)
precondition(guide.services[1].outbound.meters == 100)
let outward = guide.directJourney(from: SIMD2(-3, 4), to: SIMD2(103, 4))
precondition(outward?.service.id == 2 && outward?.reversed == false)
precondition(outward?.accessMeters == 5 && outward?.exitMeters == 5)
let returning = guide.directJourney(from: SIMD2(103, 4), to: SIMD2(-3, 4))
precondition(returning?.service.id == 2 && returning?.reversed == true)
let tieJourney = guide.directJourney(from: SIMD2(0, 50), to: SIMD2(100, 50))
precondition(tieJourney == nil) // No endpoint access saving at the exact midpoint.
precondition(guide.directJourney(from: SIMD2(-3, 4), to: SIMD2(103, 4), maximumAccess: 4) == nil)
precondition(guide.directJourney(from: .zero, to: .zero) == nil)
precondition(guide.directJourney(from: SIMD2(.nan, 0), to: SIMD2(100, 0)) == nil)
precondition(guide.directJourney(from: .zero, to: SIMD2(100, 0), maximumAccess: .infinity) == nil)
precondition(guide.directJourney(from: .zero, to: SIMD2(100, 0), maximumAccess: 0) == nil)
precondition(guide.directJourney(from: SIMD2(0, 0), to: SIMD2(100, 100))?.service.id == 9) // Equal access, shorter path.

let legacy = try Guide(actorIndex: Data("{}".utf8), stations: stations) { _ in
    fatalError("A legacy index without routes must not request a path")
}
precondition(legacy.services.isEmpty && legacy.servedLanes.isEmpty && legacy.nearest(to: .zero) == nil)
precondition(legacy.directJourney(from: .zero, to: SIMD2(100, 0)) == nil)

func reject(_ expected: Guide.Invalid, _ operation: () throws -> Guide) throws {
    do {
        _ = try operation()
        fatalError("Invalid transit data was accepted")
    } catch let error as Guide.Invalid {
        precondition(error == expected, "Expected \(expected), received \(error)")
    }
}

try reject(.serviceCount) { try Guide(legs: [], stations: stations) { paths[$0] } }
try reject(.serviceCount) { try Guide(legs: [[2, 5, 7]], stations: stations) { paths[$0] } }
try reject(.station) { try Guide(legs: [[2, 7], [7, 2]], stations: stations + [stations[0]]) { paths[$0] } }
try reject(.endpoints) { try Guide(legs: [[2, 7], [7, 8]], stations: stations) { paths[$0] } }
try reject(.endpoints) {
    try Guide(legs: [[2, 9, 7], [7, 2], [9, 11], [11, 9]], stations: stations) { _ in [.zero, SIMD2(3, 4)] }
}
try reject(.leg) { try Guide(legs: [[2, 5, 5, 7], [7, 2]], stations: stations) { paths[$0] } }
try reject(.path) { try Guide(legs: [[2, 7], [7, 2]], stations: stations) { paths[$0] } }
try reject(.path) { try Guide(legs: [[2, 7], [7, 2]], stations: stations) { _ in [.zero, SIMD2(.infinity, 0)] } }
do {
    _ = try Guide(actorIndex: Data(#"{"transitLines":"bad"}"#.utf8), stations: stations) { paths[$0] }
    fatalError("Malformed line metadata was accepted")
} catch is DecodingError {}
print("V15 transit guide: directed geometry, active stop membership, nearest station, legacy and malformed data PASS")
