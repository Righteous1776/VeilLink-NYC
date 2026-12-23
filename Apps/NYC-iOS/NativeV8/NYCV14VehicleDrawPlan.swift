import Foundation
#if canImport(Metal)
import Metal
#endif

/// Resolve authored node/primitive/material relationships before GPU admission.
/// Column-major matrices use glTF axes and preserve quantization scales.
enum V14VehicleDrawPlan {
    enum Fault: Error {case invalid(String)}
    struct Matrix: Equatable {
        let v:[Double]
        static let identity=Matrix(v:[1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,0,1])
        static func * (a:Self,b:Self)->Self{
            var c=Array(repeating:0.0,count:16)
            for col in 0..<4{for row in 0..<4{for k in 0..<4{c[col*4+row]+=a.v[k*4+row]*b.v[col*4+k]}}}
            return .init(v:c)
        }
        var origin:[Double]{Array(v[12..<15])}
        func transform(_ p:[Double])->[Double]{
            var result=[Double]()
            for r in 0..<3{
                let x=v[r]*p[0],y=v[4+r]*p[1],z=v[8+r]*p[2]
                result.append((x+y)+(z+v[12+r]))
            }
            return result
        }
        /// Invert an affine source transform, including nonuniform scale.
        /// Column-major convention matches the authored hierarchy.
        func affineInverse()throws->Self{
            try require(v.count==16 && v.allSatisfy{$0.isFinite},"affine matrix")
            try require(abs(v[3])<1e-9 && abs(v[7])<1e-9 && abs(v[11])<1e-9 && abs(v[15]-1)<1e-9,"affine bottom row")
            let a=v[0],b=v[4],c=v[8],d=v[1],e=v[5],f=v[9],g=v[2],h=v[6],i=v[10]
            let A=e*i-f*h,B=c*h-b*i,C=b*f-c*e
            let D=f*g-d*i,E=a*i-c*g,F=c*d-a*f
            let G=d*h-e*g,H=b*g-a*h,I=a*e-b*d
            let det=a*A+b*D+c*G
            try require(det.isFinite && abs(det)>1e-15,"singular affine parent")
            let q=1/det,tx=v[12],ty=v[13],tz=v[14]
            let x = -(A*tx+B*ty+C*tz)*q
            let y = -(D*tx+E*ty+F*tz)*q
            let z = -(G*tx+H*ty+I*tz)*q
            let inverse=Self(v:[A*q,D*q,G*q,0,B*q,E*q,H*q,0,C*q,F*q,I*q,0,x,y,z,1])
            try require(inverse.v.allSatisfy{$0.isFinite},"affine inverse extent")
            return inverse
        }
        static func local(_ n:V14IndexedVehicle.Index.Node)throws->Self{
            if let m=n.matrix{
                try require(n.translation==nil && n.rotation==nil && n.scale==nil && m.count==16,"matrix/TRS conflict")
                return .init(v:m)
            }
            let t=n.translation ?? [0,0,0],s=n.scale ?? [1,1,1],q=n.rotation ?? [0,0,0,1]
            try require(t.count==3 && s.count==3 && q.count==4 && s.allSatisfy{abs($0)>1e-9},"TRS extent")
            let length=sqrt(q.reduce(0){$0+$1*$1})
            try require(length.isFinite && length>0.99 && length<1.01,"quaternion")
            let x=q[0]/length,y=q[1]/length,z=q[2]/length,w=q[3]/length
            let xx=x*x,yy=y*y,zz=z*z,xy=x*y,xz=x*z,yz=y*z
            let wx=w*x,wy=w*y,wz=w*z
            let a:[Double]=[(1-2*(yy+zz))*s[0],2*(xy+wz)*s[0],2*(xz-wy)*s[0],0]
            let b:[Double]=[2*(xy-wz)*s[1],(1-2*(xx+zz))*s[1],2*(yz+wx)*s[1],0]
            let c:[Double]=[2*(xz+wy)*s[2],2*(yz-wx)*s[2],(1-2*(xx+yy))*s[2],0]
            return .init(v:a+b+c+[t[0],t[1],t[2],1])
        }
    }
    struct Binding:Hashable{
        let hash:String
        let sRGB:Bool
        let texCoord:Int
    }
    // glTF KHR_texture_transform is per material texture slot, not per
    // image. Residency remains keyed by image and color-space view.
    struct UVMapping:Equatable{
        let texCoord:Int
        let row0,row1:SIMD4<Float>
        static let identity=Self(texCoord:0,row0:SIMD4(1,0,0,0),row1:SIMD4(0,1,0,0))
        static func decode(_ info:[String:Any])throws->Self{
            func coordinate(_ value:Any?,fallback:Int)throws->Int{
                guard let value else{return fallback}
                guard let index=value as? Int,(0...1).contains(index) else{throw Fault.invalid("unsupported texture coordinate")}
                return index
            }
            func pair(_ value:Any?,fallback:[Double])throws->[Double]{
                guard let value else{return fallback}
                guard let result=value as? [Double],result.count==2,
                      result.allSatisfy({$0.isFinite && abs($0)<=1024}) else{throw Fault.invalid("UV transform vector")}
                return result
            }
            let initial=try coordinate(info["texCoord"],fallback:0)
            var ext=[String:Any]()
            if let raw=info["extensions"]{
                guard let table=raw as? [String:Any],Set(table.keys).isSubset(of:["KHR_texture_transform"]) else{
                    throw Fault.invalid("unsupported texture extension")
                }
                if let transform=table["KHR_texture_transform"]{
                    guard let fields=transform as? [String:Any],
                          Set(fields.keys).isSubset(of:["offset","rotation","scale","texCoord"]) else{
                        throw Fault.invalid("UV transform fields")
                    }
                    ext=fields
                }
            }
            let coord=try coordinate(ext["texCoord"],fallback:initial)
            let offset=try pair(ext["offset"],fallback:[0,0])
            let scale=try pair(ext["scale"],fallback:[1,1])
            let angle:Double
            if let raw=ext["rotation"]{
                guard let value=raw as? Double,value.isFinite,abs(value)<=1024 else{
                    throw Fault.invalid("UV rotation")
                }
                angle=value
            }else{angle=0}
            let c=cos(angle),s=sin(angle)
            return .init(texCoord:coord,
                row0:SIMD4(Float(c*scale[0]),Float(-s*scale[1]),Float(offset[0]),Float(coord)),
                row1:SIMD4(Float(s*scale[0]),Float(c*scale[1]),Float(offset[1]),0))
        }
        func sample(_ uv0:SIMD2<Float>,_ uv1:SIMD2<Float>)->SIMD2<Float>{
            let p=texCoord==1 ? uv1:uv0
            return SIMD2(row0.x*p.x+row0.y*p.y+row0.z,row1.x*p.x+row1.y*p.y+row1.z)
        }
    }
    struct Material {
        let name:String
        let baseColor:[Double],emissive:[Double]
        let metallic,roughness,normalScale,occlusionStrength,clearcoat,clearcoatRoughness,transmission,ior,emissiveStrength,alphaCutoff:Double
        let doubleSided:Bool
        let alphaMode:String
        let textures:[String:Binding]
        var uvMappings:[String:UVMapping]=[:]
        var sheenColor:[Double]=[0,0,0]
        var sheenRoughness:Double=0
        var transparent:Bool{alphaMode=="BLEND" || transmission>0}
        var castsOpaqueShadow:Bool{V14VehicleDrawPlan.castsOpaqueShadow(alphaMode:alphaMode,transmission:transmission)}
    }
    struct Node {
        let name:String
        let parent:Int?
        let local,world:Matrix
    }
    struct Draw {
        let node:Int
        let primitive:V14IndexedVehicle.Index.Primitive
        let material:Int
        let transparent:Bool
    }
    struct Plan {
        let nodes:[Int:Node],materials:[Material],opaque:[Draw],transparent:[Draw]
        let bindings:Set<Binding>
        let geometryBytes,textureBytes:Int
        var residentBytes:Int{geometryBytes+textureBytes}
        func worldMatrices(overrides:[Int:Matrix])throws->[Int:Matrix]{
            // Source matrices were qualified once during immutable plan construction.
            if overrides.isEmpty{return nodes.mapValues(\.world)}
            // Overrides are local transforms; untouched parents and descendants
            // keep their source hierarchy, including mesh dequantization scale.
            var out=[Int:Matrix]()
            func resolve(_ i:Int)throws->Matrix{
                if let cached=out[i]{return cached}
                guard let n=nodes[i] else{throw Fault.invalid("node")}
                let local=overrides[i] ?? n.local
                try require(local.v.count==16 && local.v.allSatisfy{$0.isFinite},"override matrix")
                let parent:Matrix
                if let p=n.parent{parent=try resolve(p)}else{parent = .identity}
                let world=parent*local;out[i]=world;return world
            }
            try require(overrides.keys.allSatisfy{nodes[$0] != nil},"unknown override")
            for i in nodes.keys{_=try resolve(i)}
            return out
        }
    }
    /// Match the legacy sedan body's reduced-order suspension convention:
    /// pitch about local X (negative angle), then roll about Z, pivot 0.5m.
    /// Keep all wheel/steering/caliper roots on the independent axle path.
    static func sedanBodyOverrides(nodes:[Int:Node],pitch:Double,roll:Double,heave:Double,lod2:Bool=false)throws->[Int:Matrix]{
        try require([pitch,roll,heave].allSatisfy{$0.isFinite},"nonfinite suspension")
        let roots=nodes.filter{$0.value.name=="family-sedan" && $0.value.parent==nil}
        try require(roots.count==1,"sedan body root")
        let root=roots.first!.key
        try require(roots.first!.value.local == .identity,"sedan root frame")
        let axle:Set<String>=lod2 ? ["steer_FL","steer_FR","wheel_RL","wheel_RR"]:["steer_FL","steer_FR","wheel_RL","wheel_RR","caliper_RL","caliper_RR"]
        let children=nodes.filter{$0.value.parent==root}
        try require(Set(children.values.map{$0.name}).intersection(axle)==axle,"sedan axle roots")
        func translate(_ y:Double)->Matrix{.init(v:[1,0,0,0,0,1,0,0,0,0,1,0,0,y,0,1])}
        let cp=cos(pitch),sp=sin(pitch),cr=cos(roll),sr=sin(roll)
        let rx=Matrix(v:[1,0,0,0,0,cp,-sp,0,0,sp,cp,0,0,0,0,1])
        let rz=Matrix(v:[cr,sr,0,0,-sr,cr,0,0,0,0,1,0,0,0,0,1])
        let body=translate(0.5+heave)*rz*rx*translate(-0.5)
        var out=[Int:Matrix]()
        for (id,node) in children where !axle.contains(node.name){out[id]=body*node.local}
        try require(!out.isEmpty,"sedan body nodes")
        return out
    }
    /// Wheel animation for non-sedan authored road models. Use the source
    /// wheel positions in the model frame, not the legacy sedan's pivots.
    /// Steering is applied about model up at each front hub, then converted
    /// back into the original parent-local frame. The authored rolling axis
    /// and mesh descendants are retained without adding synthetic geometry.
    struct RoadWheelRig {
        struct Wheel {
            let id:Int
            let name:String
            let local,world,parentInverse:Matrix
            let front:Bool
            let lateralOffset:Double
        }
        let wheels:[Wheel]
        let wheelbase:Double
        init(nodes:[Int:Node])throws{
            let names=["wheel_FL","wheel_FR","wheel_RL","wheel_RR"]
            var pairs=[(Int,Node)]()
            for name in names{
                let matches=nodes.filter{$0.value.name==name}
                try require(matches.count==1,"road wheel identity "+name)
                pairs.append((matches.first!.key,matches.first!.value))
            }
            let ids=Set(pairs.map{$0.0})
            // No wheel can be an ancestor of a second wheel; otherwise
            // two independent overrides would apply the steering twice.
            for (_,node) in pairs{
                var parent=node.parent,seen=Set<Int>()
                while let p=parent{
                    try require(seen.insert(p).inserted && !ids.contains(p),"road wheel ancestry")
                    guard let ancestor=nodes[p] else{throw Fault.invalid("road wheel parent")}
                    parent=ancestor.parent
                }
            }
            try require(pairs.allSatisfy{$0.1.world.v.count==16 && $0.1.world.v.allSatisfy{$0.isFinite}},"road wheel source")
            let fl=pairs[0].1.world.origin,fr=pairs[1].1.world.origin
            let rl=pairs[2].1.world.origin,rr=pairs[3].1.world.origin
            let center=(fl[0]+fr[0])*0.5
            let base=(fl[2]+fr[2]-rl[2]-rr[2])*0.5
            try require(base.isFinite && base>0.1 && abs(fl[0]-fr[0])>0.1 &&
                        abs(rl[0]-rr[0])>0.1 && abs(fl[2]-fr[2])<0.15 &&
                        abs(rl[2]-rr[2])<0.15,"road wheel axle geometry")
            wheelbase=base
            wheels=try pairs.enumerated().map{index,pair in
                let (id,node)=pair
                let parent:Matrix
                if let p=node.parent{
                    guard let value=nodes[p] else{throw Fault.invalid("road wheel missing parent")}
                    parent=value.world
                }else{parent = .identity}
                let inverse=try parent.affineInverse()
                return .init(id:id,name:node.name,local:node.local,world:node.world,
                             parentInverse:inverse,front:index<2,lateralOffset:node.world.origin[0]-center)
            }
        }
        func overrides(steering:Double,wheel:Double)throws->[Int:Matrix]{
            try require(steering.isFinite && abs(steering)<=0.650001 && wheel.isFinite,"road animation input")
            var result=[Int:Matrix]()
            for item in wheels{
                let phase=item.name.hasSuffix("L") ? wheel:-wheel
                let c=cos(phase),s=sin(phase)
                let spin=Matrix(v:[1,0,0,0,0,c,s,0,0,-s,c,0,0,0,0,1])
                if !item.front || steering==0{
                    result[item.id]=item.local*spin
                    continue
                }
                // Use the measured front-axle offset for visual inside/
                // outside wheel angles, with the same sign as sedan art.
                let a = -steering
                let angle=atan2(wheelbase*sin(a),wheelbase*cos(a)-item.lateralOffset*sin(a))
                let cy=cos(angle),sy=sin(angle)
                let yaw=Matrix(v:[cy,0,-sy,0,0,1,0,0,sy,0,cy,0,0,0,0,1])
                let pivot=item.world.origin
                func translate(_ sign:Double)->Matrix{
                    .init(v:[1,0,0,0,0,1,0,0,0,0,1,0,sign*pivot[0],sign*pivot[1],sign*pivot[2],1])
                }
                let local=item.parentInverse*translate(1)*yaw*translate(-1)*item.world*spin
                try require(local.v.allSatisfy{$0.isFinite},"road animation output")
                result[item.id]=local
            }
            return result
        }
    }
    /// The authored steering wheel disk lies in local XZ; rotate about local Y
    /// before the original column tilt. Apply after body movement.
    static func sedanSteeringWheel(_ local:Matrix,steering:Double)throws->Matrix{
        try require(steering.isFinite,"nonfinite steering wheel")
        let angle=max(-1.5*Double.pi,min(1.5*Double.pi,-steering*12))
        let c=cos(angle),s=sin(angle)
        return local*Matrix(v:[c,0,-s,0,0,1,0,0,s,0,c,0,0,0,0,1])
    }
    /// Local authored pivots, never rotate an entire quantized mesh around world origin.
    enum MobilityAsset:String,CaseIterable{
        case bicycle="city-bicycle",motorcycle="sport-motorcycle",helicopter="light-helicopter"
    }
    static func mobilityOverrides(asset:MobilityAsset,nodes:[Int:Node],wheel:Double=0,crank:Double=0,rotor:Double=0)throws->[Int:Matrix]{
        try require([wheel,crank,rotor].allSatisfy{$0.isFinite},"nonfinite mobility animation")
        func axis(_ a:Double,_ y:Bool=false)->Matrix{
            let b=a.truncatingRemainder(dividingBy:2*Double.pi),c=cos(b),s=sin(b)
            return y ? .init(v:[c,0,-s,0,0,1,0,0,s,0,c,0,0,0,0,1]):.init(v:[1,0,0,0,0,c,s,0,0,-s,c,0,0,0,0,1])
        }
        let root=nodes.filter{$0.value.name==asset.rawValue && $0.value.parent==nil}
        try require(root.count==1,"mobility root")
        var out=[Int:Matrix]()
        func bind(_ name:String,_ transform:Matrix,parent:String?=nil)throws{
            let hits=nodes.filter{$0.value.name==name}
            guard hits.count==1,let (id,node)=hits.first else{throw Fault.invalid("missing or duplicate joint "+name)}
            if let parent{try require(node.parent.flatMap{nodes[$0]?.name}==parent,"mobility parent "+name)}
            out[id]=node.local*transform
        }
        switch asset{
        case .bicycle:
            try bind("wheel_F",axis(wheel),parent:"handlebar")
            try bind("wheel_R",axis(wheel),parent:asset.rawValue)
            try bind("cranks",axis(crank),parent:asset.rawValue)
            try bind("pedal_L",axis(-crank),parent:"cranks")
            try bind("pedal_R",axis(-crank),parent:"cranks")
        case .motorcycle:
            try bind("wheel_F",axis(wheel),parent:"fork")
            try bind("wheel_R",axis(wheel),parent:asset.rawValue)
        case .helicopter:
            try bind("main_rotor",axis(rotor,true),parent:asset.rawValue)
            try bind("tail_rotor",axis(rotor.truncatingRemainder(dividingBy:2*Double.pi)*4),parent:asset.rawValue)
        }
        return out
    }
    /// Explicit LOD experiment only. Use camera distance relative to the
    /// mode's normal chase distance, with separate enter/exit thresholds.
    /// Near/cockpit retains LOD1; pressure 1 selects LOD2 outside cockpit.
    struct TrafficInstance{
        let id:UInt32,pose:SIMD4<Float>,phase:Float,brake:Float,paint:Int
        var surfaceAngles:SIMD2<Float> = .zero
    }
    static func trafficBrake(previousSpeed:Float?,speed:Float,elapsed:Double,previousBrake:Float)->Float{
        guard speed.isFinite,elapsed.isFinite else{return 0}
        if previousSpeed != nil && elapsed>=0 && elapsed<0.15{return previousBrake}
        let deceleration=previousSpeed.flatMap{$0.isFinite && elapsed>=0 ? (abs(speed)-abs($0))/Float(max(0.15,elapsed)):nil} ?? 0
        return abs(speed)<0.3 || deceleration < -0.8 ? 1:0
    }
    // The simplified sedan has no authored emissive front lamp. Never
    // classify its non-emissive housing as a functioning light.
    static func fittedSedanHeadlamp(source:String,node:String,material:String)->Bool{
        source=="family-sedan/lod2.glb" && node=="body" && material=="lamp_housing"
    }
    static func trafficLampKind(_ material:String)->Float{
        switch material{
        case "light_front":return 1
        case "light_rear":return 2
        case "sign_glow":return 3
        default:return 0
        }
    }
    static func trafficWheelPhase(previous:Float,speed:Float,elapsed:Double,radius:Float)->Float{
        guard previous.isFinite,speed.isFinite,elapsed.isFinite,radius.isFinite,radius>0 else{return 0}
        return (previous+abs(speed)*Float(max(0,min(0.25,elapsed)))/radius).truncatingRemainder(dividingBy:2 * .pi)
    }
    /// Root-space pivot inherited by all authored wheel descendants.
    static func trafficWheelPivot(node:Int,nodes:[Int:Node])->SIMD4<Float>{
        var current:Int?=node
        while let id=current,let n=nodes[id]{
            if ["wheel_FL","wheel_FR","wheel_RL","wheel_RR"].contains(n.name){
                let p=n.world.origin
                return SIMD4(Float(p[0]),Float(p[1]),Float(p[2]),1)
            }
            current=n.parent
        }
        return .zero
    }
    // Observer-relative road receivers share a fixed, bounded array.
    // x/z = vehicle centre, z component = heading, w = front axle-to-bumper extent.
    static let roadLightLimit=6
    static func roadLights(_ candidates:[(pose:SIMD4<Float>,front:Float)],enabled:Bool)->[SIMD4<Float>]{
        guard enabled else{return Array(repeating:.zero,count:roadLightLimit)}
        let eligible=candidates.filter{$0.pose.x.isFinite && $0.pose.z.isFinite && $0.pose.w.isFinite && $0.front.isFinite && $0.front>0}
        let ordered=eligible.sorted{a,b in
            let da=a.pose.x*a.pose.x+a.pose.z*a.pose.z,db=b.pose.x*b.pose.x+b.pose.z*b.pose.z
            if da != db{return da<db}
            if a.pose.x != b.pose.x{return a.pose.x<b.pose.x}
            return a.pose.z<b.pose.z
        }
        let selected=ordered.prefix(roadLightLimit).map{SIMD4($0.pose.x,$0.pose.z,$0.pose.w,$0.front)}
        return selected+Array(repeating:.zero,count:roadLightLimit-selected.count)
    }
    static let trafficBatchLimit=16
    static func selectTraffic(_ candidates:[(id:UInt32,distance:Double)],limit:Int)->Set<UInt32>{
        let sorted=candidates.filter{$0.distance.isFinite && $0.distance>=0}.sorted{a,b in a.distance==b.distance ? a.id<b.id:a.distance<b.distance}
        var selected=Set<UInt32>()
        for item in sorted{if selected.count>=max(0,min(trafficBatchLimit,limit)){break};selected.insert(item.id)}
        return selected
    }
    static func selectLOD(distance:Float,chase:Float,previous:Int,pressure:UInt32,firstPerson:Bool)->Int{
        guard distance.isFinite,chase.isFinite,chase>0 else{return 1}
        if firstPerson || distance<0{return 1}
        if pressure>=1{return 2}
        let ratio=max(0,distance)/chase
        return previous==2 ? (ratio<0.65 ? 1:2):(ratio>=0.92 ? 2:1)
    }
    /// Authored sedan lamp emitters only. Inputs use the existing actor brake
    /// indication and V9 environment night factor; no synthetic turn signal.
    /// Coefficients are provisional HDR calibration, not measured photometry.
    static func sedanLampEmission(node:String,material:String,night:Float,brake:Float)->Float{
        let n=night.isFinite ? max(0,min(1,(night-0.35)/0.8)):0
        let darkness=n*n*(3-2*n)
        let b=brake.isFinite ? max(0,min(1,brake)):0
        switch (node,material){
        case ("headlamp_internals","light_front"):return 0.035+0.165*darkness
        case ("headlamp_internals","projector"):return 0.02+0.38*darkness
        case ("taillamp_internals","light_rear"):return 0.025+0.075*darkness+0.30*b
        case ("headlamp_internals","lamp_amber"),("repeater_L","lamp_amber"),("repeater_R","lamp_amber"):return 0
        default:return 1
        }
    }
    static func castsOpaqueShadow(alphaMode:String,transmission:Double)->Bool{alphaMode == "OPAQUE" && transmission == 0}
    static func require(_ valid:Bool,_ message:String)throws{if !valid{throw Fault.invalid(message)}}
    private static func number(_ value:Any?,_ fallback:Double,_ range:ClosedRange<Double>)throws->Double{
        guard value != nil else{return fallback}
        guard let n=value as? Double,n.isFinite,range.contains(n) else{throw Fault.invalid("material scalar")}
        return n
    }
    private static func vector(_ value:Any?,_ fallback:[Double])throws->[Double]{
        guard value != nil else{return fallback}
        guard let a=value as? [Double],a.count==fallback.count,a.allSatisfy({$0.isFinite && (0...1).contains($0)}) else{throw Fault.invalid("material vector")}
        return a
    }
    static func build(candidate:V14IndexedVehicle.Candidate,textures:V14GPUTexture.Manifest,budget:Int)throws->Plan{
        try V14GPUTexture.validate(textures)
        let j=candidate.index
        guard let raw=try JSONSerialization.jsonObject(with:candidate.indexData) as? [String:Any],
              let sourceMaterials=raw["materials"] as? [[String:Any]],
              let tex=raw["textures"] as? [[String:Any]],
              let images=raw["images"] as? [[String:Any]],
              let samplers=raw["samplers"] as? [[String:Any]] else{throw Fault.invalid("material tables")}
        let catalogue=Dictionary(uniqueKeysWithValues:textures.textures.map{($0.sourceSHA256,$0)})
        let supported=Set(["KHR_materials_clearcoat","KHR_materials_transmission","KHR_materials_ior","KHR_materials_emissive_strength","KHR_materials_sheen"])
        func binding(_ value:Any?,_ color:Bool)throws->(Binding,UVMapping)?{
            guard value != nil else{return nil}
            guard let v=value as? [String:Any],let ti=v["index"] as? Int,tex.indices.contains(ti) else{throw Fault.invalid("texture index")}
            let mapping=try UVMapping.decode(v)
            let tx=tex[ti]
            if let si=tx["sampler"] as? Int{
                try require(samplers.indices.contains(si),"sampler index")
                let s=samplers[si]
                try require((s["magFilter"] as? Int ?? 9729)==9729 && (s["minFilter"] as? Int ?? 9987)==9987 && (s["wrapS"] as? Int ?? 10497)==10497 && (s["wrapT"] as? Int ?? 10497)==10497,"sampler policy")
            }
            let ext=(tx["extensions"] as? [String:Any])?["KHR_texture_basisu"] as? [String:Any]
            guard let ii=(ext?["source"] ?? tx["source"]) as? Int,images.indices.contains(ii),
                  let hash=images[ii]["sha256"] as? String,catalogue[hash] != nil else{throw Fault.invalid("texture source")}
            return (.init(hash:hash,sRGB:color,texCoord:mapping.texCoord),mapping)
        }
        var materials=[Material]()
        for m in sourceMaterials{
            let p=m["pbrMetallicRoughness"] as? [String:Any] ?? [:]
            let ext=m["extensions"] as? [String:Any] ?? [:]
            try require(Set(ext.keys).isSubset(of:supported),"unsupported material extension")
            let sheen=ext["KHR_materials_sheen"] as? [String:Any] ?? [:]
            if let value=ext["KHR_materials_sheen"]{
                try require(value is [String:Any],"invalid sheen extension")
            }
            try require(Set(sheen.keys).isSubset(of:["sheenColorFactor","sheenRoughnessFactor"]),"unsupported sheen texture or field")
            let sheenColor=try vector(sheen["sheenColorFactor"],[0,0,0])
            let sheenRoughness=try number(sheen["sheenRoughnessFactor"],0,0...1)
            let coat=ext["KHR_materials_clearcoat"] as? [String:Any] ?? [:]
            let transmission=ext["KHR_materials_transmission"] as? [String:Any] ?? [:]
            let ior=ext["KHR_materials_ior"] as? [String:Any] ?? [:]
            let emission=ext["KHR_materials_emissive_strength"] as? [String:Any] ?? [:]
            let normal=m["normalTexture"] as? [String:Any] ?? [:],ao=m["occlusionTexture"] as? [String:Any] ?? [:]
            try require(coat["clearcoatTexture"]==nil && coat["clearcoatRoughnessTexture"]==nil && coat["clearcoatNormalTexture"]==nil && transmission["transmissionTexture"]==nil,"unsupported extension texture")
            var bindings=[String:Binding](),mappings=[String:UVMapping]()
            for (key,value,color) in [("baseColor",p["baseColorTexture"],true),("metallicRoughness",p["metallicRoughnessTexture"],false),("normal",m["normalTexture"],false),("occlusion",m["occlusionTexture"],false),("emissive",m["emissiveTexture"],true)]{
                if let (texture,mapping)=try binding(value,color){bindings[key]=texture;mappings[key]=mapping}
            }
            let alpha=m["alphaMode"] as? String ?? "OPAQUE"
            try require(["OPAQUE","MASK","BLEND"].contains(alpha),"alpha mode")
            materials.append(try .init(name:m["name"] as? String ?? "",baseColor:vector(p["baseColorFactor"],[1,1,1,1]),emissive:vector(m["emissiveFactor"],[0,0,0]),metallic:number(p["metallicFactor"],1,0...1),roughness:number(p["roughnessFactor"],1,0...1),normalScale:number(normal["scale"],1,0...16),occlusionStrength:number(ao["strength"],1,0...1),clearcoat:number(coat["clearcoatFactor"],0,0...1),clearcoatRoughness:number(coat["clearcoatRoughnessFactor"],0,0...1),transmission:number(transmission["transmissionFactor"],0,0...1),ior:number(ior["ior"],1.5,1...4),emissiveStrength:number(emission["emissiveStrength"],1,0...10000),alphaCutoff:number(m["alphaCutoff"],0.5,0...1),doubleSided:m["doubleSided"] as? Bool ?? false,alphaMode:alpha,textures:bindings,uvMappings:mappings,sheenColor:sheenColor,sheenRoughness:sheenRoughness))
        }
        let defaultIndex=materials.count
        materials.append(.init(name:"default",baseColor:[1,1,1,1],emissive:[0,0,0],metallic:1,roughness:1,normalScale:1,occlusionStrength:1,clearcoat:0,clearcoatRoughness:0,transmission:0,ior:1.5,emissiveStrength:1,alphaCutoff:0.5,doubleSided:false,alphaMode:"OPAQUE",textures:[:]))
        var nodes=[Int:Node](),opaque=[Draw](),transparent=[Draw](),used=Set<Binding>()
        func visit(_ i:Int,_ parent:Int?,_ world:Matrix)throws{
            let n=j.nodes[i],local=try Matrix.local(n),w=world*local
            try require(w.v.allSatisfy{$0.isFinite && abs($0)<1e8},"world transform")
            nodes[i] = .init(name:n.name ?? "",parent:parent,local:local,world:w)
            if let mi=n.mesh{
                for primitive in j.meshes[mi].primitives{
                    let material=primitive.material ?? defaultIndex,m=materials[material]
                    for mapping in m.uvMappings.values{
                        guard let uv=primitive.attributes["TEXCOORD_\(mapping.texCoord)"],j.streams[uv].components==2 else{throw Fault.invalid("textured primitive UV\(mapping.texCoord)")}
                    }
                    guard let normal=primitive.attributes["NORMAL"],j.streams[normal].components==3 else{throw Fault.invalid("primitive normal")}
                    used.formUnion(m.textures.values)
                    let draw=Draw(node:i,primitive:primitive,material:material,transparent:m.transparent)
                    if m.transparent{transparent.append(draw)}else{opaque.append(draw)}
                }
            }
            for child in n.children ?? []{try visit(child,i,w)}
        }
        for i in j.sceneRoots{try visit(i,nil,.identity)}
        let draws=opaque+transparent
        try require(draws.reduce(0){$0+$1.primitive.triangles}==j.triangles,"draw triangle parity")
        // Same image with different color-space views is charged independently.
        let residency=Set(used.map{Binding(hash:$0.hash,sRGB:$0.sRGB,texCoord:0)})
        let textureBytes=residency.reduce(0){$0+(catalogue[$1.hash]?.bytes ?? 0)}
        try require(budget>0 && candidate.geometry.count+textureBytes<=budget,"resident byte budget")
        return .init(nodes:nodes,materials:materials,opaque:opaque,transparent:transparent,bindings:residency,geometryBytes:candidate.geometry.count,textureBytes:textureBytes)
    }
    #if canImport(Metal)
    /// Candidate buffer binding; renderer supplies pipeline, matrices and material
    /// uniforms. No production caller until SDK/visual admission.
    static func makeGeometry(_ candidate:V14IndexedVehicle.Candidate,device:MTLDevice,budget:Int)throws->MTLBuffer{
        try require(candidate.geometry.count<=budget,"geometry admission")
        guard let buffer=candidate.geometry.withUnsafeBytes({raw in
            raw.baseAddress.flatMap{device.makeBuffer(bytes:$0,length:raw.count,options:.storageModeShared)}
        }) else{throw Fault.invalid("GPU geometry unavailable")}
        buffer.label="V14 "+candidate.index.source
        return buffer
    }
    static func encodeGeometry(_ draw:Draw,index:V14IndexedVehicle.Index,buffer:MTLBuffer,encoder:MTLRenderCommandEncoder,instanceCount:Int=1){
        let p=draw.primitive
        for (semantic,slot) in [("POSITION",0),("NORMAL",1),("TEXCOORD_0",2)]{
            if let id=p.attributes[semantic]{encoder.setVertexBuffer(buffer,offset:index.streams[id].offset,index:slot)}
            else{encoder.setVertexBuffer(nil,offset:0,index:slot)}
        }
        if let ix=p.index{
            encoder.drawIndexedPrimitives(type:.triangle,indexCount:p.indexCount,indexType:.uint32,indexBuffer:buffer,indexBufferOffset:index.streams[ix].offset,instanceCount:instanceCount)
        }else{encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:p.vertexCount,instanceCount:instanceCount)}
    }
    #endif
}
