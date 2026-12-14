import Foundation

/// Gameplay-only parking in authored fictional expansion parcels. No real
/// airport or military facility coordinates, operational procedures or weapons.
struct V15ParkingCell: Hashable, Codable {
    let x,z:Int
    var valid:Bool { (-16384...16384).contains(x) && (-16384...16384).contains(z) }
    static func containing(x:Double,z:Double)->Self? {
        guard x.isFinite,z.isFinite,abs(x)<=1_000_000,abs(z)<=1_000_000 else{return nil}
        return .init(x:Int(floor(x/64)),z:Int(floor(z/64)))
    }
}

struct V15ParkingPoint: Codable, Equatable {
    let x,y,z:Double
    var valid:Bool {
        [x,y,z].allSatisfy(\.isFinite) && abs(x)<=1_000_000 && abs(z)<=1_000_000 && abs(y)<=10000
    }
    func horizontalDistance(_ other:Self)->Double { hypot(x-other.x,z-other.z) }
}

enum V15ParkingFamily: String, Codable, CaseIterable {
    case service="baggage-tractor"
    case passenger="narrowbody-airliner"
    case shuttle="scifi-shuttle"
    case freighter="scifi-freighter"

    var title:String {
        switch self {
        case .service:return "行李牵引车"
        case .passenger:return "民航客机"
        case .shuttle:return "科幻穿梭飞船"
        case .freighter:return "科幻货运飞船"
        }
    }
    // Display and interaction are authored for a fictional game scene.
    // These are bounds on a game UI, not real vehicle dimensions.
    var maxInteractionDistance:Double { 3 }
}

struct V15ParkingSlot: Codable, Equatable, Identifiable {
    let id,parcel:String
    let family:V15ParkingFamily
    let cell:V15ParkingCell
    let model,access:V15ParkingPoint
    let refreshSeconds:Double
    let heading:Double

    var valid:Bool {
        V15ParkingCatalog.validID(id) && V15ParkingCatalog.validID(parcel) &&
        cell.valid && model.valid && access.valid &&
        V15ParkingCell.containing(x:model.x,z:model.z)==cell &&
        V15ParkingCell.containing(x:access.x,z:access.z)==cell &&
        model.horizontalDistance(access)<=24 && abs(model.y-access.y)<=2 &&
        refreshSeconds.isFinite && (5...600).contains(refreshSeconds) &&
        heading.isFinite && abs(heading)<=2 * .pi
    }
}

/// A manifest never grants admission by itself. The caller must supply a
/// current, independently qualified expanded-world ownership receipt.
struct V15ParkingCatalog: Codable, Equatable {
    let schema:Int
    let worldRevision:String
    let slots:[V15ParkingSlot]

    static func validID(_ value:String)->Bool {
        !value.isEmpty && value.utf8.count<=80 &&
        value.utf8.allSatisfy{(48...57).contains($0)||(97...122).contains($0)||$0==45||$0==95}
    }
    static func validDigest(_ value:String)->Bool {
        value.utf8.count==64 && value.utf8.allSatisfy{(48...57).contains($0)||(97...102).contains($0)}
    }
    var valid:Bool {
        guard schema==1,Self.validDigest(worldRevision),!slots.isEmpty,slots.count<=64,
              slots.allSatisfy(\.valid),Set(slots.map(\.id)).count==slots.count else{return false}
        // Never instantiate two assets at one shared point or overlapping
        // access anchors; complete mesh envelopes are a separate world gate.
        for (index,slot) in slots.enumerated() {
            for other in slots.dropFirst(index+1) {
                if slot.model.horizontalDistance(other.model)<1 ||
                    slot.access.horizontalDistance(other.access)<1 {return false}
            }
        }
        return true
    }
    static func decode(_ data:Data)throws->Self {
        guard !data.isEmpty,data.count<=128*1024 else{throw V15ParkingFault.invalidCatalog}
        let result=try JSONDecoder().decode(Self.self,from:data)
        guard result.valid else{throw V15ParkingFault.invalidCatalog}
        return result
    }
}

enum V15ParkingFault:Error,Equatable {
    case invalidCatalog,unqualifiedWorld,unknownSlot,staleObservation,unavailable
    case wrongOwner,tooFar,busy
}

/// Data supplied by the real expansion owner only, not by a menu or a
/// terrain-only asset candidate. An accepted cell is not sufficient;
/// placement, access path, occupancy and mesh envelope are per-slot gates.
struct V15ParkingWorldEvidence: Equatable {
    let revision:String
    let epoch:UInt64
    let expandedCells:Set<V15ParkingCell>
    let admittedSlots:Set<String>
    var valid:Bool {
        V15ParkingCatalog.validDigest(revision) && epoch>0 &&
        !expandedCells.isEmpty && expandedCells.count<=4096 &&
        expandedCells.allSatisfy(\.valid) &&
        admittedSlots.count<=64 && admittedSlots.allSatisfy(V15ParkingCatalog.validID)
    }
}

