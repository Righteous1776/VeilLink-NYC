import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// Exact original render bytes, but unique vertex records and UInt16 indices.
/// One index addresses both the position and the packed attribute buffer.
/// Material IDs remain per triangle and retain the original primitive order.
struct V15IndexedRoadPage {
    let positions,attributes,indices,materials:Data
    let vertices,triangles:Int
    var bytes:Int{positions.count+attributes.count+indices.count+materials.count}
    func expand()->(positions:Data,attributes:Data){
        var p=Data(capacity:triangles*48),a=Data(capacity:triangles*36)
        for i in 0..<(triangles*3){
            let k=Int(UInt16(indices[i*2])|UInt16(indices[i*2+1])<<8)
            p.append(positions[k*16..<k*16+16])
            a.append(attributes[k*12..<k*12+12])
        }
        return (p,a)
    }
}
struct V15IndexedRoadCell{
    let id:V8CellID
    let pages:[V15IndexedRoadPage]
    let contact:Data
    let triangles,contactTriangles:Int
    let revision:String
    var renderBytes:Int{pages.reduce(0){$0+$1.bytes}}
    // Conservative accounting for compact CPU and GPU storage, copied
    // native ground, 8x8-bin memberships and temporary upload buffers.
    // This is not an on-device measured allocation.
    var charge:Int{renderBytes*2+contact.count*2+contactTriangles*24}
}
/// Fixed-width key replaces per-vertex Data allocation while preserving
/// exact equality over every position, RGB, normal and UV bit.
private struct V15RoadVertexKey:Hashable{
    let a,b,c,d,e,f,g:UInt32
}
struct V15IndexedRoadStreamReceipt:Equatable{
    let id:V8CellID
    let triangles,contactTriangles,vertices,pageCount,renderBytes:Int
    let revision:String
}
final class V15IndexedRoadPack{
    enum Invalid:Error{case manifest,digest,extent,vertex,index,material,geometry,contact}
    private struct Parent:Decodable{
        let schema,status:String
        let triangleLimit,visualTriangleLimit,triangles,admittedCells:Int
        let cells:[ParentCell]
    }
    private struct ParentCell:Decodable{
        let x,z:Int32
        let status:String
        let triangles,contactTriangles:Int?
        let geometrySHA256:String?
        let pages:[ParentPage]?
    }
    private struct ParentPage:Decodable{
        let page,firstTriangle,triangles:Int
        let geometrySHA256,attributeSHA256,materialSHA256:String
    }
    private struct Index:Decodable{
        let schema,status,sourceRoadSHA256,materialTableSHA256:String
        let triangles,vertices,pages,originalRenderBytes,indexedRenderBytes:Int
        let cells:[Row]
    }
    private struct Row:Decodable{
        let x,z:Int32
        let status:String
        let triangles:Int?
        let sourceGeometrySHA256:String?
        let pages:[Page]?
    }
    private struct Page:Decodable{
        let page,triangles,vertices,firstTriangle,bytes:Int
        let file,sha256,sourceGeometrySHA256,sourceAttributeSHA256,sourceMaterialSHA256:String
    }
    private let directory:URL
    private let rows:[V8CellID:Row]
    private let parents:[V8CellID:ParentCell]
    private let verify:(Data,String)->Bool
    private let incrementalWorldHash:Bool
    let materialTable:[V11MaterialDescriptor]
    let triangleCount,cellCount:Int
    private static func hash(_ data:Data,_ expected:String)->Bool{
        #if canImport(CryptoKit)
        return SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()==expected
        #else
        return false
        #endif
    }
    private static func validHash(_ s:String)->Bool{
        s.utf8.count==64 && s.utf8.allSatisfy{(48...57).contains($0)||(97...102).contains($0)}
    }
    private static func read(_ url:URL,_ max:Int)throws->Data{
        guard let n=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize,n>0,n<=max else{throw Invalid.extent}
        let d=try Data(contentsOf:url)
        guard d.count==n else{throw Invalid.extent}
        return d
    }
    private static func word(_ d:Data,_ o:Int)->UInt32{
        UInt32(d[o])|UInt32(d[o+1])<<8|UInt32(d[o+2])<<16|UInt32(d[o+3])<<24
    }
    private static func short(_ d:Data,_ o:Int)->UInt16{UInt16(d[o])|UInt16(d[o+1])<<8}
    private static func appendWord(_ d:inout Data,_ v:UInt32){
        var w=v.littleEndian
        withUnsafeBytes(of:&w){d.append(contentsOf:$0)}
    }
    init(directory:URL,parentManifest:URL,completeCells:Bool=false,verify:((Data,String)->Bool)?=nil)throws{
        let check=verify ?? Self.hash
        let i=try JSONDecoder().decode(Index.self,from:Self.read(directory.appendingPathComponent("indexed.json"),8*1024*1024))
        guard i.schema=="nyc-v15-indexed-curve-roads.v1",i.status=="candidate-not-active",
              Self.validHash(i.sourceRoadSHA256),Self.validHash(i.materialTableSHA256),i.cells.count==81 else{throw Invalid.manifest}
        let parent=try Self.read(parentManifest,8*1024*1024)
        guard check(parent,i.sourceRoadSHA256) else{throw Invalid.digest}
        let p=try JSONDecoder().decode(Parent.self,from:parent)
        guard p.schema==(completeCells ? "nyc-v15-complete-curve-roads.v1":"nyc-v15-curve-roads.v1"),p.status=="candidate-not-active",p.triangleLimit==131072,
              p.visualTriangleLimit==262144,p.cells.count==81,p.triangles==i.triangles else{throw Invalid.manifest}
        let mat=try Self.read(directory.appendingPathComponent("materials.json"),8*1024*1024)
        guard check(mat,i.materialTableSHA256) else{throw Invalid.digest}
        let table=try JSONDecoder().decode([V11MaterialDescriptor].self,from:mat)
        guard !table.isEmpty,table.count<=65535,table.allSatisfy(\.valid) else{throw Invalid.material}
        var map=[V8CellID:Row](),source=[V8CellID:ParentCell]()
        for r in p.cells{
            let id=V8CellID(x:r.x,z:r.z)
            guard (-4...4).contains(r.x),(-4...4).contains(r.z),source[id]==nil else{throw Invalid.manifest}
            source[id]=r
        }
        var triangles=0,vertices=0,pages=0,oldBytes=0,newBytes=0
        for r in i.cells{
            let id=V8CellID(x:r.x,z:r.z)
            guard map[id]==nil,let old=source[id] else{throw Invalid.manifest}
            if r.status=="review"{
                guard old.status=="review",r.pages==nil,r.triangles==nil else{throw Invalid.manifest}
                map[id]=r;continue
            }
            guard r.status=="indexed-candidate",old.status=="classified-candidate",
                  let n=r.triangles,(1...262144).contains(n),n==old.triangles,
                  let c=old.contactTriangles,(1...131072).contains(c),c<=n,
                  let digest=r.sourceGeometrySHA256,Self.validHash(digest),digest==old.geometrySHA256,
                  let list=r.pages,let prev=old.pages,!list.isEmpty,list.count<=17,list.count==prev.count else{throw Invalid.manifest}
            var cursor=0
            for (j,page) in list.enumerated(){
                let a=prev[j],k=page.triangles
                guard page.page==j,a.page==j,page.file=="\(r.x)_\(r.z)_p\(j).idx",
                      page.firstTriangle==cursor,a.firstTriangle==cursor,(1...16000).contains(k),a.triangles==k,
                      (1...k*3).contains(page.vertices),page.vertices<=48000,
                      page.bytes==32+page.vertices*28+k*8,
                      [page.sha256,page.sourceGeometrySHA256,page.sourceAttributeSHA256,page.sourceMaterialSHA256].allSatisfy(Self.validHash),
                      page.sourceGeometrySHA256==a.geometrySHA256,page.sourceAttributeSHA256==a.attributeSHA256,
                      page.sourceMaterialSHA256==a.materialSHA256 else{throw Invalid.manifest}
                cursor+=k;vertices+=page.vertices;pages+=1;oldBytes+=k*86;newBytes+=page.bytes
            }
            guard cursor==n else{throw Invalid.manifest}
            triangles+=n;map[id]=r
        }
        guard triangles==i.triangles,vertices==i.vertices,pages==i.pages,oldBytes==i.originalRenderBytes,
              newBytes==i.indexedRenderBytes,map.values.filter({$0.status=="indexed-candidate"}).count==p.admittedCells else{throw Invalid.manifest}
        self.directory=directory;rows=map;parents=source;self.verify=check;materialTable=table
        #if canImport(CryptoKit)
        incrementalWorldHash = verify == nil
        #else
        incrementalWorldHash = false
        #endif
        triangleCount=triangles;cellCount=p.admittedCells
    }
    func load(_ id:V8CellID)throws->V15IndexedRoadCell?{try decode(id,includeContact:true)}
    /// For an independently owned native contact layer. Counts and hashes
    /// are still checked; contact bytes are intentionally not materialized.
    func loadRenderOnly(_ id:V8CellID)throws->V15IndexedRoadCell?{try decode(id,includeContact:false)}
    /// Each verified page is handed to a staging owner and immediately
    /// discarded by the decoder. Publication is forbidden until the
    /// final geometry and independently expected contact hash both pass.
    func visitValidatedPages(_ id:V8CellID,expectedContactSHA256:String,
                             _ visit:(V15IndexedRoadPage)throws->Void)throws->V15IndexedRoadStreamReceipt?{
        guard Self.validHash(expectedContactSHA256) else{throw Invalid.digest}
        var count=0,vertices=0,bytes=0
        let result=try withoutActuallyEscaping(visit){callback in
            try decode(id,includeContact:false,contactDigest:expectedContactSHA256,visitor:{page in
                try callback(page)
                count+=1;vertices+=page.vertices;bytes+=page.bytes
            })
        }
        guard let result else{return nil}
        guard result.pages.isEmpty,result.contact.isEmpty,count>0 else{throw Invalid.extent}
        return .init(id:id,triangles:result.triangles,contactTriangles:result.contactTriangles,
                     vertices:vertices,pageCount:count,renderBytes:bytes,revision:result.revision)
    }
    private func decode(_ id:V8CellID,includeContact:Bool,contactDigest:String?=nil,
                        visitor:((V15IndexedRoadPage)throws->Void)?=nil)throws->V15IndexedRoadCell?{
        guard let row=rows[id],let old=parents[id] else{throw Invalid.manifest}
        if row.status=="review"{return nil}
        guard let entries=row.pages,let total=row.triangles,let digest=row.sourceGeometrySHA256,let contactCount=old.contactTriangles else{throw Invalid.manifest}
        var pages=[V15IndexedRoadPage](),contact=Data(capacity:includeContact ? contactCount*36:0),world=Data(capacity:incrementalWorldHash ? 0:total*36)
        var contactSeen=0,worldBytes=0,hashedContactBytes=0
        // The injectable Linux verification path retains one aggregate
        // byte buffer. The production CryptoKit path retains only a page.
        var fallbackContact=Data()
        #if canImport(CryptoKit)
        var worldHash=SHA256(),contactHash=SHA256()
        #endif
        let ox=Float(id.x)*64,oz=Float(id.z)*64
        for e in entries{
            var worldPage=Data(capacity:e.triangles*36)
            var contactPage=Data(capacity:contactDigest==nil ? 0:e.triangles*36)
            let raw=try Self.read(directory.appendingPathComponent(e.file),2*1024*1024)
            guard raw.count==e.bytes,verify(raw,e.sha256),raw.prefix(8)==Data("NYCIDX01".utf8),
                  Int32(bitPattern:Self.word(raw,8))==id.x,Int32(bitPattern:Self.word(raw,12))==id.z,
                  Int(Self.word(raw,16))==e.page,Int(Self.word(raw,20))==e.triangles,
                  Int(Self.word(raw,24))==e.vertices,Self.word(raw,28)==0 else{throw Invalid.digest}
            var p=Data(capacity:e.vertices*16),a=Data(capacity:e.vertices*12)
            var unique=Set<V15RoadVertexKey>()
            unique.reserveCapacity(e.vertices)
            for i in 0..<e.vertices{
                let at=32+i*28
                let key=V15RoadVertexKey(a:Self.word(raw,at),b:Self.word(raw,at+4),
                    c:Self.word(raw,at+8),d:Self.word(raw,at+12),e:Self.word(raw,at+16),
                    f:Self.word(raw,at+20),g:Self.word(raw,at+24))
                guard unique.insert(key).inserted else{throw Invalid.vertex}
                let x=Float(bitPattern:Self.word(raw,at)),y=Float(bitPattern:Self.word(raw,at+4)),
                    z=Float(bitPattern:Self.word(raw,at+8)),rgb=Float(bitPattern:Self.word(raw,at+12))
                let normal=Self.word(raw,at+16),u=Float(bitPattern:Self.word(raw,at+20)),v=Float(bitPattern:Self.word(raw,at+24))
                guard (0...64).contains(x),(0...64).contains(z),y.isFinite,abs(y)<=10000,
                      rgb.isFinite,(0...16777215).contains(rgb),rgb.rounded()==rgb,
                      normal&0x40000000 != 0,u.isFinite,v.isFinite,abs(u)<=1000000,abs(v)<=1000000,
                      normal&0x80000000 != 0 || (u==0 && v==0) else{throw Invalid.vertex}
                p.append(raw[at..<at+16]);a.append(raw[at+16..<at+28])
            }
            let start=32+e.vertices*28,end=start+e.triangles*6
            let indices=raw.subdata(in:start..<end),materials=raw.subdata(in:end..<raw.count)
            var used=[Bool](repeating:false,count:e.vertices)
            let allowed:Set<String>=["road-surface","sidewalk","curb","park-paving","park-lawn"]
            for t in 0..<e.triangles{
                let m=Int(Self.short(materials,t*2))
                guard materialTable.indices.contains(m),allowed.contains(materialTable[m].family) else{throw Invalid.material}
                let rgb=Float(materialTable[m].legacyRGB)
                var v=[SIMD3<Float>]();v.reserveCapacity(3)
                for j in 0..<3{
                    let k=Int(Self.short(indices,(t*3+j)*2))
                    guard used.indices.contains(k) else{throw Invalid.index}
                    used[k]=true
                    let at=k*16
                    guard Float(bitPattern:Self.word(p,at+12))==rgb else{throw Invalid.material}
                    let q=SIMD3(Float(bitPattern:Self.word(p,at))+ox,Float(bitPattern:Self.word(p,at+4)),Float(bitPattern:Self.word(p,at+8))+oz)
                    v.append(q)
                }
                let u=v[1]-v[0],w=v[2]-v[0]
                let det=Double(u.x)*Double(w.z)-Double(u.z)*Double(w.x)
                guard det < -1e-9 else{throw Invalid.geometry}
                let solid=materialTable[m].family != "curb"
                if solid{contactSeen+=1}
                for q in v{
                    for component in [q.x,q.y,q.z]{
                        Self.appendWord(&worldPage,component.bitPattern)
                        if solid && includeContact{Self.appendWord(&contact,component.bitPattern)}
                        if solid && contactDigest != nil{Self.appendWord(&contactPage,component.bitPattern)}
                    }
                }
            }
            guard used.allSatisfy({$0}) else{throw Invalid.index}
            let page=V15IndexedRoadPage(positions:p,attributes:a,indices:indices,materials:materials,vertices:e.vertices,triangles:e.triangles)
            let expanded=page.expand()
            guard verify(expanded.positions,e.sourceGeometrySHA256),verify(expanded.attributes,e.sourceAttributeSHA256),
                  verify(materials,e.sourceMaterialSHA256) else{throw Invalid.digest}
            worldBytes+=worldPage.count
            #if canImport(CryptoKit)
            if incrementalWorldHash{worldHash.update(data:worldPage)}else{world.append(worldPage)}
            #else
            world.append(worldPage)
            #endif
            if contactDigest != nil{
                hashedContactBytes+=contactPage.count
                #if canImport(CryptoKit)
                if incrementalWorldHash{contactHash.update(data:contactPage)}
                else{fallbackContact.append(contactPage)}
                #else
                fallbackContact.append(contactPage)
                #endif
            }
            if let visitor{try visitor(page)}else{pages.append(page)}
        }
        guard worldBytes==total*36 else{throw Invalid.geometry}
        #if canImport(CryptoKit)
        if incrementalWorldHash{
            guard worldHash.finalize().map({String(format:"%02x",$0)}).joined()==digest else{throw Invalid.geometry}
        }else{
            guard verify(world,digest) else{throw Invalid.geometry}
        }
        #else
        guard verify(world,digest) else{throw Invalid.geometry}
        #endif
        guard contactSeen==contactCount,contact.count==(includeContact ? contactCount*36:0) else{throw Invalid.contact}
        if let contactDigest{
            guard hashedContactBytes==contactCount*36 else{throw Invalid.contact}
            #if canImport(CryptoKit)
            if incrementalWorldHash{
                guard contactHash.finalize().map({String(format:"%02x",$0)}).joined()==contactDigest else{throw Invalid.contact}
            }else{
                guard verify(fallbackContact,contactDigest) else{throw Invalid.contact}
            }
            #else
            guard verify(fallbackContact,contactDigest) else{throw Invalid.contact}
            #endif
        }
        return .init(id:id,pages:pages,contact:contact,triangles:total,contactTriangles:contactCount,revision:"v15-indexed:"+digest)
    }
}
