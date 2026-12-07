import Foundation
#if canImport(Metal) && canImport(CryptoKit)
import Metal
import CryptoKit
#endif
let key=String(repeating:"a",count:64)
let digest=String(repeating:"b",count:64)
func entry(format:String="astc4x4",path:String?=nil,bytes:Int=80,mips:[V14GPUTexture.Level]?=nil)->V14GPUTexture.Entry{
    .init(sourceSHA256:key,path:path ?? key+".gpu",sha256:digest,format:format,transfer:"sRGB",bytes:bytes,width:8,height:8,hasAlpha:true,mips:mips ?? [.init(level:0,width:8,height:8,offset:0,bytes:64,bytesPerRow:32),.init(level:1,width:4,height:4,offset:64,bytes:16,bytesPerRow:16)])
}
func reject(_ name:String,_ body:()throws->Void){
    do{try body();fatalError("accepted "+name)}catch{print("reject "+name)}
}
try V14GPUTexture.validate(entry())
try V14GPUTexture.validate(entry(format:"etc2rgba8"))
reject("unsafe path"){try V14GPUTexture.validate(entry(path:"../x"))}
reject("invalid format"){try V14GPUTexture.validate(entry(format:"rgba32"))}
reject("truncated bytes"){try V14GPUTexture.validate(entry(bytes:79))}
reject("overlap"){try V14GPUTexture.validate(entry(mips:[.init(level:0,width:8,height:8,offset:0,bytes:64,bytesPerRow:32),.init(level:1,width:4,height:4,offset:60,bytes:16,bytesPerRow:16)]))}
reject("duplicate texture"){try V14GPUTexture.validate(.init(schema:"nyc-gpu-textures.v1",status:"offline_transcoded_not_device_uploaded",textures:[entry(),entry()]))}
for (width,height) in [(4096,4096),(2048,1024),(1023,257),(4,3),(1,1)]{
    var mips=[V14GPUTexture.Level](),offset=0,w=width,h=height,level=0
    while true{
        let row=((w+3)/4)*16,bytes=row*((h+3)/4)
        mips.append(.init(level:level,width:w,height:h,offset:offset,bytes:bytes,bytesPerRow:row));offset+=bytes
        if w==1 && h==1{break};w=max(1,w/2);h=max(1,h/2);level+=1
    }
    let e=V14GPUTexture.Entry(sourceSHA256:key,path:key+".gpu",sha256:digest,format:"etc2rgba8",transfer:"linear",bytes:offset,width:width,height:height,hasAlpha:true,mips:mips)
    for m in mips{
        let l=try V14GPUTexture.mipBlitLayout(m)
        precondition(l.rows==(m.height+3)/4 && l.sourceBytesPerRow==m.bytesPerRow && l.bytesPerRow%256==0 && l.bytesPerRow>=m.bytesPerRow && l.bytesPerImage==l.rows*l.bytesPerRow && l.bytesPerImage<=16*1024*1024)
    }
    let slices=try V14GPUTexture.uploadSlices(e)
    var cursor=0
    for s in slices{
        let m=mips[s.level]
        precondition(s.offset==cursor && s.bytes<=V14GPUTexture.uploadSliceBudget && s.y%4==0 && s.width==m.width && s.y+s.height<=m.height)
        precondition(s.height%4==0 || s.y+s.height==m.height)
        precondition(s.bytes==s.bytesPerRow*((s.height+3)/4))
        cursor+=s.bytes
    }
    precondition(cursor==e.bytes)
}
print("V14 native GPU texture layout, simulator full-mip blit and bounded stripe validation PASS")

#if canImport(Metal) && canImport(CryptoKit)
let etcLinear=try V14GPUTexture.metalFormat("etc2rgba8",sRGB:false)
let etcSRGB=try V14GPUTexture.metalFormat("etc2rgba8",sRGB:true)
let astcLinear=try V14GPUTexture.metalFormat("astc4x4",sRGB:false)
let astcSRGB=try V14GPUTexture.metalFormat("astc4x4",sRGB:true)
precondition(etcLinear.rawValue==178 && etcSRGB.rawValue==179)
precondition(astcLinear == .astc_4x4_ldr && astcSRGB == .astc_4x4_srgb)
reject("unknown Metal format"){_ = try V14GPUTexture.metalFormat("invalid",sRGB:false)}
print("V14_METAL_PIXEL_FORMAT_ABI PASS")
if CommandLine.arguments.count==2{
    let root=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
    let catalogue=try JSONDecoder().decode(V14GPUTexture.Manifest.self,from:Data(contentsOf:root.appendingPathComponent("GPU_TEXTURE_MANIFEST.json")))
    try V14GPUTexture.validate(catalogue)
    var peak=0,raw=0,stored=0
    for e in catalogue.textures{
        let url=root.appendingPathComponent(e.path)
        let file=try V14BlockFile(url:url,expected:e.bytes)
        var hash=SHA256()
        for s in try V14GPUTexture.uploadSlices(e){
            try autoreleasepool{
                let b=try file.read(offset:s.offset,count:s.bytes)
                hash.update(data:b);peak=max(peak,b.count)
            }
        }
        precondition(hash.finalize().map{String(format:"%02x",$0)}.joined()==e.sha256)
        raw+=e.bytes;stored+=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize!
    }
    precondition(catalogue.textures.count==93 && stored<raw && peak<=V14GPUTexture.uploadSliceBudget)
    print("V14_PACKED_GPU_STRIPES PASS \(catalogue.textures.count) raw=\(raw) stored=\(stored) peakSlice=\(peak)")
}
#endif