struct V15ParkingLease:Equatable,Hashable {
    let slotID:String
    let epoch,serial:UInt64
}

enum V15ParkingAvailability:Equatable {
    case parked
    case occupied(V15ParkingLease)
    case waiting(until:Double)
}

struct V15ParkingRendered:Equatable {
    let slotID:String
    let epoch,frame:UInt64
    let worldRevision:String
    let originalModel:Bool
    // Must come from a completed renderer frame for this slot instance.
    let generation:UInt64
}

struct V15ParkingVisitor:Equatable {
    let epoch,frame:UInt64
    let position:V15ParkingPoint
    let onFoot,outdoors:Bool
    let gameSeconds:Double
    var valid:Bool {
        epoch>0 && frame>0 && position.valid && gameSeconds.isFinite && gameSeconds>=0
    }
}

struct V15ParkingDisplay:Equatable,Identifiable {
    let slot:V15ParkingSlot
    let availability:V15ParkingAvailability
    let generation:UInt64
    var id:String{slot.id}
}

/// Single-owner, in-memory session. No city checkpoint modifications or
/// teleport. Refresh uses simulation time, not wall clock; unloaded slots
/// can reappear only once their world and render proof is current.
struct V15ParkingRegistry {
    private struct State {
        let slot:V15ParkingSlot
        var availability:V15ParkingAvailability = .parked
        var generation:UInt64=1
        var rendered:V15ParkingRendered?
        var presentationFloor:UInt64=0
    }
    private let catalog:V15ParkingCatalog
    private var world:V15ParkingWorldEvidence?
    private var states:[String:State]=[:]
    private var serial:UInt64=0
    private var highestWorldEpoch:UInt64=0
    private var lastTime:Double=0
    private var lastVisitorFrame:UInt64=0
    private(set) var activeLease:V15ParkingLease?

    init(catalog:V15ParkingCatalog)throws {
        guard catalog.valid else{throw V15ParkingFault.invalidCatalog}
        self.catalog=catalog
    }

    mutating func qualify(_ evidence:V15ParkingWorldEvidence)throws {
        guard evidence.valid,evidence.revision==catalog.worldRevision,
              evidence.admittedSlots.isSubset(of:Set(catalog.slots.map(\.id))) else{
            throw V15ParkingFault.unqualifiedWorld
        }
        if let current=world {
            guard evidence.epoch>=current.epoch else{throw V15ParkingFault.unqualifiedWorld}
            if evidence.epoch==current.epoch {
                guard evidence==current else{throw V15ParkingFault.unqualifiedWorld}
                return
            }
        }
        guard evidence.epoch>highestWorldEpoch else{throw V15ParkingFault.unqualifiedWorld}
        for slot in catalog.slots where evidence.admittedSlots.contains(slot.id) {
            guard evidence.expandedCells.contains(slot.cell) else{throw V15ParkingFault.unqualifiedWorld}
        }
        world=evidence
        highestWorldEpoch=evidence.epoch
        states=Dictionary(uniqueKeysWithValues:catalog.slots.filter{
            evidence.admittedSlots.contains($0.id)
        }.map{($0.id,State(slot:$0))})
        activeLease=nil
        lastVisitorFrame=0
        lastTime=0
    }

    mutating func invalidateWorld() {
        world=nil
        states.removeAll()
        activeLease=nil
        lastVisitorFrame=0
        lastTime=0
    }

    var display:[V15ParkingDisplay] {
        states.values.sorted{$0.slot.id<$1.slot.id}.map{
            .init(slot:$0.slot,availability:$0.availability,generation:$0.generation)
        }
    }

    mutating func acceptRendered(_ sample:V15ParkingRendered)throws {
        guard let world,sample.epoch==world.epoch,sample.worldRevision==world.revision,
              sample.frame>0,sample.originalModel else{throw V15ParkingFault.staleObservation}
        guard var state=states[sample.slotID] else{throw V15ParkingFault.unknownSlot}
        guard case .parked=state.availability,state.generation==sample.generation,
              sample.frame>state.presentationFloor,sample.frame>(state.rendered?.frame ?? 0) else{throw V15ParkingFault.staleObservation}
        state.rendered=sample
        states[sample.slotID]=state
    }

