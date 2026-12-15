import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// Offline classified road pages, not a contact or world-admission pack.
/// Consumers may prepare immutable render resources on an asset worker.
/// This reader neither installs them nor changes the current player world.
final class V15RegionalRoadPack {
    typealias Key=V15RegionalTerrainPack.Key
    enum Invalid:Error,Equatable {
        case identity, extent, digest, material, geometry, budget
    }
    enum Sector:String,CaseIterable {
        case nw,ne,sw,se
        func contains(_ k:Key)->Bool{
            k.valid && (k.x<0)==(self == .nw || self == .sw) &&
                (k.z<0)==(self == .nw || self == .ne)
        }
        var pin:String{
            switch self{
            case .nw:return "0887a24dd88dec77ad9607b43e2c7853d51dd69b9f5c85bc5f455df30567682d"
            case .ne:return "ee7eec3c31b730f539c877b6496f1fe55bc7423472eceee78f1408cf35511ce2"
            case .sw:return "f202768a8d9d369d65a011c2a30e729e66a472ff651d1ff226da85954ce256d0"
            case .se:return "0c5cc64bcd2771345bde14830e6d2e6488becaae64c7970794742f875ce7a3da"
            }
        }
    }
    static let terrainPin="b57adcaf4f0280e29428e6ae911870b04a5cfd17df6d23ef6fe4439265cfb93d"
    static let terrainVerification="9f6f1ff343c2cae5cb1c4a7ae10b3ec54433c43c9d21d003bbe05c4611fd9199"
    static let originalStatic="9e250ad9df8f09d21c7c22cbdb5fc83332cd85ff83a4140b9b8491c34c2218b6"
    static let pageLimit=16000
    static let triangleLimit=262144
    static let maximumPageRequest=4*1024*1024
    struct Page {
        let key:Key
        let index,firstTriangle,triangles:Int
        let geometry,materials,attributes:Data
        let contactCandidates:Int
        var bytes:Int{geometry.count+materials.count+attributes.count}
    }
    struct CellReceipt:Equatable{
        let key:Key
        let terrainSHA256:String
        let triangles,contactCandidates,pageCount:Int
        let bytes,largestPageRequest:Int
    }
    struct SourcePage:Equatable{
        let page,firstTriangle,triangles:Int
        let geometrySHA256,materialSHA256,attributeSHA256:String
    }
    struct SourceCell:Equatable{
        let status:String
        let reason,terrainSHA256,sourceSHA256,worldGeometrySHA256:String?
        let pages:[SourcePage]
    }
    private struct StaticIndex:Decodable{
        struct Materials:Decodable{
            let materials:[V11MaterialDescriptor]
            let sha256:String
        }
        struct Attributes:Decodable{let sha256:String}
        let schema,binarySHA256:String
        let materialProtocol:Materials
        let attributeProtocol:Attributes
    }
    private struct PageRow:Decodable{
        let page,firstTriangle,triangles:Int
        let stem,geometrySHA256,materialSHA256,attributeSHA256:String
        var bytes:Int{triangles*86}
        var request:Int{bytes*2+65536}
    }
    private struct Row:Decodable{
        let x,z:Int
        let status:String
        let reason,sourceMeshSHA256,sourceCellSHA256,geometrySHA256:String?
        let triangles,contactTriangles,sourceTriangles:Int?
        let pages:[PageRow]?
        var key:Key{.init(x:x,z:z)}
    }
    private struct Manifest:Decodable{
        let schema,status,sector,sourceTerrainSHA256,sourceTerrainVerificationSHA256:String
        let sourceStaticSHA256,sourceStaticIndexSHA256,sourceMaterialSHA256,sourceAttributesSHA256:String
        let cellMeters,coordinateStep,triangleLimit,visualTriangleLimit:Int
        let cells:[Row]
        let triangles,admittedCells,reviewCells,selectedSourceFragments:Int
        let runtimeQualifiedCells:[Key]
        let reviewReasons:[String:Int]
    }
    private let root:URL
    /// Ancestry-only readers authenticate manifests but cannot read raw pages.
    let ancestryOnly:Bool
    private let rows:[Key:Row]
    private let receipts:[Key:CellReceipt]
    private let verify:(Data,String)->Bool
    let materialTable:[V11MaterialDescriptor]
    let sector:Sector
    let revision:String
    let cellCount,triangleCount:Int

