import Foundation

enum V15ArchiveSort: String, Codable, CaseIterable {
    case catalogue, title, family, unlock
}
enum V15ArchiveFilter: String, CaseIterable {
    case all, available, collected, favorites
}
struct V15ArchiveDisplay: Codable, Equatable {
    var finish: V15ArchiveFinish = .original
    var backdrop: V15ArchiveBackdrop = .dark
    var ornament: Bool = true
    var labels: Bool = true
}
enum V15ArchiveBackdrop: String, Codable, CaseIterable, Identifiable {
    case dark, studio, gradient
    var id: String { rawValue }
    var chinese: String {
        switch self {
        case .dark: return "深空"
        case .studio: return "影棚"
        case .gradient: return "渐变"
        }
    }
    var title: String {
        switch self {
        case .dark: return "Deep space"
        case .studio: return "Studio"
        case .gradient: return "Gradient"
        }
    }
}
struct V15ArchiveProfile: Codable, Equatable {
    var schema = 1
    var revision: UInt64 = 0
    var collected: [String] = []
    var favorites: [String] = []
    var displays: [String:V15ArchiveDisplay] = [:]
    var selected: String?
    var comparison: [String] = []
    var sort: V15ArchiveSort = .catalogue
    var discoveredThreshold = 0

    func valid(catalog: V15ArchiveCatalog) -> Bool {
        let ids = Set(catalog.entries.map { $0.id })
        let owned = Set(collected)
        return schema == 1 &&
            revision <= 1_000_000_000 &&
            (0...8).contains(discoveredThreshold) &&
            owned.count == collected.count &&
            owned.isSubset(of:ids) &&
            collected.allSatisfy {
                (catalog.entry($0)?.requiredDiscoveries ?? 9) <= discoveredThreshold
            } &&
            Set(favorites).count == favorites.count &&
            Set(favorites).isSubset(of:ids) &&
            Set(displays.keys).isSubset(of:owned) &&
            (selected.map { ids.contains($0) } ?? true) &&
            comparison.count <= 2 &&
            Set(comparison).count == comparison.count &&
            Set(comparison).isSubset(of:ids)
    }
    func display(_ id: String) -> V15ArchiveDisplay {
        displays[id] ?? .init()
    }
    mutating func acknowledge(_ count: Int) {
        discoveredThreshold = max(discoveredThreshold,max(0,min(8,count)))
    }
    mutating func claim(_ entry: V15ArchiveEntry) throws {
        guard entry.requiredDiscoveries <= discoveredThreshold else { throw V15ArchiveFault.locked }
        guard !collected.contains(entry.id) else { return }
        collected.append(entry.id)
        collected.sort()
    }
    mutating func favorite(_ id: String) {
        if let index = favorites.firstIndex(of:id) {
            favorites.remove(at:index)
        } else {
            favorites.append(id)
            favorites.sort()
        }
    }
    mutating func compare(_ id: String) {
        if let index = comparison.firstIndex(of:id) {
            comparison.remove(at:index)
        } else {
            if comparison.count == 2 { comparison.removeFirst() }
            comparison.append(id)
        }
    }
}
struct V15ArchiveQuery: Equatable {
    var family: V15ArchiveFamily?
    var filter: V15ArchiveFilter = .all
    var text = ""
    func results(catalog: V15ArchiveCatalog, profile: V15ArchiveProfile) -> [V15ArchiveEntry] {
        let query = String(text.trimmingCharacters(in:.whitespacesAndNewlines).prefix(80))
        let entries = catalog.entries(family:family).filter { entry in
            guard entry.matches(query) else { return false }
            switch filter {
            case .all: return true
            case .available: return entry.requiredDiscoveries <= profile.discoveredThreshold
            case .collected: return profile.collected.contains(entry.id)
            case .favorites: return profile.favorites.contains(entry.id)
            }
        }
        switch profile.sort {
        case .catalogue: return entries
        case .title: return entries.sorted {
            let order = $0.title.localizedCaseInsensitiveCompare($1.title)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
        case .family: return entries.sorted {
            $0.family.rawValue == $1.family.rawValue ? $0.id < $1.id : $0.family.rawValue < $1.family.rawValue
        }
        case .unlock: return entries.sorted {
            $0.requiredDiscoveries == $1.requiredDiscoveries ? $0.id < $1.id :
                $0.requiredDiscoveries < $1.requiredDiscoveries
        }
        }
    }
}
struct V15ArchiveSummary: Equatable {
    let total: Int
    let owned: Int
    let available: Int
    let favorites: Int
    let byFamily: [V15ArchiveFamily:Int]
    var progress: Double { total == 0 ? 0 : Double(owned) / Double(total) }
}
final class V15ArchiveStore {
    static let maximumBytes = 32 * 1024
    private let url: URL
    private(set) var isProtected = false
    init(url: URL) { self.url = url }
    func load(catalog: V15ArchiveCatalog) throws -> V15ArchiveProfile {
        guard FileManager.default.fileExists(atPath:url.path) else { return .init() }
        do {
            let metadata = try url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey])
            guard metadata.isRegularFile == true, let size = metadata.fileSize,
                  (1...Self.maximumBytes).contains(size) else { throw V15ArchiveFault.capacity }
            let data = try Data(contentsOf:url)
            guard (1...Self.maximumBytes).contains(data.count) else { throw V15ArchiveFault.capacity }
            let profile = try JSONDecoder().decode(V15ArchiveProfile.self,from:data)
            guard profile.valid(catalog:catalog) else { throw V15ArchiveFault.invalidProfile }
            return profile
        } catch {
            isProtected = true
            throw error
        }
    }
    func save(_ profile: V15ArchiveProfile, catalog: V15ArchiveCatalog) throws {
        guard !isProtected else { throw V15ArchiveFault.protectedSave }
        guard profile.valid(catalog:catalog) else { throw V15ArchiveFault.invalidProfile }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let bytes = try encoder.encode(profile)
        guard bytes.count <= Self.maximumBytes else { throw V15ArchiveFault.capacity }
        try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),
                                                withIntermediateDirectories:true)
        try bytes.write(to:url,options:.atomic)
    }
}
final class V15ArchiveRuntime {
    let catalog: V15ArchiveCatalog
    private let store: V15ArchiveStore
    private(set) var profile: V15ArchiveProfile
    init(catalog: V15ArchiveCatalog, store: V15ArchiveStore) throws {
        self.catalog = catalog
        self.store = store
        profile = try store.load(catalog:catalog)
    }
    var summary: V15ArchiveSummary {
        let owned = catalog.entries.filter { profile.collected.contains($0.id) }
        let groups = Dictionary(grouping:owned,by:{$0.family}).mapValues{$0.count}
        return .init(total:catalog.entries.count,owned:owned.count,
                     available:catalog.available(profile.discoveredThreshold).count,
                     favorites:profile.favorites.count,byFamily:groups)
    }
    private func commit(_ candidate: V15ArchiveProfile) throws {
        guard candidate != profile else { return }
        guard profile.revision < 1_000_000_000 else { throw V15ArchiveFault.capacity }
        var next = candidate
        next.revision = profile.revision + 1
        try store.save(next,catalog:catalog)
        profile = next
    }
    func acknowledge(_ discoveries: Int) throws {
        var next = profile
        next.acknowledge(discoveries)
        try commit(next)
    }
    func select(_ id: String?) throws {
        guard id.map({catalog.entry($0) != nil}) ?? true else { throw V15ArchiveFault.unavailable }
        var next = profile
        next.selected = id
        try commit(next)
    }
    func claim(_ id: String) throws {
        guard let item = catalog.entry(id) else { throw V15ArchiveFault.unavailable }
        var next = profile
        try next.claim(item)
        try commit(next)
    }
    func favorite(_ id: String) throws {
        guard catalog.entry(id) != nil else { throw V15ArchiveFault.unavailable }
        var next = profile
        next.favorite(id)
        try commit(next)
    }
    func compare(_ id: String) throws {
        guard catalog.entry(id) != nil else { throw V15ArchiveFault.unavailable }
        var next = profile
        next.compare(id)
        try commit(next)
    }
    func clearComparison() throws {
        var next = profile
        next.comparison = []
        try commit(next)
    }
    func sort(_ value: V15ArchiveSort) throws {
        var next = profile
        next.sort = value
        try commit(next)
    }
    func display(_ id: String, value: V15ArchiveDisplay) throws {
        guard profile.collected.contains(id) else { throw V15ArchiveFault.locked }
        var next = profile
        next.displays[id] = value
        try commit(next)
    }
}