    /// On the simulation owner, clear stale presentation before exposing
    /// contextual interactions. This does not change ownership or refresh.
    mutating func retainPresentation(visible:Set<String>,throughFrame:UInt64) {
        for id in states.keys.sorted() {
            guard var state=states[id] else{continue}
            if !visible.contains(id) {
                state.presentationFloor=max(state.presentationFloor,throughFrame)
                state.rendered=nil
            }else if let sample=state.rendered,
                     sample.frame>throughFrame || throughFrame-sample.frame>120 {
                state.presentationFloor=max(state.presentationFloor,throughFrame)
                state.rendered=nil
            }
            states[id]=state
        }
    }

    /// Reconcile an independently qualified GPU frame. An omitted model
    /// may be deferred by resources or the draw budget. Never clear proof
    /// from a newer frame when an older completion is consumed.
    mutating func reconcileCompletedFrame(rendered:Set<String>,frame:UInt64){
        for id in states.keys.sorted() where !rendered.contains(id){
            guard var state=states[id] else{continue}
            state.presentationFloor=max(state.presentationFloor,frame)
            if let sample=state.rendered,sample.frame<=frame{state.rendered=nil}
            states[id]=state
        }
    }

    private func eligible(_ state:State,visitor:V15ParkingVisitor)->Bool {
        guard let world,visitor.valid,visitor.epoch==world.epoch,
              visitor.onFoot,visitor.outdoors,visitor.gameSeconds>=lastTime,
              case .parked=state.availability,
              let rendered=state.rendered,rendered.generation==state.generation,
              visitor.frame>=rendered.frame,visitor.frame-rendered.frame<=120,
              abs(visitor.position.y-state.slot.access.y)<=1.5 else{return false}
        return visitor.position.horizontalDistance(state.slot.access)<=state.slot.family.maxInteractionDistance
    }

    func nearby(_ visitor:V15ParkingVisitor)->[V15ParkingDisplay] {
        guard activeLease==nil else{return []}
        return states.values.filter{eligible($0,visitor:visitor)}.sorted{
            let a=visitor.position.horizontalDistance($0.slot.access)
            let b=visitor.position.horizontalDistance($1.slot.access)
            return a==b ? $0.slot.id<$1.slot.id:a<b
        }.map{.init(slot:$0.slot,availability:$0.availability,generation:$0.generation)}
    }

    mutating func claim(slotID:String,visitor:V15ParkingVisitor)throws->V15ParkingLease {
        guard activeLease==nil else{throw V15ParkingFault.busy}
        guard var state=states[slotID] else{throw V15ParkingFault.unknownSlot}
        guard visitor.valid,visitor.epoch==world?.epoch,visitor.frame>lastVisitorFrame,
              visitor.gameSeconds>=lastTime else{throw V15ParkingFault.staleObservation}
        guard eligible(state,visitor:visitor) else{throw V15ParkingFault.unavailable}
        guard serial<UInt64.max else{throw V15ParkingFault.unavailable}
        serial+=1
        let lease=V15ParkingLease(slotID:slotID,epoch:visitor.epoch,serial:serial)
        state.availability = .occupied(lease)
        state.rendered=nil
        states[slotID]=state
        activeLease=lease
        lastVisitorFrame=visitor.frame
        lastTime=visitor.gameSeconds
        return lease
    }

    /// Failed scene entry must rollback ownership, not spawn a duplicate.
    mutating func rollback(_ lease:V15ParkingLease)throws {
        guard activeLease==lease,var state=states[lease.slotID],
              state.availability == .occupied(lease) else{throw V15ParkingFault.wrongOwner}
        guard state.generation<UInt64.max else{throw V15ParkingFault.unavailable}
        state.generation+=1
        state.availability = .parked
        state.rendered=nil
        states[lease.slotID]=state
        activeLease=nil
    }

    /// A successful return releases the slot and begins its fixed refresh.
    mutating func returnRide(_ lease:V15ParkingLease,gameSeconds:Double)throws {
        guard activeLease==lease,var state=states[lease.slotID],
              state.availability == .occupied(lease) else{throw V15ParkingFault.wrongOwner}
        guard gameSeconds.isFinite,gameSeconds>=lastTime,
              (gameSeconds+state.slot.refreshSeconds).isFinite else{throw V15ParkingFault.staleObservation}
        state.availability = .waiting(until:gameSeconds+state.slot.refreshSeconds)
        state.rendered=nil
        states[lease.slotID]=state
        lastTime=gameSeconds
        activeLease=nil
    }

    mutating func advance(gameSeconds:Double)throws {
        guard gameSeconds.isFinite,gameSeconds>=lastTime else{throw V15ParkingFault.staleObservation}
        lastTime=gameSeconds
        for id in states.keys.sorted() {
            guard var state=states[id],case .waiting(let until)=state.availability,
                  gameSeconds>=until,state.generation<UInt64.max else{continue}
            state.generation+=1
            state.availability = .parked
            state.rendered=nil
            states[id]=state
        }
    }
}
