import Foundation
import CryptoKit
import Metal

/// First authored interior model, backed by the offline environment pack.
/// No runtime decompression, download, or collision expansion.
final class V14CafeCounter {
    private struct Model:Decodable{
        struct Geometry:Decodable{let path,sha256:String;let stride,vertices,bytes:Int}
        struct Part:Decodable{let firstVertex,vertexCount:Int;let material:Int?}
        struct Image:Decodable{let index:Int;let sha256,mime:String}
        let schema,lod:Int;let id:String;let geometry:Geometry;let parts:[Part];let images:[Image]
    }
    let mesh:MTLBuffer
    let vertices:Int
    let maps:[MTLTexture]
    let sizes:[Int]
    var resources:[V12ResourceAuthority.TrackedGPUResource]{
        [.init(object:mesh as AnyObject,bytes:mesh.length)]+zip(maps,sizes).map{.init(object:$0.0 as AnyObject,bytes:max($0.0.allocatedSize,$0.1))}
    }
    private static func hash(_ b:Data)->String{SHA256.hash(data:b).map{String(format:"%02x",$0)}.joined()}
    private static func read(_ url:URL,cap:Int)throws->Data{
        let v=try url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey])
        guard let n=v.fileSize,n>0,n<=cap,v.isRegularFile==true,v.isSymbolicLink != true else{throw V8PackError.invalid("environment file")}
        let b=try Data(contentsOf:url,options:.mappedIfSafe)
        guard b.count==n else{throw V8PackError.invalid("environment length")};return b
    }
    init(device:MTLDevice,world:URL)throws{
        let root=world.appendingPathComponent("V14Environment",isDirectory:true)
        let folder=root.appendingPathComponent("coffee-bar-counter/lod0",isDirectory:true)
        let info=try Self.read(folder.appendingPathComponent("MODEL.json"),cap:128*1024)
        guard Self.hash(info)=="39bf2fc857c0393a67321397a8fa91f1d507b18de244c34b4fc880001d98a9f9" else{throw V8PackError.invalid("coffee source manifest")}
        let m=try JSONDecoder().decode(Model.self,from:info),g=m.geometry
        guard m.schema==1,m.lod==0,m.id=="coffee-bar-counter",g.path=="geometry.meshbin",g.stride==32,g.vertices==5916,g.bytes==g.vertices*32,
              m.parts.count==1,m.parts[0].firstVertex==0,m.parts[0].vertexCount==g.vertices,m.parts[0].material==0,m.images.count==3 else{throw V8PackError.invalid("coffee geometry ABI")}
        let data=try Self.read(folder.appendingPathComponent(g.path),cap:256*1024)
        guard data.count==g.bytes,Self.hash(data)==g.sha256 else{throw V8PackError.invalid("coffee geometry hash")}
        let valid=data.withUnsafeBytes{raw -> Bool in
            for i in 0..<g.vertices{
                let v=(0..<8).map{raw.loadUnaligned(fromByteOffset:i*32+$0*4,as:Float.self)}
                guard v.allSatisfy({$0.isFinite}),abs(v[0])<=0.601,v[1]>=(-0.001),v[1]<=0.958,abs(v[2])<=0.386 else{return false}
            }
            return true
        }
        guard valid,let buffer=data.withUnsafeBytes({raw -> MTLBuffer? in
            guard let base=raw.baseAddress else{return nil}
            return device.makeBuffer(bytes:base,length:data.count,options:.storageModeShared)
        }) else{throw V8PackError.invalid("coffee mesh")}
        let gpu=root.appendingPathComponent("GPU",isDirectory:true)
        let catalogue=try JSONDecoder().decode(V14GPUTexture.Manifest.self,from:Self.read(gpu.appendingPathComponent("GPU_TEXTURE_MANIFEST.json"),cap:2*1024*1024))
        try V14GPUTexture.validate(catalogue)
        // Original glTF binding: texture 0 -> image 2 (color), texture 1
        // -> image 0 (normal), texture 2 -> image 1 (metal/rough/AO).
        let hashes=["0850e31aa6f9f50d455ca100c7f83d50712623e5a8944c5e2287d5f0b6019e5b",
                    "67e4b4272bb39adb3a444ccf2e21e29aef4ff8423a13350fc6059c5e7c7f82ff",
                    "060d1c8e5ec42977a078242f926e0e6dbd6fe5835e64406466dae3f729585ce1"]
        var textures=[MTLTexture](),bytes=[Int](),total=buffer.length
        for (i,hash) in hashes.enumerated(){
            guard m.images.contains(where:{$0.sha256==hash && $0.mime=="image/ktx2"}),let entry=catalogue.textures.first(where:{$0.sourceSHA256==hash}) else{throw V8PackError.invalid("coffee texture binding")}
            let t=try V14GPUTexture.makeTexture(root:gpu,entry:entry,device:device,sRGB:i==0,byteBudget:24*1024*1024-total)
            let size=max(t.allocatedSize,entry.bytes);total+=size
            guard total<=24*1024*1024 else{throw V8PackError.invalid("coffee resident cap")}
            textures.append(t);bytes.append(entry.bytes)
        }
        mesh=buffer;vertices=g.vertices;maps=textures;sizes=bytes
    }
    func draw(encoder:MTLRenderCommandEncoder,pipeline:MTLRenderPipelineState,params:SIMD4<Float>,mode:SIMD4<Float>){
        var u=params,m=mode,placement=SIMD4<Float>(-2.7,0,-2,1)
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBuffer(mesh,offset:0,index:0)
        encoder.setVertexBytes(&u,length:16,index:1);encoder.setVertexBytes(&placement,length:16,index:2);encoder.setVertexBytes(&m,length:16,index:3)
        for i in 0..<3{encoder.setFragmentTexture(maps[i],index:i)}
        encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:vertices)
    }
}
