import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// Lossless face-factored candidate ABI. The five vertex words and two
/// face words retain all original Float32 / packed attribute bits.
struct V15FaceRoadPage{
    let vertices,indices,faces,materials:Data
    let vertexCount,triangles:Int
    var bytes:Int{vertices.count+indices.count+faces.count+materials.count}

    fileprivate static func word(_ d:Data,_ offset:Int)->UInt32{
        UInt32(d[offset]) | UInt32(d[offset+1])<<8 |
            UInt32(d[offset+2])<<16 | UInt32(d[offset+3])<<24
    }
    fileprivate static func short(_ d:Data,_ offset:Int)->UInt16{
        UInt16(d[offset]) | UInt16(d[offset+1])<<8
    }
    fileprivate static func append(_ d:inout Data,_ value:UInt32){
        var little=value.littleEndian
        withUnsafeBytes(of:&little){d.append(contentsOf:$0)}
    }

    /// Exact original streams, including the sign bit of a zero UV.
    func expand()->(positions:Data,attributes:Data){
        var p=Data(capacity:triangles*48),a=Data(capacity:triangles*36)
        for i in 0..<triangles{
            let rgb=faces[(i*8)..<(i*8+4)]
            let normal=faces[(i*8+4)..<(i*8+8)]
            for j in 0..<3{
                let k=Int(Self.short(indices,(i*3+j)*2))*20
                p.append(vertices[k..<k+12]);p.append(rgb)
                a.append(normal);a.append(vertices[k+12..<k+20])
            }
        }
        return (p,a)
    }
}

struct V15FaceRoadReceipt:Equatable{
    let id:V8CellID
    let triangles,vertices,pageCount,renderBytes,contactTriangles:Int
    let sourceRoadRevision,sourceContactRevision:String
}
private struct V15FaceVertexKey:Hashable{
    let x,y,z,u,v:UInt32
}

final class V15FaceRoadPack{
    enum Invalid:Error{case digest,manifest,extent,identity,vertex,face,material,contact}
    private struct Complete:Decodable{
        let schema,status,roadParentSHA256,roadIndexSHA256,materialTableSHA256:String
        let sourceWorldRevision:String?
        let totals:[String:Int]
        let cells:[CompleteRow]
    }
    private struct CompleteRow:Decodable{
        let x,z:Int32
        let status:String
        let roadGeometrySHA256,contactSHA256:String?
        let roadTriangles,roadPages,contactTriangles,roadEncodedBytes:Int?
        var id:V8CellID{.init(x:x,z:z)}
    }
    private struct Source:Decodable{
        let schema,status,materialTableSHA256:String
        let sourceRoadSHA256,parentSHA256:String?
        let cells:[SourceRow]
    }
    private struct SourceRow:Decodable{
        let x,z:Int32
        let status:String
        let triangles:Int?
        let sourceGeometrySHA256:String?
        let pages:[SourcePage]?
        var id:V8CellID{.init(x:x,z:z)}
    }
    private struct SourcePage:Decodable{
        let page,triangles,vertices,firstTriangle,bytes:Int
        let sha256,sourceGeometrySHA256,sourceAttributeSHA256,sourceMaterialSHA256:String
    }
    private struct Manifest:Decodable{
        let schema,status,sourceCompleteSHA256,sourceIndexedSHA256,sourceParentSHA256,materialTableSHA256:String
        let sourceWorldRevision:String?
        let vertexBytes,triangleSidecarBytes:Int
        let totals:[String:Int]
        let cells:[Row]
    }
    private struct Row:Decodable{
        let x,z:Int32
        let status:String
        let sourceRoadGeometrySHA256,sourceContactSHA256:String?
        let triangles,contactTriangles,vertices,bytes,sourceIndexedBytes:Int?
        let pages:[Page]?
        var id:V8CellID{.init(x:x,z:z)}
    }
    private struct Page:Decodable{
        let page,triangles,vertices,firstTriangle,bytes:Int
        let file,sha256,sourceIndexedSHA256,sourceGeometrySHA256,sourceAttributeSHA256,sourceMaterialSHA256:String
        let sourceIndexedBytes,sourceIndexedVertices:Int
    }
    private struct Accumulator{
        #if canImport(CryptoKit)
        var hash=SHA256()
        #endif
        var fallback=Data()
        let incremental:Bool
        mutating func update(_ data:Data){
            #if canImport(CryptoKit)
            if incremental{hash.update(data:data);return}
            #endif
            fallback.append(data)
        }
        mutating func matches(_ expected:String,check:(Data,String)->Bool)->Bool{
            #if canImport(CryptoKit)
            if incremental{return hash.finalize().map{String(format:"%02x",$0)}.joined()==expected}
            #endif
            return check(fallback,expected)
        }
    }

