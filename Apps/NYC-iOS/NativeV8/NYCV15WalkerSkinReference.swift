import Foundation

/// Exact indexed skinning reference for the existing walker binary ABI.
/// This module is used for offline/diagnostic verification, not per-frame CPU
/// mesh expansion. The live renderer continues to skin the original GPU mesh.
enum V15WalkerSkinFault:Error,Equatable {
    case extent, vertex, index, matrix, sample, support, identity
}
struct V15WalkerSkinVertex:Equatable{
    let position,normal:SIMD3<Float>
    let uv:SIMD2<Float>
    let joints:SIMD4<UInt32>
    let weights:SIMD4<Float>
    func valid(jointCount:Int)->Bool{
        let components=[position.x,position.y,position.z,normal.x,normal.y,normal.z,uv.x,uv.y]
        guard jointCount>0,jointCount<=128,components.allSatisfy({$0.isFinite && abs($0)<=100000})
        else{return false}
        var sum:Float=0
        for i in 0..<4{
            guard joints[i]<UInt32(jointCount),weights[i].isFinite,(0...1).contains(weights[i])
            else{return false}
            sum+=weights[i]
        }
        return abs(sum-1)<0.001
    }
}
struct V15WalkerSkinMatrix:Equatable{
    let c0,c1,c2,c3:SIMD4<Float>
    var valid:Bool{
        [c0,c1,c2,c3].allSatisfy{v in (0..<4).allSatisfy{v[$0].isFinite && abs(v[$0])<=100000}} &&
        abs(c0.w)<0.001 && abs(c1.w)<0.001 && abs(c2.w)<0.001 && abs(c3.w-1)<0.001
    }
    func apply(_ p:SIMD4<Float>)->SIMD4<Float>{
        c0*p.x+c1*p.y+c2*p.z+c3*p.w
    }
}
struct V15WalkerSkinSample:Equatable{
    let a,b:SIMD4<Float>
    init(a:SIMD4<Float>,b:SIMD4<Float>){self.a=a;self.b=b}
    init(record:V15WalkerRecord,from:V15WalkerClip,fromPhase:Double,
         to:V15WalkerClip,toPhase:Double,blend:Float)throws{
        guard fromPhase.isFinite,(0...1).contains(fromPhase),
              toPhase.isFinite,(0...1).contains(toPhase),
              blend.isFinite,(0...1).contains(blend),
              let first=record.clip(from),let last=record.clip(to)
        else{throw V15WalkerSkinFault.sample}
        let f=first.sample(phase:fromPhase),t=last.sample(phase:toPhase)
        a=SIMD4(f.x,f.y,f.z,blend)
        b=SIMD4(t.x,t.y,t.z,0)
    }
    func valid(frames:Int)->Bool{
        guard (2...1024).contains(frames) else{return false}
        for v in [a,b]{
            guard v.x.isFinite,v.y.isFinite,v.x>=0,v.y>=0,
                  v.x<Float(frames),v.y<Float(frames),
                  v.x.rounded()==v.x,v.y.rounded()==v.y,
                  v.y>=v.x,v.y-v.x<=1,v.z.isFinite,(0...1).contains(v.z)
            else{return false}
        }
        return a.w.isFinite && (0...1).contains(a.w) && b.w==0
    }
    /// Equivalent to the shader's four palette samples, including its
    /// near-complete blend shortcut. Do not change independently of Metal.
    func terms(frames:Int)throws->[(frame:Int,weight:Float)]{
        guard valid(frames:frames) else{throw V15WalkerSkinFault.sample}
        if a.w>=0.9999{return [(Int(b.x),1-b.z),(Int(b.y),b.z)]}
        return [(Int(a.x),(1-a.z)*(1-a.w)),(Int(a.y),a.z*(1-a.w)),
                (Int(b.x),(1-b.z)*a.w),(Int(b.y),b.z*a.w)]
    }
}
struct V15WalkerSkinPoint:Equatable{
    let position,normal:SIMD3<Float>
    var finite:Bool{[position.x,position.y,position.z,normal.x,normal.y,normal.z].allSatisfy(\.isFinite)}
}
struct V15WalkerBounds:Equatable{
    private(set) var min=SIMD3<Float>(repeating:.infinity)
    private(set) var max=SIMD3<Float>(repeating: -.infinity)
    private(set) var count=0
    mutating func append(_ p:SIMD3<Float>)throws{
        guard [p.x,p.y,p.z].allSatisfy({$0.isFinite && abs($0)<=100000}) else{throw V15WalkerSkinFault.vertex}
        for i in 0..<3{
            min[i]=Swift.min(min[i],p[i])
            max[i]=Swift.max(max[i],p[i])
        }
        count+=1
    }
    var valid:Bool{count>0 && (0..<3).allSatisfy{min[$0].isFinite && max[$0].isFinite && min[$0]<=max[$0]}}
    var size:SIMD3<Float>{max-min}
}
struct V15WalkerSkinBank{
    let record:V15WalkerRecord
    let vertices:[V15WalkerSkinVertex]
    let indices:[UInt32]
    let matrices:[V15WalkerSkinMatrix]
    init(record:V15WalkerRecord,mesh:Data,index:Data,palette:Data)throws{
        guard record.valid,mesh.count==record.mesh.bytes,index.count==record.index.bytes,
              palette.count==record.palette.bytes else{throw V15WalkerSkinFault.extent}
        self.record=record
        vertices=try mesh.withUnsafeBytes{raw in
            try (0..<record.vertices).map{i in
                let offset=i*64
                func f(_ k:Int)->Float{
                    Float(bitPattern:UInt32(littleEndian:raw.loadUnaligned(fromByteOffset:offset+k*4,as:UInt32.self)))
                }
                let ids=(8..<12).map(f)
                guard ids.allSatisfy({$0.isFinite && $0>=0 && $0<Float(record.jointCount) && $0.rounded()==$0})
                else{throw V15WalkerSkinFault.vertex}
                let v=V15WalkerSkinVertex(position:SIMD3(f(0),f(1),f(2)),normal:SIMD3(f(4),f(5),f(6)),
                    uv:SIMD2(f(3),f(7)),joints:SIMD4(UInt32(ids[0]),UInt32(ids[1]),UInt32(ids[2]),UInt32(ids[3])),
                    weights:SIMD4(f(12),f(13),f(14),f(15)))
                guard v.valid(jointCount:record.jointCount) else{throw V15WalkerSkinFault.vertex}
                return v
            }
        }
        indices=try index.withUnsafeBytes{raw in
            try (0..<record.indices).map{i in
                let n=UInt32(littleEndian:raw.loadUnaligned(fromByteOffset:i*4,as:UInt32.self))
                guard n<UInt32(record.vertices) else{throw V15WalkerSkinFault.index}
                return n
            }
        }
        matrices=try palette.withUnsafeBytes{raw in
            try (0..<(record.frames*record.jointCount)).map{i in
                func col(_ k:Int)->SIMD4<Float>{
                    let offset=i*64+k*16
                    func f(_ j:Int)->Float{
                        Float(bitPattern:UInt32(littleEndian:raw.loadUnaligned(fromByteOffset:offset+j*4,as:UInt32.self)))
                    }
                    return SIMD4(f(0),f(1),f(2),f(3))
                }
                let m=V15WalkerSkinMatrix(c0:col(0),c1:col(1),c2:col(2),c3:col(3))
                guard m.valid else{throw V15WalkerSkinFault.matrix}
                return m
            }
        }
    }
    private func skin(_ v:V15WalkerSkinVertex,frame:Int,point:SIMD4<Float>)->SIMD4<Float>{
        var result=SIMD4<Float>.zero
        let offset=frame*record.jointCount
        for j in 0..<4 where v.weights[j]>0{
            result+=matrices[offset+Int(v.joints[j])].apply(point)*v.weights[j]
        }
        return result
    }
    func evaluated(vertex:Int,sample:V15WalkerSkinSample)throws->V15WalkerSkinPoint{
        guard vertices.indices.contains(vertex),sample.valid(frames:record.frames) else{throw V15WalkerSkinFault.sample}
        return try evaluate(vertices[vertex],sample:sample)
    }
    private func evaluate(_ v:V15WalkerSkinVertex,sample:V15WalkerSkinSample)throws->V15WalkerSkinPoint{
        let p=SIMD4(v.position.x,v.position.y,v.position.z,1)
        let n=SIMD4(v.normal.x,v.normal.y,v.normal.z,0)
        func pair(_ f:SIMD4<Float>,_ point:SIMD4<Float>)->SIMD4<Float>{
            let x=skin(v,frame:Int(f.x),point:point)
            let y=skin(v,frame:Int(f.y),point:point)
            return x+(y-x)*f.z
        }
        func blended(_ point:SIMD4<Float>)->SIMD4<Float>{
            let to=pair(sample.b,point)
            if sample.a.w>=0.9999{return to}
            let from=pair(sample.a,point)
            return from+(to-from)*sample.a.w
        }
        let pp=blended(p),nn=blended(n)
        let out=V15WalkerSkinPoint(position:SIMD3(pp.x,pp.y,pp.z),normal:SIMD3(nn.x,nn.y,nn.z))
        guard out.finite else{throw V15WalkerSkinFault.vertex}
        return out
    }
    func supportHeight(vertex:Int,frame:Int)throws->Float{
        guard vertices.indices.contains(vertex),(0..<record.frames).contains(frame) else{throw V15WalkerSkinFault.sample}
        let v=vertices[vertex]
        let y=skin(v,frame:frame,point:SIMD4(v.position.x,v.position.y,v.position.z,1)).y
        guard y.isFinite else{throw V15WalkerSkinFault.vertex}
        return y
    }
    func bounds(sample:V15WalkerSkinSample)throws->V15WalkerBounds{
        guard sample.valid(frames:record.frames) else{throw V15WalkerSkinFault.sample}
        var result=V15WalkerBounds()
        for vertex in vertices{try result.append(evaluate(vertex,sample:sample).position)}
        guard result.valid else{throw V15WalkerSkinFault.vertex}
        return result
    }
    /// Exact per-frame support position without applying presentation floor.
    /// At arbitrary blends, min(interpolated vertices) is not necessarily
    /// interpolated(min vertices); the distinction is measured explicitly.
    func floorError(sample:V15WalkerSkinSample)throws->Float{
        let bounds=try bounds(sample:sample)
        return bounds.min.y-record.floor((sample.a,sample.b))
    }
}
/// An independently reproducible diagnostic sweep using the original
/// per-vertex data. Results are evidence, not a change to the world contact.
struct V15WalkerSkinAudit{
    struct Report:Equatable{
        let lod,samples,vertexEvaluations:Int
        let minimumSupportError,maximumSupportError,maximumHeight:Float
    }
    static func samples(record:V15WalkerRecord)throws->[V15WalkerSkinSample]{
        var result=[V15WalkerSkinSample]()
        for clip in V15WalkerClip.allCases{
            for i in 0...8{
                let phase=Double(i)/8
                result.append(try .init(record:record,from:clip,fromPhase:phase,to:clip,toPhase:phase,blend:1))
            }
        }
        for from in V15WalkerClip.allCases{
            for to in V15WalkerClip.allCases where to != from{
                for blend:Float in [0.25,0.5,0.75]{
                    result.append(try .init(record:record,from:from,fromPhase:0.73,to:to,toPhase:0.17,blend:blend))
                }
            }
        }
        return result
    }
    static func run(bank:V15WalkerSkinBank)throws->Report{
        let samples=try samples(record:bank.record)
        var lo=Float.infinity,hi = -Float.infinity,height:Float=0
        for sample in samples{
            let bounds=try bank.bounds(sample:sample)
            let error=bounds.min.y-bank.record.floor((sample.a,sample.b))
            guard bounds.valid,bounds.size.y>0,bounds.size.y<=4,error.isFinite else{throw V15WalkerSkinFault.support}
            lo=min(lo,error);hi=max(hi,error);height=max(height,bounds.size.y)
        }
        return .init(lod:bank.record.lod,samples:samples.count,vertexEvaluations:samples.count*bank.vertices.count,
            minimumSupportError:lo,maximumSupportError:hi,maximumHeight:height)
    }
}
