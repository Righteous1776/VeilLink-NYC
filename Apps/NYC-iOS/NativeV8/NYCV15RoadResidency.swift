import Foundation

/// Logical renderer accounting shared by production low-LOD admission and
/// the independent intact pickup coexistence audit. No device heap claims.
enum V15RoadResidency {
    enum Fault:Error {case invalid(String)}
    static let rendererOverhead=12
    static let variantLimit=4*1024*1024
    static let fleetLimit=8*1024*1024

    struct Fleet:Equatable {
        private(set) var residents:[UInt32:Int]=[:]
        var bytes:Int{residents.values.reduce(0,+)}
        var mask:UInt32{residents.keys.reduce(0){$0 | (1<<$1)}}

        /// Maximum draw-plan bytes excluding renderer fallback resources.
        /// Evaluate before decoding or allocating GPU resources.
        func planAllowance(family:UInt32)throws->Int{
            guard (1...4).contains(family),residents[family]==nil else{
                throw Fault.invalid("unqualified or duplicate road family")
            }
            let remaining=min(variantLimit,fleetLimit-bytes)
            guard remaining>rendererOverhead else{throw Fault.invalid("road fleet full")}
            return remaining-rendererOverhead
        }
        func proposed(family:UInt32,planBytes:Int)throws->Fleet{
            let allowance=try planAllowance(family:family)
            guard planBytes>0,planBytes<=allowance else{throw Fault.invalid("road resident budget")}
            var next=self
            next.residents[family]=planBytes+rendererOverhead
            return next
        }
        func accepting(family:UInt32,planBytes:Int,actualBytes:Int)throws->Fleet{
            let next=try proposed(family:family,planBytes:planBytes)
            guard actualBytes==next.residents[family] else{
                throw Fault.invalid("renderer census mismatch")
            }
            return next
        }
    }

    /// Review-only additive accounting. Different renderer objects have
    /// different allocations even when the source texture hash overlaps.
    /// No source-hash-based GPU deduplication is assumed.
    struct Coexistence:Codable,Equatable {
        let existingFamilyMask:UInt32
        let fleetResidentBytes,pickupResidentBytes,combinedResidentBytes:Int
        let pickupLoadReservation,combinedLoadPeak:Int
        let pickupCPUBytes,diagnosticFrameBytes,combinedFramePeak:Int
        let minimumLogicalAllowance:Int
        var fitsLegacyFleetBudget:Bool{combinedResidentBytes<=V15RoadResidency.fleetLimit}
        var runtimeAdmitted:Bool{false}
        func fits(allowance:Int)->Bool{allowance>=minimumLogicalAllowance}
    }

    static func coexistence(fleet:Fleet,pickupResident:Int,pickupLoad:Int,pickupCPU:Int,
                            diagnosticFrame:Int)throws->Coexistence{
        let max=64*1024*1024
        guard fleet.bytes<=fleetLimit,pickupResident>0,pickupResident<=32*1024*1024,
              pickupLoad>=pickupResident,pickupLoad<=max,pickupCPU>0,pickupCPU<=32*1024*1024,
              diagnosticFrame>0,diagnosticFrame<=8*1024*1024 else{
            throw Fault.invalid("invalid coexistence input")
        }
        let resident=fleet.bytes+pickupResident
        let load=fleet.bytes+pickupLoad
        let frame=resident+pickupCPU+diagnosticFrame
        return .init(existingFamilyMask:fleet.mask,fleetResidentBytes:fleet.bytes,
                     pickupResidentBytes:pickupResident,combinedResidentBytes:resident,
                     pickupLoadReservation:pickupLoad,combinedLoadPeak:load,pickupCPUBytes:pickupCPU,
                     diagnosticFrameBytes:diagnosticFrame,combinedFramePeak:frame,
                     minimumLogicalAllowance:Swift.max(load,frame))
    }
}


/// Bounded read-only bundle index shared by the production Metal loader
/// and the portable real-asset regression. No permission to admit pickup.
enum V15RoadPackInventory {
    enum Fault:Error{case invalid(String)}
    struct File:Decodable {
        let path,sha256:String
        let bytes:Int
    }
    struct Row:Decodable {
        let family:UInt32
        let asset:String
        let lod:Int
        let sourceSHA256:String
        let index,geometry,textureManifest:File
    }
    struct Receipt:Decodable {
        let schema,conversionRun,bindingRun:Int
        let sourceCommit:String
        let producerCommit,recipeSHA256,sourceLockSHA256:String?
        let rows:[Row]
    }
    static let sourcePins:[UInt32:(String,String)]=[
        1:("electric-gt","0a6ae1eb931161d7310bfaebaa1bab22948d28a3cdcdbb162e9917946440b837"),
        2:("muscle-car","b6be8eecc7b9ca2984af4d3393955e74fc2a9ed98f9ac6201a57eab9f2d9da39"),
        3:("supercar","9278523285d0eca3f14025ed2ca4108474803313ff90dfbf7ce63a3c2c8cf5e1"),
        4:("formula-car","a5afc0c2888a2a1f9f6b9324448362896157172e1c6f2b9fb3c57e00425818ed")
    ]

