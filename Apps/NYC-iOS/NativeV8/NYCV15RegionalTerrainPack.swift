import Foundation
#if canImport(Compression)
import Compression
#endif
#if canImport(CryptoKit)
import CryptoKit
#endif

/// Offline random-access terrain-only candidate. No world admission,
/// road contact conversion or physics-install API is exposed by this type.
final class V15RegionalTerrainPack {
    enum Invalid: Error, Equatable {
        case extent, identity, digest, topology, budget
    }
    struct Key: Hashable, Codable {
        let x,z:Int
        var valid:Bool{(-24..<24).contains(x) && (-24..<24).contains(z)}
    }
    struct Cell {
        let key:Key
        let inherited:Bool
        let sourceTileSHA256:String
        let vertices:[SIMD3<Float>]
        let indices:[UInt32]
        var triangleCount:Int{indices.count/3}
        var residentBytes:Int{
            vertices.count*MemoryLayout<SIMD3<Float>>.stride+indices.count*MemoryLayout<UInt32>.stride
        }
    }
    private struct Row:Decodable{
        let x,z:Int
        let status:String
        let offset:UInt64
        let bytes,vertices,triangles,sourceQuads:Int
        let sha256,sourceTileSHA256:String
        let maximumInheritedDisplacement:Double
        var key:Key{.init(x:x,z:z)}
        var residentBytes:Int{vertices*16+triangles*12}
        // Charge raw payload plus decoded storage and a conservative copy
        // for allocator alignment before performing any IO.
        var requestBytes:Int{bytes+2*residentBytes+65536}
    }
    private struct Held:Decodable{
        let x,z:Int
        let reason:String
        var key:Key{.init(x:x,z:z)}
    }
    private struct Manifest:Decodable{
        let schema,status,verticalDatum,sourceIndexSHA256,sourceParentSHA256:String
        let cellMeters,sourceSpacingMeters,requestedCells,indexedSurveyCells,geometryCells,inheritedCells:Int
        let byteCount:UInt64
        let rows:[Row]
        let held:[Held]
        let absent:[[Int]]
        let runtimeQualifiedCells:[Key]
        let roadQualifiedCells:[Key]
        let summary:[String:Int]
    }
    private struct Verification:Decodable{
        let schema,status,sourceMeshSHA256:String
        let geometryCells,heldCells,absentCells,verifiedSeams:Int
        let maximumSourceDisplacement:Double
        let runtimeQualifiedCells:[Key]
        let summary:[String:Int]
    }
    static let parentRevision="0774e3621fe6394a3843462fffd9e11aa784e764bb6c3b2989724a0cae83760b"
    static let maximumPayload=8*1024*1024
    static let maximumRequest=24*1024*1024
    static let maximumCache=48*1024*1024
    let revision:String
    let sourceRevision:String
    let geometryCount,inheritedCount,heldCount,absentCount:Int
    private let rows:[Key:Row]
    private let file:FileHandle
    private let storage:V15RegionalPageStorage
    var storedPayloadBytes:Int{storage.storedBytes}
    var logicalPayloadBytes:Int{storage.logicalBytes}
    private let verify:(Data,String)->Bool
    private let budget:Int
    private let lock=NSLock()
    private var order=[Key]()
    private var cache=[Key:Cell]()
    private var charged=0

