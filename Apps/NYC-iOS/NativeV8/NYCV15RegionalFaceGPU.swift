#if canImport(Metal)
import Foundation
import Metal

/// The primary renderer may consume this visual-only resource with its
/// existing face-constant vertex shaders. No synthetic native receipt or
/// collision authority is constructed from the candidate contact census.
final class V15RegionalFaceGPU {
    enum Invalid:Error{case identity,budget,allocation}
    let receipt:V15RegionalFacePack.Receipt
    let pages:[V15FaceRoadGPU.Page]
    let materials:[V11MaterialDescriptor]
    let allocatedBytes:Int
    var id:V8CellID{.init(x:Int32(receipt.key.x),z:Int32(receipt.key.z))}
    /// Reserve the entire staged cell including page decode workspace.
    /// Existing GPU ownership must remain charged by the caller until
    /// publication and completion of its retirement fence.
    init(pack:V15RegionalFacePack,key:V15RegionalFacePack.Key,
         device:MTLDevice,limit:Int,reserve:(Int)->(() -> Void)?)throws{
        guard let expected=pack.receipt(key),limit>0 else{throw Invalid.identity}
        // Four independent buffers per page; conservatively reserve a
        // full 64 KiB alignment allowance for each one.
        let gpuAllowance=expected.renderBytes+expected.pageCount*4*65536
        guard gpuAllowance<=limit,expected.requestBytes<=limit-gpuAllowance,
              let release=reserve(gpuAllowance+expected.requestBytes) else{throw Invalid.budget}
        defer{release()}
        var result=[V15FaceRoadGPU.Page](),allocated=0
        func upload(_ bytes:Data)throws->MTLBuffer{
            guard !bytes.isEmpty,let buffer=bytes.withUnsafeBytes({p -> MTLBuffer? in
                guard let address=p.baseAddress else{return nil}
                return device.makeBuffer(bytes:address,length:p.count,options:.storageModeShared)
            }),buffer.length==bytes.count else{throw Invalid.allocation}
            return buffer
        }
        let verified=try pack.stream(key,budget:expected.requestBytes){p in
            let page=try V15FaceRoadGPU.Page(vertices:upload(p.vertices),indices:upload(p.indices),
                faces:upload(p.faces),materials:upload(p.materials),triangles:p.triangles)
            guard page.allocatedBytes<=gpuAllowance-allocated else{throw Invalid.budget}
            allocated+=page.allocatedBytes;result.append(page)
        }
        guard verified==expected,result.count==expected.pageCount,
              result.reduce(0,{$0+$1.triangles})==expected.triangles,
              allocated<=gpuAllowance else{throw Invalid.identity}
        receipt=expected;pages=result;materials=pack.materialTable;allocatedBytes=allocated
    }
}
#endif
