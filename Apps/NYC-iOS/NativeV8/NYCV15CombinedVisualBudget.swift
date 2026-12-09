import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// Immutable modeled admission contract, distinct from actual allocation.
/// The bundle receipt is pinned by the diagnostic build workflow. Runtime
/// remains fail-closed when actual Metal/native bytes exceed the reservation.
final class V15CombinedVisualBudget {
    enum Invalid:Error,Equatable{case digest,manifest,cell,halo,transition,budget}
    static let completeRevision="bb35e394a71106fbab149810c341e348379b21506b9f53230c355f8c8f5e763d"
    static let faceRevision="ba0850c2aaa28836f53df7466ef1371364b88eb8d7edc473d0b76acbdeec5377"
    static let flatRevision="d42c70e1a5d56e378ff54a56b8f6336c555a0ca643dbfb1b110a7536949d0585"
    static let nativeRevision="53acc6e25ef0afa56ff409535b913ca95107b1083c993d56b5fbac0a9165651f"
    static let globalLimit=128*1024*1024
    static let requestLimit=20*1024*1024
    struct Cell:Decodable{
        let x,z:Int32
        let finalBytes,requestBytes,gpuBufferModel,nativeMeasured:Int
        let flatBufferModel,oldFlatBufferModel,gpuDifferenceBytes:Int
        let roadDecodePeak,legacyLayerPeak,nativeInstallPeak,flatDecodePeak:Int
        var id:V8CellID{.init(x:x,z:z)}
        var scratch:Int{requestBytes-finalBytes}
        var phases:[Int]{[roadDecodePeak,legacyLayerPeak,nativeInstallPeak,flatDecodePeak]}
    }
    struct Halo:Decodable{
        let x,z:Int32
        let status:String
        let residentBytes,scheduledPeakBytes:Int
        let loadOrder,requestHeldCells:[[Int32]]
        let reasons:[String]
        var id:V8CellID{.init(x:x,z:z)}
    }
    private struct Edge:Decodable{
        let source,target:[Int32]
        let retainedCells,retiredCells,newCells:Int
        let sourceBytes,targetBytes,retainedBytes,retiringBytes,unionBytes:Int
        let fenceFirstPeakBytes,overlapPeakBytes:Int
        let fenceFirstLoadOrder,overlapLoadOrder:[[Int32]]
        let oversizedNewCells:[[Int32]]
        let endpointReasons:[String]
        let fenceFirstWithinModel,overlapWithinModel:Bool
        let classification:String
    }
    private struct Scenario:Decodable{
        let alignmentBytes,keyAllowanceBytes:Int
        let combinedHalos,cellsWithinRequestModel,largestOverlapComponent:Int
        let cardinalOverlapEdges,diagonalOverlapEdges:Int
        let maximumCellFinal,maximumCellRequest,maximumHaloFinal,maximumHaloPeak:Int
        let cells:[Cell]
        let halos:[Halo]
        let edges:[Edge]
    }
    private struct Manifest:Decodable{
        let schema,status,sourceCompleteSHA256,sourceFlatSHA256,sourceFaceSHA256:String
        let sourceFaceReceiptSHA256,sourceNativeReceiptSHA256:String
        let residentBudgetBytes,requestBudgetBytes:Int
        let scenarios:[Scenario]
    }
    let revision:String
    let cells:[V8CellID:Cell]
    let halos:[V8CellID:Halo]
    let maximumHaloAnyOrder:Int
    let maximumRequest:Int
    let maximumOverlapPeak:Int
    let route:[V8CellID]

