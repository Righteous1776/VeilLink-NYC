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
    private static func require(_ ok:Bool,_ label:String)throws{
        if !ok{throw V14VehicleDrawPlan.Fault.invalid("V15 road "+label)}
    }
    private static func sha(_ data:Data)->String {
        SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()
    }
    struct Loaded {
        let renderer:V14VehicleCandidateRenderer
        let fit:V15RoadAssetBinding.Fit?
        let family:UInt32
        var isNativeMetreTrial:Bool{family==5 && fit==nil}
    }
    static func open(directory:URL,device:MTLDevice,library:MTLLibrary,depth:MTLPixelFormat,
                     requested:UInt32,reserve:((Int)->(() -> Void)?)?,
                     notice:(String)->Void)->[UInt32:Loaded]{
        guard requested != 0,let reserve else{return [:]}
        let root=directory.appendingPathComponent(folder,isDirectory:true)
        do{
            guard let finishPreflight=reserve(1024*1024) else{
                throw V14VehicleDrawPlan.Fault.invalid("V15 inventory reservation")
            }
            let receipt:V15RoadPackInventory.Receipt
            do{
                defer{finishPreflight()}
                receipt=try V15RoadPackInventory.inspect(root:root,digest:sha)
            }
            var loaded=[UInt32:Loaded](),residency=V15RoadResidency.Fleet()
            for row in receipt.rows.sorted(by:{$0.family<$1.family}) where (requested & (1<<row.family)) != 0 {
                do{
                    guard let (id,pin)=V15RoadPackInventory.sourcePins[row.family],row.asset==id,row.sourceSHA256==pin,row.lod==2 else{
                        throw V14VehicleDrawPlan.Fault.invalid("V15 source identity")
                    }
                    let allowance=try residency.planAllowance(family:row.family)
                    guard let finish=reserve(variantBudget*2) else{
                        throw V14VehicleDrawPlan.Fault.invalid("V15 resource admission")
                    }
                    defer{finish()}
                    let idx=try V15RoadPackInventory.read(root,row.index,expected:id+"/lod2.json",cap:512*1024,digest:sha)
                    let geo=try V15RoadPackInventory.read(root,row.geometry,expected:id+"/lod2.meshbin",cap:variantBudget,digest:sha)
                    let tex=try V15RoadPackInventory.read(root,row.textureManifest,expected:id+"/GPU_TEXTURE_MANIFEST.json",cap:128*1024,digest:sha)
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
    static var qualifiedMask:UInt32{V15RoadPackInventory.qualifiedMask}

    struct PickupTrial {
        let loaded:Loaded
        let budget:V15PickupReviewBudget
        let binding:V15RoadAssetBinding.NativeMetreReceipt
        let combinedResident:Int
    }
    /// Used by the isolated Metal regression and the simulator-only city
    /// trial. No physical-device or default admission. The caller retains
    /// the existing renderers and passes the common allocation authority.
    static func openPickupTrial(directory:URL,device:MTLDevice,library:MTLLibrary,depth:MTLPixelFormat,
                                fleet:[UInt32:Loaded],reserve:((Int)->(() -> Void)?)?)throws->PickupTrial{
        #if targetEnvironment(simulator)
        let mask=fleet.keys.reduce(UInt32(0)){$0 | (1<<$1)}
        try require(fleet.keys.allSatisfy{$0>=1 && $0<=4} &&
                    fleet.allSatisfy{$0.key==$0.value.family && $0.value.fit != nil},"pickup fleet identity")
        let fleetBytes=fleet.values.reduce(0){$0+$1.renderer.residentBytes}
        let combined=try V15PickupTrialPolicy.validate(fleet:.init(mask:mask,bytes:fleetBytes),
            pickupResident:V15PickupReviewPack.residentBytes,pickupLoad:V15PickupReviewPack.loadReservation)
        guard let reserve,let finish=reserve(V15PickupReviewPack.loadReservation) else{
            throw V14VehicleDrawPlan.Fault.invalid("pickup trial allocation denied")
        }
        defer{finish()}
        let root=directory.appendingPathComponent(V15PickupTrialPolicy.folder,isDirectory:true)
        let prepared=try V15PickupReviewPack.open(root:root,digest:sha)
        try V15PickupReviewPack.bindRoad(prepared.receipt,
            root:directory.appendingPathComponent(folder,isDirectory:true),digest:sha)
        var native=NYCRoadDriveProfile()
        try require(nyc_road_drive_profile(5,&native) != 0 && native.id==5,"pickup native profile")
        let profile=V15RoadAssetBinding.Profile(id:5,asset:"futuristic-electric-pickup",
            halfX:native.halfX,halfZ:native.halfZ,halfTrack:native.halfTrack,
            halfWheelbase:native.halfWheelbase,wheelRadius:native.wheelRadius,mass:native.mass)
        let binding=try V15RoadAssetBinding.nativeMetrePickup(
            V15RoadAssetBinding.measure(prepared.candidate),profile:profile)
        try require(binding.withinBodyEnvelope && binding.transformIsIdentity,"pickup native metre envelope")
        let renderer=try V14VehicleCandidateRenderer(device:device,library:library,
            color:.rgba16Float,depth:depth,candidate:prepared.candidate,
            textureRoot:prepared.root.appendingPathComponent("GPU",isDirectory:true),
            textureManifest:prepared.manifest,budget:prepared.budget.rendererBytes-V15RoadResidency.rendererOverhead,
            rootFit:binding.rootTransform)
        try renderer.prepareRoadWheelRig()
        try require(renderer.residentBytes==prepared.budget.rendererBytes &&
                    renderer.trackedResources.reduce(0){$0+$1.bytes}==renderer.residentBytes,
                    "pickup actual resource census")
        try require(fleetBytes+renderer.residentBytes==combined,"pickup combined resource census")
        return .init(loaded:.init(renderer:renderer,fit:nil,family:5),budget:prepared.budget,
                     binding:binding,combinedResident:combined)
        #else
        throw V15PickupTrialPolicy.Fault.unsupportedPlatform
        #endif
    }
}
#endif
