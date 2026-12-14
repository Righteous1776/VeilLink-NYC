import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// Standalone native obstacle sidecar. The original foundation file hash
/// is independently reconstructed from the compact flat visual layer,
/// original header and extracted native records. No raw visual file is
/// required, and no new collider geometry is inferred.
final class V15CompactNativeObstaclePack{
    enum Invalid:Error,Equatable{case digest,manifest,identity,extent,geometry}
    private struct Parent:Decodable{
        let schema,status,sourceAuthoritySHA256:String
        let sourceWorldRevision:String?
        let cells:[ParentCell]
    }
    private struct ParentCell:Decodable{
        let x,z:Int32
        let status,terrainSHA256,foundationSHA256:String
        let foundationTriangles,foundationBytes,groundBoxes,airBoxes,buildingTriangles,padTriangles:Int
        let groupIDs:[Int]
        var id:V8CellID{.init(x:x,z:z)}
    }
    private struct Manifest:Decodable{
        let schema,status,sourceCompleteSHA256,sourceAuthoritySHA256:String
        let sourceWorldRevision:String?
        let cells:[Entry]
        let totals:[String:Int]
    }
    private struct Entry:Decodable{
        let x,z:Int32
        let status,terrainSHA256,sourceFoundationSHA256,file,sha256,obstaclePayloadSHA256:String
        let bytes,groundBoxes,airBoxes,buildingTriangles,padTriangles:Int
        var id:V8CellID{.init(x:x,z:z)}
    }
    struct Cell{
        let id:V8CellID
        let terrainRevision:String
        let ground:[V15UrbanBox]
        let air:[V15UrbanAirBox]
        let groups:[Int]
        let buildingTriangles,padTriangles:Int
        let originalPayload:Data
    }
    private struct Cursor{
        let data:Data
        var offset:Int
        mutating func word()throws->UInt32{
            guard offset>=0,offset<=data.count-4 else{throw Invalid.extent}
            let i=offset
            offset+=4
            return UInt32(data[i]) | UInt32(data[i+1])<<8 | UInt32(data[i+2])<<16 | UInt32(data[i+3])<<24
        }
        mutating func scalar()throws->Float{
            let f=Float(bitPattern:try word())
            guard f.isFinite else{throw Invalid.geometry}
            return f
        }
        mutating func box()throws->V15UrbanBox{
            let b=V15UrbanBox(id:try word(),x:try scalar(),z:try scalar(),
                halfX:try scalar(),halfZ:try scalar(),yaw:try scalar())
            guard b.valid else{throw Invalid.geometry}
            return b
        }
    }
    private let root:URL
    private let rows:[V8CellID:Entry]
    private let parents:[V8CellID:ParentCell]
    private let verify:(Data,String)->Bool
    private let resourceRead:(URL,Int)throws->Data
    let revision:String
    let ids:[V8CellID]
    let groundMemberships,airMemberships:Int
    private var groundHistory=[UInt32:V15UrbanBox]()
    private var airHistory=[UInt32:V15UrbanAirBox]()
    private static func validHash(_ s:String)->Bool{
        s.utf8.count==64 && s.utf8.allSatisfy{(48...57).contains($0)||(97...102).contains($0)}
    }
    private static func hash(_ d:Data,_ expected:String)->Bool{
        #if canImport(CryptoKit)
        return SHA256.hash(data:d).map{String(format:"%02x",$0)}.joined()==expected
        #else
        return false
        #endif
    }
    private static func read(_ url:URL,max:Int)throws->Data{
        guard let n=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize,n>0,n<=max else{throw Invalid.extent}
        let data=try Data(contentsOf:url)
        guard data.count==n else{throw Invalid.extent}
        return data
    }
    private static func append(_ value:UInt32,to data:inout Data){
        var word=value.littleEndian
        withUnsafeBytes(of:&word){data.append(contentsOf:$0)}
    }
    init(root:URL,completeManifest:URL,expectedRevision:String,verify:((Data,String)->Bool)?=nil,resourceRead:((URL,Int)throws->Data)?=nil,
         expandedWorld:String?=nil,expandedParent:String?=nil)throws{
        let check=verify ?? Self.hash
        let read:(URL,Int)throws->Data=resourceRead ?? {url,limit in try Self.read(url,max:limit)}
        let expanded=expandedWorld != nil
        let parentRevision=expandedParent ?? V15ContactStoragePack.completeRevision
        guard expanded==(expandedParent != nil),expandedWorld.map(Self.validHash) != false,
              Self.validHash(parentRevision),Self.validHash(expectedRevision) else{throw Invalid.digest}
        let complete=try read(completeManifest,8*1024*1024)
        let data=try read(root.appendingPathComponent("obstacles.json"),8*1024*1024)
        guard check(complete,parentRevision),check(data,expectedRevision) else{throw Invalid.digest}
        let p=try JSONDecoder().decode(Parent.self,from:complete)
        let m=try JSONDecoder().decode(Manifest.self,from:data)
        guard p.schema==(expanded ? "nyc-v15-expanded-runtime-view.v1":"nyc-v15-complete-urban.v1"),
              p.status==(expanded ? "candidate-not-active":"diagnostic-only"),p.cells.count==(expanded ? 110:81),
              m.schema==(expanded ? "nyc-v15-expanded-obstacle-view.v1":"nyc-v15-native-obstacles.v1"),
              m.status=="candidate-not-active",m.cells.count==p.cells.count,
              p.sourceWorldRevision==expandedWorld,m.sourceWorldRevision==expandedWorld,
              m.sourceCompleteSHA256==parentRevision,
              m.sourceAuthoritySHA256==p.sourceAuthoritySHA256 else{throw Invalid.manifest}
        var parents=[V8CellID:ParentCell]()
        for row in p.cells{
            guard (expanded ? (-5...5):(-4...4)).contains(row.x),
                  (expanded ? (-5...4):(-4...4)).contains(row.z),row.status=="admitted",
                  parents.updateValue(row,forKey:row.id)==nil else{throw Invalid.identity}
        }
        var rows=[V8CellID:Entry](),bytes=0,ground=0,air=0
        for r in m.cells{
            guard let old=parents[r.id],rows[r.id]==nil,r.status=="admitted",
                  r.terrainSHA256==old.terrainSHA256,r.sourceFoundationSHA256==old.foundationSHA256,
                  [r.terrainSHA256,r.sourceFoundationSHA256,r.sha256,r.obstaclePayloadSHA256].allSatisfy(Self.validHash),
                  (0...8000).contains(r.groundBoxes),(r.groundBoxes...8000).contains(r.airBoxes),
                  r.groundBoxes==old.groundBoxes,r.airBoxes==old.airBoxes,
                  (0...131072).contains(old.foundationTriangles),
                  (0...old.foundationTriangles).contains(r.buildingTriangles),
                  r.padTriangles==old.foundationTriangles-r.buildingTriangles,
                  r.buildingTriangles==old.buildingTriangles,r.padTriangles==old.padTriangles,
                  r.bytes==32+r.groundBoxes*24+r.airBoxes*32,
                  old.foundationBytes==36+old.foundationTriangles*48+r.groundBoxes*24+r.airBoxes*32,
                  r.file=="\(r.x)_\(r.z).obs",old.groupIDs.count<=10000,
                  Set(old.groupIDs).count==old.groupIDs.count,
                  old.groupIDs.allSatisfy({(0..<1_000_000).contains($0)}) else{throw Invalid.identity}
            rows[r.id]=r;bytes+=r.bytes;ground+=r.groundBoxes;air+=r.airBoxes
        }
        guard m.totals["cells"]==p.cells.count,m.totals["bytes"]==bytes,
              m.totals["groundBoxes"]==ground,m.totals["airBoxes"]==air else{throw Invalid.manifest}
        self.root=root;self.rows=rows;self.parents=parents;self.verify=check;self.resourceRead=read
        revision=expectedRevision;ids=rows.keys.sorted{$0.x==$1.x ? $0.z<$1.z:$0.x<$1.x}
        groundMemberships=ground;airMemberships=air
    }
    func load(_ id:V8CellID,foundation:V15FlatLayer)throws->Cell{
        guard let row=rows[id],let old=parents[id],foundation.id==id,foundation.kind == .foundation,
              foundation.triangles==old.foundationTriangles else{throw Invalid.identity}
        let raw=try resourceRead(root.appendingPathComponent(row.file),32+8000*56)
        guard raw.count==row.bytes,verify(raw,row.sha256) else{throw Invalid.digest}
        guard raw.prefix(8)==Data("NYCOBS01".utf8) else{throw Invalid.identity}
        var cursor=Cursor(data:raw,offset:8)
        guard Int32(bitPattern:try cursor.word())==id.x,Int32(bitPattern:try cursor.word())==id.z else{throw Invalid.identity}
        let g=Int(try cursor.word()),a=Int(try cursor.word())
        let b=Int(try cursor.word()),p=Int(try cursor.word())
        guard g==row.groundBoxes,a==row.airBoxes,b==row.buildingTriangles,p==row.padTriangles else{throw Invalid.identity}
        let payload=raw.subdata(in:32..<raw.count)
        guard verify(payload,row.obstaclePayloadSHA256) else{throw Invalid.digest}
        // Independent source hash reconstruction. The flat reader's
        // expanded triangle stream is bitwise identical to source.
        var reconstructed=Data("NYCFND01".utf8)
        for word in [UInt32(bitPattern:id.x),UInt32(bitPattern:id.z),UInt32(old.foundationTriangles),
                     UInt32(g),UInt32(a),UInt32(b),UInt32(p)]{
            Self.append(word,to:&reconstructed)
        }
        reconstructed.append(foundation.expand())
        reconstructed.append(payload)
        guard reconstructed.count==old.foundationBytes,verify(reconstructed,old.foundationSHA256) else{throw Invalid.digest}
        var ground=[V15UrbanBox](),air=[V15UrbanAirBox]()
        for _ in 0..<g{
            let box=try cursor.box()
            guard box.intersects(id),ground.last.map({$0.id<box.id}) != false,
                  groundHistory[box.id].map({$0==box}) != false else{throw Invalid.geometry}
            ground.append(box)
        }
        for _ in 0..<a{
            let box=try cursor.box()
            let cell=V15UrbanAirBox(box:box,minY:try cursor.scalar(),maxY:try cursor.scalar())
            guard cell.valid,box.intersects(id),air.last.map({$0.box.id<box.id}) != false,
                  airHistory[box.id].map({$0==cell}) != false else{throw Invalid.geometry}
            air.append(cell)
        }
        let byID=Dictionary(uniqueKeysWithValues:air.map{($0.box.id,$0.box)})
        guard cursor.offset==raw.count,ground.allSatisfy({byID[$0.id]==$0}) else{throw Invalid.geometry}
        for x in ground{groundHistory[x.id]=x}
        for x in air{airHistory[x.box.id]=x}
        return .init(id:id,terrainRevision:row.terrainSHA256,ground:ground,air:air,
            groups:old.groupIDs,buildingTriangles:b,padTriangles:p,originalPayload:payload)
    }
}
