import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// Explicit source-derived obstacle; ground and air share the same footprint.
struct V15UrbanBox:Equatable{
    let id:UInt32
    let x,z,halfX,halfZ,yaw:Float
    var valid:Bool{
        id<1_000_000 && [x,z,halfX,halfZ,yaw].allSatisfy{$0.isFinite} &&
        abs(x)<=10000 && abs(z)<=10000 && halfX>0 && halfX<=5000 &&
        halfZ>0 && halfZ<=5000 && abs(yaw)<=7
    }
    func intersects(_ cell:V8CellID)->Bool{
        let c=abs(cos(yaw)),s=abs(sin(yaw))
        let ex=c*halfX+s*halfZ,ez=s*halfX+c*halfZ
        let ox=Float(cell.x)*64,oz=Float(cell.z)*64
        return x+ex>=ox-0.001 && x-ex<=ox+64.001 &&
               z+ez>=oz-0.001 && z-ez<=oz+64.001
    }
    func distance(x X:Double,z Z:Double)->Double{
        let dx=X-Double(x),dz=Z-Double(z),c=cos(Double(yaw)),s=sin(Double(yaw))
        let u=max(0,abs(c*dx-s*dz)-Double(halfX))
        let v=max(0,abs(s*dx+c*dz)-Double(halfZ))
        return hypot(u,v)
    }
}
struct V15UrbanAirBox:Equatable{
    let box:V15UrbanBox
    let minY,maxY:Float
    var valid:Bool{box.valid && minY.isFinite && maxY.isFinite && abs(minY)<=10000 && abs(maxY)<=10000 && minY<maxY}
}
struct V15UrbanPilotCell{
    let id:V8CellID
    let visual:[SIMD4<Float>]
    let contact:[SIMD3<Float>]
    let boxes:[V15UrbanBox]
    let air:[V15UrbanAirBox]
    let groupIDs:[Int]
    let buildingTriangles,padTriangles:Int
    let spawn:SIMD2<Double>?
    var visualTriangles:Int{visual.count/3}
    var chargedBytes:Int{
        visual.count*32 + contact.count*16 + contact.count/3*52 +
        boxes.count*64 + air.count*80
    }
}
/// Bundle-only worker reader. This format belongs to an isolated diagnostic
/// world, never a replacement for the production city or a save-game domain.
final class V15UrbanPilotPack{
    enum Invalid:Error{
        case index,digest,extent,geometry,reference,obstacle,spawn,budget
    }
    private struct Row:Decodable{
        let x,z:Int32
        let file,sha256:String
        let bytes,visualTriangles,contactTriangles,groundBoxes,airBoxes,buildingTriangles,padTriangles:Int
        let groupIDs:[Int]
    }
    private struct Index:Decodable{
        let schema,status,sourceGroundManifestSHA256,sourceDomainAuditSHA256,sourceStaticSHA256,sourceMassingSHA256:String
        let districtGroups,districtComponents,regionalUnresolvedGroups:Int
        let spawn:[Double]
        let visualTriangles,contactTriangles,groundBoxMemberships,airBoxMemberships:Int
        let cells:[Row]
    }
    private struct Reader{
        let data:Data
        var cursor=0
        mutating func word()throws->UInt32{
            guard cursor<=data.count-4 else{throw Invalid.extent}
            let i=data.startIndex+cursor
            let v=UInt32(data[i]) | UInt32(data[i+1])<<8 | UInt32(data[i+2])<<16 | UInt32(data[i+3])<<24
            cursor+=4
            return v
        }
        mutating func float()throws->Float{
            let v=Float(bitPattern:try word())
            guard v.isFinite else{throw Invalid.geometry}
            return v
        }
        mutating func box()throws->V15UrbanBox{
            let b=V15UrbanBox(id:try word(),x:try float(),z:try float(),halfX:try float(),halfZ:try float(),yaw:try float())
            guard b.valid else{throw Invalid.obstacle}
            return b
        }
    }
    let districtGroups,districtComponents,regionalUnresolvedGroups:Int
    let triangleCount:Int
    private let directory:URL,rows:[V8CellID:Row]
    private let spawn:SIMD2<Double>
    private let verify:(Data,String)->Bool
    // Serial-worker history is bounded by manifest component count. Even
    // after eviction a repeated ID must decode to the same source transform.
    private var knownGround=[UInt32:V15UrbanBox]()
    private var knownAir=[UInt32:V15UrbanAirBox]()
    private static func checksum(_ data:Data,_ expected:String)->Bool{
        #if canImport(CryptoKit)
        return SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()==expected
        #else
        return false
        #endif
    }
    private static func digestOK(_ s:String)->Bool{
        s.utf8.count==64 && s.utf8.allSatisfy{(48...57).contains($0)||(97...102).contains($0)}
    }
    private static func read(_ url:URL,maximum:Int)throws->Data{
        guard let n=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize,n>0,n<=maximum else{throw Invalid.extent}
        let data=try Data(contentsOf:url)
        guard data.count==n else{throw Invalid.extent}
        return data
    }
    private struct GroundExtent:Decodable{let minCell,maxCell,cells:Int;let minMovement,maxMovement:Double}
    init(root:URL,groundManifest:Data,verify:((Data,String)->Bool)?=nil)throws{
        let extent=try JSONDecoder().decode(GroundExtent.self,from:groundManifest)
        guard let region=V15PilotRegion(minCell:extent.minCell,maxCell:extent.maxCell,minMovement:extent.minMovement,maxMovement:extent.maxMovement),extent.cells==region.cellCount else{throw Invalid.manifest}
        let dir=root.appendingPathComponent("Urban",isDirectory:true)
        let data=try Self.read(dir.appendingPathComponent("urban.json"),maximum:1024*1024)
        let i=try JSONDecoder().decode(Index.self,from:data)
        let check=verify ?? Self.checksum
        guard i.schema=="nyc-v15-urban-pilot.v1",i.status=="diagnostic-only",
              i.sourceStaticSHA256=="9e250ad9df8f09d21c7c22cbdb5fc83332cd85ff83a4140b9b8491c34c2218b6",
              i.sourceMassingSHA256=="bc8ebcdac956814e853dc72677480abd8b871bc71510843c5ca23dab0dc9da65",
              Self.digestOK(i.sourceGroundManifestSHA256),check(groundManifest,i.sourceGroundManifestSHA256),
              Self.digestOK(i.sourceDomainAuditSHA256),(1...10000).contains(i.districtGroups),
              (i.districtGroups...100000).contains(i.districtComponents),
              (0...100000).contains(i.regionalUnresolvedGroups),i.cells.count==region.cellCount,
              i.spawn.count==2,i.spawn.allSatisfy({$0.isFinite && (5...59).contains($0)}) else{throw Invalid.index}
        var map=[V8CellID:Row](),groups=Set<Int>()
        var visual=0,contact=0,ground=0,air=0,buildings=0,pads=0
        for r in i.cells{
            let id=V8CellID(x:r.x,z:r.z)
            guard region.contains(id),map[id]==nil,
                  r.file=="\(r.x)_\(r.z).urb",Self.digestOK(r.sha256),
                  (1...131072).contains(r.visualTriangles),(1...r.visualTriangles).contains(r.contactTriangles),
                  (0...8000).contains(r.groundBoxes),(r.groundBoxes...8000).contains(r.airBoxes),
                  (0...r.visualTriangles).contains(r.buildingTriangles),
                  (0...(r.visualTriangles-r.buildingTriangles)).contains(r.padTriangles),
                  r.groupIDs.count<=i.districtGroups,Set(r.groupIDs).count==r.groupIDs.count,
                  r.groupIDs.allSatisfy({(0..<1_000_000).contains($0)}) else{throw Invalid.index}
            let expected=40+r.visualTriangles*48+r.contactTriangles*4+r.groundBoxes*24+r.airBoxes*32
            guard expected==r.bytes,r.bytes<=16*1024*1024 else{throw Invalid.extent}
            let charged=r.visualTriangles*96+r.contactTriangles*100+r.groundBoxes*64+r.airBoxes*80
            guard charged<=20*1024*1024 else{throw Invalid.budget}
            map[id]=r;groups.formUnion(r.groupIDs)
            visual+=r.visualTriangles;contact+=r.contactTriangles
            ground+=r.groundBoxes;air+=r.airBoxes;buildings+=r.buildingTriangles;pads+=r.padTriangles
        }
        guard groups.count==i.districtGroups,visual==i.visualTriangles,contact==i.contactTriangles,
              ground==i.groundBoxMemberships,air==i.airBoxMemberships,buildings>0,pads>0,
              air>=i.districtComponents else{throw Invalid.index}
        directory=dir;rows=map;spawn=SIMD2(i.spawn[0],i.spawn[1]);self.verify=check
        districtGroups=i.districtGroups;districtComponents=i.districtComponents
        regionalUnresolvedGroups=i.regionalUnresolvedGroups;triangleCount=visual
    }
    func load(_ id:V8CellID)throws->V15UrbanPilotCell{
        guard let row=rows[id] else{throw Invalid.index}
        let data=try Self.read(directory.appendingPathComponent(row.file),maximum:16*1024*1024)
        guard data.count==row.bytes,verify(data,row.sha256),data.prefix(8)==Data("NYCURB01".utf8) else{throw Invalid.digest}
        var reader=Reader(data:data,cursor:8)
        guard Int32(bitPattern:try reader.word())==id.x,Int32(bitPattern:try reader.word())==id.z else{throw Invalid.index}
        let counts=try (0..<6).map{_ in Int(try reader.word())}
        guard counts==[row.visualTriangles,row.contactTriangles,row.groundBoxes,row.airBoxes,row.buildingTriangles,row.padTriangles] else{throw Invalid.index}
        var visual=[SIMD4<Float>]()
        visual.reserveCapacity(row.visualTriangles*3)
        for _ in 0..<row.visualTriangles{
            var rgb:Float?
            for _ in 0..<3{
                let p=SIMD4(try reader.float(),try reader.float(),try reader.float(),try reader.float())
                guard (0...64).contains(p.x),(0...64).contains(p.z),abs(p.y)<=10000,
                      (0...16777215).contains(p.w),p.w.rounded()==p.w,rgb==nil || rgb==p.w else{throw Invalid.geometry}
                rgb=p.w;visual.append(p)
            }
        }
        let ox=Float(id.x)*64,oz=Float(id.z)*64
        var contact=[SIMD3<Float>](),previous:Int = -1
        contact.reserveCapacity(row.contactTriangles*3)
        for _ in 0..<row.contactTriangles{
            let i=Int(try reader.word())
            guard i>previous,i<row.visualTriangles else{throw Invalid.reference}
            previous=i
            let a=visual[i*3],b=visual[i*3+1],c=visual[i*3+2]
            let d=(Double(b.x)-Double(a.x))*(Double(c.z)-Double(a.z))-(Double(b.z)-Double(a.z))*(Double(c.x)-Double(a.x))
            guard d < -1e-9 else{throw Invalid.geometry}
            for p in [a,b,c]{contact.append(SIMD3(p.x+ox,p.y,p.z+oz))}
        }
        var boxes=[V15UrbanBox](),air=[V15UrbanAirBox]()
        var priorGround:UInt32?,priorAir:UInt32?
        for _ in 0..<row.groundBoxes{
            let b=try reader.box()
            guard b.intersects(id),priorGround.map({b.id>$0}) != false,knownGround[b.id].map({$0==b}) != false else{throw Invalid.obstacle}
            priorGround=b.id;boxes.append(b)
        }
        for _ in 0..<row.airBoxes{
            let b=try reader.box(),a=V15UrbanAirBox(box:b,minY:try reader.float(),maxY:try reader.float())
            guard a.valid,b.intersects(id),priorAir.map({b.id>$0}) != false,knownAir[b.id].map({$0==a}) != false else{throw Invalid.obstacle}
            priorAir=b.id;air.append(a)
        }
        let airByID=Dictionary(uniqueKeysWithValues:air.map{($0.box.id,$0.box)})
        guard reader.cursor==data.count,boxes.allSatisfy({airByID[$0.id]==$0}) else{throw Invalid.obstacle}
        let start=id==V8CellID(x:0,z:0) ? spawn:nil
        if let start{
            guard boxes.allSatisfy({$0.distance(x:start.x,z:start.y)>1.49}),
                  Self.supported(start,contact) else{throw Invalid.spawn}
        }
        let result=V15UrbanPilotCell(id:id,visual:visual,contact:contact,boxes:boxes,air:air,
                                     groupIDs:row.groupIDs,buildingTriangles:row.buildingTriangles,padTriangles:row.padTriangles,spawn:start)
        guard result.chargedBytes<=20*1024*1024 else{throw Invalid.budget}
        var nextGround=knownGround,nextAir=knownAir
        for b in boxes{nextGround[b.id]=b}
        for a in air{nextAir[a.box.id]=a}
        guard nextGround.count<=districtComponents,nextAir.count<=districtComponents else{throw Invalid.obstacle}
        knownGround=nextGround;knownAir=nextAir
        return result
    }
    private static func supported(_ p:SIMD2<Double>,_ vertices:[SIMD3<Float>])->Bool{
        for i in stride(from:0,to:vertices.count,by:3){
            let a=vertices[i],b=vertices[i+1],c=vertices[i+2]
            func side(_ u:SIMD3<Float>,_ v:SIMD3<Float>)->Double{
                (Double(v.x)-Double(u.x))*(p.y-Double(u.z))-(Double(v.z)-Double(u.z))*(p.x-Double(u.x))
            }
            if side(a,b)<=1e-8 && side(b,c)<=1e-8 && side(c,a)<=1e-8{return true}
        }
        return false
    }
}
