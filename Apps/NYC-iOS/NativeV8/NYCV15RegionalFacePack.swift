import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// Compact regional visual pages. Source-road and terrain ancestry are
/// checked through an already verified V15RegionalRoadPack. This class
/// intentionally has no contact-installation, scene or player authority.
final class V15RegionalFacePack {
    typealias Key=V15RegionalRoadPack.Key
    typealias Sector=V15RegionalRoadPack.Sector
    enum Invalid:Error,Equatable{
        case identity,digest,extent,geometry,budget
    }
    struct Receipt:Equatable{
        let key:Key
        let triangles,vertices,contactCandidates,pageCount:Int
        let payloadBytes,sourceBytes,requestBytes:Int
        let terrainSHA256,worldGeometrySHA256:String
        var renderBytes:Int{payloadBytes-pageCount*32}
    }
    private struct PageRow:Decodable{
        let page,firstTriangle,triangles,vertices,bytes:Int
        let offset:UInt64
        let sha256,sourceGeometrySHA256,sourceAttributeSHA256,sourceMaterialSHA256:String
        // A page is simultaneously held as packed raw bytes, expanded
        // source verification bytes, and four render slices. The extra
        // workspace covers vertex/reference validation and temporary data.
        var request:Int{bytes*3+triangles*86+vertices*64+65536}
    }
    private struct Row:Decodable{
        let x,z:Int
        let status:String
        let reason,sourceMeshSHA256,sourceCellSHA256,sourceWorldGeometrySHA256:String?
        let triangles,contactCandidates,vertices,bytes,sourceBytes:Int?
        let pages:[PageRow]?
        var key:Key{.init(x:x,z:z)}
    }
    private struct Manifest:Decodable{
        let schema,status,sector,sourceRoadSHA256,sourceRoadVerificationSHA256,sourceTerrainSHA256:String
        let materialTableSHA256:String
        let vertexBytes,faceBytes,indexBytes,materialBytes,cellMeters:Int
        let byteCount:UInt64
        let cells:[Row]
        let totals:[String:Int]
        let runtimeQualifiedCells:[Key]
    }
    private struct Verification:Decodable{
        let schema,status,sector,sourceFaceSHA256,sourceRoadSHA256,sourceTerrainSHA256:String
        let totals:[String:Int]
        let runtimeQualifiedCells:[Key]
    }
    static let maximumPageBytes=32+16000*76
    static let maximumPageRequest=16*1024*1024
    struct Retained:Equatable{
        let sector:Sector
        let revision,verification:String
        let cells,triangles,vertices,contactCandidates,pages,bytes,sourceBytes:Int
        var valid:Bool{
            V15RegionalRoadPack.digestOK(revision) && V15RegionalRoadPack.digestOK(verification) &&
                (1...576).contains(cells) && triangles>0 && vertices>0 && pages>=cells &&
                contactCandidates>0 && contactCandidates<=triangles &&
                bytes>0 && sourceBytes==triangles*86
        }
    }
    static let retained:[Sector:Retained]=[
        .nw:.init(sector:.nw,revision:"979aa4963443ec251aef49423d9b5126a8fc8a5b601e7855b14e62f42e682a08",
            verification:"97d4568e3a09401262ce729139709cf25afc183967c41386979ce0fcd36e5df3",
            cells:551,triangles:20386691,vertices:10299102,contactCandidates:12534775,pages:1535,bytes:532218216,sourceBytes:1753255426),
        .ne:.init(sector:.ne,revision:"4729b66375aff4abbf89b8f9a37a0c5787099736cd2666edacd65619d44741c3",
            verification:"2a3819be8a79a93c1578bbbbd57ec68a28f56f845181695251a456a839328d20",
            cells:476,triangles:18138597,vertices:9329958,contactCandidates:11079755,pages:1381,bytes:476860904,sourceBytes:1559919342),
        .sw:.init(sector:.sw,revision:"354e78fb23d1c4ccdeb0601ed60f29a15afa60f6c30e604e92b3d7d1406dcc91",
            verification:"26bd215b0792949e1a88c7b2b5560a0bc48df9595c8d9851f4de5684f4e48e6a",
            cells:551,triangles:21366325,vertices:10564705,contactCandidates:13010257,pages:1591,bytes:553206212,sourceBytes:1837503950),
        .se:.init(sector:.se,revision:"d2f3b27a1972f85f948ec8eb03568a3601883da2e08813cd05d742ca5156b526",
            verification:"3b629b10b08ff0ab388615b4d194636ed2cb94bea7dd2071a3a9fb10c8a48144",
            cells:485,triangles:18209557,vertices:9170861,contactCandidates:11160014,pages:1390,bytes:474814612,sourceBytes:1566021902)
    ]
    let sector:Sector
    let revision,sourceRevision:String
    let materialTable:[V11MaterialDescriptor]
    let cellCount,triangleCount,totalPayloadBytes,totalSourceBytes:Int
    private let payload:URL
    private let storage:V15RegionalPageStorage
    var storedPayloadBytes:Int{storage.storedBytes}
    private let rows:[Key:Row]
    private let receipts:[Key:Receipt]
    private let check:(Data,String)->Bool

