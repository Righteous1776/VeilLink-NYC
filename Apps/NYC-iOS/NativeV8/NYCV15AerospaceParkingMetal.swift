import Foundation

/// Portable source and presentation admission for static fictional game assets.
/// This pack never grants a world slot or player ownership.
enum V15ParkingMetalPack {
    enum Fault:Error {case invalid(String)}
    static let envelopeSHA="fc912cf8037326163e785987f63d4bc76e632cf00957c5b48a16e26bbf256528"
    static let receiptSHA="76245ff2b0ead2e9db2bc92953f5ee8b871c478f18a26113b9f09380cdb32849"
    static let packBudget=96*1024*1024
    static let modelBudget=32*1024*1024

    /// Single census shared by the original renderer and the game
    /// acquisition adapter. A new asset revision requires requalification.
    struct Census:Equatable{
        let triangles:Int
        let bytes:Int
    }
    static let sourceCensus:[V15ParkingFamily:Census]=[
        .service:.init(triangles:66584,bytes:13034476),
        .passenger:.init(triangles:82286,bytes:11702924),
        .freighter:.init(triangles:25660,bytes:22429028),
        .shuttle:.init(triangles:22940,bytes:17705444)
    ]

    static func qualifiesSource(_ identity:V15FixedVehicleSourceIdentity)->Bool{
        guard identity.valid,identity.packSHA256==receiptSHA,
              identity.sourceSHA256==V15ParkingAssetEnvelope.pins[identity.family],
              let census=sourceCensus[identity.family] else{return false}
        return identity.triangles==census.triangles && identity.residentBytes==census.bytes
    }

    static func sourceIdentity(asset:V15ParkingAssetEnvelope.Asset,
                               residentBytes:Int)->V15FixedVehicleSourceIdentity?{
        guard asset.valid,let family=asset.family else{return nil}
        let result=V15FixedVehicleSourceIdentity(family:family,packSHA256:receiptSHA,
            sourceSHA256:asset.sourceSHA256,indexSHA256:asset.indexSHA256,
            geometrySHA256:asset.geometrySHA256,triangles:asset.triangles,residentBytes:residentBytes)
        return qualifiesSource(result) ? result:nil
    }
    struct File:Decodable,Equatable {
        let path,sha256:String
        let bytes:Int
    }
    struct Row:Decodable {
        let id,sourceSHA256:String
        let lod,triangles:Int
        let index,geometry,textureManifest:File
    }
    struct Receipt:Decodable {
        let schema,convertedRun,payloadBytes:Int
        let status,sourceCommit,envelopeSHA256:String
        let rows:[Row]
        let inventory:[File]
    }
    struct Model {
        let asset:V15ParkingAssetEnvelope.Asset
        let candidate:V14IndexedVehicle.Candidate
        let manifest:V14GPUTexture.Manifest
        let fit:V14VehicleDrawPlan.Matrix
        let plan:V14VehicleDrawPlan.Plan
    }
    static func require(_ condition:Bool,_ label:String)throws {
        if !condition{throw Fault.invalid(label)}
    }
    static func read(_ root:URL,path:String,cap:Int)throws->Data {
        let parts=path.split(separator:"/",omittingEmptySubsequences:false)
        try require(!parts.isEmpty && !path.contains("\\") && parts.allSatisfy{
            !$0.isEmpty && $0 != "." && $0 != ".."
        },"path")
        var url=root
        for (index,part) in parts.enumerated(){
            url.appendPathComponent(String(part))
            let metadata=try url.resourceValues(forKeys:[.isSymbolicLinkKey,.isDirectoryKey,.isRegularFileKey,.fileSizeKey])
            try require(metadata.isSymbolicLink != true,"symlink")
            if index<parts.count-1 {try require(metadata.isDirectory==true,"directory")}
            else {
                guard metadata.isRegularFile==true,let size=metadata.fileSize,size>0,size<=cap else{throw Fault.invalid("extent")}
                let data=try Data(contentsOf:url,options:.mappedIfSafe)
                try require(data.count==size,"read extent")
                return data
            }
        }
        throw Fault.invalid("path")
    }
    static func verified(_ root:URL,_ witness:File,digest:(Data)->String)throws->Data {
        try require(V15ParkingCatalog.validDigest(witness.sha256) && witness.bytes>0 && witness.bytes<=packBudget,"witness")
        let data=try read(root,path:witness.path,cap:witness.bytes)
        try require(data.count==witness.bytes && digest(data)==witness.sha256,"payload digest")
        return data
    }

