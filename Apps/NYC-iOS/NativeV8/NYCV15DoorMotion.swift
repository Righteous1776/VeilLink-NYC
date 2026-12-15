import Foundation

/// Immutable source-object identity for a movable indoor game mesh.
/// Neither name matching nor source-local candidate measurements grant
/// admission into the production city.
struct V15DoorPrimitiveIdentity:Equatable,Codable{
    let model,name,manifestSHA256,meshSHA256:String
    let firstVertex,vertexCount,totalVertices:Int
    var valid:Bool{
        V15ContinuousEntrance.token(model) &&
        V15ContinuousEntrance.token(name) &&
        V15ContinuousEntrance.digest(manifestSHA256) &&
        V15ContinuousEntrance.digest(meshSHA256) &&
        firstVertex>=0 && firstVertex%3==0 &&
        vertexCount>0 && vertexCount%3==0 &&
        totalVertices>0 && totalVertices%3==0 &&
        totalVertices<=100_000 && firstVertex<=totalVertices &&
        vertexCount<=totalVertices-firstVertex
    }
}
enum V15DoorMotionFault:Error,Equatable{
    case source,geometry,identity,limits
}
/// Pure geometry transform shared by the rendering and collision consumers.
/// The original asset is retained, including every movable-part vertex.
struct V15DoorMotionSpec:Equatable{
    enum Motion:Equatable{
        case hinge(pivot:V15EntrancePoint,radians:Double)
        case vertical(metres:Double)
    }
    let identity:V15DoorPrimitiveIdentity
    let motion:Motion
    let duration:Double
    let sourceMinimum,sourceMaximum:V15EntrancePoint
    /// Review authority is deliberately separate from source identity.
    let reviewedMechanism:Bool
    var valid:Bool{
        guard identity.valid,sourceMinimum.valid,sourceMaximum.valid,
              sourceMinimum.x<=sourceMaximum.x,sourceMinimum.y<=sourceMaximum.y,
              sourceMinimum.z<=sourceMaximum.z,
              duration.isFinite,(0.3...12).contains(duration) else{return false}
        switch motion{
        case .hinge(let pivot,let radians):
            return pivot.valid && radians.isFinite && abs(radians)>=0.05 &&
                abs(radians)<=Double.pi &&
                pivot.x>=sourceMinimum.x-0.2 && pivot.x<=sourceMaximum.x+0.2 &&
                pivot.y>=sourceMinimum.y-0.2 && pivot.y<=sourceMaximum.y+0.2 &&
                pivot.z>=sourceMinimum.z-0.2 && pivot.z<=sourceMaximum.z+0.2
        case .vertical(let metres):
            return metres.isFinite && (0.05...6).contains(metres)
        }
    }
    func pose(progress:Double)->V15DoorRigidPose?{
        guard valid,progress.isFinite,(0...1).contains(progress) else{return nil}
        switch motion{
        case .hinge(let pivot,let radians):
            return .init(pivot:pivot,yaw:radians*progress,translation:.init(x:0,y:0,z:0))
        case .vertical(let metres):
            return .init(pivot:.init(x:0,y:0,z:0),yaw:0,translation:.init(x:0,y:metres*progress,z:0))
        }
    }
}
struct V15DoorRigidPose:Equatable{
    let pivot:V15EntrancePoint
    let yaw:Double
    let translation:V15EntrancePoint
    var valid:Bool{
        pivot.valid && translation.valid && yaw.isFinite && abs(yaw)<=Double.pi
    }
    func apply(_ p:V15EntrancePoint)->V15EntrancePoint{
        let f=V15EntranceFrame(origin:pivot,yaw:yaw)
        return f.world(p-pivot)+translation
    }
    func inverse(_ p:V15EntrancePoint)->V15EntrancePoint{
        let f=V15EntranceFrame(origin:pivot,yaw:yaw)
        return f.local(p-translation)+pivot
    }
    func direction(_ v:V15EntrancePoint)->V15EntrancePoint{
        V15EntranceFrame(origin:pivot,yaw:yaw).rotate(v)
    }
    /// Existing native model placement can apply this translation and yaw
    /// to the exact original primitive range. Do not apply it to fixed walls.
    var affineTranslation:V15EntrancePoint{
        let f=V15EntranceFrame(origin:pivot,yaw:yaw)
        return pivot-f.rotate(pivot)+translation
    }
}
struct V15DoorWorldIdentity:Equatable{
    let door,world,revision,domain:String
    let epoch,generation:UInt64
    var valid:Bool{
        [door,world,revision,domain].allSatisfy(V15ContinuousEntrance.token) &&
        epoch>0 && generation>0
    }
}
struct V15DoorMotionFrame:Equatable{
    enum Phase:Equatable{case closed,opening,open,closing,held}
    let world:V15DoorWorldIdentity
    let primitive:V15DoorPrimitiveIdentity
    let tick,poseVersion:UInt64
    let progress:Double
    let phase:Phase
    let transform:V15DoorRigidPose
    var valid:Bool{
        world.valid && primitive.valid && tick>0 && poseVersion>0 &&
        progress.isFinite && (0...1).contains(progress) && transform.valid
    }
}
/// Source-qualified owner receipt, not just the elapsed animation time.
/// A mesh in a render queue does not establish physical clearance.
struct V15DoorMotionReadiness:Equatable{
    let world:V15DoorWorldIdentity
    let primitive:V15DoorPrimitiveIdentity
    let tick,poseVersion,renderFrame:UInt64
    let renderProgress,contactProgress:Double
    let renderTransform,contactTransform:V15DoorRigidPose
    let sharedBudget,geometryReady,clearanceReady:Bool
    let observedAt:Double
    func matches(_ frame:V15DoorMotionFrame,now:Double)->Bool{
        frame.valid && world==frame.world && primitive==frame.primitive &&
        tick==frame.tick && poseVersion==frame.poseVersion && renderFrame>0 &&
        renderProgress==frame.progress && contactProgress==frame.progress &&
        renderTransform==frame.transform && contactTransform==frame.transform &&
        sharedBudget && geometryReady && clearanceReady &&
        observedAt.isFinite && observedAt>=0 && now.isFinite &&
        now>=observedAt && now-observedAt<=0.5
    }
}
/// This observation is returned to the existing world owner; only that
/// owner can provide the live doorway occupancy and collision transaction.
struct V15DoorMotionProposal:Equatable{
    let prior,next:V15DoorMotionFrame
    let sampleTransforms:[V15DoorRigidPose]
    var valid:Bool{
        prior.valid && next.valid && prior.world==next.world &&
        prior.primitive==next.primitive &&
        next.tick>prior.tick &&
        next.poseVersion>=prior.poseVersion &&
        sampleTransforms.count>=2 && sampleTransforms.count<=65 &&
        sampleTransforms.allSatisfy{$0.valid} &&
        sampleTransforms.first==prior.transform &&
        sampleTransforms.last==next.transform
    }
}
enum V15DoorAdvance:Equatable{
    case unchanged
    case held
    case proposed(V15DoorMotionProposal)
}
/// A deterministic animation state holder on the existing simulation lane.
/// No autonomous second world clock, renderer or player movement authority.
struct V15DoorMotionController{
    let world:V15DoorWorldIdentity
    let spec:V15DoorMotionSpec
    private(set) var frame:V15DoorMotionFrame
    private(set) var wantsOpen=false
    private var retired=false
    private var lastRenderFrame:UInt64=0

