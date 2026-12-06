import Foundation
import Metal
import CryptoKit

/// Original source spectrum: signed slopes, second moment and height.
final class V13WaterWave {
    private struct Manifest:Decodable {
        let schema,format,sha256,sourceSHA256:String
        let width,height,mips,bytes:Int
    }
    let texture:MTLTexture
    let bytes:Int
    init(device:MTLDevice,directory:URL)throws {
        let m=try JSONDecoder().decode(Manifest.self,from:Data(contentsOf:directory.appendingPathComponent("water-wave.index.json")))
        let count=(0..<9).reduce(0){$0+(256>>$1)*(256>>$1)*8}
        guard m.schema=="nyc-source-water-wave.v1",m.format=="rgba16float-le",
              m.width==256,m.height==256,m.mips==9,m.bytes==count,
              m.sourceSHA256.count==64,m.sourceSHA256.allSatisfy({"0123456789abcdef".contains($0)})
        else{throw V8PackError.invalid("Water wave manifest")}
        let url=directory.appendingPathComponent("water-wave.rgba16f")
        guard try url.resourceValues(forKeys:[.fileSizeKey]).fileSize==count else{throw V8PackError.invalid("Water wave length")}
        let data=try Data(contentsOf:url,options:.mappedIfSafe)
        guard data.count==count,SHA256.hash(data:data).map({String(format:"%02x",$0)}).joined()==m.sha256 else{throw V8PackError.invalid("Water wave checksum")}
        let d=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rgba16Float,width:256,height:256,mipmapped:true)
        d.storageMode = .shared;d.usage = .shaderRead
        guard let t=device.makeTexture(descriptor:d) else{throw V8PackError.invalid("Water wave allocation")}
        data.withUnsafeBytes{raw in
            guard let p=raw.baseAddress else{return}
            var offset=0
            for level in 0..<9{
                let w=256>>level
                t.replace(region:MTLRegionMake2D(0,0,w,w),mipmapLevel:level,withBytes:p.advanced(by:offset),bytesPerRow:w*8)
                offset+=w*w*8
            }
        }
        texture=t;bytes=count
    }
}
