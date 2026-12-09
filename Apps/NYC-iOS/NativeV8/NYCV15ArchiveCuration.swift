import Foundation

struct V15ArchiveSeriesProgress: Equatable, Identifiable {
    let family: V15ArchiveFamily
    let total: Int
    let collected: Int
    let availableUncollected: Int
    let nextThreshold: Int?
    var id: String { family.rawValue }
    var complete: Bool { collected == total && total > 0 }
    var fraction: Double { total == 0 ? 0 : Double(collected) / Double(total) }
}
struct V15ArchiveCuration: Equatable {
    let series: [V15ArchiveSeriesProgress]
    let suggested: [V15ArchiveEntry]
    let nextThreshold: Int?
    let discoveryCount: Int

    static func build(catalog: V15ArchiveCatalog, profile: V15ArchiveProfile) -> Self {
        let owned = Set(profile.collected)
        let remaining = catalog.entries.filter { !owned.contains($0.id) }
        let progress = V15ArchiveFamily.allCases.map { family in
            let all = catalog.entries(family:family)
            let unowned = remaining.filter { $0.family == family }
            return V15ArchiveSeriesProgress(
                family:family,
                total:all.count,
                collected:all.filter{owned.contains($0.id)}.count,
                availableUncollected:unowned.filter{$0.requiredDiscoveries<=profile.discoveredThreshold}.count,
                nextThreshold:unowned.filter{$0.requiredDiscoveries>profile.discoveredThreshold}
                    .map{$0.requiredDiscoveries}.min())
        }
        // Round robin across families, favoring the least-complete collection.
        let ordered = progress.sorted {
            $0.fraction == $1.fraction ? $0.id < $1.id : $0.fraction < $1.fraction
        }
        let suggested = ordered.compactMap { series in
            remaining.filter {
                $0.family == series.family && $0.requiredDiscoveries<=profile.discoveredThreshold
            }.sorted {
                $0.requiredDiscoveries == $1.requiredDiscoveries ? $0.id < $1.id :
                    $0.requiredDiscoveries < $1.requiredDiscoveries
            }.first
        }
        return .init(series:progress,suggested:suggested,
                     nextThreshold:progress.compactMap{$0.nextThreshold}.min(),
                     discoveryCount:profile.discoveredThreshold)
    }
}