    private static func hash(_ bytes:Data,_ expected:String)->Bool{
        #if canImport(CryptoKit)
        return SHA256.hash(data:bytes).map{String(format:"%02x",$0)}.joined()==expected
        #else
        return false
        #endif
    }
    private static func extent(_ url:URL)throws->Int{
        let r=try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
        guard r.isRegularFile==true,r.isSymbolicLink != true,let size=r.fileSize,size>0 else{throw Invalid.extent}
        return size
    }
    private static func read(_ url:URL,limit:Int)throws->Data{
        let size=try extent(url)
        guard size<=limit else{throw Invalid.extent}
        let d=try Data(contentsOf:url)
        guard d.count==size else{throw Invalid.extent}
        return d
    }
    /// Expected hashes are externally retained producer/independent verifier
    /// pins, not checksum strings read from the untrusted candidate itself.
    init(root:URL,source:V15RegionalRoadPack,expectedRevision:String,
         expectedVerification:String,verify:((Data,String)->Bool)?=nil)throws{
        let check=verify ?? Self.hash
        guard V15RegionalRoadPack.digestOK(expectedRevision),
              V15RegionalRoadPack.digestOK(expectedVerification) else{throw Invalid.identity}
        let raw=try Self.read(root.appendingPathComponent("regional-face-pages.json"),limit:16*1024*1024)
        let proof=try Self.read(root.appendingPathComponent("verification.json"),limit:65536)
        guard check(raw,expectedRevision),check(proof,expectedVerification) else{throw Invalid.digest}
        let m=try JSONDecoder().decode(Manifest.self,from:raw)
        let v=try JSONDecoder().decode(Verification.self,from:proof)
        guard m.schema=="nyc-v15-regional-face-pages.v1",m.status=="render-candidate-not-active",
              m.sector==source.sector.rawValue,m.sourceRoadSHA256==source.revision,
              m.sourceTerrainSHA256==V15RegionalRoadPack.terrainPin,
              V15RegionalRoadPack.digestOK(m.sourceRoadVerificationSHA256),
              m.vertexBytes==20,m.faceBytes==8,m.indexBytes==2,m.materialBytes==2,m.cellMeters==64,
              m.cells.count==576,m.runtimeQualifiedCells.isEmpty,
              v.schema=="nyc-v15-regional-face-verification.v1",v.status=="exact-render-bytes-verified",
              v.sector==m.sector,v.sourceFaceSHA256==expectedRevision,v.sourceRoadSHA256==source.revision,
              v.sourceTerrainSHA256==m.sourceTerrainSHA256,v.totals==m.totals,v.runtimeQualifiedCells.isEmpty
        else{throw Invalid.identity}
        let mat=try Self.read(root.appendingPathComponent("materials.json"),limit:8*1024*1024)
        guard V15RegionalRoadPack.digestOK(m.materialTableSHA256),check(mat,m.materialTableSHA256),
              try JSONDecoder().decode([V11MaterialDescriptor].self,from:mat)==source.materialTable
        else{throw Invalid.digest}
        let payload=root.appendingPathComponent("pages.bin")
        let storedExtent=try Self.extent(payload)
        guard m.byteCount>0,m.byteCount<=UInt64(V15RegionalPageStorage.maximumLogicalBytes),storedExtent<=Int(m.byteCount) else{throw Invalid.extent}
        let packed=storedExtent != Int(m.byteCount)
        var spans=[V15RegionalPageStorage.Span]()
        var rows=[Key:Row](),receipts=[Key:Receipt]()
        var next:UInt64=0
        var triangles=0,vertices=0,contacts=0,bytes=0,oldBytes=0,pageCount=0,held=0
        for r in m.cells{
            let k=r.key
            guard source.sector.contains(k),rows.updateValue(r,forKey:k)==nil,
                  let original=source.sourceCell(k),r.status==original.status,
                  r.sourceMeshSHA256==original.terrainSHA256,r.sourceCellSHA256==original.sourceSHA256
            else{throw Invalid.identity}
            if r.status=="review"{
                guard r.reason==original.reason,r.pages==nil,r.triangles==nil,
                      source.receipt(k)==nil else{throw Invalid.identity}
                held+=1;continue
            }
            guard r.status=="classified-candidate",r.reason==nil,
                  let originalReceipt=source.receipt(k),
                  let terrain=r.sourceMeshSHA256,let world=r.sourceWorldGeometrySHA256,
                  world==original.worldGeometrySHA256,V15RegionalRoadPack.digestOK(world),
                  let n=r.triangles,n==originalReceipt.triangles,
                  let c=r.contactCandidates,c==originalReceipt.contactCandidates,
                  let list=r.pages,list.count==originalReceipt.pageCount,list.count==original.pages.count
            else{throw Invalid.identity}
            var cursor=0,kVertices=0,kBytes=0,kOld=0,request=0
            for (i,p) in list.enumerated(){
                let q=original.pages[i]
                guard p.page==i,q.page==i,p.firstTriangle==cursor,q.firstTriangle==cursor,
                      p.triangles==q.triangles,(1...16000).contains(p.triangles),
                      (1...3*p.triangles).contains(p.vertices),p.vertices<=48000,
                      p.bytes==32+p.vertices*20+p.triangles*16,p.bytes<=Self.maximumPageBytes,
                      p.offset==next,p.request+(packed ? V15RegionalPageStorage.workspace(p.bytes):0)<=Self.maximumPageRequest,
                      V15RegionalRoadPack.digestOK(p.sha256),
                      p.sourceGeometrySHA256==q.geometrySHA256,
                      p.sourceAttributeSHA256==q.attributeSHA256,
                      p.sourceMaterialSHA256==q.materialSHA256
                else{throw Invalid.identity}
                next+=UInt64(p.bytes);cursor+=p.triangles;kVertices+=p.vertices
                kBytes+=p.bytes;kOld+=p.triangles*86
                spans.append(.init(offset:p.offset,bytes:p.bytes))
                request=max(request,p.request+(packed ? V15RegionalPageStorage.workspace(p.bytes):0))
            }
            guard cursor==n,kVertices==r.vertices,kBytes==r.bytes,kOld==r.sourceBytes,
                  kOld==originalReceipt.bytes else{throw Invalid.extent}
            receipts[k] = .init(key:k,triangles:n,vertices:kVertices,contactCandidates:c,pageCount:list.count,
                               payloadBytes:kBytes,sourceBytes:kOld,requestBytes:request,
                               terrainSHA256:terrain,worldGeometrySHA256:world)
            triangles+=n;vertices+=kVertices;contacts+=c;bytes+=kBytes;oldBytes+=kOld;pageCount+=list.count
        }
        let totals=["cells":receipts.count,"triangles":triangles,"contactCandidates":contacts,
                    "vertices":vertices,"bytes":bytes,"sourceBytes":oldBytes,"pages":pageCount,"reviewCells":held]
        guard totals.allSatisfy({m.totals[$0.key] ?? 0 == $0.value}),
              m.totals.keys.allSatisfy({totals[$0] != nil}),
              receipts.count==source.cellCount,triangles==source.triangleCount,
              rows.count==576,next==m.byteCount,UInt64(bytes)==next else{throw Invalid.identity}
        storage=try V15RegionalPageStorage(url:payload,logicalBytes:bytes,manifestSHA256:expectedRevision,spans:spans)
        self.payload=payload;self.rows=rows;self.receipts=receipts;self.check=check
        sector=source.sector;revision=expectedRevision;sourceRevision=source.revision
        materialTable=source.materialTable;cellCount=receipts.count;triangleCount=triangles
        totalPayloadBytes=bytes;totalSourceBytes=oldBytes
    }
    /// A real, previously verified producer can be selected only by its
    /// exact retained identity. This does not create a world activation.
    convenience init(retained root:URL,source:V15RegionalRoadPack,
                     verify:((Data,String)->Bool)?=nil)throws{
        guard let pin=Self.retained[source.sector],pin.valid,
              source.revision==source.sector.pin else{throw Invalid.identity}
        try self.init(root:root,source:source,expectedRevision:pin.revision,
                      expectedVerification:pin.verification,verify:verify)
        let all=receipts.values
        guard cellCount==pin.cells,triangleCount==pin.triangles,
              totalPayloadBytes==pin.bytes,totalSourceBytes==pin.sourceBytes,
              all.reduce(0,{$0+$1.vertices})==pin.vertices,
              all.reduce(0,{$0+$1.contactCandidates})==pin.contactCandidates,
              all.reduce(0,{$0+$1.pageCount})==pin.pages else{throw Invalid.identity}
    }
    func receipt(_ key:Key)->Receipt?{receipts[key]}
    var keys:[Key]{receipts.keys.sorted{a,b in a.x==b.x ? a.z<b.z:a.x<b.x}}
    /// Independent file handle per visit. Caller owns transactional staging;
    /// no partial receipt escapes a failed read or callback.
    @discardableResult
    func stream(_ key:Key,budget:Int,consume:(V15FaceRoadPage)throws->Void)throws->Receipt?{
        guard let row=rows[key],let pages=row.pages,let receipt=receipts[key] else{return nil}
        guard budget>=receipt.requestBytes else{throw Invalid.budget}
        let f=try FileHandle(forReadingFrom:payload)
        defer{try? f.close()}
        var n=0,k=0,b=0,c=0
        for p in pages{
            let raw=try storage.read(f,span:.init(offset:p.offset,bytes:p.bytes))
            guard check(raw,p.sha256) else{throw Invalid.digest}
            let page=try Self.decode(raw,key:key,index:p.page,triangles:p.triangles,vertices:p.vertices)
            let expanded=page.expand()
            guard check(expanded.positions,p.sourceGeometrySHA256),check(expanded.attributes,p.sourceAttributeSHA256),
                  check(page.materials,p.sourceMaterialSHA256) else{throw Invalid.digest}
            c+=try V15RegionalRoadPack.validate(geometry:expanded.positions,materials:page.materials,
                                               attributes:expanded.attributes,triangles:page.triangles,table:materialTable)
            n+=page.triangles;k+=page.vertexCount;b+=page.bytes
            try consume(page)
        }
        guard n==receipt.triangles,k==receipt.vertices,b==receipt.renderBytes,c==receipt.contactCandidates
        else{throw Invalid.identity}
        return receipt
    }