    static var qualifiedMask:UInt32{sourcePins.keys.reduce(0){$0 | (1<<$1)}}
    static func require(_ value:Bool,_ label:String)throws{
        if !value{throw Fault.invalid(label)}
    }
    static func directory(_ url:URL)throws{
        let info=try url.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey])
        try require(info.isDirectory==true && info.isSymbolicLink != true,"road directory identity")
    }
    static func regular(_ url:URL,cap:Int,expected:Int?=nil)throws->Int{
        let meta=try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
        guard meta.isRegularFile==true,meta.isSymbolicLink != true,
              let bytes=meta.fileSize,bytes>0,bytes<=cap else{
            throw Fault.invalid("road file extent")
        }
        try require(expected.map{$0==bytes} ?? true,"road receipt extent")
        return bytes
    }
    static func hex(_ hash:String)->Bool{
        hash.utf8.count==64 && hash.utf8.allSatisfy{(48...57).contains($0)||(97...102).contains($0)}
    }
    static func read(_ root:URL,_ file:File,expected:String,cap:Int,digest:(Data)->String)throws->Data{
        try require(file.path==expected && hex(file.sha256),"road file identity")
        let url=root.appendingPathComponent(expected)
        _ = try regular(url,cap:cap,expected:file.bytes)
        let data=try Data(contentsOf:url,options:.mappedIfSafe)
        try require(data.count==file.bytes && digest(data)==file.sha256,"road file digest")
        return data
    }
    /// Check the complete inventory, including nonselected families, before
    /// any Metal resources are created. Payload verification remains per
    /// selected model when it is actually read; texture hashes are checked
    /// by the existing GPU upload reader.
    static func inspect(root:URL,digest:(Data)->String)throws->Receipt{
        try directory(root)
        let receiptURL=root.appendingPathComponent("ROAD_RUNTIME.json")
        let receiptBytes=try regular(receiptURL,cap:32*1024)
        let raw=try Data(contentsOf:receiptURL)
        try require(raw.count==receiptBytes,"road receipt read extent")
        let receipt=try JSONDecoder().decode(Receipt.self,from:raw)
        try require(receipt.sourceCommit=="9687180c5d3c71562059e5bb9ef8c6aff6a208ec","road receipt source")
        let expected:Set<UInt32>
        if receipt.schema==2{
            // The build pipeline checks the same-run artifact ID, archive
            // digest, exact producer commit and recipe. At runtime, retain
            // the fixed source lock / family pins and strict inventory.
            let producer=receipt.producerCommit ?? ""
            try require(receipt.bindingRun>0 && receipt.bindingRun<9007199254740992 &&
                        receipt.bindingRun==receipt.conversionRun &&
                        ![48207647807,48309739251,48962103468].contains(receipt.bindingRun) &&
                        producer.utf8.count==40 &&
                        producer.utf8.allSatisfy{(48...57).contains($0)||(97...102).contains($0)} &&
                        hex(receipt.recipeSHA256 ?? "") &&
                        receipt.sourceLockSHA256=="13e9197930591d0ad6c9d60b09209c10015c346e5536b1956904b577bf9548d5",
                        "rebuilt road provenance")
            expected=Set(sourcePins.keys)
        }else{
            try require(receipt.schema==1 && receipt.conversionRun==48207647807,"road receipt provenance")
            switch receipt.bindingRun{
            case 48309739251:expected=[1,4]
            case 48962103468:expected=Set(sourcePins.keys)
            default:throw Fault.invalid("road binding run")
            }
        }
        try require(receipt.rows.count==expected.count && Set(receipt.rows.map(\.family))==expected,"road family census")
        let gpu=root.appendingPathComponent("GPU",isDirectory:true)
        try directory(gpu)
        var rootNames=Set(["ROAD_RUNTIME.json","GPU"])
        var textures=[String:(Int,String)]()
        var bytes=receiptBytes
        for row in receipt.rows{
            guard let (asset,pin)=sourcePins[row.family] else{throw Fault.invalid("road family")}
            try require(row.asset==asset && row.lod==2 && row.sourceSHA256==pin,"road source identity")
            rootNames.insert(asset)
            let family=root.appendingPathComponent(asset,isDirectory:true)
            try directory(family)
            try require(Set(try FileManager.default.contentsOfDirectory(atPath:family.path)) ==
                        Set(["lod2.json","lod2.meshbin","GPU_TEXTURE_MANIFEST.json"]),"road family inventory")
            for (file,name,cap) in [(row.index,"lod2.json",512*1024),
                                   (row.geometry,"lod2.meshbin",V15RoadResidency.variantLimit),
                                   (row.textureManifest,"GPU_TEXTURE_MANIFEST.json",128*1024)]{
                try require(file.path==asset+"/"+name && hex(file.sha256),"road member receipt")
                bytes+=try regular(family.appendingPathComponent(name),cap:cap,expected:file.bytes)
            }
            let data=try read(root,row.textureManifest,expected:asset+"/GPU_TEXTURE_MANIFEST.json",cap:128*1024,digest:digest)
            let manifest=try JSONDecoder().decode(V14GPUTexture.Manifest.self,from:data)
            try V14GPUTexture.validate(manifest)
            for entry in manifest.textures{
                try require(hex(entry.sourceSHA256) && hex(entry.sha256) &&
                            entry.path==entry.sourceSHA256+".gpu","road texture identity")
                if let prior=textures[entry.path]{
                    try require(prior.0==entry.bytes && prior.1==entry.sha256,"road shared texture conflict")
                }else{
                    bytes+=try regular(gpu.appendingPathComponent(entry.path),cap:V15RoadResidency.fleetLimit,expected:entry.bytes)
                    textures[entry.path]=(entry.bytes,entry.sha256)
                }
                try require(bytes<=V15RoadResidency.fleetLimit,"road bundle extent")
            }
        }
        let actualRoot=Set(try FileManager.default.contentsOfDirectory(atPath:root.path))
        let actualGPU=Set(try FileManager.default.contentsOfDirectory(atPath:gpu.path))
        try require(actualRoot==rootNames && actualGPU==Set(textures.keys) &&
                    bytes<=V15RoadResidency.fleetLimit,"exact road bundle inventory")
        return receipt
    }
}


