import Foundation

/// Batch 02/03 shared transaction. The caller owns the *existing* mobility
/// state and parking registry on the same serialized simulation lane.
/// No second player, physics controller, spawn, teleport or checkpoint.
enum V15ParkingMobilityBridge {
    enum Fault:Error,Equatable {case staleWorld,playerBusy,invalidEntry,wrongOwner,invalidExit}
    struct World:Equatable {
        let revision:String
        let epoch:UInt64
        var valid:Bool {V15ParkingCatalog.validDigest(revision) && epoch>0}
    }
    /// A receipt is issued only after the real scene/clearance preflight.
    /// Synthetic receipts belong exclusively in the portable test harness.
    struct Entry:Equatable {
        let world:World
        let slotID:String
        let instanceGeneration:UInt64
        let mobilityGeneration:UInt64
        let frame:UInt64
        let modelReady,clearanceReady,outdoor,passengerFree:Bool
        var valid:Bool {
            world.valid && V15ParkingCatalog.validID(slotID) &&
            instanceGeneration>0 && frame>0 && modelReady && clearanceReady && outdoor && passengerFree
        }
    }
    struct Exit:Equatable {
        let world:World
        let owner:V15ExternalMobilityOwner
        let frame:UInt64
        let gameSeconds:Double
        let walkPose:V15ParkingPoint
        let stopped,groundReady,collisionClear:Bool
        var valid:Bool {
            world.valid && frame>0 && gameSeconds.isFinite && gameSeconds>=0 &&
            walkPose.valid && stopped && groundReady && collisionClear
        }
    }
    static func claim(registry:inout V15ParkingRegistry,mobility:inout V10MobilityState,
                      entry:Entry,visitor:V15ParkingVisitor,current:World)throws->V15ExternalMobilityOwner{
        guard current.valid,entry.world==current,visitor.epoch==current.epoch else{throw Fault.staleWorld}
        guard entry.valid,visitor.valid,visitor.frame==entry.frame,visitor.onFoot,visitor.outdoors else{throw Fault.invalidEntry}
        guard mobility.active == .walk,mobility.pending==nil,mobility.legacyControlsAllowed,
              mobility.generation==entry.mobilityGeneration else{throw Fault.playerBusy}
        guard registry.nearby(visitor).contains(where:{$0.id==entry.slotID && $0.generation==entry.instanceGeneration}) else{
            throw Fault.invalidEntry
        }
        // Copy, validate, then commit both values. A failure cannot leave a
        // parked instance occupied while the player remains unreserved.
        var nextRegistry=registry,nextMobility=mobility
        let lease=try nextRegistry.claim(slotID:entry.slotID,visitor:visitor)
        let owner=V15ExternalMobilityOwner(slotID:lease.slotID,revision:current.revision,
            epoch:lease.epoch,serial:lease.serial,instanceGeneration:entry.instanceGeneration)
        guard nextMobility.claimExternal(owner,expectedGeneration:entry.mobilityGeneration) else{throw Fault.playerBusy}
        registry=nextRegistry;mobility=nextMobility
        return owner
    }
    static func rollback(registry:inout V15ParkingRegistry,mobility:inout V10MobilityState,
                         owner:V15ExternalMobilityOwner,current:World)throws{
        guard current.valid,owner.revision==current.revision,owner.epoch==current.epoch else{throw Fault.staleWorld}
        guard mobility.externalOwner==owner,
              let lease=registry.activeLease,lease.slotID==owner.slotID,lease.epoch==owner.epoch,
              lease.serial==owner.serial else{throw Fault.wrongOwner}
        var nextRegistry=registry,nextMobility=mobility
        try nextRegistry.rollback(lease)
        guard nextMobility.releaseExternal(owner) else{throw Fault.wrongOwner}
        registry=nextRegistry;mobility=nextMobility
    }
    /// Call only when the existing simulation owner has a confirmed legal
    /// walk pose and is ready to apply it in the same transaction.
    static func returnRide(registry:inout V15ParkingRegistry,mobility:inout V10MobilityState,
                           exit:Exit,current:World)throws{
        let owner=exit.owner
        guard current.valid,exit.world==current,owner.revision==current.revision,owner.epoch==current.epoch else{throw Fault.staleWorld}
        guard exit.valid else{throw Fault.invalidExit}
        guard mobility.externalOwner==owner,
              let lease=registry.activeLease,lease.slotID==owner.slotID,lease.epoch==owner.epoch,
              lease.serial==owner.serial else{throw Fault.wrongOwner}
        var nextRegistry=registry,nextMobility=mobility
        try nextRegistry.returnRide(lease,gameSeconds:exit.gameSeconds)
        guard nextMobility.releaseExternal(owner) else{throw Fault.wrongOwner}
        registry=nextRegistry;mobility=nextMobility
    }
    /// Epoch retirement is not a successful return. The scene owner must
    /// retire the external controller and inhibit persistence until restore.
    /// No automatic replacement or stale-world pedestrian pose is invented.
    static func invalidate(registry:inout V15ParkingRegistry,mobility:inout V10MobilityState){
        registry.invalidateWorld()
        if let owner=mobility.externalOwner{_ = mobility.retireExternal(owner)}
        else{mobility.release()}
    }
}


