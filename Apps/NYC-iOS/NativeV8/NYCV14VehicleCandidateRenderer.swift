import Foundation
#if canImport(Metal) && canImport(CryptoKit)
import Metal
import simd

/// Standalone candidate renderer. The caller must supply observer-relative
/// pose, existing scene environment bytes and a validated residency budget.
/// Never replaces the legacy renderer until all asset and visual gates pass.
final class V14VehicleCandidateRenderer {
    private struct Uniform {
        var model,normalMatrix:simd_float4x4
        var cameraParams,mode,baseColor,emissive,brdf,coat,glass,flags:SIMD4<Float>
        var sheen:SIMD4<Float>
        var uvBase0,uvBase1,uvMR0,uvMR1,uvNormal0,uvNormal1,uvAO0,uvAO1,uvEmissive0,uvEmissive1:SIMD4<Float>
    }
    private let solid,blend,shadowPipeline,instancedSolid,instancedShadow:MTLRenderPipelineState
    private let writeDepth,readDepth:MTLDepthStencilState
    private let geometry:MTLBuffer
    private let dummyUV:MTLBuffer
    private let dummyTexture:MTLTexture
    private let textures:[V14VehicleDrawPlan.Binding:MTLTexture]
    private let candidate:V14IndexedVehicle.Candidate
    private let plan:V14VehicleDrawPlan.Plan
    private let rootFit:V14VehicleDrawPlan.Matrix
    var hasTransparentDraws:Bool{!plan.transparent.isEmpty}
    var residentBytes:Int{plan.residentBytes+12}
    var cpuBytes:Int{candidate.geometry.count+candidate.indexData.count}
    var trackedResources:[V12ResourceAuthority.TrackedGPUResource]{
        var result:[V12ResourceAuthority.TrackedGPUResource]=[
            .init(object:geometry as AnyObject,bytes:geometry.length),
            .init(object:dummyUV as AnyObject,bytes:dummyUV.length),
            .init(object:dummyTexture as AnyObject,bytes:4)]
        for (binding,texture) in textures{
            // Exact native block extent, not the padded device allocation.
            let bytes=(texture.width+3)/4*((texture.height+3)/4)*16
            var total=0
            for level in 0..<texture.mipmapLevelCount{
                total+=((max(1,texture.width>>level)+3)/4)*((max(1,texture.height>>level)+3)/4)*16
            }
            result.append(.init(object:texture as AnyObject,bytes:max(bytes,total)))
            _=binding
        }
        return result
    }
    func mobilityOverrides(asset:V14VehicleDrawPlan.MobilityAsset,wheel:Double,crank:Double,rotor:Double)throws->[Int:V14VehicleDrawPlan.Matrix]{
        try V14VehicleDrawPlan.mobilityOverrides(asset:asset,nodes:plan.nodes,wheel:wheel,crank:crank,rotor:rotor)
    }
    // The rig is resolved once from admitted source geometry, not per frame.
    private var roadWheelRig:V14VehicleDrawPlan.RoadWheelRig?
    // Qualify once during resource admission, before exposing a family to
    // the simulation. This keeps hierarchy traversal off the render path.
    func prepareRoadWheelRig()throws{
        let rig=try V14VehicleDrawPlan.RoadWheelRig(nodes:plan.nodes)
        for angle in [-0.4,0.0,0.4]{
            let animated=try rig.overrides(steering:angle,wheel:0.7)
            let worlds=try plan.worldMatrices(overrides:animated)
            for wheel in rig.wheels{
                guard let world=worlds[wheel.id],
                      zip(world.origin,wheel.world.origin).allSatisfy({abs($0.0-$0.1)<1e-6}) else{
                    throw V14VehicleDrawPlan.Fault.invalid("road hub pivot drift")
                }
            }
        }
        roadWheelRig=rig
    }
    func roadWheelOverrides(steering:Double,wheel:Double)throws->[Int:V14VehicleDrawPlan.Matrix]{
        guard let roadWheelRig else{throw V14VehicleDrawPlan.Fault.invalid("road wheel rig not admitted")}
        return try roadWheelRig.overrides(steering:steering,wheel:wheel)
    }
    func sedanOverrides(steering:Float,wheel:Float,pitch:Double,roll:Double,heave:Double)throws->[Int:V14VehicleDrawPlan.Matrix]{
        guard steering.isFinite && wheel.isFinite else{throw V14VehicleDrawPlan.Fault.invalid("nonfinite drive state")}
        typealias M=V14VehicleDrawPlan.Matrix
        func rotateX(_ a:Double)->M{let c=cos(a),s=sin(a);return .init(v:[1,0,0,0,0,c,s,0,0,-s,c,0,0,0,0,1])}
        func rotateY(_ a:Double)->M{let c=cos(a),s=sin(a);return .init(v:[c,0,-s,0,0,1,0,0,s,0,c,0,0,0,0,1])}
        var result=[Int:M]()
        for (id,node) in plan.nodes{
            switch node.name{
            case "steer_FL","steer_FR":
                let x=node.name=="steer_FL" ? 0.795 : -0.795
                let a = -Double(steering)
                let angle=atan2(2.83*sin(a),2.83*cos(a)-x*sin(a))
                result[id]=node.local*rotateY(angle)
            case "wheel_FL","wheel_RL":result[id]=node.local*rotateX(Double(wheel))
            case "wheel_FR","wheel_RR":result[id]=node.local*rotateX(-Double(wheel))
            default:break
            }
        }
        guard result.count==6 else{throw V14VehicleDrawPlan.Fault.invalid("sedan joint bindings")}
        let body=try V14VehicleDrawPlan.sedanBodyOverrides(nodes:plan.nodes,pitch:pitch,roll:roll,heave:heave,lod2:candidate.index.source=="family-sedan/lod2.glb")
        for (id,transform) in body{guard result[id]==nil else{throw V14VehicleDrawPlan.Fault.invalid("overlapping suspension joint")};result[id]=transform}
        let steeringWheels=plan.nodes.filter{$0.value.name=="steering_wheel"}
        guard steeringWheels.count==1,let id=steeringWheels.first?.key,let local=result[id] else{throw V14VehicleDrawPlan.Fault.invalid("sedan steering wheel")}
        result[id]=try V14VehicleDrawPlan.sedanSteeringWheel(local,steering:Double(steering))
        return result
    }
    init(device:MTLDevice,library:MTLLibrary,color:MTLPixelFormat,depth:MTLPixelFormat,
         candidate:V14IndexedVehicle.Candidate,textureRoot:URL,textureManifest:V14GPUTexture.Manifest,budget:Int,rootFit:V14VehicleDrawPlan.Matrix = .identity)throws{
        let plan=try V14VehicleDrawPlan.build(candidate:candidate,textures:textureManifest,budget:budget)
        self.plan=plan;self.candidate=candidate;self.rootFit=rootFit
        guard let vs=library.makeFunction(name:"nycV14VehicleVertex"),let fs=library.makeFunction(name:"nycV14VehicleFragment") else{throw V14VehicleDrawPlan.Fault.invalid("candidate shader")}
        let desc=MTLRenderPipelineDescriptor()
        desc.vertexFunction=vs;desc.fragmentFunction=fs
        desc.colorAttachments[0].pixelFormat=color;desc.depthAttachmentPixelFormat=depth
        solid=try device.makeRenderPipelineState(descriptor:desc)
        guard let iv=library.makeFunction(name:"nycV14TrafficVertex") else{throw V14VehicleDrawPlan.Fault.invalid("traffic vertex shader")}
        desc.vertexFunction=iv;instancedSolid=try device.makeRenderPipelineState(descriptor:desc);desc.vertexFunction=vs
        guard let shadowVS=library.makeFunction(name:"nycV14VehicleShadowVertex") else{throw V14VehicleDrawPlan.Fault.invalid("candidate shadow shader")}
        let sd=MTLRenderPipelineDescriptor();sd.vertexFunction=shadowVS;sd.depthAttachmentPixelFormat = .depth32Float
        shadowPipeline=try device.makeRenderPipelineState(descriptor:sd)
        guard let sv=library.makeFunction(name:"nycV14TrafficShadowVertex") else{throw V14VehicleDrawPlan.Fault.invalid("traffic shadow shader")}
        sd.vertexFunction=sv;instancedShadow=try device.makeRenderPipelineState(descriptor:sd)
        let a=desc.colorAttachments[0]!
        a.isBlendingEnabled=true;a.sourceRGBBlendFactor = .sourceAlpha;a.destinationRGBBlendFactor = .oneMinusSourceAlpha
        a.sourceAlphaBlendFactor = .one;a.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        blend=try device.makeRenderPipelineState(descriptor:desc)
        let d=MTLDepthStencilDescriptor()
        d.depthCompareFunction = .lessEqual;d.isDepthWriteEnabled=true
        guard let wd=device.makeDepthStencilState(descriptor:d) else{throw V14VehicleDrawPlan.Fault.invalid("depth")}
        writeDepth=wd;d.isDepthWriteEnabled=false
        guard let rd=device.makeDepthStencilState(descriptor:d) else{throw V14VehicleDrawPlan.Fault.invalid("glass depth")}
        readDepth=rd
        geometry=try V14VehicleDrawPlan.makeGeometry(candidate,device:device,budget:plan.geometryBytes)
        guard let dummy=device.makeBuffer(length:8,options:.storageModeShared) else{throw V14VehicleDrawPlan.Fault.invalid("UV fallback")}
        dummy.contents().initializeMemory(as:UInt8.self,repeating:0,count:8);dummyUV=dummy
        let fallback=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rgba8Unorm,width:1,height:1,mipmapped:false)
        fallback.storageMode = .shared;fallback.usage = .shaderRead
        guard let white=device.makeTexture(descriptor:fallback) else{throw V14VehicleDrawPlan.Fault.invalid("fallback texture")}
        var pixel:UInt32=0xffffffff
        withUnsafeBytes(of:&pixel){if let base=$0.baseAddress{white.replace(region:MTLRegionMake2D(0,0,1,1),mipmapLevel:0,withBytes:base,bytesPerRow:4)}}
        dummyTexture=white
        let catalogue=Dictionary(uniqueKeysWithValues:textureManifest.textures.map{($0.sourceSHA256,$0)})
        var loaded=[V14VehicleDrawPlan.Binding:MTLTexture]()
        for binding in plan.bindings{
            guard let entry=catalogue[binding.hash] else{throw V14VehicleDrawPlan.Fault.invalid("texture binding")}
            loaded[binding]=try V14GPUTexture.makeTexture(root:textureRoot,entry:entry,device:device,sRGB:binding.sRGB,byteBudget:entry.bytes)
        }
        textures=loaded
    }
    private func matrix(_ m:V14VehicleDrawPlan.Matrix)->simd_float4x4{
        let v=m.v
        func col(_ i:Int)->SIMD4<Float>{.init(Float(v[i]),Float(v[i+1]),Float(v[i+2]),Float(v[i+3]))}
        return simd_float4x4(columns:(col(0),col(4),col(8),col(12)))
    }
    /// Encode into the existing city depth-only shadow pass; no extra target.
    /// Glass and alpha-cutout surfaces do not cast opaque shadows in this pilot.
    func drawShadow(encoder:MTLRenderCommandEncoder,pose:simd_float4x4,overrides:[Int:V14VehicleDrawPlan.Matrix])throws{
        let matrices=try plan.worldMatrices(overrides:overrides)
        var draws=[(V14VehicleDrawPlan.Draw,simd_float4x4)]()
        for draw in plan.opaque where plan.materials[draw.material].castsOpaqueShadow{
            guard let local=matrices[draw.node] else{throw V14VehicleDrawPlan.Fault.invalid("shadow node")}
            let model=pose*matrix(rootFit*local),det=simd_determinant(model)
            guard det.isFinite && abs(det)>1e-12 else{throw V14VehicleDrawPlan.Fault.invalid("shadow transform")}
            draws.append((draw,model))
        }
        encoder.setRenderPipelineState(shadowPipeline)
        encoder.setCullMode(.none)
        for (draw,transform) in draws{
            var model=transform
            encoder.setVertexBytes(&model,length:MemoryLayout<simd_float4x4>.stride,index:5)
            V14VehicleDrawPlan.encodeGeometry(draw,index:candidate.index,buffer:geometry,encoder:encoder)
        }
        encoder.setFrontFacing(.counterClockwise)
    }
    private static let paints:[SIMD3<Float>]=[.init(0.80,0.77,0.72),.init(0.12,0.19,0.25),.init(0.47,0.13,0.10),.init(0.24,0.28,0.30),.init(0.75,0.65,0.19),.init(0.17,0.37,0.69),.init(0.17,0.34,0.25),.init(0.91,0.90,0.85),.init(0.58,0.31,0.19),.init(0.35,0.20,0.38),.init(0.35,0.45,0.53),.init(0.055,0.065,0.075)]
    private func bindTraffic(_ instances:[V14VehicleDrawPlan.TrafficInstance],encoder:MTLRenderCommandEncoder)throws{
        guard !instances.isEmpty,instances.count<=V14VehicleDrawPlan.trafficBatchLimit,instances.allSatisfy({$0.pose.x.isFinite && $0.pose.y.isFinite && $0.pose.z.isFinite && $0.pose.w.isFinite && $0.phase.isFinite && $0.brake.isFinite && $0.surfaceAngles.x.isFinite && $0.surfaceAngles.y.isFinite && abs($0.surfaceAngles.x)<=0.43 && abs($0.surfaceAngles.y)<=0.43}) else{throw V14VehicleDrawPlan.Fault.invalid("traffic motion extent")}
        let poses=instances.map{$0.pose},phases=instances.map{$0.phase}
        let surfaces=instances.map{$0.surfaceAngles}
        surfaces.withUnsafeBufferPointer{p in if let base=p.baseAddress{encoder.setVertexBytes(base,length:p.count*8,index:12)}}
        poses.withUnsafeBufferPointer{p in if let base=p.baseAddress{encoder.setVertexBytes(base,length:p.count*16,index:8)}}
        phases.withUnsafeBufferPointer{p in if let base=p.baseAddress{encoder.setVertexBytes(base,length:p.count*4,index:9)}}
        let states=instances.map{item -> SIMD4<Float> in
            let color=Self.paints[max(0,min(11,item.paint))]
            return SIMD4(color.x,color.y,color.z,max(0,min(1,item.brake)))
        }
        states.withUnsafeBufferPointer{p in if let base=p.baseAddress{encoder.setVertexBytes(base,length:p.count*16,index:11)}}
    }
    private func fittedTrafficPivot(_ node:Int)->SIMD4<Float>{
        let raw=V14VehicleDrawPlan.trafficWheelPivot(node:node,nodes:plan.nodes)
        guard raw.w>0 else{return .zero}
        let p=rootFit.transform([Double(raw.x),Double(raw.y),Double(raw.z)])
        return SIMD4(Float(p[0]),Float(p[1]),Float(p[2]),1)
    }
    func drawTrafficShadow(encoder:MTLRenderCommandEncoder,instances:[V14VehicleDrawPlan.TrafficInstance])throws{
        guard !instances.isEmpty else{return}
        try bindTraffic(instances,encoder:encoder)
        encoder.setRenderPipelineState(instancedShadow);encoder.setCullMode(.none)
        for draw in plan.opaque where plan.materials[draw.material].castsOpaqueShadow{
            guard let node=plan.nodes[draw.node] else{throw V14VehicleDrawPlan.Fault.invalid("traffic shadow node")}
            var model=matrix(rootFit*node.world),pivot=fittedTrafficPivot(draw.node)
            let det=simd_determinant(model)
            guard det.isFinite && abs(det)>1e-12 else{throw V14VehicleDrawPlan.Fault.invalid("traffic shadow transform")}
            encoder.setVertexBytes(&model,length:MemoryLayout<simd_float4x4>.stride,index:5)
            encoder.setVertexBytes(&pivot,length:16,index:10)
            V14VehicleDrawPlan.encodeGeometry(draw,index:candidate.index,buffer:geometry,encoder:encoder,instanceCount:instances.count)
        }
    }
    /// Encode each queue separately so a caller can schedule all opaque
    /// scene draws before transparent ones. Glass sorting is per vehicle.
    /// The caller provides fragment buffer 6 (V9Environment).
    func draw(encoder:MTLRenderCommandEncoder,pose:simd_float4x4,params:SIMD4<Float>,mode:SIMD4<Float>,camera:SIMD3<Float>,overrides:[Int:V14VehicleDrawPlan.Matrix],transparent:Bool,paint:Int?=nil,night:Float=0,brake:Float=0,instances:[V14VehicleDrawPlan.TrafficInstance]=[])throws->Int{
        guard instances.isEmpty || !transparent else{throw V14VehicleDrawPlan.Fault.invalid("traffic glass batch")}
        let matrices=try plan.worldMatrices(overrides:overrides)
        var draws=transparent ? plan.transparent:plan.opaque
        if transparent{
            func distance(_ draw:V14VehicleDrawPlan.Draw)->Float{
                guard let local=matrices[draw.node] else{return 0}
                let p=pose*matrix(rootFit*local)*SIMD4<Float>(0,0,0,1)
                return simd_length_squared(SIMD3<Float>(p.x,p.y,p.z)-camera)
            }
            draws.sort{distance($0)>distance($1)}
        }
        // Reject every invalid transform before any draw is submitted.
        for draw in draws{
            guard let local=matrices[draw.node] else{throw V14VehicleDrawPlan.Fault.invalid("draw node")}
            let determinant=simd_determinant(pose*matrix(rootFit*local))
            guard determinant.isFinite && abs(determinant)>1e-12 else{throw V14VehicleDrawPlan.Fault.invalid("singular model")}
        }
        encoder.setRenderPipelineState(instances.isEmpty ? (transparent ? blend:solid):instancedSolid)
        if !instances.isEmpty{try bindTraffic(instances,encoder:encoder)}
        encoder.setDepthStencilState(transparent ? readDepth:writeDepth)
        let keys=["baseColor","metallicRoughness","normal","occlusion","emissive"]
        var count=0
        for draw in draws{
            guard let local=matrices[draw.node] else{throw V14VehicleDrawPlan.Fault.invalid("draw node")}
            let model=pose*matrix(rootFit*local)
            let determinant=simd_determinant(model)
            guard determinant.isFinite && abs(determinant)>1e-12 else{throw V14VehicleDrawPlan.Fault.invalid("singular model")}
            let m=plan.materials[draw.material]
            var flags:UInt32=0
            for (i,key) in keys.enumerated(){
                let texture=m.textures[key].flatMap{textures[.init(hash:$0.hash,sRGB:$0.sRGB,texCoord:0)]}
                if texture != nil{flags |= 1 << UInt32(i)}
                encoder.setFragmentTexture(texture ?? dummyTexture,index:i+1)
            }
            func vec(_ x:[Double],_ w:Float)->SIMD4<Float>{.init(Float(x[0]),Float(x[1]),Float(x[2]),w)}
            let uvMask:Float=(draw.primitive.attributes["TEXCOORD_0"] != nil ? 1:0)+(draw.primitive.attributes["TEXCOORD_1"] != nil ? 2:0)
            let uv=keys.map{m.uvMappings[$0] ?? .identity}
            var baseColor=vec(m.baseColor,Float(m.baseColor[3]))
            if let paint,["paint","paint_body"].contains(m.name){
                let c=Self.paints[max(0,min(11,paint))]
                baseColor=SIMD4(c.x,c.y,c.z,baseColor.w)
                // Original paint texture is preserved as a modulation; verify
                // palette fidelity visually before general release.
            }
            let fittedLamp=V14VehicleDrawPlan.fittedSedanHeadlamp(source:candidate.index.source,node:plan.nodes[draw.node]?.name ?? "",material:m.name)
            let lampScale=instances.isEmpty ? V14VehicleDrawPlan.sedanLampEmission(node:plan.nodes[draw.node]?.name ?? "",material:m.name,night:night,brake:brake):1
            var u=Uniform(model:model,normalMatrix:simd_transpose(simd_inverse(model)),cameraParams:params,mode:mode,
                baseColor:baseColor,emissive:fittedLamp ? SIMD4(1,0.97,0.92,6):vec(m.emissive,Float(m.emissiveStrength)*lampScale),
                brdf:.init(Float(m.metallic),Float(m.roughness),Float(m.normalScale),Float(m.occlusionStrength)),
                coat:.init(Float(m.clearcoat),Float(m.clearcoatRoughness),fittedLamp ? 4:(instances.isEmpty ? 0:V14VehicleDrawPlan.trafficLampKind(m.name)),!instances.isEmpty && (candidate.index.source=="family-sedan/lod2.glb" || candidate.index.source=="suv/lod2.glb") && m.name=="paint" ? 1:0),
                glass:.init(Float(m.transmission),Float(m.ior),0,Float(m.alphaCutoff)),
                flags:.init(uvMask,Float(flags),m.alphaMode=="MASK" ? 1:0,m.alphaMode=="BLEND" ? 1:0),
                sheen:.init(Float(m.sheenColor[0]),Float(m.sheenColor[1]),Float(m.sheenColor[2]),Float(m.sheenRoughness)),
                uvBase0:uv[0].row0,uvBase1:uv[0].row1,uvMR0:uv[1].row0,uvMR1:uv[1].row1,
                uvNormal0:uv[2].row0,uvNormal1:uv[2].row1,uvAO0:uv[3].row0,uvAO1:uv[3].row1,
                uvEmissive0:uv[4].row0,uvEmissive1:uv[4].row1)
            encoder.setCullMode(m.doubleSided ? .none:.back)
            encoder.setFrontFacing(determinant>0 ? .counterClockwise:.clockwise)
            encoder.setVertexBytes(&u,length:MemoryLayout<Uniform>.stride,index:5)
            encoder.setFragmentBytes(&u,length:MemoryLayout<Uniform>.stride,index:5)
            if !instances.isEmpty{
                var pivot=fittedTrafficPivot(draw.node)
                encoder.setVertexBytes(&pivot,length:16,index:10)
            }
            let p=draw.primitive,j=candidate.index
            for (semantic,slot) in [("POSITION",0),("NORMAL",1),("TEXCOORD_0",2),("TEXCOORD_1",3)]{
                if let id=p.attributes[semantic]{encoder.setVertexBuffer(geometry,offset:j.streams[id].offset,index:slot)}
                else{encoder.setVertexBuffer(dummyUV,offset:0,index:slot)}
            }
            if let ix=p.index{
                encoder.drawIndexedPrimitives(type:.triangle,indexCount:p.indexCount,indexType:.uint32,indexBuffer:geometry,indexBufferOffset:j.streams[ix].offset,instanceCount:max(1,instances.count))
            }else{encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:p.vertexCount,instanceCount:max(1,instances.count))}
            count+=p.triangles*max(1,instances.count)
        }
        // Explicit state reset; caller owns the next pipeline and depth state.
        encoder.setCullMode(.none);encoder.setFrontFacing(.counterClockwise)
        return count
    }
}
#endif
