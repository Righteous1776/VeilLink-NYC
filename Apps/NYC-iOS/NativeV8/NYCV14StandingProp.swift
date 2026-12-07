import Foundation
#if canImport(CryptoKit) && canImport(MetalKit)
import CryptoKit
import Metal
import MetalKit
#endif

/// Native placement contract for the five remaining authored street prop
/// types. Model origins are normalized only by translation, not scaling.
/// Trash variants remain separate; wall fixtures retain their mount plane.
enum V14StandingPropPlan {
    enum Fault:Error{case invalid(String)}
    enum Kind:String,CaseIterable{
        case bollard="bollard",utility="utility_box_02",trash="metal_trash_can"
        case barrier="concrete_road_barrier_02",wallLamp="street_lamp_02"
        var pin:String{
            switch self{
            case .bollard:return "d571c10df2d4fc0d7cf92befe76e185e443e921107188edcd7ab2e13962fdafe"
            case .utility:return "588af62562522472ceb93b116da0dd9dee182cb871710efc3ccdbf2259ea8ab4"
            case .trash:return "e6c1d0048374742cdf524026243019338b42e8bb2e74d08506aef95930b1a2ad"
            case .barrier:return "0e87693b4004a71b7255098333c12a8fb7d9aa7bf16b0926a6326975e38c9fc8"
            case .wallLamp:return "ee5e7759bd4f7406f889a21a27506e423cd241e3ac016824a797bc39fb302124"
            }
        }
        var sourceVertices:Int{
            switch self{case .bollard:return 3540;case .utility:return 18804;case .trash:return 41880;case .barrier:return 71466;case .wallLamp:return 61014}
        }
        var partCounts:[Int]{
            switch self{
            case .bollard,.utility,.barrier:return [sourceVertices]
            case .trash:return [1248,4644,12144,1248,14784,1344,1344,5124]
            case .wallLamp:return [59334,1008,672]
            }
        }
        var variants:Int{self == .trash ? 2:1}
    }
    struct Image:Decodable,Equatable{let index,bytes:Int;let path,mime,sha256:String}
    struct Geometry:Decodable{let path,sha256:String;let stride,vertices,bytes:Int}
    struct Part:Decodable{let firstVertex,vertexCount,material:Int;let hasUV:Bool}
    struct Material:Decodable{
        struct Ref:Decodable{let index:Int}
        struct PBR:Decodable{let baseColorTexture,metallicRoughnessTexture:Ref;let metallicFactor:Float?}
        let normalTexture:Ref;let pbrMetallicRoughness:PBR;let alphaMode:String?
    }
    struct Texture:Decodable{let source:Int}
    struct Model:Decodable{
        let schema,lod:Int;let id:String;let geometry:Geometry;let parts:[Part];let images:[Image];let materials:[Material];let textures:[Texture]
    }
    struct Draw{
        let vertices:Range<Int>,images:[Image]
        let glass,emissive:Bool
        let metallicFactor:Float
    }
    struct Plan{
        let kind:Kind,variant:Int,vertices:[SIMD4<Float>],draws:[Draw]
        let min,max:SIMD3<Float>
        var triangles:Int{vertices.count/3}
        var groundMounted:Bool{kind != .wallLamp}
        var footprint:SIMD2<Float>{.init(max.x-min.x,max.z-min.z)}
        var height:Float{max.y-min.y}
    }
    static func need(_ condition:Bool,_ detail:String)throws{if !condition{throw Fault.invalid(detail)}}
    static func read(_ url:URL,cap:Int)throws->Data{
        let v=try url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey])
        guard let n=v.fileSize,n>0,n<=cap,v.isRegularFile==true,v.isSymbolicLink != true else{throw Fault.invalid("prop file extent")}
        let b=try Data(contentsOf:url,options:.mappedIfSafe);try need(b.count==n,"prop file length");return b
    }
    static func folder(_ root:URL,_ kind:Kind)->URL{root.appendingPathComponent(kind.rawValue+"/lod0",isDirectory:true)}
    static func decode(kind:Kind,variant:Int,manifest:Data,geometry:Data)throws->Plan{
        try need((0..<kind.variants).contains(variant),"prop variant")
        let m=try JSONDecoder().decode(Model.self,from:manifest),g=m.geometry
        try need(m.id==kind.rawValue && m.schema==1 && m.lod==0 && g.path=="geometry.meshbin" && g.stride==32 && g.vertices==kind.sourceVertices && g.bytes==geometry.count && g.bytes==g.vertices*32,"prop ABI")
        try need(m.parts.map{$0.vertexCount}==kind.partCounts && !m.images.isEmpty && m.images.count<=6 && !m.materials.isEmpty && m.materials.count<=3,"prop parts")
        var cursor=0
        for part in m.parts{
            try need(part.firstVertex==cursor && part.vertexCount%3==0 && part.hasUV && m.materials.indices.contains(part.material),"prop range")
            cursor+=part.vertexCount
        }
        try need(cursor==g.vertices,"prop coverage")
        let selected=kind == .trash ? Array(m.parts[(variant*4)..<(variant*4+4)]):m.parts
        var points=[SIMD4<Float>](),draws=[Draw]()
        var lo=SIMD3<Float>(repeating:Float.infinity),hi=SIMD3<Float>(repeating:-Float.infinity)
        func resolve(_ ref:Material.Ref)throws->Image{
            guard m.textures.indices.contains(ref.index),let im=m.images.first(where:{$0.index==m.textures[ref.index].source}) else{throw Fault.invalid("prop texture index")}
            try need(im.path=="image-"+String(im.index)+".jpg" && im.mime=="image/jpeg" && im.bytes>0 && im.bytes<=4*1024*1024 && im.sha256.count==64,"prop image")
            return im
        }
        try geometry.withUnsafeBytes{(raw:UnsafeRawBufferPointer) in
            for part in selected{
                let start=points.count
                for i in part.firstVertex..<part.firstVertex+part.vertexCount{
                    let v=(0..<8).map{raw.loadUnaligned(fromByteOffset:i*32+$0*4,as:Float.self)}
                    try need(v.allSatisfy{$0.isFinite} && v.prefix(3).allSatisfy{abs($0)<=4} && (0...1).contains(v[6]) && (0...1).contains(v[7]),"prop source vertex")
                    for j in 0..<3{lo[j]=min(lo[j],v[j]);hi[j]=max(hi[j],v[j])}
                    let u=UInt32((v[6]*2047).rounded()),w=UInt32((v[7]*2047).rounded())
                    points.append(.init(v[0],v[1],v[2],Float(u+w*2048)))
                }
                let material=m.materials[part.material],p=material.pbrMetallicRoughness
                let images=try [resolve(p.baseColorTexture),resolve(material.normalTexture),resolve(p.metallicRoughnessTexture)]
                let glass=material.alphaMode=="BLEND",emission=kind == .wallLamp && part.material==2
                let metal=p.metallicFactor ?? 1
                try need((0...1).contains(metal) && (!glass || kind == .wallLamp),"prop material factors")
                draws.append(.init(vertices:start..<points.count,images:images,glass:glass,emissive:emission,metallicFactor:metal))
            }
        }
        try need(!points.isEmpty && lo.x<hi.x && lo.y<hi.y && lo.z<hi.z,"prop bounds")
        let origin:SIMD3<Float> = kind == .wallLamp ? .zero : .init((lo.x+hi.x)/2,lo.y,(lo.z+hi.z)/2)
        for i in points.indices{points[i].x-=origin.x;points[i].y-=origin.y;points[i].z-=origin.z}
        lo-=origin;hi-=origin
        try need(hi.x-lo.x<=1.58 && hi.y-lo.y<=1.68 && hi.z-lo.z<=0.82,"prop envelope")
        return .init(kind:kind,variant:variant,vertices:points,draws:draws,min:lo,max:hi)
    }
}
#if canImport(CryptoKit) && canImport(MetalKit)
/// Render resources can be admitted from the existing async furniture
/// loader. This class is deliberately not scheduled at unchecked sites.
final class V14StandingPropGPU {
    let mesh:MTLBuffer,triangles:Int
    private let draws:[V14StandingPropPlan.Draw]
    let textureSets:[[MTLTexture]]
    let uniqueTextures:[MTLTexture]
    let residentBytes:Int
    var resources:[V12ResourceAuthority.TrackedGPUResource]{
        [.init(object:mesh as AnyObject,bytes:max(mesh.length,mesh.allocatedSize))]+uniqueTextures.map{.init(object:$0 as AnyObject,bytes:max($0.allocatedSize,5_592_404))}
    }
    private static func hash(_ b:Data)->String{SHA256.hash(data:b).map{String(format:"%02x",$0)}.joined()}
    init(device:MTLDevice,root:URL,kind:V14StandingPropPlan.Kind,variant:Int,budget:Int)throws{
        let folder=V14StandingPropPlan.folder(root,kind)
        let info=try V14StandingPropPlan.read(folder.appendingPathComponent("MODEL.json"),cap:128*1024)
        try V14StandingPropPlan.need(Self.hash(info)==kind.pin,"standing prop manifest digest")
        let m=try JSONDecoder().decode(V14StandingPropPlan.Model.self,from:info)
        let data=try V14StandingPropPlan.read(folder.appendingPathComponent("geometry.meshbin"),cap:3*1024*1024)
        try V14StandingPropPlan.need(Self.hash(data)==m.geometry.sha256,"standing prop geometry digest")
        let result=try V14StandingPropPlan.decode(kind:kind,variant:variant,manifest:info,geometry:data)
        let bytes=result.vertices.count*16
        try V14StandingPropPlan.need(bytes<=budget,"standing prop mesh budget")
        guard let buffer=result.vertices.withUnsafeBufferPointer({p->MTLBuffer? in
            guard let base=p.baseAddress else{return nil}
            return device.makeBuffer(bytes:base,length:bytes,options:.storageModeShared)
        }) else{throw V14StandingPropPlan.Fault.invalid("standing prop GPU buffer")}
        let loader=MTKTextureLoader(device:device)
        var cache=[String:MTLTexture](),sets=[[MTLTexture]](),total=max(bytes,buffer.allocatedSize)
        for draw in result.draws{
            var maps=[MTLTexture]()
            for (i,im) in draw.images.enumerated(){
                let key=im.sha256+(i==0 ? "-srgb":"-linear")
                if let existing=cache[key]{maps.append(existing);continue}
                let b=try V14StandingPropPlan.read(folder.appendingPathComponent(im.path),cap:4*1024*1024)
                try V14StandingPropPlan.need(b.count==im.bytes && Self.hash(b)==im.sha256,"standing prop texture digest")
                // Check conservative 1024² RGBA8 mip budget before allocation.
                try V14StandingPropPlan.need(total+5_592_404<=budget,"standing prop texture reservation")
                let t=try loader.newTexture(data:b,options:[.SRGB:i==0,.generateMipmaps:true,.textureUsage:NSNumber(value:MTLTextureUsage.shaderRead.rawValue),.textureStorageMode:NSNumber(value:MTLStorageMode.private.rawValue)])
                try V14StandingPropPlan.need(t.width==1024 && t.height==1024 && t.mipmapLevelCount>1,"standing prop texture size")
                total+=max(t.allocatedSize,5_592_404)
                try V14StandingPropPlan.need(total<=budget,"standing prop resident budget")
                cache[key]=t;maps.append(t)
            }
            sets.append(maps)
        }
        // Drop the CPU vertex array as soon as upload completes. Keep only
        // material spans, the GPU buffer and shared textures.
        triangles=result.triangles;draws=result.draws;mesh=buffer;textureSets=sets;uniqueTextures=Array(cache.values);residentBytes=total
    }
    func draw(_ encoder:MTLRenderCommandEncoder,opaque:MTLRenderPipelineState,glass:MTLRenderPipelineState,depth:MTLDepthStencilState,glassDepth:MTLDepthStencilState){
        encoder.setVertexBuffer(mesh,offset:0,index:0)
        for transparent in [false,true]{
            encoder.setRenderPipelineState(transparent ? glass:opaque)
            encoder.setDepthStencilState(transparent ? glassDepth:depth)
            for (i,part) in draws.enumerated() where part.glass==transparent{
                var authored:UInt32=part.emissive ? 9:part.glass ? 11:1
                encoder.setVertexBytes(&authored,length:4,index:4)
                for j in 0..<3{encoder.setFragmentTexture(textureSets[i][j],index:13+j)}
                encoder.drawPrimitives(type:.triangle,vertexStart:part.vertices.lowerBound,vertexCount:part.vertices.count,instanceCount:1)
            }
        }
        encoder.setRenderPipelineState(opaque);encoder.setDepthStencilState(depth)
    }
}
#endif
