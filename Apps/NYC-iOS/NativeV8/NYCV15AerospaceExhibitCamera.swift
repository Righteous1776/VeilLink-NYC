import Foundation

/// Model inspection camera coordinates in a bounded, non-navigable display
/// space. These values never feed a vehicle or real-world route controller.
struct V15ExhibitOrbit: Equatable {
    enum Preset: String, CaseIterable {
        case orbit, front, detail
    }

    struct Pose: Equatable {
        let x, y, z: Double
        let targetY: Double
    }

    private(set) var yaw = 0.65
    private(set) var pitch = 0.36
    private(set) var distance = 20.0
    private(set) var targetY = 2.8

    mutating func center(_ value: Double) {
        guard value.isFinite else { return }
        targetY = max(0.2, min(5.5, value))
    }

    mutating func preset(_ mode: Preset) {
        switch mode {
        case .orbit: yaw = 0.65; pitch = 0.36; distance = 20
        case .front: yaw = 0; pitch = 0.08; distance = 21
        case .detail: yaw = 0.42; pitch = 0.24; distance = 13
        }
    }

    mutating func rotate(horizontal: Double, vertical: Double) {
        guard horizontal.isFinite, vertical.isFinite else { return }
        yaw = (yaw + max(-0.3, min(0.3, horizontal)))
            .truncatingRemainder(dividingBy: 2 * .pi)
        pitch = max(-0.12, min(1.1, pitch + max(-0.2, min(0.2, vertical))))
    }

    mutating func zoom(_ amount: Double) {
        guard amount.isFinite else { return }
        distance = max(13, min(36, distance + max(-2, min(2, amount))))
    }

    var pose: Pose {
        let horizontal = cos(pitch) * distance
        return .init(x: sin(yaw) * horizontal,
                     y: targetY + sin(pitch) * distance,
                     z: cos(yaw) * horizontal, targetY: targetY)
    }
}