    /// Re-measure the source vertices and transform hierarchy. The fitted
    /// envelope must match Batch 01's independently published local packet.
    static func fit(_ candidate:V14IndexedVehicle.Candidate,
                    asset:V15ParkingAssetEnvelope.Asset)throws->V14VehicleDrawPlan.Matrix {
        typealias M=V14VehicleDrawPlan.Matrix
        let j=candidate.index
        var lo=[Double](repeating:.infinity,count:3),hi=[Double](repeating:-.infinity,count:3)
        var points=0
        func visit(_ index:Int,_ parent:M)throws {
            let node=j.nodes[index]
            let matrix=parent * (try M.local(node))
            try require(matrix.v.allSatisfy{$0.isFinite && abs($0)<=1e6},"node transform")
            if let mesh=node.mesh {
                for primitive in j.meshes[mesh].primitives {
                    guard let p=primitive.attributes["POSITION"] else{throw Fault.invalid("position")}
                    let stream=j.streams[p]
                    try require(stream.components==3 && stream.count==primitive.vertexCount,"position stream")
                    try candidate.geometry.withUnsafeBytes{raw in
                        for n in 0..<stream.count {
                            let offset=stream.offset+n*12
                            let v=(0..<3).map{axis in
                                Double(Float(bitPattern:UInt32(littleEndian:raw.loadUnaligned(fromByteOffset:offset+axis*4,as:UInt32.self))))
                            }
                            let q=matrix.transform(v)
                            try require(q.allSatisfy{$0.isFinite && abs($0)<=1e6},"source point")
                            points+=1
                            try require(points<=3_000_000,"point budget")
                            for axis in 0..<3 {
                                lo[axis]=min(lo[axis],q[axis]);hi[axis]=max(hi[axis],q[axis])
                            }
                        }
                    }
                }
            }
            for child in node.children ?? []{try visit(child,matrix)}
        }
        for root in j.sceneRoots{try visit(root,.identity)}
        let ext=(0..<3).map{hi[$0]-lo[$0]}
        try require(points==asset.vertexSamples && ext.allSatisfy{$0>0.001 && $0<1000},"source census")
        let scale=9/(ext.max() ?? 0)
        try require(abs(scale-asset.uniformScale)<1e-7,"fit scale")
        let expectedMin=[-ext[0]*scale/2,0,-ext[2]*scale/2]
        let expectedMax=[ext[0]*scale/2,ext[1]*scale,ext[2]*scale/2]
        try require(zip(expectedMin,asset.gameMin).allSatisfy{abs($0.0-$0.1)<1e-6} &&
                    zip(expectedMax,asset.gameMax).allSatisfy{abs($0.0-$0.1)<1e-6},"fitted bounds")
        return M(v:[-scale,0,0,0, 0,scale,0,0, 0,0,-scale,0,
                    (hi[0]+lo[0])*scale/2,-lo[1]*scale,(hi[2]+lo[2])*scale/2,1])
    }

    static func open(root:URL,digest:(Data)->String)throws->[Model] {
        let receiptData=try read(root,path:"PARKING_METAL.json",cap:128*1024)
        try require(digest(receiptData)==receiptSHA,"receipt digest")
        let receipt=try JSONDecoder().decode(Receipt.self,from:receiptData)
        try require(receipt.schema==1 && receipt.status=="asset-candidate-not-world-authority" &&
                    receipt.sourceCommit=="855a6482d0bf11d9e63a6c9481b1e281d53dd9d2" &&
                    receipt.convertedRun==48213389101 && receipt.envelopeSHA256==envelopeSHA &&
                    receipt.rows.count==4 && Set(receipt.rows.map(\.id))==Set(V15ParkingFamily.allCases.map(\.rawValue)) &&
                    receipt.inventory.count<=128,"receipt identity")
        var inventory=[String:File](),total=0
        for f in receipt.inventory {
            try require(inventory[f.path]==nil && f.bytes>0 && f.bytes<=packBudget-total,"inventory extent")
            inventory[f.path]=f;total+=f.bytes
        }
        try require(total==receipt.payloadBytes,"inventory census")
        guard let witness=inventory["asset-envelopes.json"],witness.sha256==envelopeSHA else{throw Fault.invalid("envelope identity")}
        let envelopeData=try verified(root,witness,digest:digest)
        let preview=(try JSONSerialization.jsonObject(with:envelopeData) as? [String:Any])?["previewReceiptSHA256"] as? String ?? ""
        let envelope=try V15ParkingAssetEnvelope.decode(envelopeData,expectedReceipt:preview)
        var used=Set(["asset-envelopes.json"])
        var models=[Model](),resident=0
        for row in receipt.rows.sorted(by:{$0.id<$1.id}) {
            guard let asset=envelope.assets.first(where:{$0.id==row.id}) else{throw Fault.invalid("asset")}
            try require(row.lod==0 && row.triangles==asset.triangles && row.sourceSHA256==asset.sourceSHA256 &&
                        row.index.path==row.id+"/lod0.json" && row.geometry.path==row.id+"/lod0.meshbin" &&
                        row.textureManifest.path==row.id+"/GPU_TEXTURE_MANIFEST.json" &&
                        row.index.sha256==asset.indexSHA256 && row.geometry.sha256==asset.geometrySHA256,"model identity")
            for f in [row.index,row.geometry,row.textureManifest] {
                try require(inventory[f.path]==f,"model inventory");used.insert(f.path)
            }
            let idx=try verified(root,row.index,digest:digest)
            let geo=try verified(root,row.geometry,digest:digest)
            let tex=try verified(root,row.textureManifest,digest:digest)
            let candidate=try V14IndexedVehicle.validate(indexData:idx,geometry:geo,expectedIndexHash:row.index.sha256,digest:digest)
            try require(candidate.index.source==row.id+"/lod0.glb" && candidate.index.sourceSHA256==asset.sourceSHA256 &&
                        candidate.index.triangles==asset.triangles,"indexed identity")
            let manifest=try JSONDecoder().decode(V14GPUTexture.Manifest.self,from:tex)
            try V14GPUTexture.validate(manifest)
            for t in manifest.textures {
                let path="GPU/"+t.path
                guard let f=inventory[path],f.sha256==t.sha256,f.bytes==t.bytes else{throw Fault.invalid("texture inventory")}
                if used.insert(path).inserted {_=try verified(root,f,digest:digest)}
            }
            let rootFit=try fit(candidate,asset:asset)
            let plan=try V14VehicleDrawPlan.build(candidate:candidate,textures:manifest,budget:modelBudget)
            try require(sourceIdentity(asset:asset,residentBytes:plan.residentBytes+12) != nil,"source census")
            try require(plan.residentBytes+12<=packBudget-resident,"aggregate resident budget")
            resident+=plan.residentBytes+12
            models.append(.init(asset:asset,candidate:candidate,manifest:manifest,fit:rootFit,plan:plan))
        }
        try require(used==Set(inventory.keys),"unreferenced payload")
        return models
    }
}

