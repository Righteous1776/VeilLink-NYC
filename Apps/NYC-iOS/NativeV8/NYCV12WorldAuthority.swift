import Foundation

/// The renderer's single simulation owner. Only value snapshots cross system
/// boundaries; no GPU allocation or wall-clock dependency in the reducer.
struct V12WorldClock {
    static let quantum = 1.0 / 60.0
    private(set) var tick: UInt64 = 0
    private(set) var discardedSeconds: Double = 0
    private var remainder: Double = 0

    mutating func advance(_ delta: Double) -> Double {
        guard delta.isFinite, delta > 0 else { return 0 }
        // Never replay suspension or a long renderer stall as world motion.
        guard delta <= 0.25 else { discardedSeconds += delta; resetFraction(); return 0 }
        let admitted = min(delta, 0.1)
        discardedSeconds += delta - admitted
        remainder += admitted
        let steps = min(6, Int((remainder + 1e-12) / Self.quantum))
        let elapsed = Double(steps) * Self.quantum
        remainder = max(0, remainder - elapsed)
        tick += UInt64(steps)
        return elapsed
    }

    mutating func restore(tick:UInt64)->Bool{
        guard tick<=60*60*24*366*60 else{return false}
        self.tick=tick;remainder=0;discardedSeconds=0;return true
    }
    mutating func resetFraction() {
        discardedSeconds += remainder
        remainder = 0
    }
    var seconds: Double { Double(tick) * Self.quantum }
}

enum V12EntityKind: UInt8, Hashable { case traffic, pedestrian, parkedVehicle }
struct V12EntityKey: Hashable {
    let kind: V12EntityKind
    let id: UInt32
}
struct V12EntityObservation {
    let key: V12EntityKey
    let x: Double
    let z: Double
}
struct V12SimulationCell: Hashable {
    let x: Int32
    let z: Int32
}
enum V12SimulationLOD: Int, CaseIterable {
    case near, regular, distant, statistical
    // Provisional scheduling targets, not currently applied to traffic physics.
    var targetHz: Int { [60, 20, 5, 1][rawValue] }
}
struct V12EntityRecord {
    let observation: V12EntityObservation
    let cell: V12SimulationCell
    let lod: V12SimulationLOD
}
struct V12EntityEvent {
    enum Action: Equatable { case admitted, retired, relocated, lodChanged }
    let tick: UInt64
    let key: V12EntityKey
    let action: Action
}
struct V12WorldSnapshot {
    let tick: UInt64
    let seconds: Double
    let entities: [V12EntityKey: V12EntityRecord]
    let cells: [V12SimulationCell: [V12EntityKey]]
    let events: [V12EntityEvent]
}

/// Snapshot reconciliation is authoritative for the observed actor population,
/// not for unobserved C++ internals. The traffic core still owns its behavior.
struct V12WorldAuthority {
    private(set) var clock = V12WorldClock()
    private(set) var snapshot = V12WorldSnapshot(tick: 0, seconds: 0, entities: [:], cells: [:], events: [])
    private(set) var admitted: UInt64 = 0
    private(set) var retired: UInt64 = 0
    private(set) var rejectedSnapshots: UInt64 = 0
    private(set) var invalidObservations: UInt64 = 0
    static let capacity = 4096

    mutating func advance(_ delta: Double) -> Double { clock.advance(delta) }
    mutating func resetFraction() { clock.resetFraction() }
    mutating func restoreClock(tick:UInt64)->Bool{
        guard snapshot.entities.isEmpty,clock.restore(tick:tick) else{return false}
        snapshot = .init(tick:clock.tick,seconds:clock.seconds,entities:[:],cells:[:],events:[])
        return true
    }

    mutating func reconcile(_ observations: [V12EntityObservation], observerX: Double, observerZ: Double) {
        guard observerX.isFinite, observerZ.isFinite, observations.count <= Self.capacity else {
            rejectedSnapshots += 1
            return
        }
        var records: [V12EntityKey: V12EntityRecord] = [:]
        var cells: [V12SimulationCell: [V12EntityKey]] = [:]
        var events: [V12EntityEvent] = []
        func ordered(_ a: V12EntityKey, _ b: V12EntityKey) -> Bool {
            a.kind.rawValue == b.kind.rawValue ? a.id < b.id : a.kind.rawValue < b.kind.rawValue
        }
        for observation in observations {
            guard observation.x.isFinite, observation.z.isFinite,
                  abs(observation.x) <= 1_000_000, abs(observation.z) <= 1_000_000,
                  records[observation.key] == nil else {
                invalidObservations += 1
                rejectedSnapshots += 1
                return // atomic: invalid input cannot falsely retire existing actors
            }
            let cell = V12SimulationCell(x: Int32(floor(observation.x / 64)), z: Int32(floor(observation.z / 64)))
            let distance = hypot(observation.x - observerX, observation.z - observerZ)
            let lod: V12SimulationLOD = distance <= 64 ? .near : distance <= 176 ? .regular : distance <= 512 ? .distant : .statistical
            records[observation.key] = V12EntityRecord(observation: observation, cell: cell, lod: lod)
            cells[cell, default: []].append(observation.key)
        }
        for key in records.keys.sorted(by: ordered) {
            guard let record = records[key] else { continue }
            if let old = snapshot.entities[key] {
                if old.cell != record.cell { events.append(.init(tick: clock.tick, key: key, action: .relocated)) }
                if old.lod != record.lod { events.append(.init(tick: clock.tick, key: key, action: .lodChanged)) }
            } else {
                admitted += 1
                events.append(.init(tick: clock.tick, key: key, action: .admitted))
            }
        }
        for key in snapshot.entities.keys.sorted(by: ordered) where records[key] == nil {
            retired += 1
            events.append(.init(tick: clock.tick, key: key, action: .retired))
        }
        for cell in Array(cells.keys) { cells[cell]?.sort(by: ordered) }
        snapshot = V12WorldSnapshot(tick: clock.tick, seconds: clock.seconds, entities: records, cells: cells, events: events)
    }
}

/// Monotonic sampling for the independent candidate. WorldClock remains the
/// sole fixed-step quantizer; the driver does not invent ticks on missed pulses.
struct V12SimulationCadence {
    private var last:Double?
    mutating func reset(){last=nil}
    mutating func sample(now:Double,active:Bool)->Double {
        guard active,now.isFinite else{reset();return 0}
        let previous=last;last=now
        guard let previous,now>=previous else{return 0}
        return now-previous
    }
}

/// One immutable latest value per scope. Single producer; readers never wait
/// on a simulation or render operation, only the short copy-out critical section.
final class V12ScopedMailbox<Value> {
    private let lock=NSLock()
    private var slot:(epoch:UInt64,value:Value)?
    func publish(_ value:Value,epoch:UInt64){
        lock.lock();defer{lock.unlock()}
        guard slot.map({epoch >= $0.epoch}) ?? true else{return}
        slot=(epoch,value)
    }
    func read(epoch:UInt64)->Value?{
        lock.lock();defer{lock.unlock()}
        guard let slot,slot.epoch==epoch else{return nil}
        return slot.value
    }
}
