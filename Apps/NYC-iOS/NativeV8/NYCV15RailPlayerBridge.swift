import Foundation

// Main-world rail passenger transactions. The existing simulation owner
// supplies its own player world pose and mobility state on one serialized
// lane. The rail binding stores only local attachment and replay metadata;
// no new player, scene, map or gameplay checkpoint is created.

enum V15RailPlayerFault:Error,Equatable {
    case staleScope
    case busy
    case wrongOwner
    case invalidPose
    case unqualified
    case replay
    case recovery
}

struct V15RailPlayerScope:Equatable {
    let revision:String
    let epoch,frame,serviceGeneration:UInt64

    var valid:Bool {
        V15RailWorldRegistration.digest(revision) &&
        epoch>0 && frame>0 && serviceGeneration>0
    }

    func matches(_ service:V15RailWorldServiceFrame)->Bool {
        valid && revision==service.worldRevision &&
        epoch==service.epoch && frame==service.frame
    }

    func slot(_ identity:String)->String? {
        guard V15RailRoute.identity(identity),identity.utf8.count<=75 else { return nil }
        return "rail-"+identity
    }
}

/// Main-world player state, with camera represented by two existing
/// world-space points. The caller must supply the actual player pose,
/// not a position generated from the desired train or a nearby seat.
struct V15RailPlayerPose:Equatable {
    let position:V15RailPoint
    let view:V15RailCabinView

    var valid:Bool {
        position.valid && view.eye.valid && view.target.valid &&
        view.eye.distance(view.target)>0.001 &&
        view.eye.distance(position)<=30 && view.target.distance(view.eye)<=100
    }

    func translated(to destination:V15RailPoint)->Self? {
        guard valid,destination.valid else { return nil }
        let dx=destination.x-position.x,dy=destination.y-position.y,dz=destination.z-position.z
        func shift(_ p:V15RailPoint)->V15RailPoint {
            .init(x:p.x+dx,y:p.y+dy,z:p.z+dz)
        }
        let result=Self(position:destination,
                        view:.init(eye:shift(view.eye),target:shift(view.target)))
        return result.valid ? result:nil
    }
}

struct V15RailPlayerAttachment:Equatable {
    let owner:V15ExternalMobilityOwner
    let service:String
    let car:Int
    let localPosition:V15RailPoint
    let localView:V15RailCabinView
    let committedPose:V15RailPlayerPose
    let lastFrame:UInt64

    var coordinate:V15RailPassengerCoordinate {
        .cabin(service:service,car:car,local:localPosition)
    }

    func matches(_ scope:V15RailPlayerScope,service current:V15RailWorldServiceFrame)->Bool {
        scope.matches(current) && service==current.identity &&
        owner.revision==scope.revision && owner.epoch==scope.epoch &&
        owner.instanceGeneration==scope.serviceGeneration &&
        scope.slot(service)==owner.slotID && current.car(car) != nil
    }
}

/// The binding is owned by the main-world simulation lane. A replay
/// floor survives a normal exit, preventing a delayed frame from
/// reclaiming the player. Retirement latches recovery rather than
/// inventing an outdoor pose. Recreate only through explicit recovery.
struct V15RailPlayerBinding:Equatable {
    private(set) var attachment:V15RailPlayerAttachment?
    private(set) var revision:String?
    private(set) var epoch:UInt64=0
    private(set) var lastFrame:UInt64=0
    private(set) var recoveryRequired=false

    var checkpointAllowed:Bool { attachment==nil && !recoveryRequired }

    fileprivate func accepts(_ scope:V15RailPlayerScope)->Bool {
        scope.valid && !recoveryRequired &&
        (revision==nil || (revision==scope.revision && epoch==scope.epoch)) &&
        scope.frame>lastFrame
    }

    fileprivate mutating func commit(_ value:V15RailPlayerAttachment?,scope:V15RailPlayerScope) {
        attachment=value
        revision=scope.revision
        epoch=scope.epoch
        lastFrame=scope.frame
    }

