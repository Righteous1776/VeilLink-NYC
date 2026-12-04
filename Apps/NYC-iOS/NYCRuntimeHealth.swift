import Foundation

/// Pure policy, driven by native monotonic time. No WebKit or UIKit dependency.
struct NYCRuntimeHealth {
    enum Action: Equatable { case idle, ping(Int), failure(String) }
    struct Sample: Codable {
        let frames: Int
        let maintenanceUnits: Int
        let phase: String
        let completionKind: String
        let contextLost: Bool
        let quality: String
        var valid: Bool {
            frames >= 0 && maintenanceUnits >= 0 &&
            ["running", "maintenance", "paused", "failed"].contains(phase) &&
            ["gpu-completed", "submitted-only"].contains(completionKind) &&
            ["original", "compatibility-direct"].contains(quality)
        }
    }
    private(set) var active = false
    private(set) var failed = false
    private var sequence = 0
    private var outstanding: (token: Int, since: TimeInterval)?
    private var nextPing: TimeInterval = 0
    private var lastProgress: TimeInterval = 0
    private var lastFrame: Int = -1
    private var lastMaintenance: Int = -1
    private var maintenanceSince: TimeInterval?
    private var lastPhase = "running"
    private var lastCompletionKind = ""

    mutating func start(now: TimeInterval, active: Bool) {
        self.active = active; failed = false; outstanding = nil
        nextPing = now; lastProgress = now; lastFrame = -1; lastMaintenance = -1
        maintenanceSince = nil; lastPhase = "running"; lastCompletionKind = ""
    }
    mutating func setActive(_ value: Bool, now: TimeInterval) {
        guard active != value else { return }
        active = value; outstanding = nil; nextPing = now; lastProgress = now
        maintenanceSince = nil
    }
    private mutating func fail(_ reason: String) -> Action {
        failed = true; outstanding = nil
        return .failure(reason)
    }
    mutating func tick(now: TimeInterval) -> Action {
        guard active, !failed else { return .idle }
        if let pending = outstanding, now - pending.since >= 15 { return fail("web-content-unresponsive") }
        if let since = maintenanceSince, now - since >= 120 { return fail("gpu-maintenance-deadline") }
        if now - lastProgress >= (lastPhase == "maintenance" ? 45 : 30) { return fail("frame-progress-timeout") }
        guard outstanding == nil, now >= nextPing else { return .idle }
        sequence += 1; outstanding = (sequence, now); nextPing = now + 5
        return .ping(sequence)
    }
    mutating func receive(token: Int, now: TimeInterval, sample: Sample?) -> Action {
        guard active, !failed, outstanding?.token == token else { return .idle }
        outstanding = nil
        guard let sample = sample, sample.valid else { return fail("invalid-runtime-heartbeat") }
        if sample.contextLost || sample.phase == "failed" { return fail("runtime-gpu-failure") }
        if sample.frames < lastFrame || sample.maintenanceUnits < lastMaintenance { return fail("runtime-counter-regression") }
        if !lastCompletionKind.isEmpty && lastCompletionKind != sample.completionKind { return fail("runtime-completion-kind-changed") }
        // A live JS timer alone does not prove GPU progress. Native active state
        // is authoritative; a page claiming paused in foreground gets no free timeout.
        if sample.frames > lastFrame || (sample.phase == "maintenance" && sample.maintenanceUnits > lastMaintenance) {
            lastProgress = now
        }
        if sample.phase == "maintenance" {
            if maintenanceSince == nil { maintenanceSince = now }
        } else { maintenanceSince = nil }
        lastFrame = sample.frames; lastMaintenance = sample.maintenanceUnits
        lastPhase = sample.phase; lastCompletionKind = sample.completionKind
        return .idle
    }
    func accepts(token: Int) -> Bool { active && !failed && outstanding?.token == token }
}
