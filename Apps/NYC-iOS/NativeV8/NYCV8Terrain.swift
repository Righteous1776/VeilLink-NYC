import Foundation
import Metal
import simd

/// Original outer land, bulkheads, ridge and special landmark triangles.
/// Rendering only: separate from the current Manhattan physics ground.
final class V8TerrainRenderer {
    private let store:V8LineStore
    private var demandCache=V15CoarseDemandCache()
    private var revisions=[V8CellID:String]()
    private struct PreparedCell {
        let key:V15MeshUploadKey
        let geometry,attributes,table,ids:MTLBuffer?
        let succeeded:Bool
    }
    private struct PreparedBatch {
        let epoch:UInt64
        let cells:[PreparedCell]
        let lease:V15PrimaryAllocationLease
    }
    private let worker=DispatchQueue(label:"nyc.v15.outer-terrain",qos:.userInitiated)
    private let mailbox=V15MassingMailbox<PreparedBatch>()
    private var preparedChunks:[V8LineChunk]?
    private(set) var uploadPending=false
    func close(){mailbox.close();preparedChunks=nil}
    func suspendCandidate(){preparedChunks=nil;_ = mailbox.take()}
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
    // Called by the render owner before any render encoder. Worker owns
    // immutable chunks only, never renderer dictionaries or live physics.
    func prepareCandidate(device:MTLDevice,params:SIMD4<Float>,pressure:UInt32,
                          epoch:UInt64,readHints:V15StreamReadHints,
                          reserveGPU:(Int)->(() -> Void)?,publish:()->Void)->Bool{
        preparedChunks=nil;uploadPending=false
        let demands=demandCache.demands(x:Double(params.x),z:Double(params.y),pressure:pressure)
        let snap=store.reconcile(demands,trim:pressure>=2,readHints:readHints)
        error=snap.error;cpuBytes=snap.bytes;pending=snap.pending
        opened=snap.opened;openFailure=snap.openFailure;activeReady=false
        expectedTriangles=snap.chunks.reduce(0){$0+$1.vertices.count/3}
        let current=Set(snap.chunks.map(\.id))
        buffers=buffers.filter{current.contains($0.key)}
        attributeBuffers=attributeBuffers.filter{current.contains($0.key)}
        revisions=revisions.filter{current.contains($0.key)}
        let changed=snap.chunks.filter{chunk in revisions[chunk.id].map{old in old != chunk.revision} == true}
        if !changed.isEmpty{
            for chunk in changed{
                buffers.removeValue(forKey:chunk.id);attributeBuffers.removeValue(forKey:chunk.id)
                revisions.removeValue(forKey:chunk.id)
            }
            materials.clear()
        }
        materials.retain(current)
        let items=snap.chunks.filter{!$0.vertices.isEmpty}.map{V15MeshUploadItem(layer:.ground,chunk:$0)}
        let byKey=Dictionary(uniqueKeysWithValues:items.map{($0.key,$0)})
        let wanted=Set(byKey.keys)
        if let reply=mailbox.take(){
            var rejected=false
            for cell in reply.cells where V15MeshUploadBatch.accepts(cell.key,epoch:reply.epoch,currentEpoch:epoch,wanted:wanted){
                guard cell.succeeded,let item=byKey[cell.key],let geometry=cell.geometry else{rejected=true;continue}
                if item.needsMaterial{
                    guard let table=cell.table,let ids=cell.ids,
                          materials.installCandidate(item.chunk,table:table,ids:ids) else{rejected=true;continue}
                }
                buffers[cell.key.id]=geometry;attributeBuffers[cell.key.id]=cell.attributes
                revisions[cell.key.id]=cell.key.revision
            }
            // Transfer actual residency while the worker lease still exists.
            publish()
            withExtendedLifetime(reply.lease){}
            if rejected{error="Outer terrain GPU allocation failed";return false}
        }
        let materialReady=Set(items.filter{$0.needsMaterial && materials.candidateReady($0.chunk)}.map{$0.chunk.id})
        let missing=items.filter{item in
            revisions[item.chunk.id] != item.chunk.revision ||
            buffers[item.chunk.id]==nil ||
            (!item.chunk.attributes.isEmpty && attributeBuffers[item.chunk.id]==nil) ||
            (item.needsMaterial && !materialReady.contains(item.chunk.id))
        }
        gpuBytes=trackedBuffers.reduce(0){$0+$1.length}
        if missing.isEmpty && V15TerrainUploadGate.ready(snap.chunks,installed:revisions,materialReady:materialReady){
            preparedChunks=snap.chunks;activeReady=snap.activeReady;return true
        }
        uploadPending=true
        if !mailbox.busy{
            let active=Set(demands.filter{$0.priority==1}.map(\.id))
            let batch=V15MeshUploadBatch.select(missing,physical:active)
            let needed=Set(batch.compactMap{$0.needsMaterial ? $0.chunk.materialRevision:nil})
            let existing=materials.candidateTables.filter{needed.contains($0.key)}
            let keys=Set(existing.keys.map{V15MeshTableKey(layer:.ground,revision:$0)})
            let charge=V15MeshUploadBatch.reservation(batch,residentTables:keys)+existing.values.reduce(0){$0+$1.length}
            guard !batch.isEmpty,let finish=reserveGPU(max(1,charge)) else{
                uploadPending=false;error="Outer terrain GPU allocation failed";return false
            }
            let lease=V15PrimaryAllocationLease(finish)
            let admitted=mailbox.start(on:worker){
                var results=[PreparedCell](),tables=existing
                for item in batch{
                    let chunk=item.chunk
                    let geometry=chunk.vertices.withUnsafeBufferPointer{ptr->MTLBuffer? in
                        guard let base=ptr.baseAddress else{return nil}
                        return device.makeBuffer(bytes:base,length:chunk.bytes,options:.storageModeShared)
                    }
                    var attributes:MTLBuffer?,table:MTLBuffer?,ids:MTLBuffer?
                    if !chunk.attributes.isEmpty{
                        attributes=chunk.attributes.withUnsafeBytes{raw->MTLBuffer? in
                            guard let base=raw.baseAddress else{return nil}
                            return device.makeBuffer(bytes:base,length:raw.count,options:.storageModeShared)
                        }
                    }
                    if item.needsMaterial,let revision=chunk.materialRevision,
                       chunk.materialIDs.count==chunk.vertices.count/3,!chunk.materialTable.isEmpty{
                        if tables[revision]==nil{
                            let values=chunk.materialTable.flatMap(V11MaterialGPU.encode)
                            tables[revision]=values.withUnsafeBufferPointer{ptr->MTLBuffer? in
                                guard let base=ptr.baseAddress else{return nil}
                                return device.makeBuffer(bytes:base,length:ptr.count*16,options:.storageModeShared)
                            }
                        }
                        table=tables[revision]
                        ids=chunk.materialIDs.withUnsafeBufferPointer{ptr->MTLBuffer? in
                            guard let base=ptr.baseAddress else{return nil}
                            return device.makeBuffer(bytes:base,length:item.materialIDBytes,options:.storageModeShared)
                        }
                    }
                    let ok=geometry != nil && (chunk.attributes.isEmpty || attributes != nil) &&
                        (!item.needsMaterial || (table != nil && ids != nil))
                    results.append(.init(key:item.key,geometry:ok ? geometry:nil,
                        attributes:ok ? attributes:nil,table:ok ? table:nil,ids:ok ? ids:nil,succeeded:ok))
                }
                return .init(epoch:epoch,cells:results,lease:lease)
            }
            if !admitted{uploadPending=false;error="Outer terrain GPU allocation failed"}
        }
        return false
    }

