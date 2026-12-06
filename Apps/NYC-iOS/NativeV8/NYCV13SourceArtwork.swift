import Foundation
import Metal
import CryptoKit

/// Immutable original-source artwork, uploaded once by the render owner.
/// Every slice has its own mip chain to prevent adjacent posters/plates bleeding.
final class V13SourceArtwork {
    private struct Entry:Decodable {
        let file:String
        let width,height,slices,mips,bytes:Int
        let sha256:String
    }
    private struct Manifest:Decodable {
        let schema:String
        let entries:[String:Entry]
        let sources:[String:String]
    }
    let billboards,plates,stores:MTLTexture
    let bytes:Int
    init(device:MTLDevice,directory:URL)throws {
        let manifest=try JSONDecoder().decode(Manifest.self,from:Data(contentsOf:directory.appendingPathComponent("source-artwork.index.json")))
        guard manifest.schema=="nyc-source-artwork.v1",Set(manifest.entries.keys)==Set(["billboards","plates","stores"]),
              Set(manifest.sources.keys)==Set(["tsl-materials.js","actor-models.js","buildings.js"]),
              manifest.sources.values.allSatisfy({$0.count==64 && $0.allSatisfy{"0123456789abcdef".contains($0)}})
        else{throw V8PackError.invalid("Source artwork manifest")}
        func load(_ name:String,_ w:Int,_ h:Int,_ slices:Int,_ mips:Int)throws->(MTLTexture,Int){
            guard let e=manifest.entries[name],e.file==name+".rgba",e.width==w,e.height==h,e.slices==slices,e.mips==mips else{
                throw V8PackError.invalid("Source artwork dimensions "+name)
            }
            let count=slices*(0..<mips).reduce(0){$0+max(1,w>>$1)*max(1,h>>$1)*4}
            let url=directory.appendingPathComponent(e.file)
            guard e.bytes==count,try url.resourceValues(forKeys:[.fileSizeKey]).fileSize==count else{
                throw V8PackError.invalid("Source artwork length "+name)
            }
            let data=try Data(contentsOf:url,options:.mappedIfSafe)
            guard data.count==count,SHA256.hash(data:data).map({String(format:"%02x",$0)}).joined()==e.sha256 else{
                throw V8PackError.invalid("Source artwork checksum "+name)
            }
            let d=MTLTextureDescriptor()
            d.textureType = .type2DArray
            d.pixelFormat = .rgba8Unorm_srgb
            d.width=w;d.height=h;d.arrayLength=slices;d.mipmapLevelCount=mips
            d.storageMode = .shared;d.usage = .shaderRead
            guard let texture=device.makeTexture(descriptor:d) else{throw V8PackError.invalid("Source artwork allocation "+name)}
            data.withUnsafeBytes{raw in
                guard let p=raw.baseAddress else{return}
                var offset=0
                for slice in 0..<slices {
                    for level in 0..<mips {
                        let x=max(1,w>>level),y=max(1,h>>level),size=x*y*4
                        texture.replace(region:MTLRegionMake2D(0,0,x,y),mipmapLevel:level,slice:slice,
                                        withBytes:p.advanced(by:offset),bytesPerRow:x*4,bytesPerImage:size)
                        offset+=size
                    }
                }
            }
            return (texture,count)
        }
        let a=try load("billboards",512,256,6,10),b=try load("plates",128,64,4,8)
        let c=try load("stores",512,96,5,10)
        billboards=a.0;plates=b.0;stores=c.0;bytes=a.1+b.1+c.1
    }
}
