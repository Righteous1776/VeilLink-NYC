import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// Storage only: exact world-space native binary32 triangle payload.
/// Every block is independently bounded. No floating-point transform
/// occurs during expansion, and all original corner order is retained.
enum V15ContactStorageCodec{
    enum Invalid:Error,Equatable{case extent,identity,layout,varint,index,geometry,digest}
    static let blockTriangles=4096
    static let maxTriangles=131072
    static let maxRaw=maxTriangles*36
    static let maxFile=32+maxRaw+(maxTriangles/blockTriangles)*24
    struct Stats:Equatable{
        var rawBlocks=0
        var fixedBlocks=0
        var deltaBlocks=0
        var total:Int{rawBlocks+fixedBlocks+deltaBlocks}
    }
    struct Expanded{
        let bytes:Data
        let stats:Stats
    }
    private struct Vertex:Hashable{
        let x,y,z:UInt32
    }
    private struct Reader{
        let data:Data
        let end:Int
        var cursor:Int
        init(_ data:Data,start:Int=0,end:Int?=nil){
            self.data=data;cursor=start;self.end=end ?? data.count
        }
        mutating func byte()throws->UInt8{
            guard cursor>=0,cursor<end else{throw Invalid.extent}
            defer{cursor+=1}
            return data[data.startIndex+cursor]
        }
        mutating func u16()throws->Int{
            let a=Int(try byte()),b=Int(try byte())
            return a | b<<8
        }
        mutating func u32()throws->UInt32{
            let a=UInt32(try byte()),b=UInt32(try byte())
            let c=UInt32(try byte()),d=UInt32(try byte())
            return a | b<<8 | c<<16 | d<<24
        }
        mutating func varint()throws->UInt32{
            var value:UInt32=0
            for i in 0..<5{
                let b=try byte()
                guard i != 4 || b<=15 else{throw Invalid.varint}
                value |= UInt32(b&127)<<UInt32(i*7)
                if b&128==0{
                    guard i==0 || b != 0 else{throw Invalid.varint}
                    return value
                }
            }
            throw Invalid.varint
        }
        mutating func section(_ bytes:Int)throws->Reader{
            guard bytes>=0,bytes<=end-cursor else{throw Invalid.extent}
            let start=cursor
            cursor+=bytes
            return Reader(data,start:start,end:cursor)
        }
        func finished()throws{
            guard cursor==end else{throw Invalid.layout}
        }
    }

