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
        guard mobility.active == .walk,mobility.pending==nil,mobility.externalOwner==nil,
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
        if let owner=mobility.externalOwner{_ = mobility.releaseExternal(owner)}
        else{mobility.cancelPending()}
    }
}
