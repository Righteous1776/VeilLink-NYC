import Foundation
import CryptoKit
import simd
import Compression

enum V8PackError: LocalizedError {
    case invalid(String)
    var errorDescription: String? {
        switch self { case .invalid(let reason): return reason }
    }
}
enum V8PackKind {
    case lines, massing, staticMesh, scenery, boroughs, terrain, skyline, street
    var stem: String {
        switch self { case .lines:return "world-lines"; case .massing:return "world-massing"; case .skyline:return "world-skyline"; case .street:return "world-street"; case .staticMesh:return "world-static"; case .scenery:return "world-scenery"; case .boroughs:return "world-boroughs"; case .terrain:return "world-terrain" }
    }
    var schema: String {
        switch self { case .lines:return "nyc-native-lines.v1"; case .massing,.skyline:return "nyc-native-massing.v2"; case .staticMesh,.scenery,.terrain,.street:return "nyc-native-static.v1"; case .boroughs:return "nyc-native-boroughs.v1" }
    }
    var vectorsPerRecord: Int { self == .lines ? 2 : self == .boroughs ? 4 : 3 }
    var cellMeters:Int { self == .boroughs || self == .terrain || self == .skyline ? 256 : 64 }
    var recordBytes:Int { self == .boroughs ? 64 : 48 }
    // Match the build-time source-count policy; resident cell budgets stay unchanged.
    var maxSourceCount:Int { self == .scenery ? 1_500_000 : self == .street ? 2_000_000 : 1_000_000 }
}
// V14 lossless block container. Raw assets remain the default until the
// candidate has passed byte parity, runtime and physical-device gates.
// Header: 8-byte magic, logical size u64, block bytes u32, count u32.
// Table: offset u64, stored length u32, decoded length u32 per block.
// Stored length == decoded length denotes raw fallback; otherwise raw DEFLATE.
final class V14BlockFile {
    static let blockBytes=256*1024
    private struct Block {let offset:UInt64;let stored,decoded:Int}
    private let file:FileHandle
    private let blocks:[Block]
    let logicalBytes:Int
    var isPacked:Bool{!blocks.isEmpty}
    // Used only by explicit packed-asset consumers. Charge the decoded
    // extent, not the compressed filesystem length, to bootstrap budgets.
    static func logicalSize(url:URL,maximum:Int)throws->Int{
        let actual=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
        guard maximum>0,maximum<=512*1024*1024,actual>0,actual<=maximum else{throw V8PackError.invalid("Asset size")}
        let handle=try FileHandle(forReadingFrom:url)
        defer{try? handle.close()}
        let head=try handle.read(upToCount:16) ?? Data()
        if head.prefix(8) != Data("NYCBLK01".utf8){return actual}
        guard head.count==16 else{throw V8PackError.invalid("Truncated asset header")}
        var n:UInt64=0
        for i in 0..<8{n |= UInt64(head[8+i]) << (i*8)}
        guard n>UInt64(actual),n<=UInt64(maximum) else{throw V8PackError.invalid("Packed asset extent")}
        return try V14BlockFile(url:url,expected:Int(n)).logicalBytes
    }
    // Index JSON has its original schema and logical-size cap in both
    // representations. Raw callers retain mapped reads.
    static func indexData(url:URL,maximum:Int)throws->Data{
        let n=try logicalSize(url:url,maximum:maximum)
        let stored=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
        if stored==n{return try Data(contentsOf:url,options:.mappedIfSafe)}
        return try V14BlockFile(url:url,expected:n).read(offset:0,count:n)
    }
    static func verifiedData(url:URL,expected:Int,maximum:Int,sha256:String)throws->Data{
        guard expected>0,expected<=maximum else{throw V8PackError.invalid("Asset logical size")}
        let file=try V14BlockFile(url:url,expected:expected)
        let data=try file.read(offset:0,count:expected)
        guard SHA256.hash(data:data).map({String(format:"%02x",$0)}).joined()==sha256 else{throw V8PackError.invalid("Asset checksum")}
        return data
    }
    init(url:URL,expected:Int)throws{
        guard expected>0,expected<=512*1024*1024 else{throw V8PackError.invalid("Block logical length")}
        logicalBytes=expected
        let actual=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? -1
        let handle=try FileHandle(forReadingFrom:url)
        if actual==expected{file=handle;blocks=[];return}
        func read(_ n:Int)throws->Data{
            guard let d=try handle.read(upToCount:n),d.count==n else{throw V8PackError.invalid("Truncated block container")}
            return d
        }
        func word(_ d:Data,_ i:Int,_ n:Int)->UInt64{
            var v:UInt64=0
            for j in 0..<n{v |= UInt64(d[i+j]) << (8*j)}
            return v
        }
        guard actual>24,actual<expected else{throw V8PackError.invalid("Invalid block file size")}
        let header=try read(24)
        guard header.prefix(8)==Data("NYCBLK01".utf8),
              word(header,8,8)==UInt64(expected),word(header,16,4)==UInt64(Self.blockBytes)
        else{throw V8PackError.invalid("Invalid block header")}
        let n=(expected+Self.blockBytes-1)/Self.blockBytes
        guard word(header,20,4)==UInt64(n),24+n*16<=actual else{throw V8PackError.invalid("Invalid block count")}
        let table=try read(n*16)
        var cursor=UInt64(24+n*16),result=[Block]()
        result.reserveCapacity(n)
        for i in 0..<n{
            let offset=word(table,i*16,8),stored=Int(word(table,i*16+8,4)),decoded=Int(word(table,i*16+12,4))
            let wanted=min(Self.blockBytes,expected-i*Self.blockBytes)
            guard offset==cursor,decoded==wanted,stored>0,stored<=decoded,
                  cursor<=UInt64(actual),UInt64(stored)<=UInt64(actual)-cursor else{throw V8PackError.invalid("Invalid block extent")}
            result.append(.init(offset:offset,stored:stored,decoded:decoded));cursor+=UInt64(stored)
        }
        guard cursor==UInt64(actual) else{throw V8PackError.invalid("Trailing block bytes")}
        blocks=result;file=handle
    }
    deinit{try? file.close()}
    func read(offset:Int,count:Int)throws->Data{
        guard offset>=0,count>=0,offset<=logicalBytes,count<=logicalBytes-offset else{throw V8PackError.invalid("Block read bounds")}
        if count==0{return Data()}
        if !isPacked{
            try file.seek(toOffset:UInt64(offset))
            guard let data=try file.read(upToCount:count),data.count==count else{throw V8PackError.invalid("Short raw asset read")}
            return data
        }
        var out=Data(count:count)
        let end=offset+count
        // One destination allocation; release Foundation temporaries at each
        // block boundary rather than at the end of a long dispatch work item.
        try out.withUnsafeMutableBytes{(dest:UnsafeMutableRawBufferPointer) in
            for i in (offset/Self.blockBytes)...((end-1)/Self.blockBytes){
                try autoreleasepool{
                    let b=blocks[i]
                    try file.seek(toOffset:b.offset)
                    guard let raw=try file.read(upToCount:b.stored),raw.count==b.stored else{throw V8PackError.invalid("Short compressed block")}
                    let decoded:Data
                    if b.stored==b.decoded{decoded=raw}
                    else{
                        var bytes=Data(count:b.decoded+1)
                        let capacity=b.decoded+1
                        let written=bytes.withUnsafeMutableBytes{(target:UnsafeMutableRawBufferPointer) in
                            raw.withUnsafeBytes{(src:UnsafeRawBufferPointer) in
                                compression_decode_buffer(target.bindMemory(to:UInt8.self).baseAddress!,capacity,src.bindMemory(to:UInt8.self).baseAddress!,raw.count,nil,COMPRESSION_ZLIB)
                            }
                        }
                        guard written==b.decoded else{throw V8PackError.invalid("Block decompression length")}
                        decoded=bytes
                    }
                    let start=i*Self.blockBytes,lo=max(0,offset-start),hi=min(b.decoded,end-start)
                    let at=start+lo-offset
                    guard lo<hi,at>=0,hi-lo<=count-at else{throw V8PackError.invalid("Block destination bounds")}
                    decoded.withUnsafeBytes{(src:UnsafeRawBufferPointer) in
                        dest.baseAddress!.advanced(by:at).copyMemory(from:src.baseAddress!.advanced(by:lo),byteCount:hi-lo)
                    }
                }
            }
        }
        return out
    }
}
/// Open and read on one I/O queue only. No mapping or full-pack read.
final class V8LinePack {
    private struct Entry: Decodable {
        let x, z: Int32
        let page:Int?
        let offset, bytes, count: Int
        let sha256: String
        let materialSHA256:String?
        let attributeSHA256:String?
        let sidecarRefs:[Int]?
    }
    private struct AttributeIndex:Decodable {
        let schema:String
        let vertexBytes,recordBytes,bytes:Int
        let sha256:String
    }
    private struct MaterialIndex:Decodable {
        let schema:String
        let recordBytes,bytes:Int
        let sha256:String
        let materials:[V11MaterialDescriptor]
    }
    private struct Index: Decodable {
        let schema: String
        let cellMeters, recordBytes, sourceCount, fragments, bytes: Int
        let chunks: [Entry]
        let materialProtocol:MaterialIndex?
        let attributeProtocol:AttributeIndex?
        let sidecarDigests:[String]?
    }
    private let packRevision=UUID().uuidString
    private let entries: [V8CellID: [Entry]]
    private let handle: V14BlockFile
    private let materialHandle:V14BlockFile?
    private let attributeHandle:V14BlockFile?
    private let sidecarDigests:[String]?
    let materialTable:[V11MaterialDescriptor]
    private let sourceCount: Int
    private let kind: V8PackKind
    static let maxChunkBytes = 1_048_576
    init(directory: URL, kind: V8PackKind = .lines) throws {
        self.kind = kind
        let indexURL = directory.appendingPathComponent(kind.stem+".index.json")
        let binaryURL = directory.appendingPathComponent(kind.stem+".bin")
        // Bounded compatibility for already-generated large inline terrain
        // indices. New terrain compilers enforce the original 32 MiB limit.
        let maxIndexSize=(kind == .terrain ? 64:32)*1024*1024
        let indexData=try V14BlockFile.indexData(url:indexURL,maximum:maxIndexSize)
        let indexSize=indexData.count
        let index = try JSONDecoder().decode(Index.self, from:indexData)
        let fileSize = try binaryURL.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? -1
        guard index.schema == kind.schema, index.cellMeters == kind.cellMeters, index.recordBytes == kind.recordBytes,
              index.sourceCount > 0, index.sourceCount <= kind.maxSourceCount,
              index.bytes > 0, index.bytes <= 512*1024*1024, fileSize > 0,
              index.chunks.count <= 500_000, index.fragments == index.bytes/kind.recordBytes
        else { throw V8PackError.invalid("Unsupported or truncated \(kind.stem): schema=\(index.schema), cell=\(index.cellMeters), record=\(index.recordBytes), expectedBytes=\(index.bytes), actualBytes=\(fileSize)") }
        let supportsMaterials = kind == .staticMesh || kind == .scenery || kind == .terrain
        let materialURL=directory.appendingPathComponent(kind.stem+".materials.bin")
        func validDigest(_ hash:String)->Bool{
            hash.utf8.count==64 && hash.utf8.allSatisfy{(48...57).contains($0)||(97...102).contains($0)}
        }
        if let m=index.materialProtocol {
            let actual=try materialURL.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? -1
            guard supportsMaterials,m.schema=="nyc-native-materials.v1",m.recordBytes==2,
                  m.bytes==index.fragments*2,actual>0,validDigest(m.sha256),
                  !m.materials.isEmpty,m.materials.count<=65535,m.materials.allSatisfy({$0.valid})
            else{throw V8PackError.invalid("Unsupported or corrupt material protocol "+kind.stem)}
            materialTable=m.materials
            materialHandle=try V14BlockFile(url:materialURL,expected:m.bytes)
        }else{
            guard !FileManager.default.fileExists(atPath:materialURL.path) else{throw V8PackError.invalid("Orphan material sidecar "+kind.stem)}
            materialTable=[];materialHandle=nil
        }
        let attributeURL=directory.appendingPathComponent(kind.stem+".attributes.bin")
        if let a=index.attributeProtocol {
            let actual=try attributeURL.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? -1
            guard supportsMaterials,a.schema=="nyc-native-static-attributes.v1",a.vertexBytes==12,a.recordBytes==36,
                  a.bytes==index.fragments*36,actual>0,validDigest(a.sha256)
            else{throw V8PackError.invalid("Unsupported or corrupt attribute protocol "+kind.stem)}
            attributeHandle=try V14BlockFile(url:attributeURL,expected:a.bytes)
        }else{
            guard !FileManager.default.fileExists(atPath:attributeURL.path) else{throw V8PackError.invalid("Orphan attribute sidecar "+kind.stem)}
            attributeHandle=nil
        }
        let catalog=index.sidecarDigests
        if let catalog {
            guard supportsMaterials,materialHandle != nil,attributeHandle != nil,
                  indexSize<=32*1024*1024,!catalog.isEmpty,catalog.count<=index.chunks.count*2,
                  catalog.allSatisfy(validDigest),Set(catalog).count==catalog.count
            else{throw V8PackError.invalid("Invalid sidecar digest catalog")}
        }
        sidecarDigests=catalog
        var table = [V8CellID:[Entry]]()
        var cursor = 0
        for e in index.chunks {
            let id = V8CellID(x:e.x,z:e.z)
            guard abs(Int64(e.x)) <= 15626, abs(Int64(e.z)) <= 15626,
                  e.count > 0, e.count <= Self.maxChunkBytes/kind.recordBytes,
                  e.bytes == e.count*kind.recordBytes, e.offset == cursor,
                  cursor <= index.bytes-e.bytes,
                  e.sha256.utf8.count == 64,
                  e.sha256.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
            else { throw V8PackError.invalid("Invalid or duplicate chunk index") }
            if let catalog {
                guard e.materialSHA256==nil,e.attributeSHA256==nil,let refs=e.sidecarRefs,
                      refs.count==2,refs.allSatisfy({catalog.indices.contains($0)})
                else{throw V8PackError.invalid("Invalid sidecar digest reference")}
            }else{
                guard e.sidecarRefs==nil else{throw V8PackError.invalid("Orphan sidecar digest reference")}
                if materialHandle != nil {
                    guard let hash=e.materialSHA256,validDigest(hash) else{throw V8PackError.invalid("Missing material cell checksum")}
                }else if e.materialSHA256 != nil {throw V8PackError.invalid("Orphan material cell checksum")}
                if attributeHandle != nil {
                    guard let hash=e.attributeSHA256,validDigest(hash) else{throw V8PackError.invalid("Missing attribute cell checksum")}
                }else if e.attributeSHA256 != nil {throw V8PackError.invalid("Orphan attribute cell checksum")}
            }
            let prior=table[id] ?? []
            if let page=e.page{
                guard kind == .scenery,page==prior.count,page<=1,
                      prior.isEmpty || (prior[0].page==0 && prior[0].count==Self.maxChunkBytes/kind.recordBytes && prior[0].offset+prior[0].bytes==e.offset)
                else{throw V8PackError.invalid("Invalid scenery page sequence")}
            }else{
                guard prior.isEmpty else{throw V8PackError.invalid("Duplicate unpaged chunk index")}
            }
            table[id,default:[]].append(e); cursor += e.bytes
        }
        guard cursor == index.bytes else { throw V8PackError.invalid("Incomplete chunk coverage") }
        entries = table; sourceCount = index.sourceCount
        handle = try V14BlockFile(url:binaryURL,expected:index.bytes)
    }
    // File lifetime is owned by the block readers; raw layout remains compatible.
    var indexedCells:[V8CellID] {Array(entries.keys)}
    func contains(_ id:V8CellID)->Bool {entries[id] != nil}
    func decodedBytes(_ id: V8CellID) -> Int {
        (entries[id]?.reduce(0){$0+$1.count} ?? 0) * (kind.vectorsPerRecord * MemoryLayout<SIMD4<Float>>.stride + (materialHandle == nil ? 0:2) + (attributeHandle == nil ? 0:36))
    }
    // The cache budget is final resident bytes; the I/O reservation must
    // additionally cover the raw geometry read, material decode scratch,
    // and (for a multi-page logical cell) one decoded page during merge.
    // Conservative declared payload accounting, not exact allocator RSS.
    func readReservationBytes(_ id:V8CellID)->Int{
        guard let pages=entries[id],!pages.isEmpty else{return 0}
        let stride=kind.vectorsPerRecord*MemoryLayout<SIMD4<Float>>.stride+(materialHandle == nil ? 0:2)+(attributeHandle == nil ? 0:36)
        let scratch=pages.map{e in
            e.bytes+(materialHandle == nil ? 0:e.count*2)+(pages.count>1 ? e.count*stride:0)
        }.max() ?? 0
        // Sequential block decode requires one encoded block and one decoded
        // block plus the requested byte range already covered by the reservation.
        let packed=handle.isPacked || materialHandle?.isPacked==true || attributeHandle?.isPacked==true
        let extra=packed ? 3*V14BlockFile.blockBytes+1 : 0
        return decodedBytes(id)+scratch+extra
    }
    func read(_ id: V8CellID) throws -> V8LineChunk {
        guard let pages=entries[id],let first=pages.first else{return V8LineChunk(id:id,vertices:[])}
        if pages.count==1{return try readPage(first,id:id)}
        // Reserve/evict by aggregate decoded size. No partial cell becomes
        // visible: any page checksum/read failure rejects the entire cell.
        let total=pages.reduce(0){$0+$1.count}
        var vertices=[SIMD4<Float>](),ids=[UInt16](),attrs=Data()
        vertices.reserveCapacity(total*kind.vectorsPerRecord)
        if materialHandle != nil{ids.reserveCapacity(total)}
        if attributeHandle != nil{attrs.reserveCapacity(total*36)}
        var revisions=[String]()
        for e in pages{
            let p=try readPage(e,id:id)
            revisions.append(p.revision)
            vertices.append(contentsOf:p.vertices);ids.append(contentsOf:p.materialIDs);attrs.append(p.attributes)
        }
        return V8LineChunk(id:id,vertices:vertices,materialIDs:ids,materialTable:materialTable,attributes:attrs,revision:revisions.joined(separator:"/"),materialRevision:packRevision)
    }
    private func readPage(_ e:Entry,id:V8CellID)throws->V8LineChunk{
        let data = try handle.read(offset:e.offset,count:e.bytes)
        let digest = SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined()
        guard digest == e.sha256 else { throw V8PackError.invalid("Chunk checksum mismatch \(id)") }
        var vertices = [SIMD4<Float>]()
        vertices.reserveCapacity(e.count*kind.vectorsPerRecord)
        try data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            func u32(_ i:Int) -> UInt32 {
                UInt32(raw[i]) | (UInt32(raw[i+1]) << 8) | (UInt32(raw[i+2]) << 16) | (UInt32(raw[i+3]) << 24)
            }
            func f64(_ i:Int) -> Double {
                Double(bitPattern:UInt64(u32(i)) | (UInt64(u32(i+4)) << 32))
            }
            for i in stride(from:0,to:e.bytes,by:kind.recordBytes) {
                if kind == .boroughs {
                    let v=(0..<16).map{Float(bitPattern:u32(i+$0*4))}
                    guard v.allSatisfy({$0.isFinite}),abs(v[0])<=1_000_000,abs(v[1])<=10_000,abs(v[2])<=1_000_000,
                          v[3]>=0,v[3]<=4,v[3].rounded()==v[3],
                          (4...6).allSatisfy({v[$0]>0 && v[$0]<=10_000}),abs(v[7])<=7,
                          v[8]>=0,v[8]<Float(sourceCount),v[8].rounded()==v[8],v[9]>=0,v[9]<1000,
                          (10...12).allSatisfy({v[$0]>=0 && v[$0]<=1}),v[13]==0,v[14]==0,v[15]==0 else {
                        throw V8PackError.invalid("Invalid borough instance")
                    }
                    for j in stride(from:0,to:16,by:4){vertices.append(SIMD4(v[j],v[j+1],v[j+2],v[j+3]))}
                    continue
                }
                if kind == .staticMesh || kind == .scenery || kind == .terrain || kind == .street {
                    for j in 0..<3 {
                        let o = i+j*16
                        let v = (0..<4).map { Float(bitPattern:u32(o+$0*4)) }
                        guard v.allSatisfy({$0.isFinite}), v[0]>=0, v[0]<=Float(kind.cellMeters),
                              v[2]>=0,v[2]<=Float(kind.cellMeters),abs(v[1])<=10_000,
                              v[3]>=0,v[3]<=16_777_215,v[3].rounded(.towardZero)==v[3] else {
                            throw V8PackError.invalid("Invalid static triangle")
                        }
                        vertices.append(SIMD4(v[0],v[1],v[2],v[3]))
                    }
                    guard vertices[vertices.count-1].w == vertices[vertices.count-2].w,
                          vertices[vertices.count-1].w == vertices[vertices.count-3].w else {
                        throw V8PackError.invalid("Mixed triangle color")
                    }
                    continue
                }
                if kind == .massing || kind == .skyline {
                    let ident = u32(i), mat = u32(i+4)
                    let v = (0..<8).map { Float(bitPattern:u32(i+8+$0*4)) }
                    let faceBits = u32(i+40), seed = Float(bitPattern:u32(i+44))
                    guard ident < UInt32(sourceCount), mat <= 6, faceBits < 4096,
                          (0..<4).allSatisfy({ ((faceBits >> ($0*3)) & 7) <= 4 }),
                          seed.isFinite, seed >= 0, seed < 1000,
                          v.allSatisfy({$0.isFinite}), abs(v[0])<=1_000_000, abs(v[2])<=1_000_000,
                          abs(v[1])<=10_000, (3...5).allSatisfy({v[$0]>0 && v[$0]<=10_000}),
                          abs(v[6])<=7, v[7]>=0, v[7]<=1 else {
                        throw V8PackError.invalid("Invalid massing record \(id)")
                    }
                    vertices.append(SIMD4(v[0],v[1],v[2],Float(mat)))
                    vertices.append(SIMD4(v[3],v[4],v[5],v[6]))
                    vertices.append(SIMD4(Float(ident),v[7],Float(faceBits),seed))
                    continue
                }
                let type = u32(i), source = u32(i+4)
                let x = f64(i+16), z = f64(i+24), X = f64(i+32), Z = f64(i+40)
                guard (1...4).contains(type), source < UInt32(sourceCount), u32(i+12) == 0,
                      [x,z,X,Z].allSatisfy({ $0.isFinite && $0 >= 0 && $0 <= 64 })
                else { throw V8PackError.invalid("Invalid line record \(id)") }
                vertices.append(SIMD4(Float(x),Float(z),Float(type),Float(source)))
                vertices.append(SIMD4(Float(X),Float(Z),Float(type),Float(source)))
            }
        }
        var ids=[UInt16]()
        if let file=materialHandle {
            let materialData=try file.read(offset:e.offset/kind.recordBytes*2,count:e.count*2)
            guard let expected=e.sidecarRefs.flatMap({sidecarDigests?[$0[0]]}) ?? e.materialSHA256,
                  SHA256.hash(data:materialData).map({String(format:"%02x",$0)}).joined()==expected
            else{throw V8PackError.invalid("Material chunk checksum mismatch")}
            ids.reserveCapacity(e.count)
            try materialData.withUnsafeBytes{(raw:UnsafeRawBufferPointer) in
                for j in 0..<e.count {
                    let materialID=UInt16(raw[j*2]) | (UInt16(raw[j*2+1]) << 8)
                    guard Int(materialID)<materialTable.count,
                          Float(materialTable[Int(materialID)].legacyRGB)==vertices[j*3].w
                    else{throw V8PackError.invalid("Material ID or legacy RGB mismatch")}
                    ids.append(materialID)
                }
            }
        }
        var attributes=Data()
        if let file=attributeHandle {
            let a=try file.read(offset:e.offset/kind.recordBytes*36,count:e.count*36)
            guard let expected=e.sidecarRefs.flatMap({sidecarDigests?[$0[1]]}) ?? e.attributeSHA256,
                  SHA256.hash(data:a).map({String(format:"%02x",$0)}).joined()==expected
            else{throw V8PackError.invalid("Attribute chunk checksum mismatch")}
            try a.withUnsafeBytes{(raw:UnsafeRawBufferPointer) in
                func word(_ i:Int)->UInt32 {
                    let low=UInt32(raw[i]) | (UInt32(raw[i+1])<<8)
                    let high=(UInt32(raw[i+2])<<16) | (UInt32(raw[i+3])<<24)
                    return low | high
                }
                for i in stride(from:0,to:a.count,by:12){
                    let n=word(i),u=Float(bitPattern:word(i+4)),v=Float(bitPattern:word(i+8))
                    let x=n&1023,y=(n>>10)&1023,z=(n>>20)&1023
                    let normalValid=(n&0x40000000) != 0,uvValid=(n&0x80000000) != 0
                    let nonzero=(x|y|z) != 0
                    guard x != 512,y != 512,z != 512,normalValid==nonzero,
                          u.isFinite,v.isFinite,abs(u)<=1_000_000,abs(v)<=1_000_000,
                          uvValid || (u==0 && v==0)
                    else{throw V8PackError.invalid("Invalid packed vertex attribute")}
                }
            }
            attributes=a
        }
        return V8LineChunk(id:id,vertices:vertices,materialIDs:ids,materialTable:materialTable,attributes:attributes,revision:packRevision+":"+String(e.offset)+":"+digest,materialRevision:packRevision)
    }
}
/// All public methods except asynchronous result production are called by the
/// render owner. A serial worker owns the file handle. Stale jobs are discarded.
/// Permit owns a decoded-payload reservation until both worker and reply
/// release it. Completion of the read is distinct from consumption of bytes.
final class V8StreamPermit {
    private let finished:()->Void
    private let released:()->Void
    init(finished:@escaping()->Void,released:@escaping()->Void){self.finished=finished;self.released=released}
    func finish(){finished()}
    deinit{released()}
}
/// Bounded retry policy: a transient reservation refusal must not cost
/// six 60 Hz frames for an active cell. Repeated refusal backs off;
/// optional traffic retains its existing 100 ms interval.
struct V15StreamRetryPolicy {
    private(set) var deadline:Double=0
    private(set) var urgentFailures=0
    private(set) var urgent=false

