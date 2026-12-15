import Foundation

// Stationary doorway contract for the existing single world owner.
// No secondary scene, player, clock or simulation is created here.
enum V15ContinuousEntranceFault:Error,Equatable{
    case identity,geometry,duplicate,budget
}
struct V15EntrancePoint:Codable,Equatable{
    let x,y,z:Double
    var valid:Bool{[x,y,z].allSatisfy{$0.isFinite && abs($0)<=1_000_000}}
    static func +(a:Self,b:Self)->Self{.init(x:a.x+b.x,y:a.y+b.y,z:a.z+b.z)}
    static func -(a:Self,b:Self)->Self{.init(x:a.x-b.x,y:a.y-b.y,z:a.z-b.z)}
    static func *(a:Self,b:Double)->Self{.init(x:a.x*b,y:a.y*b,z:a.z*b)}
    func distance(_ b:Self)->Double{hypot(hypot(x-b.x,z-b.z),y-b.y)}
    func interpolate(_ b:Self,_ t:Double)->Self{self+(b-self)*t}
}
struct V15EntranceFrame:Codable,Equatable{
    let origin:V15EntrancePoint
    let yaw:Double
    var valid:Bool{origin.valid && yaw.isFinite && abs(yaw)<=Double.pi}
    func rotate(_ v:V15EntrancePoint)->V15EntrancePoint{
        let c=cos(yaw),s=sin(yaw)
        return .init(x:c*v.x+s*v.z,y:v.y,z:-s*v.x+c*v.z)
    }
    func inverseRotate(_ v:V15EntrancePoint)->V15EntrancePoint{
        let c=cos(yaw),s=sin(yaw)
        return .init(x:c*v.x-s*v.z,y:v.y,z:s*v.x+c*v.z)
    }
    func world(_ point:V15EntrancePoint)->V15EntrancePoint{origin+rotate(point)}
    func local(_ point:V15EntrancePoint)->V15EntrancePoint{inverseRotate(point-origin)}
    static func angle(_ a:Double)->Double{atan2(sin(a),cos(a))}
}
struct V15EntrancePose:Codable,Equatable{
    let position,velocity,camera:V15EntrancePoint
    let heading,cameraYaw,cameraPitch:Double
    let firstPerson:Bool
    var valid:Bool{
        position.valid && velocity.valid && camera.valid &&
        hypot(velocity.x,velocity.z)<=20 && abs(velocity.y)<=20 &&
        position.distance(camera)<=30 &&
        heading.isFinite && abs(heading)<=Double.pi &&
        cameraYaw.isFinite && abs(cameraYaw)<=Double.pi &&
        cameraPitch.isFinite && abs(cameraPitch)<=Double.pi/2
    }
    func world(in frame:V15EntranceFrame)->Self{
        .init(position:frame.world(position),velocity:frame.rotate(velocity),
            camera:frame.world(camera),heading:V15EntranceFrame.angle(heading+frame.yaw),
            cameraYaw:V15EntranceFrame.angle(cameraYaw+frame.yaw),
            cameraPitch:cameraPitch,firstPerson:firstPerson)
    }
    func local(in frame:V15EntranceFrame)->Self{
        .init(position:frame.local(position),velocity:frame.inverseRotate(velocity),
            camera:frame.local(camera),heading:V15EntranceFrame.angle(heading-frame.yaw),
            cameraYaw:V15EntranceFrame.angle(cameraYaw-frame.yaw),
            cameraPitch:cameraPitch,firstPerson:firstPerson)
    }
    func agrees(_ b:Self,tolerance:Double=0.000001)->Bool{
        valid && b.valid && tolerance.isFinite && tolerance>=0 &&
        position.distance(b.position)<=tolerance &&
        velocity.distance(b.velocity)<=tolerance &&
        camera.distance(b.camera)<=tolerance &&
        abs(V15EntranceFrame.angle(heading-b.heading))<=tolerance &&
        abs(V15EntranceFrame.angle(cameraYaw-b.cameraYaw))<=tolerance &&
        abs(cameraPitch-b.cameraPitch)<=tolerance && firstPerson==b.firstPerson
    }
}
// The positive local z direction of the threshold points into the building.
// Registration alone cannot cut an opening into source facade geometry.
struct V15ContinuousEntrance:Codable,Equatable{
    let id,world,revision,exterior,interior:String
    let exteriorFrame,interiorFrame,threshold:V15EntranceFrame
    let width,height:Double
    let exteriorLayer,interiorLayer:Int
    let sourceDigest:String
    static func token(_ value:String)->Bool{
        !value.isEmpty && value.utf8.count<=128 &&
        value.utf8.allSatisfy{(48...57).contains($0)||(97...122).contains($0)||$0==45||$0==95}
    }
    static func digest(_ value:String)->Bool{
        value.utf8.count==64 && value.utf8.allSatisfy{(48...57).contains($0)||(97...102).contains($0)}
    }
    var valid:Bool{
        [id,world,revision,exterior,interior].allSatisfy(Self.token) &&
        exterior != interior && exteriorFrame.valid && interiorFrame.valid && threshold.valid &&
        width.isFinite && (0.9...12).contains(width) &&
        height.isFinite && (1.9...8).contains(height) &&
        (-32...64).contains(exteriorLayer) && (-32...64).contains(interiorLayer) &&
        Self.digest(sourceDigest)
    }
    func frame(domain:String)->V15EntranceFrame?{
        domain==exterior ? exteriorFrame:domain==interior ? interiorFrame:nil
    }
    func layer(domain:String)->Int?{
        domain==exterior ? exteriorLayer:domain==interior ? interiorLayer:nil
    }
    func opposite(_ domain:String)->String?{
        domain==exterior ? interior:domain==interior ? exterior:nil
    }
    func side(_ p:V15EntrancePoint)->Double{threshold.local(p).z}
    func passage(at p:V15EntrancePoint,radius:Double,bodyHeight:Double)->Bool{
        let local=threshold.local(p)
        return local.valid && abs(local.x)+radius<=width/2 &&
            local.y>=(-0.06) && local.y+bodyHeight<=height+0.000001
    }
}
// The live world must supply matched render/contact evidence. A catalogue,
// isolated interior screen or UI intent cannot qualify a doorway.
struct V15EntranceReadiness:Equatable{
    let entrance,world,revision,sourceDigest:String
    let epoch,tick,generation:UInt64
    let renderFrame:UInt64
    let exteriorContact,interiorContact,thresholdContact:Bool
    let exteriorVisible,interiorVisible,openingClear:Bool
    let sharedBudgetReady:Bool
    let observedAt:Double
    func matches(_ door:V15ContinuousEntrance,epoch:UInt64,tick:UInt64,now:Double)->Bool{
        entrance==door.id && world==door.world && revision==door.revision &&
        sourceDigest==door.sourceDigest && self.epoch==epoch && epoch>0 &&
        self.tick==tick && tick>0 && generation>0 && renderFrame>0 &&
        exteriorContact && interiorContact && thresholdContact &&
        exteriorVisible && interiorVisible && openingClear && sharedBudgetReady &&
        observedAt.isFinite && observedAt>=0 && now.isFinite &&
        now>=observedAt && now-observedAt<=0.5
    }
}
struct V15EntranceWalkStep:Equatable{
    let player,world,revision,domain:String
    let epoch,previousTick,tick:UInt64
    let previous,current:V15EntrancePose
    let seconds:Double
    let radius,bodyHeight:Double
    let eligible:Bool
    var valid:Bool{
        [player,world,revision,domain].allSatisfy(V15ContinuousEntrance.token) &&
        epoch>0 && previousTick>0 && tick>previousTick && tick-previousTick==1 &&
        previous.valid && current.valid && seconds.isFinite && (0.001...0.1).contains(seconds) &&
        radius.isFinite && (0.2...0.45).contains(radius) &&
        bodyHeight.isFinite && (1.4...2.1).contains(bodyHeight) && eligible
    }
}
// The result preserves the current world pose, not an authored spawn point.
struct V15EntranceTransfer:Equatable{
    let player,world,revision,entrance,from,to:String
    let epoch,tick,generation,renderFrame:UInt64
    let crossing:V15EntrancePoint
    let worldPose,localPose:V15EntrancePose
    let fromLayer,toLayer:Int
    let fraction:Double
}
enum V15EntranceCrossing{
    // The contact callback must query the existing level-aware world owner.
    static func prepare(door:V15ContinuousEntrance,step:V15EntranceWalkStep,
                        readiness:V15EntranceReadiness,now:Double,
                        clear:(V15EntrancePoint,Int,Double,Double)->Bool)->V15EntranceTransfer?{
        guard door.valid,step.valid,step.world==door.world,step.revision==door.revision,
              readiness.matches(door,epoch:step.epoch,tick:step.tick,now:now),
              let from=door.frame(domain:step.domain),let toID=door.opposite(step.domain),
              let to=door.frame(domain:toID),let fromLayer=door.layer(domain:step.domain),
              let toLayer=door.layer(domain:toID) else{return nil}
        let before=step.previous.world(in:from)
        let after=step.current.world(in:from)
        guard before.valid,after.valid,before.firstPerson==after.firstPerson else{return nil}
        let length=before.position.distance(after.position)
        guard length>0.000001,length<=step.seconds*10+0.02 else{return nil}
        let a=door.side(before.position),b=door.side(after.position)
        let entering=step.domain==door.exterior
        // Include a start exactly on the plane after a blocked previous tick;
        // require positive displacement across it, never a stationary claim.
        guard (entering ? (a<=0 && b>0):(a>=0 && b<0)),
              abs(b-a)>0.000001 else{return nil}
        let t = -a/(b-a)
        guard t.isFinite,(0...1).contains(t) else{return nil}
        let hit=before.position.interpolate(after.position,t)
        guard door.passage(at:hit,radius:step.radius,bodyHeight:step.bodyHeight),
              clear(hit,fromLayer,step.radius,step.bodyHeight),
              clear(hit,toLayer,step.radius,step.bodyHeight) else{return nil}
        let count=max(1,Int(ceil(length/0.04)))
        guard count<=32 else{return nil}
        for i in 0...count{
            let u=Double(i)/Double(count)
            let point=before.position.interpolate(after.position,u)
            let side=door.side(point)
            let layer = (entering ? side<0:side>0) ? fromLayer:toLayer
            guard clear(point,layer,step.radius,step.bodyHeight) else{return nil}
            if abs(side)<=step.radius{
                guard door.passage(at:point,radius:step.radius,bodyHeight:step.bodyHeight),
                      clear(point,fromLayer,step.radius,step.bodyHeight),
                      clear(point,toLayer,step.radius,step.bodyHeight) else{return nil}
            }
        }
        let local=after.local(in:to)
        guard local.valid,local.world(in:to).agrees(after) else{return nil}
        return .init(player:step.player,world:step.world,revision:step.revision,
            entrance:door.id,from:step.domain,to:toID,epoch:step.epoch,tick:step.tick,
            generation:readiness.generation,renderFrame:readiness.renderFrame,
            crossing:hit,worldPose:after,localPose:local,fromLayer:fromLayer,
            toLayer:toLayer,fraction:t)
    }
}
// Recheck preparation at commit time. The caller cannot supply a forged
// transfer, and a failed existing-owner commit leaves the fence unchanged.
struct V15EntranceTransferGate{
    private var epoch:UInt64=0
    private var tick:UInt64=0
    private var frame:UInt64=0
    private var player:String?
    private var world:String?
    private var revision:String?
    private var domain:String?
    private var retired:UInt64=0
    mutating func retire(through scope:UInt64){
        retired=max(retired,scope)
        if epoch<=retired{domain=nil}
    }
    mutating func admit(door:V15ContinuousEntrance,step:V15EntranceWalkStep,
                        readiness:V15EntranceReadiness,currentDomain:String,
                        currentWorldPose:V15EntrancePose,now:Double,
                        clear:(V15EntrancePoint,Int,Double,Double)->Bool,
                        commit:(V15EntranceTransfer)->Bool)->Bool{
        guard let transfer=V15EntranceCrossing.prepare(door:door,step:step,
            readiness:readiness,now:now,clear:clear),
              transfer.epoch>retired,transfer.epoch>=epoch,
              (transfer.epoch>epoch || (transfer.tick>tick && transfer.renderFrame>=frame)),
              transfer.from==currentDomain,
              currentWorldPose.agrees(transfer.worldPose) else{return false}
        if transfer.epoch==epoch{
            guard player==transfer.player,world==transfer.world,
                  revision==transfer.revision,domain==currentDomain else{return false}
        }
        guard commit(transfer) else{return false}
        epoch=transfer.epoch;tick=transfer.tick;frame=transfer.renderFrame
        player=transfer.player;world=transfer.world;revision=transfer.revision
        domain=transfer.to
        return true
    }
}
// Bounded immutable registration. Empty/missing registrations grant nothing.
struct V15ContinuousEntranceRegistry{
    let world,revision:String
    private let byID:[String:V15ContinuousEntrance]
    private let byDomain:[String:[String]]
    private let domainFrames:[String:V15EntranceFrame]
    static let maximum=512
    init(world:String,revision:String,doors:[V15ContinuousEntrance])throws{
        guard V15ContinuousEntrance.token(world),V15ContinuousEntrance.token(revision)
        else{throw V15ContinuousEntranceFault.identity}
        guard doors.count<=Self.maximum else{throw V15ContinuousEntranceFault.budget}
        var ids=[String:V15ContinuousEntrance]()
        var domains=[String:[String]]()
        var frames=[String:V15EntranceFrame]()
        for door in doors{
            guard door.valid,door.world==world,door.revision==revision
            else{throw V15ContinuousEntranceFault.geometry}
            guard ids[door.id]==nil else{throw V15ContinuousEntranceFault.duplicate}
            // A stationary domain must have one exact transform, even
            // when its entrances are distant from each other.
            for (domain,frame) in [(door.exterior,door.exteriorFrame),
                                   (door.interior,door.interiorFrame)]{
                if let prior=frames[domain],prior != frame{
                    throw V15ContinuousEntranceFault.geometry
                }
                frames[domain]=frame
                domains[domain,default:[]].append(door.id)
            }
            ids[door.id]=door
        }
        for key in Array(domains.keys){domains[key]?.sort()}
        self.world=world;self.revision=revision
        byID=ids;byDomain=domains;domainFrames=frames
    }
    var count:Int{byID.count}
    func door(_ id:String)->V15ContinuousEntrance?{byID[id]}
    func nearby(domain:String,worldPosition:V15EntrancePoint,radius:Double)->[V15ContinuousEntrance]{
        guard worldPosition.valid,radius.isFinite,(0.1...32).contains(radius) else{return []}
        return (byDomain[domain] ?? []).compactMap{byID[$0]}.filter{
            $0.threshold.origin.distance(worldPosition)<=radius
        }.sorted{
            let a=$0.threshold.origin.distance(worldPosition),b=$1.threshold.origin.distance(worldPosition)
            return a==b ? $0.id<$1.id:a<b
        }
    }
}


