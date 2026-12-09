import Foundation

/// A visual rigid support estimate on the installed native contact surface.
/// This does not modify traffic acceleration, wheel collision or passenger
/// anchors. The authoritative simulation owns all probes and coordinates.
struct V15TrafficSurface: Equatable {
    struct Footprint: Equatable {
        let halfTrack: Double
        let halfWheelbase: Double

        var valid: Bool {
            halfTrack.isFinite && halfWheelbase.isFinite &&
            (0.25...2).contains(halfTrack) && (0.5...6).contains(halfWheelbase)
        }

        static func source(kind: UInt32) -> Self? {
            switch kind {
            case 0, 1:
                return .init(halfTrack: 0.83, halfWheelbase: 1.38)
            case 2:
                // Conservative sampling span within the original SUV mesh.
                return .init(halfTrack: 0.85, halfWheelbase: 1.4)
            default:
                // Bus rotation requires the same native cabin frame to own
                // player/NPC anchors and doors. Do not rotate it independently.
                return nil
            }
        }
    }

    enum Fault: Equatable {
        case invalid
        case incomplete
        case nonPlanar
        case steep
    }

    enum Assessment: Equatable {
        case supported(V15TrafficSurface)
        case held(Fault)
    }

    let center: Double
    let pitch: Double
    let roll: Double
    let residual: Double
    let supportHeight: Double

    static let maximumSlope = 0.45
    static let maximumResidual = 0.18

    var valid: Bool {
        center.isFinite && supportHeight.isFinite &&
        abs(center) <= 10_000 && abs(supportHeight) <= 10_000 &&
        pitch.isFinite && roll.isFinite &&
        abs(pitch) <= atan(Self.maximumSlope) &&
        abs(roll) <= atan(Self.maximumSlope) &&
        residual.isFinite && (0...Self.maximumResidual).contains(residual)
    }

    /// Local +Z is forward, local +X follows the source mesh yaw rotation.
    /// Fit the four symmetric wheel contacts in that coordinate frame.
    /// Missing surveyed contacts and strong curvature are explicit holds.
    static func assess(position: SIMD2<Double>, heading: Double,
                       footprint: Footprint,
                       sample: (SIMD2<Double>) -> Double?) -> Assessment {
        guard position.x.isFinite, position.y.isFinite,
              abs(position.x) <= 1_000_000, abs(position.y) <= 1_000_000,
              heading.isFinite, footprint.valid else {
            return .held(.invalid)
        }
        let angle = Double.pi - heading
        let xAxis = SIMD2(cos(angle), -sin(angle))
        let zAxis = SIMD2(sin(angle), cos(angle))
        func checked(_ point: SIMD2<Double>) -> Double? {
            guard let value = sample(point), value.isFinite, abs(value) <= 10_000 else {
                return nil
            }
            return value
        }
        guard let center = checked(position),
              let leftFront = checked(position - xAxis * footprint.halfTrack + zAxis * footprint.halfWheelbase),
              let rightFront = checked(position + xAxis * footprint.halfTrack + zAxis * footprint.halfWheelbase),
              let leftRear = checked(position - xAxis * footprint.halfTrack - zAxis * footprint.halfWheelbase),
              let rightRear = checked(position + xAxis * footprint.halfTrack - zAxis * footprint.halfWheelbase) else {
            return .held(.incomplete)
        }
        let average = (leftFront + rightFront + leftRear + rightRear) / 4
        let forward = (leftFront + rightFront - leftRear - rightRear) / (4 * footprint.halfWheelbase)
        let lateral = (rightFront + rightRear - leftFront - leftRear) / (4 * footprint.halfTrack)
        guard abs(forward) <= maximumSlope, abs(lateral) <= maximumSlope else {
            return .held(.steep)
        }
        let longitudinalRise = forward * footprint.halfWheelbase
        let lateralRise = lateral * footprint.halfTrack
        let errors = [
            abs(center - average),
            abs(leftFront - (average + longitudinalRise - lateralRise)),
            abs(rightFront - (average + longitudinalRise + lateralRise)),
            abs(leftRear - (average - longitudinalRise - lateralRise)),
            abs(rightRear - (average - longitudinalRise + lateralRise))
        ]
        let residual = errors.max() ?? .infinity
        guard residual <= maximumResidual else {
            return .held(.nonPlanar)
        }
        let value = Self(center: center, pitch: atan(forward), roll: atan(lateral),
                         residual: residual, supportHeight: average)
        return value.valid ? .supported(value) : .held(.invalid)
    }

    /// Shared shader rotation: pitch, then roll, then the existing yaw.
    /// Values are angles, not arbitrary height offsets or affine scaling.
    var shaderAngles: SIMD2<Float> {
        valid ? SIMD2(Float(pitch), Float(roll)) : .zero
    }

    static func rotate(_ point: SIMD3<Double>, pitch: Double, roll: Double) -> SIMD3<Double> {
        let cp = cos(pitch)
        let sp = sin(pitch)
        let cr = cos(roll)
        let sr = sin(roll)
        let py = point.y * cp + point.z * sp
        let pz = point.z * cp - point.y * sp
        return SIMD3(point.x * cr - py * sr, py * cr + point.x * sr, pz)
    }
}

/// Uniform ABI for the legacy mesh path; one aligned triple per actor.
/// The separate light and contact passes keep their original pair ABI.
enum V15TrafficInstanceABI {
    static let vectors = 3
    static let maximumInlineBytes = 4096
    static let vectorBytes = 16
    static let batchVectors = (maximumInlineBytes / vectorBytes / vectors) * vectors
    static let batchActors = batchVectors / vectors

    static func ranges(vectorCount: Int) -> [Range<Int>] {
        guard vectorCount >= 0, vectorCount % vectors == 0, vectorCount <= 100_000 else {
            return []
        }
        return stride(from: 0, to: vectorCount, by: batchVectors).map {
            $0..<min(vectorCount, $0 + batchVectors)
        }
    }
}
