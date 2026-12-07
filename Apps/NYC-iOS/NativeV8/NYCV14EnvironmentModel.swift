import Foundation
import CryptoKit
import Metal

/// Source-pinned complete interior model. Original primitive ranges and
/// material roles remain intact, including non-atlas emissive/glass parts.
final class V14InteriorAsset {
    enum Kind:String,Hashable{
        case apartment="apartment-room",hall="ticket-hall",lift="hotel-corridor-lift-lobby",coffee="coffee-bar-counter"
        var pin:String{
            switch self{
            case .apartment:return "12cd553e2d6e3014a028b00739b5d3434721fd8abe55791dce3515ac24f59e0c"
            case .hall:return "444e5ddc6c39eac5725855908ed8d042b0f9bd9675ffb60221ec1fff8dd046ed"
            case .lift:return "593284f8dd04da8b500b0af39bf09ad0c0db24a43653497db44938ab8afcf8cb"
            case .coffee:return "39bf2fc857c0393a67321397a8fa91f1d507b18de244c34b4fc880001d98a9f9"
            }
        }
        var vertices:Int{switch self{case .apartment:return 52452;case .hall:return 27324;case .lift:return 7146;case .coffee:return 5916}}
        var parts:Int{switch self{case .apartment:return 17;case .hall:return 32;case .lift:return 6;case .coffee:return 1}}
        var bounds:[[Float]]{
            switch self{
            case .apartment:return [[-3.105,-0.201,-2.166],[3.105,2.806,2.001]]
            case .hall:return [[-10.301,-0.302,-6.302],[11.021,4.902,8.002]]
            case .lift:return [[-2.401,-0.001,-1.486],[2.401,2.602,0.157]]
            case .coffee:return [[-0.601,-0.001,-0.386],[0.601,0.958,0.386]]
            }
        }
        static func choose(_ room:V13InteriorRoom,layout:Int?)->Self?{
            if room == .cafe{return .coffee}
            guard layout==14 else{return nil}
            switch room{case .lobby:return .lift;case .gallery:return .apartment;case .concourse:return .hall;default:return nil}
        }
    }
    private struct Model:Decodable{
        struct Geometry:Decodable{let path,sha256:String;let stride,vertices,bytes:Int}
        struct Part:Decodable{let firstVertex,vertexCount:Int;let material:Int?}
        struct Image:Decodable{let index:Int;let sha256,mime:String}
        let schema,lod:Int;let id:String;let geometry:Geometry;let parts:[Part];let images:[Image]
    }
    private struct Surface{
        let color:SIMD4<Float>,parameters:SIMD4<Float>,emission:SIMD4<Float>
        var transparent:Bool{parameters.w>0.5}
    }
    let kind:Kind,mesh:MTLBuffer,vertices:Int
    private let parts:[Model.Part],surfaces:[Surface],maps:[MTLTexture],sizes:[Int]
    var resources:[V12ResourceAuthority.TrackedGPUResource]{
        [.init(object:mesh as AnyObject,bytes:mesh.length)]+zip(maps,sizes).map{.init(object:$0.0 as AnyObject,bytes:max($0.0.allocatedSize,$0.1))}
    }
    private static func hash(_ b:Data)->String{SHA256.hash(data:b).map{String(format:"%02x",$0)}.joined()}
    private static func read(_ url:URL,cap:Int)throws->Data{
        let v=try url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey])
        guard let n=v.fileSize,n>0,n<=cap,v.isRegularFile==true,v.isSymbolicLink != true else{throw V8PackError.invalid("interior file")}
        let b=try Data(contentsOf:url,options:.mappedIfSafe)
        guard b.count==n else{throw V8PackError.invalid("interior length")};return b
    }
    init(device:MTLDevice,world:URL,kind:Kind)throws{
        self.kind=kind
        let root=world.appendingPathComponent("V14Environment",isDirectory:true)
        let folder=root.appendingPathComponent(kind.rawValue+"/lod0",isDirectory:true)
        let info=try Self.read(folder.appendingPathComponent("MODEL.json"),cap:256*1024)
        guard Self.hash(info)==kind.pin else{throw V8PackError.invalid("interior source manifest")}
        let m=try JSONDecoder().decode(Model.self,from:info),g=m.geometry
        guard m.schema==1,m.lod==0,m.id==kind.rawValue,g.path=="geometry.meshbin",g.stride==32,g.vertices==kind.vertices,g.bytes==g.vertices*32,
              m.parts.count==kind.parts,m.images.count==3 else{throw V8PackError.invalid("interior geometry ABI")}
        guard let doc=try JSONSerialization.jsonObject(with:info) as? [String:Any],
              let materials=doc["materials"] as? [[String:Any]],!materials.isEmpty,materials.count<=16,
              let tex=doc["textures"] as? [[String:Any]],tex.count==3 else{throw V8PackError.invalid("interior materials")}
        var cursor=0
        for part in m.parts{
            guard part.firstVertex==cursor,part.vertexCount>0,part.vertexCount%3==0,let i=part.material,materials.indices.contains(i) else{throw V8PackError.invalid("interior parts")}
            cursor+=part.vertexCount
        }
        guard cursor==g.vertices else{throw V8PackError.invalid("interior coverage")}
        let data=try Self.read(folder.appendingPathComponent(g.path),cap:4*1024*1024)
        guard data.count==g.bytes,Self.hash(data)==g.sha256 else{throw V8PackError.invalid("interior geometry hash")}
        let bounds=kind.bounds
        let valid=data.withUnsafeBytes{raw -> Bool in
            for i in 0..<g.vertices{
                let v=(0..<8).map{raw.loadUnaligned(fromByteOffset:i*32+$0*4,as:Float.self)}
                guard v.allSatisfy({$0.isFinite}),(0..<3).allSatisfy({v[$0]>=bounds[0][$0] && v[$0]<=bounds[1][$0]}) else{return false}
            }
            return true
        }
        guard valid,let buffer=data.withUnsafeBytes({raw -> MTLBuffer? in
            guard let base=raw.baseAddress else{return nil}
            return device.makeBuffer(bytes:base,length:data.count,options:.storageModeShared)
        }) else{throw V8PackError.invalid("interior mesh")}
        func texture(_ info:Any?)throws->String{
            guard let ref=info as? [String:Any],let i=ref["index"] as? Int,tex.indices.contains(i),
                  (ref["texCoord"] as? Int ?? 0)==0,
                  let ext=(tex[i]["extensions"] as? [String:Any])?["KHR_texture_basisu"] as? [String:Any],
                  let image=ext["source"] as? Int,let source=m.images.first(where:{$0.index==image && $0.mime=="image/ktx2"}) else{throw V8PackError.invalid("interior texture role")}
            return source.sha256
        }
        guard let base=materials[0]["pbrMetallicRoughness"] as? [String:Any] else{throw V8PackError.invalid("interior atlas")}
        let hashes=try [texture(base["baseColorTexture"]),texture(materials[0]["normalTexture"]),texture(base["metallicRoughnessTexture"])]
        var surfaceList=[Surface]()
        for (i,mat) in materials.enumerated(){
            let pbr=mat["pbrMetallicRoughness"] as? [String:Any] ?? [:]
            let color=pbr["baseColorFactor"] as? [Float] ?? [1,1,1,1]
            let emission=mat["emissiveFactor"] as? [Float] ?? [0,0,0]
            let extensions=mat["extensions"] as? [String:Any] ?? [:]
            let strength=(extensions["KHR_materials_emissive_strength"] as? [String:Any])?["emissiveStrength"] as? Float ?? 1
            let transmission=(extensions["KHR_materials_transmission"] as? [String:Any])?["transmissionFactor"] as? Float ?? 0
            let rough=pbr["roughnessFactor"] as? Float ?? 1,metal=pbr["metallicFactor"] as? Float ?? 1
            guard color.count==4,emission.count==3,(color+emission+[strength,transmission,rough,metal]).allSatisfy({$0.isFinite && $0>=0 && $0<=32}) else{throw V8PackError.invalid("interior factors")}
            surfaceList.append(Surface(color:.init(color[0],color[1],color[2],color[3]),parameters:.init(rough,metal,i==0 ? 1:0,transmission),emission:.init(emission[0],emission[1],emission[2],strength)))
        }
        let gpu=root.appendingPathComponent("GPU",isDirectory:true)
        let catalogue=try JSONDecoder().decode(V14GPUTexture.Manifest.self,from:Self.read(gpu.appendingPathComponent("GPU_TEXTURE_MANIFEST.json"),cap:2*1024*1024))
        try V14GPUTexture.validate(catalogue)
        var textures=[MTLTexture](),bytes=[Int](),total=buffer.length
        for (i,hash) in hashes.enumerated(){
            guard let entry=catalogue.textures.first(where:{$0.sourceSHA256==hash}) else{throw V8PackError.invalid("interior texture binding")}
            let t=try V14GPUTexture.makeTexture(root:gpu,entry:entry,device:device,sRGB:i==0,byteBudget:24*1024*1024-total)
            total+=max(t.allocatedSize,entry.bytes);guard total<=24*1024*1024 else{throw V8PackError.invalid("interior resident cap")}
            textures.append(t);bytes.append(entry.bytes)
        }
        mesh=buffer;vertices=g.vertices;maps=textures;sizes=bytes;parts=m.parts;surfaces=surfaceList
    }
    func draw(encoder:MTLRenderCommandEncoder,pipeline:MTLRenderPipelineState,glass:MTLRenderPipelineState,depth:MTLDepthStencilState,glassDepth:MTLDepthStencilState,params:SIMD4<Float>,mode:SIMD4<Float>)->Int{
        var u=params,m=mode,placement=SIMD4<Float>(0,mode.y,0,1),yaw:Float=0
        if kind == .coffee{placement=SIMD4(-2.7,mode.y,-2,1)}
        if kind == .lift{placement=SIMD4(4.70,mode.y,0,1);yaw = -.pi/2}
        encoder.setVertexBuffer(mesh,offset:0,index:0)
        encoder.setVertexBytes(&u,length:16,index:1);encoder.setVertexBytes(&placement,length:16,index:2);encoder.setVertexBytes(&m,length:16,index:3);encoder.setVertexBytes(&yaw,length:4,index:4)
        for i in 0..<3{encoder.setFragmentTexture(maps[i],index:i)}
        var triangles=0
        for transparent in [false,true]{
            encoder.setRenderPipelineState(transparent ? glass:pipeline)
            encoder.setDepthStencilState(transparent ? glassDepth:depth)
            for part in parts{
                let surface=surfaces[part.material!]
                guard surface.transparent==transparent else{continue}
                var color=surface.color,parameters=surface.parameters,emission=surface.emission
                encoder.setFragmentBytes(&color,length:16,index:0);encoder.setFragmentBytes(&parameters,length:16,index:1);encoder.setFragmentBytes(&emission,length:16,index:2)
                encoder.drawPrimitives(type:.triangle,vertexStart:part.firstVertex,vertexCount:part.vertexCount)
                triangles+=part.vertexCount/3
            }
        }
        encoder.setDepthStencilState(depth)
        return triangles
    }
}
