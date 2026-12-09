import Foundation

enum V15WalkFault: Error, Equatable {
    case missingSource
    case invalidManifest
    case incompatibleSource
    case invalidGeometry
    case invalidLink
    case budget
    case cancelled
    case noEndpoint
    case disconnected
    case searchLimit
    case outputLimit
}

struct V15WalkLimits: Equatable {
    var segments = 500_000
    var links = 2_000_000
    var memberships = 2_000_000
    var estimatedBytes = 96 * 1024 * 1024
    var visits = 60_000
    var queue = 180_000
    var candidates = 12
    var snap = 25.0
    var meters = 12_000.0
    var points = 12_000
    var crossingPenalty = 0.0

    var valid: Bool {
        (2...500_000).contains(segments) &&
        (1...2_000_000).contains(links) &&
        (1...2_000_000).contains(memberships) &&
        (1...96 * 1024 * 1024).contains(estimatedBytes) &&
        (1...60_000).contains(visits) &&
        (1...180_000).contains(queue) &&
        (1...32).contains(candidates) &&
        snap.isFinite && (0...50).contains(snap) &&
        meters.isFinite && (1...30_000).contains(meters) &&
        (2...24_000).contains(points) &&
        crossingPenalty.isFinite && (0...500).contains(crossingPenalty)
    }
}

final class V15WalkCancellation {
    private let lock = NSLock()
    private var value = false

    func cancel() {
        lock.lock()
        value = true
        lock.unlock()
    }

    var cancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func check() throws {
        if cancelled {
            throw V15WalkFault.cancelled
        }
    }
}

struct V15WalkSegment: Equatable {
    enum Kind: Int {
        case connector = 0
        case sidewalk = 1
        case crossing = 2
    }
    let a: SIMD2<Double>
    let b: SIMD2<Double>
    let length: Double
    let kind: Kind
    let linkStart: Int
    let linkCount: Int

    func point(_ fraction: Double) -> SIMD2<Double> {
        a + (b - a) * fraction
    }

    func project(_ point: SIMD2<Double>) -> (Double, SIMD2<Double>, Double) {
        let vector = b - a
        let offset = point - a
        let fraction = max(0, min(1, (vector.x * offset.x + vector.y * offset.y) / (length * length)))
        let projected = self.point(fraction)
        return (fraction, projected, V15TransitGuide.distance(point, projected))
    }
}

struct V15WalkSnap: Equatable {
    let segment: Int
    let fraction: Double
    let point: SIMD2<Double>
    let distance: Double
}

struct V15WalkGraphStats: Equatable {
    let segments: Int
    let links: Int
    let memberships: Int
    let cells: Int
    let crossings: Int
    let estimatedBytes: Int
}

/// The original directed tracks remain the sole topology authority. No
/// nearest-node shortcut may introduce an intersection or a crossing.
final class V15WalkGraph {
    private struct Cell: Hashable {
        let x: Int
        let z: Int

        init(_ point: SIMD2<Double>) {
            x = Int(floor(point.x / 64))
            z = Int(floor(point.y / 64))
        }

        init(x: Int, z: Int) {
            self.x = x
            self.z = z
        }
    }

    let segments: [V15WalkSegment]
    private let links: [Int32]
    private let buckets: [Cell: [Int32]]
    let stats: V15WalkGraphStats
    let limits: V15WalkLimits

