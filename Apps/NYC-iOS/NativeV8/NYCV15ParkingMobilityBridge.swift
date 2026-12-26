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
        // Parking retirement is scoped to the exact registry lease.
        // An unrelated rail cabin owner shares the same mobility state
        // but must not be retired by a parking-only invalidation.
        let lease=registry.activeLease
        let instance=lease.flatMap { value in
            registry.display.first { $0.id==value.slotID }?.generation
        }
        registry.invalidateWorld()
        if let owner=mobility.externalOwner {
            if let lease,owner.slotID==lease.slotID,owner.epoch==lease.epoch,
               owner.serial==lease.serial,owner.instanceGeneration==instance {
                _ = mobility.retireExternal(owner)
            }
        } else { mobility.release() }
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

/// Exact original model identity, carried through the game-controller
/// session instead of substituting a lower-quality mesh on acquisition.
/// The asset loader supplies pinned and independently verified values.
struct V15FixedVehicleSourceIdentity:Equatable{
    let family:V15ParkingFamily
    let packSHA256:String
    let sourceSHA256:String
    let indexSHA256:String
    let geometrySHA256:String
    let triangles:Int
    let residentBytes:Int
    var valid:Bool{
        [packSHA256,sourceSHA256,indexSHA256,geometrySHA256].allSatisfy(V15ParkingCatalog.validDigest) &&
        (1...1_000_000).contains(triangles) && (1...33_554_444).contains(residentBytes)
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
    var source:V15FixedVehicleSourceIdentity?=nil

    var valid:Bool{
        world.valid && V15ParkingCatalog.validID(parcel) &&
        V15ParkingCatalog.validID(slotID) &&
        generation>0 && frame>0 &&
        V15ParkingCatalog.validDigest(controllerRevision) &&
        sceneReady && controllerReady && entryClear && exitContractReady &&
        (source.map{$0.valid && $0.family==family} ?? true) &&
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
        let scope:UInt64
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
        return .init(slot:slot,binding:binding,entry:entry,evidence:evidence,scope:scope)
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
    let source:V15FixedVehicleSourceIdentity?
    private(set) var motion:V15AerospaceMotion
    private(set) var lastFrame:UInt64
    private(set) var paused=true

    init(prepared:V15FixedVehicleAdmission.Prepared,owner:V15ExternalMobilityOwner)throws{
        guard owner.valid,owner.slotID==prepared.slot.id,
              owner.epoch==prepared.entry.world.epoch,
              owner.revision==prepared.entry.world.revision,
              owner.instanceGeneration==prepared.slot.generation,
              prepared.binding.valid,prepared.binding.family==prepared.slot.slot.family,
              prepared.evidence.matches(prepared.slot,current:prepared.entry.world,frame:prepared.entry.frame),
              prepared.entry.slotID==prepared.slot.id,
              prepared.entry.instanceGeneration==prepared.slot.generation else{throw Fault.wrongOwner}
        self.owner=owner
        slot=prepared.slot.slot
        binding=prepared.binding
        controllerRevision=prepared.evidence.controllerRevision
        source=prepared.evidence.source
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
              frame==lastFrame,!paused,stopped else{return nil}
        let result=V15ParkingMobilityBridge.Exit(world:world,owner:owner,frame:frame,
            gameSeconds:gameSeconds,walkPose:walkPose,stopped:true,
            groundReady:groundReady,collisionClear:collisionClear)
        return result.valid ? result:nil
    }
}


// MARK: - Owner-side fixed vehicle transition orchestration

/// Explicit game-scene readiness for a currently occupied slot. This
/// cannot be issued by a parked asset renderer or a passive HUD hint.
struct V15FixedVehicleLiveEvidence:Equatable{
    let owner:V15ExternalMobilityOwner
    let scope:UInt64
    let frame:UInt64
    let controllerRevision:String
    let sceneReady:Bool
    var source:V15FixedVehicleSourceIdentity?=nil

    func matches(_ drive:V15FixedVehicleDriveSession,scope:UInt64,frame:UInt64)->Bool{
        owner.valid && owner==drive.owner && self.scope==scope && scope>0 &&
        self.frame==frame && frame>0 && controllerRevision==drive.controllerRevision &&
        source==drive.source && (source.map{$0.valid && $0.family==drive.slot.family} ?? true) &&
        sceneReady
    }
}

/// Returning to the city is a separate owner-side proof. The existing
/// city observer stays parked at the original position throughout an
/// isolated scene lease; a scene adapter cannot provide a remote spawn.
struct V15FixedVehicleReturnWitness:Equatable{
    let live:V15FixedVehicleLiveEvidence
    let walkPose:V15ParkingPoint
    let gameSeconds:Double
    let groundReady:Bool
    let collisionClear:Bool

    func exit(drive:V15FixedVehicleDriveSession,scope:UInt64,frame:UInt64,
              cityObserver:V15ParkingPoint,gameSeconds currentSeconds:Double)->V15ParkingMobilityBridge.Exit?{
        guard live.matches(drive,scope:scope,frame:frame),
              cityObserver.valid,walkPose.valid,
              gameSeconds.isFinite,gameSeconds==currentSeconds,
              walkPose.horizontalDistance(cityObserver)<=0.05,
              abs(walkPose.y-cityObserver.y)<=0.05 else{return nil}
        return drive.returnEvidence(world:.init(revision:drive.owner.revision,epoch:drive.owner.epoch),
            frame:frame,gameSeconds:gameSeconds,walkPose:walkPose,
            groundReady:groundReady,collisionClear:collisionClear)
    }
}

struct V15FixedVehicleStatus:Equatable{
    let owner:V15ExternalMobilityOwner
    let scope:UInt64
    let frame:UInt64
    let family:V15ParkingFamily
    let motion:V15AerospaceFrame
    let sceneReady:Bool
    let canReturn:Bool

    var valid:Bool{
        owner.valid && scope>0 && frame>0 &&
        family.rawValue==motion.ride.rawValue &&
        motion.speed.isFinite && motion.speed>=0 &&
        motion.distance.isFinite && motion.distance>=0 &&
        motion.lane.isFinite && abs(motion.lane)<=1 &&
        (!canReturn || (sceneReady && motion.speed<=0.01))
    }
}

/// A one-shot return request uses the exact lease, never a family choice.
struct V15FixedVehicleReturnRequest:Equatable{
    let owner:V15ExternalMobilityOwner
    let scope:UInt64
    let observedAt:Double

    func fresh(scope current:UInt64,now:Double)->Bool{
        owner.valid && scope>0 && scope==current &&
        observedAt.isFinite && observedAt>=0 &&
        now.isFinite && now>=observedAt && now-observedAt<=0.8
    }
}

struct V15FixedVehicleReturnGate{
    private(set) var pending:V15FixedVehicleReturnRequest?
    @discardableResult
    mutating func offer(_ value:V15FixedVehicleReturnRequest,scope:UInt64,
                        owner:V15ExternalMobilityOwner?,now:Double)->Bool{
        guard value.fresh(scope:scope,now:now),value.owner==owner,pending==nil else{return false}
        pending=value
        return true
    }
    mutating func take(scope:UInt64,owner:V15ExternalMobilityOwner?,now:Double)->V15FixedVehicleReturnRequest?{
        defer{pending=nil}
        guard let pending,pending.owner==owner,pending.fresh(scope:scope,now:now) else{return nil}
        return pending
    }
    mutating func clear(){pending=nil}
}

/// Runs on the existing serialized city owner. Claim and rollback use
/// the model's existing atomic parking/mobility methods; adapters are
/// supplied only by qualified scene composition, never by menu code.
struct V15FixedVehicleOwnerDriver{
    enum Result:Equatable{
        case rejected
        case started
        case rolledBack
        case recoveryRequired
        case suspended
        case running
        case returned
    }
    private(set) var drive:V15FixedVehicleDriveSession?
    private(set) var originalObserver:V15ParkingPoint?
    private(set) var recoveryRequired=false
    private var presentationScope:UInt64=0

    var active:Bool{drive != nil || recoveryRequired}

    mutating func begin(_ prepared:V15FixedVehicleAdmission.Prepared,
                        observer:V15ParkingPoint,
                        claim:()throws->V15ExternalMobilityOwner,
                        attach:(V15FixedVehicleDriveSession)->Bool,
                        rollback:(V15ExternalMobilityOwner)throws->Void)->Result{
        guard !active,observer.valid else{return .rejected}
        let token:V15ExternalMobilityOwner
        do{token=try claim()}catch{return .rejected}
        do{
            let candidate=try V15FixedVehicleDriveSession(prepared:prepared,owner:token)
            if attach(candidate){
                drive=candidate
                originalObserver=observer
                presentationScope=prepared.scope
                return .started
            }
        }catch{}
        do{
            try rollback(token)
            return .rolledBack
        }catch{
            recoveryRequired=true
            return .recoveryRequired
        }
    }

    mutating func suspend(){drive?.suspend()}

    mutating func step(scope:UInt64,frame:UInt64,seconds:Double,
                       owner:V15ExternalMobilityOwner?,axes:V15ExternalInputAxes,
                       evidence:V15FixedVehicleLiveEvidence?)->Result{
        guard var candidate=drive,!recoveryRequired,scope>=presentationScope else{return .rejected}
        guard owner==candidate.owner else{
            candidate.suspend();drive=candidate
            recoveryRequired=true
            return .recoveryRequired
        }
        if scope>presentationScope {
            presentationScope=scope
            // A freshly rotated scene cannot inherit held input or report
            // readiness on the last simulation tick of the previous scope.
            candidate.suspend()
            drive=candidate
        }
        let ready=evidence?.matches(candidate,scope:scope,frame:frame)==true
        // A zero-step pulse can still lose scene authority. Do not let a
        // duplicate simulation tick keep held input or a stale ready HUD.
        if frame<=candidate.lastFrame{
            if !ready || !axes.valid{candidate.suspend();drive=candidate;return .suspended}
            return .rejected
        }
        do{
            try candidate.advance(owner:candidate.owner,frame:frame,seconds:seconds,
                                  axes:axes,sceneReady:ready)
        }catch{
            candidate.suspend();drive=candidate
            return .suspended
        }
        drive=candidate
        return ready && axes.valid ? .running:.suspended
    }

    func status(scope:UInt64,frame:UInt64,evidence:V15FixedVehicleLiveEvidence?,
                witness:V15FixedVehicleReturnWitness?,observer:V15ParkingPoint,
                gameSeconds:Double)->V15FixedVehicleStatus?{
        guard let drive,!recoveryRequired,scope==presentationScope,frame==drive.lastFrame else{return nil}
        let ready=evidence?.matches(drive,scope:scope,frame:frame)==true && !drive.paused
        let canReturn=ready && returnExit(scope:scope,frame:frame,witness:witness,
                                         observer:observer,gameSeconds:gameSeconds) != nil
        let result=V15FixedVehicleStatus(owner:drive.owner,scope:scope,frame:frame,
            family:drive.slot.family,motion:drive.frame,sceneReady:ready,canReturn:canReturn)
        return result.valid ? result:nil
    }

    private func returnExit(scope:UInt64,frame:UInt64,witness:V15FixedVehicleReturnWitness?,
                            observer:V15ParkingPoint,gameSeconds:Double)->V15ParkingMobilityBridge.Exit?{
        guard let drive,scope==presentationScope,frame==drive.lastFrame,
              let originalObserver,observer.valid,
              observer.horizontalDistance(originalObserver)<=0.05,
              abs(observer.y-originalObserver.y)<=0.05,
              let witness else{return nil}
        return witness.exit(drive:drive,scope:scope,frame:frame,
                            cityObserver:observer,gameSeconds:gameSeconds)
    }

    mutating func finish(request:V15FixedVehicleReturnRequest,scope:UInt64,frame:UInt64,
                         now:Double,observer:V15ParkingPoint,gameSeconds:Double,
                         witness:V15FixedVehicleReturnWitness?,
                         commit:(V15ParkingMobilityBridge.Exit)throws->Void,
                         detach:(V15ExternalMobilityOwner)->Void)->Result{
        guard let drive,!drive.paused,!recoveryRequired,request.owner==drive.owner,
              request.fresh(scope:scope,now:now),
              let exit=returnExit(scope:scope,frame:frame,witness:witness,
                                  observer:observer,gameSeconds:gameSeconds) else{return .rejected}
        do{try commit(exit)}catch{return .rejected}
        detach(drive.owner)
        self.drive=nil
        originalObserver=nil
        presentationScope=0
        return .returned
    }

    /// A retired world is not a completed ride; the existing mobility
    /// recovery fence remains responsible for preventing stale saves.
    mutating func retire(detach:(V15ExternalMobilityOwner)->Void){
        if let drive{detach(drive.owner)}
        drive=nil
        originalObserver=nil
        recoveryRequired=false
        presentationScope=0
    }
}


// MARK: - Fixed vehicle touch source

/// A touch gesture is bound to the exact occupied game instance. A
/// replacement, modal or lost scene cancels all held buttons.
struct V15FixedVehicleTouchSource{
    enum Key:Hashable{case positive,negative,left,right}
    private(set) var owner:V15ExternalMobilityOwner?
    private(set) var held=Set<Key>()
    private(set) var armed=false

    var axes:V15ExternalInputAxes{
        guard armed,owner != nil else{return .init()}
        return .init(x:(held.contains(.right) ? 1:0)-(held.contains(.left) ? 1:0),
                     positive:held.contains(.positive) ? 1:0,
                     negative:held.contains(.negative) ? 1:0)
    }

    /// Neutral must be accepted by the shared input gate before held
    /// controls are sent. No touch input may bypass the controller owner.
    mutating func bind(_ next:V15ExternalMobilityOwner,eligible:Bool,
                      prime:(V15ExternalMobilityOwner,V15ExternalInputAxes)->Bool)->Bool{
        guard eligible,next.valid else{reset();return false}
        if owner != next{reset();owner=next}
        if !armed{
            armed=prime(next,.init())
            if !armed{reset()}
        }
        return armed
    }

    @discardableResult mutating func set(_ key:Key,pressed:Bool,
        owner expected:V15ExternalMobilityOwner,eligible:Bool,
        submit:(V15ExternalMobilityOwner,V15ExternalInputAxes)->Bool)->Bool{
        guard eligible,owner==expected,armed else{return false}
        if pressed{held.insert(key)}else{held.remove(key)}
        if !submit(expected,axes){
            reset()
            return false
        }
        return true
    }

    /// UI timer refreshes only an already armed, actively held gesture.
    /// An idle view never takes the shared input source from a gamepad.
    @discardableResult mutating func refresh(owner expected:V15ExternalMobilityOwner,
        eligible:Bool,submit:(V15ExternalMobilityOwner,V15ExternalInputAxes)->Bool)->Bool{
        guard eligible,owner==expected,armed,!held.isEmpty else{return false}
        if !submit(expected,axes){reset();return false}
        return true
    }

    mutating func reset(){
        owner=nil;held.removeAll();armed=false
    }
}


// MARK: - Fixed vehicle presentation receipt mailbox

/// The renderer reports its exact frame identity, not a new permission.
/// A delayed completion must not resurrect a previous instance, readiness
/// set or scene status after a newer invalidation.
struct V15FixedVehiclePresentationReceipt:Equatable{
    let scope:UInt64
    let frame:UInt64
    let observedAt:Double
    let readySlots:Set<String>
    let status:V15FixedVehicleStatus?

    var valid:Bool{
        scope>0 && frame>0 && observedAt.isFinite && observedAt>=0 &&
        readySlots.count<=64 && readySlots.allSatisfy(V15ParkingCatalog.validID) &&
        (status.map{$0.valid && $0.scope==scope && readySlots.isEmpty} ?? true)
    }

    func fresh(scope current:UInt64,now:Double)->Bool{
        valid && current==scope && now.isFinite &&
        now>=observedAt && now-observedAt<=0.8
    }
}

struct V15FixedVehiclePresentationMailbox{
    private(set) var receipt:V15FixedVehiclePresentationReceipt?
    private var scope:UInt64=0
    private var frame:UInt64=0
    // GPU submission IDs and simulation ticks are independent clocks.
    private var simulationFloor:UInt64=0
    private var observationFloor:Double = -1

    @discardableResult
    mutating func accept(_ next:V15FixedVehiclePresentationReceipt,
                         currentScope:UInt64,owner:V15ExternalMobilityOwner?)->Bool{
        guard next.valid,next.scope==currentScope,
              next.scope>scope || (next.scope==scope && next.frame>frame) else{return false}
        if next.scope>scope{
            simulationFloor=0
            observationFloor = -1
        }
        scope=next.scope
        frame=next.frame
        // Consume newer render IDs but revoke UI on regressed observations.
        guard next.observedAt>=observationFloor else{receipt=nil;return true}
        observationFloor=next.observedAt
        if let status=next.status{
            guard status.owner==owner,status.frame>=simulationFloor else{
                receipt=nil;return true
            }
            simulationFloor=status.frame
        }else if owner != nil{
            receipt=nil
            return true
        }
        receipt=next
        return true
    }

    func current(scope:UInt64,now:Double)->V15FixedVehiclePresentationReceipt?{
        guard let receipt,receipt.fresh(scope:scope,now:now) else{return nil}
        return receipt
    }

    func canEnter(slot:String,scope:UInt64,now:Double,presentationFrame:UInt64)->Bool{
        guard let current=current(scope:scope,now:now),current.status==nil,
              current.frame==presentationFrame else{return false}
        return current.readySlots.contains(slot)
    }

    func status(owner:V15ExternalMobilityOwner?,scope:UInt64,now:Double)->V15FixedVehicleStatus?{
        guard let current=current(scope:scope,now:now),let status=current.status,
              status.owner==owner else{return nil}
        return status
    }

    func canReturn(owner:V15ExternalMobilityOwner?,scope:UInt64,now:Double)->Bool{
        status(owner:owner,scope:scope,now:now)?.canReturn==true
    }
}


// MARK: - Qualified fixed-point atlas

/// Read-only atlas markers are produced by the actual world owner from
/// admitted registry rows. An asset candidate never supplies coordinates.
/// A parked marker does not mean that the model, controller, or local
/// collision data are ready for acquisition.
struct V15FixedVehicleMapIndex:Equatable{
    enum State:String,Equatable{
        case parked
        case occupied
        case refreshing
    }
    struct Marker:Equatable,Identifiable{
        let slot:V15ParkingSlot
        let generation:UInt64
        let state:State
        let refreshAt:Double?
        var id:String{slot.id}
        var point:SIMD2<Double>{SIMD2(slot.access.x,slot.access.z)}
        var valid:Bool{
            slot.valid && generation>0 &&
            (state == .refreshing ? (refreshAt.map{$0.isFinite && $0>=0} ?? false):refreshAt==nil)
        }

        func distance(from position:SIMD2<Double>)->Double?{
            guard position.x.isFinite,position.y.isFinite,
                  abs(position.x)<=1_000_000,abs(position.y)<=1_000_000 else{return nil}
            return hypot(position.x-slot.access.x,position.y-slot.access.z)
        }

        func remaining(at seconds:Double)->Double?{
            guard state == .refreshing,let refreshAt,seconds.isFinite,seconds>=0 else{return nil}
            return max(0,refreshAt-seconds)
        }
    }
    struct Parcel:Identifiable,Equatable{
        let id:String
        let markers:[Marker]
    }

    let revision:String
    let worldEpoch:UInt64
    let tick:UInt64
    let gameSeconds:Double
    let markers:[Marker]

    var valid:Bool{
        V15ParkingCatalog.validDigest(revision) && worldEpoch>0 && tick>0 &&
        gameSeconds.isFinite && gameSeconds>=0 && markers.count<=64 &&
        Set(markers.map(\.id)).count==markers.count &&
        markers.allSatisfy{$0.valid && ($0.refreshAt.map{$0>gameSeconds} ?? true)} &&
        markers.filter{$0.state == .occupied}.count<=1
    }

    static func make(world:V15ParkingWorldEvidence,display:[V15ParkingDisplay],
                     tick:UInt64,gameSeconds:Double)->Self?{
        guard world.valid,tick>0,gameSeconds.isFinite,gameSeconds>=0,
              display.count<=64,
              Set(display.map(\.id))==world.admittedSlots,
              Set(display.map(\.id)).count==display.count else{return nil}
        var rows=[Marker]()
        for item in display.sorted(by:{$0.id<$1.id}){
            guard item.slot.valid,item.generation>0,
                  world.expandedCells.contains(item.slot.cell) else{return nil}
            let state:State
            let deadline:Double?
            switch item.availability{
            case .parked:
                state = .parked;deadline=nil
            case .occupied(let lease):
                guard lease.slotID==item.id,lease.epoch==world.epoch,lease.serial>0 else{return nil}
                state = .occupied;deadline=nil
            case .waiting(let until):
                guard until.isFinite,until>gameSeconds else{return nil}
                state = .refreshing;deadline=until
            }
            rows.append(.init(slot:item.slot,generation:item.generation,state:state,refreshAt:deadline))
        }
        let result=Self(revision:world.revision,worldEpoch:world.epoch,tick:tick,
                        gameSeconds:gameSeconds,markers:rows)
        return result.valid ? result:nil
    }

    /// Deterministic map grouping uses the exact authored map/parcel ID.
    /// Ordering does not depend on dictionary insertion or camera order.
    func parcels(observer:SIMD2<Double>,family:V15ParkingFamily?=nil,
                 parkedOnly:Bool=false)->[Parcel]{
        guard valid,observer.x.isFinite,observer.y.isFinite,
              abs(observer.x)<=1_000_000,abs(observer.y)<=1_000_000 else{return []}
        let filtered=markers.filter{
            (family==nil || $0.slot.family==family) && (!parkedOnly || $0.state == .parked)
        }
        let groups=Dictionary(grouping:filtered,by:{$0.slot.parcel})
        return groups.keys.sorted().map{key in
            let rows=(groups[key] ?? []).sorted{
                let a=$0.distance(from:observer) ?? .infinity
                let b=$1.distance(from:observer) ?? .infinity
                return a==b ? $0.id<$1.id:a<b
            }
            return .init(id:key,markers:rows)
        }
    }

    /// The only map action is an existing navigation waypoint. It never
    /// requests mobility, alters collision, spawns a vehicle or moves the
    /// observer. An occupied slot may still be shown as a static place.
    func waypoint(id:String)->SIMD2<Double>?{
        guard valid,let marker=markers.first(where:{$0.id==id}),
              abs(marker.point.x)<=100_000,abs(marker.point.y)<=100_000 else{return nil}
        return marker.point
    }
}

struct V15FixedVehicleMapReceipt:Equatable{
    let scope:UInt64
    let frame:UInt64
    let observedAt:Double
    let index:V15FixedVehicleMapIndex?
    var valid:Bool{
        scope>0 && frame>0 && observedAt.isFinite && observedAt>=0 &&
        (index?.valid ?? true)
    }
    func fresh(scope:UInt64,now:Double)->Bool{
        valid && self.scope==scope && now.isFinite && now>=observedAt && now-observedAt<=1.2
    }
}

/// Capture once before the existing map pause. The map may display this
/// frozen advisory snapshot while the world clock is stopped; it is not
/// reusable after a new open or retirement.
struct V15FixedVehicleMapMailbox{
    private(set) var receipt:V15FixedVehicleMapReceipt?
    private var scope:UInt64=0
    private var frame:UInt64=0
    private var tickFloor:UInt64=0
    private var gameTimeFloor:Double = -1
    private var observationFloor:Double = -1
    private var revision:String?
    private var worldEpoch:UInt64?
    @discardableResult
    mutating func accept(_ sample:V15FixedVehicleMapReceipt,currentScope:UInt64)->Bool{
        guard sample.valid,sample.scope==currentScope,
              sample.scope>scope || (sample.scope==scope && sample.frame>frame) else{return false}
        if sample.scope>scope{
            tickFloor=0
            gameTimeFloor = -1
            observationFloor = -1
            revision=nil
            worldEpoch=nil
        }
        scope=sample.scope;frame=sample.frame
        guard sample.observedAt>=observationFloor else{receipt=nil;return true}
        observationFloor=sample.observedAt
        if let index=sample.index{
            // Revocation must not reset the same world's snapshot floor.
            guard index.tick>=tickFloor,index.gameSeconds>=gameTimeFloor,
                  revision==nil || revision==index.revision,
                  worldEpoch==nil || worldEpoch==index.worldEpoch else{
                receipt=nil;return true
            }
            tickFloor=index.tick
            gameTimeFloor=index.gameSeconds
            revision=index.revision
            worldEpoch=index.worldEpoch
        }
        receipt=sample
        return true
    }
    func capture(scope:UInt64,now:Double)->V15FixedVehicleMapIndex?{
        guard let receipt,receipt.fresh(scope:scope,now:now) else{return nil}
        return receipt.index
    }
}
