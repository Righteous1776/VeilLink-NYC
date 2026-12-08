import Foundation
import Metal
import simd

/// Upload ownership transfers to Metal. This object retains no decoded
/// Swift Data or expanded triangle list. No production material migration.
final class V15IndexedRoadGPU{
    struct Page{
        let positions,attributes,indices,materials:MTLBuffer
        let triangles:Int
        var allocatedBytes:Int{
            positions.allocatedSize+attributes.allocatedSize+indices.allocatedSize+materials.allocatedSize
        }
    }
    struct Uniform{
        var matrix:simd_float4x4
    }
    enum Invalid:Error{case pipeline,allocation,budget}
    let pages:[Page]
    let pipeline:MTLRenderPipelineState
    let triangles:Int
    var allocatedBytes:Int{pages.reduce(0){$0+$1.allocatedBytes}}
    init(cell:V15IndexedRoadCell,device:MTLDevice,color:MTLPixelFormat,depth:MTLPixelFormat,limit:Int)throws{
        guard limit>0,let library=device.makeDefaultLibrary(),
              let v=library.makeFunction(name:"nycV15IndexedRoadVertex"),
              let f=library.makeFunction(name:"nycV15IndexedRoadFragment") else{throw Invalid.pipeline}
        let d=MTLRenderPipelineDescriptor()
        d.vertexFunction=v;d.fragmentFunction=f
        d.colorAttachments[0].pixelFormat=color;d.depthAttachmentPixelFormat=depth
        pipeline=try device.makeRenderPipelineState(descriptor:d)
        func upload(_ bytes:Data)throws->MTLBuffer{
            guard !bytes.isEmpty,let b=bytes.withUnsafeBytes({p -> MTLBuffer? in
                guard let base=p.baseAddress else{return nil}
                return device.makeBuffer(bytes:base,length:p.count,options:.storageModeShared)
            }) else{throw Invalid.allocation}
            return b
        }
        var rows=[Page](),charge=0
        for p in cell.pages{
            let row=try Page(positions:upload(p.positions),attributes:upload(p.attributes),
                             indices:upload(p.indices),materials:upload(p.materials),triangles:p.triangles)
            guard row.allocatedBytes<=limit-charge else{throw Invalid.budget}
            charge+=row.allocatedBytes;rows.append(row)
        }
        guard !rows.isEmpty,rows.reduce(0,{$0+$1.triangles})==cell.triangles else{throw Invalid.allocation}
        pages=rows;triangles=cell.triangles
    }
    func draw(encoder:MTLRenderCommandEncoder,matrix:simd_float4x4){
        var u=Uniform(matrix:matrix)
        encoder.setRenderPipelineState(pipeline)
        encoder.setCullMode(.none)
        encoder.setVertexBytes(&u,length:MemoryLayout<Uniform>.stride,index:1)
        for p in pages{
            encoder.setVertexBuffer(p.positions,offset:0,index:0)
            encoder.setVertexBuffer(p.attributes,offset:0,index:2)
            // Keep the exact per-primitive IDs available for the future
            // original material shader; current diagnostic uses legacy RGB.
            encoder.setFragmentBuffer(p.materials,offset:0,index:0)
            encoder.drawIndexedPrimitives(type:.triangle,indexCount:p.triangles*3,indexType:.uint16,indexBuffer:p.indices,indexBufferOffset:0)
        }
    }
}