    init(rows: [[Double]], schema: Int, limits: V15WalkLimits = .init(),
         cancellation: V15WalkCancellation? = nil) throws {
        guard limits.valid, schema == 1 || schema == 2 else {
            throw V15WalkFault.incompatibleSource
        }
        guard (2...limits.segments).contains(rows.count) else {
            throw V15WalkFault.budget
        }
        var segments: [V15WalkSegment] = []
        var links: [Int32] = []
        var buckets: [Cell: [Int32]] = [:]
        var memberships = 0
        var crossings = 0
        segments.reserveCapacity(rows.count)
        for (id, row) in rows.enumerated() {
            if id % 256 == 0 {
                try cancellation?.check()
            }
            guard (6...512).contains(row.count),
                  row.prefix(4).allSatisfy({ $0.isFinite && abs($0) <= 1_000_000 }),
                  row[4] == 0 || row[4] == 1 || row[4] == 2,
                  let kind = V15WalkSegment.Kind(rawValue: Int(row[4])),
                  schema != 1 || kind != .crossing else {
                throw V15WalkFault.invalidGeometry
            }
            let a = SIMD2(row[0], row[1])
            let b = SIMD2(row[2], row[3])
            let length = V15TransitGuide.distance(a, b)
            guard length >= 0.009, length <= 10_000,
                  kind != .crossing || length <= 64 else {
                throw V15WalkFault.invalidGeometry
            }
            if kind == .crossing {
                crossings += 1
            }
            let start = links.count
            var local = Set<Int>()
            for raw in row.dropFirst(5) {
                guard raw.isFinite, raw >= 0, raw < Double(rows.count),
                      raw.rounded() == raw else {
                    throw V15WalkFault.invalidLink
                }
                let target = Int(raw)
                let next = rows[target]
                guard target != id, next.count >= 4,
                      next[0].isFinite, next[1].isFinite,
                      V15TransitGuide.distance(b, SIMD2(next[0], next[1])) <= 0.05 else {
                    throw V15WalkFault.invalidLink
                }
                if local.insert(target).inserted {
                    guard links.count < limits.links else {
                        throw V15WalkFault.budget
                    }
                    links.append(Int32(target))
                }
            }
            let segment = V15WalkSegment(a: a, b: b, length: length, kind: kind,
                                         linkStart: start, linkCount: links.count - start)
            segments.append(segment)
            // Only authored spawnable sidewalks are eligible as access
            // anchors. Crossings and connector tracks are traversable links.
            if kind == .sidewalk {
                let steps = max(1, Int(ceil(length / 32)))
                var cells = Set<Cell>()
                for step in 0...steps {
                    cells.insert(Cell(segment.point(Double(step) / Double(steps))))
                }
                for cell in cells {
                    guard memberships < limits.memberships else {
                        throw V15WalkFault.budget
                    }
                    buckets[cell, default: []].append(Int32(id))
                    memberships += 1
                }
            }
            if id % 256 == 0,
               Self.estimate(segments.count, links.count, memberships, buckets.count) > limits.estimatedBytes {
                throw V15WalkFault.budget
            }
        }
        try cancellation?.check()
        let bytes = Self.estimate(segments.count, links.count, memberships, buckets.count)
        guard bytes <= limits.estimatedBytes else {
            throw V15WalkFault.budget
        }
        self.segments = segments
        self.links = links
        self.buckets = buckets
        self.limits = limits
        stats = .init(segments: segments.count, links: links.count,
                      memberships: memberships, cells: buckets.count,
                      crossings: crossings, estimatedBytes: bytes)
    }

    private static func estimate(_ segments: Int, _ links: Int, _ memberships: Int, _ cells: Int) -> Int {
        // Planning model only; decoder temporaries and RSS are not covered.
        segments * (MemoryLayout<V15WalkSegment>.stride + 16) +
        links * 8 + memberships * 8 + cells * 128
    }

    func neighbors(of id: Int) -> ArraySlice<Int32> {
        guard segments.indices.contains(id) else {
            return links[0..<0]
        }
        let row = segments[id]
        return links[row.linkStart..<(row.linkStart + row.linkCount)]
    }

    func snaps(to point: SIMD2<Double>, limits: V15WalkLimits,
               cancellation: V15WalkCancellation? = nil) throws -> [V15WalkSnap] {
        guard V15JourneyNetwork.valid(point), limits.valid else {
            throw V15WalkFault.noEndpoint
        }
        try cancellation?.check()
        let radius = limits.snap + 32
        let lower = Cell(point - SIMD2(repeating: radius))
        let upper = Cell(point + SIMD2(repeating: radius))
        var seen = Set<Int32>()
        var output: [V15WalkSnap] = []
        for z in lower.z...upper.z {
            for x in lower.x...upper.x {
                guard let candidates = buckets[Cell(x: x, z: z)] else {
                    continue
                }
                for raw in candidates {
                    guard seen.insert(raw).inserted else {
                        continue
                    }
                    if seen.count % 256 == 0 {
                        try cancellation?.check()
                    }
                    guard seen.count <= limits.visits else {
                        throw V15WalkFault.searchLimit
                    }
                    let id = Int(raw)
                    let projected = segments[id].project(point)
                    guard projected.2 <= limits.snap else {
                        continue
                    }
                    let candidate = V15WalkSnap(segment: id, fraction: projected.0,
                                                point: projected.1, distance: projected.2)
                    let insertion = output.firstIndex {
                        $0.distance > candidate.distance ||
                        ($0.distance == candidate.distance && $0.segment > candidate.segment)
                    } ?? output.count
                    if insertion < limits.candidates {
                        output.insert(candidate, at: insertion)
                        if output.count > limits.candidates {
                            output.removeLast()
                        }
                    }
                }
            }
        }
        return output
    }
}

struct V15WalkRoute: Equatable {
    struct Section: Equatable {
        let segment: Int
        let kind: V15WalkSegment.Kind
        let a: SIMD2<Double>
        let b: SIMD2<Double>
        let meters: Double
    }
    let from: SIMD2<Double>
    let to: SIMD2<Double>
    let start: V15WalkSnap
    let end: V15WalkSnap
    let sections: [Section]
    let networkMeters: Double
    let junctionMeters: Double
    let crossingCount: Int
    let visited: Int
    let selectionCost: Double

