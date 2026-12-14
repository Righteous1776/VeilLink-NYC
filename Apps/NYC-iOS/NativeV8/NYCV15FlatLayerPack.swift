import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// Exact representation of a flat float4 vertex stream. The same original
/// ground shader may consume raw vertices or indexed vertices; no shader
/// reconstruction, position quantization, color conversion or reordering.
struct V15FlatLayer {
    enum Mode:UInt32 {case raw=0,index16=2,index32=4}
    enum Kind:UInt32 {case context=1,foundation=2}
    let id:V8CellID
    let kind:Kind
    let mode:Mode
    let triangles,vertexCount:Int
    let vertices,indices:Data
    var renderBytes:Int{vertices.count+indices.count}

    fileprivate func word(_ data:Data,_ i:Int)->UInt32{
        UInt32(data[i]) | (UInt32(data[i+1])<<8) | (UInt32(data[i+2])<<16) | (UInt32(data[i+3])<<24)
    }
    fileprivate func index(_ corner:Int)->Int{
        switch mode{
        case .raw:return corner
        case .index16:
            let i=corner*2
            return Int(UInt16(indices[i]) | (UInt16(indices[i+1])<<8))
        case .index32:return Int(word(indices,corner*4))
        }
    }
    /// Diagnostic roundtrip only. Production upload uses compact buffers.
    func expand()->Data{
        if mode == .raw{return vertices}
        var result=Data(capacity:triangles*48)
        for i in 0..<(triangles*3){
            let start=index(i)*16
            result.append(vertices[start..<start+16])
        }
        return result
    }
    fileprivate func visitExpanded(_ body:(Data)->Void){
        if mode == .raw{body(vertices);return}
        var page=Data(capacity:65536)
        for i in 0..<(triangles*3){
            let start=index(i)*16
            page.append(vertices[start..<start+16])
            if page.count==65536{
                body(page);page.removeAll(keepingCapacity:true)
            }
        }
        if !page.isEmpty{body(page)}
    }
}

final class V15FlatLayerPack{
    enum Invalid:Error,Equatable{case manifest,digest,identity,extent,geometry,index,revision}
    private struct Parent:Decodable{
        let schema,status,sourceAuthoritySHA256:String
        let sourceWorldRevision:String?
        let cells:[ParentRow]
    }
    private struct ParentRow:Decodable{
        let x,z:Int32
        let status:String
        let terrainSHA256:String
        let contextSHA256,foundationSHA256:String
        let contextTriangles,foundationTriangles:Int
        var id:V8CellID{.init(x:x,z:z)}
    }
    private struct Manifest:Decodable{
        let schema,status,sourceCompleteSHA256,sourceAuthoritySHA256:String
        let sourceWorldRevision:String?
        let cells:[Row]
        let totals:[String:Int]
    }
    private struct Row:Decodable{
        let x,z:Int32
        let terrainSHA256,status:String
        let context,foundation:LayerRow
        var id:V8CellID{.init(x:x,z:z)}
    }
    private struct LayerRow:Decodable{
        let file:String
        let kind,mode:UInt32
        let triangles,vertices,bytes,vertexBytes,indexBytes,renderBytes,sourceVisualBytes:Int
        let sha256,sourcePayloadSHA256,sourceVisualSHA256:String
    }
    private struct VertexKey:Hashable{
        let x,y,z,c:UInt32
    }
    private struct Cursor{
        let data:Data
        var offset=0
        mutating func readWord()throws->UInt32{
            guard offset<=data.count-4 else{throw Invalid.extent}
            let i=offset
            offset+=4
            return UInt32(data[i]) | (UInt32(data[i+1])<<8) | (UInt32(data[i+2])<<16) | (UInt32(data[i+3])<<24)
        }
        mutating func span(_ n:Int)throws->Data{
            guard n>=0,n<=data.count-offset else{throw Invalid.extent}
            let start=offset;offset+=n
            return data.subdata(in:start..<offset)
        }
    }
    static let sourceRevision="bb35e394a71106fbab149810c341e348379b21506b9f53230c355f8c8f5e763d"
    let revision:String
    let ids:[V8CellID]
    let originalBytes,renderBytes:Int
    private let root:URL
    private let rows:[V8CellID:Row]
    private let verify:(Data,String)->Bool
    private let incrementalHash:Bool
    private let resourceRead:(URL,Int)throws->Data

