import Foundation
import Metal
import simd

/// Original outer land, bulkheads, ridge and special landmark triangles.
/// Rendering only: separate from the current Manhattan physics ground.
final class V8TerrainRenderer {
    private let store:V8LineStore
    private var buffers=[V8CellID:MTLBuffer]()
    private var attributeBuffers=[V8CellID:MTLBuffer]()
    private let materials=V11MaterialBinding()
    private(set) var error:String?
    private(set) var opened=false
    private(set) var openFailure:String?
    private(set) var cpuBytes=0
    private(set) var gpuBytes=0
    private(set) var pending=0
    init(directory:URL){store=V8LineStore(directory:directory,budget:24*1024*1024,kind:.terrain)}
    func draw(device:MTLDevice,encoder:MTLRenderCommandEncoder,params:SIMD4<Float>,mode:SIMD4<Float>,pressure:UInt32,staticPipeline:MTLRenderPipelineState,attributePipeline:MTLRenderPipelineState,materialPipeline:MTLRenderPipelineState)->Int {
        let cx=Int32(floor(Double(params.x)/256)),cz=Int32(floor(Double(params.y)/256))
        let radius=pressure>=2 ? 1:pressure==1 ? 3:4
        var demands=[V8LineStore.Demand]()
        for x in -radius...radius {for z in -radius...radius {
            let distance=max(abs(x),abs(z))
            demands.append(.init(id:V8CellID(x:cx+Int32(x),z:cz+Int32(z)),priority:distance<=1 ? 1:distance<=3 ? 2:3))
        }}
        let snap=store.reconcile(demands,trim:pressure>=2)
        error=snap.error;cpuBytes=snap.bytes;pending=snap.pending
        opened=snap.opened;openFailure=snap.openFailure
        let current=Set(snap.chunks.map(\.id))
        buffers=buffers.filter{current.contains($0.key)}
        attributeBuffers=attributeBuffers.filter{current.contains($0.key)}
        materials.retain(current)
        var total=0
        for chunk in snap.chunks where !chunk.vertices.isEmpty {
            if buffers[chunk.id]==nil {
                buffers[chunk.id]=chunk.vertices.withUnsafeBufferPointer{ptr in
                    guard let p=ptr.baseAddress else{return nil}
                    return device.makeBuffer(bytes:p,length:chunk.bytes,options:.storageModeShared)
                }
                if buffers[chunk.id]==nil {error="Outer terrain GPU allocation failed"}
            }
            guard let buffer=buffers[chunk.id] else{continue}
            if !chunk.attributes.isEmpty {
                if attributeBuffers[chunk.id]==nil{
                    attributeBuffers[chunk.id]=chunk.attributes.withUnsafeBytes{ (raw:UnsafeRawBufferPointer) in
                        guard let base=raw.baseAddress else{return nil}
                        return device.makeBuffer(bytes:base,length:raw.count,options:.storageModeShared)
                    }
                }
                guard let a=attributeBuffers[chunk.id] else{error="Terrain attribute GPU allocation failed";continue}
                if !chunk.materialIDs.isEmpty {
                    guard materials.bind(chunk,device:device,encoder:encoder) else{error="Terrain material GPU allocation failed";continue}
                    encoder.setRenderPipelineState(materialPipeline)
                }else{encoder.setRenderPipelineState(attributePipeline)}
                encoder.setVertexBuffer(a,offset:0,index:4)
            }else{encoder.setRenderPipelineState(staticPipeline)}
            var u=params,m=mode,origin=SIMD2<Float>(Float(chunk.id.x)*256,Float(chunk.id.z)*256)
            encoder.setVertexBuffer(buffer,offset:0,index:0)
            encoder.setVertexBytes(&u,length:16,index:1)
            encoder.setVertexBytes(&origin,length:8,index:2)
            encoder.setVertexBytes(&m,length:16,index:3)
            encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:chunk.vertices.count)
            total += chunk.vertices.count/3
        }
        gpuBytes=buffers.values.reduce(0){$0+$1.length}+attributeBuffers.values.reduce(0){$0+$1.length}+materials.bytes
        return total
    }
}