    static func validHash(_ value:String)->Bool{
        value.utf8.count==64 && value.utf8.allSatisfy{(48...57).contains($0)||(97...102).contains($0)}
    }
    static func check(_ data:Data,_ expected:String)->Bool{
        #if canImport(CryptoKit)
        return SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()==expected
        #else
        return false
        #endif
    }
    static func read(_ url:URL,limit:Int)throws->Data{
        guard let n=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize,
              n>0,n<=limit else{throw Invalid.manifest}
        let data=try Data(contentsOf:url)
        guard data.count==n else{throw Invalid.manifest}
        return data
    }
    static func demand(_ id:V8CellID)->Set<V8CellID>{
        guard (-3...3).contains(id.x),(-3...3).contains(id.z) else{return []}
        var result=Set<V8CellID>()
        for z in -1...1{for x in -1...1{
            result.insert(.init(x:id.x+Int32(x),z:id.z+Int32(z)))
        }}
        return result
    }
    static func id(_ array:[Int32])throws->V8CellID{
        guard array.count==2 else{throw Invalid.halo}
        return .init(x:array[0],z:array[1])
    }
    static func order(_ a:V8CellID,_ b:V8CellID)->Bool{
        a.x==b.x ? a.z<b.z:a.x<b.x
    }
    static func schedule(_ ids:Set<V8CellID>,cells:[V8CellID:Cell],retained:Int=0)throws->(Int,Int,[V8CellID]){
        guard retained>=0,ids.allSatisfy({cells[$0] != nil}) else{throw Invalid.cell}
        let order=ids.sorted{
            let a=cells[$0]!.scratch,b=cells[$1]!.scratch
            return a==b ? Self.order($0,$1):a>b
        }
        var resident=retained,peak=retained
        for id in order{
            let c=cells[id]!
            peak=max(peak,resident+c.requestBytes)
            resident+=c.finalBytes
        }
        return (resident,peak,order)
    }
    private static func validateCell(_ c:Cell)throws{
        guard (-4...4).contains(c.x),(-4...4).contains(c.z),
              c.finalBytes>0,c.finalBytes<=c.requestBytes,c.requestBytes<=requestLimit,
              c.gpuBufferModel>0,c.gpuBufferModel<=c.finalBytes,
              c.nativeMeasured>0,c.nativeMeasured<=c.finalBytes,
              c.gpuBufferModel+c.nativeMeasured==c.finalBytes,
              c.flatBufferModel>=0,c.flatBufferModel<=c.gpuBufferModel,
              c.oldFlatBufferModel>=0,c.oldFlatBufferModel<=requestLimit,
              c.gpuDifferenceBytes==c.flatBufferModel-c.oldFlatBufferModel,
              c.phases.allSatisfy({$0>0 && $0<=c.requestBytes}),
              max(c.finalBytes,c.phases.max()!)==c.requestBytes else{throw Invalid.cell}
    }
    private static func validateHalo(_ h:Halo,cells:[V8CellID:Cell])throws->Int{
        let demand=demand(h.id)
        guard demand.count==9,h.status=="within-model",h.requestHeldCells.isEmpty,
              h.reasons.isEmpty else{throw Invalid.halo}
        let (final,peak,order)=try schedule(demand,cells:cells)
        let receipt=try h.loadOrder.map{id in try Self.id(id)}
        guard h.residentBytes==final,h.scheduledPeakBytes==peak,receipt==order,peak<=globalLimit else{throw Invalid.halo}
        // Existing runtime has a fixed deterministic cell order, not the
        // modeled optimal order. Validate a stronger order-independent cap.
        let any=final+demand.map{cells[$0]!.scratch}.max()!
        guard any<=globalLimit else{throw Invalid.budget}
        return any
    }
    private struct Directed:Hashable{let a,b:V8CellID}
    private static func validateEdge(_ e:Edge,cells:[V8CellID:Cell],halos:[V8CellID:Halo])throws->(Directed,Int,Bool){
        let a=try id(e.source),b=try id(e.target)
        guard halos[a] != nil,halos[b] != nil,a != b,
              abs(a.x-b.x)<=1,abs(a.z-b.z)<=1 else{throw Invalid.transition}
        let source=demand(a),target=demand(b)
        let keep=source.intersection(target),retire=source.subtracting(target),load=target.subtracting(source)
        func bytes(_ ids:Set<V8CellID>)->Int{ids.reduce(0){$0+cells[$1]!.finalBytes}}
        let old=bytes(source),new=bytes(target),retained=bytes(keep)
        let (f,p,order)=try schedule(load,cells:cells,retained:retained)
        let (u,q,overlap)=try schedule(load,cells:cells,retained:old)
        let fence=max(old,p),overlapPeak=max(old,q)
        let receipt=try e.fenceFirstLoadOrder.map{id in try Self.id(id)}
        let overlapReceipt=try e.overlapLoadOrder.map{id in try Self.id(id)}
        guard f==new,u==bytes(source.union(target)),
              e.retainedCells==keep.count,e.retiredCells==retire.count,e.newCells==load.count,
              e.sourceBytes==old,e.targetBytes==new,e.retainedBytes==retained,
              e.retiringBytes==bytes(retire),e.unionBytes==u,
              e.fenceFirstPeakBytes==fence,e.overlapPeakBytes==overlapPeak,
              receipt==order,overlapReceipt==overlap,
              e.oversizedNewCells.isEmpty,e.endpointReasons.isEmpty,
              e.fenceFirstWithinModel,e.overlapWithinModel,e.classification=="overlap-within-model",
              overlapPeak<=globalLimit else{throw Invalid.transition}
        return (.init(a:a,b:b),overlapPeak,a.x==b.x || a.z==b.z)
    }
    init(data:Data,expectedRevision:String,verify:((Data,String)->Bool)?=nil)throws{
        guard data.count<=8*1024*1024,Self.validHash(expectedRevision),
              (verify ?? Self.check)(data,expectedRevision) else{throw Invalid.digest}
        let m=try JSONDecoder().decode(Manifest.self,from:data)
        guard m.schema=="nyc-v15-combined-visual-residency.v1",m.status=="diagnostic-only",
              m.sourceCompleteSHA256==Self.completeRevision,m.sourceFlatSHA256==Self.flatRevision,
              m.sourceFaceSHA256==Self.faceRevision,m.sourceNativeReceiptSHA256==Self.nativeRevision,
              Self.validHash(m.sourceFaceReceiptSHA256),m.residentBudgetBytes==Self.globalLimit,
              m.requestBudgetBytes==Self.requestLimit,m.scenarios.count==9 else{throw Invalid.manifest}
        var identities=Set<String>(),native:[V8CellID:Int]?
        var selected:[V8CellID:Cell]?,selectedHalos:[V8CellID:Halo]?
        var selectedAny=0,selectedRequest=0,selectedOverlap=0
        for s in m.scenarios{
            guard [4096,16384,65536].contains(s.alignmentBytes),[64,96,128].contains(s.keyAllowanceBytes),
                  identities.insert("\(s.alignmentBytes):\(s.keyAllowanceBytes)").inserted,
                  s.cells.count==81,s.halos.count==49,s.edges.count==312,s.combinedHalos==49,
                  s.cellsWithinRequestModel==81,s.largestOverlapComponent==49,
                  s.cardinalOverlapEdges==168,s.diagonalOverlapEdges==144 else{throw Invalid.manifest}
            var cells=[V8CellID:Cell]()
            for c in s.cells{
                try Self.validateCell(c)
                guard cells.updateValue(c,forKey:c.id)==nil else{throw Invalid.cell}
            }
            let allocations=cells.mapValues(\.nativeMeasured)
            if let native{guard native==allocations else{throw Invalid.cell}}
            else{native=allocations}
            var halos=[V8CellID:Halo](),any=0
            for h in s.halos{
                any=max(any,try Self.validateHalo(h,cells:cells))
                guard halos.updateValue(h,forKey:h.id)==nil else{throw Invalid.halo}
            }
            guard cells.values.map(\.finalBytes).max()==s.maximumCellFinal,
                  cells.values.map(\.requestBytes).max()==s.maximumCellRequest,
                  halos.values.map(\.residentBytes).max()==s.maximumHaloFinal,
                  halos.values.map(\.scheduledPeakBytes).max()==s.maximumHaloPeak else{throw Invalid.manifest}
            var edges=Set<Directed>(),cardinal=0,diagonal=0,overlap=0
            for e in s.edges{
                let (key,peak,straight)=try Self.validateEdge(e,cells:cells,halos:halos)
                guard edges.insert(key).inserted else{throw Invalid.transition}
                if straight{cardinal+=1}else{diagonal+=1}
                overlap=max(overlap,peak)
            }
            guard cardinal==168,diagonal==144 else{throw Invalid.transition}
            if s.alignmentBytes==65536 && s.keyAllowanceBytes==128{
                selected=cells;selectedHalos=halos;selectedAny=any
                selectedRequest=s.maximumCellRequest;selectedOverlap=overlap
            }
        }
        guard let selected,let selectedHalos else{throw Invalid.manifest}
        var route=[V8CellID]()
        // Walk the full seven-by-seven center grid without skipping edges.
        for z in Int32(-3)...3{
            let xs=Array(Int32(-3)...3)
            for x in (z+3)%2==0 ? xs:Array(xs.reversed()){
                route.append(.init(x:x,z:z))
            }
        }
        guard Set(route).count==49,route.allSatisfy({selectedHalos[$0] != nil}) else{throw Invalid.halo}
        self.cells=selected;halos=selectedHalos;revision=expectedRevision
        maximumHaloAnyOrder=selectedAny;maximumRequest=selectedRequest;maximumOverlapPeak=selectedOverlap
        self.route=route
    }
    convenience init(root:URL)throws{
        let data=try Self.read(root.appendingPathComponent("receipt.json"),limit:8*1024*1024)
        let pin=try Self.read(root.appendingPathComponent("receipt.sha256"),limit:128)
        guard let text=String(data:pin,encoding:.utf8) else{throw Invalid.digest}
        try self.init(data:data,expectedRevision:text.trimmingCharacters(in:.whitespacesAndNewlines))
    }
}
