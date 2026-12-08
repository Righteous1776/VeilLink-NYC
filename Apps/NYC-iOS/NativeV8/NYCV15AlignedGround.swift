import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// Immutable candidate cell resource; IO and verification belong on a worker.
/// No automatic activation: a complete aligned world must authorize publication.
struct V15AlignedGroundCell {
    struct Page {
        let vertices:[SIMD4<Float>]
        let materials:[UInt16]
        let attributes:Data
    }
    let x,z:Int
    let geometrySHA256:String
    let worldVertices:[SIMD3<Float>]
    let pages:[Page]
}
final class V15AlignedGroundPack {
    enum Invalid:Error {case index, payload}
    private struct PageRow:Decodable{
        let page,firstTriangle,triangles:Int
        let stem,geometrySHA256,materialSHA256,attributeSHA256:String
    }
    private struct Row:Decodable{
        let x,z,triangles:Int
        let geometrySHA256:String
        let pages:[PageRow]
    }
    private struct Index:Decodable{
        let schema,verticalDatum,status:String
        let spacingMeters,geometryRecordBytes,metalRecordBytes,metalAttributeRecordBytes,pageTriangleLimit,physicsCellLimit:Int
        let triangles:Int
        let tiles:[Row]
    }
    private struct Key:Hashable{let x,z:Int}
    private let directory:URL,rows:[Key:Row]
    private let verify:(Data,String)->Bool
    let tileCount:Int
    init(directory:URL,verify:((Data,String)->Bool)?=nil)throws{
        let url=directory.appendingPathComponent("alignment-index.json")
        guard let size=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize,size>0,size<=8*1024*1024 else{throw Invalid.index}
        let i=try JSONDecoder().decode(Index.self,from:Data(contentsOf:url))
        guard i.schema=="nyc-v15-draped-ground-candidate.v1",i.verticalDatum=="NAVD88",i.status=="candidate-not-active",
              i.spacingMeters==1,i.geometryRecordBytes==36,i.metalRecordBytes==48,i.metalAttributeRecordBytes==36,
              i.pageTriangleLimit==16000,i.physicsCellLimit==131072,!i.tiles.isEmpty,i.tiles.count<=256 else{throw Invalid.index}
        func hash(_ s:String)->Bool{s.utf8.count==64 && s.utf8.allSatisfy{(48...57).contains($0)||(97...102).contains($0)}}
        var map=[Key:Row](),total=0
        for r in i.tiles{
            let key=Key(x:r.x,z:r.z)
            guard (-8...7).contains(r.x),(-8...7).contains(r.z),map[key]==nil,(1...131072).contains(r.triangles),hash(r.geometrySHA256),!r.pages.isEmpty,r.pages.count<=9 else{throw Invalid.index}
            var next=0
            for (j,p) in r.pages.enumerated(){
                guard p.page==j,p.stem=="\(r.x)_\(r.z)_p\(j)",p.firstTriangle==next,(1...16000).contains(p.triangles),hash(p.geometrySHA256),hash(p.materialSHA256),hash(p.attributeSHA256) else{throw Invalid.index}
                next+=p.triangles
            }
            guard next==r.triangles else{throw Invalid.index}
            map[key]=r;total+=r.triangles
        }
        guard total==i.triangles else{throw Invalid.index}
        self.directory=directory;rows=map;tileCount=map.count;self.verify=verify ?? Self.hash
    }
    private static func hash(_ d:Data,_ expected:String)->Bool{
        #if canImport(CryptoKit)
        return SHA256.hash(data:d).map{String(format:"%02x",$0)}.joined()==expected
        #else
        return false
        #endif
    }
    private func read(_ name:String,_ size:Int,_ hash:String)throws->Data{
        let url=directory.appendingPathComponent(name)
        guard try url.resourceValues(forKeys:[.fileSizeKey]).fileSize==size else{throw Invalid.payload}
        let d=try Data(contentsOf:url)
        guard d.count==size,verify(d,hash) else{throw Invalid.payload};return d
    }
    private func f(_ d:Data,_ offset:Int)->Float{
        let b=d.startIndex+offset
        return Float(bitPattern:UInt32(d[b])|UInt32(d[b+1])<<8|UInt32(d[b+2])<<16|UInt32(d[b+3])<<24)
    }
    func load(x:Int,z:Int)throws->V15AlignedGroundCell?{
        guard let row=rows[Key(x:x,z:z)] else{return nil}
        let collision=try read("\(x)_\(z).tri",row.triangles*36,row.geometrySHA256)
        var world=[SIMD3<Float>]();world.reserveCapacity(row.triangles*3)
        let ox=Float(x*64),oz=Float(z*64)
        for i in stride(from:0,to:collision.count,by:12){
            let p=SIMD3(f(collision,i),f(collision,i+4),f(collision,i+8))
            guard p.x.isFinite,p.y.isFinite,p.z.isFinite,(ox...ox+64).contains(p.x),(oz...oz+64).contains(p.z),abs(p.y)<=10000 else{throw Invalid.payload}
            world.append(p)
        }
        var pages=[V15AlignedGroundCell.Page]()
        for p in row.pages{
            let g=try read(p.stem+".metal",p.triangles*48,p.geometrySHA256)
            let m=try read(p.stem+".mat",p.triangles*2,p.materialSHA256)
            let a=try read(p.stem+".uvn",p.triangles*36,p.attributeSHA256)
            var v=[SIMD4<Float>]();v.reserveCapacity(p.triangles*3)
            for i in 0..<(p.triangles*3){
                let o=i*16,q=SIMD4(f(g,o),f(g,o+4),f(g,o+8),f(g,o+12))
                guard (0...64).contains(q.x),(0...64).contains(q.z),q.w.isFinite,q.w>=0,q.w<=16777215,
                      SIMD3(q.x+ox,q.y,q.z+oz)==world[p.firstTriangle*3+i] else{throw Invalid.payload}
                v.append(q)
            }
            let ids=(0..<p.triangles).map{i in UInt16(m[i*2])|UInt16(m[i*2+1])<<8}
            pages.append(.init(vertices:v,materials:ids,attributes:a))
        }
        return .init(x:x,z:z,geometrySHA256:row.geometrySHA256,worldVertices:world,pages:pages)
    }
}
