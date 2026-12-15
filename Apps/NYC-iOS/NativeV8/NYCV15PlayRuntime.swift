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
    case gameStatusChanged(Int)
    case activityRestarted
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

    var requiresRestart:Bool{profile.activity.wellbeing.requiresRestart}
    var restartProposal:V15PlayRestartProposal?{V15PlayRestartProposal(profile:profile)}
    var isSuspended:Bool { profile.isTourSuspended }
    var isReplay:Bool { profile.isReplay }
    var mapStops:[V15PlayStop] { isSuspended || requiresRestart ? []:stops }
    var nextLandmark: V15PlayLandmark? {
        guard !requiresRestart,let tour, let index = activeIndex else { return nil }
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
    private var lodgingAdmission=V15LodgingRestAdmission()
    private var statusGate=V15GameStatusGate()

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
        guard !profile.activity.wellbeing.requiresRestart,profile.currentTour != nil,profile.isTourSuspended != suspended else{throw V15PlayError.unavailable}
        var next=profile
        next.tourSuspended=suspended ? true:nil
        try commit(next)
        return suspended ? .tourSuspended:.tourResumed
    }

    /// Explicit activity restart, not a world reset. A stale confirmation
    /// cannot discard a changed route or rewrite a newer ledger.
    func restartActivity(_ proposal:V15PlayRestartProposal)throws->V15PlayEvent{
        guard let current=V15PlayRestartProposal(profile:profile),
              current==proposal else{throw V15PlayError.unavailable}
        var next=profile
        next.activity.active=nil
        next.activity.wellbeing.restart()
        next.replayTour=nil
        next.replayDefinition=nil
        next.activeDefinition=nil
        next.tourSuspended=nil
        try commit(next)
        statusGate.disarm()
        return .activityRestarted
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
        // The completed world receipt, rather than the input or speed,
        // can produce one abstract game status event per distinct episode.
        var nextGate=statusGate
        let event=nextGate.observe(sample,eligible:!paused && !blocked &&
            !profile.activity.wellbeing.requiresRestart)
        if event{
            var next=profile
            let previous=next.activity.wellbeing.hp
            if next.activity.wellbeing.applyStatus(V15GameStatusGate.gameCost){
                try commit(next)
                statusGate=nextGate
                return .gameStatusChanged(previous-next.activity.wellbeing.hp)
            }
        }
        statusGate=nextGate
        // Consume high-water marks even while blocked or suspended so a
        // replay of those frames cannot progress a newly resumed route.
        guard !paused,!blocked,!profile.isTourSuspended,!profile.activity.wellbeing.requiresRestart,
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
        guard epoch>closedEpoch else{return nil}
        var admission=careAdmission
        guard admission.accept(sample,now:now,currentEpoch:epoch,eligible:true) else{return nil}
        var next=profile
        let old=next.activity.wellbeing.hp
        guard next.activity.wellbeing.recover(V15CareAccess.recovery) else{
            careAdmission=admission
            return nil
        }
        // Consume a recovery receipt only after the authoritative profile
        // write. A failed disk write can be retried while the receipt is fresh.
        try commit(next)
        careAdmission=admission
        return .careRecovered(next.activity.wellbeing.hp-old)
    }
    func claimLodgingRest(_ receipt:V15LodgingRestReceipt,now:Double,
                          currentEpoch:UInt64)throws->V15PlayEvent?{
        guard currentEpoch>closedEpoch else{return nil}
        var admission=lodgingAdmission
        guard admission.accept(receipt,now:now,currentEpoch:currentEpoch) else{return nil}
        var next=profile
        var claims=next.lodgingRestClaims ?? []
        guard !claims.contains(receipt.stayID),claims.count<256 else{
            lodgingAdmission=admission
            return nil
        }
        claims.append(receipt.stayID)
        next.lodgingRestClaims=claims
        _=next.activity.wellbeing.recover(25)
        try commit(next)
        lodgingAdmission=admission
        return .lodgingRested
    }
    func invalidateScene(epoch: UInt64) {
        closedEpoch = max(closedEpoch, epoch)
        statusGate.disarm()
    }

}

/// A bounded presentation-driven state machine for an abstract game status
/// event. No damage model, physics mutations, velocity rules, or new save.
/// It needs consecutive qualified clear observations before each episode.
/// Unknown/paused/changed domain never arms or triggers an event.
struct V15GameStatusGate {
    static let gameCost=5
    static let minimumClearSeconds=0.5
    static let minimumEventSpacing=2.0
    static let maximumSampleGap=1.5
    private var epoch:UInt64=0
    private var frame:UInt64=0
    private var lastTime:Double?
    private var clearSince:Double?
    private var lastEvent:Double?
    private var armed=false

    mutating func disarm(){
        clearSince=nil
        armed=false
        lastTime=nil
    }

