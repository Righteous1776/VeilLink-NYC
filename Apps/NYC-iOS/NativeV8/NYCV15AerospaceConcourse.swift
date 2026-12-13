import Foundation

/// Original public visitor concourse around an exhibit. The central model
/// remains display-only; walking never claims its mesh is traversable.
/// Coordinates are local to this fictional room, not NYC or real facilities.
enum V15ExhibitStop: String, CaseIterable, Identifiable {
    case entrance, east, far, west
    var id: String { rawValue }
    var position: V15IndoorPoint {
        switch self {
        case .entrance: return .init(x: 0, z: 9)
        case .east: return .init(x: 9, z: 0)
        case .far: return .init(x: 0, z: -9)
        case .west: return .init(x: -9, z: 0)
        }
    }
    func title(_ chinese: Bool) -> String {
        switch self {
        case .entrance: return chinese ? "参观入口" : "Visitor entrance"
        case .east: return chinese ? "右侧观景区" : "Right viewing area"
        case .far: return chinese ? "后侧观景区" : "Far viewing area"
        case .west: return chinese ? "左侧观景区" : "Left viewing area"
        }
    }
}

enum V15ExhibitConcourse {
    // The imported asset is uniformly fitted to a maximum span of 11.
    // Leave an explicit margin for the display stand and player clearance.
    static let floorHalf = 12.0
    static let displayHalf = 6.0
    static let radius = 0.32
    static let bounds = CGRect(x: -floorHalf, y: -floorHalf,
                               width: floorHalf * 2, height: floorHalf * 2)

    static func clear(_ x: Double, _ z: Double) -> Bool {
        guard x.isFinite, z.isFinite,
              abs(x) <= floorHalf - radius,
              abs(z) <= floorHalf - radius else { return false }
        // Conservative rectangular obstacle, not a claim of mesh collision.
        return abs(x) > displayHalf + radius || abs(z) > displayHalf + radius
    }

    static func grid() throws -> V15IndoorRouteGrid {
        try .init(bounds: bounds, resolution: 0.5, clear: clear)
    }

    static func path(from: V15IndoorPoint, to: V15ExhibitStop,
                     grid: V15IndoorRouteGrid) throws -> V15IndoorPath {
        try V15IndoorRouteSolver.route(grid: grid, from: from,
                                      to: to.position, clear: clear)
    }
}

struct V15ExhibitWalkInput: Equatable {
    var strafe = 0.0
    var forward = 0.0
    var turn = 0.0
    var look = 0.0

    var conditioned: Self {
        func axis(_ v: Double) -> Double {
            guard v.isFinite else { return 0 }
            let bounded = min(1, max(-1, v))
            guard abs(bounded) > 0.12 else { return 0 }
            return (bounded < 0 ? -1 : 1) * (abs(bounded) - 0.12) / 0.88
        }
        let x = axis(strafe), z = axis(forward)
        let divisor = max(1, hypot(x, z))
        return .init(strafe: x/divisor, forward: z/divisor,
                     turn: axis(turn), look: axis(look))
    }
    var neutral: Bool { conditioned == .init() }
}

struct V15ExhibitWalkFrame: Equatable {
    let position: V15IndoorPoint
    let yaw, pitch, travel, speed: Double
    let tick: UInt64
    let paused, armed: Bool

    /// Mild presentation-only walking cadence; never modifies collision.
    var eyeY: Double {
        1.65 + sin(travel * 2 * .pi / 0.8) * 0.025 * min(1, speed / 1.4)
    }

    var target: (x: Double, y: Double, z: Double) {
        let horizontal = cos(pitch)
        return (position.x + sin(yaw)*horizontal,
                eyeY + sin(pitch),
                position.z - cos(yaw)*horizontal)
    }
}

