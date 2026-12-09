import Foundation

/// Batch 03: deterministic, civilian activity progression. No world simulation ownership.
/// A receipt must be emitted by the qualified scene owner, never inferred from an input alone.
enum V15ActivityKind: String, Codable, CaseIterable {
    case exhibition, sightseeing, recreation, delivery, photo
}
struct V15ActivityPoint: Codable, Equatable {
    let id: String
    let domain: String
    let x: Double
    let z: Double
    let radius: Double
    var valid: Bool {
        V15ActivityRules.token(id) && V15ActivityRules.token(domain) &&
        [x,z,radius].allSatisfy { $0.isFinite } &&
        abs(x) <= 1e6 && abs(z) <= 1e6 && (1...40).contains(radius)
    }
}
struct V15ActivityDefinition: Codable, Equatable {
    let id: String
    let kind: V15ActivityKind
    let points: [V15ActivityPoint]
    let reward: Int
    var valid: Bool {
        V15ActivityRules.token(id) && (1...16).contains(points.count) &&
        points.allSatisfy { $0.valid } && Set(points.map { $0.id }).count == points.count &&
        (0...500).contains(reward)
    }
}
enum V15ActivityRules {
    static let maxCredits = 100_000
    static let maxCompleted = 256
    static func token(_ value: String) -> Bool {
        (1...96).contains(value.utf8.count) && value.utf8.allSatisfy {
            (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95
        }
    }
}
struct V15ActivityCatalog {
    enum Fault: Error { case invalid }
    private let items: [String: V15ActivityDefinition]
    init(_ definitions: [V15ActivityDefinition]) throws {
        guard definitions.count <= 256 else { throw Fault.invalid }
        var result = [String: V15ActivityDefinition]()
        for definition in definitions {
            guard definition.valid, result[definition.id] == nil else { throw Fault.invalid }
            result[definition.id] = definition
        }
        items = result
    }
    subscript(_ id: String) -> V15ActivityDefinition? { items[id] }
    var definitions: [V15ActivityDefinition] { items.values.sorted { $0.id < $1.id } }
}
struct V15ActivityReceipt: Equatable {
    let epoch: UInt64
    let sequence: UInt64
    let domain: String
    let x: Double
    let z: Double
    let speed: Double
    let qualified: Bool
    let menuOpen: Bool
    let paused: Bool
    let action: Action
    enum Action: Equatable { case visit, interact, photograph }
    var valid: Bool {
        epoch > 0 && sequence > 0 && qualified && !menuOpen && !paused &&
        V15ActivityRules.token(domain) && [x,z,speed].allSatisfy { $0.isFinite } &&
        abs(x) <= 1e6 && abs(z) <= 1e6 && abs(speed) <= 500
    }
}
struct V15ActivityProgress: Codable, Equatable {
    let id: String
    var next: Int
}
struct V15Wellbeing: Codable, Equatable {
    private(set) var hp: Int = 100
    var valid: Bool { (0...100).contains(hp) }
    var fraction: Double { Double(hp) / 100 }
    var requiresRestart: Bool { hp == 0 }
    /// Abstract stamina-independent challenge status. Not linked to physical injuries.
    mutating func applyStatus(_ cost: Int) -> Bool {
        guard (1...100).contains(cost), hp > 0 else { return false }
        hp = max(0, hp - cost)
        return true
    }
    mutating func recover(_ amount: Int) -> Bool {
        guard (1...100).contains(amount), hp > 0, hp < 100 else { return false }
        hp = min(100, hp + amount)
        return true
    }
    mutating func restart() { hp = 100 }
}
struct V15ActivityState: Codable, Equatable {
    var schema = 1
    var completed: [String] = []
    var active: V15ActivityProgress?
    var credits = 0
    var wellbeing = V15Wellbeing()
    var valid: Bool {
        schema == 1 && completed.count <= V15ActivityRules.maxCompleted &&
        Set(completed).count == completed.count && completed.allSatisfy(V15ActivityRules.token) &&
        (0...V15ActivityRules.maxCredits).contains(credits) && wellbeing.valid &&
        (active.map { V15ActivityRules.token($0.id) && (0..<16).contains($0.next) &&
            !completed.contains($0.id) } ?? true)
    }
    func compatible(with catalog: V15ActivityCatalog) -> Bool {
        guard valid else { return false }
        guard let active else { return true }
        guard let definition = catalog[active.id] else { return false }
        return definition.points.indices.contains(active.next)
    }
}
enum V15ActivityOutcome: Equatable {
    case rejected, ignored, advanced(Int), completed(String, Int)
}
struct V15ActivityEngine {
    private(set) var state: V15ActivityState
    private let catalog: V15ActivityCatalog
    private var epoch: UInt64 = 0
    private var sequence: UInt64 = 0
    init(catalog: V15ActivityCatalog, state: V15ActivityState = .init()) throws {
        guard state.compatible(with: catalog) else { throw V15ActivityCatalog.Fault.invalid }
        self.catalog = catalog
        self.state = state
    }
    /// Only the scene owner may open a new qualified presentation epoch.
    mutating func openEpoch(_ next: UInt64) -> Bool {
        guard next > epoch else { return false }
        epoch = next
        sequence = 0
        return true
    }
    mutating func begin(_ id: String) -> Bool {
        guard state.active == nil, !state.wellbeing.requiresRestart,
              state.completed.count < V15ActivityRules.maxCompleted,
              !state.completed.contains(id), catalog[id] != nil else { return false }
        state.active = .init(id: id, next: 0)
        return true
    }
    mutating func cancel() { state.active = nil }
    var target: V15ActivityPoint? {
        guard let active = state.active, let definition = catalog[active.id],
              definition.points.indices.contains(active.next) else { return nil }
        return definition.points[active.next]
    }
    mutating func observe(_ receipt: V15ActivityReceipt) -> V15ActivityOutcome {
        guard receipt.valid, receipt.epoch == epoch, receipt.sequence > sequence else { return .rejected }
        sequence = receipt.sequence
        guard !state.wellbeing.requiresRestart, var active = state.active,
              let definition = catalog[active.id], let point = target else { return .ignored }
        guard point.domain == receipt.domain,
              hypot(receipt.x - point.x, receipt.z - point.z) <= point.radius,
              abs(receipt.speed) <= 1.0 else { return .ignored }
        let expected: V15ActivityReceipt.Action
        switch definition.kind {
        case .sightseeing: expected = .visit
        case .photo: expected = .photograph
        default: expected = .interact
        }
        guard receipt.action == expected else { return .ignored }
        if active.next + 1 < definition.points.count {
            active.next += 1
            state.active = active
            return .advanced(active.next)
        }
        guard state.completed.count < V15ActivityRules.maxCompleted else { return .rejected }
        let previous = state.credits
        state.credits = min(V15ActivityRules.maxCredits, previous + definition.reward)
        state.completed.append(definition.id)
        state.completed.sort()
        state.active = nil
        return .completed(definition.id, state.credits - previous)
    }
    mutating func recover(_ amount: Int, qualifiedRest: Bool) -> Bool {
        guard qualifiedRest else { return false }
        return state.wellbeing.recover(amount)
    }
    mutating func restartActivity() {
        state.active = nil
        state.wellbeing.restart()
    }
}
/// Dedicated versioned sidecar; does not alter the existing V13 profile or V3 checkpoint ABI.
final class V15ActivityStore {
    enum Fault: Error { case invalid, protected, oversized }
    static let maximumBytes = 64 * 1024
    private let url: URL
    private(set) var readProtected = false
    init(url: URL) { self.url = url }
    func load(catalog: V15ActivityCatalog) throws -> V15ActivityState {
        guard FileManager.default.fileExists(atPath: url.path) else { return .init() }
        do {
            guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                  (1...Self.maximumBytes).contains(size) else { throw Fault.oversized }
            let data = try Data(contentsOf: url)
            guard (1...Self.maximumBytes).contains(data.count) else { throw Fault.oversized }
            let value = try JSONDecoder().decode(V15ActivityState.self, from: data)
            guard value.compatible(with: catalog) else { throw Fault.invalid }
            return value
        } catch {
            readProtected = true
            throw error
        }
    }
    func save(_ state: V15ActivityState, catalog: V15ActivityCatalog) throws {
        guard !readProtected else { throw Fault.protected }
        guard state.compatible(with: catalog) else { throw Fault.invalid }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(state)
        guard data.count <= Self.maximumBytes else { throw Fault.oversized }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}
