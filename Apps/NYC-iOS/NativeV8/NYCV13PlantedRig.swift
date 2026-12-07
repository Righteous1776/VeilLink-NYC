import Foundation
#if canImport(simd)
import simd
#endif

/// Source-derived, cyclic upper-body motion. No source root translation.
struct V14GaitCurves:Decodable {
    struct Curve:Decodable {
        let source,sourceSHA256:String
        let cycles:Int
        let cycleSeconds:Double
        let samples:[[Double]]
    }
    let schema,samplesPerCycle:Int
    let curves:[Curve]
    static let dataSHA256="9d6d9f69c59f67233059d6c341b8b1e37fec0e709b354682424a08bd58471b57"
    static let pins=[
        ("animation/walk-slow-07_04.bvh","214f247a78c37e65450d38bfd1c2bb63c0d69a39d76cf20db99d4ec18e9d9532"),
        ("animation/walk-normal-07_01.bvh","cdfa9eb68a9e5a684a401fd8776be6a477272f9174cb80dd14e5dad6b736d82b"),
        ("animation/walk-brisk-07_12.bvh","39a3de0fc98beda340df2cbbc62bd4e528eb09cce5b5d11bbc05f62e0a799bda")
    ]
    var valid:Bool {
        guard schema==1,samplesPerCycle==64,curves.count==3 else{return false}
        for (i,c) in curves.enumerated(){
            guard c.source==Self.pins[i].0,c.sourceSHA256==Self.pins[i].1,c.cycles>0,(0.55...1.9).contains(c.cycleSeconds),c.samples.count==64 else{return false}
            for s in c.samples{
                guard s.count==4,s.allSatisfy({$0.isFinite}),(-0.65...0.65).contains(s[0]),(0...0.95).contains(s[1]),(-0.65...0.65).contains(s[2]),(0...0.95).contains(s[3]) else{return false}
            }
        }
        return true
    }
    func arm(side:Int,phase:Double,speed:Double)->(flex:Double,elbow:Double)?{
        guard (0...1).contains(side),phase.isFinite,speed.isFinite,curves.count==3 else{return nil}
        let p=(phase-floor(phase))*64,i=min(63,Int(p)),j=(i+1)%64,t=p-Double(i),k=side*2
        guard curves.allSatisfy({$0.samples.count==64 && $0.samples[i].count==4 && $0.samples[j].count==4}) else{return nil}
        // Crossfade between slow/normal/brisk clips; these are presentation
        // speed bands, not a claim of source mocap translation speed.
        let band=min(2,max(0,(speed-0.7)/0.85)),lo=min(1,Int(band)),blend=band-Double(lo)
        func value(_ c:Int,_ field:Int)->Double{
            let a=curves[c].samples[i][field],b=curves[c].samples[j][field]
            return a+(b-a)*t
        }
        let a=value(lo,k),b=value(lo,k+1)
        return (a+(value(lo+1,k)-a)*blend,b+(value(lo+1,k+1)-b)*blend)
    }
}
/// Four non-cyclic, source-derived turn transitions. Positive native yaw
/// turns toward anatomical left (+X); negative turns toward right.
struct V14TurnCurves:Decodable {
    struct Turn:Decodable {
        let source,sourceSHA256,mode:String
        let direction,firstFrame,lastFrame,sourceFrames:Int
        let durationSeconds,angleRadians,coherence:Double
        let headingProgress:[Double],samples:[[Double]]
    }
    let schema,samplesPerTurn:Int
    let turns:[Turn]
    static let dataSHA256="48936e334355faf5e34f4ad78b5e40a25d33feae50fc9a3b07756541e0c2d27d"
    static let pins=[
        ("animation/turn-in-place-69_16.bvh","7f99fe5e6c1019c77b9e2b5d8b872226d71d4cff627a4181aa47b6a2e1902263","stand",1),
        ("animation/turn-in-place-opposite-69_18.bvh","7ca026524368751b82c3adca6ca6855e3b9e95bd278cc275929e6aed96c7d1df","stand",-1),
        ("animation/walk-turn-right-90-69_20.bvh","0c0fd03bfab2231ee17071262a0a91c4308c7a6a560bfc94f35708b7ddd1c3c3","walk",-1),
        ("animation/walk-turn-left-90-69_24.bvh","0450ab19de96c28ab3d079e7770a23f2ea7986266c58e63a2fa9d2319036f74d","walk",1)
    ]
    var valid:Bool{
        guard schema==1,samplesPerTurn==64,turns.count==4 else{return false}
        for (i,t) in turns.enumerated(){
            let p=Self.pins[i]
            guard t.source==p.0,t.sourceSHA256==p.1,t.mode==p.2,t.direction==p.3,
                  (0.4...3.3).contains(t.durationSeconds),(0.75...6.5).contains(t.angleRadians),
                  (0.68...1.000001).contains(t.coherence),t.firstFrame>=0,t.lastFrame>t.firstFrame,t.lastFrame<t.sourceFrames,
                  t.headingProgress.count==64,t.headingProgress.first==0,t.headingProgress.last==1,t.samples.count==64 else{return false}
            for (a,b) in zip(t.headingProgress,t.headingProgress.dropFirst()) where !(a.isFinite && b.isFinite && a>=0 && a<=b && b<=1){return false}
            for s in t.samples{
                guard s.count==4,s.allSatisfy({$0.isFinite}),(-0.65...0.65).contains(s[0]),(0...0.95).contains(s[1]),(-0.65...0.65).contains(s[2]),(0...0.95).contains(s[3]) else{return false}
            }
        }
        return true
    }
    func index(walking:Bool,direction:Int)->Int?{
        guard direction==1 || direction == -1 else{return nil}
        return walking ? (direction==1 ? 3:2):(direction==1 ? 0:1)
    }
    func arm(index:Int,side:Int,progress:Double)->(flex:Double,elbow:Double)?{
        guard turns.indices.contains(index),(0...1).contains(side),progress.isFinite else{return nil}
        let t=turns[index],p=min(1,max(0,progress)),k=side*2
        guard t.samples.count==64,t.headingProgress.count==64 else{return nil}
        // Invert the recorded monotone heading envelope; plateaus do not
        // divide by zero and endpoints clamp (never wrap into a new turn).
        let hi=p>=1 ? 63:p<=0 ? 0:(t.headingProgress.firstIndex(where:{$0>=p}) ?? 63)
        let lo=max(0,hi-1),span=t.headingProgress[hi]-t.headingProgress[lo]
        let blend=p>=1 ? 1:p<=0 ? 0:span>1e-9 ? min(1,max(0,(p-t.headingProgress[lo])/span)):0
        guard t.samples[lo].count==4,t.samples[hi].count==4 else{return nil}
        let a=t.samples[lo],b=t.samples[hi]
        return (a[k]+(b[k]-a[k])*blend,a[k+1]+(b[k+1]-a[k+1])*blend)
    }
}
/// Presentation transition owner. Tracks the yaw actually accepted by the
/// existing rig, not source root motion or input commands. Never writes physics.
struct V14TurnPlayback {
    private(set) var index:Int?
    private(set) var progress=0.0,weight=0.0
    private var direction=0,completedDirection=0
    private var walking=false
    mutating func update(speed:Double,yawDelta:Double,headingError:Double,dt:Double,curves:V14TurnCurves?){
        guard let curves,[speed,yawDelta,headingError,dt].allSatisfy({$0.isFinite}),dt>0,dt<=0.1 else{self=Self();return}
        let active=abs(headingError)>0.12 || abs(yawDelta)/dt>0.48
        let signed=abs(yawDelta)>0.0001 ? yawDelta:headingError
        let sign=signed>=0 ? 1:-1
        // Hold the current source through the turn. Mode changes/reversals
        // retire its influence before selecting another transition.
        let moving=walking ? speed>=0.22:speed>=0.42
        if !active || completedDirection != sign{completedDirection=0}
        let desired=active && completedDirection==0 ? curves.index(walking:moving,direction:sign):nil
        if index==nil,let desired{
            index=desired;direction=sign;walking=moving;progress=0
        }
        let matches=active && index != nil && desired==index
        if let i=index,curves.turns.indices.contains(i),matches{
            progress=min(1,progress+max(0,yawDelta*Double(direction))/curves.turns[i].angleRadians)
            if progress>=1{completedDirection=direction}
        }
        let target=matches && progress<1 ? 0.60:0.0
        weight+=(target-weight)*(1-exp(-dt/(target>weight ? 0.14:0.10)))
        if target==0 && weight<0.008{
            index=nil;progress=0;weight=0;direction=0
            if let desired,active && !matches{
                index=desired;direction=sign;walking=moving
            }
        }
    }
}
#if canImport(simd)
/// Presentation-only original PersonRig gait on the authoritative walking
/// ground plane. World-space contacts persist across ordinary turns/stops.
/// No physics writes, no second actor controller, no per-vertex IK.
struct V13PlantedRig {
    typealias V = SIMD3<Double>
    private struct Foot {
        let side:Double
        var plant=V.zero,ankle=V.zero,lift=V.zero,target=V.zero
        var yaw=0.0,pitch=0.0,toe=0.0,contact=1.0,stance=0.0
        var swing=false,liftYaw=0.0,liftPitch=0.0,liftToe=0.0,liftGround=0.0,targetYaw=0.0,swingYaw=0.0
    }
    private var feet=[Foot(side:1),Foot(side:-1)]
    private var placed=false,root=V.zero,velocity=V.zero
    private(set) var landed=false
    private var yaw=0.0,phase=0.05,gait=0.0,run=0.0,pelvis=0.0,sway=0.0,time=3.066
    private var pelvisYaw=0.0,pelvisRoll=0.0,pelvisTilt=0.035,spread=0.0
    private let seed:Double
    private let authoredGait:V14GaitCurves?
    private let authoredTurns:V14TurnCurves?
    private var turn=V14TurnPlayback()
    var activeAuthoredTurn:Int?{turn.index}
    init(seed:Double=0.42,authoredGait:V14GaitCurves?=nil,authoredTurns:V14TurnCurves?=nil){self.seed=seed.isFinite ? seed:0.42;self.authoredGait=authoredGait?.valid==true ? authoredGait:nil;self.authoredTurns=authoredTurns?.valid==true ? authoredTurns:nil;time=self.seed*7.3}
    private let thigh=0.42,shin=0.42,ankleH=0.08
    private let heel=V(0,-0.08,-0.07),toeJoint=V(0,-0.06,0.135)
    private static func clamp(_ x:Double,_ a:Double=0,_ b:Double=1)->Double{min(b,max(a,x))}
    private static func mix(_ a:Double,_ b:Double,_ t:Double)->Double{a+(b-a)*t}
    private static func smooth(_ a:Double,_ b:Double,_ x:Double)->Double{let t=clamp((x-a)/(b-a));return t*t*(3-2*t)}
    private static func wrap(_ a:Double)->Double{a-(a/(2*Double.pi)).rounded()*2*Double.pi}
    private static func unit(_ v:V,_ fallback:V)->V{let d=simd_length(v);return d>1e-9 ? v/d:fallback}
    private func rest(_ side:Double,_ p:V,_ a:Double)->V{p+V(cos(a)*side*0.074,0,-sin(a)*side*0.074)}
    private func ankle(_ p:V,_ a:Double,_ pitch:Double,_ pivot:V)->V{
        let y = -pivot.y*cos(pitch)+pivot.z*sin(pitch),z = -pivot.y*sin(pitch)-pivot.z*cos(pitch)
        return p+V(sin(a)*(pivot.z+z),pivot.y+ankleH+y,cos(a)*(pivot.z+z))
    }
    private static func q(_ axis:V,_ angle:Double)->simd_quatd{simd_quatd(angle:angle,axis:axis)}
    private func pelvisQ()->simd_quatd{
        Self.q(V(0,1,0),yaw+pelvisYaw)*Self.q(V(0,0,1),pelvisRoll)*Self.q(V(1,0,0),pelvisTilt)
    }
    private func hipOffset(_ side:Double,_ q:simd_quatd)->V{q.act(V(side*0.09,-0.04,0))}
    // Read-only harness view; does not change the simulation or rendering.
    var contacts:[(plant:V,swing:Bool)]{feet.map{($0.plant,$0.swing)}}
    mutating func reset(){self=Self(seed:seed,authoredGait:authoredGait,authoredTurns:authoredTurns)}
    private mutating func place(_ p:V,_ heading:Double){
        reset();placed=true;root=p;yaw=heading;pelvis=p.y+ankleH+(thigh+shin)*0.997+0.04
        for i in 0..<2{
            var f=feet[i];f.plant=rest(f.side,p,yaw);f.yaw=yaw+f.side*0.09
            f.ankle=ankle(f.plant,f.yaw,0,heel);f.swingYaw=f.yaw;feet[i]=f
        }
    }
    mutating func update(x:Double,z:Double,ground:Double,heading:Double,dt:Double,authoritativeSpeed:Double?=nil)->[SIMD4<Float>]{
        landed=false
        guard [x,z,ground,heading,dt].allSatisfy({$0.isFinite}) else{reset();return []}
        let p=V(x,ground,z)
        if !placed || hypot(p.x-root.x,p.z-root.z)>3 || abs(p.y-root.y)>0.5{
            place(p,heading);return pose()
        }
        let d=Self.clamp(dt,0.0001,0.1);time+=d
        var v=V((p.x-root.x)/d,0,(p.z-root.z)/d)
        // A renderer may skip simulation snapshots; displacement / render dt
        // must not produce an artificial sprint or exaggerated arm motion.
        if let speed=authoritativeSpeed,speed.isFinite,speed>=0{
            let measured=simd_length(v)
            if measured>1e-6{v*=min(1,speed/measured)}
        }
        velocity+=(v-velocity)*(1-exp(-d/0.1));root=p
        let speed=simd_length(velocity),err=Self.wrap(heading-yaw)
        let yawDelta=Self.clamp(err,-3.4*d,3.4*d)
        yaw=Self.wrap(yaw+yawDelta)
        turn.update(speed:speed,yawDelta:yawDelta,headingError:err,dt:d,curves:authoredTurns)
        let sn=sin(yaw),cs=cos(yaw),forward=velocity.x*sn+velocity.z*cs
        gait+=(min(1,speed/0.9)-gait)*(1-exp(-d/0.22))
        run+=(Self.smooth(2.3,3.6,speed)-run)*(1-exp(-d/0.3))
        let duty=Self.mix(0.6,0.29-0.07*Self.smooth(4.5,8,speed),run)
        var cadence=0.0
        if speed>0.08{
            cadence=max(0.72,Self.mix(pow(speed,0.43)/1.22,1.3+0.13*(speed-3),run))
        }else{
            let unsettled=feet.contains{f in
                let r=rest(f.side,p,yaw)
                return hypot(f.plant.x-r.x,f.plant.z-r.z)>0.07 || abs(Self.wrap(f.yaw-yaw-f.side*0.09))>0.25 || f.swing
            }
            if unsettled{cadence=0.95}
        }
        if abs(err)>0.12{cadence=max(cadence,0.95)}
        let prev=phase;phase=(phase+cadence*d).truncatingRemainder(dividingBy:1)
        let swingTime=cadence>0 ? (1-duty)/cadence:0.4,stanceTime=cadence>0 ? duty/cadence:0.6
        for i in 0..<2{
            var f=feet[i]
            let off=Double(i)*0.5,lp0=(prev+off).truncatingRemainder(dividingBy:1),lp=(phase+off).truncatingRemainder(dividingBy:1)
            if cadence>0 && f.swing && lp<lp0{
                f.swing=false;f.plant=f.target;f.yaw=f.targetYaw
                if speed>0.12 && (authoritativeSpeed ?? speed)>0.12{landed=true}
            }else if cadence>0 && !f.swing && lp>=duty && lp>=lp0{
                f.swing=true;f.lift=f.ankle;f.liftYaw=f.yaw;f.liftPitch=f.pitch;f.liftToe=f.toe;f.liftGround=f.plant.y
            }
            if f.swing{
                let w=Self.clamp((lp-duty)/(1-duty)),rem=(1-w)*swingTime
                let predicted=yaw+Self.clamp(Self.wrap(heading-yaw),-3.4*rem,3.4*rem)
                let lead=forward*stanceTime*0.33,lat=f.side*0.074
                f.target=V(p.x+velocity.x*rem+sin(predicted)*lead+cos(predicted)*lat,p.y,p.z+velocity.z*rem+cos(predicted)*lead-sin(predicted)*lat)
                f.targetYaw=predicted+f.side*0.09
                let strike = -0.26*gait*(1-run*0.5)
                let end=ankle(f.target,f.targetYaw,strike,heel)
                let ease=Self.mix(w*w*(3-2*w),Self.smooth(0.12,1,w),run)
                let step=hypot(end.x-f.lift.x,end.z-f.lift.z)
                let clearance=(0.03+0.055*min(1,step/0.9))*(1-run)+run*0.18+max(0,f.target.y-f.liftGround)*1.15
                let bump=Self.mix(sin(Double.pi*w)*(1.12-0.3*w),sin(Double.pi*pow(w,0.6)),run)
                f.ankle=f.lift+(end-f.lift)*ease+V(0,clearance*bump,0)
                f.pitch=f.liftPitch*(1-Self.smooth(0,0.5,w))+strike*Self.smooth(0.35,1,w)-0.12*gait*sin(Double.pi*w)*(1-run)
                f.toe=f.liftToe*(1-Self.smooth(0,0.3,w))
                f.swingYaw=f.liftYaw+Self.wrap(f.targetYaw-f.liftYaw)*ease
                f.contact=max(0.25*(1-Self.smooth(0,0.2,w)),Self.smooth(0.82,1,w));f.stance=0
            }else{
                let u=Self.clamp(lp/duty)
                var pitch=0.0,pivot=heel
                if u<0.14{let t=1-u/0.14;pitch = -0.26*gait*(1-run*0.5)*t*t}
                else if u>0.5{pitch=0.72*gait*pow((u-0.5)/0.5,1.6);pivot=toeJoint}
                f.ankle=ankle(f.plant,f.yaw,pitch,pivot);f.pitch=pitch;f.toe=pitch>0 ? -pitch:0
                f.swingYaw=f.yaw;f.contact=1-0.75*Self.smooth(Self.mix(0.5,0.3,run),Self.mix(1,0.62,run),u)*max(gait,run);f.stance=sin(Double.pi*u)
            }
            feet[i]=f
        }
        let l=feet[0],r=feet[1],sum=l.contact+r.contact
        spread=(l.ankle.x-r.ankle.x)*sn+(l.ankle.z-r.ankle.z)*cs
        let lateralL=(l.ankle.x-p.x)*cs-(l.ankle.z-p.z)*sn,lateralR=(r.ankle.x-p.x)*cs-(r.ankle.z-p.z)*sn
        let targetSway=sum>0.01 ? (l.contact*lateralL+r.contact*lateralR)/sum*0.42*gait*(1-run*0.6):0
        sway+=(targetSway-sway)*(1-exp(-d/0.12))
        pelvisYaw=Self.clamp(-0.13*spread*gait,-0.13,0.13);pelvisRoll=0.045*gait*(l.contact-r.contact)*(1-run*0.5);pelvisTilt=0.035+0.035*gait+0.085*run
        let q=pelvisQ(),groundAvg=sum>0.01 ? (l.contact*l.plant.y+r.contact*r.plant.y)/sum:(l.plant.y+r.plant.y)*0.5
        let bend=Self.mix(Self.mix(0.997,0.989,gait),0.965,run)
        var target=groundAvg+ankleH+(thigh+shin)*bend+0.04-run*(0.075*max(l.stance,r.stance)-0.015),hard=Double.infinity
        for f in feet{
            let off=hipOffset(f.side,q),dx=f.ankle.x-(p.x+cs*sway+off.x),dz=f.ankle.z-(p.z-sn*sway+off.z)
            let reach=(thigh+shin)*0.997
            let top=f.ankle.y+sqrt(max(0,reach*reach-dx*dx-dz*dz))-off.y
            if f.contact>0.97{hard=min(hard,top)}
            target=min(target,top+(1-f.contact)*Self.mix(0.35,1.5,run))
        }
        pelvis+=(target-pelvis)*(1-exp(-d/0.045));pelvis=min(pelvis,hard)
        return pose()
    }
    /// Law of cosines, with a projected knee pole and guarded singularities.
    static func leg(hip:V,target:V,front:V)->(knee:V,ankle:V){
        let delta=target-hip,dir=unit(delta,V(0,-1,0)),distance=clamp(simd_length(delta),0.001,0.84*0.9999)
        var pole=front-dir*simd_dot(front,dir)
        if simd_length_squared(pole)<1e-8{
            let axis=abs(dir.z)<0.9 ? V(0,0,1):V(1,0,0);pole=axis-dir*simd_dot(axis,dir)
        }
        pole=unit(pole,V(0,0,1))
        let c=clamp(distance/0.84,-1,1)
        return (hip+dir*(0.42*c)+pole*(0.42*sqrt(max(0,1-c*c))),hip+dir*distance)
    }
    private static func basis(_ up:V,_ front:V)->simd_quatd{
        let y=unit(up,V(0,1,0))
        var z=front-y*simd_dot(front,y)
        if simd_length_squared(z)<1e-8{let a=abs(y.z)<0.9 ? V(0,0,1):V(1,0,0);z=a-y*simd_dot(a,y)}
        z=unit(z,V(0,0,1))
        return simd_quatd(simd_double3x3(columns:(simd_cross(y,z),y,z)))
    }
    private func pose()->[SIMD4<Float>]{
        let j0=V(0,0.96,0),j1=V(0,1.12,-0.01),j2=V(0,1.52,-0.012),q=pelvisQ(),idle=1-gait
        var out=[SIMD4<Float>](repeating:.zero,count:30)
        func write(_ id:Int,_ rotation:simd_quatd,_ p:V,_ bind:V){
            let v=rotation.vector,t=p-root-rotation.act(bind)
            out[id*2]=SIMD4(Float(v.x),Float(v.y),Float(v.z),Float(v.w));out[id*2+1]=SIMD4(Float(t.x),Float(t.y),Float(t.z),1)
        }
        let body=V(root.x+cos(yaw)*sway,pelvis,root.z-sin(yaw)*sway)
        write(0,q,body,j0)
        let chestQ=q*Self.q(V(0,1,0),-1.75*pelvisYaw)*Self.q(V(1,0,0),0.015+0.03*gait+0.14*run+sin(time*1.7)*0.008*idle)*Self.q(V(0,0,1),-0.8*pelvisRoll)
        let chest=q.act(j1-j0)+body
        write(1,chestQ,chest,j1)
        let headQ=Self.q(V(0,1,0),yaw+sin(time*0.37+seed)*0.25*idle*idle)*Self.q(V(1,0,0),0.05-0.1*run)
        write(2,headQ,chestQ.act(j2-j1)+chest,j2)
        for i in 0..<2{
            let f=feet[i],side=f.side,arm=3+i*2,leg=7+i*4
            let shoulderBind=V(side*0.185,1.43,-0.015)
            let foreBind=shoulderBind+V(side*sin(0.14)*0.3,-cos(0.14)*0.3,0)
            let proceduralFlex=0.06-side*spread*0.42*gait*(1+run*0.6)+idle*0.02
            let motion=authoredGait?.arm(side:i,phase:phase,speed:simd_length(velocity))
            let motionWeight=motion == nil ? 0 : 0.55*gait*(1-run)
            let walkFlex=Self.mix(proceduralFlex,motion?.flex ?? proceduralFlex,motionWeight)
            let turnMotion=turn.index.flatMap{authoredTurns?.arm(index:$0,side:i,progress:turn.progress)}
            let turnWeight=turnMotion==nil ? 0:turn.weight
            let flex=Self.mix(walkFlex,turnMotion?.flex ?? walkFlex,turnWeight)
            let upper=chestQ*Self.q(V(0,0,1),side*(0.1+run*0.08-0.14))*Self.q(V(1,0,0),-flex)
            let shoulder=chestQ.act(shoulderBind-j1)+chest
            write(arm,upper,shoulder,shoulderBind)
            let proceduralElbow=0.2+0.55*max(0,flex)+0.1*gait+run*0.72
            let walkElbow=Self.mix(proceduralElbow,motion?.elbow ?? proceduralElbow,motionWeight)
            let elbow=Self.mix(walkElbow,turnMotion?.elbow ?? walkElbow,turnWeight)
            write(arm+1,upper*Self.q(V(1,0,0),-elbow),upper.act(foreBind-shoulderBind)+shoulder,foreBind)
            let hipBind=V(side*0.09,0.92,0),kneeBind=V(side*0.09,0.5,0),footBind=V(side*0.09,0.08,0),toeBind=V(side*0.09,0.02,0.135)
            let hip=body+hipOffset(side,q),fy=f.swing ? f.swingYaw:f.yaw
            let front=V(sin(fy),0,cos(fy)),pole=front+V(sin(yaw),0,cos(yaw))
            let solved=Self.leg(hip:hip,target:f.ankle,front:pole)
            let dn=Self.unit(solved.ankle-hip,V(0,-1,0))
            let kneePole=Self.unit(pole-dn*simd_dot(pole,dn),front)
            write(leg,Self.basis(hip-solved.knee,front+kneePole),hip,hipBind)
            write(leg+1,Self.basis(solved.knee-solved.ankle,front+kneePole),solved.knee,kneeBind)
            let footQ=Self.q(V(0,1,0),fy)*Self.q(V(1,0,0),f.pitch)
            write(leg+2,footQ,solved.ankle,footBind)
            write(leg+3,Self.q(V(0,1,0),fy)*Self.q(V(1,0,0),f.pitch+f.toe),solved.ankle+footQ.act(toeBind-footBind),toeBind)
        }
        return out
    }
}


/// Bounded, deterministic presentation LOD. Existing mesh and baked
/// animation are retained for everyone outside the active runtime IK set.
enum V13CrowdIKSelection {
    static let capacity=12
    static let enter=18.0,exit=24.0
    static func choose(_ candidates:[(id:UInt32,distance:Double)],previous:Set<UInt32>)->[UInt32]{
        let sorted=candidates.filter{$0.distance.isFinite && $0.distance>=0 &&
            $0.distance <= (previous.contains($0.id) ? exit:enter)}.sorted{
            let a=previous.contains($0.id),b=previous.contains($1.id)
            if a != b{return a}
            if $0.distance != $1.distance{return $0.distance<$1.distance}
            return $0.id<$1.id
        }
        var ids=[UInt32](),seen=Set<UInt32>()
        for c in sorted where seen.insert(c.id).inserted{
            ids.append(c.id)
            if ids.count==capacity{break}
        }
        return ids
    }
}
#endif