    func allows(now:Double,critical:Bool)->Bool{
        now>=deadline || (critical && !urgent)
    }
    mutating func denied(now:Double,critical:Bool){
        if critical{
            urgentFailures=min(4,urgentFailures+1)
            let delay=min(0.1,Double(1 << (urgentFailures-1))/60)
            deadline=now+delay
        }else{
            urgentFailures=0
            deadline=now+0.1
        }
        urgent=critical
    }
    mutating func reset(){self=Self()}
}

final class V8LineStore {
    struct Demand:Equatable {
        let id: V8CellID
        let priority: UInt32
        let rank:Int
        init(id:V8CellID,priority:UInt32,rank:Int=0){self.id=id;self.priority=priority;self.rank=rank}
    }
    struct Snapshot {
        let chunks: [V8LineChunk]
        let resident: Int
        let pending: Int
        let bytes: Int
        let error: String?
        let opened:Bool
        let activeReady:Bool
        let openFailure:String?
        let warmBytes:Int
        let warmHits,evictions,admissionDeferrals:UInt64
    }
    private enum Reply {
        case opened(Result<V8LinePack,Error>,V8StreamPermit?)
        case chunk(V8CellID,Result<V8LineChunk,Error>,V8StreamPermit?)
        case discarded(V8CellID,V8StreamPermit?)
    }
    private let worker = DispatchQueue(label:"nyc.v8.line-io",qos:.userInitiated)
    private let lock = NSLock()
    private var replies = [Reply]()
    // Same lock as the worker mailbox. A queued read whose demand has
    // disappeared can release its ticket without touching the pack.
    private var wantedForIO=Set<V8CellID>()
    private var pack: V8LinePack?
    private var fatal: String?
    private var cache = [V8CellID:V8LineChunk]()
    private var failed = [V8CellID:String]()
    private var pending = Set<V8CellID>()
    private var maxPending = 4
    private var budget: Int
    private var lastDemands:[Demand]=[]
    private var lastReadHints=V15StreamReadHints()
    private var lastTrim=false
    private var lastSnapshot:Snapshot?
    // Warm data is never a render/physics demand and never displaces one.
    private var warmUntil=[V8CellID:Double]()
    private var warmHits:UInt64=0,evictions:UInt64=0,admissionDeferrals:UInt64=0
    private var retry=V15StreamRetryPolicy()
    private let directory:URL
    private let kind:V8PackKind
    private var opening=false
    private var openRetryAt:Double=0
    private let reserve:((Int)->V8StreamPermit?)?
    func setBudget(_ bytes:Int,admissions:Int=4){
        let next=max(0,bytes),slots=max(1,min(8,admissions))
        if next != budget || slots != maxPending {budget=next;maxPending=slots;lastSnapshot=nil}
    }
    init(directory: URL, budget: Int = 8*1024*1024, kind: V8PackKind = .lines,reserve:((Int)->V8StreamPermit?)?=nil,startOpen:Bool=true) {
        self.budget = max(0,budget);self.reserve=reserve
        self.directory=directory;self.kind=kind
        if startOpen{startOpening()}
    }
    func startOpening(){beginOpen(now:ProcessInfo.processInfo.systemUptime)}
    private func beginOpen(now:Double){
        guard pack==nil,fatal==nil,!opening,now>=openRetryAt else{return}
        // The existing zero-byte admission remains for raw mapped indices.
        // Packed JSON must additionally reserve its full decoded payload
        // plus bounded decoder scratch before opening the pack.
        var openBytes=0
        if reserve != nil{
            do{
                let url=directory.appendingPathComponent(kind.stem+".index.json")
                let stored=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
                let logical=try V14BlockFile.logicalSize(url:url,maximum:(kind == .terrain ? 64:32)*1024*1024)
                if logical>stored{
                    openBytes=logical+3*V14BlockFile.blockBytes+1
                    guard openBytes<=64*1024*1024 else{throw V8PackError.invalid("Packed index exceeds open budget")}
                }
            }catch{fatal=error.localizedDescription;lastSnapshot=nil;return}
        }
        let permit=reserve?(openBytes)
        if reserve != nil && permit==nil {
            admissionDeferrals &+= 1;openRetryAt=now+0.5;return
        }
        opening=true
        let directory=self.directory,kind=self.kind
        worker.async { [weak self,permit] in
            let result = Result { try V8LinePack(directory:directory,kind:kind) }
            permit?.finish()
            self?.enqueue(.opened(result,permit))
        }
    }
    private func enqueue(_ reply: Reply) {
        lock.lock(); replies.append(reply); lock.unlock()
    }
    private func publishIOInterest(_ ids:Set<V8CellID>){
        lock.lock();wantedForIO=ids;lock.unlock()
    }
    private func stillWanted(_ id:V8CellID)->Bool{
        lock.lock();defer{lock.unlock()}
        return wantedForIO.contains(id)
    }
    private func drain() -> [Reply] {
        lock.lock(); defer { lock.unlock() }
        let result = replies; replies.removeAll(keepingCapacity:true); return result
    }
    func reconcile(_ demands:[Demand], trim:Bool,now:Double=ProcessInfo.processInfo.systemUptime,
                   readHints:V15StreamReadHints = .init()) -> Snapshot {
        let incoming=drain()
        beginOpen(now:now)
        let warmExpired=warmUntil.values.contains{$0<=now}
        if incoming.isEmpty,let previous=lastSnapshot,demands==lastDemands,readHints==lastReadHints,trim==lastTrim,!warmExpired,
           (pack != nil || fatal != nil || opening || now<openRetryAt),
           (retry.deadline==0 || now<retry.deadline) {return previous}
        lastDemands=demands;lastReadHints=readHints;lastTrim=trim;lastSnapshot=nil
        let ordered = demands.sorted {
            if $0.priority != $1.priority { return $0.priority < $1.priority }
            if $0.rank != $1.rank {return $0.rank < $1.rank}
            if $0.id.x != $1.id.x { return $0.id.x < $1.id.x }
            return $0.id.z < $1.id.z
        }
        // Reserve decoded bytes from the immutable index before scheduling I/O.
        // A stale in-flight job may occupy a worker slot, but cannot enter cache.
        var unique=Set<V8CellID>()
        let sorted=ordered.filter{unique.insert($0.id).inserted}
        for reply in incoming {
            if case .opened(let result,_) = reply {
                opening=false
                switch result {
                case .success(let p): pack = p
                case .failure(let e): fatal = e.localizedDescription
                }
            }
        }
        var wanted = Set<V8CellID>()
        var reserved = 0
        var pressure = false
        if let pack {
            for demand in sorted where !trim || demand.priority == 1 {
                if wanted.contains(demand.id) { continue }
                let cost = pack.decodedBytes(demand.id)
                if cost <= budget-reserved {
                    wanted.insert(demand.id); reserved += cost
                } else if demand.priority == 1 { pressure = true }
            }
        }
        publishIOInterest(wanted)
        let renderIDs = Set(sorted.filter{$0.priority <= 2 && wanted.contains($0.id)}.map(\.id))
        // Candidate only: retain recently displaced nonempty chunks for
        // up to two seconds, using no more than 1/8 budget (max 4 MiB/32 cells)
        // and only the capacity left after *all* desired cells are reserved.
        // Empty demand, trim or expired entries cannot retain warm data.
        var retainedWarm=Set<V8CellID>(),warmBytes=0
        // Check expiry before any wanted-cell promotion. If a cell becomes
        // wanted on the first poll *after* expiry it must not silently retain
        // an expired warm entry just because it is now active.
        let expiredWarm=warmUntil.compactMap{$0.value<=now ? $0.key:nil}
        for id in expiredWarm{
            warmUntil.removeValue(forKey:id)
            if cache.removeValue(forKey:id) != nil{evictions &+= 1}
        }
        if reserve != nil,!trim,!sorted.isEmpty{
            for id in wanted where warmUntil[id] != nil{
                if cache[id] != nil,warmUntil[id]!>now{warmHits &+= 1}
                warmUntil.removeValue(forKey:id)
            }
            let warmBudget=min(4*1024*1024,min(budget/8,max(0,budget-reserved)))
            for (id,chunk) in cache where !wanted.contains(id) && chunk.residentBytes>0 && warmUntil[id]==nil {
                warmUntil[id]=now+2
            }
            let ranked=warmUntil.filter{$0.value>now && !wanted.contains($0.key)}.sorted{
                if $0.value != $1.value{return $0.value>$1.value}
                if $0.key.x != $1.key.x{return $0.key.x<$1.key.x}
                return $0.key.z<$1.key.z
            }
            for (id,_) in ranked{
                guard retainedWarm.count<32,let chunk=cache[id],chunk.residentBytes>0,
                      chunk.residentBytes<=warmBudget-warmBytes else{continue}
                retainedWarm.insert(id);warmBytes+=chunk.residentBytes
            }
        }
        warmUntil=warmUntil.filter{retainedWarm.contains($0.key)}
        let priorCount=cache.count
        cache=cache.filter{wanted.contains($0.key)||retainedWarm.contains($0.key)}
        evictions &+= UInt64(priorCount-cache.count)
        failed = failed.filter{wanted.contains($0.key)}
        for reply in incoming {
            if case .discarded(let id,_) = reply {pending.remove(id);continue}
            if case .chunk(let id,let result,_) = reply {
                pending.remove(id)
                guard wanted.contains(id) else { continue }
                switch result {
                case .success(let chunk): cache[id] = chunk
                case .failure(let e): failed[id] = e.localizedDescription
                }
            }
        }
        let bytes = cache.values.reduce(0){$0+$1.residentBytes}
        var admissionDeferred=false
        assert(bytes <= budget && reserved+warmBytes <= budget)
        if let pack {
            // Admission priority is independent of residency selection and
            // draw order: prediction cannot evict or hide any desired cell.
            let missingReads=sorted.filter{wanted.contains($0.id) && cache[$0.id]==nil && failed[$0.id]==nil && !pending.contains($0.id)}
            let reads=trim ? missingReads:readHints.ordered(missingReads)
            for demand in reads {
                let id = demand.id
                if cache[id] != nil || failed[id] != nil || pending.contains(id) { continue }
                // Absence is authenticated by the opened immutable index. Do
                // not spend an I/O slot opening a file for an empty cell.
                if !pack.contains(id) {cache[id]=V8LineChunk(id:id,vertices:[]);continue}
                let critical=demand.priority==1
                // Leave one queue slot for a new active cell instead of
                // filling every slot with background visual/predictive reads.
                let limit=critical ? maxPending:max(1,maxPending-1)
                if pending.count >= limit {continue}
                if !retry.allows(now:now,critical:critical){
                    admissionDeferred=true
                    if critical{break}
                    continue
                }
                let permit=reserve?(pack.readReservationBytes(id))
                if reserve != nil && permit==nil {
                    admissionDeferrals &+= 1;retry.denied(now:now,critical:critical)
                    admissionDeferred=true
                    // A failed active request must not be overtaken by
                    // optional allocations in the same reconcile.
                    if critical{break}
                    continue
                }
                retry.reset()
                pending.insert(id)
                worker.async { [weak self,pack,permit] in
                    guard self?.stillWanted(id)==true else{
                        permit?.finish()
                        self?.enqueue(.discarded(id,permit))
                        return
                    }
                    let result = Result { try pack.read(id) }
                    permit?.finish()
                    self?.enqueue(.chunk(id,result,permit))
                }
            }
        }
        let active=Set(sorted.filter{$0.priority == 1}.map(\.id))
        let activeReady=pack != nil && !active.isEmpty && active.allSatisfy{cache[$0] != nil}
        let visible = sorted.compactMap { renderIDs.contains($0.id) ? cache[$0.id] : nil }
        let result=Snapshot(chunks:visible,resident:cache.count,pending:pending.count,bytes:bytes,
            error:fatal ?? (pressure ? "Active world data exceeds preview budget" : nil) ?? failed.values.sorted().first,
            opened:pack != nil,activeReady:activeReady,openFailure:fatal,warmBytes:warmBytes,
            warmHits:warmHits,evictions:evictions,admissionDeferrals:admissionDeferrals)
        if !admissionDeferred{retry.reset()}
        // Denied admission invalidates at its deadline even for unchanged demands.
        // Pending completion still forces reconcile through incoming replies.
        lastSnapshot=result
        return result
    }
}


