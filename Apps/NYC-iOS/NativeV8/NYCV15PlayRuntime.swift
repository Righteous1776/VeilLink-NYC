import Foundation

enum V15PlayEvent: Equatable {
    case tourStarted
    case replayStarted
    case replayCompleted
    case tourCancelled
    case tourSuspended
    case tourResumed
    case stopReached(Int)
    case tourCompleted(Int)
    case retailPurchased(Int)
    case retailUsed
    case retailRefunded(Int)
    case lodgingRested
    case careRecovered(Int)
}

struct V15PlayStop: Identifiable, Equatable {
    enum State: Equatable { case visited, current, upcoming }

    let number: Int
    let landmark: V15PlayLandmark
    let state: State
    var id: String { landmark.sourceID }

    var symbol: String {
        switch state {
        case .visited: return "checkmark.circle.fill"
        case .current: return "location.circle.fill"
        case .upcoming: return "circle"
        }
    }
}

struct V15PlaySnapshot: Equatable {
    let profile: V15PlayProfile
    let tour: V15PlayTour?

    private var activeIndex: Int? {
        guard let tour, let progress = profile.currentTour, progress.id == tour.id,
              tour.landmarks.indices.contains(progress.next) else { return nil }
        return progress.next
    }

    var isSuspended:Bool { profile.isTourSuspended }
    var isReplay:Bool { profile.isReplay }
    var mapStops:[V15PlayStop] { isSuspended ? []:stops }
    var nextLandmark: V15PlayLandmark? {
        guard let tour, let index = activeIndex else { return nil }
        return tour.landmarks[index]
    }
    var currentStep: Int {
        (activeIndex ?? 0) + 1
    }
    var stops: [V15PlayStop] {
        guard let tour, let index = activeIndex else { return [] }
        return tour.landmarks.enumerated().map { offset, landmark in
            let state: V15PlayStop.State = offset == index ? .current : offset < index ? .visited : .upcoming
            return V15PlayStop(number: offset + 1, landmark: landmark, state: state)
        }
    }
}

/// Main/UI owner only. No traffic, pedestrian, physics or draw-loop ownership.
/// On each mutation, commit the entire proposed profile before publishing it.
final class V15PlayRuntime {
    let catalog: V15PlayCatalog
    private let store: V15PlayStore
    private(set) var profile: V15PlayProfile
    private var lastEpoch: UInt64 = 0
    private var lastFrame: UInt64 = 0
    private var closedEpoch: UInt64 = 0
    private var careAdmission=V15CareAdmission()

    init(catalog: V15PlayCatalog, store: V15PlayStore) throws {
        self.catalog = catalog
        self.store = store
        profile = try store.load(catalog: catalog)
    }

    var snapshot: V15PlaySnapshot {
        .init(profile: profile, tour: profile.currentTour.flatMap { catalog.tour($0.id) })
    }

    private func commit(_ proposed: V15PlayProfile) throws {
        var next = proposed
        next.activeDefinition=next.activity.active.flatMap{catalog.activities[$0.id]}
        if next.currentTour==nil{next.tourSuspended=nil}
        next.catalogSignature=catalog.signature
        guard next != profile else { return }
        guard profile.revision < 1_000_000_000 else { throw V15PlayError.revisionLimit }
        next.revision = profile.revision + 1
        guard next.compatible(with: catalog) else { throw V15PlayError.invalidProfile }
        try store.save(next, catalog: catalog)
        profile = next
    }

    func beginTour(_ id: String) throws -> V15PlayEvent {
        guard profile.currentTour==nil,catalog.tour(id) != nil else { throw V15PlayError.unavailable }
        var engine = try V15ActivityEngine(catalog: catalog.activities, state: profile.activity)
        guard engine.begin(id) else { throw V15PlayError.unavailable }
        var next = profile
        next.activity = engine.state
        next.catalogSignature = catalog.signature
        try commit(next)
        return .tourStarted
    }

    func beginReplay(_ id:String)throws->V15PlayEvent{
        guard profile.currentTour==nil,profile.activity.completed.contains(id),
              !profile.activity.wellbeing.requiresRestart,
              let definition=catalog.activities[id],definition.kind == .sightseeing
        else{throw V15PlayError.unavailable}
        var next=profile
        next.replayTour = .init(id:id,next:0)
        next.replayDefinition=definition
        try commit(next)
        return .replayStarted
    }

    func cancelTour() throws -> V15PlayEvent {
        guard profile.currentTour != nil else { throw V15PlayError.unavailable }
        if profile.isReplay{
            var next=profile
            next.replayTour=nil;next.replayDefinition=nil
            try commit(next)
            return .tourCancelled
        }
        var engine = try V15ActivityEngine(catalog: catalog.activities, state: profile.activity)
        engine.cancel()
        var next = profile
        next.activity = engine.state
        try commit(next)
        return .tourCancelled
    }

    func setTourSuspended(_ suspended:Bool)throws->V15PlayEvent{
        guard profile.currentTour != nil,profile.isTourSuspended != suspended else{throw V15PlayError.unavailable}
        var next=profile
        next.tourSuspended=suspended ? true:nil
        try commit(next)
        return suspended ? .tourSuspended:.tourResumed
    }