/// Separate experimental simulator capability, never included in the
/// default road pack. Exact policy is resolved before configuring traffic.
enum V15PickupTrialPolicy {
    static let argument="--nyc-v15-pickup-trial"
    static let bit:UInt32=32
    static let legacyMask:UInt32=30
    static let completeMask:UInt32=62
    static let folder="V15PickupReview"
    static let maxCombinedResident=24*1024*1024
    static let maxCombinedLoad=48*1024*1024
    static let exactLegacyResident=2_503_400

    enum Fault:Error,Equatable {
        case unsupportedPlatform
        case invalidMask
        case incompleteFleet
        case invalidEvidence
        case budget
    }
    struct Request:Equatable {
        let mask:UInt32
        let requiresExactMask:Bool
        let pickupRequested:Bool
        var legacyRequest:UInt32{mask & legacyMask}
    }
    /// Existing checkpoint identities never change because of a launch flag.
    /// A fresh explicitly requested trial must load all five renderers.
    static func request(savedMask:UInt32?,flag:Bool,simulator:Bool)throws->Request{
        if let savedMask {
            guard savedMask & ~completeMask == 0 else{throw Fault.invalidMask}
            if savedMask & bit != 0{
                guard savedMask==completeMask else{throw Fault.incompleteFleet}
                guard flag && simulator else{throw Fault.unsupportedPlatform}
            }
            return .init(mask:savedMask,requiresExactMask:true,
                         pickupRequested:savedMask & bit != 0)
        }
        if flag{
            guard simulator else{throw Fault.unsupportedPlatform}
            return .init(mask:completeMask,requiresExactMask:true,pickupRequested:true)
        }
        return .init(mask:legacyMask,requiresExactMask:false,pickupRequested:false)
    }
    /// Exact current candidate and all four original renderers. This is
    /// a bounded local diagnostic cap, not an increase of the 8 MiB
    /// production pack or an assertion about physical GPU allocation.
    static func validate(fleet:FleetCensus,pickupResident:Int,pickupLoad:Int)throws->Int{
        guard fleet.mask==legacyMask && fleet.bytes==exactLegacyResident else{
            throw Fault.incompleteFleet
        }
        guard pickupResident==V15PickupReviewPack.residentBytes &&
              pickupLoad==V15PickupReviewPack.loadReservation else{
            throw Fault.invalidEvidence
        }
        let combined=fleet.bytes+pickupResident
        guard combined<=maxCombinedResident &&
              fleet.bytes+pickupLoad<=maxCombinedLoad else{throw Fault.budget}
        return combined
    }
    struct FleetCensus:Equatable{
        let mask:UInt32
        let bytes:Int
    }
    static func resolved(_ request:Request,loadedMask:UInt32)throws->UInt32{
        guard loadedMask & ~request.mask == 0 else{throw Fault.invalidMask}
        if request.requiresExactMask && loadedMask != request.mask{
            throw Fault.incompleteFleet
        }
        return loadedMask
    }
}