    private let root:URL
    private let rows:[V8CellID:Row]
    private let check:(Data,String)->Bool
    private let incremental:Bool
    private let resourceRead:(URL,Int)throws->Data
    let completeRevision,compactRevision:String
    let materialTable:[V11MaterialDescriptor]
    let cellCount,triangleCount,vertexCount,renderBytes:Int
    private static func hash(_ d:Data,_ expected:String)->Bool{
        #if canImport(CryptoKit)
        return SHA256.hash(data:d).map{String(format:"%02x",$0)}.joined()==expected
        #else
        return false
        #endif
    }
    private static func validHash(_ s:String)->Bool{
        s.utf8.count==64 && s.utf8.allSatisfy{(48...57).contains($0)||(97...102).contains($0)}
    }
    private static func read(_ path:URL,_ max:Int)throws->Data{
        guard let size=try path.resourceValues(forKeys:[.fileSizeKey]).fileSize,size>0,size<=max else{throw Invalid.extent}
        let data=try Data(contentsOf:path)
        guard data.count==size else{throw Invalid.extent}
        return data
    }
    private static func map<T>(_ array:[T],expanded:Bool,id:(T)->V8CellID)throws->[V8CellID:T]{
        guard array.count==(expanded ? 110:81) else{throw Invalid.manifest}
        var result=[V8CellID:T]()
        for item in array{
            let key=id(item)
            guard (expanded ? (-5...5):(-4...4)).contains(key.x),
                  (expanded ? (-5...4):(-4...4)).contains(key.z),
                  result.updateValue(item,forKey:key)==nil else{throw Invalid.manifest}
        }
        return result
    }