    var connectorMeters: Double {
        start.distance + end.distance
    }

    var totalEstimate: Double {
        networkMeters + connectorMeters
    }

    var points: [SIMD2<Double>] {
        var result = [start.point]
        for section in sections {
            if result.last != section.a {
                result.append(section.a)
            }
            if result.last != section.b {
                result.append(section.b)
            }
        }
        return result
    }

    var valid: Bool {
        guard V15JourneyNetwork.valid(from), V15JourneyNetwork.valid(to),
              V15JourneyNetwork.valid(start.point), V15JourneyNetwork.valid(end.point),
              (0...1).contains(start.fraction), (0...1).contains(end.fraction),
              start.distance.isFinite, end.distance.isFinite,
              start.distance >= 0, end.distance >= 0,
              abs(V15TransitGuide.distance(from, start.point) - start.distance) < 0.001,
              abs(V15TransitGuide.distance(to, end.point) - end.distance) < 0.001,
              networkMeters.isFinite, networkMeters >= 0,
              junctionMeters.isFinite, junctionMeters >= 0,
              selectionCost.isFinite, selectionCost >= 0,
              (0...60_000).contains(visited),
              !sections.isEmpty, sections.count <= 24_000,
              sections.first?.segment == start.segment,
              sections.last?.segment == end.segment,
              sections.first?.a == start.point, sections.last?.b == end.point else {
            return false
        }
        var meters = 0.0
        var gaps = 0.0
        var count = 0
        var previous: SIMD2<Double>?
        for section in sections {
            guard section.segment >= 0,
                  V15JourneyNetwork.valid(section.a), V15JourneyNetwork.valid(section.b),
                  section.meters.isFinite, section.meters >= 0,
                  abs(V15TransitGuide.distance(section.a, section.b) - section.meters) < 0.001 else {
                return false
            }
            if let previous {
                let gap = V15TransitGuide.distance(previous, section.a)
                guard gap <= 0.050001 else {
                    return false
                }
                gaps += gap
            }
            meters += section.meters
            if section.kind == .crossing && section.meters > 0 {
                count += 1
            }
            previous = section.b
        }
        return abs(gaps - junctionMeters) < 0.001 &&
               abs(meters + gaps - networkMeters) < 0.001 &&
               count == crossingCount
    }
}

private struct V15WalkHeap {
    struct Item {
        let id: Int
        let cost: Double

        func before(_ other: Self) -> Bool {
            cost < other.cost || (cost == other.cost && id < other.id)
        }
    }
    private var items: [Item] = []
    var count: Int { items.count }

    mutating func push(_ value: Item) {
        items.append(value)
        var index = items.count - 1
        while index > 0 {
            let parent = (index - 1) / 2
            guard items[index].before(items[parent]) else {
                break
            }
            items.swapAt(index, parent)
            index = parent
        }
    }

    mutating func pop() -> Item? {
        guard !items.isEmpty else {
            return nil
        }
        if items.count == 1 {
            return items.removeLast()
        }
        let first = items[0]
        items[0] = items.removeLast()
        var index = 0
        while index * 2 + 1 < items.count {
            let left = index * 2 + 1
            let right = left + 1
            let child = right < items.count && items[right].before(items[left]) ? right : left
            guard items[child].before(items[index]) else {
                break
            }
            items.swapAt(index, child)
            index = child
        }
        return first
    }
}

extension V15WalkGraph {
    private struct Trace {
        let cost: Double
        let distance: Double
        let previous: Int?
        let root: V15WalkSnap
    }

    private struct Finish {
        let root: V15WalkSnap
        let end: V15WalkSnap
        let previous: Int?
        let cost: Double
        let distance: Double
    }

