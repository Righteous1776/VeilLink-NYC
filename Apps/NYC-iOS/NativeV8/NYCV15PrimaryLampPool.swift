import Foundation

/// Bounded, deterministic primary-world light pool. Only admitted fixture
/// identities may enter the pool; world-space heights stay in the surveyed
/// datum while XZ is translated to the renderer's camera-relative origin.
struct V15PrimaryLampSite:Decodable,Equatable{
    let id,propID:UInt32
    let x,y,z,originalY,offsetY,range,intensity:Float
    let color:UInt32
    let cell:[Int32]
    var valid:Bool{
        [x,y,z,originalY,offsetY,range,intensity].allSatisfy(\.isFinite) &&
        abs(x)<=320 && abs(z)<=320 && abs(y)<10000 && abs(offsetY)<1000 &&
        originalY==4.02 && abs(y-(originalY+offsetY))<=0.001 &&
        color==0xffe0aa && ((range==14.5 && intensity==30)||(range==14 && intensity==28)) &&
        cell.count==2 && (-4...4).contains(cell[0]) && (-4...4).contains(cell[1]) &&
        floor(Double(x)/64)==Double(cell[0]) && floor(Double(z)/64)==Double(cell[1])
    }
}

struct V15PrimaryLampPool{
    enum Invalid:Error,Equatable{case site,identity,budget}
    struct Sample{
        let records:[SIMD4<Float>]
        let ids:[UInt32]
        var count:Int{ids.count}
    }
    let sites:[V15PrimaryLampSite]
    static let capacity=12
    static let vectorCount=36

    init(sites:[V15PrimaryLampSite],allowedProps:Set<UInt32>)throws{
        guard sites.count<=253 else{throw Invalid.budget}
        var source=Set<UInt32>(),props=Set<UInt32>()
        for s in sites{
            guard s.valid else{throw Invalid.site}
            guard allowedProps.contains(s.propID),source.insert(s.id).inserted,
                  props.insert(s.propID).inserted else{throw Invalid.identity}
        }
        self.sites=sites.sorted{$0.id<$1.id}
    }

    static func scale(glow:Float)->Float{
        guard glow.isFinite else{return 0}
        return max(0,min(1.25,(glow-0.36)*1.15))
    }

    static func linear(_ v:UInt32)->Float{
        let x=Float(v)/255
        return x<=0.04045 ? x/12.92:pow((x+0.055)/1.055,2.4)
    }

    private static func smooth(_ t:Float)->Float{
        let a=max(0,min(1,t))
        return a*a*(3-2*a)
    }

    /// All returned records match the existing V9LampSet Metal ABI, including
    /// a completely zeroed tail. Pressure disables or halves the pool; no
    /// stale light survives a day/night, cell or pressure transition.
    func sample(x:Float,z:Float,glow:Float,pressure:UInt32)->Sample{
        var records=Array(repeating:SIMD4<Float>.zero,count:Self.vectorCount)
        let scale=Self.scale(glow:glow)
        guard x.isFinite,z.isFinite,abs(x)<=1000,abs(z)<=1000,
              scale>0.001,pressure<2 else{return .init(records:records,ids:[])}
        let cap=pressure==0 ? Self.capacity:Self.capacity/2
        // A light may affect geometry outside the player's immediate
        // position. Retain the original 115 m selection envelope and fade.
        let ranked=sites.compactMap{s -> (Float,V15PrimaryLampSite)? in
            let dx=s.x-x,dz=s.z-z,d=dx*dx+dz*dz
            return d<115*115 ? (d,s):nil
        }.sorted{a,b in a.0==b.0 ? a.1.id<b.1.id : a.0<b.0}
        var ids=[UInt32]()
        for (j,pair) in ranked.prefix(cap).enumerated(){
            let (d,s)=pair
            let fade=Self.smooth((115-sqrt(d))/44)
            let c=s.color
            records[j*3] = .init(s.x-x,s.y,s.z-z,s.range)
            records[j*3+1] = .init(Self.linear((c>>16)&255),Self.linear((c>>8)&255),
                                   Self.linear(c&255),s.intensity*scale*fade)
            records[j*3+2] = .init(0,-1,0,0)
            ids.append(s.id)
        }
        return .init(records:records,ids:ids)
    }

