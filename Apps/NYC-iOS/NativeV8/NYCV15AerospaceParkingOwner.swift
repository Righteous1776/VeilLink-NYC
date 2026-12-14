import Foundation

/// A live scene owner supplies these facts after its world/clearance checks.
/// This is not a file decoder or a candidate-to-authority conversion.
struct V15ParkingOwnerAccess {
    let world:V15ParkingWorldEvidence
    let scope,tick:UInt64
    let gameSeconds:Double
    let resident:Set<V15ParkingCell>
    let drawable,confirmedVisible,clearance:Set<String>
    let sharedHeadroom:Int
    var valid:Bool {
        world.valid && scope>0 && tick>0 && gameSeconds.isFinite && gameSeconds>=0 &&
        resident.count<=4096 && resident.allSatisfy(\.valid) &&
        drawable.isSubset(of:world.admittedSlots) &&
        confirmedVisible.isSubset(of:drawable) &&
        clearance.isSubset(of:world.admittedSlots) &&
        (0...V15ParkingMetalPack.packBudget).contains(sharedHeadroom)
    }
}

/// Read-only contextual UI identity. Never contains a claim or teleport
/// token. The existing mobility owner must independently authorize entry.
struct V15ParkingInteractionHint:Equatable,Identifiable {
    let id:String
    let generation:UInt64
    let family:V15ParkingFamily
    let distance:Double
}

struct V15ParkingOwnerOutput {
    let scene:V15ParkingSceneSnapshot
    let hints:[V15ParkingInteractionHint]
    let acceptedCompletions:Int
}

/// Lives only on the original simulation executor. No new timer, actor,
/// native world handle, gameplay controller or save authority.
struct V15ParkingOwnerSession {
    enum Fault:Error,Equatable {case staleScope,staleTick,wrongWorld,invalidAccess}
    private(set) var registry:V15ParkingRegistry
    let world:V15ParkingWorldEvidence
    private let catalog:V15ParkingCatalog
    private var scope:UInt64=0
    private var tick:UInt64=0
    private var lastTime:Double=0
    private var discardThrough:UInt64=0
    private var lastCompletedFrame:UInt64=0

    init(catalog:V15ParkingCatalog,world:V15ParkingWorldEvidence)throws {
        var registry=try V15ParkingRegistry(catalog:catalog)
        try registry.qualify(world)
        self.registry=registry;self.world=world;self.catalog=catalog
    }

    func fixedCoverage(frame:UInt64,evidence:[V15FixedVehicleSceneEvidence])->V15FixedVehicleCoverage?{
        V15FixedVehicleCoverage.inspect(catalog:catalog,display:registry.display,
            world:.init(revision:world.revision,epoch:world.epoch),frame:frame,evidence:evidence)
    }
    /// The caller is the same serialized simulation owner. The closure
    /// may use the existing model's atomic mobility transaction only.
    mutating func transactRegistry<T>(_ body:(inout V15ParkingRegistry)throws->T)rethrows->T{
        try body(&registry)
    }
    mutating func suspend(){
        discardThrough=max(discardThrough,tick)
        registry.retainPresentation(visible:[],throughFrame:tick)
    }

    mutating func step(access:V15ParkingOwnerAccess,visitor:V15ParkingVisitor?,
                       completions:[V15ParkingRendered],
                       completedFrame:V15ParkingCompletedFrame?=nil)throws->V15ParkingOwnerOutput {
        guard access.valid,completions.count<=64 else{throw Fault.invalidAccess}
        guard access.world==world else{throw Fault.wrongWorld}
        if let completedFrame {
            guard completedFrame.valid,completedFrame.revision==world.revision,
                  completedFrame.epoch==world.epoch,completions.isEmpty else{throw Fault.invalidAccess}
        }
        guard access.scope>=scope else{throw Fault.staleScope}
        guard access.tick>=tick,access.gameSeconds>=lastTime else{throw Fault.staleTick}
        // Work on a copy. An invalid clock or malformed context cannot
        // partially mutate the authoritative registry.
        var next=registry
        let changedScope=access.scope != scope
        if changedScope{next.retainPresentation(visible:[],throughFrame:access.tick)}
        let completionFence=changedScope ? access.tick:discardThrough
        try next.advance(gameSeconds:access.gameSeconds)
        let residentIDs=Set(next.display.filter{access.resident.contains($0.slot.cell)}.map(\.id))
        let draw=access.drawable.intersection(residentIDs)
        let confirmed=access.confirmedVisible.intersection(draw)
        next.retainPresentation(visible:confirmed,throughFrame:access.tick)
        var accepted=0
        var completedFloor=changedScope ? access.tick:lastCompletedFrame
        var samples=completions
        if let completedFrame,!changedScope,completedFrame.frame>max(completedFloor,completionFence),
           completedFrame.frame<=access.tick,access.tick-completedFrame.frame<=120 {
            next.reconcileCompletedFrame(rendered:Set(completedFrame.rendered.map(\.slotID)).intersection(confirmed),frame:completedFrame.frame)
            samples=completedFrame.rendered;completedFloor=completedFrame.frame
        }
        // Replies in the first pulse of a new scope are never consumed.
        if !changedScope {
            for sample in samples.sorted(by:{
                $0.frame==$1.frame ? $0.slotID<$1.slotID:$0.frame<$1.frame
            }){
                guard confirmed.contains(sample.slotID),sample.frame>completionFence,sample.frame<=access.tick,
                      access.tick-sample.frame<=120 else{continue}
                do{try next.acceptRendered(sample);accepted+=1}catch{continue}
            }
        }
        let scene=V15ParkingSceneSnapshot(world:world,display:next.display,
            candidateDrawSlots:draw,sharedHeadroom:access.sharedHeadroom)
        guard scene.valid else{throw Fault.invalidAccess}
        var hints=[V15ParkingInteractionHint]()
        if let visitor,visitor.valid,visitor.epoch==world.epoch,
           visitor.frame==access.tick,visitor.gameSeconds==access.gameSeconds {
            hints=next.nearby(visitor).filter{
                confirmed.contains($0.id) && access.clearance.contains($0.id)
            }.map{
                .init(id:$0.id,generation:$0.generation,family:$0.slot.family,
                      distance:visitor.position.horizontalDistance($0.slot.access))
            }
        }
        registry=next;scope=access.scope;tick=access.tick;lastTime=access.gameSeconds;discardThrough=completionFence;lastCompletedFrame=completedFloor
        return .init(scene:scene,hints:hints,acceptedCompletions:accepted)
    }
}
