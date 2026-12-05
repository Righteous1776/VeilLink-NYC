import Foundation

/// V7 candidate: pure reducer. A04 owns the MainActor host and executes effects.
/// No WebKit, IO, timer, global clock or implicit state mutation here.
struct NYCRuntimeSupervisor {
    enum State: String, CaseIterable {
        case cold, preflight, booting, warming, proving, running, maintenance
        case suspended, resuming, recovering, failed, terminating, terminated
    }
    enum Backend: String { case webgpu, webgl2 }
    enum Quality: String { case original, compatibilityDirect = "compatibility-direct" }
    enum Visual: String { case verified, unverified, suspect, failed }
    enum Completion: String { case gpuCompleted = "gpu-completed", submittedOnly = "submitted-only" }
    struct Scope: Equatable {
        let sessionID: UUID
        let generation: UInt64
        let epoch: UInt64
    }
    struct Frame: Equatable {
        let viewportRevision: UInt64
        let width: Int
        let height: Int
        let backend: Backend
        let quality: Quality
        let submitted: UInt64
        let completed: UInt64?
        let completion: Completion
        let visual: Visual
        let sampleID: String?
        var verified: Bool {
            width > 1 && height > 1 && submitted > 0 &&
            completion == .gpuCompleted && completed.map { $0 > 0 && $0 <= submitted } == true &&
            visual == .verified && sampleID.map { !$0.isEmpty && $0.utf8.count <= 128 } == true
        }
    }
    /// Values are issued by the native proof verifier, NOT trusted JS claims.
    struct ProofSample: Equatable {
        let requestToken: UInt64
        let frame: Frame
        let activeMilliseconds: UInt64
        let checkpointSequence: UInt64?
        let checkpointFrame: UInt64?
    }
    enum Event {
        case launch, preflightOK, resourcesReady
        case firstFrameVerified(Frame)
        case proofSample(ProofSample)
        case maintenanceBegin, maintenanceComplete
        case nativeInactive, nativeActive
        case resourcesRevalidated(Frame), rebuildRequired, resumeFreshHost
        case classifiedFault(String)
        case newGenerationCreated
        case budgetExhausted, authorizedRetry
        case exitRequested, cleanupDeadlineOrComplete
    }
    enum Origin { case native, observation }
    enum Effect: Equatable {
        case input(Bool), releaseInputs, invalidateProbes, cancelGPU
        case preflight, boot, warm, prove, monitor
        case suspend, revalidate, checkpointBestEffort
        case detachHost, requestRecovery, showFailure
        case recordFault(String), terminate, cleanupComplete
    }
    struct Command: Equatable {
        let scope: Scope
        let effect: Effect
    }

    private(set) var state: State = .cold
    private(set) var scope: Scope
    private(set) var inputEnabled = false
    private(set) var firstFault: String?
    private(set) var viewport: Frame?
    private(set) var suspendedFrom: State?
    private(set) var proofCount = 0
    private var firstProofTime: UInt64?
    private var lastProofTime: UInt64?
    private var lastProofFrame: UInt64?
    private var lastProofToken: UInt64?
    private var checkpointVerified = false
    private var expectedQuality: Quality = .original

    init(sessionID: UUID = UUID()) { scope = .init(sessionID: sessionID, generation: 0, epoch: 0) }

    private mutating func clearProof() {
        proofCount = 0; firstProofTime = nil; lastProofTime = nil
        lastProofFrame = nil; lastProofToken = nil; checkpointVerified = false
    }
    private mutating func nextEpoch() {
        scope = .init(sessionID: scope.sessionID, generation: scope.generation, epoch: scope.epoch + 1)
        clearProof()
    }
    private mutating func nextGeneration() {
        scope = .init(sessionID: scope.sessionID, generation: scope.generation + 1, epoch: 0)
        viewport = nil; suspendedFrom = nil; clearProof()
    }
    private func commands(_ effects: [Effect]) -> [Command] { effects.map { .init(scope: scope, effect: $0) } }
    private mutating func freeze(_ effects: inout [Effect]) {
        inputEnabled = false
        effects += [.input(false), .releaseInputs, .invalidateProbes]
    }
    private func matchesViewport(_ f: Frame) -> Bool {
        guard let v = viewport else { return false }
        return v.viewportRevision == f.viewportRevision && v.width == f.width && v.height == f.height &&
            v.backend == f.backend && v.quality == f.quality
    }
    private mutating func beginRecovery(_ reason: String, effects: inout [Effect]) {
        if firstFault == nil { firstFault = String(reason.prefix(160)) }
        state = .recovering
        freeze(&effects)
        // Invalidate old callbacks immediately, before host detach.
        nextGeneration()
        effects += [.recordFault(firstFault ?? "unknown"), .cancelGPU, .detachHost, .requestRecovery]
    }