// MARK: - Fixed-map vehicle controller integration

/// A fixed-point vehicle uses the existing slot family as its stable ID.
/// There is deliberately no conversion from a legacy ride-wheel choice.
struct V15FixedVehicleBinding:Equatable{
    let family:V15ParkingFamily
    let controller:V15AerospaceRide

    var valid:Bool{family.rawValue==controller.rawValue}
    static var supported:[Self]{
        V15ParkingFamily.allCases.compactMap{family in
            V15AerospaceRide(rawValue:family.rawValue).map{.init(family:family,controller:$0)}
        }
    }
    static var complete:Bool{
        let rows=supported
        return rows.allSatisfy(\.valid) &&
            Set(rows.map{$0.family})==Set(V15ParkingFamily.allCases) &&
            Set(rows.map{$0.controller})==Set(V15AerospaceRide.allCases)
    }
    static func resolve(_ family:V15ParkingFamily)->Self?{
        guard complete else{return nil}
        return supported.first{$0.family==family}
    }
}

/// Scene-owner evidence is separate from a catalog or a render model.
/// This receipt is never synthesized from a wheel selection or model import.
struct V15FixedVehicleSceneEvidence:Equatable{
    let world:V15ParkingMobilityBridge.World
    let parcel:String
    let slotID:String
    let family:V15ParkingFamily
    let generation:UInt64
    let frame:UInt64
    let controllerRevision:String
    let sceneReady,controllerReady,entryClear,exitContractReady:Bool

    var valid:Bool{
        world.valid && V15ParkingCatalog.validID(parcel) &&
        V15ParkingCatalog.validID(slotID) &&
        generation>0 && frame>0 &&
        V15ParkingCatalog.validDigest(controllerRevision) &&
        sceneReady && controllerReady && entryClear && exitContractReady &&
        V15FixedVehicleBinding.resolve(family) != nil
    }
    func matches(_ row:V15ParkingDisplay,current:V15ParkingMobilityBridge.World,
                 frame currentFrame:UInt64)->Bool{
        valid && world==current && frame==currentFrame &&
        row.id==slotID && row.slot.parcel==parcel &&
        row.slot.family==family && row.generation==generation &&
        row.availability == .parked
    }
}

/// Read-only audit counts by actual source family, not candidate asset
/// totals. A scene receipt can qualify a slot only for its exact frame.
struct V15FixedVehicleCoverage:Equatable{
    struct Row:Equatable,Identifiable{
        let family:V15ParkingFamily
        let authored:Int
        let worldQualified:Int
        let parked:Int
        let occupied:Int
        let refreshing:Int
        let controllerReady:Int
        var id:String{family.rawValue}
    }
    let rows:[Row]
    var allFamiliesAuthored:Bool{rows.count==V15ParkingFamily.allCases.count && rows.allSatisfy{$0.authored>0}}
    var readyFamilies:Int{rows.filter{$0.controllerReady>0}.count}