/// Render-only expansion of the 64m world. Preserve native active/resident
/// priority, upgrade predictive cells if they also lie in the visible ring.
/// No new physics demands are created by this planner.
enum V9VisualCoverage {
    static func demands(near:[V8LineStore.Demand],x:Double,z:Double,radius:Int,pressure:UInt32)->[V8LineStore.Demand] {
        guard pressure<2,x.isFinite,z.isFinite,abs(x)<=1_000_000,abs(z)<=1_000_000 else{return near}
        let limit=max(2,min(radius,pressure==1 ? 5:12))
        let cx=Int32(floor(x/64)),cz=Int32(floor(z/64))
        var result=[V8CellID:V8LineStore.Demand]()
        for d in near {
            if let previous=result[d.id],previous.priority<=d.priority {continue}
            result[d.id]=d
        }
        for dx in -limit...limit {for dz in -limit...limit {
            let id=V8CellID(x:cx+Int32(dx),z:cz+Int32(dz))
            if let old=result[id],old.priority<=2 {continue}
            // Euclidean squared distance for admission within visual tier.
            result[id] = .init(id:id,priority:2,rank:1+dx*dx+dz*dz)
        }}
        return result.values.sorted {
            if $0.priority != $1.priority {return $0.priority<$1.priority}
            if $0.rank != $1.rank {return $0.rank<$1.rank}
            if $0.id.x != $1.id.x {return $0.id.x<$1.id.x}
            return $0.id.z<$1.id.z
        }
    }
}