/// Read-only movement admission for the existing simulation step. A closed
/// or unready doorway is not equivalent to there being no doorway.
enum V15EntranceDecision:Equatable{
    enum Hold:Equatable{
        case invalidStep,unregisteredDomain,ambiguousThreshold
        case missingReadiness,contactOrGeometry,ownerRejected
    }
    case stay
    case hold(Hold)
    case transfer(V15EntranceTransfer)
}
struct V15EntranceMovementReview{
    let decision:V15EntranceDecision
    let door:V15ContinuousEntrance?
    let readiness:V15EntranceReadiness?
}
extension V15ContinuousEntranceRegistry{
    /// Detect a doorway in the swept corridor, independently of its
    /// readiness. Never select a farther loaded doorway when the closer
    /// crossing is blocked. The registry is not a wall-collision substitute.
    func review(step:V15EntranceWalkStep,receipts:[V15EntranceReadiness],now:Double,
                clear:(V15EntrancePoint,Int,Double,Double)->Bool)->V15EntranceMovementReview{
        func hold(_ reason:V15EntranceDecision.Hold)->V15EntranceMovementReview{
            .init(decision:.hold(reason),door:nil,readiness:nil)
        }
        guard step.valid,step.world==world,step.revision==revision,
              now.isFinite,now>=0,receipts.count<=Self.maximum
        else{return hold(.invalidStep)}
        // A domain may have many doorways; all of them must share the
        // same frame. A registration conflict cannot be resolved by order.
        guard let frame=domainFrames[step.domain] else{return hold(.unregisteredDomain)}
        let before=step.previous.world(in:frame)
        let after=step.current.world(in:frame)
        guard before.valid,after.valid,
              before.position.distance(after.position)<=step.seconds*10+0.02
        else{return hold(.invalidStep)}
        let candidates=nearby(domain:step.domain,worldPosition:before.position,radius:16)
        var crossing=[V15ContinuousEntrance]()
        for door in candidates{
            guard door.frame(domain:step.domain)==frame else{return hold(.invalidStep)}
            let a=door.side(before.position),b=door.side(after.position)
            let entering=step.domain==door.exterior
            guard entering ? (a<=0 && b>0):(a>=0 && b<0),
                  abs(b-a)>0.000001 else{continue}
            let t = -a/(b-a)
            let hit=door.threshold.local(before.position.interpolate(after.position,t))
            // Include a footprint that overlaps the opening, even when
            // it cannot actually fit. Do not treat the frame as passable.
            if abs(hit.x)<=door.width/2+step.radius,
               hit.y>=(-step.bodyHeight),hit.y<=door.height{
                crossing.append(door)
            }
        }
        guard !crossing.isEmpty else{
            return .init(decision:.stay,door:nil,readiness:nil)
        }
        guard crossing.count==1,let door=crossing.first else{
            return hold(.ambiguousThreshold)
        }
        let evidence=receipts.filter{$0.entrance==door.id}
        guard evidence.count==1,let receipt=evidence.first,
              receipt.matches(door,epoch:step.epoch,tick:step.tick,now:now)
        else{return .init(decision:.hold(.missingReadiness),door:door,readiness:nil)}
        guard let transfer=V15EntranceCrossing.prepare(door:door,step:step,
            readiness:receipt,now:now,clear:clear)
        else{return .init(decision:.hold(.contactOrGeometry),door:door,readiness:receipt)}
        return .init(decision:.transfer(transfer),door:door,readiness:receipt)
    }
}
/// Single simulation-owned entrance coordinator. The input step is a
/// proposal from native walking, not an already committed teleport.
/// On hold, retain the previous committed pose; on stay, continue the
/// ordinary native movement pipeline. On transfer, the existing owner
/// commits the same world pose in the new local frame exactly once.
struct V15EntranceMovementAdmission{
    private var gate=V15EntranceTransferGate()
    private var retired:UInt64=0
    mutating func retire(through scope:UInt64){
        retired=max(retired,scope)
        gate.retire(through:scope)
    }
    mutating func advance(registry:V15ContinuousEntranceRegistry,
                          step:V15EntranceWalkStep,receipts:[V15EntranceReadiness],
                          currentDomain:String,currentWorldPose:V15EntrancePose,now:Double,
                          clear:(V15EntrancePoint,Int,Double,Double)->Bool,
                          commit:(V15EntranceTransfer)->Bool)->V15EntranceDecision{
        guard currentDomain==step.domain else{return .hold(.invalidStep)}
        guard step.epoch>retired else{return .hold(.ownerRejected)}
        let review=registry.review(step:step,receipts:receipts,now:now,clear:clear)
        guard case .transfer(let proposed)=review.decision,
              let door=review.door,let receipt=review.readiness
        else{return review.decision}
        guard gate.admit(door:door,step:step,readiness:receipt,
                         currentDomain:currentDomain,currentWorldPose:currentWorldPose,
                         now:now,clear:clear,commit:{ actual in
                             // The contact query may invalidate the earlier
                             // review; commit only the identical transfer.
                             actual==proposed && commit(actual)
                         })
        else{return .hold(.ownerRejected)}
        return .transfer(proposed)
    }
}