    /// Origin is classified by the native host. Lifecycle, proof, recovery and
    /// authorization events must be created by native code after validation.
    /// A JS packet alone can NEVER call a state-changing event in this reducer.
    @discardableResult
    mutating func reduce(_ event: Event, scope incoming: Scope, origin: Origin = .native) -> [Command] {
        guard incoming == scope, origin == .native else { return [] }
        var effects: [Effect] = []
        switch (state, event) {
        case (.cold, .launch):
            state = .preflight; effects = [.input(false), .preflight]
        case (.preflight, .preflightOK):
            state = .booting; effects = [.boot]
        case (.booting, .resourcesReady):
            state = .warming; effects = [.warm]
        case (.warming, .firstFrameVerified(let frame)):
            guard frame.verified, frame.quality == expectedQuality else { return [] }
            viewport = frame; clearProof(); state = .proving
            effects = [.input(false), .prove, .monitor]
        case (.proving, .proofSample(let sample)):
            let f = sample.frame
            guard matchesViewport(f), f.verified, f.quality == expectedQuality,
                  let completed = f.completed, completed >= (viewport?.completed ?? 0),
                  lastProofToken.map({ sample.requestToken > $0 }) ?? true,
                  lastProofTime.map({ sample.activeMilliseconds > $0 }) ?? true,
                  lastProofFrame.map({ completed > $0 }) ?? true else { return [] }
            if firstProofTime == nil { firstProofTime = sample.activeMilliseconds }
            lastProofTime = sample.activeMilliseconds; lastProofFrame = completed
            lastProofToken = sample.requestToken; proofCount += 1
            if let seq = sample.checkpointSequence, seq > 0,
               let savedFrame = sample.checkpointFrame, savedFrame > 0, savedFrame <= completed,
               savedFrame >= (viewport?.completed ?? 0) { checkpointVerified = true }
            if proofCount >= 3, let start = firstProofTime,
               sample.activeMilliseconds - start >= 8000, checkpointVerified {
                state = .running; inputEnabled = true
                effects = [.input(true), .monitor]
            }
        case (.running, .maintenanceBegin):
            state = .maintenance; freeze(&effects); clearProof()
        case (.maintenance, .maintenanceComplete):
            state = .proving; clearProof(); effects = [.prove, .monitor]
        case (.suspended, .nativeActive):
            nextEpoch(); state = .resuming; effects = [.input(false), .revalidate]
        case (.resuming, .resourcesRevalidated(let frame)):
            // If initialization was incomplete, A04/A05 must rebuild; a fresh
            // frame alone cannot bypass preflight, resource construction or warmup.
            guard let prior = suspendedFrom,
                  [.proving,.running,.maintenance,.resuming].contains(prior),
                  frame.verified, frame.quality == expectedQuality else { return [] }
            viewport = frame; clearProof(); state = .proving; effects = [.prove,.monitor]
        case (.resuming, .resumeFreshHost):
            // A lifecycle retirement is not a renderer fault or an authorized
            // retry. Never reuse the retired WebView or its proof.
            nextGeneration(); state = .preflight; effects = [.input(false), .preflight]
        case (.resuming, .rebuildRequired):
            beginRecovery("resume-rebuild-required", effects: &effects)
        case (.recovering, .newGenerationCreated):
            state = .preflight; effects = [.preflight]
        case (.recovering, .budgetExhausted):
            state = .failed; effects = [.showFailure]
        case (.failed, .authorizedRetry):
            state = .recovering; nextGeneration()
            effects = [.input(false), .invalidateProbes, .detachHost, .requestRecovery]
        case (.terminating, .cleanupDeadlineOrComplete):
            state = .terminated; effects = [.cleanupComplete]
        default:
            let activeStates: Set<State> = [.preflight,.booting,.warming,.proving,.running,.maintenance,.resuming]
            switch event {
            case .nativeInactive where activeStates.contains(state):
                suspendedFrom = state; state = .suspended
                freeze(&effects); nextEpoch()
                effects += [.checkpointBestEffort,.cancelGPU,.detachHost,.suspend]
            case .classifiedFault(let reason) where activeStates.contains(state):
                beginRecovery(reason, effects: &effects)
            case .exitRequested where state != .cold && state != .terminating && state != .terminated:
                state = .terminating; freeze(&effects); nextEpoch()
                effects += [.checkpointBestEffort,.cancelGPU,.detachHost,.terminate]
            default: return []
            }
        }
        return commands(effects)
    }
}