    init(root:URL,complete:URL,expectedComplete:String,expectedCompact:String,
         verify:((Data,String)->Bool)?=nil,resourceRead:((URL,Int)throws->Data)?=nil,
         expandedWorld:String?=nil)throws{
        guard Self.validHash(expectedComplete),Self.validHash(expectedCompact) else{throw Invalid.digest}
        let check=verify ?? Self.hash
        let read:(URL,Int)throws->Data=resourceRead ?? {url,limit in try Self.read(url,limit)}
        let completeData=try read(complete.appendingPathComponent("complete.json"),8*1024*1024)
        let manifestData=try read(root.appendingPathComponent("face-roads.json"),8*1024*1024)
        guard check(completeData,expectedComplete),check(manifestData,expectedCompact) else{throw Invalid.digest}
        let decoder=JSONDecoder()
        let c=try decoder.decode(Complete.self,from:completeData)
        let f=try decoder.decode(Manifest.self,from:manifestData)
        let expanded=expandedWorld != nil
        guard c.schema==(expanded ? "nyc-v15-expanded-runtime-view.v1":"nyc-v15-complete-urban.v1"),
              c.status==(expanded ? "candidate-not-active":"diagnostic-only"),
              f.schema==(expanded ? "nyc-v15-expanded-face-view.v1":"nyc-v15-face-constant-roads.v1"),
              c.sourceWorldRevision==expandedWorld,f.sourceWorldRevision==expandedWorld,
              expandedWorld.map(Self.validHash) != false,f.status=="candidate-not-active",
              f.sourceCompleteSHA256==expectedComplete,f.sourceIndexedSHA256==c.roadIndexSHA256,
              f.sourceParentSHA256==c.roadParentSHA256,f.materialTableSHA256==c.materialTableSHA256,
              f.vertexBytes==20,f.triangleSidecarBytes==16 else{throw Invalid.manifest}
        let index=try read(complete.appendingPathComponent("Roads/indexed.json"),8*1024*1024)
        let originalMat=try read(complete.appendingPathComponent("Roads/materials.json"),8*1024*1024)
        let compactMat=try read(root.appendingPathComponent("materials.json"),8*1024*1024)
        guard check(index,c.roadIndexSHA256),check(originalMat,c.materialTableSHA256),
              compactMat==originalMat else{throw Invalid.digest}
        let source=try decoder.decode(Source.self,from:index)
        guard source.schema==(expanded ? "nyc-v15-expanded-indexed-roads.v1":"nyc-v15-indexed-curve-roads.v1"),source.status=="candidate-not-active",
              (expanded ? source.parentSHA256:source.sourceRoadSHA256)==c.roadParentSHA256,source.materialTableSHA256==c.materialTableSHA256 else{throw Invalid.identity}
        let table=try decoder.decode([V11MaterialDescriptor].self,from:compactMat)
        guard !table.isEmpty,table.count<=65535,table.allSatisfy(\.valid) else{throw Invalid.material}
        let completeMap=try Self.map(c.cells,expanded:expanded,id:{$0.id})
        let sourceMap=try Self.map(source.cells,expanded:expanded,id:{$0.id})
        let compactMap=try Self.map(f.cells,expanded:expanded,id:{$0.id})
        var n=0,k=0,bytes=0,pages=0,oldBytes=0,oldVertices=0,admitted=0,expandedPages=0
        for (id,row) in compactMap{
            guard let original=completeMap[id],let previous=sourceMap[id] else{throw Invalid.identity}
            if row.status=="review"{
                guard original.status=="review",previous.status=="review",row.pages==nil else{throw Invalid.identity}
                continue
            }
            guard row.status=="face-constant-candidate",original.status=="admitted",previous.status=="indexed-candidate",
                  row.sourceRoadGeometrySHA256==original.roadGeometrySHA256,
                  row.sourceRoadGeometrySHA256==previous.sourceGeometrySHA256,
                  row.sourceContactSHA256==original.contactSHA256,
                  let geometry=row.sourceRoadGeometrySHA256,let contact=row.sourceContactSHA256,
                  Self.validHash(geometry),Self.validHash(contact),
                  let count=row.triangles,(1...262144).contains(count),count==original.roadTriangles,count==previous.triangles,
                  let nc=row.contactTriangles,(1...min(count,131072)).contains(nc),nc==original.contactTriangles,
                  let list=row.pages,let prior=previous.pages,list.count==prior.count,
                  list.count==original.roadPages,(1...17).contains(list.count) else{throw Invalid.manifest}
            var cursor=0,localVertices=0,localBytes=0,localOld=0
            for (j,p) in list.enumerated(){
                let q=prior[j],t=p.triangles,v=p.vertices
                guard p.page==j,q.page==j,p.file=="\(id.x)_\(id.z)_p\(j).fcr",
                      p.firstTriangle==cursor,q.firstTriangle==cursor,
                      (1...16000).contains(t),t==q.triangles,(1...t*3).contains(v),v<=48000,
                      p.bytes==32+v*20+t*16,p.sourceIndexedBytes==q.bytes,
                      p.sourceIndexedVertices==q.vertices,p.sourceIndexedSHA256==q.sha256,
                      p.sourceGeometrySHA256==q.sourceGeometrySHA256,
                      p.sourceAttributeSHA256==q.sourceAttributeSHA256,
                      p.sourceMaterialSHA256==q.sourceMaterialSHA256,
                      [p.sha256,p.sourceIndexedSHA256,p.sourceGeometrySHA256,p.sourceAttributeSHA256,
                       p.sourceMaterialSHA256].allSatisfy(Self.validHash) else{throw Invalid.identity}
                cursor+=t;localVertices+=v;localBytes+=p.bytes;localOld+=q.bytes
                oldVertices+=q.vertices
                if p.bytes>q.bytes{expandedPages+=1}
            }
            guard cursor==count,localVertices==row.vertices,localBytes==row.bytes,
                  localOld==row.sourceIndexedBytes,localOld==original.roadEncodedBytes else{throw Invalid.extent}
            n+=count;k+=localVertices;bytes+=localBytes;oldBytes+=localOld;pages+=list.count;admitted+=1
        }
        let values=["triangles":n,"vertices":k,"oldVertices":oldVertices,"bytes":bytes,
                    "oldBytes":oldBytes,"pages":pages,"admittedCells":admitted,"expandedPages":expandedPages]
        guard values.allSatisfy({f.totals[$0.key]==$0.value}),n==c.totals["roadTriangles"],
              admitted==c.totals["admittedCells"],oldBytes==c.totals["roadEncodedBytes"],
              bytes<oldBytes else{throw Invalid.manifest}
        self.root=root;rows=compactMap;self.check=check;materialTable=table;self.resourceRead=read
        completeRevision=expectedComplete;compactRevision=expectedCompact
        cellCount=admitted;triangleCount=n;vertexCount=k;renderBytes=bytes-pages*32
        #if canImport(CryptoKit)
        incremental=verify==nil
        #else
        incremental=false
        #endif
    }

