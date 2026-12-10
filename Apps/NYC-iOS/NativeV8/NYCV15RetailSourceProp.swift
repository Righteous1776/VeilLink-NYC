import Foundation
import Metal
import CryptoKit

/// Native source-authored interior prop. Geometry and material maps use the
/// existing room shader, and are admitted within its resource budget.
final class V15RetailSourceProp {
    enum Kind:String {
        case checkout="checkout-counter",espresso="espresso-machine",aid="first-aid-kit"
        case corridor="hospital-corridor-straight",junction="hospital-corridor-end-doors",ward="hospital-ward"
        case court="basketball-court"
        var hospital:V15HospitalRoom?{V15HospitalRoom(rawValue:rawValue)}
        var pin:String{
            switch self{
            case .checkout:return "ff14ef70d30827703197525d0917a03e88b2cff07de6559e04b99f77cb21bd92"
            case .espresso:return "b306a8822cbe9ef4017a9007906843e89586aacd6824324103317428defd991d"
            case .aid:return "6ab3bca60737f897f6e671154341c72e3c806e661e6407a47833927645be59e8"
            case .corridor,.junction,.ward:return hospital!.pin
            case .court:return V15CivicCourt.pin
            }
        }
        var envelope:SIMD3<Float>{
            switch self{
            case .checkout:return .init(1.20,0.958,0.772)
            case .espresso:return .init(0.48,0.58,0.48)
            case .aid:return .init(0.38,0.30,0.18)
            case .corridor,.junction,.ward:return .init(20,20,20)
            case .court:return .init(64,64,64)
            }
        }
        var base:Float{self == .aid ? V15CareAccess.mountHeight:self == .espresso ? 0.958:0}
        var yaw:Float{self == .aid ? .pi/2:0}
        var center:SIMD2<Float>{self == .aid ? .init(V15CareAccess.wallX,V15CareAccess.wallZ):.init(-1.9,-2)}
    }
    private struct Part:Decodable{
        let first,count,material:Int
    }
    private struct Material:Decodable{
        let color,emission:[Float]
        let roughness,metallic,strength,transmission:Float
        let blend:Bool
        let maps:[String?]
    }
    private struct Row:Decodable{
        let id,sourceSHA256,path,sha256:String
        let bytes,vertices:Int
        let min,max:[Float]
        let parts:[Part],materials:[Material]
    }
    private struct Catalogue:Decodable{
        let schema,sourceRun:Int
        let rows:[Row]
    }
    private struct Binding:Hashable{
        let hash:String
        let srgb:Bool
    }
    private let row:Row
    private let buffer:MTLBuffer
    private let maps:[Binding:MTLTexture]
    private let fallback:[MTLTexture]
    private let scale:Float
    private let origin:SIMD3<Float>
    let kind:Kind
    var vertices:Int{row.vertices}
    var resources:[V12ResourceAuthority.TrackedGPUResource]{
        [.init(object:buffer as AnyObject,bytes:buffer.length)] +
        (Array(maps.values)+fallback).map{.init(object:$0 as AnyObject,bytes:max(4,$0.allocatedSize))}
    }
    private static func read(_ url:URL,cap:Int)throws->Data{
        let v=try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
        guard v.isRegularFile==true,v.isSymbolicLink != true,let n=v.fileSize,n>0,n<=cap else{
            throw V8PackError.invalid("V15 prop extent")
        }
        let data=try Data(contentsOf:url,options:.mappedIfSafe)
        guard data.count==n else{throw V8PackError.invalid("V15 prop length")}
        return data
    }
    init(device:MTLDevice,world:URL,kind:Kind,budget:Int)throws{
        self.kind=kind
        let root=world.appendingPathComponent(kind == .court ? "V15CivicProps":kind.hospital != nil ? "V15CareProps":kind == .aid ? "V15AidProps":"V15RetailProps",isDirectory:true)
        let manifest=try JSONDecoder().decode(Catalogue.self,from:Self.read(root.appendingPathComponent("PROPS.json"),cap:256*1024))
        guard manifest.schema==1,manifest.sourceRun==48213389101,manifest.rows.count==(kind.hospital != nil ? 4:kind == .aid ? 1:2),
              let row=manifest.rows.first(where:{$0.id==kind.rawValue}),
              row.sourceSHA256==kind.pin,row.path==kind.rawValue+".meshbin",
              row.vertices>0,row.vertices%3==0,row.vertices<=393216,row.bytes==row.vertices*32,
              row.min.count==3,row.max.count==3,!row.parts.isEmpty,row.parts.count<=256,
              !row.materials.isEmpty,row.materials.count<=64 else{throw V8PackError.invalid("V15 prop manifest")}
        if let hospital=kind.hospital{
            guard let grid=V15HospitalCatalogue.installed?.grid(hospital),grid.geometrySHA256==row.sha256,row.vertices==hospital.triangles*3 else{throw V8PackError.invalid("hospital geometry/navigation identity")}
        }
        if kind == .court{
            guard let grid=V15CivicCourt.installed,grid.geometrySHA256==row.sha256,row.vertices==V15CivicCourt.sourceTriangles*3 else{throw V8PackError.invalid("court source identity")}
        }
        self.row=row
        let low=SIMD3(row.min[0],row.min[1],row.min[2]),high=SIMD3(row.max[0],row.max[1],row.max[2])
        let extent=high-low
        guard (0..<3).allSatisfy({low[$0].isFinite && high[$0].isFinite && extent[$0]>0.01 && extent[$0]<(kind == .court ? 64:20)}) else{
            throw V8PackError.invalid("V15 prop source bounds")
        }
        let fit=kind.envelope/extent
        let fitted=Swift.min(1,Swift.min(fit.x,Swift.min(fit.y,fit.z)))
        guard fitted >= (kind == .aid ? 0.15:0.30) else{throw V8PackError.invalid("V15 prop incompatible physical envelope")}
        scale=fitted
        let cx=(low.x+high.x)/2*fitted,cz=(low.z+high.z)/2*fitted
        let c=cos(kind.yaw),sn=sin(kind.yaw)
        origin=kind == .court ? SIMD3(0,-Float(V15CivicCourt.installed?.groundOffset ?? 0),0):kind.hospital != nil ? .zero:SIMD3(kind.center.x-cx*c-cz*sn,kind.base-low.y*fitted,kind.center.y+cx*sn-cz*c)
        var cursor=0
        for p in row.parts{
            guard p.first==cursor,p.count>0,p.count%3==0,p.count<=row.vertices-cursor,row.materials.indices.contains(p.material) else{
                throw V8PackError.invalid("V15 prop ranges")
            }
            cursor+=p.count
        }
        guard cursor==row.vertices else{throw V8PackError.invalid("V15 prop coverage")}
        let raw=try Self.read(root.appendingPathComponent(row.path),cap:12*1024*1024)
        guard raw.count==row.bytes,SHA256.hash(data:raw).map({String(format:"%02x",$0)}).joined()==row.sha256 else{
            throw V8PackError.invalid("V15 prop geometry digest")
        }
        let valid=raw.withUnsafeBytes{p in
            for i in 0..<row.vertices{
                let v=(0..<8).map{p.loadUnaligned(fromByteOffset:i*32+$0*4,as:Float.self)}
                guard v.allSatisfy({$0.isFinite}),(0..<3).allSatisfy({v[$0]>=low[$0]-0.001 && v[$0]<=high[$0]+0.001}) else{return false}
            }
            return true
        }
        let gpu=root.appendingPathComponent("GPU",isDirectory:true)
        let textureManifest=try JSONDecoder().decode(V14GPUTexture.Manifest.self,from:Self.read(gpu.appendingPathComponent("GPU_TEXTURE_MANIFEST.json"),cap:2*1024*1024))
        try V14GPUTexture.validate(textureManifest)
        let entries=Dictionary(uniqueKeysWithValues:textureManifest.textures.map{($0.sourceSHA256,$0)})
        var bindings=Set<Binding>()
        for m in row.materials{
            guard m.color.count==4,m.emission.count==3,m.maps.count==3,
                  (m.color+m.emission+[m.roughness,m.metallic,m.strength,m.transmission]).allSatisfy({$0.isFinite && $0>=0 && $0<=10000}) else{
                throw V8PackError.invalid("V15 prop material")
            }
            for (i,hash) in m.maps.enumerated(){
                if let hash{
                    guard entries[hash] != nil else{throw V8PackError.invalid("V15 prop map")}
                    bindings.insert(.init(hash:hash,srgb:i==0))
                }
            }
        }
        let total=bindings.reduce(row.bytes+12){$0+(entries[$1.hash]?.bytes ?? 0)}
        guard valid,total<=budget,let mesh=raw.withUnsafeBytes({p in
            p.baseAddress.flatMap{device.makeBuffer(bytes:$0,length:raw.count,options:.storageModeShared)}
        }) else{throw V8PackError.invalid("V15 prop admission")}
        buffer=mesh
        var used=mesh.length,loaded=[Binding:MTLTexture]()
        for binding in bindings{
            guard let entry=entries[binding.hash] else{throw V8PackError.invalid("V15 prop entry")}
            let texture=try V14GPUTexture.makeTexture(root:gpu,entry:entry,device:device,sRGB:binding.srgb,byteBudget:budget-used)
            used+=max(texture.allocatedSize,entry.bytes)
            guard used<=budget else{throw V8PackError.invalid("V15 prop allocation")}
            loaded[binding]=texture
        }
        maps=loaded
        var defaults=[MTLTexture]()
        for (index,pixel) in [[UInt8](repeating:255,count:4),[128,128,255,255],[255,255,255,255]].enumerated(){
            let desc=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:index==0 ? .rgba8Unorm_srgb:.rgba8Unorm,width:1,height:1,mipmapped:false)
            desc.storageMode = .shared
            desc.usage = .shaderRead
            guard let t=device.makeTexture(descriptor:desc) else{throw V8PackError.invalid("V15 prop default texture")}
            pixel.withUnsafeBytes{p in if let base=p.baseAddress{t.replace(region:MTLRegionMake2D(0,0,1,1),mipmapLevel:0,withBytes:base,bytesPerRow:4)}}
            defaults.append(t)
        }
        fallback=defaults
    }
    func draw(encoder:MTLRenderCommandEncoder,pipeline:MTLRenderPipelineState,glass:MTLRenderPipelineState,
              depth:MTLDepthStencilState,glassDepth:MTLDepthStencilState,params:SIMD4<Float>,mode:SIMD4<Float>)->Int{
        var p=params,m=mode,placement=SIMD4(origin.x,origin.y+mode.y,origin.z,scale),yaw:Float=kind.yaw
        encoder.setVertexBuffer(buffer,offset:0,index:0)
        encoder.setVertexBytes(&p,length:16,index:1)
        encoder.setVertexBytes(&placement,length:16,index:2)
        encoder.setVertexBytes(&m,length:16,index:3)
        encoder.setVertexBytes(&yaw,length:4,index:4)
        var triangles=0
        for blend in [false,true]{
            encoder.setRenderPipelineState(blend ? glass:pipeline)
            encoder.setDepthStencilState(blend ? glassDepth:depth)
            for part in row.parts{
                let material=row.materials[part.material]
                guard (material.blend || material.transmission>0)==blend else{continue}
                for (i,hash) in material.maps.enumerated(){
                    let texture=hash.flatMap{maps[.init(hash:$0,srgb:i==0)]} ?? fallback[i]
                    encoder.setFragmentTexture(texture,index:i)
                }
                var color=SIMD4(material.color[0],material.color[1],material.color[2],material.color[3])
                var surface=SIMD4(material.roughness,material.metallic,material.maps.contains{$0 != nil} ? 1:0,material.transmission)
                var emission=SIMD4(material.emission[0],material.emission[1],material.emission[2],material.strength)
                encoder.setFragmentBytes(&color,length:16,index:0)
                encoder.setFragmentBytes(&surface,length:16,index:1)
                encoder.setFragmentBytes(&emission,length:16,index:2)
                encoder.drawPrimitives(type:.triangle,vertexStart:part.first,vertexCount:part.count)
                triangles+=part.count/3
            }
        }
        encoder.setDepthStencilState(depth)
        return triangles
    }
}
