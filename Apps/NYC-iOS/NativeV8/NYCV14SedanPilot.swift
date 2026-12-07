import Foundation
#if canImport(Metal) && canImport(CryptoKit)
import Metal
import simd

/// Opt-in, one-vehicle pilot; the default world continues to use legacy assets.
enum V14SedanPilot {
    static let argument="--nyc-v14-sedan-pilot"
    static let cockpitArgument="--nyc-v14-sedan-cockpit-pilot"
    static let budget=8*1024*1024
    static let expectedIndexHash="f7d39ac134957e03adadb0b75c6b8bcf55a8699c5299b52d403e2aa55454deed"
    private static let textureJSON="""
{"schema":"nyc-gpu-textures.v1","status":"offline_transcoded_not_device_uploaded","textures":[{"sourceSHA256":"65e0cfaa679fef381d9a191e6a3662ef1d26304790402b971a14a5ef8fc12c18","sourceBytes":12259,"path":"65e0cfaa679fef381d9a191e6a3662ef1d26304790402b971a14a5ef8fc12c18.gpu","sha256":"2dab605c03c90039b0afca92ac5b8942b8b0ec0dc7c3ed28a38af629c6121c7e","bytes":349584,"format":"astc4x4","transfer":"linear","width":256,"height":1024,"hasAlpha":false,"mips":[{"level":0,"width":256,"height":1024,"offset":0,"bytes":262144,"bytesPerRow":1024},{"level":1,"width":128,"height":512,"offset":262144,"bytes":65536,"bytesPerRow":512},{"level":2,"width":64,"height":256,"offset":327680,"bytes":16384,"bytesPerRow":256},{"level":3,"width":32,"height":128,"offset":344064,"bytes":4096,"bytesPerRow":128},{"level":4,"width":16,"height":64,"offset":348160,"bytes":1024,"bytesPerRow":64},{"level":5,"width":8,"height":32,"offset":349184,"bytes":256,"bytesPerRow":32},{"level":6,"width":4,"height":16,"offset":349440,"bytes":64,"bytesPerRow":16},{"level":7,"width":2,"height":8,"offset":349504,"bytes":32,"bytesPerRow":16},{"level":8,"width":1,"height":4,"offset":349536,"bytes":16,"bytesPerRow":16},{"level":9,"width":1,"height":2,"offset":349552,"bytes":16,"bytesPerRow":16},{"level":10,"width":1,"height":1,"offset":349568,"bytes":16,"bytesPerRow":16}]},{"sourceSHA256":"0d2234860fec640bd923369583edaa226afbe475c471a8853733e33b1cb4854c","sourceBytes":319718,"path":"0d2234860fec640bd923369583edaa226afbe475c471a8853733e33b1cb4854c.gpu","sha256":"0aa0f9b4fe82f04bc5f41ea1108edb2a2d98a848bac075d6afdf1ef3e3028b4a","bytes":1398128,"format":"astc4x4","transfer":"linear","width":1024,"height":1024,"hasAlpha":false,"mips":[{"level":0,"width":1024,"height":1024,"offset":0,"bytes":1048576,"bytesPerRow":4096},{"level":1,"width":512,"height":512,"offset":1048576,"bytes":262144,"bytesPerRow":2048},{"level":2,"width":256,"height":256,"offset":1310720,"bytes":65536,"bytesPerRow":1024},{"level":3,"width":128,"height":128,"offset":1376256,"bytes":16384,"bytesPerRow":512},{"level":4,"width":64,"height":64,"offset":1392640,"bytes":4096,"bytesPerRow":256},{"level":5,"width":32,"height":32,"offset":1396736,"bytes":1024,"bytesPerRow":128},{"level":6,"width":16,"height":16,"offset":1397760,"bytes":256,"bytesPerRow":64},{"level":7,"width":8,"height":8,"offset":1398016,"bytes":64,"bytesPerRow":32},{"level":8,"width":4,"height":4,"offset":1398080,"bytes":16,"bytesPerRow":16},{"level":9,"width":2,"height":2,"offset":1398096,"bytes":16,"bytesPerRow":16},{"level":10,"width":1,"height":1,"offset":1398112,"bytes":16,"bytesPerRow":16}]},{"sourceSHA256":"bc3b272c8ba0cd621e26ae10610ea2cc990f41d0c96a9cef7446ef847a5b7937","sourceBytes":159797,"path":"bc3b272c8ba0cd621e26ae10610ea2cc990f41d0c96a9cef7446ef847a5b7937.gpu","sha256":"fdb78077f9b886bb786cd7bde30fd2b718eb04fddc917d651639a94f507f217e","bytes":1398128,"format":"astc4x4","transfer":"sRGB","width":1024,"height":1024,"hasAlpha":false,"mips":[{"level":0,"width":1024,"height":1024,"offset":0,"bytes":1048576,"bytesPerRow":4096},{"level":1,"width":512,"height":512,"offset":1048576,"bytes":262144,"bytesPerRow":2048},{"level":2,"width":256,"height":256,"offset":1310720,"bytes":65536,"bytesPerRow":1024},{"level":3,"width":128,"height":128,"offset":1376256,"bytes":16384,"bytesPerRow":512},{"level":4,"width":64,"height":64,"offset":1392640,"bytes":4096,"bytesPerRow":256},{"level":5,"width":32,"height":32,"offset":1396736,"bytes":1024,"bytesPerRow":128},{"level":6,"width":16,"height":16,"offset":1397760,"bytes":256,"bytesPerRow":64},{"level":7,"width":8,"height":8,"offset":1398016,"bytes":64,"bytesPerRow":32},{"level":8,"width":4,"height":4,"offset":1398080,"bytes":16,"bytesPerRow":16},{"level":9,"width":2,"height":2,"offset":1398096,"bytes":16,"bytesPerRow":16},{"level":10,"width":1,"height":1,"offset":1398112,"bytes":16,"bytesPerRow":16}]}]}
"""
    static func open(root:URL,device:MTLDevice,library:MTLLibrary,depth:MTLPixelFormat,reserve:((Int)->(() -> Void)?)?)throws->V14VehicleCandidateRenderer{
        guard let reserve,let finish=reserve(budget) else{throw V14VehicleDrawPlan.Fault.invalid("pilot admission")}
        defer{finish()}
        let candidate=try V14IndexedVehicle.open(root:root.appendingPathComponent("geometry",isDirectory:true),vehicle:"family-sedan",lod:1,expectedIndexHash:expectedIndexHash)
        let textures=try JSONDecoder().decode(V14GPUTexture.Manifest.self,from:Data(textureJSON.utf8))
        return try V14VehicleCandidateRenderer(device:device,library:library,color:.rgba16Float,depth:depth,candidate:candidate,textureRoot:root.appendingPathComponent("textures",isDirectory:true),textureManifest:textures,budget:budget-candidate.geometry.count)
    }
    static func pose(heading:Double,groundY:Double)->simd_float4x4{
        let a=Float.pi-Float(heading),c=cos(a),s=sin(a)
        return .init(columns:(SIMD4(c,0,-s,0),SIMD4(0,1,0,0),SIMD4(s,0,c,0),SIMD4(0,Float(groundY),0,1)))
    }
    static func eye(params:SIMD4<Float>,mode:SIMD4<Float>)->SIMD3<Float>{
        if V13SedanCamera.isSeat(mode){
            let seat=V13SedanCamera.offset(encoded:mode.x)
            return .init(seat.x,mode.y-mode.z,seat.y)
        }
        let d=max(mode.x>1.5 ? 1.5:2.5,mode.z)
        return .init(sin(params.w)*d,mode.y+(mode.x>1.5 ? max(1.8,d*0.4):max(2.8,d*0.5)),cos(params.w)*d)
    }
}
#endif
