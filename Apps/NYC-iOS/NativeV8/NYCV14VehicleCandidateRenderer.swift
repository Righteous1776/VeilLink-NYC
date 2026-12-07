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
    }
    private let solid,blend:MTLRenderPipelineState
    private let writeDepth,readDepth:MTLDepthStencilState
    private let geometry:MTLBuffer
    private let dummyUV:MTLBuffer
    private let textures:[V14VehicleDrawPlan.Binding:MTLTexture]
    private let candidate:V14IndexedVehicle.Candidate
    private let plan:V14VehicleDrawPlan.Plan
    var residentBytes:Int{plan.residentBytes}
    init(device:MTLDevice,library:MTLLibrary,color:MTLPixelFormat,depth:MTLPixelFormat,
         candidate:V14IndexedVehicle.Candidate,textureRoot:URL,textureManifest:V14GPUTexture.Manifest,budget:Int)throws{
        let plan=try V14VehicleDrawPlan.build(candidate:candidate,textures:textureManifest,budget:budget)
        self.plan=plan;self.candidate=candidate
        guard let vs=library.makeFunction(name:"nycV14VehicleVertex"),let fs=library.makeFunction(name:"nycV14VehicleFragment") else{throw V14VehicleDrawPlan.Fault.invalid("candidate shader")}
        let desc=MTLRenderPipelineDescriptor()
        desc.vertexFunction=vs;desc.fragmentFunction=fs
        desc.colorAttachments[0].pixelFormat=color;desc.depthAttachmentPixelFormat=depth
        solid=try device.makeRenderPipelineState(descriptor:desc)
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
    /// Encode each queue separately so a caller can schedule all opaque
    /// scene draws before transparent ones. Glass sorting is per vehicle.
    /// The caller provides fragment buffer 6 (V9Environment).
    func draw(encoder:MTLRenderCommandEncoder,pose:simd_float4x4,params:SIMD4<Float>,mode:SIMD4<Float>,camera:SIMD3<Float>,overrides:[Int:V14VehicleDrawPlan.Matrix],transparent:Bool)throws->Int{
        let matrices=try plan.worldMatrices(overrides:overrides)
        var draws=transparent ? plan.transparent:plan.opaque
        if transparent{
            func distance(_ draw:V14VehicleDrawPlan.Draw)->Float{
                guard let local=matrices[draw.node] else{return 0}
                let p=pose*matrix(local)*SIMD4<Float>(0,0,0,1)
                return simd_length_squared(SIMD3<Float>(p.x,p.y,p.z)-camera)
            }
            draws.sort{distance($0)>distance($1)}
        }
        encoder.setRenderPipelineState(transparent ? blend:solid)
        encoder.setDepthStencilState(transparent ? readDepth:writeDepth)
        let keys=["baseColor","metallicRoughness","normal","occlusion","emissive"]
        var count=0
        for draw in draws{
            guard let local=matrices[draw.node] else{throw V14VehicleDrawPlan.Fault.invalid("draw node")}
            let model=pose*matrix(local)
            let determinant=simd_determinant(model)
            guard determinant.isFinite && abs(determinant)>1e-12 else{throw V14VehicleDrawPlan.Fault.invalid("singular model")}
            let m=plan.materials[draw.material]
            var flags:UInt32=0
            for (i,key) in keys.enumerated(){
                let texture=m.textures[key].flatMap{textures[$0]}
                if texture != nil{flags |= 1 << UInt32(i)}
                encoder.setFragmentTexture(texture,index:i+1)
            }
            func vec(_ x:[Double],_ w:Float)->SIMD4<Float>{.init(Float(x[0]),Float(x[1]),Float(x[2]),w)}
            let hasUV=draw.primitive.attributes["TEXCOORD_0"] != nil
            var u=Uniform(model:model,normalMatrix:simd_transpose(simd_inverse(model)),cameraParams:params,mode:mode,
                baseColor:vec(m.baseColor,Float(m.baseColor[3])),emissive:vec(m.emissive,Float(m.emissiveStrength)),
                brdf:.init(Float(m.metallic),Float(m.roughness),Float(m.normalScale),Float(m.occlusionStrength)),
                coat:.init(Float(m.clearcoat),Float(m.clearcoatRoughness),0,0),
                glass:.init(Float(m.transmission),Float(m.ior),0,Float(m.alphaCutoff)),
                flags:.init(hasUV ? 1:0,Float(flags),m.alphaMode=="MASK" ? 1:0,m.alphaMode=="BLEND" ? 1:0))
            encoder.setCullMode(m.doubleSided ? .none:.back)
            encoder.setFrontFacing(determinant>0 ? .counterClockwise:.clockwise)
            encoder.setVertexBytes(&u,length:MemoryLayout<Uniform>.stride,index:5)
            encoder.setFragmentBytes(&u,length:MemoryLayout<Uniform>.stride,index:5)
            let p=draw.primitive,j=candidate.index
            for (semantic,slot) in [("POSITION",0),("NORMAL",1),("TEXCOORD_0",2)]{
                if let id=p.attributes[semantic]{encoder.setVertexBuffer(geometry,offset:j.streams[id].offset,index:slot)}
                else{encoder.setVertexBuffer(dummyUV,offset:0,index:slot)}
            }
            if let ix=p.index{
                encoder.drawIndexedPrimitives(type:.triangle,indexCount:p.indexCount,indexType:.uint32,indexBuffer:geometry,indexBufferOffset:j.streams[ix].offset)
            }else{encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:p.vertexCount)}
            count+=p.triangles
        }
        // Explicit state reset; caller owns the next pipeline and depth state.
        encoder.setCullMode(.none);encoder.setFrontFacing(.counterClockwise)
        return count
    }
}
#endif