extension V9VisualCoverage {
    static func skyline(x:Double,z:Double,pressure:UInt32)->[V8LineStore.Demand] {
        guard pressure<2,x.isFinite,z.isFinite,abs(x)<=1_000_000,abs(z)<=1_000_000 else{return []}
        let cx=Int32(floor(x/256)),cz=Int32(floor(z/256)),r=pressure==1 ? 3:5
        var result=[V8LineStore.Demand]()
        for dx in -r...r {for dz in -r...r {
            result.append(.init(id:V8CellID(x:cx+Int32(dx),z:cz+Int32(dz)),priority:2,rank:dx*dx+dz*dz))
        }}
        return result
    }
}


/// Render-owner memoization. The original coverage function depends only
/// on the exact native demand list, cell coordinates, radius and pressure.
/// Do not quantize actual geometry, physics, or player/camera coordinates.
/// One entry per layer bounds memory and preserves original ordering.
struct V15VisualCoverageCache {
    enum Layer:Hashable{case mass,ground,street,skyline}
    private struct Key:Equatable{
        let near:[V8LineStore.Demand]
        let x,z:Int32
        let radius:Int
        let pressure:UInt32
    }
    private struct Entry{
        let key:Key
        let demands:[V8LineStore.Demand]
    }
    private var entries=[Layer:Entry]()
    private(set) var hits:UInt64=0
    private(set) var rebuilds:UInt64=0

