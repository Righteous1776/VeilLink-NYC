import Foundation

enum V15PlayEvent: Equatable {
    case tourStarted
    case tourCancelled
    case stopReached(Int)
    case tourCompleted(Int)
    case itemPurchased
    case equipmentChanged
    case puzzleStarted
    case puzzleReview
    case puzzleCorrect
    case puzzleIncorrect
    case puzzleCompleted(Int)
    case puzzleClosed
}

struct V15PlaySnapshot: Equatable {
    let profile: V15PlayProfile
    let tour: V15PlayTour?
    var nextLandmark: V15PlayLandmark? {
        guard let tour, let progress = profile.activity.active,
              tour.landmarks.indices.contains(progress.next) else { return nil }
        return tour.landmarks[progress.next]
    }
    var currentStep: Int {
        (profile.activity.active?.next ?? 0) + 1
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

    init(catalog: V15PlayCatalog, store: V15PlayStore) throws {
        self.catalog = catalog
        self.store = store
        profile = try store.load(catalog: catalog)
    }

    var snapshot: V15PlaySnapshot {
        .init(profile: profile, tour: profile.activity.active.flatMap { catalog.tour($0.id) })
    }

    private func commit(_ proposed: V15PlayProfile) throws {
        guard proposed != profile else { return }
        guard profile.revision < 1_000_000_000 else { throw V15PlayError.revisionLimit }
        var next = proposed
        next.revision = profile.revision + 1
        guard next.compatible(with: catalog) else { throw V15PlayError.invalidProfile }
        try store.save(next, catalog: catalog)
        profile = next
    }

    func beginTour(_ id: String) throws -> V15PlayEvent {
        guard catalog.tour(id) != nil else { throw V15PlayError.unavailable }
        var engine = try V15ActivityEngine(catalog: catalog.activities, state: profile.activity)
        guard engine.begin(id) else { throw V15PlayError.unavailable }
        var next = profile
        next.activity = engine.state
        next.catalogSignature = catalog.signature
        try commit(next)
        return .tourStarted
    }

    func cancelTour() throws -> V15PlayEvent {
        guard profile.activity.active != nil else { throw V15PlayError.unavailable }
        var engine = try V15ActivityEngine(catalog: catalog.activities, state: profile.activity)
        engine.cancel()
        var next = profile
        next.activity = engine.state
        try commit(next)
        return .tourCancelled
    }

    // Qualified GPU receipts originate in NYCV8PreviewModel.publishInterior.
    // Input alone cannot create a visit. Do not consume a city receipt while
    // paused, in another domain, in a vehicle or outside the bounded site.
    func observe(_ sample: V13VisitSample,
                 paused: Bool, blocked: Bool) throws -> V15PlayEvent? {
        guard !paused, !blocked, sample.epoch > closedEpoch,
              sample.epoch > 0, sample.frame > 0 else { return nil }
        guard sample.epoch > lastEpoch ||
                (sample.epoch == lastEpoch && sample.frame > lastFrame) else { return nil }
        lastEpoch = sample.epoch
        lastFrame = sample.frame
        guard sample.ground, sample.mode == "walk", abs(sample.speed) <= 1,
              let target = snapshot.nextLandmark,
              hypot(sample.x - target.x, sample.z - target.z) <= 35 else { return nil }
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
        case .completed(_, let award):
            // Lifetime accounting has a separate hard limit; clamp the last award
            // if an exceptionally old profile reaches it.
            let accepted = min(award, 1_000_000 - next.lifetimeEarned)
            next.activity.credits -= award - accepted
            guard next.recordExistingAward(accepted) else { throw V15PlayError.invalidProfile }
            next.visits = min(10000, next.visits + 1)
            try commit(next)
            return .tourCompleted(accepted)
        case .ignored, .rejected:
            return nil
        }
    }

    func invalidateScene(epoch: UInt64) {
        closedEpoch = max(closedEpoch, epoch)
    }

    func purchase(_ id: String) throws -> V15PlayEvent {
        guard let item = catalog.item(id) else { throw V15PlayError.unavailable }
        var next = profile
        try next.buy(item)
        try commit(next)
        return .itemPurchased
    }

    func equip(_ id: String) throws -> V15PlayEvent {
        guard let item = catalog.item(id) else { throw V15PlayError.unavailable }
        var next = profile
        try next.equip(item)
        try commit(next)
        return .equipmentChanged
    }

    func startPattern(_ id: String) throws -> V15PlayEvent {
        guard let level = V15PatternLevel.find(id),
              profile.patternUnlocked(level),
              profile.puzzle == nil else { throw V15PlayError.unavailable }
        var next = profile
        next.puzzle = .init(levelID: id)
        try commit(next)
        return .puzzleStarted
    }

    func beginPatternAnswer() throws -> V15PlayEvent {
        guard var puzzle = profile.puzzle, puzzle.start() else {
            throw V15PlayError.unavailable
        }
        var next = profile
        next.puzzle = puzzle
        try commit(next)
        return .puzzleStarted
    }

    func reviewPattern() throws -> V15PlayEvent {
        guard var puzzle = profile.puzzle, puzzle.review() else {
            throw V15PlayError.unavailable
        }
        var next = profile
        next.puzzle = puzzle
        try commit(next)
        return .puzzleReview
    }

    func answerPattern(_ symbol: V15PatternSymbol) throws -> V15PlayEvent {
        guard var puzzle = profile.puzzle else { throw V15PlayError.unavailable }
        var next = profile
        let answer = puzzle.answer(symbol)
        next.puzzle = puzzle
        let event: V15PlayEvent
        switch answer {
        case .ignored: throw V15PlayError.unavailable
        case .incorrect: event = .puzzleIncorrect
        case .correct: event = .puzzleCorrect
        case .finished:
            // Completion and reward commit atomically. A reopened completed
            // session cannot claim again, even after a process restart.
            event = .puzzleCompleted(next.recordPattern(puzzle))
        }
        try commit(next)
        return event
    }

    func closePattern() throws -> V15PlayEvent {
        guard profile.puzzle != nil else { throw V15PlayError.unavailable }
        var next = profile
        next.puzzle = nil
        try commit(next)
        return .puzzleClosed
    }
}
