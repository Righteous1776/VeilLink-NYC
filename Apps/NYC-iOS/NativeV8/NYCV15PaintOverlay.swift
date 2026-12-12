import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

struct V15PaintFragment:Equatable{
    let id:UInt32
    let firstTriangle:Int
    let triangles:Int
}
struct V15PaintCell{
    let id:V8CellID
    let visual:[SIMD4<Float>]
    let fragments:[V15PaintFragment]
    var triangles:Int{visual.count/3}
    var chargedBytes:Int{visual.count*32+fragments.count*32}
}
/// Visual-only overlay. Does not supply collision or mutate the parent
/// city. Validated on the serial resource worker before GPU allocation.
final class V15PaintOverlay{
    enum Invalid:Error{case manifest,extent,digest,vertex,fragment,budget}
    private struct Row:Decodable{
        let x,z:Int32
        let file,sha256:String
        let bytes,triangles,fragments:Int
    }
    private struct Manifest:Decodable{
        let schema,status,urbanSHA256,streetSHA256,sourceStreetSHA256:String
        let admittedFragments,reviewedFragments,triangles:Int
        let clearanceMeters:Double
        let cells:[Row]
    }
    private struct FinalManifest:Decodable{
        struct FileReceipt:Decodable{
            let file,sha256:String
            let bytes:Int
        }
        let schema,status,sourceCompleteSHA256,sourceOwnershipSHA256,sourceFrozenSHA256,sourceStreetSHA256:String
        let paintSummary,paintSelection:[String:Int]
        let paintClearanceMeters:Double
        let paintTriangles:Int
        let paintReceipts:FileReceipt
        let paintCells:[Row]
    }
    private struct Admission:Decodable{
        let id:UInt32
        let x,z:Int32
        let rgb:UInt32
        let status:String
        let triangles:Int?
        var cell:V8CellID{.init(x:x,z:z)}
    }
    static let finalRevision="9c142bd920357e2caf712b8b6164d5872d36f6e19e3e82abe6da279de1740a30"
    static let finalCompleteRevision="bb35e394a71106fbab149810c341e348379b21506b9f53230c355f8c8f5e763d"
    static let finalOwnershipRevision="d53a7cec22f464e7e531705e7cf49ce3ab91352e7b8cd0574df48ea924fde8f5"
    static let finalFrozenRevision="be4a867239def01ba2ee4353de66fd6558c29f05c7000d9199e78f2c226dd264"
    private struct Cursor{
        let data:Data
        var offset:Int
        mutating func word()throws->UInt32{
            guard offset<=data.count-4 else{throw Invalid.extent}
            let i=data.startIndex+offset
            let v=UInt32(data[i]) | UInt32(data[i+1])<<8 | UInt32(data[i+2])<<16 | UInt32(data[i+3])<<24
            offset+=4;return v
        }
        mutating func float()throws->Float{
            let v=Float(bitPattern:try word())
            guard v.isFinite else{throw Invalid.vertex}
            return v
        }
    }
    private static let palette:Set<Float>=[Float(0xe6e2d6),Float(0xe8ad22),Float(0x2a8a4e)]
    private let folder:URL
    private let rows:[V8CellID:Row]
    private let verify:(Data,String)->Bool
    private var seen=[UInt32:V8CellID]()
    private let finalAdmissions:[V8CellID:[UInt32:Admission]]?
    let fragmentCount,triangleCount:Int
    private static func hash(_ data:Data,_ expected:String)->Bool{
        #if canImport(CryptoKit)
        return SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()==expected
        #else
        return false
        #endif
    }
    private static func digestOK(_ s:String)->Bool{
        s.utf8.count==64 && s.utf8.allSatisfy{(48...57).contains($0)||(97...102).contains($0)}
    }
    private static func read(_ path:URL,maximum:Int)throws->Data{
        guard let n=try path.resourceValues(forKeys:[.fileSizeKey]).fileSize,n>0,n<=maximum else{throw Invalid.extent}
        let d=try Data(contentsOf:path)
        guard d.count==n else{throw Invalid.extent}
        return d
    }
    init(root:URL,region:V15PilotRegion,verify:((Data,String)->Bool)?=nil)throws{
        let check=verify ?? Self.hash
        let folder=root.appendingPathComponent("Paint",isDirectory:true)
        let i=try JSONDecoder().decode(Manifest.self,from:Self.read(folder.appendingPathComponent("paint.json"),maximum:1024*1024))
        let urban=try Self.read(root.appendingPathComponent("Urban/urban.json"),maximum:1024*1024)
        let street=try Self.read(root.appendingPathComponent("Street/street.json"),maximum:1024*1024)
        guard i.schema=="nyc-v15-paint-overlay.v1",i.status=="diagnostic-only",
              [i.urbanSHA256,i.streetSHA256,i.sourceStreetSHA256].allSatisfy(Self.digestOK),
              check(urban,i.urbanSHA256),check(street,i.streetSHA256),
              i.clearanceMeters==0.012,(1...12000).contains(i.admittedFragments),
              (0...12000-i.admittedFragments).contains(i.reviewedFragments),
              i.cells.count==region.cellCount else{throw Invalid.manifest}
        var map=[V8CellID:Row](),n=0,k=0
        for r in i.cells{
            let id=V8CellID(x:r.x,z:r.z)
            guard region.contains(id),map[id]==nil,r.file=="\(r.x)_\(r.z).pnt",
                  Self.digestOK(r.sha256),(0...64000).contains(r.triangles),
                  (0...min(12000,r.triangles)).contains(r.fragments),
                  r.bytes==24+r.triangles*48+r.fragments*12,
                  r.triangles*96+r.fragments*32<=8*1024*1024 else{throw Invalid.manifest}
            map[id]=r;n+=r.triangles;k+=r.fragments
        }
        guard n==i.triangles,k==i.admittedFragments,n>0 else{throw Invalid.manifest}
        self.folder=folder;rows=map;self.verify=check
        fragmentCount=k;triangleCount=n;finalAdmissions=nil
    }
    /// Read the actual final frozen-surface marking package, not the older
    /// pilot's unrelated urban/street revisions. All source admissions are
    /// validated before any GPU buffer can be created.
    init(finalRoot:URL,verify:((Data,String)->Bool)?=nil)throws{
        let check=verify ?? Self.hash
        let data=try Self.read(finalRoot.appendingPathComponent("alignment.json"),maximum:1024*1024)
        guard check(data,Self.finalRevision) else{throw Invalid.digest}
        let m=try JSONDecoder().decode(FinalManifest.self,from:data)
        guard m.schema=="nyc-v15-primary-street-alignment.v1",m.status=="candidate-not-active",
              m.sourceCompleteSHA256==Self.finalCompleteRevision,
              m.sourceOwnershipSHA256==Self.finalOwnershipRevision,
              m.sourceFrozenSHA256==Self.finalFrozenRevision,
              Self.digestOK(m.sourceStreetSHA256),m.paintClearanceMeters==0.012,
              m.paintTriangles==99624,m.paintSummary["admitted"]==3236,
              m.paintSummary["review"]==320,m.paintSelection["signatureSelected"]==3556,
              m.paintCells.count==81,m.paintReceipts.file=="paint-admission.json",
              (1...2*1024*1024).contains(m.paintReceipts.bytes),
              Self.digestOK(m.paintReceipts.sha256) else{throw Invalid.manifest}
        let region=V15PilotRegion(minCell:-4,maxCell:4,minMovement:-192,maxMovement:256)!
        var map=[V8CellID:Row](),n=0,k=0
        for r in m.paintCells{
            let id=V8CellID(x:r.x,z:r.z)
            guard region.contains(id),map[id]==nil,r.file=="\(r.x)_\(r.z).pnt",
                  Self.digestOK(r.sha256),(0...64000).contains(r.triangles),
                  (0...min(12000,r.triangles)).contains(r.fragments),
                  r.bytes==24+r.triangles*48+r.fragments*12,
                  r.triangles*96+r.fragments*32<=8*1024*1024 else{throw Invalid.manifest}
            map[id]=r;n+=r.triangles;k+=r.fragments
        }
        guard n==m.paintTriangles,k==3236 else{throw Invalid.manifest}
        let admissionData=try Self.read(finalRoot.appendingPathComponent(m.paintReceipts.file),maximum:2*1024*1024)
        guard admissionData.count==m.paintReceipts.bytes,
              check(admissionData,m.paintReceipts.sha256) else{throw Invalid.digest}
        let admissions=try JSONDecoder().decode([Admission].self,from:admissionData)
        guard admissions.count==3556 else{throw Invalid.fragment}
        var ids=Set<UInt32>(),qualified=[V8CellID:[UInt32:Admission]](),held=0
        for a in admissions{
            guard region.contains(a.cell),ids.insert(a.id).inserted,
                  Self.palette.contains(Float(a.rgb)) else{throw Invalid.fragment}
            switch a.status{
            case "admitted":
                guard let t=a.triangles,(1...64000).contains(t) else{throw Invalid.fragment}
                qualified[a.cell,default:[:]][a.id]=a
            case "review":
                guard a.triangles==nil else{throw Invalid.fragment}
                held+=1
            default:throw Invalid.fragment
            }
        }
        guard held==320 else{throw Invalid.fragment}
        for (id,row) in map{
            let records=qualified[id] ?? [:]
            guard records.count==row.fragments,
                  records.values.reduce(0,{$0+($1.triangles ?? 0)})==row.triangles else{throw Invalid.fragment}
        }
        folder=finalRoot.appendingPathComponent("Paint",isDirectory:true)
        rows=map;self.verify=check;fragmentCount=k;triangleCount=n;finalAdmissions=qualified
    }
    /// Preflight the conservative per-cell decode/upload charge before
    /// allocating. This is an upper-bound model, not total process memory.
    func requestCharge(_ id:V8CellID)throws->Int{
        guard let r=rows[id] else{throw Invalid.manifest}
        return r.bytes+r.triangles*96+r.fragments*64+65536
    }
    func load(_ id:V8CellID)throws->V15PaintCell{
        guard let r=rows[id] else{throw Invalid.manifest}
        let d=try Self.read(folder.appendingPathComponent(r.file),maximum:8*1024*1024)
        guard d.count==r.bytes,verify(d,r.sha256),d.prefix(8)==Data("NYCPNT01".utf8) else{throw Invalid.digest}
        var c=Cursor(data:d,offset:8)
        guard Int32(bitPattern:try c.word())==id.x,Int32(bitPattern:try c.word())==id.z,
              Int(try c.word())==r.triangles,Int(try c.word())==r.fragments else{throw Invalid.manifest}
        var v=[SIMD4<Float>]()
        v.reserveCapacity(r.triangles*3)
        for _ in 0..<r.triangles{
            var tri=[SIMD4<Float>]()
            for _ in 0..<3{
                let p=SIMD4(try c.float(),try c.float(),try c.float(),try c.float())
                guard (0...64).contains(p.x),(0...64).contains(p.z),abs(p.y)<=10000,
                      Self.palette.contains(p.w),tri.first.map({$0.w==p.w}) != false else{throw Invalid.vertex}
                tri.append(p)
            }
            let a=tri[0],b=tri[1],c=tri[2]
            let d=(Double(b.x)-Double(a.x))*(Double(c.z)-Double(a.z))-(Double(b.z)-Double(a.z))*(Double(c.x)-Double(a.x))
            guard d<0 else{throw Invalid.vertex}
            v.append(contentsOf:tri)
        }
        var next=seen
        var records=[V15PaintFragment](),start=0
        var previous:UInt32?
        for _ in 0..<r.fragments{
            let ident=try c.word(),first=Int(try c.word()),n=Int(try c.word())
            guard previous.map({ident>$0}) != false,first==start,n>0,n<=r.triangles-start,
                  next[ident].map({$0==id}) != false else{throw Invalid.fragment}
            if let finalAdmissions{
                guard let a=finalAdmissions[id]?[ident],a.triangles==n,
                      v[first*3..<(first+n)*3].allSatisfy({$0.w==Float(a.rgb)}) else{throw Invalid.fragment}
            }
            next[ident]=id;previous=ident;start+=n
            records.append(.init(id:ident,firstTriangle:first,triangles:n))
        }
        guard c.offset==d.count,start==r.triangles,next.count<=fragmentCount else{throw Invalid.fragment}
        let result=V15PaintCell(id:id,visual:v,fragments:records)
        guard result.chargedBytes<=8*1024*1024 else{throw Invalid.budget}
        seen=next
        return result
    }
}
