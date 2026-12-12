import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// Independent source-furniture layer. The existing urban contact surfaces
/// remain unchanged; only admitted upright base boxes add collision.
struct V15StreetInstance:Equatable{
    let id:UInt32
    let kind:UInt32
    let firstTriangle:Int
    let triangles:Int
}
struct V15StreetPilotCell{
    let id:V8CellID
    let visual:[SIMD4<Float>]
    let instances:[V15StreetInstance]
    let solids:[V15UrbanAirBox]
    var triangles:Int{visual.count/3}
    var chargedBytes:Int{
        visual.count*32 + instances.count*32 + solids.count*144
    }
}
final class V15StreetPilotPack{
    enum Invalid:Error{case manifest,extent,digest,geometry,instance,solid,budget}
    private struct Row:Decodable{
        let x,z:Int32
        let file,sha256:String
        let bytes,triangles,instances,solids:Int
        let kinds:[String:Int]
    }
    private struct Index:Decodable{
        let schema,status,urbanSHA256:String
        let selectedPoses,admittedProps,admittedPoses,reviewedPoses:Int
        let triangles,solidMemberships,instanceMemberships:Int
        let cells:[Row]
    }
    private struct FinalIndex:Decodable{
        let schema,status,sourceAlignmentSHA256,sourceCompleteSHA256,sourceOwnershipSHA256,sourceFrozenSHA256,sourcePoseReceipt:String
        let sourceFurniture:[String:String]
        let admittedProps,reviewedProps,admittedSolids,triangles,solidMemberships,instanceMemberships:Int
        let kinds:[String:Int]
        let cells:[Row]
    }
    static let finalRevision="a3a56fb91dda28e426fc8dfababda95cb504de6713c46a6d1173619913fc9036"
    private struct Cursor{
        let data:Data
        var offset:Int=0
        mutating func word()throws->UInt32{
            guard offset<=data.count-4 else{throw Invalid.extent}
            let p=data.startIndex+offset
            let v=UInt32(data[p]) | UInt32(data[p+1])<<8 | UInt32(data[p+2])<<16 | UInt32(data[p+3])<<24
            offset+=4;return v
        }
        mutating func float()throws->Float{
            let v=Float(bitPattern:try word())
            guard v.isFinite else{throw Invalid.geometry}
            return v
        }
    }
    private static let kinds:[UInt32:String]=[1:"hydrant",2:"lamp",3:"manhole",4:"drain"]
    let triangleCount,propCount:Int
    private let directory:URL
    private let rows:[V8CellID:Row]
    private let verify:(Data,String)->Bool
    private var knownKinds=[UInt32:UInt32]()
    private var knownSolids=[UInt32:V15UrbanAirBox]()
    private static func digest(_ data:Data,_ expected:String)->Bool{
        #if canImport(CryptoKit)
        return SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()==expected
        #else
        return false
        #endif
    }
    private static func validDigest(_ s:String)->Bool{
        s.utf8.count==64 && s.utf8.allSatisfy{(48...57).contains($0)||(97...102).contains($0)}
    }
    private static func read(_ url:URL,maximum:Int)throws->Data{
        guard let size=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize,
              size>0,size<=maximum else{throw Invalid.extent}
        let data=try Data(contentsOf:url)
        guard data.count==size else{throw Invalid.extent}
        return data
    }
    init(root:URL,verify:((Data,String)->Bool)?=nil)throws{
        let check=verify ?? Self.digest
        let d=root.appendingPathComponent("Street",isDirectory:true)
        let i=try JSONDecoder().decode(Index.self,from:Self.read(d.appendingPathComponent("street.json"),maximum:1024*1024))
        let urban=try Self.read(root.appendingPathComponent("Urban/urban.json"),maximum:1024*1024)
        guard i.schema=="nyc-v15-street-pilot.v1",i.status=="diagnostic-only",
              Self.validDigest(i.urbanSHA256),check(urban,i.urbanSHA256),
              (1...20000).contains(i.selectedPoses),(1...i.selectedPoses).contains(i.admittedPoses),
              (1...i.admittedPoses).contains(i.admittedProps),(0...i.selectedPoses).contains(i.reviewedPoses),
              i.admittedPoses+i.reviewedPoses==i.selectedPoses,[25,81].contains(i.cells.count) else{throw Invalid.manifest}
        let radius:Int32=i.cells.count==25 ? 2:4
        var map=[V8CellID:Row]()
        var t=0,k=0,s=0
        for r in i.cells{
            let id=V8CellID(x:r.x,z:r.z)
            guard (-radius...radius).contains(r.x),(-radius...radius).contains(r.z),map[id]==nil,
                  r.file=="\(r.x)_\(r.z).str",Self.validDigest(r.sha256),
                  (0...64000).contains(r.triangles),(0...4096).contains(r.instances),
                  (0...4096).contains(r.solids),r.instances<=r.triangles,
                  r.kinds.keys.allSatisfy({Self.kinds.values.contains($0)}),
                  r.kinds.values.allSatisfy({(1...4096).contains($0)}),
                  r.kinds.values.reduce(0,+)==r.instances,
                  r.bytes==32+r.triangles*48+r.instances*12+r.solids*32 else{throw Invalid.manifest}
            let charge=r.triangles*96+r.instances*32+r.solids*144
            guard charge<=8*1024*1024 else{throw Invalid.budget}
            map[id]=r;t+=r.triangles;k+=r.instances;s+=r.solids
        }
        guard t>0,t==i.triangles,k==i.instanceMemberships,s==i.solidMemberships,
              k>=i.admittedProps else{throw Invalid.manifest}
        directory=d;rows=map;self.verify=check;triangleCount=t;propCount=i.admittedProps
    }
    /// Candidate-only source pack compiled from the already qualified final
    /// terrain. Do not accept a pilot package with a different terrain datum.
    init(finalRoot:URL,verify:((Data,String)->Bool)?=nil)throws{
        let check=verify ?? Self.digest
        let data=try Self.read(finalRoot.appendingPathComponent("street-mesh.json"),maximum:1024*1024)
        guard check(data,Self.finalRevision) else{throw Invalid.digest}
        let i=try JSONDecoder().decode(FinalIndex.self,from:data)
        guard i.schema=="nyc-v15-primary-street-mesh.v1",i.status=="candidate-not-active",
              i.sourceAlignmentSHA256=="9c142bd920357e2caf712b8b6164d5872d36f6e19e3e82abe6da279de1740a30",
              i.sourceCompleteSHA256=="bb35e394a71106fbab149810c341e348379b21506b9f53230c355f8c8f5e763d",
              i.sourceOwnershipSHA256=="d53a7cec22f464e7e531705e7cf49ce3ab91352e7b8cd0574df48ea924fde8f5",
              i.sourceFrozenSHA256=="be4a867239def01ba2ee4353de66fd6558c29f05c7000d9199e78f2c226dd264",
              i.sourcePoseReceipt=="627c080100a8b9b38442859c355a07c09f716b1e1ba43b4774a5bdbb355f2016",
              i.sourceFurniture==["meshSHA256":"b421694b5fa2f4da9bed0578c2806a3d53aca4aed5899fd791c6b5c2679f0e01",
                                  "poseSHA256":"ac91abd4b24df7792b09f523378a69459292a22a8b33fe2ccc99b9c957890c9c"],
              i.admittedProps==476,i.reviewedProps==19,i.admittedSolids==254,
              i.kinds==["lamp":253,"hydrant":1,"manhole":156,"drain":66],
              i.triangles==88548,i.instanceMemberships==484,i.solidMemberships==262,
              i.cells.count==81 else{throw Invalid.manifest}
        var map=[V8CellID:Row](),t=0,k=0,s=0
        for r in i.cells{
            let id=V8CellID(x:r.x,z:r.z)
            guard (-4...4).contains(r.x),(-4...4).contains(r.z),map[id]==nil,
                  r.file=="\(r.x)_\(r.z).str",Self.validDigest(r.sha256),
                  (0...64000).contains(r.triangles),(0...4096).contains(r.instances),
                  (0...4096).contains(r.solids),r.instances<=r.triangles,
                  r.kinds.keys.allSatisfy({Self.kinds.values.contains($0)}),
                  r.kinds.values.allSatisfy({(1...4096).contains($0)}),
                  r.kinds.values.reduce(0,+)==r.instances,
                  r.bytes==32+r.triangles*48+r.instances*12+r.solids*32 else{throw Invalid.manifest}
            guard r.triangles*96+r.instances*32+r.solids*144<=8*1024*1024 else{throw Invalid.budget}
            map[id]=r;t+=r.triangles;k+=r.instances;s+=r.solids
        }
        guard t==i.triangles,k==i.instanceMemberships,s==i.solidMemberships else{throw Invalid.manifest}
        directory=finalRoot.appendingPathComponent("Street",isDirectory:true)
        rows=map;self.verify=check;triangleCount=t;propCount=i.admittedProps
    }