    private static func digestOK(_ value:String)->Bool{
        value.utf8.count==64 && value.utf8.allSatisfy{(48...57).contains($0)||(97...102).contains($0)}
    }
    private static func hash(_ data:Data,_ expected:String)->Bool{
        #if canImport(CryptoKit)
        return SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()==expected
        #else
        return false
        #endif
    }
    private static func read(_ url:URL,limit:Int)throws->Data{
        let r=try url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey])
        guard r.isRegularFile==true,r.isSymbolicLink != true,let n=r.fileSize,(1...limit).contains(n)
        else{throw Invalid.extent}
        let data=try Data(contentsOf:url)
        guard data.count==n else{throw Invalid.extent}
        return data
    }
    /// Both expected hashes come from the retained, independently verified
    /// producer receipt. Never trust a sibling checksum file as authority.
    init(root:URL,expectedRevision:String,expectedVerification:String,
         budget:Int=24*1024*1024,verify:((Data,String)->Bool)?=nil)throws{
        let check=verify ?? Self.hash
        guard Self.digestOK(expectedRevision),Self.digestOK(expectedVerification),
              (1...Self.maximumCache).contains(budget) else{throw Invalid.budget}
        let raw=try Self.read(root.appendingPathComponent("regional-mesh.json"),limit:16*1024*1024)
        let vr=try Self.read(root.appendingPathComponent("verification.json"),limit:65536)
        guard check(raw,expectedRevision),check(vr,expectedVerification) else{throw Invalid.digest}
        let m=try JSONDecoder().decode(Manifest.self,from:raw)
        let receipt=try JSONDecoder().decode(Verification.self,from:vr)
        guard m.schema=="nyc-v15-regional-terrain-mesh.v1",m.status=="terrain-candidate-not-active",
              m.verticalDatum=="NAVD88",m.cellMeters==64,m.sourceSpacingMeters==1,
              m.sourceParentSHA256==Self.parentRevision,Self.digestOK(m.sourceIndexSHA256),
              m.requestedCells==2304,(110...2304).contains(m.indexedSurveyCells),
              m.geometryCells==m.rows.count,(110...m.indexedSurveyCells).contains(m.geometryCells),
              m.inheritedCells==110,m.runtimeQualifiedCells.isEmpty,m.roadQualifiedCells.isEmpty,
              receipt.schema=="nyc-v15-regional-terrain-verification.v1",
              receipt.status=="terrain-only-verified",receipt.sourceMeshSHA256==expectedRevision,
              receipt.geometryCells==m.geometryCells,receipt.heldCells==m.held.count,
              receipt.absentCells==m.absent.count,receipt.runtimeQualifiedCells.isEmpty,
              receipt.summary==m.summary,(0...4416).contains(receipt.verifiedSeams),
              receipt.maximumSourceDisplacement.isFinite,(0...0.120001).contains(receipt.maximumSourceDisplacement)
        else{throw Invalid.identity}
        var rows=[Key:Row](),seen=Set<Key>(),offset:UInt64=0,old=0
        var spans=[V15RegionalPageStorage.Span]()
        var triangles=0,vertices=0
        for r in m.rows{
            let k=r.key
            guard k.valid,seen.insert(k).inserted,r.offset==offset,
                  (1...393216).contains(r.vertices),(1...131072).contains(r.triangles),
                  r.bytes==24+12*(r.vertices+r.triangles),r.bytes<=Self.maximumPayload,
                  r.requestBytes<=Self.maximumRequest,
                  Self.digestOK(r.sha256),Self.digestOK(r.sourceTileSHA256),
                  (1...4096).contains(r.sourceQuads),
                  r.maximumInheritedDisplacement.isFinite,(0...0.120001).contains(r.maximumInheritedDisplacement)
            else{throw Invalid.identity}
            let inside=(-5...5).contains(k.x)&&(-5...4).contains(k.z)
            guard (inside && r.status=="inherited" && r.sourceQuads==4096) ||
                  (!inside && r.status=="survey-plane") else{throw Invalid.identity}
            if inside{old+=1}
            spans.append(.init(offset:r.offset,bytes:r.bytes))
            offset+=UInt64(r.bytes);triangles+=r.triangles;vertices+=r.vertices
            rows[k]=r
        }
        for r in m.held{
            guard r.key.valid,seen.insert(r.key).inserted,
                  ["no-complete-source-quad","inherited-edge-missing-source",
                   "inherited-edge-displacement","inherited-node-not-in-mesh"].contains(r.reason)
            else{throw Invalid.identity}
        }
        for a in m.absent{
            guard a.count==2 else{throw Invalid.identity}
            let key=Key(x:a[0],z:a[1])
            guard key.valid,seen.insert(key).inserted else{throw Invalid.identity}
        }
        guard seen.count==2304,old==110,m.rows.count+m.held.count==m.indexedSurveyCells,
              offset==m.byteCount,m.summary["triangles"]==triangles,m.summary["vertices"]==vertices,
              m.summary["inherited"]==110,
              (m.summary["generated"] ?? 0)==m.geometryCells-110 else{throw Invalid.identity}
        let payload=root.appendingPathComponent("mesh.bin")
        guard offset<=UInt64(V15RegionalPageStorage.maximumLogicalBytes) else{throw Invalid.extent}
        let transport=try V15RegionalPageStorage(url:payload,logicalBytes:Int(offset),
            manifestSHA256:expectedRevision,spans:spans,spanLimit:V15RegionalPageStorage.maximumTerrainBytes)
        guard !transport.isPacked || rows.values.allSatisfy({
            $0.requestBytes+V15RegionalPageStorage.workspace($0.bytes)<=Self.maximumRequest
        }) else{throw Invalid.budget}
        storage=transport
        self.rows=rows;file=try FileHandle(forReadingFrom:payload)
        self.verify=check;self.budget=budget;revision=expectedRevision
        sourceRevision=m.sourceIndexSHA256;geometryCount=m.geometryCells;inheritedCount=old
        heldCount=m.held.count;absentCount=m.absent.count
    }
    deinit{try? file.close()}
    /// Geometry ancestry only; never an authorization to install collision.
    func meshDigest(_ key:Key)->String?{rows[key]?.sha256}
    /// Original source-tile ancestry is distinct from the derived mesh payload digest.
    func sourceTileDigest(_ key:Key)->String?{rows[key]?.sourceTileSHA256}
    func contains(_ key:Key)->Bool{rows[key] != nil}
    private func request(_ row:Row)->Int{
        row.requestBytes+(storage.isPacked ? V15RegionalPageStorage.workspace(row.bytes):0)
    }
    func requestCharge(_ key:Key)->Int?{rows[key].map(request)}
    var residentBytes:Int{lock.lock();defer{lock.unlock()};return charged}
    var residentCells:Int{lock.lock();defer{lock.unlock()};return cache.count}
    private func evict(keeping maximum:Int){
        while charged>maximum,let key=order.first{
            order.removeFirst()
            if let old=cache.removeValue(forKey:key){charged-=old.residentBytes}
        }
    }
    func trim(){
        lock.lock();defer{lock.unlock()}
        evict(keeping:0)
    }
    /// Call on an asset worker. Missing tiles return nil; invalid payloads
    /// throw without caching. Caller must budget its own retained copies.
    func load(_ key:Key)throws->Cell?{
        lock.lock();defer{lock.unlock()}
        if let cell=cache[key]{
            order.removeAll{$0==key};order.append(key)
            return cell
        }
        guard let r=rows[key] else{return nil}
        let charge=request(r)
        guard charge<=budget else{throw Invalid.budget}
        evict(keeping:budget-charge)
        let d=try storage.read(file,span:.init(offset:r.offset,bytes:r.bytes))
        guard d.count==r.bytes,verify(d,r.sha256) else{throw Invalid.digest}
        let cell=try Self.decode(d,key:key,vertices:r.vertices,triangles:r.triangles,
                                 inherited:r.status=="inherited",sourceTileSHA256:r.sourceTileSHA256)
        guard cell.residentBytes==r.residentBytes,cell.residentBytes<=budget-charged else{throw Invalid.budget}
        cache[key]=cell;order.append(key);charged+=cell.residentBytes
        return cell
    }
    /// Strict little-endian indexed geometry decoder, shared with fixture
    /// tests. All vertices use the producer's original Float32 positions.
    static func decode(_ data:Data,key:Key,vertices:Int,triangles:Int,
                       inherited:Bool,sourceTileSHA256:String)throws->Cell{
        guard key.valid,(1...393216).contains(vertices),(1...131072).contains(triangles),
              data.count==24+12*(vertices+triangles),data.count<=maximumPayload,
              digestOK(sourceTileSHA256),data.prefix(8)==Data("NYCADP01".utf8) else{throw Invalid.extent}
        return try data.withUnsafeBytes{p in
            func word(_ at:Int)->UInt32{
                UInt32(littleEndian:p.loadUnaligned(fromByteOffset:at,as:UInt32.self))
            }
            guard Int32(bitPattern:word(8))==key.x,Int32(bitPattern:word(12))==key.z,
                  word(16)==vertices,word(20)==triangles else{throw Invalid.identity}
            var v=[SIMD3<Float>]();v.reserveCapacity(vertices)
            for i in 0..<vertices{
                let at=24+i*12
                let a=Float(bitPattern:word(at)),b=Float(bitPattern:word(at+4)),c=Float(bitPattern:word(at+8))
                guard a.isFinite,b.isFinite,c.isFinite,(0...64).contains(a),(0...64).contains(c),abs(b)<=10000
                else{throw Invalid.topology}
                v.append(.init(a,b,c))
            }
            var ids=[UInt32]();ids.reserveCapacity(triangles*3)
            var used=Array(repeating:false,count:vertices)
            for i in 0..<triangles{
                let at=24+vertices*12+i*12
                let a=word(at),b=word(at+4),c=word(at+8)
                guard a<vertices,b<vertices,c<vertices,a != b,b != c,c != a else{throw Invalid.topology}
                let u=v[Int(b)]-v[Int(a)],w=v[Int(c)]-v[Int(a)]
                let area=Double(u.z)*Double(w.x)-Double(u.x)*Double(w.z)
                guard area>0 else{throw Invalid.topology}
                ids.append(contentsOf:[a,b,c])
                used[Int(a)]=true;used[Int(b)]=true;used[Int(c)]=true
            }
            guard used.allSatisfy({$0}) else{throw Invalid.topology}
            return .init(key:key,inherited:inherited,sourceTileSHA256:sourceTileSHA256,vertices:v,indices:ids)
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
    static let maximumTerrainBytes=8*1024*1024
    static let headerBytes=64
    static let entryBytes=32
    private static let magic=Data("NYCRPG01".utf8)
    private static let predictiveMagic=Data("NYCRPG02".utf8)
    private let rows:[UInt64:Entry]
    private let spanLimit:Int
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
        guard length>0,length<=max(maximumTerrainBytes,maximumPages*entryBytes) else{throw Invalid.extent}
        try f.seek(toOffset:offset)
        var data=Data(capacity:length)
        while data.count<length{
            guard let part=try f.read(upToCount:length-data.count),!part.isEmpty else{throw Invalid.extent}
            data.append(part)
        }
        return data
    }
    init(url:URL,logicalBytes:Int,manifestSHA256:String,spans:[Span],
         spanLimit:Int=V15RegionalPageStorage.maximumPageBytes)throws{
        let hash=try Self.digestBytes(manifestSHA256)
        guard spanLimit==Self.maximumPageBytes || spanLimit==Self.maximumTerrainBytes else{throw Invalid.extent}
        self.spanLimit=spanLimit
        guard (1...Self.maximumLogicalBytes).contains(logicalBytes),
              (1...Self.maximumPages).contains(spans.count) else{throw Invalid.extent}
        var logical:UInt64=0
        for span in spans{
            guard span.offset==logical,(25...spanLimit).contains(span.bytes),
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
        let predictive=header.prefix(8)==Self.predictiveMagic
        guard (predictive || header.prefix(8)==Self.magic),Self.word(header,8,8)==UInt64(logicalBytes),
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
                  (0...(predictive ? 4:2)).contains(mode),reserved==0,stored>0,stored<=raw,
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
        guard data.count>=24,data.count<=maximumTerrainBytes else{throw Invalid.decode}
        let header:Int
        let arrays:[(Int,Int)]
        if data.prefix(8)==Data("NYCFC001".utf8){
            guard data.count>=32,data.count<=maximumPageBytes,word(data,28,4)==0 else{throw Invalid.decode}
            let n=Int(word(data,20,4)),k=Int(word(data,24,4))
            guard (1...16000).contains(n),(1...min(48000,3*n)).contains(k),
                  data.count==32+20*k+16*n else{throw Invalid.decode}
            header=32;arrays=[(k,20),(n,6),(n,8),(n,2)]
        }else if data.prefix(8)==Data("NYCADP01".utf8){
            let n=Int(word(data,16,4)),m=Int(word(data,20,4))
            guard (1...393216).contains(n),(1...131072).contains(m),
                  data.count==24+12*(n+m) else{throw Invalid.decode}
            header=24;arrays=[(n,12),(m,12)]
        }else{throw Invalid.decode}
        var result=Data(count:data.count)
        result.withUnsafeMutableBytes{(dst:UnsafeMutableRawBufferPointer) in
            data.withUnsafeBytes{(src:UnsafeRawBufferPointer) in
                guard let out=dst.bindMemory(to:UInt8.self).baseAddress,
                      let input=src.bindMemory(to:UInt8.self).baseAddress else{return}
                for i in 0..<header{out[i]=input[i]}
                var start=header
                for (count,stride) in arrays{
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
    /// Restore unsigned word deltas without a Float conversion, using
    /// exactly two page buffers. No prefix across pages or dynamic table.
    /// The original header fixes the field layout and all memory extents.
    static func unPredict(_ data:Data,indexOnly:Bool)throws->Data{
        guard data.count>=24,data.count<=maximumTerrainBytes else{throw Invalid.decode}
        let header:Int
        let arrays:[(count:Int,stride:Int,width:Int)]
        if data.prefix(8)==Data("NYCFC001".utf8){
            guard data.count>=32,data.count<=maximumPageBytes,
                  word(data,28,4)==0 else{throw Invalid.decode}
            let n=Int(word(data,20,4)),k=Int(word(data,24,4))
            guard (1...16000).contains(n),(1...min(48000,3*n)).contains(k),
                  data.count==32+20*k+16*n else{throw Invalid.decode}
            header=32;arrays=[(k,20,4),(n,6,2),(n,8,4),(n,2,2)]
        }else if data.prefix(8)==Data("NYCADP01".utf8){
            let n=Int(word(data,16,4)),m=Int(word(data,20,4))
            guard (1...393216).contains(n),(1...131072).contains(m),
                  data.count==24+12*(n+m) else{throw Invalid.decode}
            header=24;arrays=[(n,12,4),(m,12,4)]
        }else{throw Invalid.decode}
        // Width-specialized reconstruction. Resolve predictor mode outside
        // the record loop, read the byte planes directly and emit each
        // little-endian word in a single unaligned-safe store.
        var result=Data(count:data.count)
        result.withUnsafeMutableBytes{(dst:UnsafeMutableRawBufferPointer) in
            data.withUnsafeBytes{(src:UnsafeRawBufferPointer) in
                let out=dst.baseAddress!
                let input=src.bindMemory(to:UInt8.self).baseAddress!
                out.copyMemory(from:input,byteCount:header)
                var start=header
                for (section,a) in arrays.enumerated(){
                    let active = !indexOnly || section==1
                    for field in stride(from:0,to:a.stride,by:a.width){
                        let p0=input.advanced(by:start+field*a.count)
                        let p1=p0.advanced(by:a.count)
                        let target=out.advanced(by:start+field)
                        if a.width==2{
                            if active{
                                var previous:UInt16=0
                                for row in 0..<a.count{
                                    let word=UInt16(p0[row]) | (UInt16(p1[row]) << 8)
                                    previous=previous &+ word
                                    target.advanced(by:row*a.stride).storeBytes(of:previous.littleEndian,as:UInt16.self)
                                }
                            }else{
                                for row in 0..<a.count{
                                    let word=UInt16(p0[row]) | (UInt16(p1[row]) << 8)
                                    target.advanced(by:row*a.stride).storeBytes(of:word.littleEndian,as:UInt16.self)
                                }
                            }
                        }else{
                            let p2=p1.advanced(by:a.count)
                            let p3=p2.advanced(by:a.count)
                            if active{
                                var previous:UInt32=0
                                for row in 0..<a.count{
                                    let word=UInt32(p0[row]) | (UInt32(p1[row]) << 8) |
                                        (UInt32(p2[row]) << 16) | (UInt32(p3[row]) << 24)
                                    previous=previous &+ word
                                    target.advanced(by:row*a.stride).storeBytes(of:previous.littleEndian,as:UInt32.self)
                                }
                            }else{
                                for row in 0..<a.count{
                                    let word=UInt32(p0[row]) | (UInt32(p1[row]) << 8) |
                                        (UInt32(p2[row]) << 16) | (UInt32(p3[row]) << 24)
                                    target.advanced(by:row*a.stride).storeBytes(of:word.littleEndian,as:UInt32.self)
                                }
                            }
                        }
                    }
                    start+=a.count*a.stride
                }
            }
        }
        return result
    }
    static func decode(mode:Int,stored:Data,expected:Int,allowPredictive:Bool=false)throws->Data{
        guard (25...maximumTerrainBytes).contains(expected),stored.count>0,
              stored.count<=expected else{throw Invalid.extent}
        if mode==0{
            guard stored.count==expected else{throw Invalid.codec}
            return stored
        }
        guard (1...(allowPredictive ? 4:2)).contains(mode),stored.count<expected else{throw Invalid.codec}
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
        switch mode{
        case 2:return try untranspose(decoded)
        case 3:return try unPredict(decoded,indexOnly:false)
        case 4:return try unPredict(decoded,indexOnly:true)
        default:return decoded
        }
        #else
        // Linux native raw fixtures are supported. The Apple compressed
        // ABI must be verified on Apple SDK, never simulated as passing.
        throw Invalid.unavailable
        #endif
    }
    func read(_ file:FileHandle,span:Span)throws->Data{
        guard (25...spanLimit).contains(span.bytes),
              span.offset<=UInt64(logicalBytes),
              UInt64(span.bytes)<=UInt64(logicalBytes)-span.offset else{throw Invalid.extent}
        if !isPacked{return try Self.exactRead(file,offset:span.offset,length:span.bytes)}
        guard let row=rows[span.offset],row.span==span else{throw Invalid.table}
        let data=try Self.exactRead(file,offset:row.physical,length:row.stored)
        return try Self.decode(mode:row.mode,stored:data,expected:span.bytes,allowPredictive:row.mode>2)
    }
}

/// Edge topology, not merely shared vertex samples. The result distinguishes
/// an exactly connected full cell boundary, actual missing source coverage,
/// and contradictory overlapping geometry. No result authorizes contact
/// installation: native physics and render ownership must still agree.
enum V15TerrainBoundaryTopology {
    typealias Key=V15RegionalTerrainPack.Key
    enum Invalid:Error,Equatable{case identity,extent,nonManifold,overlap,endpoint}
    enum Side:Int,CaseIterable,Hashable{
        case west,east,north,south
        var xAxis:Bool{self == .west || self == .east}
        var coordinate:Float{self == .west || self == .north ? 0:64}
        var opposite:Side{
            switch self{
            case .west:return .east
            case .east:return .west
            case .north:return .south
            case .south:return .north
            }
        }
        func neighbor(of key:Key)->Key{
            switch self{
            case .west:return .init(x:key.x-1,z:key.z)
            case .east:return .init(x:key.x+1,z:key.z)
            case .north:return .init(x:key.x,z:key.z-1)
            case .south:return .init(x:key.x,z:key.z+1)
            }
        }
    }
    struct Segment:Equatable{
        let lo,hi,yLo,yHi:Float
        var valid:Bool{
            [lo,hi,yLo,yHi].allSatisfy(\.isFinite) && lo>=0 && hi<=64 &&
                lo<hi && abs(yLo)<=10000 && abs(yHi)<=10000
        }
        var meters:Double{Double(hi)-Double(lo)}
        func height(_ at:Float)->Double{
            let fraction=(Double(at)-Double(lo))/(Double(hi)-Double(lo))
            return Double(yLo)+(Double(yHi)-Double(yLo))*fraction
        }
    }
    struct Perimeter {
        let key:Key
        fileprivate let sides:[Side:[Segment]]
        func segments(_ side:Side)->[Segment]{sides[side] ?? []}
        var segmentCount:Int{sides.values.reduce(0){$0+$1.count}}
    }
    enum Status:String{case exactFull,partial,bothEmpty,conflict}
    struct Comparison:Equatable{
        let status:Status
        let sharedMeters,unmatchedMeters:Double
        let overlappingPairs,conflictingPairs:Int
        let maximumHeightDelta:Double
        var fullyConnected:Bool{status == .exactFull}
    }
    private struct Edge:Hashable{
        let a,b:UInt32
        init(_ x:UInt32,_ y:UInt32){a=min(x,y);b=max(x,y)}
    }
    // The topology worker holds only a count for each actual boundary edge,
    // not a dictionary for every interior triangle of every streamed cell.
    static let maximumBoundarySegments=131072
    static func perimeter(_ cell:V15RegionalTerrainPack.Cell)throws->Perimeter{
        let vertices=cell.vertices,indices=cell.indices
        guard cell.key.valid,(1...393216).contains(vertices.count),
              (3...393216).contains(indices.count),indices.count%3==0 else{throw Invalid.extent}
        var sideVertices=[UInt8](repeating:0,count:vertices.count)
        for (i,p) in vertices.enumerated(){
            guard [p.x,p.y,p.z].allSatisfy(\.isFinite),abs(p.y)<=10000,
                  (0...64).contains(p.x),(0...64).contains(p.z) else{throw Invalid.identity}
            var mask:UInt8=0
            if p.x==0{mask|=1}
            if p.x==64{mask|=2}
            if p.z==0{mask|=4}
            if p.z==64{mask|=8}
            sideVertices[i]=mask
        }
        var edges=[Side:[Edge:UInt8]]()
        var edgeCount=0
        for i in stride(from:0,to:indices.count,by:3){
            let a=indices[i],b=indices[i+1],c=indices[i+2]
            guard a<vertices.count,b<vertices.count,c<vertices.count,
                  a != b,b != c,c != a else{throw Invalid.identity}
            let p=vertices[Int(a)],q=vertices[Int(b)],r=vertices[Int(c)]
            let u=q-p,v=r-p
            let area=Double(u.z)*Double(v.x)-Double(u.x)*Double(v.z)
            guard area.isFinite,area>0 else{throw Invalid.identity}
            for (x,y) in [(a,b),(b,c),(c,a)]{
                let common=sideVertices[Int(x)] & sideVertices[Int(y)]
                if common==0{continue}
                // Noncollapsed horizontal edge cannot occupy two sides.
                guard common.nonzeroBitCount==1,
                      let side=Side(rawValue:common.trailingZeroBitCount) else{throw Invalid.identity}
                let edge=Edge(x,y)
                let count=edges[side]?[edge] ?? 0
                // Both triangles of an internal edge must lie on opposite
                // sides. On a cell perimeter this would imply overlap or
                // geometry outside the cell, neither of which is accepted.
                guard count==0 else{throw Invalid.nonManifold}
                edgeCount+=1
                guard edgeCount<=maximumBoundarySegments else{throw Invalid.extent}
                edges[side,default:[:]][edge]=1
            }
        }
        var out=[Side:[Segment]]()
        for side in Side.allCases{
            var segments=[Segment]()
            for edge in (edges[side] ?? [:]).keys{
                let p=vertices[Int(edge.a)],q=vertices[Int(edge.b)]
                let a=side.xAxis ? p.z:p.x
                let b=side.xAxis ? q.z:q.x
                let segment=a<b ? Segment(lo:a,hi:b,yLo:p.y,yHi:q.y):
                    Segment(lo:b,hi:a,yLo:q.y,yHi:p.y)
                guard segment.valid else{throw Invalid.identity}
                segments.append(segment)
            }
            segments.sort{$0.lo==$1.lo ? $0.hi<$1.hi:$0.lo<$1.lo}
            try validate(segments)
            out[side]=segments
        }
        return .init(key:cell.key,sides:out)
    }
    private static func validate(_ segments:[Segment])throws{
        guard segments.count<=maximumBoundarySegments,
              segments.allSatisfy(\.valid) else{throw Invalid.extent}
        for (p,q) in zip(segments,segments.dropFirst()){
            guard p.hi<=q.lo else{throw Invalid.overlap}
            if p.hi==q.lo && p.yHi != q.yLo{throw Invalid.endpoint}
        }
    }
    /// Match actual boundary edge subdivisions and exact Float32 endpoint
    /// heights. A T junction is explicitly a conflict even if interpolated
    /// heights happen to agree. One-sided valid coverage is never filled.
    static func compare(_ left:Perimeter,side:Side,right:Perimeter)throws->Comparison{
        guard left.key.valid,right.key.valid,side.neighbor(of:left.key)==right.key else{throw Invalid.identity}
        return try compare(left.segments(side),right.segments(side.opposite))
    }
    static func compare(_ a:[Segment],_ b:[Segment])throws->Comparison{
        try validate(a);try validate(b)
        var i=0,j=0,pairs=0,conflicts=0
        var shared=0.0,delta=0.0
        while i<a.count && j<b.count{
            let p=a[i],q=b[j]
            let lo=max(p.lo,q.lo),hi=min(p.hi,q.hi)
            if lo<hi{
                shared+=Double(hi)-Double(lo)
                pairs+=1
                if p != q{conflicts+=1}
                delta=max(delta,abs(p.height(lo)-q.height(lo)),abs(p.height(hi)-q.height(hi)))
            }
            if p.hi<=q.hi{i+=1}
            if q.hi<=p.hi{j+=1}
        }
        let total=a.reduce(0.0){$0+$1.meters}+b.reduce(0.0){$0+$1.meters}
        let unmatched=max(0,total-2*shared)
        let status:Status
        if conflicts>0{status = .conflict}
        else if total==0{status = .bothEmpty}
        else if shared==64 && unmatched==0{status = .exactFull}
        else{status = .partial}
        return .init(status:status,sharedMeters:shared,unmatchedMeters:unmatched,
                     overlappingPairs:pairs,conflictingPairs:conflicts,maximumHeightDelta:delta)
    }

    /// Worker-local audit across the actual retained terrain reader. Each
    /// cell's perimeter is collected once and compared as neighbors arrive.
    /// This is a bounded diagnostic ledger, not a live render/contact cache.
    struct Census {
        private(set) var cells=0,full=0,partial=0,empty=0,conflict=0,pairs=0
        private(set) var sharedMeters=0.0,unmatchedMeters=0.0,maximumHeightDelta=0.0
        private(set) var retainedSegments=0
        private var perimeters=[Key:Perimeter]()
        static let maximumRetainedSegments=2_000_000
        mutating func accept(_ value:Perimeter)throws{
            guard value.key.valid,perimeters[value.key]==nil,cells<2304,
                  value.segmentCount<=Self.maximumRetainedSegments-retainedSegments
            else{throw Invalid.extent}
            // Prepare all pair comparisons before modifying the census.
            var comparisons=[Comparison]()
            for side in Side.allCases{
                if let neighbor=perimeters[side.neighbor(of:value.key)]{
                    comparisons.append(try V15TerrainBoundaryTopology.compare(value,side:side,right:neighbor))
                }
            }
            for result in comparisons{
                pairs+=1
                sharedMeters+=result.sharedMeters
                unmatchedMeters+=result.unmatchedMeters
                maximumHeightDelta=max(maximumHeightDelta,result.maximumHeightDelta)
                switch result.status{
                case .exactFull:full+=1
                case .partial:partial+=1
                case .bothEmpty:empty+=1
                case .conflict:conflict+=1
                }
            }
            perimeters[value.key]=value
            retainedSegments+=value.segmentCount
            cells+=1
        }
        var consistent:Bool{pairs==full+partial+empty+conflict && conflict==0}
    }
}
