import Foundation

/// Logical resource model for the isolated intact pickup diagnostic.
/// No production allowance, device allocation claim, or family admission.
struct V15PickupReviewBudget:Equatable{
    enum Fault:Error{case invalid}
    static let side=256
    static let rendererFallback=12
    static let cap=64*1024*1024
    let rendererBytes,modelCPUBytes,payloadBytes:Int
    let maxMipLogical,maxMipStaging,uploadScratchBytes:Int
    let colorBytes,depthBytes,shadowBytes,readbackBytes:Int
    var frameBytes:Int{colorBytes+depthBytes+shadowBytes+readbackBytes}
    // Full verified payload is conservatively charged during load even
    // though individual input files are mapped/read serially.
    var loadReservation:Int{rendererBytes+payloadBytes+uploadScratchBytes}
    var framePeak:Int{rendererBytes+modelCPUBytes+frameBytes}
    var modeledPeak:Int{max(loadReservation,framePeak)}
    init(plan:V14VehicleDrawPlan.Plan,manifest:V14GPUTexture.Manifest,indexBytes:Int,payloadBytes:Int)throws{
        try V14GPUTexture.validate(manifest)
        guard indexBytes>0,indexBytes<=1024*1024,
              payloadBytes>0,payloadBytes<=32*1024*1024,
              plan.geometryBytes>0,plan.geometryBytes<=8*1024*1024,
              plan.textureBytes>0,plan.textureBytes<=32*1024*1024 else{throw Fault.invalid}
        rendererBytes=plan.residentBytes+Self.rendererFallback
        modelCPUBytes=plan.geometryBytes+indexBytes
        self.payloadBytes=payloadBytes
        guard modelCPUBytes<=payloadBytes else{throw Fault.invalid}
        let hashes=Set(plan.bindings.map(\.hash))
        let entries=manifest.textures.filter{hashes.contains($0.sourceSHA256)}
        guard !entries.isEmpty,Set(entries.map(\.sourceSHA256))==hashes else{throw Fault.invalid}
        var logical=0,staging=0,scratch=0
        for entry in entries{
            for mip in entry.mips{
                let layout=try V14GPUTexture.mipBlitLayout(mip)
                logical=max(logical,mip.bytes)
                staging=max(staging,layout.bytesPerImage)
                scratch=max(scratch,mip.bytes+layout.bytesPerImage)
            }
        }
        maxMipLogical=logical;maxMipStaging=staging;uploadScratchBytes=scratch
        let pixels=Self.side*Self.side
        colorBytes=pixels*8;depthBytes=pixels*4;shadowBytes=pixels*4;readbackBytes=pixels*8
        guard rendererBytes<=32*1024*1024,modeledPeak<=Self.cap else{throw Fault.invalid}
    }
    func fits(allowance:Int)->Bool{allowance>=modeledPeak}
}