    private func decode(_ raw:Data,_ e:Page,_ id:V8CellID)throws->V15FaceRoadPage{
        typealias P=V15FaceRoadPage
        guard raw.count==e.bytes,check(raw,e.sha256),raw.prefix(8)==Data("NYCFC001".utf8),
              Int32(bitPattern:P.word(raw,8))==id.x,Int32(bitPattern:P.word(raw,12))==id.z,
              P.word(raw,16)==UInt32(e.page),P.word(raw,20)==UInt32(e.triangles),
              P.word(raw,24)==UInt32(e.vertices),P.word(raw,28)==0 else{throw Invalid.digest}
        let vEnd=32+e.vertices*20,iEnd=vEnd+e.triangles*6,fEnd=iEnd+e.triangles*8
        guard fEnd+e.triangles*2==raw.count else{throw Invalid.extent}
        let p=P(vertices:raw.subdata(in:32..<vEnd),indices:raw.subdata(in:vEnd..<iEnd),
                faces:raw.subdata(in:iEnd..<fEnd),materials:raw.subdata(in:fEnd..<raw.count),
                vertexCount:e.vertices,triangles:e.triangles)
        var unique=Set<V15FaceVertexKey>()
        unique.reserveCapacity(e.vertices)
        for i in 0..<e.vertices{
            let o=i*20
            let key=V15FaceVertexKey(x:P.word(p.vertices,o),y:P.word(p.vertices,o+4),
                z:P.word(p.vertices,o+8),u:P.word(p.vertices,o+12),v:P.word(p.vertices,o+16))
            let x=Float(bitPattern:key.x),y=Float(bitPattern:key.y),z=Float(bitPattern:key.z)
            let u=Float(bitPattern:key.u),v=Float(bitPattern:key.v)
            guard unique.insert(key).inserted,(0...64).contains(x),(0...64).contains(z),
                  y.isFinite,abs(y)<=10000,u.isFinite,v.isFinite,abs(u)<=1000000,abs(v)<=1000000 else{throw Invalid.vertex}
        }
        var used=[Bool](repeating:false,count:e.vertices)
        let allowed:Set<String>=["road-surface","sidewalk","curb","park-paving","park-lawn"]
        for i in 0..<e.triangles{
            let rgb=Float(bitPattern:P.word(p.faces,i*8))
            let normal=P.word(p.faces,i*8+4)
            let material=Int(P.short(p.materials,i*2))
            guard materialTable.indices.contains(material),allowed.contains(materialTable[material].family),
                  rgb==Float(materialTable[material].legacyRGB),normal&0x40000000 != 0 else{throw Invalid.material}
            var q=[SIMD2<Double>]()
            q.reserveCapacity(3)
            for j in 0..<3{
                let k=Int(P.short(p.indices,(i*3+j)*2))
                guard used.indices.contains(k) else{throw Invalid.vertex}
                used[k]=true
                let o=k*20
                if normal&0x80000000==0{
                    guard Float(bitPattern:P.word(p.vertices,o+12))==0,
                          Float(bitPattern:P.word(p.vertices,o+16))==0 else{throw Invalid.face}
                }
                q.append(SIMD2(Double(Float(bitPattern:P.word(p.vertices,o))),
                               Double(Float(bitPattern:P.word(p.vertices,o+8)))))
            }
            let a=q[1]-q[0],b=q[2]-q[0]
            guard a.x*b.y-a.y*b.x < -1e-9 else{throw Invalid.face}
        }
        guard used.allSatisfy({$0}) else{throw Invalid.vertex}
        let expanded=p.expand()
        guard check(expanded.positions,e.sourceGeometrySHA256),
              check(expanded.attributes,e.sourceAttributeSHA256),
              check(p.materials,e.sourceMaterialSHA256) else{throw Invalid.digest}
        return p
    }

