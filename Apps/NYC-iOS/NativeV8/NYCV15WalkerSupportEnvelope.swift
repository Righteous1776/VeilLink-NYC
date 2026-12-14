import Foundation

/// Exact lower-envelope support for a convex blend of the original GPU
/// frame palettes. This is built offline from original indexed mesh data.
/// It is not a collision shape, terrain provider, or authoritative root.
enum V15WalkerSupportFault:Error,Equatable{
    case extent,identity,nonfinite,capacity,proof
}
struct V15WalkerSupportEnvelope:Equatable{
    static let maximumVertices=512
    let lod,frames,vertexCount,indexedVertexCount:Int
    let meshSHA256,paletteSHA256:String
    let candidates:[Int]
    /// Frame-major heights for the retained source vertices.
    let heights:[Float]
    let excludedMinimum:Float?
    let witness:Int
    let witnessMaximum:Float
    var bytes:Int{heights.count*4+candidates.count*4}
    func compatible(record:V15WalkerRecord)->Bool{
        guard lod==record.lod,frames==record.frames,vertexCount==record.vertices,
              meshSHA256==record.mesh.sha256,paletteSHA256==record.palette.sha256,
              indexedVertexCount>=candidates.count,indexedVertexCount<=vertexCount,
              (1...Self.maximumVertices).contains(candidates.count),
              Set(candidates).count==candidates.count,
              candidates==candidates.sorted(),candidates.allSatisfy({(0..<vertexCount).contains($0)}),
              heights.count==frames*candidates.count,
              heights.allSatisfy({$0.isFinite && abs($0)<=4}),
              candidates.contains(witness),witnessMaximum.isFinite else{return false}
        if let excludedMinimum{
            guard excludedMinimum.isFinite,excludedMinimum>witnessMaximum else{return false}
        }else if candidates.count != indexedVertexCount{return false}
        guard let column=candidates.firstIndex(of:witness) else{return false}
        let maximum=(0..<frames).map{heights[$0*candidates.count+column]}.max()
        return maximum==witnessMaximum
    }
    /// No omitted vertex can win: its lowest height over every source
    /// frame exceeds the maximum height of one retained witness vertex.
    /// The shader's four interpolation coefficients are non-negative and
    /// sum to one, so that ordering survives all admitted blends.
    func minimum(sample:V15WalkerSkinSample)throws->Float{
        let terms=try sample.terms(frames:frames)
        guard !candidates.isEmpty,heights.count==frames*candidates.count else{throw V15WalkerSupportFault.extent}
        var lowest=Float.infinity
        for i in candidates.indices{
            var value:Float=0
            for term in terms{
                value+=heights[term.frame*candidates.count+i]*term.weight
            }
            lowest=min(lowest,value)
        }
        guard lowest.isFinite else{throw V15WalkerSupportFault.nonfinite}
        return lowest
    }
    static func build(bank:V15WalkerSkinBank)throws->Self{
        let row=bank.record
        // Two bounded passes avoid allocating a full all-frame mesh cache.
        // Only actual indexed vertices may provide visible ground support.
        let referenced=Set(bank.indices.map(Int.init))
        guard !referenced.isEmpty else{throw V15WalkerSupportFault.extent}
        let ordered=referenced.sorted()
        var low=Array(repeating:Float.infinity,count:row.vertices)
        var high=Array(repeating:-Float.infinity,count:row.vertices)
        func frameSample(_ frame:Int)->V15WalkerSkinSample{
            let v=Float(frame)
            return .init(a:SIMD4(v,v,0,1),b:SIMD4(v,v,0,0))
        }
        for frame in 0..<row.frames{
            let sample=frameSample(frame)
            for vertex in ordered{
                let y=try bank.evaluated(vertex:vertex,sample:sample).position.y
                guard y.isFinite,abs(y)<=4 else{throw V15WalkerSupportFault.nonfinite}
                low[vertex]=min(low[vertex],y)
                high[vertex]=max(high[vertex],y)
            }
        }
        guard let witness=ordered.min(by:{high[$0]==high[$1] ? $0<$1:high[$0]<high[$1]})
        else{throw V15WalkerSupportFault.proof}
        let maximum=high[witness]
        // Conservative margin covers Float arithmetic differences.
        let retained=ordered.filter{low[$0]<=maximum+0.0001}
        guard !retained.isEmpty,retained.count<=maximumVertices else{throw V15WalkerSupportFault.capacity}
        let kept=Set(retained)
        let excluded=ordered.filter{!kept.contains($0)}.map{low[$0]}.min()
        var values=[Float]()
        values.reserveCapacity(row.frames*retained.count)
        for frame in 0..<row.frames{
            let sample=frameSample(frame)
            for vertex in retained{
                values.append(try bank.evaluated(vertex:vertex,sample:sample).position.y)
            }
        }
        let envelope=Self(lod:row.lod,frames:row.frames,vertexCount:row.vertices,indexedVertexCount:referenced.count,
            meshSHA256:row.mesh.sha256,paletteSHA256:row.palette.sha256,
            candidates:retained,heights:values,excludedMinimum:excluded,witness:witness,witnessMaximum:maximum)
        // Unreferenced vertices do not contribute to the source index draw.
        // If all indexed vertices are retained the complement is empty.
        guard envelope.compatible(record:row)
        else{throw V15WalkerSupportFault.proof}
        return envelope
    }
    struct Audit:Equatable{
        let samples:Int
        let maximumError:Float
        let minimumLegacyError,maximumLegacyError:Float
    }
    func audit(bank:V15WalkerSkinBank,samples:[V15WalkerSkinSample])throws->Audit{
        guard !samples.isEmpty,samples.count<=2048,
              meshSHA256==bank.record.mesh.sha256,paletteSHA256==bank.record.palette.sha256
        else{throw V15WalkerSupportFault.identity}
        let indices=Set(bank.indices.map(Int.init)).sorted()
        var error:Float=0,lo=Float.infinity,hi = -Float.infinity
        for sample in samples{
            var actual=Float.infinity
            for i in indices{
                actual=min(actual,try bank.evaluated(vertex:i,sample:sample).position.y)
            }
            let calculated=try minimum(sample:sample)
            let difference=abs(actual-calculated)
            guard difference<=0.0001 else{throw V15WalkerSupportFault.proof}
            error=max(error,difference)
            let legacy=actual-bank.record.floor((sample.a,sample.b))
            lo=min(lo,legacy);hi=max(hi,legacy)
        }
        return .init(samples:samples.count,maximumError:error,
            minimumLegacyError:lo,maximumLegacyError:hi)
    }
}
