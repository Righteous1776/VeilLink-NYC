import Foundation

struct V15PlayProfile: Codable, Equatable {
    var schema = 1
    var revision: UInt64 = 0
    var catalogSignature: String
    var activity = V15ActivityState()
    var items: [String] = []
    var equippedTheme: String?
    var equippedBadge: String?
    var patterns: [V15PatternRecord] = []
    var puzzle: V15PatternSession?
    var lifetimeEarned = 0
    var lifetimeSpent = 0
    var visits = 0

    init(catalog: V15PlayCatalog) {
        catalogSignature = catalog.signature
    }

    var valid: Bool {
        schema == 1 &&
        revision <= 1_000_000_000 &&
        !catalogSignature.isEmpty &&
        catalogSignature.utf8.count <= 32 &&
        catalogSignature.utf8.allSatisfy {
            (48...57).contains($0) || (97...102).contains($0)
        } &&
        activity.valid &&
        items.count <= 64 &&
        Set(items).count == items.count &&
        items.allSatisfy(V15ActivityRules.token) &&
        patterns.count <= V15PatternLevel.levels.count &&
        Set(patterns.map { $0.id }).count == patterns.count &&
        patterns.allSatisfy { $0.valid } &&
        (puzzle?.valid ?? true) &&
        (0...1_000_000).contains(lifetimeEarned) &&
        (0...1_000_000).contains(lifetimeSpent) &&
        lifetimeSpent <= lifetimeEarned &&
        lifetimeEarned - lifetimeSpent == activity.credits &&
        (0...10000).contains(visits) &&
        (equippedTheme.map { items.contains($0) } ?? true) &&
        (equippedBadge.map { items.contains($0) } ?? true)
    }

    func compatible(with catalog: V15PlayCatalog) -> Bool {
        guard valid, activity.compatible(with: catalog.activities),
              items.allSatisfy({ catalog.item($0) != nil }),
              equippedTheme.map({ catalog.item($0)?.kind == .theme }) ?? true,
              equippedBadge.map({ catalog.item($0)?.kind == .badge }) ?? true else {
            return false
        }
        if activity.active != nil && catalogSignature != catalog.signature {
            return false
        }
        return true
    }

    var completedTours: Int {
        activity.completed.count
    }
    var solvedPatterns: Int {
        patterns.count
    }
    var balance: Int {
        activity.credits
    }

    func owns(_ id: String) -> Bool {
        items.contains(id)
    }
    func unlocked(_ item: V15PlayItem) -> Bool {
        completedTours >= item.minimumTours &&
        solvedPatterns >= item.minimumPuzzles
    }
    func canBuy(_ item: V15PlayItem) -> Bool {
        !owns(item.id) && unlocked(item) && balance >= item.cost
    }
    mutating func award(_ requested: Int) -> Int {
        guard (0...500).contains(requested) else { return 0 }
        let accepted = min(requested,
                           V15ActivityRules.maxCredits - activity.credits,
                           1_000_000 - lifetimeEarned)
        activity.credits += accepted
        lifetimeEarned += accepted
        return accepted
    }
    mutating func recordExistingAward(_ accepted: Int) -> Bool {
        guard (0...500).contains(accepted),
              lifetimeEarned <= 1_000_000 - accepted else { return false }
        lifetimeEarned += accepted
        return true
    }
    mutating func buy(_ item: V15PlayItem) throws {
        guard !owns(item.id) else { throw V15PlayError.alreadyOwned }
        guard unlocked(item), items.count < 64 else { throw V15PlayError.unavailable }
        guard balance >= item.cost else { throw V15PlayError.insufficientCredits }
        activity.credits -= item.cost
        lifetimeSpent += item.cost
        items.append(item.id)
        items.sort()
    }
    mutating func equip(_ item: V15PlayItem) throws {
        guard owns(item.id) else { throw V15PlayError.unavailable }
        switch item.kind {
        case .postcard: throw V15PlayError.unavailable
        case .badge:
            equippedBadge = equippedBadge == item.id ? nil : item.id
        case .theme:
            equippedTheme = equippedTheme == item.id ? nil : item.id
        }
    }
    mutating func recordPattern(_ session: V15PatternSession) -> Int {
        guard session.valid, session.phase == .complete,
              let level = session.level else { return 0 }
        if let index = patterns.firstIndex(where: { $0.id == level.id }) {
            patterns[index] = patterns[index].recording(mistakes: session.mistakes)
            return 0
        }
        patterns.append(.init(id: level.id, bestMistakes: session.mistakes, completions: 1))
        patterns.sort { $0.id < $1.id }
        return award(level.reward)
    }
    func patternUnlocked(_ level: V15PatternLevel) -> Bool {
        guard let index = V15PatternLevel.levels.firstIndex(of: level) else { return false }
        if index == 0 { return true }
        return patterns.contains { $0.id == V15PatternLevel.levels[index - 1].id }
    }
}

final class V15PlayStore {
    static let maximumBytes = 96 * 1024
    private let url: URL
    private(set) var isProtected = false

    init(url: URL) {
        self.url = url
    }
    func load(catalog: V15PlayCatalog) throws -> V15PlayProfile {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return .init(catalog: catalog)
        }
        do {
            let metadata = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard metadata.isRegularFile == true,
                  let size = metadata.fileSize,
                  (1...Self.maximumBytes).contains(size) else {
                throw V15PlayError.oversizedSave
            }
            let data = try Data(contentsOf: url)
            guard (1...Self.maximumBytes).contains(data.count) else {
                throw V15PlayError.oversizedSave
            }
            var profile = try JSONDecoder().decode(V15PlayProfile.self, from: data)
            guard profile.valid else { throw V15PlayError.invalidProfile }
            guard profile.compatible(with: catalog) else {
                throw V15PlayError.incompatibleActivity
            }
            if profile.activity.active == nil {
                profile.catalogSignature = catalog.signature
            }
            return profile
        } catch {
            isProtected = true
            throw error
        }
    }
    func save(_ profile: V15PlayProfile, catalog: V15PlayCatalog) throws {
        guard !isProtected else { throw V15PlayError.protectedSave }
        guard profile.compatible(with: catalog) else {
            throw V15PlayError.invalidProfile
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(profile)
        guard data.count <= Self.maximumBytes else { throw V15PlayError.oversizedSave }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}