    /// Includes temporary decode data, GPU upload and conservative growth of
    /// native obstacle storage (actual capacities are checked after install).
    func requestCharge(_ id:V8CellID)throws->Int{
        guard let r=rows[id] else{throw Invalid.manifest}
        return r.bytes+r.triangles*96+r.instances*64+r.solids*1024+65536
    }
    func load(_ id:V8CellID)throws->V15StreetPilotCell{
        guard let r=rows[id] else{throw Invalid.manifest}
        let data=try Self.read(directory.appendingPathComponent(r.file),maximum:8*1024*1024)
        guard data.count==r.bytes,verify(data,r.sha256),data.prefix(8)==Data("NYCSTR01".utf8) else{throw Invalid.digest}
        var c=Cursor(data:data,offset:8)
        guard Int32(bitPattern:try c.word())==id.x,Int32(bitPattern:try c.word())==id.z else{throw Invalid.manifest}
        let counts=try (0..<4).map{_ in Int(try c.word())}
        guard counts==[r.triangles,r.instances,r.solids,0] else{throw Invalid.manifest}
        var vertices=[SIMD4<Float>]()
        vertices.reserveCapacity(r.triangles*3)
        for _ in 0..<r.triangles{
            var rgb:Float?
            for _ in 0..<3{
                let v=SIMD4(try c.float(),try c.float(),try c.float(),try c.float())
                guard (0...64).contains(v.x),(0...64).contains(v.z),abs(v.y)<=10000,
                      (0...16777215).contains(v.w),v.w.rounded()==v.w,
                      rgb==nil || rgb==v.w else{throw Invalid.geometry}
                rgb=v.w;vertices.append(v)
            }
        }
        var instances=[V15StreetInstance](),solids=[V15UrbanAirBox]()
        var kinds=[String:Int](),prior:UInt32?,first=0
        var nextKinds=knownKinds,nextSolids=knownSolids
        for _ in 0..<r.instances{
            let ident=try c.word(),kind=try c.word(),n=Int(try c.word())
            guard ident<1_000_000,prior.map({ident>$0}) != false,
                  let name=Self.kinds[kind],n>0,n<=r.triangles-first,
                  nextKinds[ident].map({$0==kind}) != false else{throw Invalid.instance}
            nextKinds[ident]=kind;prior=ident
            kinds[name,default:0]+=1
            instances.append(.init(id:ident,kind:kind,firstTriangle:first,triangles:n))
            first+=n
        }
        guard first==r.triangles,kinds==r.kinds else{throw Invalid.instance}
        prior=nil
        for _ in 0..<r.solids{
            let b=V15UrbanBox(id:try c.word(),x:try c.float(),z:try c.float(),
                              halfX:try c.float(),halfZ:try c.float(),yaw:try c.float())
            let a=V15UrbanAirBox(box:b,minY:try c.float(),maxY:try c.float())
            guard a.valid,b.intersects(id),b.halfX<=0.6,b.halfZ<=0.6,b.yaw==0,
                  prior.map({b.id>$0}) != false,nextSolids[b.id].map({$0==a}) != false,
                  nextKinds[b.id].map({$0==1 || $0==2}) != false else{throw Invalid.solid}
            prior=b.id;nextSolids[b.id]=a;solids.append(a)
        }
        // A solid can straddle a cell border without a visible face in that
        // cell. When its source instance loads later, it must be upright.
        guard nextSolids.keys.allSatisfy({nextKinds[$0].map{$0==1 || $0==2} != false}),
              Set(nextKinds.keys).union(nextSolids.keys).count<=propCount,
              c.offset==data.count else{throw Invalid.solid}
        let result=V15StreetPilotCell(id:id,visual:vertices,instances:instances,solids:solids)
        guard result.chargedBytes<=8*1024*1024 else{throw Invalid.budget}
        knownKinds=nextKinds;knownSolids=nextSolids
        return result
    }
}
