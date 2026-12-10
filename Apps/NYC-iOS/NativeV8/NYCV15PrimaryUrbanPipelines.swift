import Foundation
import Metal

/// Adapter for the existing primary renderer's HDR and material pipeline.
/// Unlike the simple diagnostic shader, this uses original camera uniforms,
/// face-normal fallback, UV validity, legacy RGB, and the shared material
/// fragment. The caller must bind the same environment, shadow, road
/// textures, material context and frame ledger as an expanded world draw.
/// Not a new owner of simulation or cell residency.
final class V15PrimaryUrbanPipelines{
    enum Invalid:Error{case pipeline,material,allocation,budget,identity}
    private let road,rawFlat,flat16,flat32:MTLRenderPipelineState
    private let shadowRoad,shadowRaw,shadow16,shadow32:MTLRenderPipelineState
    let materialTable:MTLBuffer
    let materialCount:Int
    var tableBytes:Int{V15MetalBufferCharge.bytes(materialTable)}

    init(device:MTLDevice,library:MTLLibrary,depth:MTLPixelFormat,
         materials:[V11MaterialDescriptor],reserve:(Int)->(() -> Void)?)throws{
        guard !materials.isEmpty,materials.count<=65536,materials.allSatisfy(\.valid) else{throw Invalid.material}
        func pipeline(_ vertex:String,_ fragment:String)throws->MTLRenderPipelineState{
            guard let v=library.makeFunction(name:vertex),let f=library.makeFunction(name:fragment) else{throw Invalid.pipeline}
            let d=MTLRenderPipelineDescriptor()
            d.vertexFunction=v;d.fragmentFunction=f
            d.colorAttachments[0].pixelFormat = .rgba16Float
            d.depthAttachmentPixelFormat=depth
            return try device.makeRenderPipelineState(descriptor:d)
        }
        road=try pipeline("nycV15PrimaryRoadVertex","nycV11MaterialFragment")
        rawFlat=try pipeline("nycV8StaticVertex","nycV8StaticFragment")
        flat16=try pipeline("nycV15PrimaryFlat16Vertex","nycV8StaticFragment")
        flat32=try pipeline("nycV15PrimaryFlat32Vertex","nycV8StaticFragment")
        func shadowPipeline(_ vertex:String)throws->MTLRenderPipelineState{
            guard let v=library.makeFunction(name:vertex) else{throw Invalid.pipeline}
            let d=MTLRenderPipelineDescriptor()
            d.vertexFunction=v;d.depthAttachmentPixelFormat = .depth32Float
            return try device.makeRenderPipelineState(descriptor:d)
        }
        shadowRoad=try shadowPipeline("nycV15PrimaryRoadShadow")
        shadowRaw=try shadowPipeline("nycV9StaticShadow")
        shadow16=try shadowPipeline("nycV15PrimaryFlat16Shadow")
        shadow32=try shadowPipeline("nycV15PrimaryFlat32Shadow")
        let bytes=materials.count*V11MaterialGPU.vectorsPerMaterial*16
        guard let finish=reserve(bytes*2) else{throw Invalid.budget}
        defer{finish()}
        let values=materials.flatMap(V11MaterialGPU.encode)
        guard values.count==materials.count*V11MaterialGPU.vectorsPerMaterial,
              let buffer=values.withUnsafeBufferPointer({p -> MTLBuffer? in
                  guard let base=p.baseAddress else{return nil}
                  return device.makeBuffer(bytes:base,length:bytes,options:.storageModeShared)
              }) else{throw Invalid.allocation}
        materialTable=buffer;materialCount=materials.count
    }
    private func uniforms(_ encoder:MTLRenderCommandEncoder,id:V8CellID,
                          params:SIMD4<Float>,mode:SIMD4<Float>){
        var p=params,m=mode,o=SIMD2<Float>(Float(id.x)*64,Float(id.z)*64)
        encoder.setCullMode(.none)
        encoder.setVertexBytes(&p,length:16,index:1)
        encoder.setVertexBytes(&o,length:8,index:2)
        encoder.setVertexBytes(&m,length:16,index:3)
    }
    /// Only verified, already-resident pages are accepted. The source
    /// material table must belong to the same pinned complete manifest.
    func drawRoad(_ geometry:V15FaceRoadGPU,encoder:MTLRenderCommandEncoder,
                  params:SIMD4<Float>,mode:SIMD4<Float>)throws->Int{
        guard geometry.receipt.pageCount==geometry.pages.count,!geometry.pages.isEmpty,
              geometry.pages.reduce(0,{$0+$1.triangles})==geometry.receipt.triangles else{throw Invalid.identity}
        encoder.setRenderPipelineState(road)
        uniforms(encoder,id:geometry.receipt.id,params:params,mode:mode)
        encoder.setFragmentBuffer(materialTable,offset:0,index:8)
        for p in geometry.pages{
            guard p.triangles>0,p.indices.length==p.triangles*6,
                  p.materials.length==p.triangles*2,p.faces.length==p.triangles*8 else{throw Invalid.identity}
            encoder.setVertexBuffer(p.vertices,offset:0,index:0)
            encoder.setVertexBuffer(p.indices,offset:0,index:4)
            encoder.setVertexBuffer(p.materials,offset:0,index:5)
            encoder.setVertexBuffer(p.faces,offset:0,index:6)
            encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:p.triangles*3)
        }
        return geometry.receipt.triangles
    }
    private func ranges(_ geometry:V15FlatLayerGPU,_ selected:[V15PrimaryOwnership.Span]?)throws->[V15PrimaryOwnership.Span]{
        let spans=selected ?? (geometry.triangles>0 ? [.init(first:0,count:geometry.triangles)]:[])
        _=try V15PrimaryOwnership.count(spans,limit:geometry.triangles)
        if geometry.triangles==0{
            guard geometry.vertices==nil,geometry.indices==nil else{throw Invalid.identity}
        }else{
            guard let vertices=geometry.vertices,vertices.length>0,vertices.length%16==0 else{throw Invalid.identity}
            switch geometry.mode{
            case .raw:
                guard geometry.indices==nil,vertices.length==geometry.triangles*48 else{throw Invalid.identity}
            case .index16,.index32:
                guard let indices=geometry.indices,
                      indices.length==geometry.triangles*3*Int(geometry.mode.rawValue) else{throw Invalid.identity}
            }
        }
        return spans
    }
    /// Submissions use original triangle ordinals in the already verified
    /// flat buffer. Pad-only spans exclude diagnostic box faces while
    /// preserving source procedural massing as the building owner.
    func drawFlat(_ geometry:V15FlatLayerGPU,encoder:MTLRenderCommandEncoder,
                  params:SIMD4<Float>,mode:SIMD4<Float>,
                  selected:[V15PrimaryOwnership.Span]?=nil)throws->Int{
        let spans=try ranges(geometry,selected)
        guard !spans.isEmpty,let vertices=geometry.vertices else{return 0}
        switch geometry.mode{
        case .raw:encoder.setRenderPipelineState(rawFlat)
        case .index16,.index32:
            encoder.setRenderPipelineState(geometry.mode == .index16 ? flat16:flat32)
            encoder.setVertexBuffer(geometry.indices,offset:0,index:4)
        }
        uniforms(encoder,id:geometry.id,params:params,mode:mode)
        encoder.setVertexBuffer(vertices,offset:0,index:0)
        var triangles=0
        for r in spans{
            // vertex_id includes vertexStart, maintaining primitive-corner
            // identity and the original face-normal calculation.
            encoder.drawPrimitives(type:.triangle,vertexStart:r.first*3,vertexCount:r.count*3)
            triangles+=r.count
        }
        return triangles
    }
    private func shadowUniforms(_ encoder:MTLRenderCommandEncoder,id:V8CellID,
                                params:SIMD4<Float>,environment:V9Environment){
        var p=params,e=environment,o=SIMD2<Float>(Float(id.x)*64,Float(id.z)*64)
        encoder.setCullMode(.none)
        encoder.setVertexBytes(&p,length:16,index:1)
        encoder.setVertexBytes(&o,length:8,index:2)
        encoder.setVertexBytes(&e,length:MemoryLayout<V9Environment>.stride,index:6)
    }
    /// The production directional-shadow projection consumes the same
    /// immutable compact vertices and indices as the color pass.
    func drawRoadShadow(_ geometry:V15FaceRoadGPU,encoder:MTLRenderCommandEncoder,
                        params:SIMD4<Float>,environment:V9Environment)throws->Int{
        guard geometry.receipt.pageCount==geometry.pages.count,!geometry.pages.isEmpty,
              geometry.pages.reduce(0,{$0+$1.triangles})==geometry.receipt.triangles else{throw Invalid.identity}
        encoder.setRenderPipelineState(shadowRoad)
        shadowUniforms(encoder,id:geometry.receipt.id,params:params,environment:environment)
        for p in geometry.pages{
            guard p.triangles>0,p.indices.length==p.triangles*6,
                  p.vertices.length>0,p.vertices.length%20==0 else{throw Invalid.identity}
            encoder.setVertexBuffer(p.vertices,offset:0,index:0)
            encoder.setVertexBuffer(p.indices,offset:0,index:4)
            encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:p.triangles*3)
        }
        return geometry.receipt.triangles
    }
    func drawFlatShadow(_ geometry:V15FlatLayerGPU,encoder:MTLRenderCommandEncoder,
                        params:SIMD4<Float>,environment:V9Environment,
                        selected:[V15PrimaryOwnership.Span]?=nil)throws->Int{
        let spans=try ranges(geometry,selected)
        guard !spans.isEmpty,let vertices=geometry.vertices else{return 0}
        switch geometry.mode{
        case .raw:encoder.setRenderPipelineState(shadowRaw)
        case .index16,.index32:
            encoder.setRenderPipelineState(geometry.mode == .index16 ? shadow16:shadow32)
            encoder.setVertexBuffer(geometry.indices,offset:0,index:4)
        }
        shadowUniforms(encoder,id:geometry.id,params:params,environment:environment)
        encoder.setVertexBuffer(vertices,offset:0,index:0)
        var triangles=0
        for r in spans{
            encoder.drawPrimitives(type:.triangle,vertexStart:r.first*3,vertexCount:r.count*3)
            triangles+=r.count
        }
        return triangles
    }
}