    func draw(device:MTLDevice,encoder:MTLRenderCommandEncoder,params:SIMD4<Float>,mode:SIMD4<Float>,pressure:UInt32,staticPipeline:MTLRenderPipelineState,attributePipeline:MTLRenderPipelineState,materialPipeline:MTLRenderPipelineState,reserveGPU:((Int)->(() -> Void)?)?=nil,
              readHints:V15StreamReadHints = .init(),candidate:Bool=false)->Int {
        let chunks:[V8LineChunk]
        if candidate{
            guard let prepared=preparedChunks else{activeReady=false;return 0}
            chunks=prepared;preparedChunks=nil
        }else{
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
        chunks=snap.chunks
        }
        var total=0
        libertyTriangles=0
        let diagnose=ProcessInfo.processInfo.arguments.contains("--nyc-v11-liberty-capture")
        func allocate(_ base:UnsafeRawPointer,_ bytes:Int)->MTLBuffer?{
            let finish:(() -> Void)?
            if let reserveGPU{guard let admitted=reserveGPU(bytes) else{return nil};finish=admitted}else{finish=nil}
            defer{finish?()}
            return device.makeBuffer(bytes:base,length:bytes,options:.storageModeShared)
        }
        for chunk in chunks where !chunk.vertices.isEmpty {
            if !candidate && buffers[chunk.id]==nil {
                buffers[chunk.id]=chunk.vertices.withUnsafeBufferPointer{ptr in
                    guard let p=ptr.baseAddress else{return nil}
                    return allocate(p,chunk.bytes)
                }
                if buffers[chunk.id]==nil {error="Outer terrain GPU allocation failed"}
            }
            guard let buffer=buffers[chunk.id] else{error="Outer terrain GPU allocation failed";continue}
            if !chunk.attributes.isEmpty {
                if !candidate && attributeBuffers[chunk.id]==nil{
                    attributeBuffers[chunk.id]=chunk.attributes.withUnsafeBytes{ (raw:UnsafeRawBufferPointer) in
                        guard let base=raw.baseAddress else{return nil}
                        return allocate(base,raw.count)
                    }
                }
                guard let a=attributeBuffers[chunk.id] else{error="Terrain attribute GPU allocation failed";continue}
                if !chunk.materialIDs.isEmpty {
                    let bound=candidate ? materials.bindCandidate(chunk,encoder:encoder):materials.bind(chunk,device:device,encoder:encoder,reserve:reserveGPU)
                    guard bound else{error="Terrain material GPU allocation failed";continue}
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
