import Metal
import simd

/// Per-command-buffer depth target. No sharing between in-flight frames.
final class V9ShadowRenderer {
    private let mass,mesh:MTLRenderPipelineState
    private let depth:MTLDepthStencilState
    private let probe:MTLRenderPipelineState
    private var targets:[MTLTexture?]=[nil,nil]
    var allocatedBytes:Int {targets.compactMap{$0}.reduce(0){$0+$1.width*$1.height*4}}
    init(device:MTLDevice,library:MTLLibrary)throws {
        func pipeline(_ name:String)throws -> MTLRenderPipelineState {
            guard let f=library.makeFunction(name:name) else{throw V8PackError.invalid("Missing shadow shader "+name)}
            let d=MTLRenderPipelineDescriptor();d.vertexFunction=f;d.depthAttachmentPixelFormat = .depth32Float
            return try device.makeRenderPipelineState(descriptor:d)
        }
        mass=try pipeline("nycV9MassShadow");mesh=try pipeline("nycV9StaticShadow")
        let pd=MTLRenderPipelineDescriptor()
        pd.vertexFunction=library.makeFunction(name:"nycV9ShadowProbeVertex")
        pd.fragmentFunction=library.makeFunction(name:"nycV9ShadowProbeFragment")
        pd.colorAttachments[0].pixelFormat = .rgba8Unorm
        probe=try device.makeRenderPipelineState(descriptor:pd)
        let d=MTLDepthStencilDescriptor();d.depthCompareFunction = .less;d.isDepthWriteEnabled=true
        guard let state=device.makeDepthStencilState(descriptor:d) else{throw V8PackError.invalid("Shadow depth state")}
        depth=state
    }
    // Actual production caster and comparison sampling, rendered to a 2-pixel
    // fixture. A receiver behind the box must be dark, an offset receiver lit.
    func verify(device:MTLDevice,queue:MTLCommandQueue,completion:@escaping(Bool)->Void){
        let records:[SIMD4<Float>]=[SIMD4(0,60,0,0),SIMD4(10,10,10,0),.zero]
        let source=records.withUnsafeBufferPointer{p -> MTLBuffer? in
            guard let b=p.baseAddress else{return nil}
            return device.makeBuffer(bytes:b,length:p.count*16,options:.storageModeShared)
        }
        guard let source,let command=queue.makeCommandBuffer(),
              let shadow=encode(device:device,command:command,params:.zero,buildings:source,count:1,
                                staticChunks:[],staticBuffers:[:],sceneryChunks:[],sceneryBuffers:[:],legacy:false,environment:.golden) else{completion(false);return}
        let td=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rgba8Unorm,width:2,height:1,mipmapped:false)
        td.storageMode = .private;td.usage = [.renderTarget]
        guard let output=device.makeTexture(descriptor:td),let read=device.makeBuffer(length:256,options:.storageModeShared) else{completion(false);return}
        let pass=MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture=output;pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store;pass.colorAttachments[0].clearColor=MTLClearColorMake(0.5,0.5,0.5,1)
        guard let e=command.makeRenderCommandEncoder(descriptor:pass) else{completion(false);return}
        var env=V9Environment.golden
        e.setRenderPipelineState(probe);e.setFragmentTexture(shadow,index:0)
        e.setFragmentBytes(&env,length:MemoryLayout<V9Environment>.stride,index:6)
        e.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:3);e.endEncoding()
        guard let blit=command.makeBlitCommandEncoder() else{completion(false);return}
        blit.copy(from:output,sourceSlice:0,sourceLevel:0,sourceOrigin:MTLOrigin(x:0,y:0,z:0),
                  sourceSize:MTLSize(width:2,height:1,depth:1),to:read,destinationOffset:0,
                  destinationBytesPerRow:256,destinationBytesPerImage:256)
        blit.endEncoding()
        command.addCompletedHandler{cb in
            let bytes=read.contents().assumingMemoryBound(to:UInt8.self)
            completion(cb.status == .completed && bytes[0]<32 && bytes[4]>224)
        }
        command.commit()
    }
    func encode(device:MTLDevice,command:MTLCommandBuffer,params:SIMD4<Float>,
                buildings:MTLBuffer?,count:Int,staticChunks:[V8LineChunk],staticBuffers:[V8CellID:MTLBuffer],
                sceneryChunks:[V8LineChunk],sceneryBuffers:[V8CellID:MTLBuffer],legacy:Bool,environment:V9Environment,frameSlot:Int?=nil,reserve:((Int)->(() -> Void)?)?=nil,shadowSize:Int=2048,additionalCaster:((MTLRenderCommandEncoder)->Bool)?=nil)->MTLTexture? {
        let size=legacy ? 1:([1024,2048].contains(shadowSize) ? shadowSize:2048)
        let desc=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.depth32Float,width:size,height:size,mipmapped:false)
        desc.storageMode = .private;desc.usage=[.renderTarget,.shaderRead]
        func allocate()->MTLTexture?{
            let finish:(() -> Void)?
            if let reserve{guard let admitted=reserve(size*size*4) else{return nil};finish=admitted}else{finish=nil}
            defer{finish?()}
            return device.makeTexture(descriptor:desc)
        }
        let target:MTLTexture?
        if let slot=frameSlot,targets.indices.contains(slot) {
            if targets[slot]?.width != size {
                guard let next=allocate() else{return nil}
                targets[slot]=next
            }
            target=targets[slot]
        } else {target=allocate()}
        guard let target else{return nil}
        let pass=MTLRenderPassDescriptor()
        pass.depthAttachment.texture=target;pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .store;pass.depthAttachment.clearDepth=1
        guard let e=command.makeRenderCommandEncoder(descriptor:pass) else{return nil}
        if !legacy {
            e.setDepthStencilState(depth);e.setCullMode(.none)
            var u=params,env=environment
            e.setVertexBytes(&env,length:MemoryLayout<V9Environment>.stride,index:6)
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
            if let additionalCaster,!additionalCaster(e){e.endEncoding();return nil}
        }
        e.endEncoding();return target
    }
}
