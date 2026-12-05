import Metal
import Foundation

/// Two reusable scene targets. Slot ownership ends only at GPU completion.
/// Resize replaces free slots, never textures still referenced by a command.
final class V9HDRRenderer {
    struct Lease {let slot:Int;let texture:MTLTexture}
    private let pipeline:MTLRenderPipelineState
    private let fixture:MTLRenderPipelineState
    private let lock=NSLock()
    private var targets:[MTLTexture?]=[nil,nil]
    private var busy=[false,false]
    init(device:MTLDevice,library:MTLLibrary,output:MTLPixelFormat)throws {
        guard let vs=library.makeFunction(name:"nycV9PostVertex"),
              let fs=library.makeFunction(name:"nycV9PostFragment") else{throw V8PackError.invalid("Missing HDR composite shaders")}
        let d=MTLRenderPipelineDescriptor();d.vertexFunction=vs;d.fragmentFunction=fs
        d.colorAttachments[0].pixelFormat=output
        pipeline=try device.makeRenderPipelineState(descriptor:d)
        d.fragmentFunction=library.makeFunction(name:"nycV9HDRFixture")
        d.colorAttachments[0].pixelFormat = .rgba16Float
        fixture=try device.makeRenderPipelineState(descriptor:d)
    }
    // Use production HDR composite and actual half-float render target.
    // Read three output pixels at 0.18, 1 and 4 scene radiance.
    func verify(device:MTLDevice,queue:MTLCommandQueue,completion:@escaping(Bool)->Void){
        let desc=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rgba16Float,width:3,height:1,mipmapped:false)
        desc.storageMode = .private;desc.usage=[.renderTarget,.shaderRead]
        let outDesc=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:3,height:1,mipmapped:false)
        outDesc.storageMode = .private;outDesc.usage=[.renderTarget]
        guard let scene=device.makeTexture(descriptor:desc),let output=device.makeTexture(descriptor:outDesc),
              let command=queue.makeCommandBuffer(),let read=device.makeBuffer(length:256,options:.storageModeShared) else{completion(false);return}
        let pass=MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture=scene;pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let e=command.makeRenderCommandEncoder(descriptor:pass) else{completion(false);return}
        e.setRenderPipelineState(fixture);e.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:3);e.endEncoding()
        guard composite(command:command,scene:scene,drawable:output,legacy:false),
              let blit=command.makeBlitCommandEncoder() else{completion(false);return}
        blit.copy(from:output,sourceSlice:0,sourceLevel:0,sourceOrigin:MTLOrigin(x:0,y:0,z:0),
                  sourceSize:MTLSize(width:3,height:1,depth:1),to:read,destinationOffset:0,
                  destinationBytesPerRow:256,destinationBytesPerImage:256)
        blit.endEncoding()
        command.addCompletedHandler{cb in
            let p=read.contents().assumingMemoryBound(to:UInt8.self)
            completion(cb.status == .completed && p[0]>60 && p[0]<p[4] && p[4]<p[8] && p[8]<=255)
        }
        command.commit()
    }
    func acquire(device:MTLDevice,width:Int,height:Int)->Lease? {
        lock.lock();defer{lock.unlock()}
        guard width>0,height>0,let slot=busy.firstIndex(of:false) else{return nil}
        if targets[slot]?.width != width || targets[slot]?.height != height {
            let d=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rgba16Float,width:width,height:height,mipmapped:false)
            d.storageMode = .private;d.usage=[.renderTarget,.shaderRead]
            targets[slot]=device.makeTexture(descriptor:d)
        }
        guard let t=targets[slot] else{return nil}
        busy[slot]=true;return Lease(slot:slot,texture:t)
    }
    func release(_ lease:Lease){
        lock.lock();defer{lock.unlock()};busy[lease.slot]=false
    }
    func composite(command:MTLCommandBuffer,scene:MTLTexture,drawable:MTLTexture,legacy:Bool)->Bool{
        let p=MTLRenderPassDescriptor()
        p.colorAttachments[0].texture=drawable;p.colorAttachments[0].loadAction = .dontCare
        p.colorAttachments[0].storeAction = .store
        guard let e=command.makeRenderCommandEncoder(descriptor:p) else{return false}
        var flag:UInt32=legacy ? 1:0
        e.setRenderPipelineState(pipeline);e.setFragmentTexture(scene,index:0);e.setFragmentBytes(&flag,length:4,index:0)
        e.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:3);e.endEncoding()
        return true
    }
}
