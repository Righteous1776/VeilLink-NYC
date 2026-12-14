import Foundation
import Metal
import simd

/// Opt-in GPU candidate. No production selection, geometry simplification
/// or native contact installation. Staging ownership is all-or-nothing.
final class V15FaceRoadGPU {
    struct Page{
        let vertices,indices,faces,materials:MTLBuffer
        let triangles:Int
        var allocatedBytes:Int{
            V15MetalBufferCharge.bytes(vertices) + V15MetalBufferCharge.bytes(indices) +
                V15MetalBufferCharge.bytes(faces) + V15MetalBufferCharge.bytes(materials)
        }
    }
    private struct Uniform{
        var matrix:simd_float4x4
    }
    enum Invalid:Error{case pipeline,allocation,budget,receipt}
    let pages:[Page]
    let receipt:V15FaceRoadReceipt
    let pipeline:MTLRenderPipelineState
    let allocatedBytes:Int
    private var derivedContact:Data?
    func takeDerivedContact()->Data?{let value=derivedContact;derivedContact=nil;return value}

    init(pack:V15FaceRoadPack,id:V8CellID,device:MTLDevice,
         color:MTLPixelFormat,depth:MTLPixelFormat,limit:Int,deriveContact:Bool=false)throws{
        guard limit>0,let library=device.makeDefaultLibrary(),
              let v=library.makeFunction(name:"nycV15FaceRoadVertex"),
              let f=library.makeFunction(name:"nycV15FaceRoadFragment") else{throw Invalid.pipeline}
        let descriptor=MTLRenderPipelineDescriptor()
        descriptor.vertexFunction=v;descriptor.fragmentFunction=f
        descriptor.colorAttachments[0].pixelFormat=color
        descriptor.depthAttachmentPixelFormat=depth
        let state=try device.makeRenderPipelineState(descriptor:descriptor)
        var staged=[Page](),charge=0
        func upload(_ data:Data)throws->MTLBuffer{
            guard !data.isEmpty,let b=data.withUnsafeBytes({raw -> MTLBuffer? in
                guard let address=raw.baseAddress else{return nil}
                return device.makeBuffer(bytes:address,length:raw.count,options:.storageModeShared)
            }) else{throw Invalid.allocation}
            return b
        }
        // The exact source geometry and contact hashes are verified while
        // pages are streamed. A late failure drops every staged buffer.
        let receive:(V15FaceRoadPage)throws->Void={p in
            guard p.bytes<=limit-charge else{throw Invalid.budget}
            let page=try Page(vertices:upload(p.vertices),indices:upload(p.indices),
                faces:upload(p.faces),materials:upload(p.materials),triangles:p.triangles)
            guard page.allocatedBytes<=limit-charge else{throw Invalid.budget}
            charge+=page.allocatedBytes;staged.append(page)
        }
        let verified:V15FaceRoadReceipt?
        if deriveContact{
            let result=try pack.deriveContact(id,receive:receive)
            verified=result?.receipt;derivedContact=result?.bytes
        }else{
            verified=try pack.visit(id,receive);derivedContact=nil
        }
        guard let r=verified,r.id==id,!staged.isEmpty,r.pageCount==staged.count,
              r.triangles==staged.reduce(0,{$0+$1.triangles}) else{throw Invalid.receipt}
        pipeline=state;receipt=r;pages=staged;allocatedBytes=charge
    }

    /// Adopt pages after the expanded reader has verified the entire
    /// geometry/contact receipt. No duplicate decoding or GPU upload.
    init(verified receipt:V15FaceRoadReceipt,pages:[Page],
         diagnosticPipeline:MTLRenderPipelineState,limit:Int)throws{
        guard limit>0,!pages.isEmpty,receipt.pageCount==pages.count,
              receipt.triangles==pages.reduce(0,{$0+$1.triangles}) else{throw Invalid.receipt}
        var charge=0
        for p in pages{
            guard p.triangles>0,p.vertices.length>0,p.vertices.length%20==0,
                  p.indices.length==p.triangles*6,p.faces.length==p.triangles*8,
                  p.materials.length==p.triangles*2,p.allocatedBytes<=limit-charge
            else{throw Invalid.receipt}
            charge+=p.allocatedBytes
        }
        self.receipt=receipt;self.pages=pages;pipeline=diagnosticPipeline
        allocatedBytes=charge;derivedContact=nil
    }

    func draw(encoder:MTLRenderCommandEncoder,matrix:simd_float4x4){
        var uniform=Uniform(matrix:matrix)
        encoder.setRenderPipelineState(pipeline)
        encoder.setCullMode(.none)
        encoder.setVertexBytes(&uniform,length:MemoryLayout<Uniform>.stride,index:1)
        for p in pages{
            encoder.setVertexBuffer(p.vertices,offset:0,index:0)
            encoder.setVertexBuffer(p.indices,offset:0,index:2)
            encoder.setVertexBuffer(p.faces,offset:0,index:3)
            // Keep the original per-triangle material IDs available.
            encoder.setFragmentBuffer(p.materials,offset:0,index:0)
            // Manual vertex gather reconstructs exact per-face attributes
            // without requiring a fragment primitive ID capability.
            encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:p.triangles*3)
        }
    }
}
