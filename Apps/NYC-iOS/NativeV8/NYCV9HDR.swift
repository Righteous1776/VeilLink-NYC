import Metal
import Foundation
import simd

/// Two reusable scene targets. Slot ownership ends only at GPU completion.
/// Resize replaces free slots, never textures still referenced by a command.
final class V9HDRRenderer {
    struct Lease {let slot:Int;let generation:UInt64;let texture:MTLTexture;let depth:MTLTexture
        var bytes:Int{texture.width*texture.height*8+depth.width*depth.height*4}
    }
    private struct Screen {var camera:SIMD4<Float>;var mode:SIMD4<Float>;var flags:SIMD4<UInt32>}
    private let pipeline:MTLRenderPipelineState
    private let fixture:MTLRenderPipelineState
    private let screenFixture:MTLRenderPipelineState
    private let lock=NSLock()
    private var targets:[MTLTexture?]=[nil,nil]
    private var depths:[MTLTexture?]=[nil,nil]
    private var busy=[false,false]
    private var generations:[UInt64]=[0,0]
    init(device:MTLDevice,library:MTLLibrary,output:MTLPixelFormat)throws {
        guard let vs=library.makeFunction(name:"nycV9PostVertex"),
              let fs=library.makeFunction(name:"nycV9PostFragment") else{throw V8PackError.invalid("Missing HDR composite shaders")}
        let d=MTLRenderPipelineDescriptor();d.vertexFunction=vs;d.fragmentFunction=fs
        d.colorAttachments[0].pixelFormat=output
        pipeline=try device.makeRenderPipelineState(descriptor:d)
        d.fragmentFunction=library.makeFunction(name:"nycV9HDRFixture")
        d.colorAttachments[0].pixelFormat = .rgba16Float
        fixture=try device.makeRenderPipelineState(descriptor:d)
        guard let testFS=library.makeFunction(name:"nycV9ScreenFixture") else{throw V8PackError.invalid("Missing screen-space fixture")}
        d.fragmentFunction=testFS;d.colorAttachments[0].pixelFormat = .rgba8Unorm
        screenFixture=try device.makeRenderPipelineState(descriptor:d)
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
        let dd=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.depth32Float,width:3,height:1,mipmapped:false)
        dd.storageMode = .private;dd.usage=[.shaderRead,.renderTarget]
        guard let dummyDepth=device.makeTexture(descriptor:dd),clearDepth(command:command,texture:dummyDepth,value:1) else{completion(false);return}
        let pass=MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture=scene;pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let e=command.makeRenderCommandEncoder(descriptor:pass) else{completion(false);return}
        e.setRenderPipelineState(fixture);e.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:3);e.endEncoding()
        guard composite(command:command,scene:scene,depth:dummyDepth,drawable:output,legacy:false,params:.zero,mode:.zero,pressure:2),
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
    private func clearDepth(command:MTLCommandBuffer,texture:MTLTexture,value:Double)->Bool {
        let p=MTLRenderPassDescriptor()
        p.depthAttachment.texture=texture;p.depthAttachment.loadAction = .clear
        p.depthAttachment.storeAction = .store;p.depthAttachment.clearDepth=value
        guard let e=command.makeRenderCommandEncoder(descriptor:p) else{return false}
        e.endEncoding();return true
    }
    func verifyScreen(device:MTLDevice,queue:MTLCommandQueue,completion:@escaping(Bool)->Void){
        let dd=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.depth32Float,width:64,height:64,mipmapped:false)
        dd.storageMode = .private;dd.usage=[.renderTarget,.shaderRead]
        let cd=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rgba8Unorm,width:2,height:1,mipmapped:false)
        cd.storageMode = .private;cd.usage=[.renderTarget]
        // Matches projection of z=10 with near=.5 and far=1600.
        let plane=(1600.0-1600.0*0.5/10.0)/(1600.0-0.5)
        guard let depth=device.makeTexture(descriptor:dd),let output=device.makeTexture(descriptor:cd),
              let command=queue.makeCommandBuffer(),let read=device.makeBuffer(length:256,options:.storageModeShared),
              clearDepth(command:command,texture:depth,value:plane) else{completion(false);return}
        let p=MTLRenderPassDescriptor()
        p.colorAttachments[0].texture=output;p.colorAttachments[0].loadAction = .dontCare
        p.colorAttachments[0].storeAction = .store
        guard let e=command.makeRenderCommandEncoder(descriptor:p) else{completion(false);return}
        e.setRenderPipelineState(screenFixture);e.setFragmentTexture(depth,index:0)
        e.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:3);e.endEncoding()
        guard let b=command.makeBlitCommandEncoder() else{completion(false);return}
        b.copy(from:output,sourceSlice:0,sourceLevel:0,sourceOrigin:MTLOrigin(x:0,y:0,z:0),
               sourceSize:MTLSize(width:2,height:1,depth:1),to:read,destinationOffset:0,
               destinationBytesPerRow:256,destinationBytesPerImage:256)
        b.endEncoding()
        command.addCompletedHandler{cb in
            let bytes=read.contents().assumingMemoryBound(to:UInt8.self)
            completion(cb.status == .completed && bytes[0]>250 && bytes[1]>250 && bytes[2]>250 && bytes[4]>250 && bytes[5]>250 && bytes[6]>250)
        }
        command.commit()
    }
    func acquire(device:MTLDevice,width:Int,height:Int,authorize:((Int)->Bool)?=nil,reserve:((Int)->(() -> Void)?)?=nil)->Lease? {
        lock.lock();defer{lock.unlock()}
        guard width>0,height>0,let slot=busy.firstIndex(of:false) else{return nil}
        if targets[slot]?.width != width || targets[slot]?.height != height || depths[slot]?.width != width || depths[slot]?.height != height {
            guard width<=16384,height<=16384 else{return nil}
            let bytes=width*height*12
            let finish:(() -> Void)?
            if let reserve{guard let admitted=reserve(bytes) else{return nil};finish=admitted}
            else{guard authorize?(bytes) ?? true else{return nil};finish=nil}
            defer{finish?()}
            let d=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rgba16Float,width:width,height:height,mipmapped:false)
            d.storageMode = .private;d.usage=[.renderTarget,.shaderRead]
            let dd=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.depth32Float,width:width,height:height,mipmapped:false)
            dd.storageMode = .private;dd.usage=[.renderTarget,.shaderRead]
            // Publish the pair only after both allocations succeed. An old
            // free-slot pair remains intact on a failed resize.
            guard let nextColor=device.makeTexture(descriptor:d),let nextDepth=device.makeTexture(descriptor:dd) else{return nil}
            targets[slot]=nextColor;depths[slot]=nextDepth
        }
        guard let t=targets[slot],let z=depths[slot] else{targets[slot]=nil;depths[slot]=nil;return nil}
        busy[slot]=true;generations[slot] &+= 1;return Lease(slot:slot,generation:generations[slot],texture:t,depth:z)
    }
    func allocatedBytes()->Int {
        lock.lock();defer{lock.unlock()}
        return targets.compactMap{$0}.reduce(0){$0+$1.width*$1.height*8}+depths.compactMap{$0}.reduce(0){$0+$1.width*$1.height*4}
    }
    func release(_ lease:Lease){
        lock.lock();defer{lock.unlock()}
        guard busy.indices.contains(lease.slot),busy[lease.slot],generations[lease.slot]==lease.generation else{return}
        busy[lease.slot]=false
    }
    func composite(command:MTLCommandBuffer,scene:MTLTexture,depth:MTLTexture,drawable:MTLTexture,legacy:Bool,params:SIMD4<Float>,mode:SIMD4<Float>,pressure:UInt32,weather:SIMD4<Float> = .zero,roofCovered:Bool=false)->Bool{
        let p=MTLRenderPassDescriptor()
        p.colorAttachments[0].texture=drawable;p.colorAttachments[0].loadAction = .dontCare
        p.colorAttachments[0].storeAction = .store
        guard let e=command.makeRenderCommandEncoder(descriptor:p) else{return false}
        e.label="NYC.hdr-composite"
        var flag:UInt32=legacy ? 1:0
        e.setRenderPipelineState(pipeline);e.setFragmentTexture(scene,index:0);e.setFragmentBytes(&flag,length:4,index:0)
        var screen=Screen(camera:params,mode:mode,flags:SIMD4(pressure<2 ? 1:0,pressure==0 ? 24:pressure==1 ? 12:0,(V13SedanCamera.isSeat(mode) || roofCovered) ? 1:0,0))
        e.setFragmentTexture(depth,index:1);e.setFragmentBytes(&screen,length:MemoryLayout<Screen>.stride,index:1)
        var weatherParams=weather
        e.setFragmentBytes(&weatherParams,length:16,index:2)
        e.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:3);e.endEncoding()
        return true
    }
}
