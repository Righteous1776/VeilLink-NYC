import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// Read-only visual resource for original authored building/foundation
/// candidates. Obstacle bytes are never exposed or installed. The live
/// world and original rendering path are unchanged.
final class V15RegionalFoundationVisual {
    typealias Key=V15RegionalTerrainPack.Key
    enum Invalid:Error,Equatable{case identity,extent,digest,geometry,budget}
    struct Receipt:Equatable{
        let key:Key
        let terrainSHA256:String
        let triangles,buildingTriangles,padTriangles,payloadBytes:Int
        var visualBytes:Int{triangles*48}
        var requestBytes:Int{payloadBytes*2+visualBytes+65536}
    }
    struct Visual {
        let receipt:Receipt
        let bytes:Data
    }
    private struct Row:Decodable{
        let x,z:Int
        let file,sha256,sourceTerrainSHA256:String
        let triangles,buildingTriangles,padTriangles,bytes:Int
        let groupIDs,groundIDs,airIDs:[Int]
        var key:Key{.init(x:x,z:z)}
    }
    private struct Manifest:Decodable{
        let schema,status,sourceTerrainSHA256,sourceTerrainVerificationSHA256:String
        let sourceStaticSHA256,sourceMassingSHA256:String
        let coordinateStep:Int
        let gameCutFillLimitMeters:Double
        let sourceBounds,inheritedBounds:[Int]
        let summary:[String:Int]
        let cells:[Row]
        let runtimeQualifiedCells:[Key]
    }
    private struct Verification:Decodable{
        let schema,status,sourceFoundationSHA256,sourceTerrainSHA256:String
        let totals:[String:Int]
        let runtimeQualifiedCells:[Key]
    }
    static let revision="17d5e962d215919034c504683c9f6eca072f78d2c40721459255bc28f80297fd"
    static let terrainPin=V15RegionalRoadPack.terrainPin
    static let maximumPayload=8*1024*1024
    static let maximumTriangles=131072
    static let maximumRequest=24*1024*1024
    static let originalMassing="bc8ebcdac956814e853dc72677480abd8b871bc71510843c5ca23dab0dc9da65"
    static let retainedTotals=["triangles":1889963,"groundMemberships":17173,"airMemberships":19918,
        "groups":5385,"components":13133,"cells":1771,"sourceComponents":21448,
        "sourceGroups":7511,"heldGroups":2126]
    let manifestRevision:String
    let cellCount,triangleCount:Int
    private let rows:[Key:Row]
    private let receipts:[Key:Receipt]
    private let root:URL
    private let verify:(Data,String)->Bool
    private static func hash(_ d:Data,_ s:String)->Bool{
        #if canImport(CryptoKit)
        return SHA256.hash(data:d).map{String(format:"%02x",$0)}.joined()==s
        #else
        return false
        #endif
    }
    private static func read(_ url:URL,limit:Int,exact:Int?=nil)throws->Data{
        let info=try url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey])
        guard info.isRegularFile==true,info.isSymbolicLink != true,let n=info.fileSize,
              (1...limit).contains(n),exact.map({$0==n}) != false else{throw Invalid.extent}
        let d=try Data(contentsOf:url)
        guard d.count==n else{throw Invalid.extent}
        return d
    }
    private static func sortedUnique(_ ids:[Int],limit:Int)->Bool{
        guard ids.count<=limit,ids.allSatisfy({(0..<1000000).contains($0)}) else{return false}
        return zip(ids,ids.dropFirst()).allSatisfy{$0.0<$0.1}
    }
    convenience init(root:URL,terrain:V15RegionalTerrainPack)throws{
        guard terrain.revision==Self.terrainPin else{throw Invalid.identity}
        try self.init(root:root,expectedRevision:Self.revision,expectedTotals:Self.retainedTotals,
                      terrainDigest:terrain.meshDigest)
    }
    /// The fixed, externally known manifest digest authenticates every
    /// visual span. Verification JSON must agree exactly with that pinned
    /// manifest; it grants no additional runtime authority.
    init(root:URL,expectedRevision:String,expectedTotals:[String:Int],
         terrainDigest:(Key)->String?,verify:((Data,String)->Bool)?=nil)throws{
        let check=verify ?? Self.hash
        guard V15RegionalRoadPack.digestOK(expectedRevision) else{throw Invalid.identity}
        let raw=try Self.read(root.appendingPathComponent("regional-foundations.json"),limit:64*1024*1024)
        guard check(raw,expectedRevision) else{throw Invalid.digest}
        let m=try JSONDecoder().decode(Manifest.self,from:raw)
        let proof=try Self.read(root.appendingPathComponent("verification.json"),limit:65536)
        let v=try JSONDecoder().decode(Verification.self,from:proof)
        guard m.schema=="nyc-v15-regional-foundation-candidate.v1",m.status=="candidate-not-active",
              m.sourceTerrainSHA256==Self.terrainPin,
              m.sourceTerrainVerificationSHA256==V15RegionalRoadPack.terrainVerification,
              m.sourceStaticSHA256==V15RegionalRoadPack.originalStatic,m.sourceMassingSHA256==Self.originalMassing,
              m.coordinateStep==8192,m.gameCutFillLimitMeters==1.5,
              m.sourceBounds==[-1536,-1536,1536,1536],m.inheritedBounds==[-320,-320,384,320],
              m.runtimeQualifiedCells.isEmpty,m.summary==expectedTotals,
              v.schema=="nyc-v15-regional-foundation-verification.v1",v.status=="foundation-candidate-verified",
              v.sourceFoundationSHA256==expectedRevision,v.sourceTerrainSHA256==Self.terrainPin,
              v.totals==expectedTotals,v.runtimeQualifiedCells.isEmpty,
              (1...2304).contains(m.cells.count),m.cells.count==m.summary["cells"] else{throw Invalid.identity}
        var rows=[Key:Row](),receipts=[Key:Receipt]()
        var faces=0,ground=0,air=0,components=Set<Int>(),groups=Set<Int>()
        for r in m.cells{
            let k=r.key
            guard k.valid,!((-5...5).contains(k.x)&&(-5...4).contains(k.z)),
                  rows.updateValue(r,forKey:k)==nil,r.file=="\(k.x)_\(k.z).fnd",
                  terrainDigest(k)==r.sourceTerrainSHA256,
                  V15RegionalRoadPack.digestOK(r.sourceTerrainSHA256),
                  V15RegionalRoadPack.digestOK(r.sha256),
                  (0...Self.maximumTriangles).contains(r.triangles),
                  (0...r.triangles).contains(r.buildingTriangles),
                  r.padTriangles==r.triangles-r.buildingTriangles,
                  Self.sortedUnique(r.groupIDs,limit:8000),!r.groupIDs.isEmpty,
                  Self.sortedUnique(r.groundIDs,limit:8000),Self.sortedUnique(r.airIDs,limit:8000),
                  Set(r.groundIDs).isSubset(of:Set(r.airIDs)),
                  r.bytes==36+r.triangles*48+r.groundIDs.count*24+r.airIDs.count*32,
                  r.bytes<=Self.maximumPayload else{throw Invalid.identity}
            let receipt=Receipt(key:k,terrainSHA256:r.sourceTerrainSHA256,triangles:r.triangles,
                buildingTriangles:r.buildingTriangles,padTriangles:r.padTriangles,payloadBytes:r.bytes)
            guard receipt.requestBytes<=Self.maximumRequest else{throw Invalid.budget}
            receipts[k]=receipt
            faces+=r.triangles;ground+=r.groundIDs.count;air+=r.airIDs.count
            components.formUnion(r.airIDs);groups.formUnion(r.groupIDs)
        }
        guard faces==expectedTotals["triangles"],ground==expectedTotals["groundMemberships"],
              air==expectedTotals["airMemberships"],components.count==expectedTotals["components"],
              groups.count==expectedTotals["groups"] else{throw Invalid.identity}
        self.rows=rows;self.receipts=receipts;self.root=root;self.verify=check
        manifestRevision=expectedRevision;cellCount=rows.count;triangleCount=faces
    }
    var keys:[Key]{receipts.keys.sorted{a,b in a.x==b.x ? a.z<b.z:a.x<b.x}}
    func receipt(_ key:Key)->Receipt?{receipts[key]}
    /// Worker-side access only. Read one candidate at a time and return
    /// the original visual bytes, without the nonvisual suffix.
    func load(_ key:Key,budget:Int)throws->Visual?{
        guard let r=rows[key],let expected=receipts[key] else{return nil}
        guard budget>=expected.requestBytes else{throw Invalid.budget}
        let file=root.appendingPathComponent("Cells",isDirectory:true).appendingPathComponent(r.file)
        let raw=try Self.read(file,limit:Self.maximumPayload,exact:r.bytes)
        guard verify(raw,r.sha256) else{throw Invalid.digest}
        let bytes=try Self.visual(raw,receipt:expected,groundCount:r.groundIDs.count,airCount:r.airIDs.count)
        return .init(receipt:expected,bytes:bytes)
    }
    static func visual(_ data:Data,receipt:Receipt,groundCount:Int,airCount:Int)throws->Data{
        guard receipt.key.valid,(0...maximumTriangles).contains(receipt.triangles),
              (0...receipt.triangles).contains(receipt.buildingTriangles),
              receipt.padTriangles==receipt.triangles-receipt.buildingTriangles,
              (0...8000).contains(airCount),(0...airCount).contains(groundCount),
              data.count==receipt.payloadBytes,data.count<=maximumPayload,
              data.count==36+receipt.visualBytes+groundCount*24+airCount*32,
              data.prefix(8)==Data("NYCFND01".utf8) else{throw Invalid.extent}
        try data.withUnsafeBytes{raw in
            func word(_ at:Int)->UInt32{
                UInt32(littleEndian:raw.loadUnaligned(fromByteOffset:at,as:UInt32.self))
            }
            guard Int32(bitPattern:word(8))==receipt.key.x,Int32(bitPattern:word(12))==receipt.key.z,
                  word(16)==receipt.triangles,word(20)==groundCount,word(24)==airCount,
                  word(28)==receipt.buildingTriangles,word(32)==receipt.padTriangles else{throw Invalid.identity}
            for i in 0..<receipt.triangles{
                var points=[SIMD3<Double>]();points.reserveCapacity(3)
                var color:Float?
                for j in 0..<3{
                    let p=36+i*48+j*16
                    let x=Float(bitPattern:word(p)),y=Float(bitPattern:word(p+4))
                    let z=Float(bitPattern:word(p+8)),rgb=Float(bitPattern:word(p+12))
                    guard [x,y,z,rgb].allSatisfy(\.isFinite),
                          (0...64).contains(x),(0...64).contains(z),abs(y)<=10000,
                          (0...16777215).contains(rgb),rgb.rounded()==rgb,
                          color==nil || rgb==color,
                          Double(x)*8192==(Double(x)*8192).rounded(),
                          Double(z)*8192==(Double(z)*8192).rounded() else{throw Invalid.geometry}
                    color=rgb;points.append(.init(Double(x),Double(y),Double(z)))
                }
                let a=points[1]-points[0],b=points[2]-points[0]
                let u=a.y*b.z-a.z*b.y,v=a.z*b.x-a.x*b.z,w=a.x*b.y-a.y*b.x
                guard u*u+v*v+w*w>4e-20 else{throw Invalid.geometry}
            }
        }
        return data.subdata(in:36..<(36+receipt.visualBytes))
    }
}


