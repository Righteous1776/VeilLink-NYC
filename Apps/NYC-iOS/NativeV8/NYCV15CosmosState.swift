import Foundation

enum V15CosmosPhase: String, Codable {
    case preview, arranging, complete
}
struct V15CosmosSession: Codable, Equatable {
    let exhibitID: String
    private(set) var phase: V15CosmosPhase = .preview
    private(set) var placed: [V15CosmosGlyph] = []
    private(set) var corrections = 0
    func valid(exhibit: V15CosmosExhibit) -> Bool {
        guard exhibit.id == exhibitID, (0...1000).contains(corrections),
              placed.count <= exhibit.glyphs.count,
              placed == Array(exhibit.glyphs.prefix(placed.count)) else { return false }
        switch phase {
        case .preview: return placed.isEmpty
        case .arranging: return placed.count < exhibit.glyphs.count
        case .complete: return placed.count == exhibit.glyphs.count
        }
    }
    mutating func begin(exhibit: V15CosmosExhibit) -> Bool {
        guard phase == .preview, valid(exhibit:exhibit) else { return false }
        phase = .arranging
        return true
    }
    enum Placement: Equatable {
        case rejected, correction, accepted, completed
    }
    mutating func place(_ glyph: V15CosmosGlyph, exhibit: V15CosmosExhibit) -> Placement {
        guard phase == .arranging, valid(exhibit:exhibit) else { return .rejected }
        guard glyph == exhibit.glyphs[placed.count] else {
            corrections = min(1000,corrections + 1)
            return .correction
        }
        placed.append(glyph)
        if placed.count == exhibit.glyphs.count {
            phase = .complete
            return .completed
        }
        return .accepted
    }
    mutating func review() -> Bool {
        guard phase == .arranging else { return false }
        placed = []
        phase = .preview
        return true
    }
}
struct V15CosmosRecord: Codable, Equatable, Identifiable {
    let id: String
    var bestCorrections: Int
    var completions: Int
    var valid: Bool {
        V15ActivityRules.token(id) && (0...1000).contains(bestCorrections) &&
        (1...10000).contains(completions)
    }
    mutating func replay(corrections: Int) {
        bestCorrections = min(bestCorrections,corrections)
        completions = min(10000,completions + 1)
    }
}
enum V15CosmosJournalKind: String, Codable {
    case arrival, recharge, recovery, discovery, equipment, replay
}
struct V15CosmosJournalRow: Codable, Equatable, Identifiable {
    let id: UInt64
    let kind: V15CosmosJournalKind
    let subject: String
    let amount: Int
    var valid: Bool {
        id > 0 && V15ActivityRules.token(subject) && (0...100).contains(amount)
    }
}
struct V15CosmosProfile: Codable, Equatable {
    var schema = 1
    var revision: UInt64 = 0
    var catalogRevision: String
    var location: String
    var visited: [String]
    var energy = 100
    var discoveries = [V15CosmosRecord]()
    var collectionScore = 0
    var equipped: V15CosmosTool = .lantern
    var tools: [V15CosmosTool] = [.lantern]
    var session: V15CosmosSession?
    var journeyCount = 0
    var journalSequence: UInt64 = 0
    var journal: [V15CosmosJournalRow] = []
    init(catalog: V15CosmosCatalog) {
        catalogRevision = catalog.revision
        location = catalog.start
        visited = [catalog.start]
    }
    func compatible(_ catalog: V15CosmosCatalog) -> Bool {
        guard schema == 1, revision <= 1_000_000_000,
              catalogRevision == catalog.revision,
              catalog.node(location) != nil,
              (1...catalog.nodes.count).contains(visited.count),
              Set(visited).count == visited.count,
              visited.contains(location),
              visited.contains(catalog.start),
              visited.allSatisfy({ catalog.node($0) != nil }),
              (0...100).contains(energy),
              discoveries.count <= catalog.exhibits.count,
              Set(discoveries.map { $0.id }).count == discoveries.count,
              discoveries.allSatisfy({ $0.valid }),
              discoveries.allSatisfy({ record in catalog.exhibits.contains { $0.id == record.id } }),
              !tools.isEmpty, tools.count <= V15CosmosTool.allCases.count,
              Set(tools).count == tools.count, tools.contains(.lantern),
              tools.contains(equipped), (0...100000).contains(journeyCount),
              journal.count <= 32, journalSequence <= 1_000_000_000,
              journal.allSatisfy({ $0.valid && $0.id <= journalSequence }),
              zip(journal,journal.dropFirst()).allSatisfy({ $0.0.id < $0.1.id }) else {
            return false
        }
        let expected = V15CosmosTool.allCases.filter { $0.requiredDiscoveries <= discoveries.count }
        guard Set(tools) == Set(expected) else { return false }
        let score = catalog.exhibits.filter { exhibit in
            discoveries.contains { $0.id == exhibit.id }
        }.reduce(0) { $0 + $1.reward }
        guard collectionScore == score else { return false }
        if let session {
            guard let exhibit = catalog.node(location)?.exhibit,
                  session.valid(exhibit:exhibit), equipped == exhibit.tool else { return false }
            if session.phase == .complete && !discoveries.contains(where: { $0.id == exhibit.id }) {
                return false
            }
        }
        return true
    }
    mutating func visit(_ node: String) {
        location = node
        if !visited.contains(node) {
            visited.append(node)
            visited.sort()
        }
        journeyCount = min(100000,journeyCount + 1)
    }
    mutating func addJournal(_ kind: V15CosmosJournalKind, _ subject: String, _ amount: Int = 0) {
        guard journalSequence < 1_000_000_000 else { return }
        journalSequence += 1
        journal.append(.init(id:journalSequence,kind:kind,subject:subject,amount:amount))
        if journal.count > 32 { journal.removeFirst(journal.count - 32) }
    }
    mutating func record(_ session: V15CosmosSession, exhibit: V15CosmosExhibit) -> Int {
        guard session.phase == .complete, session.valid(exhibit:exhibit) else { return 0 }
        if let i = discoveries.firstIndex(where: { $0.id == exhibit.id }) {
            discoveries[i].replay(corrections:session.corrections)
            addJournal(.replay,exhibit.id)
            return 0
        }
        discoveries.append(.init(id:exhibit.id,bestCorrections:session.corrections,completions:1))
        discoveries.sort { $0.id < $1.id }
        collectionScore += exhibit.reward
        tools = V15CosmosTool.allCases.filter { $0.requiredDiscoveries <= discoveries.count }
        addJournal(.discovery,exhibit.id,exhibit.reward)
        return exhibit.reward
    }
}
final class V15CosmosStore {
    static let maximumBytes = 48 * 1024
    private let url: URL
    private(set) var protected = false
    init(url: URL) { self.url = url }
    func load(catalog: V15CosmosCatalog) throws -> V15CosmosProfile {
        guard FileManager.default.fileExists(atPath:url.path) else {
            return .init(catalog:catalog)
        }
        do {
            let metadata = try url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey])
            guard metadata.isRegularFile == true, let size = metadata.fileSize,
                  (1...Self.maximumBytes).contains(size) else { throw V15CosmosFault.profile }
            let data = try Data(contentsOf:url)
            guard (1...Self.maximumBytes).contains(data.count) else { throw V15CosmosFault.profile }
            let value = try JSONDecoder().decode(V15CosmosProfile.self,from:data)
            guard value.catalogRevision == catalog.revision else { throw V15CosmosFault.incompatible }
            guard value.compatible(catalog) else { throw V15CosmosFault.profile }
            return value
        } catch {
            protected = true
            throw error
        }
    }
    func save(_ profile: V15CosmosProfile, catalog: V15CosmosCatalog) throws {
        guard !protected else { throw V15CosmosFault.protectedSave }
        guard profile.compatible(catalog) else { throw V15CosmosFault.profile }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let bytes = try encoder.encode(profile)
        guard bytes.count <= Self.maximumBytes else { throw V15CosmosFault.profile }
        try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),
                                                withIntermediateDirectories:true)
        try bytes.write(to:url,options:.atomic)
    }
}
