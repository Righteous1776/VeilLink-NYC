import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

struct V15RoofSpan:Equatable{
    let sourceID:UInt32
    let firstTriangle,triangles:Int
}
struct V15RoofRenderCell{
    let id:V8CellID
    let visual:[SIMD4<Float>]
    let spans:[V15RoofSpan]
    let air:[V15UrbanAirBox]
    var triangles:Int{visual.count/3}
    var chargedBytes:Int{visual.count*32+spans.count*32+air.count*80}
}
/// Diagnostic RGB mesh. Original instanced mesh/material/UV are retained
/// in RoofSource but not rendered by the simple diagnostic shader.
final class V15RoofRenderPack{
    enum Invalid:Error{case manifest,extent,digest,vertex,span,air,budget}
    private struct Row:Decodable{
        let x,z:Int32
        let file,sha256:String
        let bytes,triangles,poseMemberships,airBoxes:Int
    }
    private struct Index:Decodable{
        let schema,status,urbanSHA256,streetSHA256,paintSHA256,sourceSHA256:String
        let poses,assemblies,triangles,poseMemberships,airMemberships:Int
        let cells:[Row]
    }
    private struct Source:Decodable{
        struct Pose:Decodable{let sourcePose,assembly:Int}
        let schema,status:String
        let admittedPoses,admittedAssemblies:Int
        let instances:[Pose]
    }
    private struct Cursor{
        let data:Data
        var offset:Int
        mutating func word()throws->UInt32{
            guard offset<=data.count-4 else{throw Invalid.extent}
            let i=data.startIndex+offset
            let n=UInt32(data[i]) | UInt32(data[i+1])<<8 | UInt32(data[i+2])<<16 | UInt32(data[i+3])<<24
            offset+=4;return n
        }
        mutating func float()throws->Float{
            let n=Float(bitPattern:try word())
            guard n.isFinite else{throw Invalid.vertex}
            return n
        }
    }
    private static let palette:Set<Float>=[Float(0xc8bca6),Float(0x7c848c),Float(0x262b30),Float(0x8e6343),Float(0x3b4045)]
    let triangleCount,poseCount,assemblyCount:Int
    private let folder:URL
    private let rows:[V8CellID:Row]
    private let sourceIDs:Set<UInt32>
    private let assemblyIDs:Set<UInt32>
    private let verify:(Data,String)->Bool
    private var airIdentity=[UInt32:V15UrbanAirBox]()
    private static func hash(_ data:Data,_ expected:String)->Bool{
        #if canImport(CryptoKit)
        return SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()==expected
        #else
        return false
        #endif
    }
    private static func validHash(_ s:String)->Bool{
        s.utf8.count==64 && s.utf8.allSatisfy{(48...57).contains($0)||(97...102).contains($0)}
    }
    private static func read(_ url:URL,maximum:Int)throws->Data{
        guard let n=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize,n>0,n<=maximum else{throw Invalid.extent}
        let data=try Data(contentsOf:url)
        guard data.count==n else{throw Invalid.extent}
        return data
    }
    init(root:URL,region:V15PilotRegion,verify:((Data,String)->Bool)?=nil)throws{
        let check=verify ?? Self.hash
        let folder=root.appendingPathComponent("Roof",isDirectory:true)
        let i=try JSONDecoder().decode(Index.self,from:Self.read(folder.appendingPathComponent("roof-render.json"),maximum:1024*1024))
        guard i.schema=="nyc-v15-roof-render.v1",i.status=="diagnostic-only",
              (1...20000).contains(i.poses),(1...i.poses).contains(i.assemblies),i.cells.count==region.cellCount else{throw Invalid.manifest}
        for (path,digest) in [("Urban/urban.json",i.urbanSHA256),("Street/street.json",i.streetSHA256),("Paint/paint.json",i.paintSHA256),("RoofSource/roof.json",i.sourceSHA256)]{
            guard Self.validHash(digest),check(try Self.read(root.appendingPathComponent(path),maximum:8*1024*1024),digest) else{throw Invalid.digest}
        }
        let source=try JSONDecoder().decode(Source.self,from:Self.read(root.appendingPathComponent("RoofSource/roof.json"),maximum:8*1024*1024))
        guard source.schema=="nyc-v15-roof-details.v1",source.status=="candidate-not-active",
              source.admittedPoses==i.poses,source.admittedAssemblies==i.assemblies,source.instances.count==i.poses,
              source.instances.allSatisfy({(0..<1_000_000).contains($0.sourcePose) && (0..<1_000_000).contains($0.assembly)}) else{throw Invalid.manifest}
        let ids=Set(source.instances.map{UInt32($0.sourcePose)})
        let groups=Set(source.instances.map{UInt32($0.assembly)})
        guard ids.count==i.poses,groups.count==i.assemblies else{throw Invalid.manifest}
        var map=[V8CellID:Row](),n=0,k=0,s=0
        for r in i.cells{
            let id=V8CellID(x:r.x,z:r.z)
            guard region.contains(id),map[id]==nil,r.file=="\(r.x)_\(r.z).rof",Self.validHash(r.sha256),
                  (0...64000).contains(r.triangles),(0...min(12000,r.triangles)).contains(r.poseMemberships),
                  (0...8000).contains(r.airBoxes),r.bytes==28+r.triangles*48+r.poseMemberships*12+r.airBoxes*32,
                  r.triangles*96+r.poseMemberships*32+r.airBoxes*80<=8*1024*1024 else{throw Invalid.manifest}
            map[id]=r;n+=r.triangles;k+=r.poseMemberships;s+=r.airBoxes
        }
        guard n==i.triangles,k==i.poseMemberships,s==i.airMemberships,n>0,k>=i.poses,s>=i.assemblies else{throw Invalid.manifest}
        self.folder=folder;rows=map;self.verify=check;sourceIDs=ids;assemblyIDs=groups
        triangleCount=n;poseCount=i.poses;assemblyCount=i.assemblies
    }
    func load(_ id:V8CellID)throws->V15RoofRenderCell{
        guard let row=rows[id] else{throw Invalid.manifest}
        let d=try Self.read(folder.appendingPathComponent(row.file),maximum:8*1024*1024)
        guard d.count==row.bytes,verify(d,row.sha256),d.prefix(8)==Data("NYCROF01".utf8) else{throw Invalid.digest}
        var c=Cursor(data:d,offset:8)
        guard Int32(bitPattern:try c.word())==id.x,Int32(bitPattern:try c.word())==id.z,
              Int(try c.word())==row.triangles,Int(try c.word())==row.poseMemberships,Int(try c.word())==row.airBoxes else{throw Invalid.manifest}
        var visual=[SIMD4<Float>]()
        visual.reserveCapacity(row.triangles*3)
        for _ in 0..<row.triangles{
            var rgb:Float?
            for _ in 0..<3{
                let p=SIMD4(try c.float(),try c.float(),try c.float(),try c.float())
                guard (0...64).contains(p.x),(0...64).contains(p.z),abs(p.y)<=10000,Self.palette.contains(p.w),
                      rgb==nil || rgb==p.w else{throw Invalid.vertex}
                rgb=p.w;visual.append(p)
            }
        }
        var spans=[V15RoofSpan](),start=0
        var previous:UInt32?
        for _ in 0..<row.poseMemberships{
            let ident=try c.word(),first=Int(try c.word()),count=Int(try c.word())
            guard sourceIDs.contains(ident),previous.map({ident>$0}) != false,first==start,count>0,count<=row.triangles-start else{throw Invalid.span}
            spans.append(.init(sourceID:ident,firstTriangle:first,triangles:count))
            start+=count;previous=ident
        }
        guard start==row.triangles else{throw Invalid.span}
        var boxes=[V15UrbanAirBox](),next=airIdentity
        previous=nil
        for _ in 0..<row.airBoxes{
            let b=V15UrbanBox(id:try c.word(),x:try c.float(),z:try c.float(),halfX:try c.float(),halfZ:try c.float(),yaw:try c.float())
            let a=V15UrbanAirBox(box:b,minY:try c.float(),maxY:try c.float())
            guard assemblyIDs.contains(b.id),a.valid,b.yaw==0,b.intersects(id),
                  previous.map({b.id>$0}) != false,next[b.id].map({$0==a}) != false else{throw Invalid.air}
            next[b.id]=a;previous=b.id;boxes.append(a)
        }
        guard c.offset==d.count,next.count<=assemblyCount else{throw Invalid.air}
        let result=V15RoofRenderCell(id:id,visual:visual,spans:spans,air:boxes)
        guard result.chargedBytes<=8*1024*1024 else{throw Invalid.budget}
        airIdentity=next
        return result
    }
}
