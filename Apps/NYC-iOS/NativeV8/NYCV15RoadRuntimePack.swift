import Foundation
#if canImport(Metal) && canImport(CryptoKit)
import Metal
import CryptoKit

/// Bounded source-authored low LOD pack. No external data or texture
/// decoding at runtime. Renderer-owned, created before simulation starts.
enum V15RoadRuntimePack {
    static let argument="--nyc-v15-road-fleet"
    static let folder="V15RoadRuntime"
    static let totalBudget=V15RoadResidency.fleetLimit
    static let variantBudget=V15RoadResidency.variantLimit
    private struct File:Decodable {
        let path,sha256:String
        let bytes:Int
    }
    private struct Row:Decodable {
        let family:UInt32
        let asset:String
        let lod:Int
        let sourceSHA256:String
        let index,geometry,textureManifest:File
    }
    private struct Receipt:Decodable {
        let schema,conversionRun,bindingRun:Int
        let sourceCommit:String
        let rows:[Row]
    }
    private static let sourcePins:[UInt32:(String,String)]=[
        1:("electric-gt","0a6ae1eb931161d7310bfaebaa1bab22948d28a3cdcdbb162e9917946440b837"),
        2:("muscle-car","b6be8eecc7b9ca2984af4d3393955e74fc2a9ed98f9ac6201a57eab9f2d9da39"),
        3:("supercar","9278523285d0eca3f14025ed2ca4108474803313ff90dfbf7ce63a3c2c8cf5e1"),
        4:("formula-car","a5afc0c2888a2a1f9f6b9324448362896157172e1c6f2b9fb3c57e00425818ed")
    ]
    private static func require(_ ok:Bool,_ label:String)throws{
        if !ok{throw V14VehicleDrawPlan.Fault.invalid("V15 road "+label)}
    }
    private static func sha(_ data:Data)->String {
        SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()
    }
    private static func read(_ root:URL,_ file:File,expected:String,cap:Int)throws->Data{
        try require(file.path==expected && file.bytes>0 && file.bytes<=cap,"file identity")
        let url=root.appendingPathComponent(expected)
        let meta=try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
        try require(meta.isRegularFile==true && meta.isSymbolicLink != true && meta.fileSize==file.bytes,"file extent")
        let bytes=try Data(contentsOf:url,options:.mappedIfSafe)
        try require(bytes.count==file.bytes && sha(bytes)==file.sha256,"file digest")
        return bytes
    }
    struct Loaded {
        let renderer:V14VehicleCandidateRenderer
        let fit:V15RoadAssetBinding.Fit
        let family:UInt32
    }
    static func open(directory:URL,device:MTLDevice,library:MTLLibrary,depth:MTLPixelFormat,
                     requested:UInt32,reserve:((Int)->(() -> Void)?)?,
                     notice:(String)->Void)->[UInt32:Loaded]{
        guard requested != 0,let reserve else{return [:]}
        let root=directory.appendingPathComponent(folder,isDirectory:true)
        do{
            let receiptURL=root.appendingPathComponent("ROAD_RUNTIME.json")
            let meta=try receiptURL.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey])
            try require(meta.isRegularFile==true && (meta.fileSize ?? 0)>0 && (meta.fileSize ?? 0)<=32*1024,"receipt extent")
            let receipt=try JSONDecoder().decode(Receipt.self,from:Data(contentsOf:receiptURL))
            try require(receipt.schema==1 && receipt.sourceCommit=="9687180c5d3c71562059e5bb9ef8c6aff6a208ec" &&
                        receipt.conversionRun==48207647807 &&
                        ((receipt.bindingRun==48309739251 && receipt.rows.count==2 && Set(receipt.rows.map(\.family))==Set([UInt32(1),4])) ||
                         (receipt.bindingRun==48962103468 && receipt.rows.count==4 && Set(receipt.rows.map(\.family))==Set(sourcePins.keys))),"receipt provenance")
            var loaded=[UInt32:Loaded](),residency=V15RoadResidency.Fleet()
            for row in receipt.rows.sorted(by:{$0.family<$1.family}) where (requested & (1<<row.family)) != 0 {
                do{
                    guard let (id,pin)=sourcePins[row.family],row.asset==id,row.sourceSHA256==pin,row.lod==2 else{
                        throw V14VehicleDrawPlan.Fault.invalid("V15 source identity")
                    }
                    let allowance=try residency.planAllowance(family:row.family)
                    guard let finish=reserve(variantBudget*2) else{
                        throw V14VehicleDrawPlan.Fault.invalid("V15 resource admission")
                    }
                    defer{finish()}
                    let idx=try read(root,row.index,expected:id+"/lod2.json",cap:512*1024)
                    let geo=try read(root,row.geometry,expected:id+"/lod2.meshbin",cap:variantBudget)
                    let tex=try read(root,row.textureManifest,expected:id+"/GPU_TEXTURE_MANIFEST.json",cap:128*1024)
                    let candidate=try V14IndexedVehicle.validate(indexData:idx,geometry:geo,expectedIndexHash:row.index.sha256,digest:sha)
                    try require(candidate.index.source==id+"/lod2.glb" && candidate.index.sourceSHA256==pin,"source geometry")
                    var native=NYCRoadDriveProfile()
                    try require(nyc_road_drive_profile(row.family,&native) != 0,"native profile")
                    let profile=V15RoadAssetBinding.Profile(id:Int(row.family),asset:id,halfX:native.halfX,halfZ:native.halfZ,
                        halfTrack:native.halfTrack,halfWheelbase:native.halfWheelbase,wheelRadius:native.wheelRadius,mass:native.mass)
                    let measurement=try V15RoadAssetBinding.measure(candidate)
                    let fit=try V15RoadAssetBinding.fit(measurement,profile:profile)
                    try require(fit.animationCandidate && measurement.wheels.count==4,"source envelope")
                    let textures=try JSONDecoder().decode(V14GPUTexture.Manifest.self,from:tex)
                    // Reject the full draw plan before creating a Metal
                    // buffer or texture; include the renderer's 12 B fallback.
                    let plan=try V14VehicleDrawPlan.build(candidate:candidate,textures:textures,budget:allowance)
                    _ = try residency.proposed(family:row.family,planBytes:plan.residentBytes)
                    let renderer=try V14VehicleCandidateRenderer(device:device,library:library,color:.rgba16Float,depth:depth,
                        candidate:candidate,textureRoot:root.appendingPathComponent("GPU"),textureManifest:textures,
                        budget:allowance,rootFit:fit.transform)
                    try renderer.prepareRoadWheelRig()
                    residency=try residency.accepting(family:row.family,planBytes:plan.residentBytes,
                                                      actualBytes:renderer.residentBytes)
                    loaded[row.family] = .init(renderer:renderer,fit:fit,family:row.family)
                    notice("V15 road LOD2 admitted \(id), \(renderer.residentBytes) GPU bytes")
                }catch{notice("V15 road \(row.asset) rejected: \(error)")}
            }
            return loaded
        }catch{
            notice("V15 road pack rejected: \(error)")
            return [:]
        }
    }
    static var qualifiedMask:UInt32{sourcePins.keys.reduce(0){$0 | (1<<$1)}}
}
#endif