    static func inspect(catalog:V15ParkingCatalog,display:[V15ParkingDisplay],
                        world:V15ParkingMobilityBridge.World,frame:UInt64,
                        evidence:[V15FixedVehicleSceneEvidence])->Self?{
        guard catalog.valid,world.valid,world.revision==catalog.worldRevision,frame>0,
              V15FixedVehicleBinding.complete,display.count<=catalog.slots.count,
              Set(display.map(\.id)).count==display.count,evidence.count<=64,
              Set(evidence.map(\.slotID)).count==evidence.count,
              display.allSatisfy({row in
                  row.generation>0 && catalog.slots.contains(row.slot)
              }) else{return nil}
        let rows=V15ParkingFamily.allCases.map{family in
            let admitted=display.filter{$0.slot.family==family}
            let ready=admitted.filter{row in evidence.contains{
                $0.matches(row,current:world,frame:frame)
            }}
            return Row(family:family,authored:catalog.slots.filter{$0.family==family}.count,
                       worldQualified:admitted.count,parked:admitted.filter{$0.availability == .parked}.count,
                       occupied:admitted.filter{if case .occupied=$0.availability{return true};return false}.count,
                       refreshing:admitted.filter{if case .waiting=$0.availability{return true};return false}.count,
                       controllerReady:ready.count)
        }
        return .init(rows:rows)
    }
}

/// UI requests carry only an observed fixed slot identity. They have no
/// lease, scene proof, coordinate override or ability to choose a family.
struct V15FixedVehicleRequest:Equatable{
    let scope:UInt64
    let presentationFrame:UInt64
    let slotID:String
    let instanceGeneration:UInt64
    let mobilityGeneration:UInt64
    let observedAt:Double

    var valid:Bool{
        scope>0 && presentationFrame>0 &&
        V15ParkingCatalog.validID(slotID) && instanceGeneration>0 &&
        mobilityGeneration>0 && observedAt.isFinite && observedAt>=0
    }
    func fresh(scope:UInt64,now:Double)->Bool{
        valid && self.scope==scope && now.isFinite &&
        now>=observedAt && now-observedAt<=0.8
    }
}

/// Single pending action, consumed once on the existing owner lane.
/// A newer frame cannot resurrect a cancelled or consumed request.
struct V15FixedVehicleRequestGate{
    private(set) var pending:V15FixedVehicleRequest?
    private var scope:UInt64=0
    private var floor:UInt64=0

    @discardableResult
    mutating func offer(_ next:V15FixedVehicleRequest,currentScope:UInt64,now:Double)->Bool{
        guard next.fresh(scope:currentScope,now:now),
              next.scope>=scope else{return false}
        if next.scope>scope{
            scope=next.scope
            floor=0
            pending=nil
        }
        guard next.presentationFrame>floor,pending==nil else{return false}
        pending=next
        floor=next.presentationFrame
        return true
    }

    mutating func take(currentScope:UInt64,now:Double)->V15FixedVehicleRequest?{
        guard let value=pending else{return nil}
        pending=nil
        return value.fresh(scope:currentScope,now:now) ? value:nil
    }

    mutating func invalidate(scope next:UInt64){
        guard next>=scope else{return}
        if next>scope{scope=next;floor=0}
        pending=nil
    }
}

/// Owner-lane revalidation before the existing atomic registry/mobility
/// transaction. A live controller receipt is necessary, not sufficient.
enum V15FixedVehicleAdmission{
    struct Prepared{
        let slot:V15ParkingDisplay
        let binding:V15FixedVehicleBinding
        let entry:V15ParkingMobilityBridge.Entry
        let evidence:V15FixedVehicleSceneEvidence
    }

