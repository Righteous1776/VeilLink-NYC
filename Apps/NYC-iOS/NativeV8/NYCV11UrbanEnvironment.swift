import Foundation
import Metal
import CryptoKit

/// Original offline land-use mask; channels are data, not sRGB colors.
final class V11UrbanEnvironment {
    struct Metadata:Decodable {
        let schema:String
        let width,height,bytes:Int
        let minX,maxX,minZ,maxZ:Double
        let sha256:String
        let coverage:[Int]
    }
    let landUse:MTLTexture
    let available:Bool
    var bytes:Int{landUse.width*landUse.height*4}
    init(device:MTLDevice,directory:URL)throws{
        let index=directory.appendingPathComponent("world-land-use.index.json"),raw=directory.appendingPathComponent("world-land-use.rgba")
        let hasIndex=FileManager.default.fileExists(atPath:index.path),hasRaw=FileManager.default.fileExists(atPath:raw.path)
        guard hasIndex==hasRaw else{throw V8PackError.invalid("Incomplete land-use assets")}
        let width:Int,height:Int,data:Data
        if hasIndex{
            let size=try index.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? -1
            guard size>0,size<=4096 else{throw V8PackError.invalid("Land-use metadata size")}
            let m=try JSONDecoder().decode(Metadata.self,from:Data(contentsOf:index))
            let actual=try raw.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? -1
            guard m.schema=="nyc-land-use.v1",m.width==1024,m.height==1664,m.bytes==1024*1664*4,m.bytes==actual,
                  m.minX == -14000,m.maxX==18000,m.minZ == -24000,m.maxZ==28000,
                  m.coverage.count==4,m.coverage.allSatisfy({$0>0 && $0<=1024*1664})
            else{throw V8PackError.invalid("Invalid land-use metadata")}
            data=try Data(contentsOf:raw,options:.mappedIfSafe)
            guard SHA256.hash(data:data).map({String(format:"%02x",$0)}).joined()==m.sha256 else{throw V8PackError.invalid("Land-use checksum")}
            width=m.width;height=m.height;available=true
        }else{width=1;height=1;data=Data(repeating:0,count:4);available=false}
        let desc=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rgba8Unorm,width:width,height:height,mipmapped:false)
        desc.storageMode = .shared;desc.usage = .shaderRead
        guard let tex=device.makeTexture(descriptor:desc) else{throw V8PackError.invalid("Land-use GPU allocation")}
        data.withUnsafeBytes{(ptr:UnsafeRawBufferPointer) in
            if let base=ptr.baseAddress{tex.replace(region:MTLRegionMake2D(0,0,width,height),mipmapLevel:0,withBytes:base,bytesPerRow:width*4)}
        }
        landUse=tex
    }
}