    mutating func demands(layer:Layer,near:[V8LineStore.Demand],
                          x:Double,z:Double,radius:Int,pressure:UInt32)->[V8LineStore.Demand]{
        let skyline=layer == .skyline
        guard x.isFinite,z.isFinite,abs(x)<=1_000_000,abs(z)<=1_000_000 else{
            entries.removeValue(forKey:layer)
            return skyline ? V9VisualCoverage.skyline(x:x,z:z,pressure:pressure):near
        }
        let width=skyline ? 256.0:64.0
        let key=Key(near:skyline ? []:near,x:Int32(floor(x/width)),
                    z:Int32(floor(z/width)),radius:skyline ? 0:radius,pressure:pressure)
        if let entry=entries[layer],entry.key==key{
            hits &+= 1
            return entry.demands
        }
        let result=skyline ? V9VisualCoverage.skyline(x:x,z:z,pressure:pressure):
            V9VisualCoverage.demands(near:near,x:x,z:z,radius:radius,pressure:pressure)
        entries[layer]=Entry(key:key,demands:result)
        rebuilds &+= 1
        return result
    }
}


/// Exact first-occurrence assembly, matching the original render loop.
/// No geometry reduction: duplicates are spatial memberships of one ID.
/// The immutable decoded records are shared across the worker boundary.
struct V15MassingAssembly {
    let vertices:[SIMD4<Float>]
    let ids:Set<UInt32>
    static func build(_ chunks:[V8LineChunk],excluding:Set<UInt32>=[])->Self{
        var seen=excluding
        var records=[SIMD4<Float>]()
        for chunk in chunks{
            for i in stride(from:0,to:chunk.vertices.count,by:3){
                let id=UInt32(chunk.vertices[i+2].x)
                if seen.insert(id).inserted{
                    records.append(chunk.vertices[i])
                    records.append(chunk.vertices[i+1])
                    records.append(chunk.vertices[i+2])
                }
            }
        }
        return .init(vertices:records,ids:seen)
    }
}