    func route(from: SIMD2<Double>, to: SIMD2<Double>,
               limits requested: V15WalkLimits? = nil,
               cancellation: V15WalkCancellation? = nil) throws -> V15WalkRoute {
        let limits = requested ?? self.limits
        guard limits.valid, V15JourneyNetwork.valid(from), V15JourneyNetwork.valid(to) else {
            throw V15WalkFault.noEndpoint
        }
        let starts = try snaps(to: from, limits: limits, cancellation: cancellation)
        let ends = try snaps(to: to, limits: limits, cancellation: cancellation)
        guard !starts.isEmpty, !ends.isEmpty else {
            throw V15WalkFault.noEndpoint
        }
        let endByID = Dictionary(uniqueKeysWithValues: ends.map { ($0.segment, $0) })
        var heap = V15WalkHeap()
        var traces: [Int: Trace] = [:]
        var finish: Finish?
        var visited = 0
        var relaxations = 0

        func better(_ value: Finish) -> Bool {
            guard let current = finish else {
                return true
            }
            if value.cost != current.cost {
                return value.cost < current.cost
            }
            if value.distance != current.distance {
                return value.distance < current.distance
            }
            if value.root.segment != current.root.segment {
                return value.root.segment < current.root.segment
            }
            return value.end.segment < current.end.segment
        }

        func consider(_ value: Finish) {
            if value.distance <= limits.meters && better(value) {
                finish = value
            }
        }

        func enqueue(_ id: Int, _ trace: Trace) throws {
            guard trace.distance <= limits.meters else {
                return
            }
            if let existing = traces[id], existing.cost <= trace.cost {
                return
            }
            guard heap.count < limits.queue,
                  traces[id] != nil || traces.count < limits.queue else {
                throw V15WalkFault.searchLimit
            }
            traces[id] = trace
            heap.push(.init(id: id, cost: trace.cost))
        }

        // Partial-track endpoints retain directionality.
        for start in starts {
            let row = segments[start.segment]
            if let end = endByID[start.segment], end.fraction >= start.fraction {
                let total = start.distance + (end.fraction - start.fraction) * row.length + end.distance
                consider(.init(root: start, end: end, previous: nil, cost: total, distance: total))
            }
            let distance = (1 - start.fraction) * row.length + start.distance
            try enqueue(start.segment, .init(cost: distance, distance: distance,
                                             previous: nil, root: start))
        }
        while let item = heap.pop() {
            if let finish, item.cost > finish.cost {
                break
            }
            guard let trace = traces[item.id], trace.cost == item.cost else {
                continue
            }
            visited += 1
            guard visited <= limits.visits else {
                throw V15WalkFault.searchLimit
            }
            if visited % 128 == 0 {
                try cancellation?.check()
            }
            let current = segments[item.id]
            for raw in neighbors(of: item.id) {
                relaxations += 1
                if relaxations % 256 == 0 {
                    try cancellation?.check()
                }
                guard relaxations <= limits.queue * 4 else {
                    throw V15WalkFault.searchLimit
                }
                let id = Int(raw)
                let next = segments[id]
                let gap = V15TransitGuide.distance(current.b, next.a)
                if let end = endByID[id] {
                    let partial = next.length * end.fraction
                    let distance = trace.distance + gap + partial + end.distance
                    let cost = trace.cost + gap + partial + end.distance
                    consider(.init(root: trace.root, end: end, previous: item.id,
                                   cost: cost, distance: distance))
                }
                let physical = gap + next.length
                let penalty = next.kind == .crossing ? limits.crossingPenalty : 0
                try enqueue(id, .init(cost: trace.cost + physical + penalty,
                                      distance: trace.distance + physical,
                                      previous: item.id, root: trace.root))
            }
        }
        try cancellation?.check()
        guard let finish else {
            throw V15WalkFault.disconnected
        }
        var ids: [Int] = []
        var cursor = finish.previous
        var seen = Set<Int>()
        while let id = cursor {
            guard seen.insert(id).inserted, ids.count < limits.points,
                  let trace = traces[id], trace.root == finish.root else {
                throw V15WalkFault.outputLimit
            }
            ids.append(id)
            cursor = trace.previous
        }
        ids.reverse()
        ids.append(finish.end.segment)
        guard ids.first == finish.root.segment, ids.count <= limits.points else {
            throw V15WalkFault.outputLimit
        }
        var sections: [V15WalkRoute.Section] = []
        var length = 0.0
        var junction = 0.0
        var crossings = 0
        for (index, id) in ids.enumerated() {
            let segment = segments[id]
            let a = index == 0 ? finish.root.point : segment.a
            let b = index == ids.count - 1 ? finish.end.point : segment.b
            if let previous = sections.last {
                guard neighbors(of: previous.segment).contains(Int32(id)) else {
                    throw V15WalkFault.invalidLink
                }
                junction += V15TransitGuide.distance(previous.b, a)
            }
            let meters = V15TransitGuide.distance(a, b)
            length += meters
            if segment.kind == .crossing && meters > 0 {
                crossings += 1
            }
            sections.append(.init(segment: id, kind: segment.kind, a: a, b: b, meters: meters))
        }
        let result = V15WalkRoute(from: from, to: to, start: finish.root, end: finish.end,
                                  sections: sections, networkMeters: length + junction,
                                  junctionMeters: junction, crossingCount: crossings,
                                  visited: visited, selectionCost: finish.cost)
        guard result.valid, result.points.count <= limits.points,
              result.totalEstimate <= limits.meters + 0.001 else {
            throw V15WalkFault.outputLimit
        }
        return result
    }
}
