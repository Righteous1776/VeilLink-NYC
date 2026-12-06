import Foundation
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
print("V14 native GPU texture layout validation PASS")
