import Foundation
import Metal

/// Original primary-world tree shader, original 48-byte vertex ABI,
/// original 80-byte placement ABI and immutable three-level batches.
/// A cell owns all its anchors exactly once; shared mesh/atlas are uploaded
/// once. No diagnostic color substitute or per-frame instance allocation.
final class V15PrimaryTreeGPU{
    struct Batch{
        let id:V8CellID
        let buffers:[MTLBuffer?]
        let groups:[[V15TreeGroup]]
        let sites:Int
        var bytes:Int{buffers.reduce(0){$0+V15MetalBufferCharge.bytes($1)}}
    }
    private let pipeline:MTLRenderPipelineState
    private let mesh:MTLBuffer
    private let atlas:MTLTexture
    private let types:[V15TreeTemplate]
    var bytes:Int{V15MetalBufferCharge.bytes(mesh)+atlas.allocatedSize}
    init(device:MTLDevice,library:MTLLibrary,depth:MTLPixelFormat,shared:V15TreeShared)throws{
        guard MemoryLayout<V15TreeInstance>.stride==80,
              let v=library.makeFunction(name:"nycV9TreeVertex"),
              let f=library.makeFunction(name:"nycV9TreeFragment") else{throw V15TreePack.Invalid.extent}
        let d=MTLRenderPipelineDescriptor()
        d.vertexFunction=v;d.fragmentFunction=f
        d.colorAttachments[0].pixelFormat = .rgba16Float
        d.depthAttachmentPixelFormat=depth
        pipeline=try device.makeRenderPipelineState(descriptor:d)
        guard let b=shared.mesh.withUnsafeBytes({p -> MTLBuffer? in
            guard let base=p.baseAddress else{return nil}
            return device.makeBuffer(bytes:base,length:p.count,options:.storageModeShared)
        }) else{throw V15TreePack.Invalid.budget}
        let desc=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rgba8Unorm,width:1024,height:1024,mipmapped:true)
        desc.storageMode = .shared;desc.usage=[.shaderRead]
        guard let t=device.makeTexture(descriptor:desc) else{throw V15TreePack.Invalid.budget}
        shared.atlas.withUnsafeBytes{p in
            for (level,mip) in shared.mips.enumerated(){
                t.replace(region:MTLRegionMake2D(0,0,mip.width,mip.width),mipmapLevel:level,
                          withBytes:p.baseAddress!.advanced(by:mip.offset),bytesPerRow:mip.width*4)
            }
        }
        mesh=b;atlas=t;types=shared.types
    }

    func prepare(_ cell:V15TreeCell,device:MTLDevice,limit:Int)throws->Batch{
        guard limit>=0,cell.chargedBytes<=limit else{throw V15TreePack.Invalid.budget}
        var buffers=[MTLBuffer?](),groups=[[V15TreeGroup]]()
        var used=0
        for lod in 0...2{
            let batch=cell.batch(lod:lod)
            groups.append(batch.groups)
            guard batch.instances.count==cell.sites.count else{throw V15TreePack.Invalid.site}
            if batch.instances.isEmpty{
                buffers.append(nil)
                continue
            }
            var end=0
            for g in batch.groups{
                guard types.indices.contains(g.type),g.first==end,g.count>0,
                      g.count<=batch.instances.count-end else{throw V15TreePack.Invalid.site}
                end+=g.count
            }
            guard end==batch.instances.count,
                  let b=batch.instances.withUnsafeBytes({p -> MTLBuffer? in
                      guard let base=p.baseAddress else{return nil}
                      return device.makeBuffer(bytes:base,length:p.count,options:.storageModeShared)
                  }) else{throw V15TreePack.Invalid.budget}
            used+=V15MetalBufferCharge.bytes(b)
            guard used<=limit else{throw V15TreePack.Invalid.budget}
            buffers.append(b)
        }
        return .init(id:cell.id,buffers:buffers,groups:groups,sites:cell.sites.count)
    }

    /// Draw last, so the tree atlas cannot replace the terrain's texture(1)
    /// for another ground submission. The environment/shadow/lamp uniforms
    /// are the existing primary-world uniforms supplied by the caller.
    func draw(_ batch:Batch,encoder:MTLRenderCommandEncoder,params:SIMD4<Float>,
              mode:SIMD4<Float>,time:Float)throws->(sites:Int,triangles:Int){
        let ox=Float(batch.id.x)*64,oz=Float(batch.id.z)*64
        let dx=max(0,max(ox-params.x,params.x-(ox+64)))
        let dz=max(0,max(oz-params.y,params.y-(oz+64)))
        let distance=hypot(dx,dz)
        let lod=distance<105 ? 0:distance<420 ? 1:2
        guard batch.sites>0 else{return (0,0)}
        guard let b=batch.buffers[lod],b.length==batch.sites*80 else{throw V15TreePack.Invalid.extent}
        var u=params,m=mode,t=time
        encoder.setRenderPipelineState(pipeline)
        encoder.setCullMode(.none)
        encoder.setVertexBytes(&u,length:16,index:1)
        encoder.setVertexBytes(&m,length:16,index:3)
        encoder.setVertexBytes(&t,length:4,index:4)
        encoder.setFragmentTexture(atlas,index:1)
        var triangles=0,sites=0
        for g in batch.groups[lod]{
            let template=types[g.type]
            encoder.setVertexBuffer(mesh,offset:template.offset,index:0)
            encoder.setVertexBuffer(b,offset:g.first*80,index:2)
            encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:template.vertices,instanceCount:g.count)
            triangles+=template.vertices/3*g.count
            sites+=g.count
        }
        guard sites==batch.sites else{throw V15TreePack.Invalid.site}
        return (sites,triangles)
    }
}
