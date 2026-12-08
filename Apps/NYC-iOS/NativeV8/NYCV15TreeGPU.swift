import Foundation
import Metal
import simd

/// Dedicated original-asset instancing adapter for the surveyed city.
/// Retains original mesh vertices, normals, foliage alpha atlas and LODs.
/// Lighting here is deliberately diagnostic, not V9 environment parity.
final class V15TreeGPU{
    struct Draw{
        let buffers:[MTLBuffer?]
        let groups:[[V15TreeGroup]]
        let sites:Int
    }
    private struct Uniform{
        let matrix:simd_float4x4
        let origin:SIMD4<Float>
    }
    let pipeline:MTLRenderPipelineState
    private let mesh:MTLBuffer
    private let atlas:MTLTexture
    private let types:[V15TreeTemplate]
    init(device:MTLDevice,library:MTLLibrary,shared:V15TreeShared,color:MTLPixelFormat,depth:MTLPixelFormat)throws{
        guard let v=library.makeFunction(name:"nycV15TreeVertex"),let f=library.makeFunction(name:"nycV15TreeFragment") else{
            throw V15TreePack.Invalid.extent
        }
        let p=MTLRenderPipelineDescriptor()
        p.vertexFunction=v;p.fragmentFunction=f;p.colorAttachments[0].pixelFormat=color;p.depthAttachmentPixelFormat=depth
        pipeline=try device.makeRenderPipelineState(descriptor:p)
        guard let b=shared.mesh.withUnsafeBytes({raw -> MTLBuffer? in
            guard let p=raw.baseAddress else{return nil}
            return device.makeBuffer(bytes:p,length:raw.count,options:.storageModeShared)
        }) else{throw V15TreePack.Invalid.budget}
        let desc=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rgba8Unorm,width:1024,height:1024,mipmapped:true)
        desc.storageMode = .shared;desc.usage=[.shaderRead]
        guard let tex=device.makeTexture(descriptor:desc) else{throw V15TreePack.Invalid.budget}
        shared.atlas.withUnsafeBytes{raw in
            for (level,m) in shared.mips.enumerated(){
                tex.replace(region:MTLRegionMake2D(0,0,m.width,m.width),mipmapLevel:level,
                            withBytes:raw.baseAddress!.advanced(by:m.offset),bytesPerRow:m.width*4)
            }
        }
        mesh=b;atlas=tex;types=shared.types
    }
    func prepare(_ cell:V15TreeCell,device:MTLDevice)->Draw?{
        var buffers=[MTLBuffer?](),groups=[[V15TreeGroup]]()
        for lod in 0...2{
            let batch=cell.batch(lod:lod)
            groups.append(batch.groups)
            if batch.instances.isEmpty{buffers.append(nil);continue}
            guard let b=batch.instances.withUnsafeBufferPointer({ptr -> MTLBuffer? in
                guard let p=ptr.baseAddress else{return nil}
                return device.makeBuffer(bytes:p,length:ptr.count*MemoryLayout<V15TreeInstance>.stride,options:.storageModeShared)
            }) else{return nil}
            buffers.append(b)
        }
        return Draw(buffers:buffers,groups:groups,sites:cell.sites.count)
    }
    func draw(_ draw:Draw,encoder:MTLRenderCommandEncoder,matrix:simd_float4x4,observer:SIMD3<Float>,id:V8CellID,time:Float)->Int{
        // Nearest point of the resident cell. Preserve detailed original
        // LOD near the player; use original medium/far templates beyond.
        let ox=Float(id.x)*64,oz=Float(id.z)*64
        let dx=max(0,max(ox-observer.x,observer.x-(ox+64)))
        let dz=max(0,max(oz-observer.z,observer.z-(oz+64)))
        let d=hypot(dx,dz)
        let lod=d<105 ? 0:d<420 ? 1:2
        guard let instances=draw.buffers[lod] else{return 0}
        var u=Uniform(matrix:matrix,origin:SIMD4(-observer.x,-observer.y,-observer.z,0))
        var t=time
        encoder.setRenderPipelineState(pipeline);encoder.setCullMode(.none)
        encoder.setVertexBytes(&u,length:MemoryLayout<Uniform>.stride,index:1)
        encoder.setVertexBytes(&t,length:4,index:4)
        encoder.setFragmentTexture(atlas,index:1)
        var triangles=0
        for g in draw.groups[lod]{
            let meshType=types[g.type]
            encoder.setVertexBuffer(mesh,offset:meshType.offset,index:0)
            encoder.setVertexBuffer(instances,offset:g.first*MemoryLayout<V15TreeInstance>.stride,index:2)
            encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:meshType.vertices,instanceCount:g.count)
            triangles+=meshType.vertices/3*g.count
        }
        return triangles
    }
}
