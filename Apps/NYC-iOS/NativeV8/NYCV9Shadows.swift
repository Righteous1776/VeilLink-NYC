import Metal
import simd

/// Per-command-buffer depth target. No sharing between in-flight frames.
final class V9ShadowRenderer {
    private let mass,mesh:MTLRenderPipelineState
    private let depth:MTLDepthStencilState
    init(device:MTLDevice,library:MTLLibrary)throws {
        func pipeline(_ name:String)throws -> MTLRenderPipelineState {
            guard let f=library.makeFunction(name:name) else{throw V8PackError.invalid("Missing shadow shader "+name)}
            let d=MTLRenderPipelineDescriptor();d.vertexFunction=f;d.depthAttachmentPixelFormat = .depth32Float
            return try device.makeRenderPipelineState(descriptor:d)
        }
        mass=try pipeline("nycV9MassShadow");mesh=try pipeline("nycV9StaticShadow")
        let d=MTLDepthStencilDescriptor();d.depthCompareFunction = .less;d.isDepthWriteEnabled=true
        guard let state=device.makeDepthStencilState(descriptor:d) else{throw V8PackError.invalid("Shadow depth state")}
        depth=state
    }
    func encode(device:MTLDevice,command:MTLCommandBuffer,params:SIMD4<Float>,
                buildings:MTLBuffer?,count:Int,staticChunks:[V8LineChunk],staticBuffers:[V8CellID:MTLBuffer],
                sceneryChunks:[V8LineChunk],sceneryBuffers:[V8CellID:MTLBuffer],legacy:Bool)->MTLTexture? {
        let size=legacy ? 1:2048
        let desc=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.depth32Float,width:size,height:size,mipmapped:false)
        desc.storageMode = .private;desc.usage=[.renderTarget,.shaderRead]
        guard let target=device.makeTexture(descriptor:desc) else{return nil}
        let pass=MTLRenderPassDescriptor()
        pass.depthAttachment.texture=target;pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .store;pass.depthAttachment.clearDepth=1
        guard let e=command.makeRenderCommandEncoder(descriptor:pass) else{return nil}
        if !legacy {
            e.setDepthStencilState(depth);e.setCullMode(.none)
            var u=params
            e.setVertexBytes(&u,length:16,index:1)
            if let buildings,count>0 {
                e.setRenderPipelineState(mass);e.setVertexBuffer(buildings,offset:0,index:0)
                e.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:36,instanceCount:count)
            }
            e.setRenderPipelineState(mesh)
            func submit(_ chunks:[V8LineChunk],_ buffers:[V8CellID:MTLBuffer]){
                for chunk in chunks {
                    guard let buffer=buffers[chunk.id],!chunk.vertices.isEmpty else{continue}
                    var origin=SIMD2<Float>(Float(chunk.id.x)*64,Float(chunk.id.z)*64)
                    e.setVertexBuffer(buffer,offset:0,index:0);e.setVertexBytes(&origin,length:8,index:2)
                    e.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:chunk.vertices.count)
                }
            }
            submit(staticChunks,staticBuffers);submit(sceneryChunks,sceneryBuffers)
        }
        e.endEncoding();return target
    }
}
