import Foundation

/// Immutable review candidate reader. Neither the reader nor its result
/// changes the production road-family mask or reserves a parking slot.
enum V15PickupReviewPack{
    enum Fault:Error{case invalid(String)}
    static let residentBytes=17792032
    static let payloadBytes=18018897
    static let loadReservation=44199537
    static let triangles=18175
    static let receiptName="PICKUP_REVIEW_PACK.json"
    static let bodyPin="304caa308fcedf3650eb9786ebf9274ff86e3f2333f102a3322c7c12a7076a9c"
    static let donorPin="0a6ae1eb931161d7310bfaebaa1bab22948d28a3cdcdbb162e9917946440b837"
    static let recipe="pickup-gt-wheel-graft-boundary-v2"
    private static let fixed=Set(["lod0.json","lod0.meshbin","PICKUP_WHEEL_GRAFT.json","GPU_TEXTURE_MANIFEST.json"])
    struct Receipt:Decodable{
        struct File:Decodable{let path,sha256:String;let bytes:Int}
        let schema,graftRun,gpuRun,triangles,payloadBytes:Int
        let recipe,bodySourceSHA256,donorSourceSHA256,derivedSourceSHA256:String
        let producerCommit,recipeSHA256,sourceLockSHA256,sourceCommit,roadReceiptSHA256:String?
        let runtimeAdmitted,fullTextureMips:Bool
        let files:[File]
    }
    private struct Graft:Decodable{
        let recipe,bodySourceSHA256,donorSourceSHA256,indexSHA256,geometrySHA256:String
        let candidateTriangles,retainedBodyTriangles:Int
        let runtimeAdmitted,manualVisualReviewRequired,boundaryClipping:Bool
    }
    struct Prepared{
        let root:URL
        let receipt:Receipt
        let candidate:V14IndexedVehicle.Candidate
        let manifest:V14GPUTexture.Manifest
        let plan:V14VehicleDrawPlan.Plan
        let budget:V15PickupReviewBudget
    }
    private static func require(_ ok:Bool,_ message:String)throws{
        if !ok{throw Fault.invalid(message)}
    }
    private static func hex(_ value:String)->Bool{
        value.utf8.count==64 && value.utf8.allSatisfy{(48...57).contains($0)||(97...102).contains($0)}
    }
    private static func regular(_ url:URL,cap:Int)throws->Data{
        let meta=try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
        guard meta.isRegularFile==true,meta.isSymbolicLink != true,let bytes=meta.fileSize,
              bytes>0,bytes<=cap else{throw Fault.invalid("file extent")}
        let raw=try Data(contentsOf:url,options:.mappedIfSafe)
        try require(raw.count==bytes,"read extent")
        return raw
    }
    private static func directory(_ url:URL)throws{
        let meta=try url.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey])
        try require(meta.isDirectory==true && meta.isSymbolicLink != true,"directory identity")
    }
    /// Schema-2 candidates may enter the explicit simulator trial only
    /// beside their exact qualified road receipt. Older review candidates
    /// retain their historical schema and existing fleet validation.
    static func bindRoad(_ receipt:Receipt,root:URL,digest:(Data)->String)throws{
        guard receipt.schema==2 else{return}
        let raw=try regular(root.appendingPathComponent("ROAD_RUNTIME.json"),cap:128*1024)
        try require(digest(raw)==receipt.roadReceiptSHA256,"pickup road receipt digest")
        let identity=try V15RoadPackInventory.inspect(root:root,digest:digest)
        try require(identity.schema==2 && identity.bindingRun==receipt.graftRun &&
                    identity.producerCommit==receipt.producerCommit,"pickup road producer identity")
    }
    static func open(root:URL,digest:(Data)->String)throws->Prepared{
        try directory(root)
        let receipt=try JSONDecoder().decode(Receipt.self,from:regular(root.appendingPathComponent(receiptName),cap:128*1024))
        if receipt.schema==2{
            let commit=receipt.producerCommit ?? ""
            try require(receipt.graftRun==receipt.gpuRun && receipt.graftRun>0 &&
                        receipt.graftRun<9007199254740992 &&
                        ![48207647807,48309739251,48962103468,49116991649,49115942310,49208782548].contains(receipt.graftRun) &&
                        commit.utf8.count==40 &&
                        commit.utf8.allSatisfy{(48...57).contains($0)||(97...102).contains($0)} &&
                        hex(receipt.recipeSHA256 ?? "") && hex(receipt.roadReceiptSHA256 ?? "") &&
                        receipt.sourceCommit=="9687180c5d3c71562059e5bb9ef8c6aff6a208ec" &&
                        receipt.sourceLockSHA256=="13e9197930591d0ad6c9d60b09209c10015c346e5536b1956904b577bf9548d5",
                        "rebuilt pickup provenance")
        }else{
            try require(receipt.schema==1 && receipt.graftRun==49116991649 &&
                        receipt.gpuRun==49115942310,"historical candidate receipt")
        }
        try require(receipt.recipe==recipe && receipt.triangles==triangles && !receipt.runtimeAdmitted &&
                    receipt.fullTextureMips && receipt.payloadBytes==payloadBytes,"candidate receipt")
        try require(receipt.bodySourceSHA256==bodyPin && receipt.donorSourceSHA256==donorPin &&
                    hex(receipt.derivedSourceSHA256) && receipt.derivedSourceSHA256 != bodyPin &&
                    receipt.derivedSourceSHA256 != donorPin,"source pins")
        let files=receipt.files
        try require(files.count==10 && Set(files.map(\.path)).count==10 &&
                    files.allSatisfy{(1...32*1024*1024).contains($0.bytes) && hex($0.sha256)} &&
                    files.reduce(0){$0+$1.bytes}==payloadBytes,"bounded payload")
        let byPath=Dictionary(uniqueKeysWithValues:files.map{($0.path,$0)})
        func checked(_ path:String,cap:Int)throws->Data{
            guard let file=byPath[path],file.bytes<=cap else{throw Fault.invalid("missing file "+path)}
            let data=try regular(root.appendingPathComponent(path),cap:cap)
            try require(data.count==file.bytes && digest(data)==file.sha256,"file digest "+path)
            return data
        }
        let manifest=try JSONDecoder().decode(V14GPUTexture.Manifest.self,
            from:checked("GPU_TEXTURE_MANIFEST.json",cap:128*1024))
        try V14GPUTexture.validate(manifest)
        try require(manifest.textures.count==6,"texture count")
        let gpu=root.appendingPathComponent("GPU",isDirectory:true)
        try directory(gpu)
        var expected=fixed
        for entry in manifest.textures{
            let path="GPU/"+entry.path
            try require(hex(entry.sourceSHA256) && entry.path==entry.sourceSHA256+".gpu" &&
                        entry.mips.count==Int.bitWidth-max(entry.width,entry.height).leadingZeroBitCount,
                        "complete source mip chain")
            expected.insert(path)
            guard let file=byPath[path],file.sha256==entry.sha256,file.bytes==entry.bytes else{
                throw Fault.invalid("texture receipt parity")
            }
            _ = try checked(path,cap:32*1024*1024)
        }
        try require(expected==Set(byPath.keys),"exact receipt membership")
        let rootNames=Set(try FileManager.default.contentsOfDirectory(atPath:root.path))
        let gpuNames=Set(try FileManager.default.contentsOfDirectory(atPath:gpu.path))
        try require(rootNames==fixed.union([receiptName,"GPU"]) &&
                    gpuNames==Set(manifest.textures.map(\.path)),"exact disk membership")
        let raw=try checked("lod0.json",cap:1024*1024)
        let geometry=try checked("lod0.meshbin",cap:8*1024*1024)
        let graft=try JSONDecoder().decode(Graft.self,from:checked("PICKUP_WHEEL_GRAFT.json",cap:1024*1024))
        try require(graft.recipe==recipe && graft.bodySourceSHA256==bodyPin && graft.donorSourceSHA256==donorPin &&
                    graft.indexSHA256==byPath["lod0.json"]?.sha256 && graft.geometrySHA256==byPath["lod0.meshbin"]?.sha256 &&
                    graft.candidateTriangles==triangles && graft.retainedBodyTriangles==16175 &&
                    !graft.runtimeAdmitted && graft.manualVisualReviewRequired && graft.boundaryClipping,"graft parity")
        guard let indexHash=byPath["lod0.json"]?.sha256 else{throw Fault.invalid("index receipt")}
        let candidate=try V14IndexedVehicle.validate(indexData:raw,geometry:geometry,expectedIndexHash:indexHash,digest:digest)
        try require(candidate.index.sourceSHA256==receipt.derivedSourceSHA256 && candidate.index.triangles==triangles &&
                    candidate.index.source=="futuristic-electric-pickup/derived-wheel-graft/lod0.glb","candidate binding")
        let plan=try V14VehicleDrawPlan.build(candidate:candidate,textures:manifest,budget:residentBytes-12)
        let budget=try V15PickupReviewBudget(plan:plan,manifest:manifest,indexBytes:raw.count,payloadBytes:receipt.payloadBytes)
        try require(budget.rendererBytes==residentBytes && budget.loadReservation==loadReservation,"exact resource model")
        let rig=try V14VehicleDrawPlan.RoadWheelRig(nodes:plan.nodes)
        try require(rig.wheels.count==4 && abs(rig.wheelbase-3.46)<1e-6,"independent wheel rig")
        return .init(root:root,receipt:receipt,candidate:candidate,manifest:manifest,plan:plan,budget:budget)
    }
}