/// A worker may not write the render owner's state. The mailbox retains
/// a single completed value (including its memory lease) until taken.
/// Closing rejects all later publication; running work keeps its lease
/// until it actually finishes, not until cancellation was requested.
final class V15MassingMailbox<Value>{
    private let lock=NSLock()
    private var result:Value?
    private var running=false
    private var closed=false
    var busy:Bool{
        lock.lock();defer{lock.unlock()}
        return running || result != nil
    }
    @discardableResult
    func start(on queue:DispatchQueue,work:@escaping()->Value)->Bool{
        lock.lock()
        guard !closed,!running,result==nil else{lock.unlock();return false}
        running=true;lock.unlock()
        queue.async{[self] in
            let value=work()
            lock.lock()
            if !closed{result=value}
            running=false
            lock.unlock()
        }
        return true
    }
    func take()->Value?{
        lock.lock();defer{lock.unlock()}
        let value=result;result=nil
        return value
    }
    func close(){
        lock.lock()
        closed=true
        let discarded=result;result=nil
        lock.unlock()
        // Resource release must not run under the mailbox lock.
        withExtendedLifetime(discarded){}
    }
}


/// A hint can reorder reads only. The store computes wanted bytes and
/// visible IDs from the original demand order before applying these hints.
/// Active collision coverage stays first, then native resident coverage,
/// then forward predicted optional reads, then ordinary background work.
struct V15StreamReadHints:Equatable {
    var resident:Set<V8CellID>=[]
    var corridor:[V8CellID:Int]=[:]

