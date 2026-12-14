import Foundation

/// Historical receipt of an actual completed civilian exploration.
/// Sequence is the committing save revision, not a wall-clock claim.
struct V15TourCompletion:Codable,Equatable,Identifiable {
    static let capacity=48
    let id:String
    let title:String
    let revision:UInt64
    let stopCount:Int
    let awarded:Int
    static func boundedTitle(_ value:String)->String{
        var result=""
        for scalar in value.unicodeScalars{
            let part=String(scalar)
            guard result.utf8.count+part.utf8.count<=192 else{break}
            result+=part
        }
        return result
    }
    var valid:Bool{
        V15ActivityRules.token(id) && !title.isEmpty && title.utf8.count<=192 &&
        (1...1_000_000_000).contains(revision) && (1...16).contains(stopCount) &&
        (0...500).contains(awarded)
    }
}

struct V15PlayProfile: Codable, Equatable {
    var schema = 1
    var revision: UInt64 = 0
    var catalogSignature: String
    var activity = V15ActivityState()
    // Exact ordered points and reward of the active route. Optional for
    // legacy profiles; never infer equivalence after a catalog change.
    var activeDefinition:V15ActivityDefinition?=nil
    // Optional for old saves; absence is an active, unsuspended route.
    var tourSuspended:Bool?=nil
    // Repeat visits are separate from first-completion rewards.
    var replayTour:V15ActivityProgress?=nil
    var replayDefinition:V15ActivityDefinition?=nil
    var isTourSuspended:Bool{tourSuspended==true}
    var lifetimeEarned = 0
    var lifetimeSpent = 0
    var visits = 0
    var retail:V15RetailAccount?=nil
    var lodgingRestClaims:[String]?=nil
    var tourHistory:[V15TourCompletion]?=nil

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
        (0...10000).contains(visits) && retailValid && lodgingClaimsValid && activeDefinitionValid &&
        (!isTourSuspended || activity.active != nil || replayTour != nil) && historyValid && replayValid
    }

    var currentTour:V15ActivityProgress?{activity.active ?? replayTour}
    var isReplay:Bool{replayTour != nil}
    private var replayValid:Bool{
        guard let replayTour else{return replayDefinition==nil}
        guard activity.active==nil,activity.completed.contains(replayTour.id),
              let definition=replayDefinition,definition.valid,definition.kind == .sightseeing,
              definition.id==replayTour.id,definition.points.indices.contains(replayTour.next)
        else{return false}
        return true
    }
    private var historyValid:Bool{
        let rows=tourHistory ?? []
        guard rows.count<=V15TourCompletion.capacity,
              Set(rows.map(\.id)).count==rows.count,
              Set(rows.map(\.revision)).count==rows.count,
              rows.allSatisfy({$0.valid && $0.revision<=revision && activity.completed.contains($0.id)}),
              zip(rows,rows.dropFirst()).allSatisfy({$0.revision<$1.revision})
        else{return false}
        return rows.reduce(0){$0+$1.awarded}<=lifetimeEarned
    }
    var recordedTours:[V15TourCompletion]{Array((tourHistory ?? []).reversed())}
    var unrecordedCompletedCount:Int{max(0,activity.completed.count-(tourHistory?.count ?? 0))}
    var recordedTourCredits:Int{(tourHistory ?? []).reduce(0){$0+$1.awarded}}

    private var activeDefinitionValid:Bool{
        guard let definition=activeDefinition else{return true}
        guard let active=activity.active else{return false}
        return definition.valid && definition.kind == .sightseeing &&
            definition.id==active.id && definition.points.indices.contains(active.next)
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
        if let active=activity.active {
            guard catalogSignature==catalog.signature else{return false}
            if let activeDefinition,activeDefinition != catalog.activities[active.id]{return false}
        }
        if let replayTour{
            guard catalogSignature==catalog.signature,replayDefinition==catalog.activities[replayTour.id] else{return false}
        }
        return true
    }

    /// Preserve a route only when its original ordered definition is
    /// exactly present in the new catalog. No reward or progress rewrite.
    func reconciled(with catalog:V15PlayCatalog)throws->Self{
        guard valid else{throw V15PlayError.invalidProfile}
        var next=self
        if let active=activity.active{
            guard let definition=catalog.activities[active.id],
                  definition.points.indices.contains(active.next) else{throw V15PlayError.incompatibleActivity}
            if let witness=activeDefinition {
                guard witness==definition else{throw V15PlayError.incompatibleActivity}
            }else{
                // Legacy saves without a witness can only be bound to the
                // exact catalog they were originally created against.
                guard catalogSignature==catalog.signature else{throw V15PlayError.incompatibleActivity}
            }
            next.activeDefinition=definition
        }else if let replayTour{
            guard let definition=catalog.activities[replayTour.id],definition==replayDefinition,
                  definition.points.indices.contains(replayTour.next) else{throw V15PlayError.incompatibleActivity}
        }else{next.activeDefinition=nil;next.tourSuspended=nil}
        next.catalogSignature=catalog.signature
        guard next.compatible(with:catalog) else{throw V15PlayError.incompatibleActivity}
        return next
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

/// Explicit player-approved recovery of an incompatible active tour.
/// The byte witness is private to this file; the UI only sees a summary.
struct V15PlayRecoveryProposal:Equatable {
    fileprivate let original:Data
    fileprivate let replacement:V15PlayProfile
    let routeID:String
    let visitedStops:Int
    let balance,completedTours,visits,hp:Int
}
struct V15PlayRecoveryResult {
    let profile:V15PlayProfile
    let backup:URL
}

final class V15PlayStore {
    static let maximumBytes = 96 * 1024
    private let url: URL
    private(set) var isProtected = false
    private(set) var recoveryStage="idle"

    init(url: URL) {
        self.url = url
    }
    private func readExisting()throws->Data{
        // Do not reuse URL resource-value caches across atomic replacement.
        // Darwin may retain the pre-replacement inode's metadata on a URL.
        var fresh=URL(fileURLWithPath:url.path)
        fresh.removeAllCachedResourceValues()
        let metadata=try fresh.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey])
        guard metadata.isRegularFile==true,metadata.isSymbolicLink != true,
              let size=metadata.fileSize,(1...Self.maximumBytes).contains(size)
        else{throw V15PlayError.oversizedSave}
        let data=try Data(contentsOf:fresh)
        guard data.count==size,(1...Self.maximumBytes).contains(data.count) else{throw V15PlayError.oversizedSave}
        return data
    }

    /// Only offer recovery for a valid profile that cannot migrate because
    /// of its active route. Corrupt, oversized and unreadable saves stay
    /// protected. Preparing the proposal never writes to disk.
    func prepareRecovery(catalog:V15PlayCatalog)throws->V15PlayRecoveryProposal {
        let bytes=try readExisting()
        let original=try JSONDecoder().decode(V15PlayProfile.self,from:bytes)
        guard original.valid,let active=original.currentTour else{throw V15PlayError.invalidProfile}
        do{
            _=try original.reconciled(with:catalog)
            throw V15PlayError.unavailable
        }catch V15PlayError.incompatibleActivity{}
        guard original.revision<1_000_000_000 else{throw V15PlayError.revisionLimit}
        var next=original
        next.activity.active=nil
        next.replayTour=nil
        next.replayDefinition=nil
        next.activeDefinition=nil
        next.tourSuspended=nil
        next.catalogSignature=catalog.signature
        next.revision+=1
        guard next.compatible(with:catalog) else{throw V15PlayError.invalidProfile}
        return .init(original:bytes,replacement:next,routeID:active.id,
            visitedStops:active.next,balance:original.balance,completedTours:original.completedTours,
            visits:original.visits,hp:original.activity.wellbeing.hp)
    }

    /// Called only on the original UI owner after explicit confirmation.
    /// A stale proposal cannot overwrite a newer file. An independently
    /// readable byte-for-byte backup must exist before replacing the save.
    func recover(_ proposal:V15PlayRecoveryProposal,catalog:V15PlayCatalog)throws->V15PlayRecoveryResult{
        recoveryStage="validate"
        guard isProtected else{throw V15PlayError.unavailable}
        let current=try prepareRecovery(catalog:catalog)
        guard current==proposal else{throw V15PlayError.incompatibleActivity}
        let encoder=JSONEncoder()
        encoder.outputFormatting=[.sortedKeys]
        let replacement=try encoder.encode(proposal.replacement)
        guard (1...Self.maximumBytes).contains(replacement.count) else{throw V15PlayError.oversizedSave}
        recoveryStage="backup"
        let backup=url.deletingLastPathComponent().appendingPathComponent(
            url.lastPathComponent+".recovery-"+UUID().uuidString.lowercased()+".backup")
        try proposal.original.write(to:backup,options:.withoutOverwriting)
        recoveryStage="verify-backup"
        guard try Data(contentsOf:backup)==proposal.original,
              try readExisting()==proposal.original else{throw V15PlayError.incompatibleActivity}
        recoveryStage="replace"
        try replacement.write(to:url,options:.atomic)
        recoveryStage="reopen"
        guard try readExisting()==replacement else{throw V15PlayError.invalidProfile}
        isProtected=false
        recoveryStage="committed"
        return .init(profile:proposal.replacement,backup:backup)
    }

    func load(catalog: V15PlayCatalog) throws -> V15PlayProfile {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return .init(catalog: catalog)
        }
        do {
            let data=try readExisting()
            let profile = try JSONDecoder().decode(V15PlayProfile.self, from: data)
            var next=try profile.reconciled(with:catalog)
            if next != profile {
                guard profile.revision<1_000_000_000 else{throw V15PlayError.revisionLimit}
                next.revision=profile.revision+1
                // Only publish after the complete atomic migration commits.
                try save(next,catalog:catalog)
            }
            return next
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