    private static func valid(_ id:V8CellID)->Bool{
        (-4...4).contains(id.x) && (-4...4).contains(id.z)
    }
    private static func append(_ value:UInt32,to output:inout Data){
        var little=value.littleEndian
        withUnsafeBytes(of:&little){output.append(contentsOf:$0)}
    }
    private static func append(_ v:Vertex,to output:inout Data){
        append(v.x,to:&output);append(v.y,to:&output);append(v.z,to:&output)
    }
    private static func vertex(_ reader:inout Reader)throws->Vertex{
        .init(x:try reader.u32(),y:try reader.u32(),z:try reader.u32())
    }
    private static func xyz(_ v:Vertex,id:V8CellID)throws->SIMD3<Double>{
        let x=Double(Float(bitPattern:v.x)),y=Double(Float(bitPattern:v.y)),z=Double(Float(bitPattern:v.z))
        let ox=Double(id.x)*64,oz=Double(id.z)*64
        guard x.isFinite,y.isFinite,z.isFinite,
              x>=ox-1e-5,x<=ox+64+1e-5,z>=oz-1e-5,z<=oz+64+1e-5,
              abs(y)<=10000 else{throw Invalid.geometry}
        return .init(x,y,z)
    }
    private static func triangle(_ a:Vertex,_ b:Vertex,_ c:Vertex,id:V8CellID)throws{
        let p=try xyz(a,id:id),q=try xyz(b,id:id),r=try xyz(c,id:id)
        let u=q-p,v=r-p
        let det=u.x*v.z-u.z*v.x
        guard det < -1e-9 else{throw Invalid.geometry}
    }
    static func validateRaw(_ data:Data,id:V8CellID,triangles:Int)throws{
        guard valid(id),triangles>0,triangles<=maxTriangles,data.count==triangles*36 else{throw Invalid.extent}
        var r=Reader(data)
        for _ in 0..<triangles{
            let a=try vertex(&r),b=try vertex(&r),c=try vertex(&r)
            try triangle(a,b,c,id:id)
        }
        try r.finished()
    }
    static func decode(_ data:Data,id:V8CellID,expectedTriangles:Int)throws->Expanded{
        guard valid(id),expectedTriangles>0,expectedTriangles<=maxTriangles,
              data.count>=32,data.count<=maxFile else{throw Invalid.extent}
        guard data.prefix(8)==Data("NYCCTP01".utf8) else{throw Invalid.identity}
        var r=Reader(data,start:8)
        guard Int32(bitPattern:try r.u32())==id.x,
              Int32(bitPattern:try r.u32())==id.z else{throw Invalid.identity}
        let n=Int(try r.u32()),blocks=Int(try r.u32()),limit=Int(try r.u32())
        guard n==expectedTriangles,limit==blockTriangles,blocks==(n+limit-1)/limit,
              try r.u32()==0 else{throw Invalid.layout}
        var output=Data(capacity:n*36),stats=Stats()
        for index in 0..<blocks{
            let t=Int(try r.u32()),k=Int(try r.u32()),mode=Int(try r.u32())
            let v=Int(try r.u32()),i=Int(try r.u32())
            guard try r.u32()==0,t==min(limit,n-index*limit),k>0,k<=t*3,
                  (0...2).contains(mode),v+i<=t*36 else{throw Invalid.layout}
            var vr=try r.section(v),ir=try r.section(i)
            if mode==0{
                guard k==t*3,v==t*36,i==0 else{throw Invalid.layout}
                stats.rawBlocks+=1
                for _ in 0..<t{
                    let a=try vertex(&vr),b=try vertex(&vr),c=try vertex(&vr)
                    try triangle(a,b,c,id:id)
                    append(a,to:&output);append(b,to:&output);append(c,to:&output)
                }
            }else{
                guard v>0,i>0,v+i<t*36 else{throw Invalid.layout}
                if mode==1{
                    guard v==k*12,i==t*6 else{throw Invalid.layout}
                    stats.fixedBlocks+=1
                }else{
                    guard (k*3...k*15).contains(v),(t*3...t*15).contains(i) else{throw Invalid.layout}
                    stats.deltaBlocks+=1
                }
                var vertices=[Vertex]()
                vertices.reserveCapacity(k)
                var keys=Set<Vertex>()
                keys.reserveCapacity(k)
                var previous=Vertex(x:0,y:0,z:0)
                for _ in 0..<k{
                    let next:Vertex
                    if mode==1{next=try vertex(&vr)}
                    else{
                        next = .init(x:previous.x ^ (try vr.varint()),
                            y:previous.y ^ (try vr.varint()),z:previous.z ^ (try vr.varint()))
                    }
                    _=try xyz(next,id:id)
                    guard keys.insert(next).inserted else{throw Invalid.index}
                    vertices.append(next);previous=next
                }
                // Canonical first-use dictionary: newly referenced
                // vertices must occur in increasing dictionary order.
                var used=[Bool](repeating:false,count:k),nextUnused=0,last=0
                func take()throws->Vertex{
                    let index:Int
                    if mode==1{index=try ir.u16()}
                    else{
                        let code=Int64(try ir.varint())
                        let delta=code%2==0 ? code/2 : -(code/2)-1
                        let value=Int64(last)+delta
                        guard value>=0,value<Int64(k) else{throw Invalid.index}
                        index=Int(value)
                    }
                    guard (0..<k).contains(index) else{throw Invalid.index}
                    if !used[index]{
                        guard index==nextUnused else{throw Invalid.index}
                        used[index]=true;nextUnused+=1
                    }
                    last=index
                    return vertices[index]
                }
                for _ in 0..<t{
                    let a=try take(),b=try take(),c=try take()
                    try triangle(a,b,c,id:id)
                    append(a,to:&output);append(b,to:&output);append(c,to:&output)
                }
                guard nextUnused==k else{throw Invalid.index}
            }
            try vr.finished();try ir.finished()
        }
        try r.finished()
        guard output.count==n*36,stats.total==blocks else{throw Invalid.extent}
        return .init(bytes:output,stats:stats)
    }
}

