import Foundation

enum V15GalleryMotionMode: String, Codable, CaseIterable {
    case full, gentle, still
    var amplitude: Double {
        switch self {
        case .full: return 1
        case .gentle: return 0.35
        case .still: return 0
        }
    }
}

enum V15GallerySoundMode: String, Codable, CaseIterable {
    case silent, effects, immersive
    var effects: Bool { self != .silent }
    var ambient: Bool { self == .immersive }
}

struct V15GalleryPreferences: Codable, Equatable {
    var schema = 1
    var motion: V15GalleryMotionMode = .full
    var sound: V15GallerySoundMode = .effects
    var effectsVolume = 0.40
    var ambienceVolume = 0.20
    var inputSensitivity = 1.0
    var invertHeight = false
    var showGuide = true
    var showCaptions = true
    var highContrast = false
    var haptics = true

    var valid: Bool {
        schema == 1 &&
        effectsVolume.isFinite && (0...1).contains(effectsVolume) &&
        ambienceVolume.isFinite && (0...1).contains(ambienceVolume) &&
        inputSensitivity.isFinite && (0.5...1.5).contains(inputSensitivity)
    }
    func conditioned(_ input: V15GalleryInput) -> V15GalleryInput {
        let sample = input.sanitized
        let gain = valid ? inputSensitivity : 1
        return V15GalleryInput(horizontal: sample.horizontal * gain,
                               vertical: sample.vertical * gain * (invertHeight ? -1 : 1),
                               depth: sample.depth * gain,
                               yaw: sample.yaw * gain).sanitized
    }
}

struct V15GalleryPreferenceCodec {
    static let maximumBytes = 4096
    static func decode(_ data: Data?) -> V15GalleryPreferences {
        guard let data, (1...maximumBytes).contains(data.count),
              let result = try? JSONDecoder().decode(V15GalleryPreferences.self, from: data),
              result.valid else { return .init() }
        return result
    }
    static func encode(_ value: V15GalleryPreferences) -> Data? {
        guard value.valid, let data = try? JSONEncoder().encode(value),
              data.count <= maximumBytes else { return nil }
        return data
    }
}

enum V15GalleryTouchChannel: String, CaseIterable {
    case movement, viewpoint
}

/// Independent pad ownership: releasing one finger must not clear the other.
struct V15GalleryTouchMixer {
    private var movement: V15GalleryInput?
    private var viewpoint: V15GalleryInput?
    var active: Bool { movement != nil || viewpoint != nil }
    mutating func set(_ channel: V15GalleryTouchChannel, input: V15GalleryInput, active: Bool) {
        switch channel {
        case .movement:
            movement = active ? input.sanitized : nil
        case .viewpoint:
            viewpoint = active ? input.sanitized : nil
        }
    }
    var value: V15GalleryInput {
        .init(horizontal: movement?.horizontal ?? 0,
              vertical: viewpoint?.vertical ?? 0,
              depth: movement?.depth ?? 0,
              yaw: viewpoint?.yaw ?? 0)
    }
    mutating func reset() {
        movement = nil
        viewpoint = nil
    }
}

struct V15GalleryButtonGate {
    private var armed = false
    private var previous = false
    mutating func sample(pressed: Bool, eligible: Bool) -> Bool {
        guard eligible else {
            reset()
            return false
        }
        if !pressed {
            armed = true
            previous = false
            return false
        }
        let accepted = armed && !previous
        previous = true
        return accepted
    }
    mutating func reset() {
        armed = false
        previous = false
    }
}

enum V15GalleryCue: String, CaseIterable, Hashable {
    case entrance, approach, collect, complete, returnHome, unavailable
    var title: String {
        switch self {
        case .entrance: return "Gallery opened"
        case .approach: return "Exhibit nearby"
        case .collect: return "Exhibit collected"
        case .complete: return "Collection complete"
        case .returnHome: return "Returned to entrance"
        case .unavailable: return "Interaction unavailable"
        }
    }
    var chinese: String {
        switch self {
        case .entrance: return "展馆已开启"
        case .approach: return "附近有展品"
        case .collect: return "展品已收藏"
        case .complete: return "展馆收藏完成"
        case .returnHome: return "已返回入口"
        case .unavailable: return "当前无法交互"
        }
    }
    var minimumGap: Double {
        switch self {
        case .approach: return 1.5
        case .unavailable: return 0.8
        default: return 0.2
        }
    }
    var priority: Int {
        switch self {
        case .complete: return 4
        case .collect: return 3
        case .entrance, .returnHome: return 2
        case .approach, .unavailable: return 1
        }
    }
}