    fileprivate mutating func retire() {
        attachment=nil
        recoveryRequired=true
    }
}

enum V15RailPlayerBridge {
    private static let tolerance=0.001

    private static func checked(_ binding:V15RailPlayerBinding,
                                mobility:V10MobilityState,
                                pose:V15RailPlayerPose,
                                scope:V15RailPlayerScope,
                                service:V15RailWorldServiceFrame)
    throws->V15RailPlayerAttachment {
        guard !binding.recoveryRequired else { throw V15RailPlayerFault.recovery }
        guard scope.matches(service) else { throw V15RailPlayerFault.staleScope }
        guard binding.accepts(scope) else { throw V15RailPlayerFault.replay }
        guard let value=binding.attachment,value.matches(scope,service:service),
              mobility.externalOwner==value.owner,!mobility.externalRecoveryRequired
        else { throw V15RailPlayerFault.wrongOwner }
        // Reject unrelated world movement or a stale actor pose. Camera
        // changes are handled by the same owner, never another camera.
        guard pose.valid,pose==value.committedPose else { throw V15RailPlayerFault.invalidPose }
        return value
    }

    /// Consume the ordinary on-foot movement endpoint; no caller-provided
    /// transfer object is trusted. Doorway geometry is rechecked against
    /// the current frame before claiming the existing mobility owner.
    /// All potentially failing work occurs before the three-value commit.
    static func board(binding:inout V15RailPlayerBinding,
                      mobility:inout V10MobilityState,
                      pose:inout V15RailPlayerPose,
                      destination:V15RailPoint,
                      scope:V15RailPlayerScope,
                      service:V15RailWorldServiceFrame,
                      portal:V15RailCabinPortal,
                      evidence:V15RailCabinAccessEvidence,
                      expectedMobilityGeneration:UInt64,
                      ownerAvailable:Bool)throws->V15ExternalMobilityOwner {
        guard !binding.recoveryRequired else { throw V15RailPlayerFault.recovery }
        guard scope.matches(service) else { throw V15RailPlayerFault.staleScope }
        guard binding.accepts(scope) else { throw V15RailPlayerFault.replay }
        guard binding.attachment==nil,ownerAvailable,mobility.active == .walk,
              mobility.pending==nil,mobility.legacyControlsAllowed,
              mobility.generation==expectedMobilityGeneration,
              expectedMobilityGeneration<UInt64.max-1
        else { throw V15RailPlayerFault.busy }
        guard pose.valid,
              let transfer=V15RailWalkThrough.board(from:pose.position,to:destination,
                                                   service:service,portal:portal,evidence:evidence),
              case .cabin(let id,let car,let local)=transfer.after,
              let carFrame=service.car(car),
              let nextPose=pose.translated(to:transfer.worldAfter),
              let localView=nextPose.view.unmapped(by:carFrame),
              let slot=scope.slot(id)
        else { throw V15RailPlayerFault.unqualified }
        let owner=V15ExternalMobilityOwner(slotID:slot,revision:scope.revision,
            epoch:scope.epoch,serial:expectedMobilityGeneration+1,
            instanceGeneration:scope.serviceGeneration)
        var nextMobility=mobility
        guard nextMobility.claimExternal(owner,expectedGeneration:expectedMobilityGeneration)
        else { throw V15RailPlayerFault.busy }
        // External input remains closed until a current cabin receipt
        // confirms that the existing scene can consume it.
        guard nextMobility.externalScene(owner:owner,active:false,now:0)
        else { throw V15RailPlayerFault.wrongOwner }
        let attachment=V15RailPlayerAttachment(owner:owner,service:id,car:car,
            localPosition:local,localView:localView,committedPose:nextPose,lastFrame:scope.frame)
        var nextBinding=binding
        nextBinding.commit(attachment,scope:scope)
        binding=nextBinding
        mobility=nextMobility
        pose=nextPose
        return owner
    }