    init(world:V15DoorWorldIdentity,spec:V15DoorMotionSpec,tick:UInt64)throws{
        guard world.valid,spec.valid,spec.reviewedMechanism,tick>0,
              let pose=spec.pose(progress:0) else{throw V15DoorMotionFault.source}
        self.world=world;self.spec=spec
        frame = .init(world:world,primitive:spec.identity,tick:tick,
                      poseVersion:1,progress:0,phase:.closed,transform:pose)
    }
    mutating func request(open:Bool,eligible:Bool,world current:V15DoorWorldIdentity)->Bool{
        guard !retired,eligible,current==world else{return false}
        wantsOpen=open
        return true
    }
    mutating func retire(){
        retired=true
        wantsOpen=false
        lastRenderFrame=0
    }
    /// Ordinary game door motion is bounded by the existing simulation dt.
    /// The shared physical owner must check every sampled moving-mesh pose
    /// and commit contact and render state together.
    func prepare(tick:UInt64,dt:Double,eligible:Bool,
                 readiness:V15DoorMotionReadiness?,now:Double,
                 clear:(V15DoorRigidPose)->Bool)->V15DoorAdvance{
        // A held tick may be skipped; use only the current bounded dt, never
        // catch up by jumping the mesh through elapsed paused time.
        guard !retired,eligible,tick>frame.tick,
              dt.isFinite,(0.001...0.1).contains(dt),
              let readiness,readiness.matches(frame,now:now),
              readiness.renderFrame>=lastRenderFrame else{return .held}
        let delta=dt/spec.duration
        let destination=wantsOpen ? min(1,frame.progress+delta) : max(0,frame.progress-delta)
        guard destination != frame.progress else{return .unchanged}
        guard frame.poseVersion<UInt64.max,let pose=spec.pose(progress:destination) else{return .held}
        let amount:Double
        switch spec.motion{
        case .hinge(_,let angle):amount=abs(angle*(destination-frame.progress))/0.035
        case .vertical(let metres):amount=abs(metres*(destination-frame.progress))/0.02
        }
        let divisions=max(1,Int(ceil(amount)))
        guard divisions<=64 else{return .held}
        var samples=[V15DoorRigidPose]()
        for i in 0...divisions{
            let progress=i==0 ? frame.progress:i==divisions ? destination:
                frame.progress+(destination-frame.progress)*Double(i)/Double(divisions)
            guard let candidate=spec.pose(progress:progress),clear(candidate) else{return .held}
            samples.append(candidate)
        }
        let phase:V15DoorMotionFrame.Phase=destination==0 ? .closed:
            destination==1 ? .open:wantsOpen ? .opening:.closing
        let next=V15DoorMotionFrame(world:world,primitive:spec.identity,tick:tick,
            poseVersion:frame.poseVersion+1,progress:destination,phase:phase,transform:pose)
        let proposal=V15DoorMotionProposal(prior:frame,next:next,sampleTransforms:samples)
        return proposal.valid ? .proposed(proposal):.held
    }
    mutating func advance(tick:UInt64,dt:Double,eligible:Bool,
                          readiness:V15DoorMotionReadiness?,now:Double,
                          clear:(V15DoorRigidPose)->Bool,
                          commit:(V15DoorMotionProposal)->Bool)->V15DoorAdvance{
        let result=prepare(tick:tick,dt:dt,eligible:eligible,readiness:readiness,now:now,clear:clear)
        switch result{
        case .held:return .held
        case .unchanged:
            // Retain the same geometry version, advance only the existing
            // world tick. The next receipt must match this tick.
            frame = .init(world:frame.world,primitive:frame.primitive,tick:tick,
                poseVersion:frame.poseVersion,progress:frame.progress,phase:frame.phase,
                transform:frame.transform)
            lastRenderFrame=readiness?.renderFrame ?? lastRenderFrame
            return .unchanged
        case .proposed(let proposal):
            guard commit(proposal) else{return .held}
            frame=proposal.next
            lastRenderFrame=readiness?.renderFrame ?? lastRenderFrame
            return .proposed(proposal)
        }
    }
    /// Never permit passage on the basis of an animation's nominal open
    /// phase alone. The current matching render/contact receipt is required.
    func qualifiesOpening(readiness:V15DoorMotionReadiness,now:Double)->Bool{
        !retired && frame.phase == .open && frame.progress==1 &&
        readiness.renderFrame>=lastRenderFrame && readiness.matches(frame,now:now)
    }
}
