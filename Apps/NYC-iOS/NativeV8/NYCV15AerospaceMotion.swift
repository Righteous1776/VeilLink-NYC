import Foundation

/// Civilian scenic mobility sandbox. These are fictional game tuning values,
/// not real vehicle performance, aircraft handling or spacecraft engineering.
/// Movement is expressed in game metres and display-equivalent km/h only.
enum V15AerospaceRide: String, CaseIterable, Codable, Identifiable {
    case baggageTractor = "baggage-tractor"
    case airliner = "narrowbody-airliner"
    case shuttle = "scifi-shuttle"
    case freighter = "scifi-freighter"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .baggageTractor: return "Baggage tractor"
        case .airliner: return "Civilian airliner"
        case .shuttle: return "Fictional shuttle"
        case .freighter: return "Fictional freighter"
        }
    }
    var chinese: String {
        switch self {
        case .baggageTractor: return "行李牵引车"
        case .airliner: return "民航客机"
        case .shuttle: return "科幻穿梭飞船"
        case .freighter: return "科幻货运飞船"
        }
    }
    var domain: V15AerospaceDomain {
        switch self {
        case .baggageTractor: return .campus
        case .airliner: return .sky
        case .shuttle, .freighter: return .fictionalSpace
        }
    }
    var tuning: V15AerospaceTuning {
        switch self {
        case .baggageTractor:
            return .init(maxDisplayKPH: 24, responseSeconds: 2.4, coastSeconds: 2.8,
                         stopSeconds: 0.8, laneResponseSeconds: 0.55, mapSpan: 180)
        case .airliner:
            return .init(maxDisplayKPH: 780, responseSeconds: 8.0, coastSeconds: 9.0,
                         stopSeconds: 3.0, laneResponseSeconds: 2.0, mapSpan: 12000)
        case .shuttle:
            return .init(maxDisplayKPH: 1800, responseSeconds: 4.5, coastSeconds: 6.0,
                         stopSeconds: 2.0, laneResponseSeconds: 1.2, mapSpan: 30000)
        case .freighter:
            return .init(maxDisplayKPH: 1080, responseSeconds: 11.0, coastSeconds: 12.0,
                         stopSeconds: 4.0, laneResponseSeconds: 3.2, mapSpan: 30000)
        }
    }
}

enum V15AerospaceDomain: String, Codable {
    case campus, sky, fictionalSpace
}

struct V15AerospaceTuning: Equatable {
    let maxDisplayKPH: Double
    let responseSeconds: Double
    let coastSeconds: Double
    let stopSeconds: Double
    let laneResponseSeconds: Double
    let mapSpan: Double

    var valid: Bool {
        [maxDisplayKPH, responseSeconds, coastSeconds, stopSeconds,
         laneResponseSeconds, mapSpan].allSatisfy { $0.isFinite && $0 > 0 } &&
        maxDisplayKPH <= 5000 && mapSpan <= 100000 &&
        responseSeconds >= 0.2 && responseSeconds <= 30 &&
        coastSeconds >= 0.2 && coastSeconds <= 30 &&
        stopSeconds >= 0.2 && stopSeconds <= 30 &&
        laneResponseSeconds >= 0.2 && laneResponseSeconds <= 10
    }

    var maximumGameMetresPerSecond: Double { maxDisplayKPH / 3.6 }
}

struct V15AerospaceInput: Equatable {
    var drive: Double = 0
    var slow: Double = 0
    var lane: Double = 0

    var safe: Self {
        func bounded(_ value: Double, _ low: Double, _ high: Double) -> Double {
            value.isFinite ? min(high, max(low, value)) : 0
        }
        return .init(drive: bounded(drive, 0, 1), slow: bounded(slow, 0, 1),
                     lane: bounded(lane, -1, 1))
    }

    var neutral: Bool {
        let input = safe
        return input.drive <= 0.05 && input.slow <= 0.05 && abs(input.lane) <= 0.12
    }

    /// Hardware dead zones are removed continuously rather than creating a
    /// jump at the edge. Touch endpoints remain exactly zero and one.
    var conditioned: Self {
        let input = safe
        func axis(_ value: Double, dead: Double) -> Double {
            guard abs(value) > dead else { return 0 }
            return (value < 0 ? -1 : 1) * (abs(value) - dead) / (1 - dead)
        }
        return .init(drive: axis(input.drive, dead: 0.05),
                     slow: axis(input.slow, dead: 0.05),
                     lane: axis(input.lane, dead: 0.12))
    }
}

struct V15AerospaceFrame: Equatable {
    let ride: V15AerospaceRide
    let speed: Double
    let distance: Double
    let lane: Double
    let tick: UInt64
    let paused: Bool
    let inputOwned: Bool

    var displayKPH: Double { speed * 3.6 }
    var courseFraction: Double {
        distance.truncatingRemainder(dividingBy: ride.tuning.mapSpan) / ride.tuning.mapSpan
    }
}