    /// Advance an attached player with the same car. The caller supplies
    /// current local movement and look proposals, with real cabin contact
    /// and a frame-specific visual/contact receipt. Failure is atomic;
    /// the caller must hold the last accepted pose and close input.
    static func walk(binding:inout V15RailPlayerBinding,
                     mobility:inout V10MobilityState,
                     pose:inout V15RailPlayerPose,
                     destination:V15RailPoint,
                     localView:V15RailCabinView?,
                     scope:V15RailPlayerScope,
                     service:V15RailWorldServiceFrame,
                     envelope:V15RailCabinWalkEnvelope,
                     receipt:V15RailCabinWalkReceipt,
                     now:Double,
                     contact:(V15RailPoint)->Bool)throws {
        let old=try checked(binding,mobility:mobility,pose:pose,scope:scope,service:service)
        guard now.isFinite,now>=0,
              let proposal=V15RailCabinWalking.step(from:old.coordinate,to:destination,
                  in:service,envelope:envelope,receipt:receipt,contact:contact),
              case .cabin(let id,let car,let local)=proposal.after,
              let carFrame=service.car(car)
        else { throw V15RailPlayerFault.unqualified }
        let dx=local.x-old.localPosition.x,dy=local.y-old.localPosition.y,dz=local.z-old.localPosition.z
        func shift(_ p:V15RailPoint)->V15RailPoint {
            .init(x:p.x+dx,y:p.y+dy,z:p.z+dz)
        }
        let selected=localView ?? .init(eye:shift(old.localView.eye),target:shift(old.localView.target))
        guard let view=selected.mapped(by:carFrame) else { throw V15RailPlayerFault.invalidPose }
        let nextPose=V15RailPlayerPose(position:proposal.nextWorld,view:view)
        guard nextPose.valid else { throw V15RailPlayerFault.invalidPose }
        var nextMobility=mobility
        guard nextMobility.externalScene(owner:old.owner,active:true,now:now)
        else { throw V15RailPlayerFault.wrongOwner }
        let next=V15RailPlayerAttachment(owner:old.owner,service:id,car:car,
            localPosition:local,localView:selected,committedPose:nextPose,lastFrame:scope.frame)
        var nextBinding=binding
        nextBinding.commit(next,scope:scope)
        binding=nextBinding
        mobility=nextMobility
        pose=nextPose
    }

    /// Return at the current platform by crossing an actual open door.
    /// The last accepted cabin pose is transported to this frame before
    /// evaluating the ordinary local movement; no exit location is snapped.
    static func exit(binding:inout V15RailPlayerBinding,
                     mobility:inout V10MobilityState,
                     pose:inout V15RailPlayerPose,
                     destination:V15RailPoint,
                     scope:V15RailPlayerScope,
                     service:V15RailWorldServiceFrame,
                     portal:V15RailCabinPortal,
                     evidence:V15RailCabinAccessEvidence)throws {
        let old=try checked(binding,mobility:mobility,pose:pose,scope:scope,service:service)
        guard let transfer=V15RailWalkThrough.exit(from:old.coordinate,to:destination,
                  service:service,portal:portal,evidence:evidence),
              let car=service.car(old.car),let view=old.localView.mapped(by:car)
        else { throw V15RailPlayerFault.unqualified }
        let current=V15RailPlayerPose(position:transfer.worldBefore,view:view)
        // The frame may have moved since the last successful owner update,
        // but the actual doorway displacement remains bounded.
        guard let nextPose=current.translated(to:transfer.worldAfter),
              transfer.worldBefore.distance(transfer.worldAfter)<=0.75+tolerance
        else { throw V15RailPlayerFault.invalidPose }
        var nextMobility=mobility
        guard nextMobility.releaseExternal(old.owner) else { throw V15RailPlayerFault.wrongOwner }
        var nextBinding=binding
        nextBinding.commit(nil,scope:scope)
        binding=nextBinding
        mobility=nextMobility
        pose=nextPose
    }

