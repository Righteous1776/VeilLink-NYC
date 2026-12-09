import Foundation

struct V15PlayProfile: Codable, Equatable {
    var schema = 1
    var revision: UInt64 = 0
    var catalogSignature: String
    var activity = V15ActivityState()
    var lifetimeEarned = 0
    var lifetimeSpent = 0
    var visits = 0
    var retail:V15RetailAccount?=nil
    var lodgingRestClaims:[String]?=nil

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
        (0...1_000_000).contains(lifetimeEarned) &&
        (0...1_000_000).contains(lifetimeSpent) &&
        lifetimeSpent <= lifetimeEarned &&
        lifetimeEarned - lifetimeSpent == activity.credits &&
        (0...10000).contains(visits) && retailValid && lodgingClaimsValid
    }

    private var lodgingClaimsValid:Bool{
        let values=lodgingRestClaims ?? []
        return values.count<=256 && Set(values).count==values.count && values.allSatisfy{UUID(uuidString:$0)?.uuidString.lowercased()==$0}
    }
    private var retailValid:Bool{
        guard let retail else{return true}
        guard let catalog=try? V15RetailCatalog.standard() else{return false}
        return retail.valid(catalog:catalog) && retail.spent<=lifetimeSpent
    }
    func compatible(with catalog: V15PlayCatalog) -> Bool {
        guard valid, activity.compatible(with: catalog.activities) else {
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
    var balance: Int {
        activity.credits
    }

    mutating func recordExistingAward(_ accepted: Int) -> Bool {
        guard (0...500).contains(accepted),
              lifetimeEarned <= 1_000_000 - accepted else { return false }
        lifetimeEarned += accepted
        return true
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