    // Qualified GPU receipts originate in NYCV8PreviewModel.publishInterior.
    // Input alone cannot create a visit. Do not consume a city receipt while
    // paused, in another domain, in a vehicle or outside the bounded site.
    func observe(_ sample: V13VisitSample,
                 paused: Bool, blocked: Bool) throws -> V15PlayEvent? {
        guard sample.epoch > closedEpoch,
              sample.epoch > 0, sample.frame > 0 else { return nil }
        guard sample.epoch > lastEpoch ||
                (sample.epoch == lastEpoch && sample.frame > lastFrame) else { return nil }
        lastEpoch = sample.epoch
        lastFrame = sample.frame
        // Consume high-water marks even while blocked or suspended so a
        // replay of those frames cannot progress a newly resumed route.
        guard !paused,!blocked,!profile.isTourSuspended,
              sample.ground, sample.mode == "walk", abs(sample.speed) <= 1,
              let target = snapshot.nextLandmark,
              hypot(sample.x - target.x, sample.z - target.z) <= 35 else { return nil }
        if let replay=profile.replayTour {
            guard !profile.activity.wellbeing.requiresRestart,let definition=profile.replayDefinition,
                  definition.points.indices.contains(replay.next) else{return nil}
            var next=profile
            if replay.next+1<definition.points.count{
                next.replayTour?.next+=1
                try commit(next)
                return .stopReached(replay.next+1)
            }
            next.replayTour=nil;next.replayDefinition=nil
            try commit(next)
            return .replayCompleted
        }
        var engine = try V15ActivityEngine(catalog: catalog.activities, state: profile.activity)
        guard engine.openEpoch(sample.epoch) else { return nil }
        let receipt = V15ActivityReceipt(epoch: sample.epoch, sequence: sample.frame,
                                         domain: "city", x: sample.x, z: sample.z,
                                         speed: sample.speed, qualified: true,
                                         menuOpen: false, paused: false, action: .visit)
        let outcome = engine.observe(receipt)
        var next = profile
        next.activity = engine.state
        switch outcome {
        case .advanced(let index):
            next.visits = min(10000, next.visits + 1)
            try commit(next)
            return .stopReached(index)
        case .completed(let id, let award):
            // Lifetime accounting has a separate hard limit; clamp the last award
            // if an exceptionally old profile reaches it.
            let accepted = min(award, 1_000_000 - next.lifetimeEarned)
            next.activity.credits -= award - accepted
            guard next.recordExistingAward(accepted),let tour=catalog.tour(id),
                  profile.revision<1_000_000_000 else { throw V15PlayError.invalidProfile }
            var history=next.tourHistory ?? []
            history.append(.init(id:id,title:V15TourCompletion.boundedTitle(tour.title),
                revision:profile.revision+1,stopCount:tour.landmarks.count,awarded:accepted))
            next.tourHistory=Array(history.suffix(V15TourCompletion.capacity))
            next.visits = min(10000, next.visits + 1)
            try commit(next)
            return .tourCompleted(accepted)
        case .ignored, .rejected:
            return nil
        }
    }

    func retailAccount(catalog:V15RetailCatalog)->V15RetailAccount{
        profile.retail ?? .fresh(catalog:catalog)
    }
    @discardableResult func checkoutRetail(_ quote:V15RetailQuote,catalog:V15RetailCatalog)throws->V15RetailReceipt{
        var next=profile
        var account=retailAccount(catalog:catalog)
        let receipt=try account.buy(quote,catalog:catalog,credits:next.balance)
        guard next.lifetimeSpent<=1_000_000-receipt.total else{throw V15RetailError.capacity}
        next.activity.credits-=receipt.total
        next.lifetimeSpent+=receipt.total
        next.retail=account
        try commit(next)
        return receipt
    }
    func refundRetail(_ id:UInt64,context:V15RetailStockContext,catalog:V15RetailCatalog)throws->V15RetailReceipt{
        var next=profile
        var account=retailAccount(catalog:catalog)
        let receipt=try account.refund(id:id,context:context,catalog:catalog)
        guard next.lifetimeSpent>=receipt.total else{throw V15RetailError.invalid}
        next.activity.credits+=receipt.total
        next.lifetimeSpent-=receipt.total
        next.retail=account
        guard next.valid else{throw V15RetailError.capacity}
        try commit(next)
        return receipt
    }
    func useRetail(_ id:String,catalog:V15RetailCatalog)throws{
        var next=profile
        var account=retailAccount(catalog:catalog)
        guard next.activity.wellbeing.recover(10) else{throw V15RetailError.unavailable}
        try account.consume(id,catalog:catalog)
        next.retail=account
        try commit(next)
    }
    func recoverCare(_ sample:V15CareObservation,now:Double,epoch:UInt64)throws->V15PlayEvent?{
        guard epoch>closedEpoch,careAdmission.accept(sample,now:now,currentEpoch:epoch,eligible:true) else{return nil}
        var next=profile
        let old=next.activity.wellbeing.hp
        guard next.activity.wellbeing.recover(V15CareAccess.recovery) else{return nil}
        try commit(next)
        return .careRecovered(next.activity.wellbeing.hp-old)
    }
    func claimLodgingRest(_ id:String)throws->V15PlayEvent?{
        guard UUID(uuidString:id)?.uuidString.lowercased()==id else{throw V15PlayError.invalidProfile}
        var next=profile
        var claims=next.lodgingRestClaims ?? []
        guard !claims.contains(id),claims.count<256 else{return nil}
        claims.append(id);next.lodgingRestClaims=claims
        _=next.activity.wellbeing.recover(25)
        try commit(next)
        return .lodgingRested
    }
    func invalidateScene(epoch: UInt64) {
        closedEpoch = max(closedEpoch, epoch)
    }

}