/// Fixed-step bounded scene-local motion. No real controls, procedures,
/// aerodynamic coefficients, propulsion, real navigation or city teleport.
/// The scene may read this frame but cannot modify the city-world observer.
struct V15AerospaceMotion {
    static let step = 1.0 / 60
    static let maxElapsed = 0.1
    private(set) var ride: V15AerospaceRide
    private var speed = 0.0
    private var distance = 0.0
    private var lane = 0.0
    private var tick: UInt64 = 0
    private var paused = true
    private var armed = false
    private var input = V15AerospaceInput()
    private var accumulator = 0.0

    init(ride: V15AerospaceRide = .baggageTractor) { self.ride = ride }

    var frame: V15AerospaceFrame {
        .init(ride: ride, speed: speed, distance: distance, lane: lane,
              tick: tick, paused: paused, inputOwned: armed)
    }

    mutating func select(_ next: V15AerospaceRide) {
        guard next != ride else { return }
        ride = next
        speed = 0
        distance = 0
        lane = 0
        tick = 0
        release()
    }

    mutating func setPaused(_ value: Bool) {
        guard paused != value else { return }
        paused = value
        release()
    }

    mutating func release() {
        input = .init()
        armed = false
        accumulator = 0
    }

    mutating func sample(_ value: V15AerospaceInput, eligible: Bool) {
        guard eligible && !paused else { release(); return }
        let safe = value.safe
        if !armed {
            if safe.neutral { armed = true }
            input = .init()
            return
        }
        input = safe.conditioned
    }

    mutating func advance(_ elapsed: Double) {
        guard !paused, elapsed.isFinite, elapsed >= 0 else { return }
        accumulator += min(Self.maxElapsed, elapsed)
        // A delayed frame never creates an unbounded catch-up or scene jump.
        var steps = 0
        while accumulator + 1e-10 >= Self.step && steps < 6 {
            accumulator = max(0, accumulator - Self.step)
            integrate(Self.step)
            steps += 1
        }
    }

    private mutating func integrate(_ dt: Double) {
        let tune = ride.tuning
        guard tune.valid else { release(); return }
        let command = armed ? input : .init()
        let maximum = tune.maximumGameMetresPerSecond
        let target = command.slow > 0.05 ? 0 : maximum * command.drive
        let seconds: Double
        if command.slow > 0.05 {
            seconds = tune.stopSeconds / max(0.15, command.slow)
        } else if target > speed {
            seconds = tune.responseSeconds
        } else {
            seconds = tune.coastSeconds
        }
        let old = speed
        let amount = maximum * dt / seconds
        speed += max(-amount, min(amount, target - speed))
        speed = max(0, min(maximum, speed))
        distance += (old + speed) * 0.5 * dt
        // Lane is a stylized camera-relative scenic displacement, not yaw or
        // a flight control surface. Its bounded range keeps the demo in view.
        let laneTarget = speed > 0.02 ? command.lane : 0
        let blend = 1 - exp(-dt / tune.laneResponseSeconds)
        lane = max(-1, min(1, lane + (laneTarget - lane) * blend))
        tick &+= 1
    }
}


// Digital touch buttons keep independent ownership. Releasing one of two
// opposing buttons restores the still-held direction; it never loses it.
enum V15AerospaceTouchKey: Hashable { case drive, slow, left, right }

struct V15AerospaceTouchState {
    private(set) var held = Set<V15AerospaceTouchKey>()
    var active: Bool { !held.isEmpty }
    var input: V15AerospaceInput {
        .init(drive: held.contains(.drive) ? 1 : 0,
              slow: held.contains(.slow) ? 1 : 0,
              lane: (held.contains(.right) ? 1 : 0) - (held.contains(.left) ? 1 : 0))
    }

    mutating func set(_ key: V15AerospaceTouchKey, held pressed: Bool) {
        if pressed { held.insert(key) } else { held.remove(key) }
    }
    mutating func reset() { held.removeAll() }
}

// Visual cadence intentionally uses a common scene-local scale, not
// physical flight simulation. All fast rides share the same optical
// scale so the faster fictional ride visibly passes more scenery.
enum V15AerospaceVisual {
    static let period = 120.0
    static let markerCount = 20

    static func distanceScale(_ domain: V15AerospaceDomain) -> Double {
        domain == .campus ? 0.8 : 0.045
    }

    static func markerOffset(distance: Double, domain: V15AerospaceDomain) -> Double {
        guard distance.isFinite, distance >= 0 else { return 0 }
        let scale = distanceScale(domain)
        return distance.truncatingRemainder(dividingBy: period / scale) * scale
    }

    static func markerPosition(index: Int, distance: Double,
                               domain: V15AerospaceDomain) -> Double? {
        guard (0..<markerCount).contains(index) else { return nil }
        let phase = Double(index) * period / Double(markerCount) -
                    markerOffset(distance: distance, domain: domain)
        let wrapped = phase.truncatingRemainder(dividingBy: period)
        return -(wrapped < 0 ? wrapped + period : wrapped) + 12
    }
}
