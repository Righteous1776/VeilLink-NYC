import Foundation
#if canImport(Compression)
import Compression
#endif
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

 /// Disk transport only. The already pinned NYCFC001 page SHA256 remains
 /// the authority after reconstruction. The table cannot confer contact,
 /// ownership or world activation. Keep independent per-visit file handles.
final class V15RegionalPageStorage {
    enum Invalid:Error,Equatable {
        case extent,identity,table,codec,unavailable,decode
    }
    struct Span:Equatable {
        let offset:UInt64
        let bytes:Int
    }
    private struct Entry {
        let physical:UInt64
        let stored,mode:Int
        let span:Span
    }
    static let maximumLogicalBytes=640*1024*1024
    static let maximumPages=576*17
    static let maximumPageBytes=32+16000*76
    static let headerBytes=64
    static let entryBytes=32
    private static let magic=Data("NYCRPG01".utf8)
    private let rows:[UInt64:Entry]
    let storedBytes:Int
    let logicalBytes:Int
    var isPacked:Bool{!rows.isEmpty}

    // Additional disk transport buffers: stored + inflated + reconstructed.
    // Original page decoding and validation retain their separate charge.
    static func workspace(_ bytes:Int)->Int{3*bytes+65536}

    private static func extent(_ url:URL)throws->Int{
        // URL resourceValues may cache fileSize on Apple platforms across
        // rewrites of a URL value. Use fresh filesystem metadata instead.
        let attrs=try FileManager.default.attributesOfItem(atPath:url.path)
        guard attrs[.type] as? FileAttributeType == .typeRegular,
              let number=attrs[.size] as? NSNumber,
              (1...UInt64(maximumLogicalBytes)).contains(number.uint64Value) else{throw Invalid.extent}
        return Int(number.uint64Value)
    }
    private static func digestBytes(_ value:String)throws->Data{
        guard value.utf8.count==64 else{throw Invalid.identity}
        let ascii=Array(value.utf8)
        func digit(_ v:UInt8)throws->UInt8{
            if (48...57).contains(v){return v-48}
            if (97...102).contains(v){return v-87}
            throw Invalid.identity
        }
        var data=Data(capacity:32)
        for i in stride(from:0,to:64,by:2){
            let hi=try digit(ascii[i]),lo=try digit(ascii[i+1])
            data.append((hi<<4)|lo)
        }
        return data
    }
    private static func word(_ data:Data,_ offset:Int,_ width:Int)->UInt64{
        var value:UInt64=0
        for i in 0..<width{value |= UInt64(data[offset+i]) << (8*i)}
        return value
    }
    private static func exactRead(_ f:FileHandle,offset:UInt64,length:Int)throws->Data{
        guard length>0,length<=max(maximumPageBytes,maximumPages*entryBytes) else{throw Invalid.extent}
        try f.seek(toOffset:offset)
        var data=Data(capacity:length)
        while data.count<length{
            guard let part=try f.read(upToCount:length-data.count),!part.isEmpty else{throw Invalid.extent}
            data.append(part)
        }
        return data
    }
    init(url:URL,logicalBytes:Int,manifestSHA256:String,spans:[Span])throws{
        let hash=try Self.digestBytes(manifestSHA256)
        guard (1...Self.maximumLogicalBytes).contains(logicalBytes),
              (1...Self.maximumPages).contains(spans.count) else{throw Invalid.extent}
        var logical:UInt64=0
        for span in spans{
            guard span.offset==logical,(33...Self.maximumPageBytes).contains(span.bytes),
                  logical<=UInt64(logicalBytes),UInt64(span.bytes)<=UInt64(logicalBytes)-logical
            else{throw Invalid.table}
            logical+=UInt64(span.bytes)
        }
        guard logical==UInt64(logicalBytes) else{throw Invalid.table}
        let actual=try Self.extent(url)
        guard actual<=logicalBytes else{throw Invalid.extent}
        self.logicalBytes=logicalBytes;storedBytes=actual
        if actual==logicalBytes{rows=[:];return}
        guard actual>Self.headerBytes else{throw Invalid.extent}
        let file=try FileHandle(forReadingFrom:url)
        defer{try? file.close()}
        guard try file.seekToEnd()==UInt64(actual) else{throw Invalid.extent}
        let header=try Self.exactRead(file,offset:0,length:Self.headerBytes)
        guard header.prefix(8)==Self.magic,Self.word(header,8,8)==UInt64(logicalBytes),
              Self.word(header,16,4)==UInt64(spans.count),Self.word(header,20,4)==UInt64(Self.entryBytes),
              header.subdata(in:24..<56)==hash,Self.word(header,56,8)==0 else{throw Invalid.identity}
        let tableBytes=spans.count*Self.entryBytes
        guard tableBytes<=actual-Self.headerBytes else{throw Invalid.extent}
        let table=try Self.exactRead(file,offset:UInt64(Self.headerBytes),length:tableBytes)
        var physical=UInt64(Self.headerBytes+tableBytes)
        var entries=[UInt64:Entry]();entries.reserveCapacity(spans.count)
        for (i,span) in spans.enumerated(){
            let base=i*Self.entryBytes
            let offset=Self.word(table,base,8),start=Self.word(table,base+8,8)
            let raw=Int(Self.word(table,base+16,4)),stored=Int(Self.word(table,base+20,4))
            let mode=Int(Self.word(table,base+24,4)),reserved=Self.word(table,base+28,4)
            guard offset==span.offset,start==physical,raw==span.bytes,
                  (0...2).contains(mode),reserved==0,stored>0,stored<=raw,
                  (mode==0)==(stored==raw),physical<=UInt64(actual),
                  UInt64(stored)<=UInt64(actual)-physical else{throw Invalid.table}
            entries[offset] = .init(physical:physical,stored:stored,mode:mode,span:span)
            physical+=UInt64(stored)
        }
        guard physical==UInt64(actual),entries.count==spans.count,
              try file.seekToEnd()==physical else{throw Invalid.table}
        rows=entries
    }
    /// Inverse transpose of the independent vertex, index, face and material
    /// record arrays. No float conversion: signed zero and all bits survive.
    static func untranspose(_ data:Data)throws->Data{
        guard data.count>=32,data.count<=maximumPageBytes,
              data.prefix(8)==Data("NYCFC001".utf8),word(data,28,4)==0 else{throw Invalid.decode}
        let n=Int(word(data,20,4)),k=Int(word(data,24,4))
        guard (1...16000).contains(n),(1...min(48000,3*n)).contains(k),
              data.count==32+20*k+16*n else{throw Invalid.decode}
        var result=Data(count:data.count)
        result.withUnsafeMutableBytes{(dst:UnsafeMutableRawBufferPointer) in
            data.withUnsafeBytes{(src:UnsafeRawBufferPointer) in
                guard let out=dst.bindMemory(to:UInt8.self).baseAddress,
                      let input=src.bindMemory(to:UInt8.self).baseAddress else{return}
                for i in 0..<32{out[i]=input[i]}
                var start=32
                for (count,stride) in [(k,20),(n,6),(n,8),(n,2)]{
                    for field in 0..<stride{
                        let plane=start+field*count
                        for row in 0..<count{out[start+row*stride+field]=input[plane+row]}
                    }
                    start+=count*stride
                }
            }
        }
        return result
    }
    static func decode(mode:Int,stored:Data,expected:Int)throws->Data{
        guard (33...maximumPageBytes).contains(expected),stored.count>0,
              stored.count<=expected else{throw Invalid.extent}
        if mode==0{
            guard stored.count==expected else{throw Invalid.codec}
            return stored
        }
        guard (1...2).contains(mode),stored.count<expected else{throw Invalid.codec}
        #if canImport(Compression)
        // Match the existing V14 raw DEFLATE decoder. Extra output byte
        // detects oversize streams. Caller still validates exact page SHA.
        var decoded=Data(count:expected+1)
        let written=decoded.withUnsafeMutableBytes{(dst:UnsafeMutableRawBufferPointer) in
            stored.withUnsafeBytes{(src:UnsafeRawBufferPointer) in
                compression_decode_buffer(dst.bindMemory(to:UInt8.self).baseAddress!,expected+1,
                    src.bindMemory(to:UInt8.self).baseAddress!,stored.count,nil,COMPRESSION_ZLIB)
            }
        }
        guard written==expected else{throw Invalid.decode}
        decoded.removeLast()
        return mode==2 ? try untranspose(decoded):decoded
        #else
        // Linux native raw fixtures are supported. The Apple compressed
        // ABI must be verified on Apple SDK, never simulated as passing.
        throw Invalid.unavailable
        #endif
    }
    func read(_ file:FileHandle,span:Span)throws->Data{
        guard (33...Self.maximumPageBytes).contains(span.bytes),
              span.offset<=UInt64(logicalBytes),
              UInt64(span.bytes)<=UInt64(logicalBytes)-span.offset else{throw Invalid.extent}
        if !isPacked{return try Self.exactRead(file,offset:span.offset,length:span.bytes)}
        guard let row=rows[span.offset],row.span==span else{throw Invalid.table}
        let data=try Self.exactRead(file,offset:row.physical,length:row.stored)
        return try Self.decode(mode:row.mode,stored:data,expected:span.bytes)
    }
}