    /// Joint lifecycle migration on the existing serialized owner lane.
    /// No native pose displacement is requested: the caller must attest
    /// that the actual existing player pose is still the committed pose.
    /// All three mutable values are staged, then published together.
    @discardableResult
    static func rebindEpoch(service:inout V15RailWorldService,
                            binding:inout V15RailPlayerBinding,
                            mobility:inout V10MobilityState,
                            pose:V15RailPlayerPose,
                            nextEpoch:UInt64,frame:UInt64,
                            coverage:V15RailWorldCoverage,
                            receipt:V15RailCabinWalkReceipt,
                            expectedMobilityGeneration:UInt64,
                            now:Double)throws->V15ExternalMobilityOwner{
        guard !binding.recoveryRequired,!mobility.externalRecoveryRequired else{
            throw V15RailPlayerFault.recovery
        }
        guard let old=binding.attachment,mobility.externalOwner==old.owner,
              mobility.generation==expectedMobilityGeneration,
              expectedMobilityGeneration<UInt64.max-1 else{
            throw V15RailPlayerFault.wrongOwner
        }
        guard let previous=service.presentation(),previous.paused,
              previous.identity==old.service,previous.worldRevision==old.owner.revision,
              previous.epoch==old.owner.epoch,binding.epoch==previous.epoch,
              binding.revision==previous.worldRevision,
              previous.frame>=binding.lastFrame,old.lastFrame==binding.lastFrame,
              nextEpoch>previous.epoch,frame>0 else{
            throw V15RailPlayerFault.staleScope
        }
        guard pose.valid,pose==old.committedPose,let car=previous.car(old.car),
              let position=car.world(old.localPosition),
              let view=old.localView.mapped(by:car),
              position.distance(pose.position)<tolerance,
              view.eye.distance(pose.view.eye)<tolerance,
              view.target.distance(pose.view.target)<tolerance else{
            throw V15RailPlayerFault.invalidPose
        }
        guard let nextService=service.stageAttachedEpoch(from:previous.epoch,to:nextEpoch,
                    frame:frame,coverage:coverage),
              let fresh=nextService.presentation(),
              receipt.worldRevision==fresh.worldRevision,receipt.service==fresh.identity,
              receipt.epoch==fresh.epoch,receipt.frame==fresh.frame,receipt.car==old.car,
              receipt.visualReady,receipt.contactReady,fresh.paused,!fresh.doorsOpen,
              let nextCar=fresh.car(old.car),nextCar==car else{
            throw V15RailPlayerFault.unqualified
        }
        let scope=V15RailPlayerScope(revision:fresh.worldRevision,epoch:nextEpoch,
            frame:frame,serviceGeneration:old.owner.instanceGeneration)
        guard scope.valid,scope.slot(fresh.identity)==old.owner.slotID else{
            throw V15RailPlayerFault.staleScope
        }
        let owner=V15ExternalMobilityOwner(slotID:old.owner.slotID,revision:old.owner.revision,
            epoch:nextEpoch,serial:expectedMobilityGeneration+1,instanceGeneration:old.owner.instanceGeneration)
        var nextMobility=mobility
        guard nextMobility.rotateExternalEpoch(old.owner,to:owner,
                        expectedGeneration:expectedMobilityGeneration,now:now) else{
            throw V15RailPlayerFault.wrongOwner
        }
        var nextBinding=binding
        nextBinding.commit(.init(owner:owner,service:old.service,car:old.car,
            localPosition:old.localPosition,localView:old.localView,
            committedPose:pose,lastFrame:frame),scope:scope)
        // Existing owner never relinquishes the attached pose to ground
        // movement. No checkpoint, door or external input is opened here.
        service=nextService;binding=nextBinding;mobility=nextMobility
        return owner
    }

