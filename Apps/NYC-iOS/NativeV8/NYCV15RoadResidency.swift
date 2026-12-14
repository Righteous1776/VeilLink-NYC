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
