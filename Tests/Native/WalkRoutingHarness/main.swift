import Foundation

func near(_ lhs: Double, _ rhs: Double, tolerance: Double = 0.001) {
    precondition(abs(lhs - rhs) <= tolerance, "\(lhs) != \(rhs)")
}

func expect(_ fault: V15WalkFault, _ body: () throws -> Void) {
    do {
        try body()
        fatalError("Expected \(fault)")
    } catch let actual as V15WalkFault {
        precondition(actual == fault, "\(actual) != \(fault)")
    } catch {
        fatalError("Unexpected \(error)")
    }
}

// Two directions are separate authored tracks, not inferred edges.
let loop: [[Double]] = [
    [0, 0, 100, 0, 1, 1],
    [100, 0, 100, 20, 2, 2],
    [100, 20, 0, 20, 1, 3],
    [0, 20, 0, 0, 2, 0]
]
let graph = try V15WalkGraph(rows: loop, schema: 2)
precondition(graph.stats.segments == 4)
precondition(graph.stats.links == 4)
precondition(graph.stats.crossings == 2)
precondition(graph.stats.estimatedBytes > 0)
precondition(graph.neighbors(of: 0) == [Int32(1)][...])
precondition(graph.neighbors(of: -1).isEmpty)

var strict = V15WalkLimits()
strict.snap = 2
let direct = try graph.route(from: SIMD2(10, 0), to: SIMD2(90, 0), limits: strict)
precondition(direct.valid && direct.sections.count == 1)
near(direct.networkMeters, 80)
near(direct.connectorMeters, 0)
precondition(direct.crossingCount == 0)

let reverse = try graph.route(from: SIMD2(90, 0), to: SIMD2(10, 0), limits: strict)
precondition(reverse.valid)
precondition(reverse.sections.map(\.segment) == [0, 1, 2, 3, 0])
near(reverse.networkMeters, 160)
precondition(reverse.crossingCount == 2)

let transfer = try graph.route(from: SIMD2(80, 0), to: SIMD2(80, 20), limits: strict)
precondition(transfer.valid)
precondition(transfer.sections.map(\.segment) == [0, 1, 2])
near(transfer.networkMeters, 60)
precondition(transfer.crossingCount == 1)

let offset = try graph.route(from: SIMD2(10, -1), to: SIMD2(90, -1), limits: strict)
near(offset.networkMeters, 80)
near(offset.connectorMeters, 2)
near(offset.totalEstimate, 82)

// Full-map framing includes route bends and the original off-network endpoints.
let reverseBounds = V15JourneyBounds(points: reverse.points + [reverse.from, reverse.to])
precondition(reverseBounds?.center == SIMD2(50, 10))
precondition(reverseBounds?.width == 100 && reverseBounds?.height == 20)
let offsetBounds = V15JourneyBounds(points: offset.points + [offset.from, offset.to])
precondition(offsetBounds?.center == SIMD2(50, -0.5))
precondition(offsetBounds?.width == 80 && offsetBounds?.height == 1)
precondition(V15JourneyBounds(points: []) == nil)
precondition(V15JourneyBounds(points: [.zero, SIMD2(Double.nan, 0)]) == nil)

let zero = try graph.route(from: SIMD2(25, 0), to: SIMD2(25, 0), limits: strict)
near(zero.networkMeters, 0)
precondition(zero.valid)

expect(.noEndpoint) {
    _ = try graph.route(from: SIMD2(100, 10), to: SIMD2(80, 20), limits: strict)
}
expect(.noEndpoint) {
    _ = try graph.route(from: SIMD2(Double.nan, 0), to: SIMD2(80, 20))
}
expect(.invalidGeometry) {
    _ = try V15WalkGraph(rows: loop, schema: 1)
}
var corrupt = loop
corrupt[0][5] = 2
expect(.invalidLink) {
    _ = try V15WalkGraph(rows: corrupt, schema: 2)
}
corrupt = loop
corrupt[0][5] = -1
expect(.invalidLink) {
    _ = try V15WalkGraph(rows: corrupt, schema: 2)
}
corrupt = loop
corrupt[0][5] = 0.5
expect(.invalidLink) {
    _ = try V15WalkGraph(rows: corrupt, schema: 2)
}
corrupt = loop
corrupt[0][5] = 0
expect(.invalidLink) {
    _ = try V15WalkGraph(rows: corrupt, schema: 2)
}
corrupt = loop
corrupt[0][0] = Double.infinity
expect(.invalidGeometry) {
    _ = try V15WalkGraph(rows: corrupt, schema: 2)
}
corrupt = loop
corrupt[0][4] = 3
expect(.invalidGeometry) {
    _ = try V15WalkGraph(rows: corrupt, schema: 2)
}
corrupt = loop
corrupt[0].removeLast()
expect(.invalidGeometry) {
    _ = try V15WalkGraph(rows: corrupt, schema: 2)
}