/// Fixed-step pedestrian state using the exact same clearance function as
/// the route preview. No auto-walk, teleport or gameplay rewards.
struct V15ExhibitWalk {
    static let step = 1.0/60
    static let maxSpeed = 1.65
    private(set) var position = V15ExhibitStop.entrance.position
    private var yaw = 0.0
    private var pitch = 0.0
    private var travel = 0.0
    private var speed = 0.0
    private var tick: UInt64 = 0
    private var paused = true
    private var armed = false
    private var input = V15ExhibitWalkInput()
    private var accumulator = 0.0

    var frame: V15ExhibitWalkFrame {
        .init(position: position, yaw: yaw, pitch: pitch, travel: travel,
              speed: speed, tick: tick, paused: paused, armed: armed)
    }

    mutating func reset() { self = .init() }

    mutating func setPaused(_ value: Bool) {
        guard paused != value else { return }
        paused = value
        release()
    }

    mutating func release() {
        armed = false
        input = .init()
        speed = 0
        accumulator = 0
    }

    mutating func sample(_ value: V15ExhibitWalkInput, eligible: Bool) {
        guard eligible && !paused else { release(); return }
        if !armed {
            if value.neutral { armed = true }
            input = .init()
            return
        }
        input = value.conditioned
    }

    mutating func rotate(horizontal: Double, vertical: Double) {
        guard !paused, horizontal.isFinite, vertical.isFinite else { return }
        yaw = (yaw + max(-0.3, min(0.3, horizontal))).truncatingRemainder(dividingBy: 2 * .pi)
        pitch = max(-0.9, min(0.9, pitch + max(-0.2, min(0.2, vertical))))
    }

    mutating func advance(_ elapsed: Double) {
        guard !paused, elapsed.isFinite, elapsed >= 0 else { return }
        accumulator += min(0.1, elapsed)
        var steps = 0
        while accumulator + 1e-10 >= Self.step && steps < 6 {
            accumulator = max(0, accumulator - Self.step)
            integrate()
            steps += 1
        }
    }

    private mutating func integrate() {
        let command = armed ? input : .init()
        rotate(horizontal: command.turn * Self.step * 1.9,
               vertical: command.look * Self.step * 1.25)
        let d = Self.maxSpeed * Self.step
        let dx = (cos(yaw)*command.strafe + sin(yaw)*command.forward)*d
        let dz = (sin(yaw)*command.strafe - cos(yaw)*command.forward)*d
        let old = position
        let candidate = V15IndoorPoint(x: old.x+dx, z: old.z+dz)
        if V15ExhibitConcourse.clear(candidate.x, candidate.z) {
            position = candidate
        } else {
            // Axis slide, never moving through an invalid intermediate point.
            if V15ExhibitConcourse.clear(position.x+dx, position.z) {
                position = .init(x: position.x+dx, z: position.z)
            }
            if V15ExhibitConcourse.clear(position.x, position.z+dz) {
                position = .init(x: position.x, z: position.z+dz)
            }
        }
        let moved = old.distance(position)
        travel += moved
        speed = moved / Self.step
        tick &+= 1
    }
}

/// Route cache updates on bounded movement or destination changes. It
/// produces guidance only and cannot move the visitor.
struct V15ExhibitWalkGuide {
    private let grid: V15IndoorRouteGrid?
    private var lastStart: V15IndoorPoint?
    private var lastStop: V15ExhibitStop?
    private(set) var route: V15IndoorPath?
    private(set) var progress: V15IndoorRouteProgress?

    init() { grid = try? V15ExhibitConcourse.grid() }

    mutating func update(position: V15IndoorPoint, stop: V15ExhibitStop) {
        if lastStop != stop || lastStart.map({ $0.distance(position) >= 0.14 }) != false {
            lastStop = stop
            lastStart = position
            route = grid.flatMap { try? V15ExhibitConcourse.path(from: position, to: stop, grid: $0) }
        }
        progress = route.flatMap { V15IndoorRouteProgress(path: $0, position: position) }
    }

    mutating func clear() {
        lastStop = nil
        lastStart = nil
        route = nil
        progress = nil
    }
}
