import Foundation

struct V15GalleryTimingReport: Equatable {
    let sampleCount: Int
    let averageMilliseconds: Double
    let p95Milliseconds: Double
    let maximumMilliseconds: Double
    let delayedFrames: Int
    let completedFrames: Int
    let rejectedFrames: Int
    let simulationTick: UInt64
    let latestRenderedTick: UInt64?
    let touchSamples: Int
    let controllerSamples: Int
    let neutralSamples: Int
    var renderLag: UInt64? {
        guard let latestRenderedTick, simulationTick >= latestRenderedTick else { return nil }
        return simulationTick - latestRenderedTick
    }
    var estimatedPulseRate: Double? {
        averageMilliseconds > 0 ? 1000 / averageMilliseconds : nil
    }
}

struct V15GalleryDiagnostics {
    static let window = 120
    private var intervals: [Double] = []
    private var previous: Double?
    private var lastPublish: Double?
    private var lastTick: UInt64 = 0
    private var latestRenderedTick: UInt64?
    private var completed = 0
    private var rejected = 0
    private var touch = 0
    private var controller = 0
    private var neutral = 0

    mutating func pulse(now: Double, tick: UInt64, owner: V15GalleryInputOwner) {
        guard now.isFinite, now >= 0, tick >= lastTick else { return }
        if let previous {
            guard now >= previous else { return }
            let delta = now - previous
            if delta > 0 && delta <= 2 {
                intervals.append(delta * 1000)
                if intervals.count > Self.window {
                    intervals.removeFirst(intervals.count - Self.window)
                }
            }
        }
        previous = now
        lastTick = tick
        switch owner {
        case .touch: touch = min(1_000_000, touch + 1)
        case .controller: controller = min(1_000_000, controller + 1)
        case .none: neutral = min(1_000_000, neutral + 1)
        }
    }

    mutating func receipt(_ value: V15GalleryFrameReceipt, accepted: Bool) {
        if accepted && value.completed {
            completed = min(1_000_000, completed + 1)
            latestRenderedTick = max(latestRenderedTick ?? 0, value.simulationTick)
        } else {
            rejected = min(1_000_000, rejected + 1)
        }
    }

    func report() -> V15GalleryTimingReport {
        let sorted = intervals.sorted()
        let p95Index = max(0, Int(ceil(Double(sorted.count) * 0.95)) - 1)
        let mean = sorted.isEmpty ? 0 : sorted.reduce(0,+) / Double(sorted.count)
        return .init(sampleCount: sorted.count, averageMilliseconds: mean,
                     p95Milliseconds: sorted.isEmpty ? 0 : sorted[p95Index],
                     maximumMilliseconds: sorted.last ?? 0,
                     delayedFrames: sorted.filter { $0 > 50 }.count,
                     completedFrames: completed, rejectedFrames: rejected,
                     simulationTick: lastTick, latestRenderedTick: latestRenderedTick,
                     touchSamples: touch, controllerSamples: controller, neutralSamples: neutral)
    }

    mutating func publish(now: Double, force: Bool = false) -> V15GalleryTimingReport? {
        guard now.isFinite, now >= 0 else { return nil }
        if let lastPublish {
            guard now >= lastPublish else { return nil }
            if !force && now - lastPublish < 1 { return nil }
        }
        lastPublish = now
        return report()
    }

    mutating func reset() {
        intervals.removeAll(keepingCapacity: true)
        previous = nil
        lastPublish = nil
        lastTick = 0
        latestRenderedTick = nil
        completed = 0
        rejected = 0
        touch = 0
        controller = 0
        neutral = 0
    }
}

/// Each entry has its own GPU receipt lease.
struct V15GalleryRenderLease {
    private(set) var generation: UInt64 = 0
    private(set) var active = false
    private var ledger = V15GalleryFrameLedger()
    var ready: Bool { active && ledger.accepted != nil }

    mutating func begin(_ value: Bool) {
        generation &+= 1
        active = value
        ledger.reset()
    }

    mutating func accept(_ value: V15GalleryFrameReceipt, generation: UInt64) -> Bool {
        guard active, generation == self.generation else { return false }
        return ledger.consume(value)
    }
}