    private static func validHash(_ s:String)->Bool{
        s.utf8.count==64 && s.utf8.allSatisfy{(48...57).contains($0)||(97...102).contains($0)}
    }
    private static func hash(_ data:Data,_ expected:String)->Bool{
        #if canImport(CryptoKit)
        return SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()==expected
        #else
        return false
        #endif
    }
    private static func read(_ url:URL,_ maximum:Int)throws->Data{
        guard let size=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize,
              size>0,size<=maximum else{throw Invalid.extent}
        let data=try Data(contentsOf:url)
        guard data.count==size else{throw Invalid.extent}
        return data
    }
    private static func validID(_ id:V8CellID,expanded:Bool)->Bool{
        (expanded ? (-5...5):(-4...4)).contains(id.x) && (expanded ? (-5...4):(-4...4)).contains(id.z)
    }
    private static func validate(_ r:LayerRow,id:V8CellID,kind:V15FlatLayer.Kind,
                                 parentHash:String,parentTriangles:Int)throws{
        guard let mode=V15FlatLayer.Mode(rawValue:r.mode),
              r.kind==kind.rawValue,r.file=="\(id.x)_\(id.z)_"+(kind == .context ? "context":"foundation")+".flt",
              r.triangles==parentTriangles,(0...131072).contains(r.triangles),
              (0...r.triangles*3).contains(r.vertices),
              r.sourcePayloadSHA256==parentHash,
              [r.sha256,r.sourcePayloadSHA256,r.sourceVisualSHA256].allSatisfy(validHash),
              r.sourceVisualBytes==r.triangles*48,
              r.vertexBytes==r.vertices*16,r.indexBytes==r.triangles*3*Int(r.mode),
              r.renderBytes==r.vertexBytes+r.indexBytes,r.bytes==32+r.renderBytes else{throw Invalid.manifest}
        if mode == .raw{
            guard r.vertices==r.triangles*3,r.renderBytes==r.sourceVisualBytes else{throw Invalid.manifest}
        }else{
            guard r.triangles>0,r.vertices>0,(mode == .index16)==(r.vertices<=65536),
                  r.renderBytes<r.sourceVisualBytes else{throw Invalid.manifest}
        }
    }
    init(root:URL,completeManifest:URL,expectedRevision:String,verify:((Data,String)->Bool)?=nil,resourceRead:((URL,Int)throws->Data)?=nil,
         expandedWorld:String?=nil,expandedParent:String?=nil)throws{
        let check=verify ?? Self.hash
        let read:(URL,Int)throws->Data=resourceRead ?? {url,limit in try Self.read(url,limit)}
        let expanded=expandedWorld != nil
        let parentRevision=expandedParent ?? Self.sourceRevision
        guard expanded==(expandedParent != nil),expandedWorld.map(Self.validHash) != false,
              Self.validHash(parentRevision),Self.validHash(expectedRevision) else{throw Invalid.revision}
        let parentBytes=try read(completeManifest,8*1024*1024)
        let manifestBytes=try read(root.appendingPathComponent("flat-layers.json"),8*1024*1024)
        guard check(parentBytes,parentRevision),check(manifestBytes,expectedRevision) else{throw Invalid.digest}
        let decoder=JSONDecoder()
        let parent=try decoder.decode(Parent.self,from:parentBytes)
        let m=try decoder.decode(Manifest.self,from:manifestBytes)
        guard parent.schema==(expanded ? "nyc-v15-expanded-runtime-view.v1":"nyc-v15-complete-urban.v1"),
              parent.status==(expanded ? "candidate-not-active":"diagnostic-only"),
              m.schema==(expanded ? "nyc-v15-expanded-flat-view.v1":"nyc-v15-flat-layers.v1"),m.status=="candidate-not-active",
              parent.sourceWorldRevision==expandedWorld,m.sourceWorldRevision==expandedWorld,
              m.sourceCompleteSHA256==parentRevision,m.sourceAuthoritySHA256==parent.sourceAuthoritySHA256,
              parent.cells.count==(expanded ? 110:81),m.cells.count==parent.cells.count else{throw Invalid.manifest}
        var p=[V8CellID:ParentRow]()
        for r in parent.cells{
            guard Self.validID(r.id,expanded:expanded),r.status=="admitted",p.updateValue(r,forKey:r.id)==nil else{throw Invalid.identity}
        }
        var result=[V8CellID:Row](),original=0,render=0,encoded=0,context=0,foundation=0
        for r in m.cells{
            guard let old=p[r.id],r.terrainSHA256==old.terrainSHA256,r.status=="admitted",
                  result[r.id]==nil else{throw Invalid.identity}
            try Self.validate(r.context,id:r.id,kind:.context,parentHash:old.contextSHA256,parentTriangles:old.contextTriangles)
            try Self.validate(r.foundation,id:r.id,kind:.foundation,parentHash:old.foundationSHA256,parentTriangles:old.foundationTriangles)
            original+=r.context.sourceVisualBytes+r.foundation.sourceVisualBytes
            render+=r.context.renderBytes+r.foundation.renderBytes
            encoded+=r.context.bytes+r.foundation.bytes
            context+=r.context.triangles;foundation+=r.foundation.triangles
            result[r.id]=r
        }
        guard m.totals["layers"]==parent.cells.count*2,m.totals["contextTriangles"]==context,
              m.totals["foundationTriangles"]==foundation,m.totals["sourceVisualBytes"]==original,
              m.totals["renderBytes"]==render,m.totals["encodedBytes"]==encoded,render<original else{throw Invalid.manifest}
        self.root=root;self.rows=result;self.verify=check;self.resourceRead=read
        incrementalHash=verify==nil;revision=expectedRevision
        ids=result.keys.sorted{$0.x==$1.x ? $0.z<$1.z:$0.x<$1.x}
        originalBytes=original;renderBytes=render
    }
    private func checkExpanded(_ layer:V15FlatLayer,_ expected:String)->Bool{
        #if canImport(CryptoKit)
        if incrementalHash{
            var hash=SHA256()
            layer.visitExpanded{hash.update(data:$0)}
            return hash.finalize().map{String(format:"%02x",$0)}.joined()==expected
        }
        #endif
        return verify(layer.expand(),expected)
    }
    private static func geometry(_ layer:V15FlatLayer)throws{
        var keys=Set<VertexKey>()
        if layer.mode != .raw{keys.reserveCapacity(layer.vertexCount)}
        for i in 0..<layer.vertexCount{
            let at=i*16
            let k=VertexKey(x:layer.word(layer.vertices,at),y:layer.word(layer.vertices,at+4),
                            z:layer.word(layer.vertices,at+8),c:layer.word(layer.vertices,at+12))
            let x=Float(bitPattern:k.x),y=Float(bitPattern:k.y),z=Float(bitPattern:k.z),c=Float(bitPattern:k.c)
            guard x.isFinite,y.isFinite,z.isFinite,c.isFinite,(0...64).contains(x),(0...64).contains(z),
                  abs(y)<=10000,(0...16777215).contains(c),c.rounded()==c else{throw Invalid.geometry}
            if layer.mode != .raw && !keys.insert(k).inserted{throw Invalid.index}
        }
        var used=[Bool](repeating:false,count:layer.mode == .raw ? 0:layer.vertexCount)
        var next=0
        for t in 0..<layer.triangles{
            var points=[SIMD3<Double>]()
            var color:UInt32?
            for i in 0..<3{
                let k=layer.index(t*3+i)
                guard k>=0,k<layer.vertexCount else{throw Invalid.index}
                if layer.mode != .raw && !used[k]{
                    guard k==next else{throw Invalid.index}
                    used[k]=true;next+=1
                }
                let at=k*16
                let x=Float(bitPattern:layer.word(layer.vertices,at))
                let y=Float(bitPattern:layer.word(layer.vertices,at+4))
                let z=Float(bitPattern:layer.word(layer.vertices,at+8))
                let c=layer.word(layer.vertices,at+12)
                guard color==nil || color==c else{throw Invalid.geometry}
                color=c;points.append(.init(Double(x),Double(y),Double(z)))
            }
            let a=points[1]-points[0],b=points[2]-points[0]
            let nx=a.y*b.z-a.z*b.y,ny=a.z*b.x-a.x*b.z,nz=a.x*b.y-a.y*b.x
            guard nx*nx+ny*ny+nz*nz>4e-20,
                  layer.kind != .context || ny>0 else{throw Invalid.geometry}
        }
        guard layer.mode == .raw || next==layer.vertexCount else{throw Invalid.index}
    }
    func load(_ id:V8CellID,_ kind:V15FlatLayer.Kind)throws->V15FlatLayer{
        guard let r=rows[id] else{throw Invalid.identity}
        let entry=kind == .context ? r.context:r.foundation
        let raw=try resourceRead(root.appendingPathComponent(entry.file),32+131072*48)
        guard raw.count==entry.bytes,verify(raw,entry.sha256) else{throw Invalid.digest}
        guard raw.prefix(8)==Data("NYCFLAT1".utf8) else{throw Invalid.identity}
        var c=Cursor(data:raw,offset:8)
        guard Int32(bitPattern:try c.readWord())==id.x,Int32(bitPattern:try c.readWord())==id.z,
              try c.readWord()==kind.rawValue,let mode=V15FlatLayer.Mode(rawValue:try c.readWord()),
              mode.rawValue==entry.mode,Int(try c.readWord())==entry.triangles,
              Int(try c.readWord())==entry.vertices else{throw Invalid.identity}
        let vertices=try c.span(entry.vertexBytes),indices=try c.span(entry.indexBytes)
        guard c.offset==raw.count else{throw Invalid.extent}
        let layer=V15FlatLayer(id:id,kind:kind,mode:mode,triangles:entry.triangles,
            vertexCount:entry.vertices,vertices:vertices,indices:indices)
        try Self.geometry(layer)
        guard checkExpanded(layer,entry.sourceVisualSHA256) else{throw Invalid.digest}
        return layer
    }
}
