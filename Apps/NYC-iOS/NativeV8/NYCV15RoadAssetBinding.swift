import Foundation

// Source geometry metrology is separate from physical admission. A fitted
// mesh may still require animation, render/material and parking verification.
enum V15RoadAssetBinding {
    enum Fault:Error {
        case invalid(String)
    }
    struct Profile:Codable,Equatable {
        let id:Int
        let asset:String
        let halfX,halfZ,halfTrack,halfWheelbase,wheelRadius,mass:Double
        var valid:Bool {
            (0...5).contains(id) &&
            [halfX,halfZ,halfTrack,halfWheelbase,wheelRadius,mass].allSatisfy{$0.isFinite && $0>0} &&
            halfTrack<=halfX && halfWheelbase<=halfZ && halfX<=3 && halfZ<=6 && mass<=10000
        }
    }
    struct Point:Codable,Equatable {
        let x,y,z:Double
        init(_ values:[Double]) {
            x=values[0];y=values[1];z=values[2]
        }
        init(x:Double,y:Double,z:Double) {
            self.x=x;self.y=y;self.z=z
        }
        var vector:[Double]{[x,y,z]}
        var valid:Bool{vector.allSatisfy{$0.isFinite && abs($0)<1e6}}
    }
    struct Bounds:Codable,Equatable {
        let minimum,maximum:Point
        var width:Double{maximum.x-minimum.x}
        var height:Double{maximum.y-minimum.y}
        var length:Double{maximum.z-minimum.z}
        var center:Point{
            .init(x:(minimum.x+maximum.x)/2,y:minimum.y,z:(minimum.z+maximum.z)/2)
        }
        var valid:Bool {
            minimum.valid && maximum.valid &&
            [width,height,length].allSatisfy{$0.isFinite && $0>0.001 && $0<=100}
        }
    }
    struct Joint:Codable,Equatable {
        let name:String
        let index:Int
        let parent:String?
        let position:Point
        let axisX,axisY,axisZ:Point
    }
    struct Measurement:Codable,Equatable {
        let bounds:Bounds
        let wheels:[Joint]
        let steering:[Joint]
        let doors:[Joint]
        let vertices:Int
        let frontTrack,rearTrack,wheelbase:Double?
        let forwardVerified:Bool
    }
    struct Fit:Codable,Equatable {
        let scale:Double
        let sourceCenter:Point
        let width,height,length:Double
        let frontTrack,rearTrack,wheelbase:Double?
        let longitudinalError,lateralError:Double?
        let bodyFits,axlesFit,forwardVerified:Bool
        let issues:[String]
        var animationCandidate:Bool{bodyFits && axlesFit && forwardVerified}
        var transform:V14VehicleDrawPlan.Matrix{
            .init(v:[scale,0,0,0,0,scale,0,0,0,0,scale,0,
                     -sourceCenter.x*scale,-sourceCenter.y*scale,-sourceCenter.z*scale,1])
        }
    }
    private static func require(_ condition:Bool,_ reason:String)throws {
        if !condition{throw Fault.invalid(reason)}
    }
    private static let wheelNames=["wheel_FL","wheel_FR","wheel_RL","wheel_RR"]
    private static let steeringNames=["steer_FL","steer_FR","steering_wheel"]
    private static let doorNames=["door_L","door_R"]
    private struct Node {
        let id:Int
        let name:String
        let parent:String?
        let world:V14VehicleDrawPlan.Matrix
    }
    private static func component(_ bytes:Data,_ offset:Int)->Double{
        let raw=bytes.withUnsafeBytes{UInt32(littleEndian:$0.loadUnaligned(fromByteOffset:offset,as:UInt32.self))}
        return Double(Float(bitPattern:raw))
    }
    private static func normalized(_ values:[Double])->Point {
        let n=sqrt(values.reduce(0){$0+$1*$1})
        if n<=1e-12 || !n.isFinite{return .init(x:0,y:0,z:0)}
        return .init(values.map{$0/n})
    }
    private static func joint(_ node:Node)->Joint {
        let v=node.world.v
        return .init(name:node.name,index:node.id,parent:node.parent,
                     position:.init(node.world.origin),
                     axisX:normalized(Array(v[0..<3])),
                     axisY:normalized(Array(v[4..<7])),
                     axisZ:normalized(Array(v[8..<11])))
    }
    static func measure(_ candidate:V14IndexedVehicle.Candidate)throws->Measurement{
        let index=candidate.index
        let bytes=candidate.geometry
        var low=[Double.infinity,Double.infinity,Double.infinity]
        var high=[-Double.infinity,-Double.infinity,-Double.infinity]
        var nodes=[Node]()
        var seen=Set<Int>()
        var vertices=0
        func visit(_ id:Int,parent:String?,matrix:V14VehicleDrawPlan.Matrix,depth:Int)throws{
            try require(depth<=64 && index.nodes.indices.contains(id) && seen.insert(id).inserted,"node tree")
            let raw=index.nodes[id]
            let world=matrix*(try V14VehicleDrawPlan.Matrix.local(raw))
            try require(world.v.allSatisfy{$0.isFinite && abs($0)<1e8},"world transform")
            let name=raw.name ?? ""
            nodes.append(.init(id:id,name:name,parent:parent,world:world))
            if let mesh=raw.mesh{
                for primitive in index.meshes[mesh].primitives{
                    guard let position=primitive.attributes["POSITION"] else{throw Fault.invalid("POSITION")}
                    let stream=index.streams[position]
                    try require(stream.components==3 && stream.format=="float32","position format")
                    try require(vertices<=3_000_000-stream.count,"metrology vertex budget")
                    vertices+=stream.count
                    for i in 0..<stream.count{
                        let start=stream.offset+i*12
                        let value=[component(bytes,start),component(bytes,start+4),component(bytes,start+8)]
                        let point=world.transform(value)
                        try require(point.allSatisfy{$0.isFinite && abs($0)<1e6},"position extent")
                        for axis in 0..<3 {
                            low[axis]=min(low[axis],point[axis])
                            high[axis]=max(high[axis],point[axis])
                        }
                    }
                }
            }
            for child in raw.children ?? []{
                try visit(child,parent:name,matrix:world,depth:depth+1)
            }
        }
        for root in index.sceneRoots{
            try visit(root,parent:nil,matrix:.identity,depth:0)
        }
        let bounds=Bounds(minimum:.init(low),maximum:.init(high))
        try require(bounds.valid && vertices>0,"source mesh extent")
        func exact(_ names:[String])throws->[Joint]{
            var result=[Joint]()
            for name in names{
                let matches=nodes.filter{$0.name==name}
                try require(matches.count<=1,"duplicate moving node "+name)
                if let node=matches.first{
                    let j=joint(node)
                    try require(j.position.valid && j.axisX.valid && j.axisY.valid && j.axisZ.valid,"joint transform")
                    result.append(j)
                }
            }
            return result
        }
        let wheels=try exact(wheelNames)
        let steering=try exact(steeringNames)
        let doors=try exact(doorNames)
        var front,rear,base:Double?
        var forward=false
        if wheels.count==4{
            let fl=wheels[0].position,fr=wheels[1].position,rl=wheels[2].position,rr=wheels[3].position
            front=abs(fl.x-fr.x)
            rear=abs(rl.x-rr.x)
            let frontZ=(fl.z+fr.z)/2,rearZ=(rl.z+rr.z)/2
            base=abs(frontZ-rearZ)
            let sameSide=(fl.x-fr.x)*(rl.x-rr.x)>0
            let axleAlignment=abs(fl.z-fr.z)<0.15 && abs(rl.z-rr.z)<0.15
            forward=frontZ>rearZ && sameSide && axleAlignment && (front ?? 0)>0.1 && (rear ?? 0)>0.1
        }
        return .init(bounds:bounds,wheels:wheels,steering:steering,doors:doors,vertices:vertices,
                     frontTrack:front,rearTrack:rear,wheelbase:base,forwardVerified:forward)
    }
    static func fit(_ source:Measurement,profile:Profile)throws->Fit {
        try require(source.bounds.valid && profile.valid,"fit inputs")
        let b=source.bounds
        // Uniform scale only: no stretching of axle, cabin or body shape.
        let scale=min(2*profile.halfX/b.width,2*profile.halfZ/b.length)
        try require(scale.isFinite && scale>0.05 && scale<20,"fit scale")
        let width=b.width*scale,height=b.height*scale,length=b.length*scale
        let front=source.frontTrack.map{$0*scale},rear=source.rearTrack.map{$0*scale}
        let wheelbase=source.wheelbase.map{$0*scale}
        let le=wheelbase.map{abs($0-2*profile.halfWheelbase)/(2*profile.halfWheelbase)}
        let te:Double?
        if let front,let rear{
            te=max(abs(front-2*profile.halfTrack),abs(rear-2*profile.halfTrack))/(2*profile.halfTrack)
        }else{te=nil}
        let body=width<=2*profile.halfX+1e-6 && length<=2*profile.halfZ+1e-6 &&
            width>=2*profile.halfX*0.75 && length>=2*profile.halfZ*0.75 && height<=4.0
        let axles=(le ?? 1)<=0.08 && (te ?? 1)<=0.10
        var issues=[String]()
        if !body{issues.append("bodyEnvelope")}
        if source.wheels.count != 4{issues.append("missingAuthoredWheels")}
        if !source.forwardVerified{issues.append("sourceForwardOrAxleAlignment")}
        if !axles{issues.append("axleFit")}
        if source.steering.count<2{issues.append("independentSteeringNodesNotProven")}
        return .init(scale:scale,sourceCenter:b.center,width:width,height:height,length:length,
                     frontTrack:front,rearTrack:rear,wheelbase:wheelbase,longitudinalError:le,lateralError:te,
                     bodyFits:body,axlesFit:axles,forwardVerified:source.forwardVerified,issues:issues)
    }
    /// Derive a candidate geometry-only calibration from the original
    /// fitted source axles. It is never installed implicitly. Keep original
    /// collision envelope, game mass and wheel radius; require both axles
    /// and all LODs to agree before a maintainer changes the native profile.
    static func axleCalibration(_ source:Measurement,profile:Profile)throws->Profile{
        let current=try fit(source,profile:profile)
        try require(current.bodyFits && source.forwardVerified && source.wheels.count==4,"calibration source")
        guard let front=current.frontTrack,let rear=current.rearTrack,let base=current.wheelbase else{
            throw Fault.invalid("missing source axles")
        }
        let halfTrack=(front+rear)/4
        let halfWheelbase=base/2
        try require([halfTrack,halfWheelbase].allSatisfy{$0.isFinite && $0>0},"calibration dimensions")
        try require(abs(front-rear)/max(front,rear)<=0.12,"asymmetric axle width needs separate tracks")
        let proposed=Profile(id:profile.id,asset:profile.asset,halfX:profile.halfX,halfZ:profile.halfZ,
                             halfTrack:halfTrack,halfWheelbase:halfWheelbase,wheelRadius:profile.wheelRadius,mass:profile.mass)
        try require(proposed.valid,"calibration outside body")
        let corrected=try fit(source,profile:proposed)
        try require(corrected.animationCandidate,"calibration did not close source fit")
        return proposed
    }
    static func consensus(_ sources:[Measurement],profile:Profile)throws->Profile{
        try require(sources.count==3,"three LOD measurements required")
        let values=try sources.map{try axleCalibration($0,profile:profile)}
        let tracks=values.map(\.halfTrack),bases=values.map(\.halfWheelbase)
        let track=tracks.reduce(0,+)/3,base=bases.reduce(0,+)/3
        try require(tracks.allSatisfy{abs($0-track)<=0.025} &&
                    bases.allSatisfy{abs($0-base)<=0.025},"LOD axle disagreement")
        let result=Profile(id:profile.id,asset:profile.asset,halfX:profile.halfX,halfZ:profile.halfZ,
                           halfTrack:track,halfWheelbase:base,wheelRadius:profile.wheelRadius,mass:profile.mass)
        try require(result.valid,"consensus profile")
        for source in sources{
            try require(tryFit(source,profile:result),"consensus failed fit")
        }
        return result
    }
    private static func tryFit(_ source:Measurement,profile:Profile)->Bool{
        (try? fit(source,profile:profile).animationCandidate) == true
    }
    /// Derived graft geometry is already expressed in native metres.
    /// Do not feed it back through the uniform fit: a second scale or
    /// recenter would move the wheel hubs away from the physics contacts.
    /// This receipt measures alignment only, never enables a family.
    struct NativeMetreReceipt:Codable,Equatable {
        let profileID:Int
        let bounds:Bounds
        let maximumHubError:Double
        let frontTrack,rearTrack,wheelbase:Double
        let lateralOverflow,longitudinalOverflow,belowGround:Double
        let transformIsIdentity:Bool
        var withinBodyEnvelope:Bool {
            lateralOverflow<=0.025 && longitudinalOverflow<=0.025 && belowGround<=0.025
        }
        var rootTransform:V14VehicleDrawPlan.Matrix{.identity}
    }
    static func nativeMetrePickup(_ source:Measurement,profile:Profile)throws->NativeMetreReceipt{
        try require(profile.valid && profile.id==5 &&
                    profile.asset=="futuristic-electric-pickup","native pickup identity")
        try require(source.bounds.valid && source.vertices>0 && source.forwardVerified &&
                    source.wheels.count==4,"native pickup geometry")
        let expectedNames=Set(wheelNames)
        try require(Set(source.wheels.map(\.name))==expectedNames &&
                    Set(source.wheels.map(\.index)).count==4,"native pickup wheel identity")
        var error=0.0
        for wheel in source.wheels{
            let left=wheel.name.hasSuffix("L")
            let front=wheel.name.hasPrefix("wheel_F")
            let expected=Point(x:left ? profile.halfTrack : -profile.halfTrack,
                               y:profile.wheelRadius,
                               z:front ? profile.halfWheelbase : -profile.halfWheelbase)
            try require(wheel.position.valid,"native pickup hub extent")
            let delta=zip(wheel.position.vector,expected.vector).map{abs($0.0-$0.1)}
            error=max(error,delta.max() ?? .infinity)
        }
        // Metrology tolerance is 1 mm; body clearance remains separate.
        try require(error<=0.001,"native pickup hub mismatch")
        guard let front=source.frontTrack,let rear=source.rearTrack,let base=source.wheelbase else{
            throw Fault.invalid("native pickup missing axles")
        }
        try require([front,rear,base].allSatisfy{$0.isFinite && $0>0} &&
                    abs(front-2*profile.halfTrack)<=0.002 &&
                    abs(rear-2*profile.halfTrack)<=0.002 &&
                    abs(base-2*profile.halfWheelbase)<=0.002,"native pickup axle mismatch")
        let b=source.bounds
        return .init(profileID:profile.id,bounds:b,maximumHubError:error,
                     frontTrack:front,rearTrack:rear,wheelbase:base,
                     lateralOverflow:max(0,max(-b.minimum.x,b.maximum.x)-profile.halfX),
                     longitudinalOverflow:max(0,max(-b.minimum.z,b.maximum.z)-profile.halfZ),
                     belowGround:max(0,-b.minimum.y),transformIsIdentity:true)
    }
    // Apply the same transform to the authored pivot as to the geometry.
    // This is a visual contract, not an animation or collision override.
    static func fittedPivot(_ joint:Joint,fit:Fit)->Point {
        .init(fit.transform.transform(joint.position.vector))
    }
}