/// Authenticated sidecar. Its receipt is tied to the exact original
/// complete-world manifest and does not authorize different collision.
final class V15ContactStoragePack{
    enum Invalid:Error,Equatable{case digest,manifest,identity,extent}
    static let completeRevision="bb35e394a71106fbab149810c341e348379b21506b9f53230c355f8c8f5e763d"
    private struct Parent:Decodable{
        let schema,status,sourceAuthoritySHA256:String
        let cells:[ParentCell]
        let totals:[String:Int]
    }
    private struct ParentCell:Decodable{
        let x,z:Int32
        let status,terrainSHA256,roadGeometrySHA256,contactSHA256,contactFile:String
        let contactBytes,contactTriangles:Int
        var id:V8CellID{.init(x:x,z:z)}
    }
    private struct Manifest:Decodable{
        let schema,status,sourceCompleteSHA256,sourceAuthoritySHA256:String
        let blockTriangles,maxFileBytes:Int
        let totals:[String:Int]
        let cells:[Row]
    }
    private struct Row:Decodable{
        let x,z:Int32
        let status,terrainSHA256,sourceRoadGeometrySHA256,sourceContactSHA256:String
        let sourceContactBytes,triangles:Int
        let file,mode,sha256:String
        let bytes,blocks,candidateBytes,sourceDeflateBytes,selectedDeflateBytes:Int
        let blockModes:[String:Int]
        var id:V8CellID{.init(x:x,z:z)}
    }
    struct Receipt{
        let id:V8CellID
        let terrainRevision,roadRevision,contactRevision:String
        let triangles,encodedBytes:Int
        let bytes:Data
    }
    let revision:String
    let ids:[V8CellID]
    let originalBytes,encodedBytes,originalDeflateBytes,encodedDeflateBytes:Int
    private let root:URL
    private let rows:[V8CellID:Row]
    private let verify:(Data,String)->Bool
    private static func validHash(_ value:String)->Bool{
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
        guard let n=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize,
              n>0,n<=limit else{throw Invalid.extent}
        let d=try Data(contentsOf:url)
        guard d.count==n else{throw Invalid.extent}
        return d
    }
    init(root:URL,completeManifest:URL,expectedRevision:String,verify:((Data,String)->Bool)?=nil)throws{
        let check=verify ?? Self.hash
        guard Self.validHash(expectedRevision) else{throw Invalid.digest}
        let parent=try Self.read(completeManifest,limit:8*1024*1024)
        let data=try Self.read(root.appendingPathComponent("contacts.json"),limit:8*1024*1024)
        guard check(parent,Self.completeRevision),check(data,expectedRevision) else{throw Invalid.digest}
        let p=try JSONDecoder().decode(Parent.self,from:parent)
        let m=try JSONDecoder().decode(Manifest.self,from:data)
        guard p.schema=="nyc-v15-complete-urban.v1",p.status=="diagnostic-only",p.cells.count==81,
              m.schema=="nyc-v15-contact-storage.v1",m.status=="candidate-not-active",
              m.sourceCompleteSHA256==Self.completeRevision,m.sourceAuthoritySHA256==p.sourceAuthoritySHA256,
              m.blockTriangles==V15ContactStorageCodec.blockTriangles,m.maxFileBytes==V15ContactStorageCodec.maxFile,
              m.cells.count==81 else{throw Invalid.manifest}
        var parents=[V8CellID:ParentCell]()
        for row in p.cells{
            guard (-4...4).contains(row.x),(-4...4).contains(row.z),row.status=="admitted",
                  parents.updateValue(row,forKey:row.id)==nil else{throw Invalid.identity}
        }
        var map=[V8CellID:Row](),totals=[String:Int]()
        for r in m.cells{
            guard let old=parents[r.id],map[r.id]==nil,r.status=="admitted",
                  r.terrainSHA256==old.terrainSHA256,r.sourceRoadGeometrySHA256==old.roadGeometrySHA256,
                  r.sourceContactSHA256==old.contactSHA256,r.triangles==old.contactTriangles,
                  (1...V15ContactStorageCodec.maxTriangles).contains(r.triangles),
                  r.sourceContactBytes==r.triangles*36,r.sourceContactBytes==old.contactBytes,
                  [r.terrainSHA256,r.sourceRoadGeometrySHA256,r.sourceContactSHA256,r.sha256].allSatisfy(Self.validHash),
                  r.bytes>0,r.bytes<=r.sourceContactBytes,r.candidateBytes>0,
                  r.candidateBytes<=V15ContactStorageCodec.maxFile,
                  r.sourceDeflateBytes>0,r.sourceDeflateBytes<=r.sourceContactBytes+65536,
                  r.selectedDeflateBytes>0,r.selectedDeflateBytes<=r.bytes+65536,
                  r.blockModes.allSatisfy({["0","1","2"].contains($0.key) && (1...32).contains($0.value)}) else{
                throw Invalid.identity
            }
            let stem="\(r.x)_\(r.z)"
            if r.mode=="blocked"{
                let count=(r.triangles+V15ContactStorageCodec.blockTriangles-1)/V15ContactStorageCodec.blockTriangles
                guard r.file==stem+".ctp",r.bytes==r.candidateBytes,r.bytes<r.sourceContactBytes,
                      r.blocks==count,r.blockModes.values.reduce(0,+)==count else{throw Invalid.manifest}
                totals["blockedCells",default:0]+=1
            }else{
                guard r.mode=="raw",r.file==stem+".tri",r.bytes==r.sourceContactBytes,
                      r.candidateBytes>=r.bytes,r.sha256==r.sourceContactSHA256,
                      r.blocks==0,r.blockModes.isEmpty,r.selectedDeflateBytes==r.sourceDeflateBytes else{throw Invalid.manifest}
            }
            map[r.id]=r
            for (k,v) in [("cells",1),("triangles",r.triangles),("sourceContactBytes",r.sourceContactBytes),
                          ("bytes",r.bytes),("blocks",r.blocks),("sourceDeflateBytes",r.sourceDeflateBytes),
                          ("selectedDeflateBytes",r.selectedDeflateBytes)]{
                totals[k,default:0]+=v
            }
            for (k,v) in r.blockModes{totals["blocksMode"+k,default:0]+=v}
        }
        guard totals.allSatisfy({m.totals[$0.key]==$0.value}),
              totals["triangles"]==p.totals["contactTriangles"],
              totals["bytes",default:0]<totals["sourceContactBytes",default:0] else{throw Invalid.manifest}
        self.root=root;rows=map;self.verify=check;revision=expectedRevision
        ids=map.keys.sorted{$0.x==$1.x ? $0.z<$1.z:$0.x<$1.x}
        originalBytes=totals["sourceContactBytes"]!;encodedBytes=totals["bytes"]!
        originalDeflateBytes=totals["sourceDeflateBytes"]!;encodedDeflateBytes=totals["selectedDeflateBytes"]!
    }
    func load(_ id:V8CellID)throws->Receipt{
        guard let r=rows[id] else{throw Invalid.identity}
        let raw=try Self.read(root.appendingPathComponent(r.file),limit:r.bytes)
        guard raw.count==r.bytes,verify(raw,r.sha256) else{throw Invalid.digest}
        let expanded:Data
        if r.mode=="blocked"{
            let result=try V15ContactStorageCodec.decode(raw,id:id,expectedTriangles:r.triangles)
            guard result.stats.total==r.blocks,result.stats.rawBlocks==r.blockModes["0",default:0],
                  result.stats.fixedBlocks==r.blockModes["1",default:0],
                  result.stats.deltaBlocks==r.blockModes["2",default:0] else{throw Invalid.manifest}
            expanded=result.bytes
        }else{
            try V15ContactStorageCodec.validateRaw(raw,id:id,triangles:r.triangles)
            expanded=raw
        }
        guard expanded.count==r.sourceContactBytes,verify(expanded,r.sourceContactSHA256) else{throw Invalid.digest}
        return .init(id:id,terrainRevision:r.terrainSHA256,roadRevision:r.sourceRoadGeometrySHA256,
            contactRevision:r.sourceContactSHA256,triangles:r.triangles,encodedBytes:r.bytes,bytes:expanded)
    }
}
