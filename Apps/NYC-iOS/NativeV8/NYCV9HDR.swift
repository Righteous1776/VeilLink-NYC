import Metal
import Foundation

/// Two reusable scene targets. Slot ownership ends only at GPU completion.
/// Resize replaces free slots, never textures still referenced by a command.
final class V9HDRRenderer {
    struct Lease {let slot:Int;let texture:MTLTexture}
    private let pipeline:MTLRenderPipelineState
    private let lock=NSLock()
    private var targets:[MTLTexture?]=[nil,nil]
    private var busy=[false,false]
    init(device:MTLDevice,library:MTLLibrary,output:MTLPixelFormat)throws {
        guard let vs=library.makeFunction(name:"nycV9PostVertex"),
              let fs=library.makeFunction(name:"nycV9PostFragment") else{throw V8PackError.invalid("Missing HDR composite shaders")}
        let d=MTLRenderPipelineDescriptor();d.vertexFunction=vs;d.fragmentFunction=fs
        d.colorAttachments[0].pixelFormat=output
        pipeline=try device.makeRenderPipelineState(descriptor:d)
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