    private func tier(_ demand:V8LineStore.Demand)->Int{
        if demand.priority==1{return 0}
        if demand.priority==2 && resident.contains(demand.id){return 1}
        if demand.priority<=3 && corridor[demand.id] != nil{return 2}
        if demand.priority==2{return 3}
        if demand.priority==3{return 4}
        return 5
    }

    func ordered(_ baseline:[V8LineStore.Demand])->[V8LineStore.Demand]{
        guard !resident.isEmpty || !corridor.isEmpty else{return baseline}
        // Keep the old deterministic ordering within equal hint classes.
        return baseline.enumerated().sorted{a,b in
            let ta=tier(a.element),tb=tier(b.element)
            if ta != tb{return ta<tb}
            if ta==1 || ta==2{
                let ra=corridor[a.element.id] ?? Int.max
                let rb=corridor[b.element.id] ?? Int.max
                if ra != rb{return ra<rb}
            }
            return a.offset<b.offset
        }.map(\.element)
    }
}

/// A bounded estimate of arrival along the actual velocity vector.
/// Position/velocity quantization affects IO priority only. It does not
/// alter player pose, visible geometry, physics, or memory limits.
struct V15StreamReadPlanner {
    private struct Key:Equatable{
        let x,z,vx,vz:Int
        let resident:Set<V8CellID>
        let coarse:Bool
    }
    private struct Entry{
        let key:Key
        let hints:V15StreamReadHints
    }
    private var nearEntry:Entry?
    private var farEntry:Entry?
    private(set) var hits:UInt64=0
    private(set) var rebuilds:UInt64=0

    mutating func hints(x:Double,z:Double,vx:Double,vz:Double,
                        native:[V8LineStore.Demand],pressure:UInt32,
                        coarse:Bool=false)->V15StreamReadHints{
        guard pressure==0,x.isFinite,z.isFinite,vx.isFinite,vz.isFinite,
              abs(x)<=1_000_000,abs(z)<=1_000_000,
              abs(vx)<=1000,abs(vz)<=1000 else{
            if coarse{farEntry=nil}else{nearEntry=nil}
            return .init()
        }
        let resident=coarse ? []:Set(native.filter{$0.priority==2}.map(\.id))
        let key=Key(x:Int(floor(x/16)),z:Int(floor(z/16)),
            vx:Int((vx/4).rounded()),vz:Int((vz/4).rounded()),
            resident:resident,coarse:coarse)
        let entry=coarse ? farEntry:nearEntry
        if let entry,entry.key==key{
            hits &+= 1
            return entry.hints
        }
        var result=V15StreamReadHints(resident:resident)
        let dx=Double(key.vx)*4,dz=Double(key.vz)*4
        let speed=hypot(dx,dz)
        if speed>=4{
            let sx=Double(key.x)*16+8,sz=Double(key.z)*16+8
            let width=coarse ? 256.0:64.0
            let originX=Int(floor(sx/width)),originZ=Int(floor(sz/width))
            let horizon=min(3.0,192.0/speed)
            // At most 13 sample positions and a 3x3 neighborhood. No
            // unbounded enumeration at extreme speeds or world edges.
            for sample in 0...12{
                let time=horizon*Double(sample)/12
                let cx=Int(floor((sx+dx*time)/width))
                let cz=Int(floor((sz+dz*time)/width))
                for oz in -1...1{for ox in -1...1{
                    let ix=cx+ox,iz=cz+oz
                    guard abs(ix-originX)<=4,abs(iz-originZ)<=4 else{continue}
                    let id=V8CellID(x:Int32(ix),z:Int32(iz))
                    let rank=sample*16+abs(ox)+abs(oz)
                    if rank < (result.corridor[id] ?? Int.max){
                        result.corridor[id]=rank
                    }
                }}
            }
        }
        let next=Entry(key:key,hints:result)
        if coarse{farEntry=next}else{nearEntry=next}
        rebuilds &+= 1
        return result
    }
}


/// Immutable mesh upload identity. A cell can occur in several distinct
/// source layers; revision and layer must both match the render owner.
enum V15MeshUploadLayer:Hashable{case ground,scenery,street}
struct V15MeshUploadKey:Hashable{
    let layer:V15MeshUploadLayer
    let id:V8CellID
    let revision:String
}
struct V15MeshUploadItem{
    let layer:V15MeshUploadLayer
    let chunk:V8LineChunk
    var key:V15MeshUploadKey{.init(layer:layer,id:chunk.id,revision:chunk.revision)}
    var needsMaterial:Bool{layer != .street && !chunk.attributes.isEmpty && !chunk.materialIDs.isEmpty}
    var materialIDBytes:Int{needsMaterial ? chunk.materialIDs.count*MemoryLayout<UInt16>.stride:0}
    var materialTableBytes:Int{needsMaterial ? chunk.materialTable.count*8*16:0}
    var bytes:Int{chunk.bytes+(layer == .street ? 0:chunk.attributes.count)+materialIDBytes}
}
enum V15MeshUploadBatch{
    // Keep the production layer order explicit and exercise the same
    // construction in the portable harness. No leading infix operator.
    static func items(ground:[V8LineChunk],scenery:[V8LineChunk],street:[V8LineChunk])->[V15MeshUploadItem]{
        var result=[V15MeshUploadItem]()
        result.reserveCapacity(ground.count+scenery.count+street.count)
        result.append(contentsOf:ground.map{V15MeshUploadItem(layer:.ground,chunk:$0)})
        result.append(contentsOf:scenery.map{V15MeshUploadItem(layer:.scenery,chunk:$0)})
        result.append(contentsOf:street.map{V15MeshUploadItem(layer:.street,chunk:$0)})
        return result
    }
    static func tableKeys(_ batch:[V15MeshUploadItem])->Set<V15MeshTableKey>{
        Set(batch.compactMap{item -> V15MeshTableKey? in
            guard item.needsMaterial,let revision=item.chunk.materialRevision else{return nil}
            return .init(layer:item.layer,revision:revision)
        })
    }
    static func ready(_ item:V15MeshUploadItem,revision:String?,geometry:Bool,attributes:Bool,material:Bool)->Bool{
        if item.bytes==0{return true}
        guard revision==item.chunk.revision,item.chunk.vertices.isEmpty || geometry else{return false}
        guard item.layer == .street || item.chunk.attributes.isEmpty || attributes else{return false}
        return !item.needsMaterial || material
    }
    static let softBytes=8*1024*1024
    static let maxItems=8
    /// Prioritize physical ground, retaining stable original order within
    /// each priority. A single larger item may use a dedicated admission:
    /// the caller must still obtain its full resource-ledger reservation.
    static func select(_ missing:[V15MeshUploadItem],physical:Set<V8CellID>)->[V15MeshUploadItem]{
        let first=missing.filter{$0.layer == .ground && physical.contains($0.chunk.id)}
        let other=missing.filter{!($0.layer == .ground && physical.contains($0.chunk.id))}
        var result=[V15MeshUploadItem](),bytes=0
        for item in first+other{
            if result.count>=maxItems{break}
            if !result.isEmpty && item.bytes>softBytes-bytes{break}
            result.append(item);bytes+=item.bytes
            if bytes>=softBytes{break}
        }
        return result
    }
    // Shared immutable table output and temporary packing charged once per
    // missing table per layer, not once per cell. Full cell sources and
    // output buffers remain charged until the mailbox is consumed.
    static func reservation(_ batch:[V15MeshUploadItem],residentTables:Set<V15MeshTableKey>)->Int{
        var seen=residentTables,total=0
        for item in batch{
            total+=item.chunk.residentBytes+item.bytes
            if item.needsMaterial,let revision=item.chunk.materialRevision,
               seen.insert(.init(layer:item.layer,revision:revision)).inserted{
                total+=item.materialTableBytes*2
            }
        }
        return total
    }
    static func accepts(_ key:V15MeshUploadKey,epoch:UInt64,currentEpoch:UInt64,
                        wanted:Set<V15MeshUploadKey>)->Bool{
        epoch==currentEpoch && wanted.contains(key)
    }
}