    /// A connected visual batch already contains its original packed
    /// page slices. Reconstruct the canonical page header and authenticate
    /// the full retained bytes against the same immutable source row.
    /// This avoids a second storage read/inflate; validation and the
    /// conservative original reservation remain unchanged.
    @discardableResult
    func replayRetained(_ key:Key,pages retained:[V15FaceRoadPage],budget:Int,
                        consume:(V15FaceRoadPage)throws->Void)throws->Receipt?{
        guard let row=rows[key],let pages=row.pages,let receipt=receipts[key] else{return nil}
        guard budget>=receipt.requestBytes else{throw Invalid.budget}
        guard retained.count==pages.count else{throw Invalid.identity}
        var n=0,k=0,b=0,c=0
        for (p,input) in zip(pages,retained){
            guard input.triangles==p.triangles,input.vertexCount==p.vertices,
                  input.vertices.count==p.vertices*20,input.indices.count==p.triangles*6,
                  input.faces.count==p.triangles*8,input.materials.count==p.triangles*2,
                  input.bytes+32==p.bytes else{throw Invalid.extent}
            var raw=Data(capacity:p.bytes)
            raw.append(contentsOf:"NYCFC001".utf8)
            for word in [UInt32(bitPattern:Int32(key.x)),UInt32(bitPattern:Int32(key.z)),
                         UInt32(p.page),UInt32(p.triangles),UInt32(p.vertices),UInt32(0)]{
                var little=word.littleEndian
                withUnsafeBytes(of:&little){raw.append(contentsOf:$0)}
            }
            raw.append(input.vertices);raw.append(input.indices)
            raw.append(input.faces);raw.append(input.materials)
            guard raw.count==p.bytes,check(raw,p.sha256) else{throw Invalid.digest}
            // The canonical decoder retains its vertex/index safety checks,
            // including for the deliberately injected fixture verifier.
            let page=try Self.decode(raw,key:key,index:p.page,triangles:p.triangles,vertices:p.vertices)
            let expanded=page.expand()
            guard check(expanded.positions,p.sourceGeometrySHA256),
                  check(expanded.attributes,p.sourceAttributeSHA256),
                  check(page.materials,p.sourceMaterialSHA256) else{throw Invalid.digest}
            c+=try V15RegionalRoadPack.validate(geometry:expanded.positions,materials:page.materials,
                attributes:expanded.attributes,triangles:page.triangles,table:materialTable)
            n+=page.triangles;k+=page.vertexCount;b+=page.bytes
            try consume(page)
        }
        guard n==receipt.triangles,k==receipt.vertices,b==receipt.renderBytes,c==receipt.contactCandidates
        else{throw Invalid.identity}
        return receipt
    }