    /// Independent scalar reference for the point-light term from
    /// NYCV9Lamps.h. Used for CPU regression tests, not CPU scene rendering.
    static func referenceContribution(position:SIMD3<Float>,normal:SIMD3<Float>,
                                      records:[SIMD4<Float>])->SIMD3<Float>{
        guard records.count==vectorCount,
              [position.x,position.y,position.z,normal.x,normal.y,normal.z].allSatisfy(\.isFinite) else{return .zero}
        let n=sqrt(normal.x*normal.x+normal.y*normal.y+normal.z*normal.z)
        guard n>0 else{return .zero}
        var result=SIMD3<Float>.zero
        for i in 0..<capacity{
            let a=records[i*3],b=records[i*3+1]
            guard a.w>0,b.w>0 else{continue}
            let delta=SIMD3(a.x,a.y,a.z)-position
            let d2=delta.x*delta.x+delta.y*delta.y+delta.z*delta.z
            guard d2<a.w*a.w else{continue}
            let distance=max(sqrt(d2),0.25)
            let f=1-smooth((distance-a.w*0.65)/(a.w*0.35))
            let dot=max(0,(normal.x*delta.x+normal.y*delta.y+normal.z*delta.z)/(n*distance))
            result+=SIMD3(b.x,b.y,b.z)*(b.w*0.17*f*dot/max(pow(distance,1.35),1))
        }
        return result
    }
}

#if canImport(CryptoKit)
import CryptoKit
#endif

/// Immutable, source-pinned final graded emitters. Only the subset whose
/// fixture meshes are admitted in the resident review may emit light.
struct V15PrimaryLampAsset{
    enum Invalid:Error,Equatable{case extent,digest,manifest,identity}
    static let revision="1d4d5b06f317a76427aa671f309d413e49b2f0a53eeaec3753acc7ff22142f9a"
    private struct Manifest:Decodable{
        let schema,status,sourceAlignmentSHA256,sourceCompleteSHA256,sourceOwnershipSHA256,sourceFrozenSHA256:String
        let sourceStreetMeshSHA256,sourceLampSHA256,sourcePoseReceipt:String
        let sourceLampCount,admitted,reviewed:Int
        let sites:[V15PrimaryLampSite]
        let held:[Held]
    }
    private struct Held:Decodable{let propID:UInt32;let reason:String}
    let sites:[V15PrimaryLampSite]
    private static func verify(_ data:Data,_ expected:String)->Bool{
        #if canImport(CryptoKit)
        return SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()==expected
        #else
        return false
        #endif
    }
    init(root:URL,verify:((Data,String)->Bool)?=nil)throws{
        let path=root.appendingPathComponent("lamps.json")
        guard let n=try path.resourceValues(forKeys:[.fileSizeKey]).fileSize,
              n>0,n<=256*1024 else{throw Invalid.extent}
        let data=try Data(contentsOf:path)
        guard data.count==n else{throw Invalid.extent}
        guard (verify ?? Self.verify)(data,Self.revision) else{throw Invalid.digest}
        let m=try JSONDecoder().decode(Manifest.self,from:data)
        guard m.schema=="nyc-v15-primary-lamps.v1",m.status=="candidate-not-active",
              m.sourceAlignmentSHA256=="9c142bd920357e2caf712b8b6164d5872d36f6e19e3e82abe6da279de1740a30",
              m.sourceCompleteSHA256=="bb35e394a71106fbab149810c341e348379b21506b9f53230c355f8c8f5e763d",
              m.sourceOwnershipSHA256=="d53a7cec22f464e7e531705e7cf49ce3ab91352e7b8cd0574df48ea924fde8f5",
              m.sourceFrozenSHA256=="be4a867239def01ba2ee4353de66fd6558c29f05c7000d9199e78f2c226dd264",
              m.sourceStreetMeshSHA256=="a3a56fb91dda28e426fc8dfababda95cb504de6713c46a6d1173619913fc9036",
              m.sourceLampSHA256=="d7acd92086ae1e49491abc444383cc1239b77f9b37e11e8377989a6e560db0b0",
              m.sourcePoseReceipt=="627c080100a8b9b38442859c355a07c09f716b1e1ba43b4774a5bdbb355f2016",
              m.sourceLampCount==52425,m.admitted==253,m.reviewed==0,m.held.isEmpty,
              m.sites.count==253,m.sites.allSatisfy({$0.id<52425 && $0.propID<1000000}) else{throw Invalid.manifest}
        let allowed=Set(m.sites.map(\.propID))
        let checked=try V15PrimaryLampPool(sites:m.sites,allowedProps:allowed)
        sites=checked.sites
    }
    func resident(allowedProps:Set<UInt32>,cells:Set<V8CellID>)throws->V15PrimaryLampPool{
        let chosen=sites.filter{s in allowedProps.contains(s.propID) &&
            cells.contains(.init(x:s.cell[0],z:s.cell[1]))}
        return try V15PrimaryLampPool(sites:chosen,allowedProps:allowedProps)
    }
}