    static func digestOK(_ s:String)->Bool{
        s.utf8.count==64 && s.utf8.allSatisfy{(48...57).contains($0)||(97...102).contains($0)}
    }
    private static func sha(_ d:Data,_ s:String)->Bool{
        #if canImport(CryptoKit)
        return SHA256.hash(data:d).map{String(format:"%02x",$0)}.joined()==s
        #else
        return false
        #endif
    }
    private static func read(_ url:URL,limit:Int,exact:Int?=nil)throws->Data{
        let info=try url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey])
        guard info.isRegularFile==true,info.isSymbolicLink != true,
              let n=info.fileSize,n>0,n<=limit,exact.map({n==$0}) != false else{throw Invalid.extent}
        let d=try Data(contentsOf:url)
        guard d.count==n else{throw Invalid.extent}
        return d
    }
    private static func inherited(_ k:Key)->Bool{
        (-5...5).contains(k.x)&&(-5...4).contains(k.z)
    }
    convenience init(root:URL,sector:Sector,originalIndex:URL,terrain:V15RegionalTerrainPack,ancestryOnly:Bool=false)throws{
        guard terrain.revision==Self.terrainPin else{throw Invalid.identity}
        try self.init(root:root,sector:sector,expectedRevision:sector.pin,originalIndex:originalIndex,
                      terrainRevision:terrain.revision,meshDigest:terrain.meshDigest,ancestryOnly:ancestryOnly)
    }
    /// An injected digest checker is for portable regression fixtures.
    /// Production uses the fixed sector pin and the authenticated terrain.
    init(root:URL,sector:Sector,expectedRevision:String,originalIndex:URL,
         terrainRevision:String,meshDigest:(Key)->String?,
         verify:((Data,String)->Bool)?=nil,ancestryOnly:Bool=false)throws{
        let check=verify ?? Self.sha
        guard Self.digestOK(expectedRevision),terrainRevision==Self.terrainPin else{throw Invalid.identity}
        let data=try Self.read(root.appendingPathComponent("regional-roads.json"),limit:16*1024*1024)
        guard check(data,expectedRevision) else{throw Invalid.digest}
        let m=try JSONDecoder().decode(Manifest.self,from:data)
        guard m.schema=="nyc-v15-regional-classified-roads.v1",m.status=="candidate-not-active",
              m.sector==sector.rawValue,m.sourceTerrainSHA256==terrainRevision,
              m.sourceTerrainVerificationSHA256==Self.terrainVerification,
              m.sourceStaticSHA256==Self.originalStatic,m.cellMeters==64,m.coordinateStep==8192,
              m.triangleLimit==131072,m.visualTriangleLimit==Self.triangleLimit,
              m.cells.count==576,m.runtimeQualifiedCells.isEmpty,
              [m.sourceStaticIndexSHA256,m.sourceMaterialSHA256,m.sourceAttributesSHA256].allSatisfy(Self.digestOK)
        else{throw Invalid.identity}
        let original=try Self.read(originalIndex,limit:64*1024*1024)
        guard check(original,m.sourceStaticIndexSHA256) else{throw Invalid.digest}
        let s=try JSONDecoder().decode(StaticIndex.self,from:original)
        let material=s.materialProtocol.materials
        guard s.schema=="nyc-native-static.v1",s.binarySHA256==Self.originalStatic,
              s.materialProtocol.sha256==m.sourceMaterialSHA256,
              s.attributeProtocol.sha256==m.sourceAttributesSHA256,
              !material.isEmpty,material.count<=65536,material.allSatisfy(\.valid)
        else{throw Invalid.material}
        var rows=[Key:Row](),receipts=[Key:CellReceipt](),reasons=[String:Int]()
        var total=0,sources=0,review=0
        for r in m.cells{
            let k=r.key
            guard sector.contains(k),rows.updateValue(r,forKey:k)==nil,
                  r.sourceMeshSHA256==meshDigest(k),
                  r.sourceMeshSHA256.map(Self.digestOK) != false,
                  r.sourceCellSHA256.map(Self.digestOK) != false else{throw Invalid.identity}
            if r.status=="review"{
                guard let reason=r.reason,
                      ["inherited-world-excluded","terrain-unavailable","source-cell-missing",
                       "no-classified-ground","fragment-coverage","native-triangle-budget",
                       "visual-triangle-budget","no-contact-family","cell-area-coverage"].contains(reason),
                      r.pages==nil,r.triangles==nil,r.contactTriangles==nil else{throw Invalid.identity}
                if Self.inherited(k){
                    guard reason=="inherited-world-excluded" else{throw Invalid.identity}
                }else if r.sourceMeshSHA256==nil{
                    guard reason=="terrain-unavailable" else{throw Invalid.identity}
                }else if r.sourceCellSHA256==nil{
                    guard reason=="source-cell-missing" else{throw Invalid.identity}
                }
                reasons[reason,default:0]+=1;review+=1
                continue
            }
            guard r.status=="classified-candidate",!Self.inherited(k),r.reason==nil,
                  let mesh=r.sourceMeshSHA256,r.sourceCellSHA256 != nil,
                  let n=r.triangles,(1...Self.triangleLimit).contains(n),
                  let contact=r.contactTriangles,(1...min(n,131072)).contains(contact),
                  let source=r.sourceTriangles,(1...n).contains(source),
                  let pages=r.pages,(1...17).contains(pages.count) else{throw Invalid.identity}
            var cursor=0,bytes=0,largest=0
            for (i,p) in pages.enumerated(){
                guard p.page==i,p.firstTriangle==cursor,
                      p.stem=="\(k.x)_\(k.z)_p\(i)",(1...Self.pageLimit).contains(p.triangles),
                      p.request<=Self.maximumPageRequest,
                      [p.geometrySHA256,p.materialSHA256,p.attributeSHA256].allSatisfy(Self.digestOK)
                else{throw Invalid.identity}
                cursor+=p.triangles;bytes+=p.bytes;largest=max(largest,p.request)
            }
            guard cursor==n else{throw Invalid.extent}
            receipts[k] = .init(key:k,terrainSHA256:mesh,triangles:n,contactCandidates:contact,
                pageCount:pages.count,bytes:bytes,largestPageRequest:largest)
            total+=n;sources+=source
        }
        guard rows.count==576,receipts.count==m.admittedCells,review==m.reviewCells,
              total==m.triangles,sources==m.selectedSourceFragments,reasons==m.reviewReasons
        else{throw Invalid.identity}
        self.root=root;self.ancestryOnly=ancestryOnly;self.sector=sector;revision=expectedRevision;self.rows=rows
        self.receipts=receipts;self.verify=check;materialTable=material
        cellCount=receipts.count;triangleCount=total
    }
    var keys:[Key]{receipts.keys.sorted{a,b in a.x==b.x ? a.z<b.z:a.x<b.x}}
    func receipt(_ key:Key)->CellReceipt?{receipts[key]}
    /// Original immutable manifest facts, including held rows. This is a
    /// provenance query and does not read or install any geometry.
    func sourceCell(_ key:Key)->SourceCell?{
        guard let row=rows[key] else{return nil}
        let pages=(row.pages ?? []).map{
            SourcePage(page:$0.page,firstTriangle:$0.firstTriangle,triangles:$0.triangles,
                       geometrySHA256:$0.geometrySHA256,materialSHA256:$0.materialSHA256,
                       attributeSHA256:$0.attributeSHA256)
        }
        return .init(status:row.status,reason:row.reason,terrainSHA256:row.sourceMeshSHA256,
                     sourceSHA256:row.sourceCellSHA256,worldGeometrySHA256:row.geometrySHA256,pages:pages)
    }
    /// Only one uncompressed page is held internally. The callback must
    /// account for its own retained copies and discard the entire staged
    /// cell if any later page or final census fails.
    @discardableResult
    func stream(_ key:Key,requestBudget:Int,consume:(Page)throws->Void)throws->CellReceipt?{
        guard !ancestryOnly else{throw Invalid.identity}
        guard let row=rows[key],let pages=row.pages,let receipt=receipts[key] else{return nil}
        guard requestBudget>0,requestBudget>=receipt.largestPageRequest else{throw Invalid.budget}
        var count=0,contact=0
        for p in pages{
            func file(_ suffix:String,_ n:Int,_ digest:String)throws->Data{
                let data=try Self.read(root.appendingPathComponent(p.stem+suffix),limit:n,exact:n)
                guard verify(data,digest) else{throw Invalid.digest}
                return data
            }
            let g=try file(".metal",p.triangles*48,p.geometrySHA256)
            let m=try file(".mat",p.triangles*2,p.materialSHA256)
            let a=try file(".uvn",p.triangles*36,p.attributeSHA256)
            let c=try Self.validate(geometry:g,materials:m,attributes:a,triangles:p.triangles,
                                    table:materialTable)
            count+=p.triangles;contact+=c
            try consume(.init(key:key,index:p.page,firstTriangle:p.firstTriangle,triangles:p.triangles,
                              geometry:g,materials:m,attributes:a,contactCandidates:c))
        }
        guard count==receipt.triangles,contact==receipt.contactCandidates else{throw Invalid.identity}
        return receipt
    }

    /// Strict CPU validation for the exact retained vertex/material/attribute
    /// ABI; no normals, UVs, positions or colours are regenerated.
    static func validate(geometry:Data,materials:Data,attributes:Data,triangles:Int,
                         table:[V11MaterialDescriptor])throws->Int{
        guard (1...pageLimit).contains(triangles),geometry.count==triangles*48,
              materials.count==triangles*2,attributes.count==triangles*36 else{throw Invalid.extent}
        return try geometry.withUnsafeBytes{g in try materials.withUnsafeBytes{m in try attributes.withUnsafeBytes{a in
            func f(_ raw:UnsafeRawBufferPointer,_ i:Int)->Float{
                Float(bitPattern:UInt32(littleEndian:raw.loadUnaligned(fromByteOffset:i,as:UInt32.self)))
            }
            var contact=0
            for i in 0..<triangles{
                let mid=Int(UInt16(littleEndian:m.loadUnaligned(fromByteOffset:i*2,as:UInt16.self)))
                guard table.indices.contains(mid) else{throw Invalid.material}
                let mat=table[mid]
                guard ["road-surface","sidewalk","curb"].contains(mat.family) else{throw Invalid.material}
                if mat.family != "curb"{contact+=1}
                var points=[SIMD3<Double>]()
                var normal:UInt32?
                for j in 0..<3{
                    let p=i*48+j*16,q=i*36+j*12
                    let x=f(g,p),y=f(g,p+4),z=f(g,p+8)
                    let rgb=f(g,p+12),u=f(a,q+4),v=f(a,q+8)
                    let bits=UInt32(littleEndian:a.loadUnaligned(fromByteOffset:q,as:UInt32.self))
                    guard [x,y,z,rgb,u,v].allSatisfy(\.isFinite),
                          (0...64).contains(x),(0...64).contains(z),abs(y)<=10000,
                          Double(x)*8192==(Double(x)*8192).rounded(),
                          Double(z)*8192==(Double(z)*8192).rounded(),
                          rgb==Float(mat.legacyRGB),abs(u)<=1e6,abs(v)<=1e6,
                          bits&0x40000000 != 0,
                          bits&0x80000000 != 0 || (u==0 && v==0),
                          normal==nil || normal==bits else{throw Invalid.geometry}
                    normal=bits;points.append(.init(Double(x),Double(y),Double(z)))
                }
                let b=points[1]-points[0],c=points[2]-points[0]
                guard b.z*c.x-b.x*c.z>1e-9 else{throw Invalid.geometry}
            }
            return contact
        }}}
    }
}