    static func prepare(request:V15FixedVehicleRequest,scope:UInt64,now:Double,
                        current:V15ParkingMobilityBridge.World,
                        registry:V15ParkingRegistry,visitor:V15ParkingVisitor,
                        mobilityGeneration:UInt64,walking:Bool,passengerFree:Bool,
                        evidence:V15FixedVehicleSceneEvidence)->Prepared?{
        guard request.fresh(scope:scope,now:now),current.valid,
              visitor.valid,visitor.epoch==current.epoch,
              walking,visitor.onFoot,visitor.outdoors,passengerFree,
              request.mobilityGeneration==mobilityGeneration,
              registry.activeLease==nil,
              let slot=registry.nearby(visitor).first(where:{
                  $0.id==request.slotID && $0.generation==request.instanceGeneration
              }),
              evidence.matches(slot,current:current,frame:visitor.frame),
              let binding=V15FixedVehicleBinding.resolve(slot.slot.family) else{return nil}
        let entry=V15ParkingMobilityBridge.Entry(world:current,slotID:slot.id,
            instanceGeneration:slot.generation,mobilityGeneration:mobilityGeneration,
            frame:visitor.frame,modelReady:true,clearanceReady:evidence.entryClear,
            outdoor:true,passengerFree:passengerFree)
        return .init(slot:slot,binding:binding,entry:entry,evidence:evidence)
    }
}

/// A game-only controller lease. Uses the existing isolated scenic
/// controller, not real vehicle procedures or an alternate city owner.
/// Main-world composition must supply its qualified scene transition;
/// this value never changes native observer coordinates by itself.
struct V15FixedVehicleDriveSession{
    enum Fault:Error,Equatable{case wrongOwner,invalidScene,staleTick,invalidReturn}
    let owner:V15ExternalMobilityOwner
    let slot:V15ParkingSlot
    let binding:V15FixedVehicleBinding
    let controllerRevision:String
    private(set) var motion:V15AerospaceMotion
    private(set) var lastFrame:UInt64
    private(set) var paused=true

    init(prepared:V15FixedVehicleAdmission.Prepared,owner:V15ExternalMobilityOwner)throws{
        guard owner.valid,owner.slotID==prepared.slot.id,
              owner.epoch==prepared.entry.world.epoch,
              owner.revision==prepared.entry.world.revision,
              owner.instanceGeneration==prepared.slot.generation,
              prepared.binding.valid else{throw Fault.wrongOwner}
        self.owner=owner
        slot=prepared.slot.slot
        binding=prepared.binding
        controllerRevision=prepared.evidence.controllerRevision
        lastFrame=prepared.entry.frame
        motion=V15AerospaceMotion(ride:binding.controller)
    }

    var frame:V15AerospaceFrame{motion.frame}
    var stopped:Bool{frame.speed<=0.01}
    mutating func suspend(){
        paused=true
        motion.setPaused(true)
        motion.release()
    }

    /// Exactly one step per live simulation frame. Input has already been
    /// conditioned by the existing shared owner; no new controller polling.
    mutating func advance(owner current:V15ExternalMobilityOwner,frame currentFrame:UInt64,
                          seconds:Double,axes:V15ExternalInputAxes,sceneReady:Bool)throws{
        guard current==owner else{throw Fault.wrongOwner}
        guard currentFrame>lastFrame,seconds.isFinite,seconds>=0 else{throw Fault.staleTick}
        lastFrame=currentFrame
        guard sceneReady,axes.valid else{suspend();return}
        if paused{
            paused=false
            motion.setPaused(false)
        }
        let input=V15AerospaceInput(drive:axes.positive,slow:axes.negative,lane:axes.x)
        motion.sample(input,eligible:true)
        motion.advance(seconds)
    }

    /// Exit is only an existing, scene-qualified walk pose receipt. The
    /// caller still owns the atomic native return and registry transaction.
    func returnEvidence(world:V15ParkingMobilityBridge.World,frame:UInt64,
                        gameSeconds:Double,walkPose:V15ParkingPoint,
                        groundReady:Bool,collisionClear:Bool)->V15ParkingMobilityBridge.Exit?{
        guard world.valid,world.revision==owner.revision,world.epoch==owner.epoch,
              frame>=lastFrame,stopped else{return nil}
        let result=V15ParkingMobilityBridge.Exit(world:world,owner:owner,frame:frame,
            gameSeconds:gameSeconds,walkPose:walkPose,stopped:true,
            groundReady:groundReady,collisionClear:collisionClear)
        return result.valid ? result:nil
    }
}
