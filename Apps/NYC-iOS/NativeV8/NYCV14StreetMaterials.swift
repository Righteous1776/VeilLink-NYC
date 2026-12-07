import Foundation
import MetalKit
import CryptoKit
import Darwin

// Metal's simulator/shared allocations may report allocatedSize == 0.
// These source maps are 8-bit four-channel images with ordinary mip chains.
// Account for at least their decoded logical payload; never drop a live
// texture from the fence-owned resource ledger just because its counter is zero.
enum V14StreetTextureAccounting {
    static func bytes(_ t:MTLTexture)->Int{
        var logical=0
        for level in 0..<max(1,t.mipmapLevelCount){
            logical+=max(1,t.width>>level)*max(1,t.height>>level)*4
        }
        return max(logical,t.allocatedSize)
    }
}

/// Optional surface maps, loaded off the render thread under the existing
/// allocation authority. Every pipeline always receives a valid texture.
final class V14StreetMaterials {
    private static let specs:[(String,Int,String,Bool)]=[
        ("materials/road-patched/color.jpg",988387,"f08cb0c8a633af95e2fe9e6abdb41da89e518d4a56c63d63b4fd409a5cdc0a56",true),
        ("materials/road-patched/normal.jpg",1956636,"bf30656fcf6c5c0557232bbdec7d4994a459b809363d73b85c57e2cb3b84722f",false),
        ("materials/road-patched/arm.png",2006772,"0c2a7845a813ff2d935f6ef4be68e667221877a6d49ef465bdec00981cef4328",false),
        ("materials/sidewalk/color.jpg",1052909,"e129ee6b59b6ed7f65b4c4c5ba9eb583d13d040ec26bef5d5d4e0080fe342e7a",true),
        ("materials/sidewalk/normal.jpg",1212387,"26c09320b3373da7f55edb8165562f16d36c07161c9c715787a09daf5910450c",false),
        ("materials/sidewalk/arm.png",759432,"a3d96a561285a8849540c63a7ecceadb8c018ade5dcc6a8e1a3b1f4323102a14",false),
        ("materials/Asphalt021/color.jpg",1352932,"647e31a384276f0410e1d569a233598cfcb5542f441be10a68f38126e33b2058",true),
        ("materials/Asphalt021/normal.jpg",2135214,"07414fdb68cbf7977f3e24da03e5e7bc25a681b70946b9c94eede787692c4ebc",false),
        ("materials/Asphalt021/arm.png",2014747,"96d95093875f08d36d10da05102880267c2136014dbb7c74a5bad58ab3ca0a73",false)
    ]
    private let fallback:MTLTexture
    private let slot=V14DynamicAssetSlot<[MTLTexture]>()
    private let root:URL,device:MTLDevice
    private var textures:[MTLTexture]=[]
    private var disabled=false
    private var policy=V14OptionalResidencyPolicy()
    private var retired=Set<ObjectIdentifier>()
    var bytes:Int{V14StreetTextureAccounting.bytes(fallback)+textures.reduce(0){$0+V14StreetTextureAccounting.bytes($1)}}
    var authoredReady:Bool{textures.count==Self.specs.count}
    var trackedResources:[V12ResourceAuthority.TrackedGPUResource]{
        ([fallback]+textures).map{.init(object:$0 as AnyObject,bytes:V14StreetTextureAccounting.bytes($0))}
    }
    init(device:MTLDevice,directory:URL)throws{
        self.device=device;root=directory.appendingPathComponent("V14StreetAudio",isDirectory:true)
        let d=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rgba8Unorm,width:1,height:1,mipmapped:false)
        d.storageMode = .shared;d.usage = .shaderRead
        guard let t=device.makeTexture(descriptor:d) else{throw V8PackError.invalid("street fallback allocation")}
        let px:[UInt8]=[128,128,255,255]
        px.withUnsafeBytes{t.replace(region:MTLRegionMake2D(0,0,1,1),mipmapLevel:0,withBytes:$0.baseAddress!,bytesPerRow:4)}
        fallback=t
        if ProcessInfo.processInfo.arguments.contains("--nyc-v14-disable-street-materials") || !FileManager.default.fileExists(atPath:root.path){disabled=true}
        else{slot.select("street")}
    }
    func reconcile(pressure:UInt32,now:Double,ledger:V12ResourceAuthority,journal:V8RuntimeJournal,active:Bool=true){
        guard !disabled else{return}
        if pressure>=1 || !active{
            if !textures.isEmpty{
                retired.formUnion(textures.map{ObjectIdentifier($0 as AnyObject)})
                let released=textures.reduce(0){$0+V14StreetTextureAccounting.bytes($1)}
                journal.record("v14StreetMaterials","reversible eviction bytes=\(released) reason=\(active ? "pressure":"indoor")")
            }
            slot.select(nil);textures=[]
            policy.suspend(now:now)
            return
        }
        guard textures.isEmpty,policy.mayLoad(now:now,active:active,pressure:pressure,inFlight:ledger.hasTrackedInFlight(retired)) else{return}
        retired.removeAll(keepingCapacity:true)
        slot.select("street")
        let device=self.device,root=self.root
        let result=slot.poll(key:"street",now:now,mayStart:pressure==0,admit:{
            // Nine full-size RGBA mip chains, image decode and upload scratch.
            ledger.reserveAllocation(bytes:88*1024*1024,headroom:UInt64(os_proc_available_memory()))
        },load:{
            Result{
                let loader=MTKTextureLoader(device:device)
                var result=[MTLTexture]()
                for (name,size,sha,srgb) in Self.specs{
                    let url=root.appendingPathComponent(name)
                    let v=try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
                    guard v.isRegularFile==true,v.isSymbolicLink != true,v.fileSize==size else{throw V8PackError.invalid("street size "+name)}
                    let data=try Data(contentsOf:url,options:.mappedIfSafe)
                    guard SHA256.hash(data:data).map({String(format:"%02x",$0)}).joined()==sha else{throw V8PackError.invalid("street digest "+name)}
                    let t=try loader.newTexture(data:data,options:[.SRGB:srgb,.generateMipmaps:true,.textureUsage:NSNumber(value:MTLTextureUsage.shaderRead.rawValue),.textureStorageMode:NSNumber(value:MTLStorageMode.private.rawValue)])
                    guard t.width==1024,t.height==1024,t.mipmapLevelCount>1 else{throw V8PackError.invalid("street texture extent "+name)}
                    result.append(t)
                }
                guard result.reduce(0,{$0+V14StreetTextureAccounting.bytes($1)})<=64*1024*1024 else{throw V8PackError.invalid("street GPU budget")}
                return result
            }
        })
        if let result{
            switch result{
            case .success(let values):textures=values;journal.record("v14StreetMaterials","verified nine material maps resident=\(bytes)")
            case .failure(let error):disabled=true;slot.close();journal.record("v14StreetMaterials","procedural fallback "+String(describing:error))
            }
        }
    }
    func bind(_ encoder:MTLRenderCommandEncoder,enabled:Bool){
        let active=enabled && textures.count==Self.specs.count
        for i in 0..<6{encoder.setFragmentTexture(active ? textures[i]:fallback,index:7+i)}
        for i in 0..<3{encoder.setFragmentTexture(active ? textures[6+i]:fallback,index:16+i)}
        var state=SIMD4<Float>(active ? 1:0,0,0,0)
        encoder.setFragmentBytes(&state,length:16,index:14)
    }
    func close(){disabled=true;slot.close();textures=[]}
}
