import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// A paired solid-envelope candidate, not an authored entrance or interior.
/// The explicit source ID selects ground blocking independent of absolute Y.
struct V15FoundationBox:Decodable,Equatable{
    let id:Int
    let x,z,halfX,halfZ,yaw,foundationY,foundationHeight,minimumY,maximumY,buildingBase,buildingTop,reliefBound:Float
    let status:String
    var valid:Bool{
        id>=0 && id<1_000_000 && status=="solid-envelope-candidate" &&
        [x,z,halfX,halfZ,yaw,foundationY,foundationHeight,minimumY,maximumY,buildingBase,buildingTop,reliefBound].allSatisfy{$0.isFinite && abs($0)<=10000} &&
        halfX>0 && halfZ>0 && foundationHeight>0 && abs(yaw)<=7 && reliefBound>=0 &&
        minimumY<=buildingBase && maximumY==buildingTop && buildingTop>buildingBase &&
        abs(foundationY-foundationHeight/2-minimumY)<0.001 &&
        abs(foundationY+foundationHeight/2-buildingBase)<0.001
    }
    /// Same instanced box transform used by the foundation mesh and collision.
    var renderPosition:SIMD3<Float>{SIMD3(x,foundationY,z)}
    var renderSize:SIMD3<Float>{SIMD3(halfX*2,foundationHeight,halfZ*2)}
}
final class V15FoundationPack{
    enum Invalid:Error{case manifest}
    private struct Receipt:Decodable{let schema,sha256,sourceMassingSHA256,status:String;let bytes:Int}
    private struct Cell:Decodable{let x,z:Int;let ids:[Int]}
    private struct Index:Decodable{
        let schema,status,sourceMassingSHA256:String
        let buildings,memberships:Int
        let cells:[Cell];let rows:[V15FoundationBox]
    }
    private struct Key:Hashable{let x,z:Int}
    private let cells:[Key:[Int]],boxes:[Int:V15FoundationBox]
    let count:Int
    init(directory:URL,expectedMassingSHA256:String,verify:((Data,String)->Bool)?=nil)throws{
        let receiptURL=directory.appendingPathComponent("receipt.json")
        guard let rb=try receiptURL.resourceValues(forKeys:[.fileSizeKey]).fileSize,rb>0,rb<=4096 else{throw Invalid.manifest}
        let receipt=try JSONDecoder().decode(Receipt.self,from:Data(contentsOf:receiptURL))
        let url=directory.appendingPathComponent("foundations.json")
        guard receipt.schema=="nyc-v15-foundation-receipt.v1",receipt.status=="candidate-not-active",receipt.sourceMassingSHA256==expectedMassingSHA256,
              receipt.bytes>0,receipt.bytes<=8*1024*1024,try url.resourceValues(forKeys:[.fileSizeKey]).fileSize==receipt.bytes else{throw Invalid.manifest}
        let data=try Data(contentsOf:url)
        guard data.count==receipt.bytes,(verify ?? Self.checksum)(data,receipt.sha256) else{throw Invalid.manifest}
        let p=try JSONDecoder().decode(Index.self,from:data)
        guard p.schema=="nyc-v15-solid-foundations.v1",p.status=="candidate-not-active",p.sourceMassingSHA256==expectedMassingSHA256,
              p.rows.count==p.buildings,(1...10000).contains(p.buildings),(1...250000).contains(p.memberships),p.cells.count<=10000 else{throw Invalid.manifest}
        var next=[Int:V15FoundationBox](),byCell=[Key:[Int]](),used=Set<Int>(),total=0
        for b in p.rows{guard b.valid,next[b.id]==nil else{throw Invalid.manifest};next[b.id]=b}
        for c in p.cells{
            let key=Key(x:c.x,z:c.z)
            guard (-10000...10000).contains(c.x),(-10000...10000).contains(c.z),byCell[key]==nil,!c.ids.isEmpty,c.ids.count<=8000,Set(c.ids).count==c.ids.count,c.ids.allSatisfy({next[$0] != nil}) else{throw Invalid.manifest}
            for id in c.ids{
                guard let b=next[id] else{throw Invalid.manifest}
                let ex=abs(cos(b.yaw))*b.halfX+abs(sin(b.yaw))*b.halfZ
                let ez=abs(sin(b.yaw))*b.halfX+abs(cos(b.yaw))*b.halfZ
                let lx=Float(c.x*64),lz=Float(c.z*64)
                guard b.x+ex>=lx-0.001,b.x-ex<=lx+64.001,b.z+ez>=lz-0.001,b.z-ez<=lz+64.001 else{throw Invalid.manifest}
            }
            total+=c.ids.count;used.formUnion(c.ids);byCell[key]=c.ids
        }
        guard total==p.memberships,used.count==next.count else{throw Invalid.manifest}
        boxes=next;cells=byCell;count=next.count
    }
    private static func checksum(_ d:Data,_ expected:String)->Bool{
        #if canImport(CryptoKit)
        return SHA256.hash(data:d).map{String(format:"%02x",$0)}.joined()==expected
        #else
        return false
        #endif
    }
    func cell(x:Int,z:Int)->[V15FoundationBox]{(cells[Key(x:x,z:z)] ?? []).compactMap{boxes[$0]}}
}