    /// Rotate the replay floor of a legally detached binding at the
    /// main-world owner barrier. Do not reset the binding: doing so
    /// would allow a delayed old-epoch boarding callback to reclaim it.
    /// The caller supplies the already committed world epoch and frame.
    @discardableResult
    static func rebindDetachedEpoch(binding:inout V15RailPlayerBinding,
                                     mobility:V10MobilityState,
                                     revision:String,previousEpoch:UInt64,
                                     nextEpoch:UInt64,frame:UInt64,
                                     expectedMobilityGeneration:UInt64)->Bool{
        guard binding.checkpointAllowed,mobility.checkpointAllowed,
              mobility.externalOwner==nil,mobility.pending==nil,
              mobility.generation==expectedMobilityGeneration,
              binding.revision==revision,
              V15RailWorldRegistration.digest(revision),
              previousEpoch>0,binding.epoch==previousEpoch,
              nextEpoch>previousEpoch,frame>0 else{return false}
        let scope=V15RailPlayerScope(revision:revision,epoch:nextEpoch,
            frame:frame,serviceGeneration:1)
        binding.commit(nil,scope:scope)
        return true
    }

    /// Stage the existing service and passenger as one owner transaction.
    /// Never publish a train frame that the attached player cannot consume.
    /// The main-world owner must still close its input gate on rejection
    /// and provide fresh visual/contact evidence before retrying.
    static func advanceAttached(service:inout V15RailWorldService,
                                binding:inout V15RailPlayerBinding,
                                mobility:inout V10MobilityState,
                                pose:inout V15RailPlayerPose,
                                epoch:UInt64,frame:UInt64,seconds:Double,
                                coverage:V15RailWorldCoverage,
                                destination:V15RailPoint,
                                localView:V15RailCabinView?,
                                envelope:V15RailCabinWalkEnvelope,
                                receipt:V15RailCabinWalkReceipt,
                                now:Double,contact:(V15RailPoint)->Bool)throws{
        guard !binding.recoveryRequired,!mobility.externalRecoveryRequired else{
            throw V15RailPlayerFault.recovery
        }
        guard let attachment=binding.attachment,
              mobility.externalOwner==attachment.owner else{
            throw V15RailPlayerFault.wrongOwner
        }
        guard let previous=service.presentation(),
              previous.identity==attachment.service,
              previous.worldRevision==attachment.owner.revision,
              previous.epoch==epoch,attachment.owner.epoch==epoch,
              previous.frame>=attachment.lastFrame,frame>previous.frame else{
            throw V15RailPlayerFault.staleScope
        }
        guard pose.valid,pose==attachment.committedPose else{
            throw V15RailPlayerFault.invalidPose
        }
        var nextService=service
        guard nextService.advance(epoch:epoch,frame:frame,seconds:seconds,
                                  coverage:coverage,paused:false,playerAttached:true),
              let current=nextService.presentation() else{
            throw V15RailPlayerFault.unqualified
        }
        let scope=V15RailPlayerScope(revision:current.worldRevision,epoch:current.epoch,
            frame:current.frame,serviceGeneration:attachment.owner.instanceGeneration)
        var nextBinding=binding
        var nextMobility=mobility
        var nextPose=pose
        try walk(binding:&nextBinding,mobility:&nextMobility,pose:&nextPose,
            destination:destination,localView:localView,scope:scope,service:current,
            envelope:envelope,receipt:receipt,now:now,contact:contact)
        service=nextService
        binding=nextBinding
        mobility=nextMobility
        pose=nextPose
    }

    /// Missing cabin or world evidence never converts the player into a
    /// ground walker. This closes only the matching owner's input gate.
    static func suspend(binding:V15RailPlayerBinding,mobility:inout V10MobilityState,now:Double)->Bool {
        guard now.isFinite,now>=0,let old=binding.attachment,
              mobility.externalOwner==old.owner else { return false }
        return mobility.externalScene(owner:old.owner,active:false,now:now)
    }

    /// World retirement is not a successful exit. Both persistence and
    /// legacy movement remain fenced until owner-level recovery.
    static func retire(binding:inout V15RailPlayerBinding,mobility:inout V10MobilityState)->Bool {
        guard let old=binding.attachment,mobility.externalOwner==old.owner else { return false }
        var nextMobility=mobility
        guard nextMobility.retireExternal(old.owner) else { return false }
        var nextBinding=binding
        nextBinding.retire()
        binding=nextBinding
        mobility=nextMobility
        return true
    }
}