struct V15GalleryCueEvent: Equatable {
    let cue: V15GalleryCue
    let time: Double
    let subject: String?
}

struct V15GalleryFeedback {
    private var last: [V15GalleryCue: Double] = [:]
    private var previousNearby: String?
    private var previousCount = 0
    private var started = false
    private var time: Double = 0
    private(set) var caption: V15GalleryCueEvent?
    private(set) var pending: [V15GalleryCueEvent] = []

    mutating func start(now: Double, snapshot: V15GallerySnapshot) {
        reset()
        guard now.isFinite, now >= 0 else { return }
        started = true
        time = now
        previousNearby = snapshot.nearby?.id
        previousCount = snapshot.collected.count
        emit(.entrance, subject: nil)
    }
    mutating func sample(now: Double, snapshot: V15GallerySnapshot, total: Int) {
        guard started, now.isFinite, now >= time else { return }
        time = now
        if let caption, time - caption.time > 3.5 { self.caption = nil }
        let count = snapshot.collected.count
        if count > previousCount {
            emit(count == total ? .complete : .collect, subject: snapshot.nearby?.id)
        } else if let near = snapshot.nearby, near.id != previousNearby,
                  !snapshot.collected.contains(near.id) {
            emit(.approach, subject: near.id)
        }
        previousNearby = snapshot.nearby?.id
        previousCount = count
    }
    mutating func mark(_ cue: V15GalleryCue, now: Double, subject: String? = nil) {
        guard started, now.isFinite, now >= time else { return }
        time = now
        emit(cue, subject: subject)
    }
    private mutating func emit(_ cue: V15GalleryCue, subject: String?) {
        if let prior = last[cue], time - prior < cue.minimumGap { return }
        last[cue] = time
        let value = V15GalleryCueEvent(cue: cue, time: time, subject: subject)
        if let current = caption, time - current.time < 0.4,
           current.cue.priority > cue.priority {
            // A low-priority proximity cue must not replace a success caption.
        } else {
            caption = value
        }
        pending.append(value)
        if pending.count > 8 { pending.removeFirst(pending.count - 8) }
    }
    mutating func drain() -> [V15GalleryCueEvent] {
        let result = pending
        pending.removeAll(keepingCapacity: true)
        return result
    }
    mutating func reset() {
        last.removeAll(keepingCapacity: true)
        previousNearby = nil
        previousCount = 0
        started = false
        time = 0
        caption = nil
        pending.removeAll(keepingCapacity: true)
    }
}

struct V15GalleryGuideTarget: Equatable {
    let exhibit: V15GalleryExhibit
    let distance: Double
    let direction: Double
    let heightDifference: Double
    var bearing: String {
        let degrees = direction * 180 / Double.pi
        if abs(degrees) <= 30 { return "ahead" }
        if degrees > 150 || degrees < -150 { return "behind" }
        return degrees > 0 ? "right" : "left"
    }
}
enum V15GalleryGuide {
    static func target(snapshot: V15GallerySnapshot, layout: V15GalleryLayout,
                       selected: String?) -> V15GalleryGuideTarget? {
        let remaining = layout.exhibits.filter { !snapshot.collected.contains($0.id) }
        let position = snapshot.pose.position
        let item = remaining.first { $0.id == selected } ?? remaining.min {
            let a = $0.center.distance(position)
            let b = $1.center.distance(position)
            return a == b ? $0.id < $1.id : a < b
        }
        guard let item else { return nil }
        let delta = item.center - position
        var angle = atan2(delta.x, -delta.z) - snapshot.pose.yaw
        while angle > Double.pi { angle -= 2 * Double.pi }
        while angle < -Double.pi { angle += 2 * Double.pi }
        return .init(exhibit: item, distance: delta.length,
                     direction: angle, heightDifference: delta.y)
    }
}
