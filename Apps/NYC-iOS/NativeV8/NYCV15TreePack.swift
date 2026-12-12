import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

struct V15TreeTemplate:Decodable,Equatable{
    let name:String
    let offset,vertices:Int
}
struct V15TreeMip:Decodable,Equatable{
    let width,offset,bytes:Int
}
struct V15TreeInstance:Equatable{
    let a,b,c,d,tint:SIMD4<Float>
}
struct V15TreeSite:Equatable{
    let id:UInt32
    let instance:V15TreeInstance
    let center:SIMD3<Float>
    let types:[Int]
    let tier:Int
}
struct V15TreeShared{
    let mesh,atlas:Data
    let types:[V15TreeTemplate]
    let mips:[V15TreeMip]
    // Permanent GPU bytes, plus a conservative charge for retained source
    // metadata and allocator overhead. No per-cell duplicate template data.
    var chargedBytes:Int{mesh.count+atlas.count+1024*1024}
}
struct V15TreeGroup:Equatable{
    let type,first,count:Int
}
struct V15TreeBatch{
    let instances:[V15TreeInstance]
    let groups:[V15TreeGroup]
}
struct V15TreeCell{
    let id:V8CellID
    let sites:[V15TreeSite]
    let solids:[V15UrbanAirBox]
    func batch(lod:Int)->V15TreeBatch{
        precondition((0...2).contains(lod))
        let buckets=Dictionary(grouping:sites,by:{$0.types[lod]})
        var instances=[V15TreeInstance](),groups=[V15TreeGroup]()
        for t in buckets.keys.sorted(){
            let rows=buckets[t]!
            groups.append(.init(type:t,first:instances.count,count:rows.count))
            instances.append(contentsOf:rows.map(\.instance))
        }
        return .init(instances:instances,groups:groups)
    }
    var chargedBytes:Int{
        // 3 per-LOD GPU instance arrays, worker/source metadata, temporary
        // batch construction, and ground + air native obstacle copies.
        sites.count*768+solids.count*144
    }
}
/// Worker-owned, authenticated original vegetation resource. No Metal or
/// native-world pointers are owned by this reader.
final class V15TreePack{
    enum Invalid:Error{case manifest,digest,extent,site,solid,membership,budget}
    private struct File:Decodable{
        let bytes:Int
        let sha256:String
    }
    private struct Row:Decodable{
        let x,z:Int32
        let poses,solids:[UInt32]
    }
    private struct Manifest:Decodable{
        let schema,status,sourceTreeIndexSHA256,sourceSitesSHA256:String
        let urbanSHA256,streetSHA256:String?
        let sourceAlignmentSHA256,sourceCompleteSHA256,sourceOwnershipSHA256,sourceFrozenSHA256:String?
        let lodTriangles:[Int]?
        let selected,admitted,reviewed,solidMemberships,admissionBytes:Int
        let admissionSHA256:String
        let sourceFiles:[String:File]
        let types:[V15TreeTemplate]
        let mips:[V15TreeMip]
        let cells:[Row]
    }
    private struct Placement:Decodable{
        let matrix,tint,center:[Float]
        let types:[Int]
        let tier:Int
    }
    private struct Receipt:Decodable{
        let id:UInt32
        let status:String
        let reason:String?
        let x,z,offsetY,sourceTop,targetMin,targetMax,rootArea:Double?
        let pose:Placement?
        let solid:[Float]?
    }
    static let finalRevision="ee90ad34c013ea9b21038d562dae125537b150329d9d21c0e9bff44ea8ce873d"
    let count:Int
    let sharedCharge:Int
    private var shared:V15TreeShared?
    private let sites:[UInt32:V15TreeSite]
    private let solids:[UInt32:V15UrbanAirBox]
    private let rows:[V8CellID:Row]
    private static func hash(_ d:Data,_ expected:String)->Bool{
        #if canImport(CryptoKit)
        return SHA256.hash(data:d).map{String(format:"%02x",$0)}.joined()==expected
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
    convenience init(finalRoot:URL,verify:((Data,String)->Bool)?=nil)throws{
        guard let region=V15PilotRegion(minCell:-4,maxCell:4,minMovement:-192,maxMovement:256) else{throw Invalid.manifest}
        try self.init(root:finalRoot,region:region,verify:verify,final:true)
    }
    init(root:URL,region:V15PilotRegion,verify:((Data,String)->Bool)?=nil,final:Bool=false)throws{
        let verify=verify ?? Self.hash
        let d=final ? root : root.appendingPathComponent("Trees",isDirectory:true)
        let manifestData=try Self.read(d.appendingPathComponent("trees.json"),maximum:1024*1024)
        if final && !verify(manifestData,Self.finalRevision){throw Invalid.digest}
        let i=try JSONDecoder().decode(Manifest.self,from:manifestData)
        guard i.schema==(final ? "nyc-v15-primary-tree-mesh.v1" : "nyc-v15-tree-candidate.v1"),i.status=="candidate-not-active",
              (1...100000).contains(i.selected),(1...i.selected).contains(i.admitted),
              (0...i.selected).contains(i.reviewed),i.admitted+i.reviewed==i.selected,
              i.types.count==15,i.mips.count==11,i.cells.count==region.cellCount,
              Self.digestOK(i.sourceTreeIndexSHA256),Self.digestOK(i.sourceSitesSHA256) else{throw Invalid.manifest}
        if final{
            guard i.sourceAlignmentSHA256=="9c142bd920357e2caf712b8b6164d5872d36f6e19e3e82abe6da279de1740a30",
                  i.sourceCompleteSHA256=="bb35e394a71106fbab149810c341e348379b21506b9f53230c355f8c8f5e763d",
                  i.sourceOwnershipSHA256=="d53a7cec22f464e7e531705e7cf49ce3ab91352e7b8cd0574df48ea924fde8f5",
                  i.sourceFrozenSHA256=="be4a867239def01ba2ee4353de66fd6558c29f05c7000d9199e78f2c226dd264",
                  i.sourceTreeIndexSHA256=="7ed3f3b83c68c7653bc6735c509196f28e6465ee54ae8ff667a7ba9494122ba5",
                  i.sourceSitesSHA256=="7b621c8b93a69be42efd90d74a5cba531040fc062eefd9937a4010a7185cf654",
                  i.admissionSHA256=="713196be6f027192811d0ee8c378591630c99173f28d2b9fb9ec96580acf91dd",
                  i.selected==133,i.admitted==49,i.reviewed==84,i.solidMemberships==49,
                  i.lodTriangles==[139144,34212,5124],region.cellCount==81 else{throw Invalid.manifest}
        }else{
            for (name,h) in [("Urban/urban.json",i.urbanSHA256),("Street/street.json",i.streetSHA256)]{
                guard let h,Self.digestOK(h),verify(try Self.read(root.appendingPathComponent(name),maximum:1024*1024),h) else{throw Invalid.digest}
            }
        }
        func verified(_ name:String,_ max:Int)throws->Data{
            guard let row=i.sourceFiles[name],Self.digestOK(row.sha256),(1...max).contains(row.bytes) else{throw Invalid.manifest}
            let data=try Self.read(d.appendingPathComponent(name),maximum:max)
            guard data.count==row.bytes,verify(data,row.sha256) else{throw Invalid.digest}
            return data
        }
        // Current source pack is small. Reject larger unreviewed tree
        // resources rather than consuming the complete city budget.
        let mesh=try verified("trees-mesh.bin",16*1024*1024)
        let atlas=try verified("trees-atlas.bin",8*1024*1024)
        var cursor=0
        var names=Set<String>()
        for t in i.types{
            guard !t.name.isEmpty,names.insert(t.name).inserted,
                  (1..<1_000_000).contains(t.vertices),t.vertices%3==0,t.offset==cursor,
                  t.vertices*48<=mesh.count-cursor else{throw Invalid.extent}
            cursor+=t.vertices*48
        }
        guard cursor==mesh.count else{throw Invalid.extent}
        cursor=0
        for (level,m) in i.mips.enumerated(){
            let w=1024>>level
            guard m.width==w,m.offset==cursor,m.bytes==w*w*4,m.bytes<=atlas.count-cursor else{throw Invalid.extent}
            cursor+=m.bytes
        }
        guard cursor==atlas.count else{throw Invalid.extent}
        let asset=V15TreeShared(mesh:mesh,atlas:atlas,types:i.types,mips:i.mips)
        guard asset.chargedBytes<=24*1024*1024 else{throw Invalid.budget}
        let raw=try Self.read(d.appendingPathComponent("admission.json"),maximum:8*1024*1024)
        guard raw.count==i.admissionBytes,Self.digestOK(i.admissionSHA256),verify(raw,i.admissionSHA256) else{throw Invalid.digest}
        let receipts=try JSONDecoder().decode([Receipt].self,from:raw)
        guard receipts.count==i.selected else{throw Invalid.manifest}
        var sites=[UInt32:V15TreeSite](),solids=[UInt32:V15UrbanAirBox]()
        var seen=Set<UInt32>()
        func f4(_ a:[Float],_ n:Int)->SIMD4<Float>{.init(a[n],a[n+1],a[n+2],a[n+3])}
        for r in receipts{
            guard r.id<100000,seen.insert(r.id).inserted else{throw Invalid.site}
            if r.status=="review"{
                guard r.reason?.isEmpty==false,r.pose==nil,r.solid==nil else{throw Invalid.site}
                continue
            }
            guard r.status=="admitted",let p=r.pose,let s=r.solid,let x=r.x,let z=r.z,
                  let offset=r.offsetY,let source=r.sourceTop,let low=r.targetMin,let high=r.targetMax,let area=r.rootArea,
                  [x,z,offset,source,low,high,area].allSatisfy(\.isFinite),
                  abs(offset)<1000,abs(high-low)<=0.055001,low<=high,area>0,area<=8,
                  p.matrix.count==16,p.tint.count==4,p.center.count==3,p.types.count==3,
                  p.types.allSatisfy({i.types.indices.contains($0)}),(0...2).contains(p.tier),
                  (p.matrix+p.tint+p.center).allSatisfy({$0.isFinite && abs($0)<=10000}),
                  s.count==7 else{throw Invalid.site}
            let a=f4(p.matrix,0),b=f4(p.matrix,4),c=f4(p.matrix,8),t=f4(p.matrix,12)
            let det=Double(a.x)*(Double(b.y)*Double(c.z)-Double(b.z)*Double(c.y))
                - Double(b.x)*(Double(a.y)*Double(c.z)-Double(a.z)*Double(c.y))
                + Double(c.x)*(Double(a.y)*Double(b.z)-Double(a.z)*Double(b.y))
            guard a.w==0,b.w==0,c.w==0,t.w==1,abs(det)>1e-8,
                  abs(Double(t.x)-x)<=0.002,abs(Double(t.z)-z)<=0.002,
                  abs(Double(t.y)-(source+offset))<=0.101,
                  region.cell(x:x,z:z) != nil else{throw Invalid.site}
            let box=V15UrbanBox(id:r.id,x:s[0],z:s[1],halfX:s[2],halfZ:s[3],yaw:s[4])
            let volume=V15UrbanAirBox(box:box,minY:s[5],maxY:s[6])
            guard volume.valid,box.halfX<=1.5,box.halfZ<=1.5,box.yaw==0,
                  abs(volume.maxY-volume.minY-2)<=0.001,
                  box.distance(x:x,z:z)<=0.05 else{throw Invalid.solid}
            sites[r.id] = .init(id:r.id,instance:.init(a:a,b:b,c:c,d:t,tint:f4(p.tint,0)),
                              center:SIMD3(p.center[0],p.center[1],p.center[2]),types:p.types,tier:p.tier)
            solids[r.id]=volume
        }
        guard sites.count==i.admitted,solids.count==i.admitted else{throw Invalid.manifest}
        if final{
            let totals=(0...2).map{lod in sites.values.reduce(0){$0+i.types[$1.types[lod]].vertices/3}}
            guard totals==i.lodTriangles else{throw Invalid.manifest}
        }
        var map=[V8CellID:Row](),seenSites=Set<UInt32>(),memberships=0
        for row in i.cells{
            let id=V8CellID(x:row.x,z:row.z)
            guard region.contains(id),map[id]==nil,Set(row.poses).count==row.poses.count,
                  Set(row.solids).count==row.solids.count,row.poses.count<=1024,row.solids.count<=1024 else{throw Invalid.membership}
            for key in row.poses{
                guard let site=sites[key],seenSites.insert(key).inserted,
                      region.cell(x:Double(site.instance.d.x),z:Double(site.instance.d.z))==id else{throw Invalid.membership}
            }
            let expected=Set(solids.values.filter{$0.box.intersects(id)}.map{$0.box.id})
            // The compiler uses closed cell bounds. The Swift helper has
            // a 1 mm tolerance; verify true intersection separately.
            let exact=Set(solids.values.filter{
                let b=$0.box,ox=Double(id.x)*64,oz=Double(id.z)*64
                return Double(b.x)+Double(b.halfX)>=ox && Double(b.x)-Double(b.halfX)<=ox+64 &&
                    Double(b.z)+Double(b.halfZ)>=oz && Double(b.z)-Double(b.halfZ)<=oz+64
            }.map{$0.box.id})
            guard Set(row.solids)==exact,exact.isSubset(of:expected) else{throw Invalid.membership}
            map[id]=row;memberships+=row.solids.count
        }
        guard seenSites==Set(sites.keys),memberships==i.solidMemberships else{throw Invalid.membership}
        count=i.admitted;shared=asset;sharedCharge=asset.chargedBytes
        self.sites=sites;self.solids=solids;rows=map
    }
    // Transfer the common resource to the renderer once. Subsequent loads
    // carry instance records and collision only.
    func takeShared()->V15TreeShared?{
        defer{shared=nil}
        return shared
    }
    func load(_ id:V8CellID)throws->V15TreeCell{
        guard let row=rows[id] else{throw Invalid.membership}
        let result=V15TreeCell(id:id,sites:row.poses.map{sites[$0]!},solids:row.solids.map{solids[$0]!})
        guard result.chargedBytes<=2*1024*1024 else{throw Invalid.budget}
        return result
    }
}