/// Exact authored obstacle sidecars. No fitted or inferred boxes are
/// created from rendered buildings; the source manifest supplies identity.
extension V15RegionalFoundationVisual{
    struct ObstacleBox:Equatable{
        let id:UInt32
        let x,z,halfX,halfZ,yaw:Float
        var valid:Bool{
            id<1_000_000 && [x,z,halfX,halfZ,yaw].allSatisfy(\.isFinite) &&
            abs(x)<=10000 && abs(z)<=10000 && halfX>0 && halfX<=5000 &&
            halfZ>0 && halfZ<=5000 && abs(yaw)<=7
        }
        func intersects(_ key:Key)->Bool{
            let c=abs(cos(yaw)),s=abs(sin(yaw))
            let ex=c*halfX+s*halfZ,ez=s*halfX+c*halfZ
            let ox=Float(key.x)*64,oz=Float(key.z)*64
            return x+ex>=ox-0.001 && x-ex<=ox+64.001 &&
                   z+ez>=oz-0.001 && z-ez<=oz+64.001
        }
        fileprivate var bits:[UInt32]{[id,x.bitPattern,z.bitPattern,halfX.bitPattern,halfZ.bitPattern,yaw.bitPattern]}
    }
    struct AirObstacle:Equatable{
        let box:ObstacleBox
        let minY,maxY:Float
        var valid:Bool{
            box.valid && minY.isFinite && maxY.isFinite &&
            abs(minY)<=10000 && abs(maxY)<=10000 && minY<maxY
        }
        fileprivate var bits:[UInt32]{box.bits+[minY.bitPattern,maxY.bitPattern]}
    }
    struct ObstacleCandidate{
        let receipt:Receipt
        let ground:[ObstacleBox]
        let air:[AirObstacle]
        let groups:[Int]
        var retainedBytes:Int{
            let groundBytes=ground.count*MemoryLayout<ObstacleBox>.stride
            let airBytes=air.count*MemoryLayout<AirObstacle>.stride
            return groundBytes+airBytes+groups.count*MemoryLayout<Int>.stride
        }
        var canInstallNativeObstacles:Bool{false}
    }
    static let maximumObstacleReservation=32*1024*1024
    enum ObstacleError:Error,Equatable{case identity,extent,geometry,budget,conflict}
    static func obstacleReservation(_ receipt:Receipt,ground:Int,air:Int,groups:Int)throws->Int{
        guard (0...8000).contains(ground),(ground...8000).contains(air),
              (1...8000).contains(groups),(1...maximumRequest).contains(receipt.requestBytes),
              receipt.payloadBytes==36+receipt.visualBytes+ground*24+air*32 else{throw ObstacleError.extent}
        // Original visual validation copies plus decoded values and bounded
        // ID lookup workspace. Separate from a render owner's live budget.
        return receipt.requestBytes+ground*96+air*112+groups*16+65536
    }
    static func decodeObstacles(_ raw:Data,receipt:Receipt,
                                groundIDs:[Int],airIDs:[Int],groups:[Int])throws->ObstacleCandidate{
        guard sortedUnique(groundIDs,limit:8000),sortedUnique(airIDs,limit:8000),
              sortedUnique(groups,limit:8000),!groups.isEmpty,
              Set(groundIDs).isSubset(of:Set(airIDs)) else{throw ObstacleError.identity}
        _=try obstacleReservation(receipt,ground:groundIDs.count,air:airIDs.count,groups:groups.count)
        // The visual and obstacle receipt must be from the same validated
        // payload; no suffix parsing from a mismatched cell/header.
        _=try visual(raw,receipt:receipt,groundCount:groundIDs.count,airCount:airIDs.count)
        return try raw.withUnsafeBytes{bytes in
            var offset=36+receipt.visualBytes
            func readWord()throws->UInt32{
                guard offset<=bytes.count-4 else{throw ObstacleError.extent}
                let v=UInt32(littleEndian:bytes.loadUnaligned(fromByteOffset:offset,as:UInt32.self))
                offset+=4;return v
            }
            func f()throws->Float{Float(bitPattern:try readWord())}
            func readBox()throws->ObstacleBox{
                let b=ObstacleBox(id:try readWord(),x:try f(),z:try f(),
                    halfX:try f(),halfZ:try f(),yaw:try f())
                guard b.valid,b.intersects(receipt.key) else{throw ObstacleError.geometry}
                return b
            }
            var ground=[ObstacleBox](),air=[AirObstacle]()
            var byID=[UInt32:ObstacleBox]()
            ground.reserveCapacity(groundIDs.count);air.reserveCapacity(airIDs.count)
            for id in groundIDs{
                let b=try readBox()
                guard b.id==UInt32(id) else{throw ObstacleError.identity}
                ground.append(b)
            }
            for id in airIDs{
                let b=try readBox(),low=try f(),high=try f()
                let candidate=AirObstacle(box:b,minY:low,maxY:high)
                guard b.id==UInt32(id) else{throw ObstacleError.identity}
                guard candidate.valid else{throw ObstacleError.geometry}
                byID[b.id]=b;air.append(candidate)
            }
            guard offset==bytes.count,ground.allSatisfy({byID[$0.id]?.bits==$0.bits})
            else{throw ObstacleError.conflict}
            return .init(receipt:receipt,ground:ground,air:air,groups:groups)
        }
    }
    /// Return the exact bounded workspace reservation from authenticated
    /// manifest counts without opening or decoding the cell payload.
    func obstacleRequestReservation(for key:Key)throws->Int?{
        guard let row=rows[key],let expected=receipts[key] else{return nil}
        return try Self.obstacleReservation(expected,ground:row.groundIDs.count,
            air:row.airIDs.count,groups:row.groupIDs.count)
    }
    func obstacleCandidate(_ key:Key,budget:Int)throws->ObstacleCandidate?{
        guard let row=rows[key],let expected=receipts[key] else{return nil}
        let required=try Self.obstacleReservation(expected,ground:row.groundIDs.count,
            air:row.airIDs.count,groups:row.groupIDs.count)
        guard budget>=required,budget<=Self.maximumObstacleReservation else{throw ObstacleError.budget}
        let url=root.appendingPathComponent("Cells",isDirectory:true).appendingPathComponent(row.file)
        let raw=try Self.read(url,limit:Self.maximumPayload,exact:row.bytes)
        guard verify(raw,row.sha256) else{throw Invalid.digest}
        return try Self.decodeObstacles(raw,receipt:expected,groundIDs:row.groundIDs,
                                       airIDs:row.airIDs,groups:row.groupIDs)
    }