    private struct VertexWords:Hashable{
        let x,y,z,u,v:UInt32
    }
    static func decode(_ raw:Data,key:Key,index:Int,triangles:Int,vertices:Int)throws->V15FaceRoadPage{
        guard key.valid,(0...16).contains(index),(1...16000).contains(triangles),
              (1...min(48000,triangles*3)).contains(vertices),
              raw.count==32+vertices*20+triangles*16,raw.count<=maximumPageBytes,
              raw.prefix(8)==Data("NYCFC001".utf8) else{throw Invalid.extent}
        return try raw.withUnsafeBytes{p in
            func word(_ at:Int)->UInt32{UInt32(littleEndian:p.loadUnaligned(fromByteOffset:at,as:UInt32.self))}
            func short(_ at:Int)->UInt16{UInt16(littleEndian:p.loadUnaligned(fromByteOffset:at,as:UInt16.self))}
            guard Int32(bitPattern:word(8))==key.x,Int32(bitPattern:word(12))==key.z,
                  word(16)==index,word(20)==triangles,word(24)==vertices,word(28)==0 else{throw Invalid.identity}
            let endV=32+vertices*20,endI=endV+triangles*6,endF=endI+triangles*8
            var used=Array(repeating:false,count:vertices)
            var unique=Set<VertexWords>()
            unique.reserveCapacity(vertices)
            for i in 0..<vertices{
                let at=32+i*20
                let w=VertexWords(x:word(at),y:word(at+4),z:word(at+8),u:word(at+12),v:word(at+16))
                let x=Float(bitPattern:w.x),y=Float(bitPattern:w.y),z=Float(bitPattern:w.z)
                let u=Float(bitPattern:w.u),v=Float(bitPattern:w.v)
                guard [x,y,z,u,v].allSatisfy(\.isFinite), (0...64).contains(x),(0...64).contains(z),
                      abs(y)<=10000,abs(u)<=1e6,abs(v)<=1e6,unique.insert(w).inserted else{throw Invalid.geometry}
            }
            for i in 0..<(triangles*3){
                let j=Int(short(endV+i*2))
                guard j<vertices else{throw Invalid.geometry}
                used[j]=true
            }
            guard used.allSatisfy({$0}) else{throw Invalid.geometry}
            return .init(vertices:raw.subdata(in:32..<endV),indices:raw.subdata(in:endV..<endI),
                         faces:raw.subdata(in:endI..<endF),materials:raw.subdata(in:endF..<raw.count),
                         vertexCount:vertices,triangles:triangles)
        }
    }
}


