import Metal
import Foundation

/// One immutable descriptor table per pack; per-cell ID buffers follow the
/// geometry residency set. No per-triangle draw calls or material sorting.
final class V11MaterialBinding {
    private var table:MTLBuffer?
    private var ids=[V8CellID:MTLBuffer]()
    // Candidate path publishes a complete immutable cell binding only.
    private struct PreparedCell{let revision,tableRevision:String;let ids:MTLBuffer}
    private var prepared=[V8CellID:PreparedCell]()
    private var preparedTables=[String:MTLBuffer]()
    var candidateTables:[String:MTLBuffer]{preparedTables}
    func candidateReady(_ chunk:V8LineChunk)->Bool{
        guard let key=chunk.materialRevision,let cell=prepared[chunk.id] else{return false}
        return cell.revision==chunk.revision && cell.tableRevision==key && preparedTables[key] != nil
    }
    func installCandidate(_ chunk:V8LineChunk,table buffer:MTLBuffer,ids indices:MTLBuffer)->Bool{
        guard let key=chunk.materialRevision,!chunk.materialIDs.isEmpty,
              chunk.materialIDs.count==chunk.vertices.count/3,
              buffer.length==chunk.materialTable.count*V11MaterialGPU.vectorsPerMaterial*16,
              indices.length==chunk.materialIDs.count*2 else{return false}
        preparedTables[key]=buffer
        prepared[chunk.id] = .init(revision:chunk.revision,tableRevision:key,ids:indices)
        return true
    }
    func bindCandidate(_ chunk:V8LineChunk,encoder:MTLRenderCommandEncoder)->Bool{
        guard candidateReady(chunk),let cell=prepared[chunk.id],let buffer=preparedTables[cell.tableRevision] else{return false}
        encoder.setVertexBuffer(cell.ids,offset:0,index:5)
        encoder.setFragmentBuffer(buffer,offset:0,index:8)
        return true
    }
    var bytes:Int{trackedBuffers.reduce(0){$0+$1.length}}
    var trackedBuffers:[MTLBuffer]{Array(ids.values)+(table.map{[$0]} ?? [])+prepared.values.map(\.ids)+Array(preparedTables.values)}
    func clear(){table=nil;ids.removeAll();prepared.removeAll();preparedTables.removeAll()}
    func retain(_ cells:Set<V8CellID>){
        ids=ids.filter{cells.contains($0.key)}
        prepared=prepared.filter{cells.contains($0.key)}
        let used=Set(prepared.values.map(\.tableRevision))
        preparedTables=preparedTables.filter{used.contains($0.key)}
    }
    func prepare(_ chunk:V8LineChunk,device:MTLDevice,reserve:((Int)->(() -> Void)?)?=nil)->Bool{
        guard !chunk.materialIDs.isEmpty,chunk.materialIDs.count==chunk.vertices.count/3,!chunk.materialTable.isEmpty else{return false}
        if table==nil {
            let bytes=chunk.materialTable.count*V11MaterialGPU.vectorsPerMaterial*16
            let finish:(() -> Void)?
            // Include the temporary CPU packing buffer as well as the GPU buffer.
            if let reserve{guard let admitted=reserve(bytes*2) else{return false};finish=admitted}else{finish=nil}
            defer{finish?()}
            let values=chunk.materialTable.flatMap(V11MaterialGPU.encode)
            table=values.withUnsafeBufferPointer{ptr in
                guard let base=ptr.baseAddress else{return nil}
                return device.makeBuffer(bytes:base,length:ptr.count*16,options:.storageModeShared)
            }
        }
        guard table != nil else{return false}
        if ids[chunk.id]==nil {
            let finish:(() -> Void)?
            if let reserve{guard let admitted=reserve(chunk.materialIDs.count*2) else{return false};finish=admitted}else{finish=nil}
            defer{finish?()}
            ids[chunk.id]=chunk.materialIDs.withUnsafeBufferPointer{ptr in
                guard let base=ptr.baseAddress else{return nil}
                return device.makeBuffer(bytes:base,length:ptr.count*2,options:.storageModeShared)
            }
        }
        return table != nil && ids[chunk.id] != nil
    }
    func bind(_ chunk:V8LineChunk,device:MTLDevice,encoder:MTLRenderCommandEncoder,reserve:((Int)->(() -> Void)?)?=nil)->Bool{
        guard prepare(chunk,device:device,reserve:reserve),let table,let id=ids[chunk.id] else{return false}
        encoder.setVertexBuffer(id,offset:0,index:5)
        encoder.setFragmentBuffer(table,offset:0,index:8)
        return true
    }
}