    struct DerivedContact {
        let receipt:V15FaceRoadReceipt
        let bytes:Data
    }

    /// Reuse the exact per-page contact bytes already produced for the
    /// source hash check. No separate contact payload is read from disk.
    /// Neither the accumulated bytes nor the final receipt escape if a
    /// later page/hash check or consumer callback fails.
    func deriveContact(_ id:V8CellID,receive:(V15FaceRoadPage)throws->Void = {_ in})throws->DerivedContact?{
        guard let row=rows[id] else{throw Invalid.manifest}
        if row.status=="review"{return nil}
        guard let count=row.contactTriangles,(1...131072).contains(count) else{throw Invalid.contact}
        var bytes=Data(capacity:count*36)
        let receipt=try readPages(id,receive:receive,contactPage:{page in
            guard page.count%36==0,page.count<=count*36-bytes.count else{throw Invalid.contact}
            bytes.append(page)
        })
        guard let receipt,receipt.contactTriangles==count,bytes.count==count*36 else{throw Invalid.contact}
        return .init(receipt:receipt,bytes:bytes)
    }

    /// Only a final receipt admits the staged page list. Callback failure,
    /// later hash failure or incomplete contact invalidates the entire cell.
    func visit(_ id:V8CellID,_ receive:(V15FaceRoadPage)throws->Void)throws->V15FaceRoadReceipt?{
        try readPages(id,receive:receive,contactPage:{_ in})
    }

    private func readPages(_ id:V8CellID,receive:(V15FaceRoadPage)throws->Void,
                           contactPage:(Data)throws->Void)throws->V15FaceRoadReceipt?{
        guard let row=rows[id] else{throw Invalid.manifest}
        if row.status=="review"{return nil}
        guard let list=row.pages,let geometry=row.sourceRoadGeometrySHA256,
              let contact=row.sourceContactSHA256 else{throw Invalid.manifest}
        var worldHash=Accumulator(incremental:incremental),contactHash=Accumulator(incremental:incremental)
        var triangles=0,vertices=0,bytes=0,contacts=0
        let ox=Float(id.x)*64,oz=Float(id.z)*64
        for e in list{
            let raw=try resourceRead(root.appendingPathComponent(e.file),2*1024*1024)
            let p=try decode(raw,e,id)
            var world=Data(capacity:p.triangles*36),ground=Data(capacity:p.triangles*36)
            for t in 0..<p.triangles{
                let m=Int(V15FaceRoadPage.short(p.materials,t*2))
                let solid=materialTable[m].family != "curb"
                if solid{contacts+=1}
                for j in 0..<3{
                    let k=Int(V15FaceRoadPage.short(p.indices,(t*3+j)*2))*20
                    let x=Float(bitPattern:V15FaceRoadPage.word(p.vertices,k))+ox
                    let y=V15FaceRoadPage.word(p.vertices,k+4)
                    let z=Float(bitPattern:V15FaceRoadPage.word(p.vertices,k+8))+oz
                    for value in [x.bitPattern,y,z.bitPattern]{
                        V15FaceRoadPage.append(&world,value)
                        if solid{V15FaceRoadPage.append(&ground,value)}
                    }
                }
            }
            worldHash.update(world);contactHash.update(ground)
            try contactPage(ground)
            try receive(p)
            triangles+=p.triangles;vertices+=p.vertexCount;bytes+=p.bytes
        }
        guard triangles==row.triangles,vertices==row.vertices,
              bytes+list.count*32==row.bytes,contacts==row.contactTriangles,
              worldHash.matches(geometry,check:check),contactHash.matches(contact,check:check) else{throw Invalid.contact}
        return .init(id:id,triangles:triangles,vertices:vertices,pageCount:list.count,renderBytes:bytes,
                     contactTriangles:contacts,sourceRoadRevision:geometry,sourceContactRevision:contact)
    }
}
