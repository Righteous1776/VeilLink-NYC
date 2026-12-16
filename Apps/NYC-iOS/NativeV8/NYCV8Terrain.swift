import Foundation
import Metal
import simd

/// Original outer land, bulkheads, ridge and special landmark triangles.
/// Rendering only: separate from the current Manhattan physics ground.
final class V8TerrainRenderer {
    private let store:V8LineStore
    private var demandCache=V15CoarseDemandCache()
    private var revisions=[V8CellID:String]()
    var trackedBuffers:[MTLBuffer]{Array(buffers.values)+Array(attributeBuffers.values)+materials.trackedBuffers}
    private var buffers=[V8CellID:MTLBuffer]()
    private var attributeBuffers=[V8CellID:MTLBuffer]()
    private let materials=V11MaterialBinding()
    private(set) var error:String?
    private(set) var opened=false
    private(set) var openFailure:String?
    private(set) var cpuBytes=0
    private(set) var gpuBytes=0
    private(set) var pending=0
    private(set) var libertyTriangles=0
    private(set) var activeReady=false
    private(set) var expectedTriangles=0
    init(directory:URL,reserve:((Int)->V8StreamPermit?)?=nil){store=V8LineStore(directory:directory,budget:24*1024*1024,kind:.terrain,reserve:reserve)}
    func draw(device:MTLDevice,encoder:MTLRenderCommandEncoder,params:SIMD4<Float>,mode:SIMD4<Float>,pressure:UInt32,staticPipeline:MTLRenderPipelineState,attributePipeline:MTLRenderPipelineState,materialPipeline:MTLRenderPipelineState,reserveGPU:((Int)->(() -> Void)?)?=nil,
              readHints:V15StreamReadHints = .init())->Int {
        let demands=demandCache.demands(x:Double(params.x),z:Double(params.y),pressure:pressure)
        let snap=store.reconcile(demands,trim:pressure>=2,readHints:readHints)
        error=snap.error;cpuBytes=snap.bytes;pending=snap.pending
        opened=snap.opened;openFailure=snap.openFailure;activeReady=snap.activeReady
        expectedTriangles=snap.chunks.reduce(0){$0+$1.vertices.count/3}
        let current=Set(snap.chunks.map(\.id))
        buffers=buffers.filter{current.contains($0.key)}
        attributeBuffers=attributeBuffers.filter{current.contains($0.key)}
        revisions=revisions.filter{current.contains($0.key)}
        let changed=snap.chunks.filter{chunk in revisions[chunk.id].map{$0 != chunk.revision} == true}
        if !changed.isEmpty{
            for chunk in changed{buffers.removeValue(forKey:chunk.id);attributeBuffers.removeValue(forKey:chunk.id);revisions.removeValue(forKey:chunk.id)}
            materials.clear()
        }
        materials.retain(current)
        var total=0
        libertyTriangles=0
        let diagnose=ProcessInfo.processInfo.arguments.contains("--nyc-v11-liberty-capture")
        func allocate(_ base:UnsafeRawPointer,_ bytes:Int)->MTLBuffer?{
            let finish:(() -> Void)?
            if let reserveGPU{guard let admitted=reserveGPU(bytes) else{return nil};finish=admitted}else{finish=nil}
            defer{finish?()}
            return device.makeBuffer(bytes:base,length:bytes,options:.storageModeShared)
        }
        for chunk in snap.chunks where !chunk.vertices.isEmpty {
            if buffers[chunk.id]==nil {
                buffers[chunk.id]=chunk.vertices.withUnsafeBufferPointer{ptr in
                    guard let p=ptr.baseAddress else{return nil}
                    return allocate(p,chunk.bytes)
                }
                if buffers[chunk.id]==nil {error="Outer terrain GPU allocation failed"}
            }
            guard let buffer=buffers[chunk.id] else{continue}
            if !chunk.attributes.isEmpty {
                if attributeBuffers[chunk.id]==nil{
                    attributeBuffers[chunk.id]=chunk.attributes.withUnsafeBytes{ (raw:UnsafeRawBufferPointer) in
                        guard let base=raw.baseAddress else{return nil}
                        return allocate(base,raw.count)
                    }
                }
                guard let a=attributeBuffers[chunk.id] else{error="Terrain attribute GPU allocation failed";continue}
                if !chunk.materialIDs.isEmpty {
                    guard materials.bind(chunk,device:device,encoder:encoder,reserve:reserveGPU) else{error="Terrain material GPU allocation failed";continue}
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
            revisions[chunk.id]=chunk.revision
            total += chunk.vertices.count/3
            if diagnose && chunk.id.x == -5 && chunk.id.z == 34 {
                // Only count drawn landmark surface materials inside its
                // original world bounds, not the surrounding island/sea.
                for j in chunk.materialIDs.indices {
                    guard let m=chunk.material(forTriangle:j),[UInt32(0x6b9e8c),0x9e9482,0x4d5257,0xd9a54a,0xffb84d].contains(m.baseRGB) else{continue}
                    let q=chunk.vertices[j*3]
                    let x=q.x+Float(chunk.id.x)*256,z=q.z+Float(chunk.id.z)*256
                    if x >= -1264 && x <= -1209 && z >= 8816 && z <= 8871 && q.y >= 0.55 && q.y <= 91 {libertyTriangles+=1}
                }
            }
        }
        gpuBytes=buffers.values.reduce(0){$0+$1.length}+attributeBuffers.values.reduce(0){$0+$1.length}+materials.bytes
        return total
    }
}
