import Foundation

/// Surveyed bare-earth profile for navigation only. Neither this type nor
/// its provider can install ground, authorize a crossing or move an actor.
/// Physical road/sidewalk/bridge layers remain owned by Batch 01.
struct V15JourneyElevationProfile: Equatable {
    enum Fault: Error, Equatable {
        case invalidPath
        case sampleBudget
        case invalidHeight
    }

    struct Sample: Equatable {
        let point: SIMD2<Double>
        let distance: Double
        let height: Double?
    }

    struct Metrics: Equatable {
        let horizontal: Double
        let covered: Double
        let ascent: Double
        let descent: Double
        let surfaceEstimate: Double
        let steepestAbsoluteGrade: Double?
        let gaps: Int

        var coverage: Double {
            horizontal > 0 ? min(1, covered / horizontal) : 0
        }

        var complete: Bool {
            gaps == 0 && horizontal > 0 && abs(horizontal - covered) <= 0.001
        }
    }

    let samples: [Sample]
    let metrics: Metrics
    let spacing: Double

    static func build(points: [SIMD2<Double>],
                      spacing: Double = 4,
                      maximumSamples: Int = 12_000,
                      cancellation: V15WalkCancellation? = nil,
                      height: (SIMD2<Double>) throws -> Double?) throws -> Self {
        guard (2...24_000).contains(points.count),
              spacing.isFinite, (1...16).contains(spacing),
              (2...24_000).contains(maximumSamples),
              points.allSatisfy(V15JourneyNetwork.valid) else {
            throw Fault.invalidPath
        }
        var samples: [Sample] = []
        var horizontal = 0.0
        var covered = 0.0
        var ascent = 0.0
        var descent = 0.0
        var surface = 0.0
        var maxGrade: Double?
        var gaps = 0

        func append(_ point: SIMD2<Double>, distance: Double) throws {
            guard samples.count < maximumSamples else {
                throw Fault.sampleBudget
            }
            if samples.count % 64 == 0 {
                try cancellation?.check()
            }
            let y = try height(point)
            if let y, !y.isFinite || abs(y) > 10_000 {
                throw Fault.invalidHeight
            }
            if let last = samples.last {
                let run = distance - last.distance
                if let oldY = last.height, let y, run > 0 {
                    let rise = y - oldY
                    covered += run
                    ascent += max(0, rise)
                    descent += max(0, -rise)
                    surface += hypot(run, rise)
                    let grade = abs(rise / run)
                    maxGrade = max(maxGrade ?? 0, grade)
                } else if run > 0 {
                    gaps += 1
                }
            }
            samples.append(.init(point: point, distance: distance, height: y))
        }

        try append(points[0], distance: 0)
        for index in 1..<points.count {
            let a = points[index - 1]
            let b = points[index]
            let length = V15TransitGuide.distance(a, b)
            guard length.isFinite, horizontal + length <= 100_000 else {
                throw Fault.invalidPath
            }
            if length <= 0.000001 {
                continue
            }
            let pieces = max(1, Int(ceil(length / spacing)))
            guard pieces <= maximumSamples - samples.count else {
                throw Fault.sampleBudget
            }
            for piece in 1...pieces {
                let fraction = Double(piece) / Double(pieces)
                let point = piece == pieces ? b : a + (b - a) * fraction
                try append(point, distance: horizontal + length * fraction)
            }
            horizontal += length
        }
        try cancellation?.check()
        guard horizontal > 0, samples.count >= 2 else {
            throw Fault.invalidPath
        }
        return .init(samples: samples,
                     metrics: .init(horizontal: horizontal, covered: covered,
                                    ascent: ascent, descent: descent,
                                    surfaceEstimate: surface,
                                    steepestAbsoluteGrade: maxGrade, gaps: gaps),
                     spacing: spacing)
    }
}

/// One optional surveyed profile for each existing planned ride and
/// routed walk. Unverified endpoint connectors are intentionally excluded.
struct V15JourneyElevationReport: Equatable {
    enum Segment: Equatable {
        case ride(Int)
        case walk(Int)
    }

    enum Outcome: Equatable {
        case profile(V15JourneyElevationProfile)
        case unavailable
        case budget
    }

    struct Row: Equatable, Identifiable {
        let id: Int
        let segment: Segment
        let outcome: Outcome
    }

    let rows: [Row]
    let datum: String
    let sourceSpacing: Int

    var completeProfiles: Int {
        rows.filter {
            if case .profile(let profile) = $0.outcome {
                return profile.metrics.complete
            }
            return false
        }.count
    }

    var totalSamples: Int {
        rows.reduce(0) { count, row in
            if case .profile(let profile) = row.outcome {
                return count + profile.samples.count
            }
            return count
        }
    }

    static func build(itinerary: V15WalkItinerary, sourceSpacing: Int,
                      maximumSamples: Int = 24_000,
                      cancellation: V15WalkCancellation? = nil,
                      height: (SIMD2<Double>) throws -> Double?) throws -> Self {
        guard itinerary.valid, [1, 2, 4, 8, 16].contains(sourceSpacing),
              (2...24_000).contains(maximumSamples) else {
            throw V15JourneyElevationProfile.Fault.invalidPath
        }
        var rows: [Row] = []
        var remaining = maximumSamples
        let spacing = max(4, Double(sourceSpacing))

        func profile(_ segment: Segment, _ points: [SIMD2<Double>]) throws {
            try cancellation?.check()
            let outcome: Outcome
            if remaining < 2 {
                outcome = .budget
            } else {
                do {
                    let result = try V15JourneyElevationProfile.build(
                        points: points, spacing: spacing,
                        maximumSamples: min(12_000, remaining),
                        cancellation: cancellation, height: height)
                    remaining -= result.samples.count
                    outcome = .profile(result)
                } catch V15WalkFault.cancelled {
                    throw V15WalkFault.cancelled
                } catch V15JourneyElevationProfile.Fault.sampleBudget {
                    outcome = .budget
                } catch {
                    outcome = .unavailable
                }
            }
            rows.append(.init(id: rows.count, segment: segment, outcome: outcome))
        }

        for access in itinerary.access {
            if case .routed(let route) = access.outcome, route.networkMeters > 0 {
                try profile(.walk(access.id), route.points)
            }
            if itinerary.journey.legs.indices.contains(access.id) {
                let ride = itinerary.journey.legs[access.id]
                try profile(.ride(access.id), ride.points)
            }
        }
        try cancellation?.check()
        return .init(rows: rows, datum: "NAVD88", sourceSpacing: sourceSpacing)
    }

    /// Same disk-backed atlas and authenticated tile decoder as the V15
    /// elevation map. No new terrain format and no zero-height fallback.
    static func load(itinerary: V15WalkItinerary, directory: URL,
                     cancellation: V15WalkCancellation? = nil) throws -> Self {
        let atlas = try V15ElevationAtlas(directory: directory, cacheTiles: 8)
        return try build(itinerary: itinerary, sourceSpacing: atlas.spacing,
                         cancellation: cancellation) { point in
            try atlas.height(x: point.x, z: point.y)
        }
    }
}