let disconnectedRows: [[Double]] = [
    [0, 0, 100, 0, 1, 1],
    [100, 0, 0, 0, 1, 0],
    [0, 10, 100, 10, 1, 3],
    [100, 10, 0, 10, 1, 2]
]
let disconnected = try V15WalkGraph(rows: disconnectedRows, schema: 1)
expect(.disconnected) {
    _ = try disconnected.route(from: SIMD2(20, 0), to: SIMD2(80, 10), limits: strict)
}

let choiceRows: [[Double]] = [
    [0, 0, 100, 0, 1, 1, 2],
    [100, 0, 120, 0, 2, 4],
    [100, 0, 110, 15, 0, 3],
    [110, 15, 120, 0, 0, 4],
    [120, 0, 220, 0, 1, 5],
    [220, 0, 0, 0, 0, 0]
]
let choice = try V15WalkGraph(rows: choiceRows, schema: 2)
let shortest = try choice.route(from: SIMD2(90, 0), to: SIMD2(130, 0), limits: strict)
precondition(shortest.crossingCount == 1)
near(shortest.networkMeters, 40)
var prefer = strict
prefer.crossingPenalty = 75
let fewer = try choice.route(from: SIMD2(90, 0), to: SIMD2(130, 0), limits: prefer)
precondition(fewer.crossingCount == 0)
precondition(fewer.sections.map(\.segment) == [0, 2, 3, 4])
precondition(fewer.networkMeters > shortest.networkMeters)
precondition(fewer.selectionCost < shortest.selectionCost + 75)

var bounded = strict
bounded.estimatedBytes = 1
expect(.budget) {
    _ = try V15WalkGraph(rows: loop, schema: 2, limits: bounded)
}
bounded = strict
bounded.links = 1
expect(.budget) {
    _ = try V15WalkGraph(rows: loop, schema: 2, limits: bounded)
}
bounded = strict
bounded.memberships = 1
expect(.budget) {
    _ = try V15WalkGraph(rows: loop, schema: 2, limits: bounded)
}
let cancelled = V15WalkCancellation()
cancelled.cancel()
expect(.cancelled) {
    _ = try V15WalkGraph(rows: loop, schema: 2, cancellation: cancelled)
}
expect(.cancelled) {
    _ = try graph.route(from: SIMD2(10, 0), to: SIMD2(90, 0),
                        limits: strict, cancellation: cancelled)
}
bounded = strict
bounded.meters = 10
expect(.disconnected) {
    _ = try graph.route(from: SIMD2(10, 0), to: SIMD2(90, 0), limits: bounded)
}
bounded = strict
bounded.points = 2
expect(.outputLimit) {
    _ = try graph.route(from: SIMD2(80, 0), to: SIMD2(80, 20), limits: bounded)
}