#if canImport(Metal) && canImport(CryptoKit)
import Metal
import CryptoKit

/// Adapter for the existing native material renderer. Call only after
/// external resource admission on the primary render owner lane.
/// No scene or parking state is created by loading these assets.
enum V15ParkingMetalRenderer {
    struct Loaded {
        let asset:V15ParkingAssetEnvelope.Asset
        let renderer:V14VehicleCandidateRenderer
        var sourceIdentity:V15FixedVehicleSourceIdentity?{
            V15ParkingMetalPack.sourceIdentity(asset:asset,residentBytes:renderer.residentBytes)
        }
    }
    /// The caller provides current shared-GPU headroom, not a new budget.
    /// Hold the staging reservation until the caller transfers ownership of
    /// every tracked allocation to the existing resource authority.
    static func load(root:URL,device:MTLDevice,library:MTLLibrary,depth:MTLPixelFormat,
                     requested:[V15ParkingFamily],headroom:Int,
                     reserve:(Int)->(() -> Void)?,
                     publish:([V15ParkingFamily:Loaded])->Bool)throws->V15ParkingResidencyPlan {
        let models=try V15ParkingMetalPack.open(root:root){
            SHA256.hash(data:$0).map{String(format:"%02x",$0)}.joined()
        }
        let costs=try models.map{model -> V15ParkingResidencyPlan.Cost in
            guard let family=model.asset.family else{throw V15ParkingMetalPack.Fault.invalid("family")}
            return .init(family:family,bytes:model.plan.residentBytes+12)
        }
        let plan=try V15ParkingResidencyPlan.choose(costs:costs,requested:requested,headroom:headroom)
        guard !plan.selected.isEmpty else{return plan}
        // Keep the existing conservative allowance for texture staging.
        // Reject a denied allocation; never bypass the world owner's ledger.
        guard let release=reserve(plan.residentBytes*2) else{
            throw V15ParkingMetalPack.Fault.invalid("resource reservation")
        }
        defer{release()}
        var output=[V15ParkingFamily:Loaded]()
        for family in plan.selected {
            guard let model=models.first(where:{$0.asset.family==family}) else{
                throw V15ParkingMetalPack.Fault.invalid("family")
            }
            let renderer=try V14VehicleCandidateRenderer(device:device,library:library,
                color:.rgba16Float,depth:depth,candidate:model.candidate,
                textureRoot:root.appendingPathComponent("GPU",isDirectory:true),
                textureManifest:model.manifest,budget:V15ParkingMetalPack.modelBudget,rootFit:model.fit)
            try V15ParkingMetalPack.require(renderer.residentBytes==model.plan.residentBytes+12,"GPU census")
            output[family] = .init(asset:model.asset,renderer:renderer)
        }
        // Publication must be atomic; a rejected transfer retains nothing.
        guard publish(output) else{throw V15ParkingMetalPack.Fault.invalid("resource ownership transfer")}
        return plan
    }
}
#endif
