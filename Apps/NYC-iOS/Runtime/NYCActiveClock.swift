import Foundation

/// Native monotonic input only. Background intervals never consume active budgets.
struct NYCActiveClock {
    private(set) var active = false
    private(set) var elapsed: TimeInterval = 0
    private var last: TimeInterval?
    mutating func update(now: TimeInterval, active next: Bool) -> Bool {
        guard now.isFinite, now >= 0, last.map({now >= $0}) ?? true else { return false }
        if let prior = last, active { elapsed += now-prior }
        last=now;active=next
        return true
    }
}
/// One deadline per transaction, independent of subphase, and no JS phase
/// packet can renew it. Monotonic units must refer to actual completed GPU work.
struct NYCMaintenanceBudget {
    struct Ticket: Equatable {
        let scope: NYCRuntimeSupervisor.Scope
        let id: UUID
    }
    private(set) var ticket: Ticket?
    private var started: TimeInterval = 0
    private var progressed: TimeInterval = 0
    private var units: UInt64 = 0
    mutating func begin(scope: NYCRuntimeSupervisor.Scope, activeNow: TimeInterval) -> Ticket? {
        guard ticket == nil, activeNow.isFinite, activeNow >= 0 else {return nil}
        let t=Ticket(scope:scope,id:UUID())
        ticket=t;started=activeNow;progressed=activeNow;units=0
        return t
    }
    func failure(at activeNow: TimeInterval) -> String? {
        guard ticket != nil else{return nil}
        guard activeNow.isFinite,activeNow>=progressed else{return "invalid-active-clock"}
        if activeNow-started>=120{return "gpu-maintenance-deadline"}
        if activeNow-progressed>=45{return "gpu-maintenance-stalled"}
        return nil
    }
    mutating func advance(_ t: Ticket, completedUnits:UInt64, activeNow:TimeInterval)->Bool {
        guard t==ticket,completedUnits>units,failure(at:activeNow)==nil else{return false}
        units=completedUnits;progressed=activeNow;return true
    }
    mutating func complete(_ t:Ticket,activeNow:TimeInterval)->Bool {
        guard t==ticket,units>0,failure(at:activeNow)==nil else{return false}
        ticket=nil;return true
    }
    mutating func cancel(){ticket=nil}
}