// Source receipt and schema validation precede graph construction.
let payload = try JSONEncoder().encode(loop)
let digest = String(repeating: "a", count: 64)
func index(_ schema: String = "nyc-native-pedestrians.v2",
           count: Int = 4, bytes: Int? = nil,
           hash: String = String(repeating: "a", count: 64)) throws -> Data {
    try JSONSerialization.data(withJSONObject: [
        "pedestrians": ["schema": schema, "count": count,
                        "bytes": bytes ?? payload.count, "sha256": hash]
    ])
}
let receipt = try index()
let parsed = try V15WalkAsset.manifest(index: receipt)
precondition(parsed.count == 4 && parsed.version == 2)
let decoded = try V15WalkAsset.decode(index: receipt, payload: payload, digest: {
    precondition($0 == payload)
    return digest
})
precondition(decoded.stats == graph.stats)
expect(.missingSource) {
    _ = try V15WalkAsset.manifest(index: Data("{}".utf8))
}
expect(.invalidManifest) {
    _ = try V15WalkAsset.manifest(index: Data("[]".utf8))
}
expect(.invalidManifest) {
    _ = try V15WalkAsset.manifest(index: index(hash: "bad"))
}
expect(.invalidManifest) {
    _ = try V15WalkAsset.manifest(index: index("unknown"))
}
expect(.incompatibleSource) {
    _ = try V15WalkAsset.decode(index: index(count: 3), payload: payload, digest: { _ in digest })
}
expect(.incompatibleSource) {
    _ = try V15WalkAsset.decode(index: index(bytes: payload.count + 1),
                                payload: payload, digest: { _ in digest })
}
expect(.incompatibleSource) {
    _ = try V15WalkAsset.decode(index: receipt, payload: payload, digest: { _ in "wrong" })
}
expect(.cancelled) {
    _ = try V15WalkAsset.decode(index: receipt, payload: payload, digest: { _ in digest },
                                cancellation: cancelled)
}

// A journey may have a verified route, a zero-length transfer, or an
// unavailable access section; partial results never invent a total.
typealias Guide = V15TransitGuide
let stations: [Guide.Station] = [
    .init(lane: 1, position: SIMD2(90, 0)),
    .init(lane: 2, position: SIMD2(80, 20)),
    .init(lane: 3, position: SIMD2(80, 20)),
    .init(lane: 4, position: SIMD2(20, 20))
]
let positions = Dictionary(uniqueKeysWithValues: stations.map { ($0.lane, $0.position) })
let guide = try Guide(legs: [[1,2],[2,1],[3,4],[4,3]], stations: stations) {
    guard let first = $0.first, let last = $0.last,
          let a = positions[first], let b = positions[last] else { return nil }
    return [a,b]
}
let legs = V15JourneyNetwork(guide).legs.filter { !$0.id.reversed }
let plan = V15JourneyPlan(from: SIMD2(10,0), to: SIMD2(10,20), legs: legs,
                          access: 80, transfers: [0], exit: 10)
precondition(plan.valid)
let itinerary = try V15WalkItinerary.build(journey: plan, graph: graph,
                                            avoidCrossings: false, limits: strict)
precondition(itinerary.valid && itinerary.allRouted && itinerary.routedCount == 3)
precondition(itinerary.access[1].outcome == .sameLocation)
near(itinerary.networkMeters!, 90)
near(itinerary.connectorMeters!, 0)
precondition(itinerary.matches(plan))
let incomplete = V15JourneyPlan(from: SIMD2(10,-40), to: plan.to, legs: legs,
                                access: hypot(80,40), transfers: [0], exit: 10)
precondition(incomplete.valid)
let partial = try V15WalkItinerary.build(journey: incomplete, graph: graph,
                                        avoidCrossings: true, limits: strict)
precondition(partial.valid && !partial.allRouted && partial.routedCount == 2)
precondition(partial.totalAccessEstimate == nil)
precondition(partial.crossingCount == nil)
precondition(!partial.matches(plan))
if case .unavailable(.noEndpoint) = partial.access[0].outcome {} else {
    fatalError("Missing sidewalk was presented as routed")
}
expect(.cancelled) {
    _ = try V15WalkItinerary.build(journey: plan, graph: graph,
                                    avoidCrossings: false, cancellation: cancelled)
}

// Deterministic sampled partial routes, including negative coordinates.
let longRows: [[Double]] = [
    [-400, -100, 400, -100, 1, 1],
    [400, -100, -400, -100, 1, 0]
]
let long = try V15WalkGraph(rows: longRows, schema: 1)
for offset in stride(from: -390, through: 350, by: 10) {
    let a = SIMD2(Double(offset), -100)
    let b = SIMD2(Double(offset + 40), -100)
    let forward = try long.route(from: a, to: b, limits: strict)
    let backward = try long.route(from: b, to: a, limits: strict)
    near(forward.networkMeters, 40)
    near(backward.networkMeters, 40)
    precondition(forward.valid && backward.valid)
}
print("V15 offline sidewalk graph, manifest, directed routing, crossing preference, bounded search, partial itinerary PASS")