/// Exact road contact *candidate* from the same compact face bytes used
/// for rendering. Original material classes select candidate triangles.
/// This does not establish overlap precedence against terrain/pads, a
/// surveyed physics lease, native installation or continuous traversal.
enum V15RegionalContactGeometry{
    typealias Key=V15RegionalTerrainPack.Key
    enum Invalid:Error,Equatable{case extent,identity,material,geometry,budget,digest}
    static let maximumReservation=48*1024*1024
    struct Page{
        let world:Data
        let contact:Data
        let roadTriangles,sidewalkTriangles,curbTriangles:Int
        var contactTriangles:Int{roadTriangles+sidewalkTriangles}
        var triangles:Int{contactTriangles+curbTriangles}
    }
    struct Candidate{
        let receipt:V15RegionalFacePack.Receipt
        let contact:Data
        let roadTriangles,sidewalkTriangles,curbTriangles:Int
        let reservedBytes:Int
        var contactTriangles:Int{roadTriangles+sidewalkTriangles}
        var canInstallNativeContact:Bool{false}
    }
    struct TerrainCandidate{
        let key:Key
        let sourceTileSHA256:String
        let triangles:Int
        let contact:Data
        let reservedBytes:Int
    }
    /// Base surveyed terrain is a separate support layer from road and
    /// sidewalk. Preserve every original triangle; no simplification,
    /// quantization, winding repair or inferred coverage is permitted.
    static func terrainReservation(_ cell:V15RegionalTerrainPack.Cell)throws->Int{
        let triangles=cell.triangleCount
        guard cell.key.valid,!cell.inherited,
              V15RegionalRoadPack.digestOK(cell.sourceTileSHA256),
              (1...131072).contains(triangles),
              cell.indices.count==triangles*3,
              (3...393216).contains(cell.vertices.count),
              cell.vertices.count<=triangles*3 else{throw Invalid.extent}
        return triangles*36+65536
    }
    static func projectTerrain(_ cell:V15RegionalTerrainPack.Cell)throws->TerrainCandidate{
        let charge=try terrainReservation(cell),triangles=cell.triangleCount
        let originX=Float(cell.key.x)*64,originZ=Float(cell.key.z)*64
        var output=Data(count:triangles*36)
        try cell.vertices.withUnsafeBufferPointer{vertices in
            try cell.indices.withUnsafeBufferPointer{indices in
                try output.withUnsafeMutableBytes{raw in
                    guard let base=raw.baseAddress else{throw Invalid.extent}
                    for i in 0..<triangles{
                        let ia=indices[i*3],ib=indices[i*3+1],ic=indices[i*3+2]
                        guard ia<vertices.count,ib<vertices.count,ic<vertices.count,
                              ia != ib,ib != ic,ic != ia else{throw Invalid.geometry}
                        let a=vertices[Int(ia)],b=vertices[Int(ib)],c=vertices[Int(ic)]
                        let wa=SIMD3(a.x+originX,a.y,a.z+originZ)
                        let wb=SIMD3(b.x+originX,b.y,b.z+originZ)
                        let wc=SIMD3(c.x+originX,c.y,c.z+originZ)
                        let u=wb-wa,v=wc-wa
                        // Match the C++ surveyed-ground determinant after
                        // Float32 world translation, not merely in local space.
                        let det=Double(u.x)*Double(v.z)-Double(u.z)*Double(v.x)
                        guard det < -1e-9 else{throw Invalid.geometry}
                        for j in 0..<3{
                            let p=j==0 ? a:(j==1 ? b:c)
                            guard [p.x,p.y,p.z].allSatisfy(\.isFinite),
                                  (0...64).contains(p.x),(0...64).contains(p.z),
                                  abs(p.y)<=10000 else{throw Invalid.geometry}
                            let words=[(p.x+originX).bitPattern,p.y.bitPattern,(p.z+originZ).bitPattern]
                            for axis in 0..<3{
                                let le=words[axis].littleEndian
                                base.advanced(by:i*36+j*12+axis*4)
                                    .storeBytes(of:le,as:UInt32.self)
                            }
                        }
                    }
                }
            }
        }
        return .init(key:cell.key,sourceTileSHA256:cell.sourceTileSHA256,
                     triangles:triangles,contact:output,reservedBytes:charge)
    }
    static func reservation(_ receipt:V15RegionalFacePack.Receipt)throws->Int{
        guard receipt.key.valid,
              (1...V15RegionalRoadPack.triangleLimit).contains(receipt.triangles),
              (1...receipt.triangles).contains(receipt.contactCandidates),
              (1...V15RegionalFacePack.maximumPageRequest).contains(receipt.requestBytes)
        else{throw Invalid.extent}
        // Full ordered world digest stream, filtered contact output, one
        // decoded page and two bounded temporary projection streams.
        let result=receipt.requestBytes + 36*(receipt.triangles+receipt.contactCandidates) +
            72*V15RegionalRoadPack.pageLimit + 65536
        guard result<=maximumReservation else{throw Invalid.budget}
        return result
    }
    static func project(_ page:V15FaceRoadPage,key:Key,families:[String])throws->Page{
        guard key.valid,(1...V15RegionalRoadPack.pageLimit).contains(page.triangles),
              (1...min(48000,page.triangles*3)).contains(page.vertexCount),
              page.vertices.count==page.vertexCount*20,
              page.indices.count==page.triangles*6,
              page.materials.count==page.triangles*2,
              page.faces.count==page.triangles*8,
              !families.isEmpty,families.count<=65536 else{throw Invalid.extent}
        var road=0,walk=0,curb=0
        var classes=[UInt8]();classes.reserveCapacity(page.triangles)
        try page.materials.withUnsafeBytes{m in
            for i in 0..<page.triangles{
                let id=Int(UInt16(littleEndian:m.loadUnaligned(fromByteOffset:i*2,as:UInt16.self)))
                guard families.indices.contains(id) else{throw Invalid.material}
                switch families[id]{
                case "road-surface":road+=1;classes.append(1)
                case "sidewalk":walk+=1;classes.append(2)
                case "curb":curb+=1;classes.append(0)
                default:throw Invalid.material
                }
            }
        }
        let originX=Float(key.x)*64,originZ=Float(key.z)*64
        var world=Data(count:page.triangles*36)
        var contact=Data(count:(road+walk)*36)
        var contactOffset=0
        try page.vertices.withUnsafeBytes{v in
            try page.indices.withUnsafeBytes{idx in
                try world.withUnsafeMutableBytes{w in
                    try contact.withUnsafeMutableBytes{c in
                        func word(_ offset:Int)->UInt32{
                            UInt32(littleEndian:v.loadUnaligned(fromByteOffset:offset,as:UInt32.self))
                        }
                        for i in 0..<page.triangles{
                            var points=[SIMD3<Double>]()
                            points.reserveCapacity(3)
                            let solid=classes[i] != 0
                            for j in 0..<3{
                                let k=Int(UInt16(littleEndian:idx.loadUnaligned(fromByteOffset:(i*3+j)*2,as:UInt16.self)))
                                guard k<page.vertexCount else{throw Invalid.geometry}
                                let x=Float(bitPattern:word(k*20))
                                let y=Float(bitPattern:word(k*20+4))
                                let z=Float(bitPattern:word(k*20+8))
                                guard [x,y,z].allSatisfy(\.isFinite),
                                      (0...64).contains(x),(0...64).contains(z),abs(y)<=10000
                                else{throw Invalid.geometry}
                                points.append(.init(Double(x),Double(y),Double(z)))
                                // Match producer float32 translation and
                                // preserve height bits exactly. Never lift
                                // or quantize a triangle to make a seam pass.
                                let words=[(x+originX).bitPattern,y.bitPattern,(z+originZ).bitPattern]
                                for a in 0..<3{
                                    let n=words[a].littleEndian
                                    w.storeBytes(of:n,toByteOffset:i*36+j*12+a*4,as:UInt32.self)
                                    if solid{c.storeBytes(of:n,toByteOffset:contactOffset+j*12+a*4,as:UInt32.self)}
                                }
                            }
                            let a=points[1]-points[0],b=points[2]-points[0]
                            guard a.z*b.x-a.x*b.z>1e-9 else{throw Invalid.geometry}
                            if solid{contactOffset+=36}
                        }
                    }
                }
            }
        }
        guard contactOffset==contact.count,road+walk+curb==page.triangles else{throw Invalid.identity}
        return .init(world:world,contact:contact,roadTriangles:road,sidewalkTriangles:walk,curbTriangles:curb)
    }
}
extension V15RegionalFacePack{
    /// Source world-coordinate digest is authenticated by the retained
    /// original manifest, not calculated from a self-declared receipt.
    /// No contact result escapes until all pages and the final digest pass.
    func deriveContactCandidate(_ key:Key,budget:Int,
                                retainedPages:[V15FaceRoadPage]?=nil)throws->V15RegionalContactGeometry.Candidate?{
        typealias C=V15RegionalContactGeometry
        guard let expected=receipt(key) else{return nil}
        let charge=try C.reservation(expected)
        guard budget>=charge,budget<=C.maximumReservation else{throw C.Invalid.budget}
        let families=materialTable.map(\.family)
        var world=Data();world.reserveCapacity(expected.triangles*36)
        var contact=Data();contact.reserveCapacity(expected.contactCandidates*36)
        var road=0,walk=0,curb=0
        func projectPage(_ page:V15FaceRoadPage)throws{
            let p=try C.project(page,key:key,families:families)
            guard p.world.count<=expected.triangles*36-world.count,
                  p.contact.count<=expected.contactCandidates*36-contact.count else{throw C.Invalid.extent}
            world.append(p.world);contact.append(p.contact)
            road+=p.roadTriangles;walk+=p.sidewalkTriangles;curb+=p.curbTriangles
        }
        let result:Receipt?
        if let retainedPages{
            result=try replayRetained(key,pages:retainedPages,budget:expected.requestBytes,consume:projectPage)
        }else{
            result=try stream(key,budget:expected.requestBytes,consume:projectPage)
        }
        guard result==expected,world.count==expected.triangles*36,
              contact.count==expected.contactCandidates*36,road+walk==expected.contactCandidates,
              road+walk+curb==expected.triangles else{throw C.Invalid.identity}
        guard check(world,expected.worldGeometrySHA256) else{throw C.Invalid.digest}
        return .init(receipt:expected,contact:contact,roadTriangles:road,sidewalkTriangles:walk,
                     curbTriangles:curb,reservedBytes:charge)
    }
}