struct V15MeshTableKey:Hashable{
    let layer:V15MeshUploadLayer
    let revision:String
}


/// Exact 256 m demand reuse for the existing outer terrain/borough ring.
/// Independent of render position within the cell; no coverage change.
struct V15CoarseDemandCache {
    private struct Key:Equatable{
        let x,z:Int32
        let pressure:UInt32
    }
    private var key:Key?
    private var cached=[V8LineStore.Demand]()
    private(set) var hits:UInt64=0
    private(set) var rebuilds:UInt64=0
    mutating func demands(x:Double,z:Double,pressure:UInt32)->[V8LineStore.Demand]{
        guard x.isFinite,z.isFinite,abs(x)<=1_000_000,abs(z)<=1_000_000 else{
            key=nil;cached=[];return []
        }
        let next=Key(x:Int32(floor(x/256)),z:Int32(floor(z/256)),pressure:pressure)
        if key==next{hits &+= 1;return cached}
        let radius=pressure>=2 ? 1:pressure==1 ? 3:4
        var result=[V8LineStore.Demand]()
        result.reserveCapacity((radius*2+1)*(radius*2+1))
        for dx in -radius...radius{for dz in -radius...radius{
            let distance=max(abs(dx),abs(dz))
            result.append(.init(id:.init(x:next.x+Int32(dx),z:next.z+Int32(dz)),
                priority:distance<=1 ? 1:distance<=3 ? 2:3))
        }}
        key=next;cached=result;rebuilds &+= 1
        return result
    }
}

/// Original borough four-vector records, deduplicated in first-occurrence
/// order. Identity includes exact ordered cell revisions; stale geometry
/// cannot be reused when a pack is reopened or replaced.
struct V15BoroughSourceKey:Equatable {
    struct Cell:Equatable{let id:V8CellID;let revision:String}
    let cells:[Cell]
    init(_ chunks:[V8LineChunk]){cells=chunks.map{.init(id:$0.id,revision:$0.revision)}}
}
enum V15BoroughSourceAssembly {
    static func build(_ chunks:[V8LineChunk])->[SIMD4<Float>]{
        var seen=Set<UInt32>(),records=[SIMD4<Float>]()
        for chunk in chunks{
            for i in stride(from:0,to:chunk.vertices.count,by:4){
                if seen.insert(UInt32(chunk.vertices[i+2].x)).inserted{
                    records.append(chunk.vertices[i])
                    records.append(chunk.vertices[i+1])
                    records.append(chunk.vertices[i+2])
                    records.append(chunk.vertices[i+3])
                }
            }
        }
        return records
    }
}


/// Candidate terrain publishes only complete selected cells. A decoded
/// chunk without a matching installed geometry/material receipt must not
/// enter the draw encoder. An authenticated empty cell needs no GPU buffer.
enum V15TerrainUploadGate {
    static func ready(_ chunks:[V8LineChunk],installed:[V8CellID:String],
                      materialReady:Set<V8CellID>)->Bool{
        chunks.allSatisfy{chunk in
            if chunk.vertices.isEmpty{return true}
            guard installed[chunk.id]==chunk.revision else{return false}
            return chunk.attributes.isEmpty || chunk.materialIDs.isEmpty || materialReady.contains(chunk.id)
        }
    }
}


/// Camera-independent source identity for the candidate GPU culler.
/// A rotation must not invalidate a finished source preparation. Exact
/// residency order and immutable pack revisions still define the source.
enum V15BoroughResidentSource {
    static func select(_ chunks:[V8LineChunk])->[V8LineChunk]{
        // Admission ranks change while moving even if the resident set is
        // identical. Do not invalidate a worker reply merely because the
        // same opaque borough instances were prioritized in a new order.
        // Keep exact revision identity and duplicate verification intact.
        chunks.filter{!$0.vertices.isEmpty}.sorted{a,b in
            if a.id.x != b.id.x{return a.id.x<b.id.x}
            if a.id.z != b.id.z{return a.id.z<b.id.z}
            return a.revision<b.revision
        }
    }
    struct Record:Equatable{
        let chunk:Int
        let vector:Int
    }
    // Immutable first-occurrence index into original decoded arrays.
    // No intermediate complete geometry array is required.
    struct Plan{
        fileprivate let chunks:[V8LineChunk]
        fileprivate let records:[Record]
        var count:Int{records.count}
        var vectorCount:Int{count*4}
        var bytes:Int{vectorCount*MemoryLayout<SIMD4<Float>>.stride}
        @discardableResult
        func write(to destination:UnsafeMutableBufferPointer<SIMD4<Float>>)->Bool{
            guard destination.count==vectorCount else{return false}
            for (i,record) in records.enumerated(){
                let vertices=chunks[record.chunk].vertices
                let from=record.vector,to=i*4
                destination[to]=vertices[from]
                destination[to+1]=vertices[from+1]
                destination[to+2]=vertices[from+2]
                destination[to+3]=vertices[from+3]
            }
            return true
        }
    }
    // Verify duplicate records against their first original source.
    static func plan(_ chunks:[V8LineChunk])->Plan?{
        var offsets=[UInt32:Record](),records=[Record]()
        for (index,chunk) in chunks.enumerated(){
            guard chunk.vertices.count%4==0 else{return nil}
            for i in stride(from:0,to:chunk.vertices.count,by:4){
                let raw=chunk.vertices[i+2].x
                guard raw.isFinite,raw>=0,Double(raw)<=Double(UInt32.max),raw.rounded()==raw else{return nil}
                let id=UInt32(raw)
                if let first=offsets[id]{
                    let previous=chunks[first.chunk].vertices
                    for j in 0..<4 where previous[first.vector+j] != chunk.vertices[i+j]{return nil}
                }else{
                    let entry=Record(chunk:index,vector:i)
                    offsets[id]=entry;records.append(entry)
                }
            }
        }
        return .init(chunks:chunks,records:records)
    }
    // Regression adapter; Metal writes directly into shared storage.
    static func assemble(_ chunks:[V8LineChunk])->[SIMD4<Float>]?{
        guard let plan=plan(chunks) else{return nil}
        var result=Array(repeating:SIMD4<Float>.zero,count:plan.vectorCount)
        guard result.withUnsafeMutableBufferPointer({plan.write(to:$0)}) else{return nil}
        return result
    }
}
