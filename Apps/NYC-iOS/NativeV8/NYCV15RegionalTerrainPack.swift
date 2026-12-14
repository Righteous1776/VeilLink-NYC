import Foundation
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
        let v=try payload.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
        guard v.isRegularFile==true,v.isSymbolicLink != true,let n=v.fileSize,n>0,UInt64(n)==offset
        else{throw Invalid.extent}
        self.rows=rows;file=try FileHandle(forReadingFrom:payload)
        self.verify=check;self.budget=budget;revision=expectedRevision
        sourceRevision=m.sourceIndexSHA256;geometryCount=m.geometryCells;inheritedCount=old
        heldCount=m.held.count;absentCount=m.absent.count
    }
    deinit{try? file.close()}
    /// Geometry ancestry only; never an authorization to install collision.
    func meshDigest(_ key:Key)->String?{rows[key]?.sha256}
    func contains(_ key:Key)->Bool{rows[key] != nil}
    func requestCharge(_ key:Key)->Int?{rows[key]?.requestBytes}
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
        guard r.requestBytes<=budget else{throw Invalid.budget}
        evict(keeping:budget-r.requestBytes)
        try file.seek(toOffset:r.offset)
        guard let d=try file.read(upToCount:r.bytes),d.count==r.bytes,verify(d,r.sha256)
        else{throw Invalid.digest}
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