    mutating func observe(_ sample:V13VisitSample,eligible:Bool)->Bool{
        guard sample.epoch>0,sample.frame>0,
              sample.epoch>epoch ||
              (sample.epoch==epoch && sample.frame>frame)
        else{return false}
        if sample.epoch != epoch{
            epoch=sample.epoch
            frame=0
            disarm()
            lastEvent=nil
        }
        frame=sample.frame
        guard eligible,sample.ground,sample.mode=="sedan",
              let observation=sample.gameStatus,observation.valid else{
            disarm()
            return false
        }
        let time=observation.gameSeconds
        if let previous=lastTime,
           time<previous || time-previous>Self.maximumSampleGap{
            disarm()
            if time<previous{
                // A reset clock within a scope is not a new episode.
                return false
            }
        }
        lastTime=time
        switch observation.contact{
        case .clear:
            if clearSince==nil{
                clearSince=time
            }
            if let start=clearSince,time-start>=Self.minimumClearSeconds{
                armed=true
            }
            return false
        case .blocked:
            let wasArmed=armed
            armed=false
            clearSince=nil
            guard wasArmed else{return false}
            if let previous=lastEvent,
               time<previous || time-previous<Self.minimumEventSpacing{
                return false
            }
            lastEvent=time
            return true
        }
    }
}

/// Receipt from the original completed-GPU lodging observation.
struct V15LodgingRestReceipt:Equatable {
    let stayID:String
    let epoch,frame:UInt64
    let observedAt:Double
    static let maximumAge=1.25

    var valid:Bool{
        epoch>0 && frame>0 &&
        UUID(uuidString:stayID)?.uuidString.lowercased()==stayID &&
        observedAt.isFinite && observedAt>=0
    }
    func fresh(now:Double,currentEpoch:UInt64)->Bool{
        valid && epoch==currentEpoch && now.isFinite &&
        now>=observedAt && now-observedAt<=Self.maximumAge
    }
}

/// The original atomic store remains the sole durable authority.
struct V15LodgingRestAdmission {
    private var epoch:UInt64=0
    private var frame:UInt64=0

    mutating func accept(_ receipt:V15LodgingRestReceipt,
                         now:Double,currentEpoch:UInt64)->Bool{
        guard receipt.fresh(now:now,currentEpoch:currentEpoch),
              receipt.epoch>epoch ||
                (receipt.epoch==epoch && receipt.frame>frame)
        else{return false}
        epoch=receipt.epoch
        frame=receipt.frame
        return true
    }
}

/// Read-only confirmation summary tied to one exact committed revision.
struct V15PlayRestartProposal:Equatable{
    let revision:UInt64
    let currentTourID:String?
    let isReplay:Bool
    let visitedStops:Int
    let balance:Int
    let completedTours:Int
    let lifetimeEarned:Int
    let lifetimeSpent:Int
    init?(profile:V15PlayProfile){
        guard profile.valid,profile.activity.wellbeing.requiresRestart else{return nil}
        revision=profile.revision
        currentTourID=profile.currentTour?.id
        isReplay=profile.isReplay
        visitedStops=profile.currentTour?.next ?? 0
        balance=profile.balance
        completedTours=profile.completedTours
        lifetimeEarned=profile.lifetimeEarned
        lifetimeSpent=profile.lifetimeSpent
    }
}

/// Passive transient feedback for committed exploration events. It has no
/// authority to advance a route, modify credits, or consume player input.
struct V15PlayFeedback:Equatable {
    let event:V15PlayEvent
    let epoch,frame,revision:UInt64
    let observedAt:Double
    var duration:Double{
        switch event{
        case .stopReached,.gameStatusChanged:return 1.8
        case .tourCompleted,.replayCompleted:return 2.8
        default:return 0
        }
    }
    var valid:Bool{
        guard epoch>0,frame>0,revision>0,revision<=1_000_000_000,
              observedAt.isFinite,observedAt>=0,duration>0 else{return false}
        switch event{
        case .stopReached(let index):return (1...16).contains(index)
        case .gameStatusChanged(let amount):return (1...V15GameStatusGate.gameCost).contains(amount)
        case .tourCompleted(let amount):return (0...500).contains(amount)
        case .replayCompleted:return true
        default:return false
        }
    }
    func opacity(now:Double)->Double{
        guard valid,now.isFinite,now>=observedAt else{return 0}
        let age=now-observedAt
        guard age<duration else{return 0}
        return max(0,min(1,age/0.14,(duration-age)/0.32))
    }
}

struct V15PlayFeedbackGate {
    private var epoch:UInt64=0
    private var frame:UInt64=0
    private var revision:UInt64=0
    private(set) var current:V15PlayFeedback?
    @discardableResult mutating func offer(_ value:V15PlayFeedback,scope:UInt64,now:Double)->Bool{
        guard value.valid,value.epoch==scope,value.epoch>=epoch,
              value.epoch>epoch || value.frame>frame,value.revision>revision,
              now.isFinite,now>=value.observedAt,now-value.observedAt<=0.35
        else{return false}
        epoch=value.epoch;frame=value.frame;revision=value.revision;current=value
        return true
    }
    mutating func clear(){current=nil}
    func visible(now:Double,scope:UInt64,eligible:Bool)->V15PlayFeedback?{
        guard eligible,let current,current.epoch==scope,current.opacity(now:now)>0 else{return nil}
        return current
    }
}
