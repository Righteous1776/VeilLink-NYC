import Foundation
import Metal

/// Uses the existing nycV15GroundPilotVertex/Fragment functions. Metal's
/// indexed draw presents the same float4 records in original corner order.
/// The pipeline and cell transforms are supplied by the existing owner.
final class V15FlatLayerGPU{
    enum Invalid:Error{case allocation,budget,extent}
    let vertices,indices:MTLBuffer?
    let triangles:Int
    let mode:V15FlatLayer.Mode
    let id:V8CellID
    let kind:V15FlatLayer.Kind
    var bytes:Int{V15MetalBufferCharge.bytes(vertices)+V15MetalBufferCharge.bytes(indices)}

    init(layer:V15FlatLayer,device:MTLDevice,limit:Int)throws{
        guard limit>=0,layer.renderBytes<=limit else{throw Invalid.budget}
        triangles=layer.triangles;mode=layer.mode;id=layer.id;kind=layer.kind
        func upload(_ data:Data)throws->MTLBuffer?{
            guard !data.isEmpty else{return nil}
            guard let b=data.withUnsafeBytes({p -> MTLBuffer? in
                guard let base=p.baseAddress else{return nil}
                return device.makeBuffer(bytes:base,length:p.count,options:.storageModeShared)
            }) else{throw Invalid.allocation}
            return b
        }
        vertices=try upload(layer.vertices)
        indices=try upload(layer.indices)
        guard bytes<=limit else{throw Invalid.budget}
        if triangles==0{
            guard vertices==nil,indices==nil else{throw Invalid.extent}
        }else{
            guard vertices != nil,(mode == .raw)==(indices==nil) else{throw Invalid.extent}
        }
    }
    /// Draw only authenticated triangle ordinals without expanding or
    /// uploading a second visual stream. Indexed offsets are byte offsets.
    func draw(encoder:MTLRenderCommandEncoder,spans:[V15PrimaryOwnership.Span])throws->Int{
        let count=try V15PrimaryOwnership.count(spans,limit:triangles)
        guard count>0 else{return 0}
        guard let vertices else{throw Invalid.extent}
        encoder.setVertexBuffer(vertices,offset:0,index:0)
        if let indices{
            let size=mode == .index16 ? 2:4
            for span in spans{
                encoder.drawIndexedPrimitives(type:.triangle,indexCount:span.count*3,
                    indexType:mode == .index16 ? .uint16:.uint32,indexBuffer:indices,indexBufferOffset:span.first*3*size)
            }
        }else{
            for span in spans{encoder.drawPrimitives(type:.triangle,vertexStart:span.first*3,vertexCount:span.count*3)}
        }
        return count
    }
    func draw(encoder:MTLRenderCommandEncoder){
        guard triangles>0,let vertices else{return}
        encoder.setVertexBuffer(vertices,offset:0,index:0)
        if let indices{
            encoder.drawIndexedPrimitives(type:.triangle,indexCount:triangles*3,
                indexType:mode == .index16 ? .uint16:.uint32,indexBuffer:indices,indexBufferOffset:0)
        }else{
            encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:triangles*3)
        }
    }
}