    /// All overlapping component IDs refer to the same authored dimensions
    /// and position across cells. Validate a whole transaction before
    /// changing the census. Membership duplicates are not extra objects.
    struct ObstacleCensus{
        private var cells=Set<Key>()
        private var ground=[UInt32:ObstacleBox]()
        private var air=[UInt32:AirObstacle]()
        private var groups=Set<Int>()
        private(set) var groundMemberships=0,airMemberships=0
        var cellCount:Int{cells.count}
        var componentCount:Int{air.count}
        var groupCount:Int{groups.count}
        /// Conservative temporary census charge, including hash-table slack.
        /// This is an admission estimate, not measured allocator RSS.
        var workspaceReservation:Int{
            65536+cells.count*64+ground.count*128+air.count*160+groups.count*64
        }
        private static func validCandidate(_ v:ObstacleCandidate)->Bool{
            let groundIDs=v.ground.map{Int($0.id)},airIDs=v.air.map{Int($0.box.id)}
            guard V15RegionalFoundationVisual.sortedUnique(groundIDs,limit:8000),
                  V15RegionalFoundationVisual.sortedUnique(airIDs,limit:8000),
                  V15RegionalFoundationVisual.sortedUnique(v.groups,limit:8000),
                  !v.groups.isEmpty,
                  (try? V15RegionalFoundationVisual.obstacleReservation(v.receipt,
                    ground:groundIDs.count,air:airIDs.count,groups:v.groups.count)) != nil,
                  v.ground.allSatisfy({$0.valid && $0.intersects(v.receipt.key)}),
                  v.air.allSatisfy({$0.valid && $0.box.intersects(v.receipt.key)})
            else{return false}
            let byID=Dictionary(uniqueKeysWithValues:v.air.map{($0.box.id,$0.box)})
            return v.ground.allSatisfy{byID[$0.id]?.bits==$0.bits}
        }
        mutating func accept(_ value:ObstacleCandidate)throws{
            guard value.receipt.key.valid,!cells.contains(value.receipt.key),
                  cells.count<2304,
                  value.ground.count<=8000,value.air.count<=8000,
                  Self.validCandidate(value)
            else{throw ObstacleError.identity}
            // Validate cross-cell bit patterns before mutation, including
            // the ground/air cross-reference when one appears later.
            for b in value.ground{
                if let old=ground[b.id],old.bits != b.bits{throw ObstacleError.conflict}
                if let old=air[b.id],old.box.bits != b.bits{throw ObstacleError.conflict}
            }
            for b in value.air{
                if let old=air[b.box.id],old.bits != b.bits{throw ObstacleError.conflict}
                if let old=ground[b.box.id],old.bits != b.box.bits{throw ObstacleError.conflict}
            }
            let newAir=value.air.filter{air[$0.box.id]==nil}.count
            guard newAir<=100_000-air.count,groups.union(value.groups).count<=100_000
            else{throw ObstacleError.budget}
            for b in value.ground{ground[b.id]=b}
            for b in value.air{air[b.box.id]=b}
            groups.formUnion(value.groups);cells.insert(value.receipt.key)
            groundMemberships+=value.ground.count;airMemberships+=value.air.count
        }
    }
}
