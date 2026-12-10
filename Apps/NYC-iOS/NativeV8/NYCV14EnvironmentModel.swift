import Foundation
import CryptoKit
import Metal

/// Source-pinned complete interior model. Original primitive ranges and
/// material roles remain intact, including non-atlas emissive/glass parts.
final class V14InteriorAsset {
    enum Kind:String,Hashable{
        case apartment="apartment-room",hall="ticket-hall",lift="hotel-corridor-lift-lobby",coffee="coffee-bar-counter"
        case platformSection="metro-platform-section"
        case platformWall="metro-platform-back-wall"
        case platformColumn="metro-platform-column"
        case platformVault="metro-platform-vault"
        case platformLamp="metro-platform-lamp-run"
        case platformStairs="metro-platform-end-stairs"
        case hotelFloor="hotel-corridor-floor"
        case hotelCeiling="hotel-corridor-ceiling"
        case hotelWall="hotel-corridor-wall"
        case hotelDoor="hotel-corridor-door-wall"
        case mallFloor="empty-mall-floor"
        case mallCeiling="empty-mall-ceiling"
        case mallWall="empty-mall-wall"
        case mallFront="empty-mall-shop-front"
        var pin:String{
            switch self{
            case .apartment:return "12cd553e2d6e3014a028b00739b5d3434721fd8abe55791dce3515ac24f59e0c"
            case .hall:return "444e5ddc6c39eac5725855908ed8d042b0f9bd9675ffb60221ec1fff8dd046ed"
            case .lift:return "593284f8dd04da8b500b0af39bf09ad0c0db24a43653497db44938ab8afcf8cb"
            case .coffee:return "39bf2fc857c0393a67321397a8fa91f1d507b18de244c34b4fc880001d98a9f9"
            case .platformSection:return "e6a99a9335cb137dca0f6487c5f48faa4bba59212a0e383b49031c629c3e817b"
            case .platformWall:return "e36a20a42121fe14dfac63a285482aeff0d3472db77ef1a3690fc97ea011ac1b"
            case .platformColumn:return "5b49ba4251df7fe2ef3489ecb76e6588f1835b48a904f978b6f81eb452cc420b"
            case .platformVault:return "fe90638bfd8b033cfa5fe71be61f20c65e4306799d01f089efb582b0705aa414"
            case .platformLamp:return "8995ebf061d2031505860d78bdbcaa26c33454f804b239e8d775781556de8518"
            case .platformStairs:return "f50fb3db0f2d1f242ee6665afd5ea7dd86b452ddaa46a48f6371d4d00a0f80c6"
            case .hotelFloor:return "1c55d0f2c27433124d5e5f51774f1d59f56271747598d2662a060466c7af9e72"
            case .hotelCeiling:return "1ece336f3f3ac7fa5b8283105d6f5302c6318ba4420fb1ffb19cbc1ae3d82130"
            case .hotelWall:return "d5fb978b0d81ee5622b1f68bc0851a6c31c2c7e8def19047ff30a73bed48363b"
            case .hotelDoor:return "82b4686228bd61ec2860e8f39ce715dd6738f98c2684d1626d2a651d6633822b"
            case .mallFloor:return "b2a13a20404e7b4d46b1253b5147ae47b88cc3bac777fc21d1f3f895a69e754f"
            case .mallCeiling:return "20c2daf761ba7af50b5fef4f3f612f15cc8f06afdbf9fd1bf436a2333d9f0690"
            case .mallWall:return "9edb27cb773d138a65153085724880e746d52e6985759a4e8e178681a8e5d80e"
            case .mallFront:return "1a6b5918e19bf97e1ffa16bde3b7a100f243239eaa457ccf0e9cbc07dadc14c6"
            }
        }
        var vertices:Int{switch self{case .apartment:return 52452;case .hall:return 27324;case .lift:return 7146;case .coffee:return 5916;case .platformSection:return 438;case .platformWall:return 696;case .platformColumn:return 1056;case .platformVault:return 3900;case .platformLamp:return 1032;case .platformStairs:return 1170;case .hotelFloor:return 6;case .hotelCeiling:return 582;case .hotelWall:return 2058;case .hotelDoor:return 4812;case .mallFloor:return 210;case .mallCeiling:return 2724;case .mallWall:return 348;case .mallFront:return 1830}}
        var parts:Int{switch self{case .apartment:return 17;case .hall:return 32;case .lift:return 6;case .coffee:return 1;case .platformSection:return 1;case .platformWall:return 1;case .platformColumn:return 1;case .platformVault:return 1;case .platformLamp:return 2;case .platformStairs:return 2;case .hotelFloor:return 1;case .hotelCeiling:return 1;case .hotelWall:return 1;case .hotelDoor:return 2;case .mallFloor:return 1;case .mallCeiling:return 2;case .mallWall:return 1;case .mallFront:return 2}}
        var bounds:[[Float]]{
            switch self{
            case .apartment:return [[-3.105,-0.201,-2.166],[3.105,2.806,2.001]]
            case .hall:return [[-10.301,-0.302,-6.302],[11.021,4.902,8.002]]
            case .lift:return [[-2.401,-0.001,-1.486],[2.401,2.602,0.157]]
            case .coffee:return [[-0.601,-0.001,-0.386],[0.601,0.958,0.386]]
            case .platformSection:return [[-3.001,-2.107,-4.001],[3.001,0.001,0.032]]
            case .platformWall:return [[-3.001,-0.001,-4.001],[3.001,3.202,-3.774]]
            case .platformColumn:return [[-0.301,-0.001,-0.301],[0.301,4.612,0.301]]
            case .platformVault:return [[-3.001,-2.107,-4.351],[3.001,5.552,3.651]]
            case .platformLamp:return [[-2.981,2.498,-2.142],[2.981,5.036,-1.858]]
            case .platformStairs:return [[-0.113,-1.707,-4.001],[5.802,5.401,3.301]]
            case .hotelFloor:return [[-1.201,-0.001,-1.201],[1.201,0.001,1.201]]
            case .hotelCeiling:return [[-1.201,2.551,-1.201],[1.201,2.621,1.201]]
            case .hotelWall:return [[-1.201,-0.001,-0.077],[1.201,2.601,0.157]]
            case .hotelDoor:return [[-1.201,-0.001,-1.287],[1.201,2.601,0.157]]
            case .mallFloor:return [[-3.001,-0.001,-3.001],[3.001,0.001,3.001]]
            case .mallCeiling:return [[-3.001,4.45,-3.001],[3.001,4.522,3.001]]
            case .mallWall:return [[-3.001,-0.001,-0.152],[3.001,4.701,0.164]]
            case .mallFront:return [[-3.001,-0.001,-2.171],[3.001,4.701,0.271]]
            }
        }
        static func choose(_ room:V13InteriorRoom,layout:Int?)->Self?{
            if room == .cafe{return .coffee}
            guard layout==14 || layout==15 else{return nil}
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
    init(device:MTLDevice,world:URL,kind:Kind,budget:Int,catalogue:V14GPUTexture.Manifest)throws{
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
        guard g.bytes<=budget,valid,let buffer=data.withUnsafeBytes({raw -> MTLBuffer? in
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
        let cap=min(budget,24*1024*1024)
        let entries=try hashes.map{hash in
            guard let entry=catalogue.textures.first(where:{$0.sourceSHA256==hash}) else{throw V8PackError.invalid("interior texture binding")}
            return entry
        }
        guard buffer.length+entries.reduce(0,{$0+$1.bytes})<=cap else{throw V8PackError.invalid("interior preflight cap")}
        var textures=[MTLTexture](),bytes=[Int](),total=buffer.length
        for (i,entry) in entries.enumerated(){
            let t=try V14GPUTexture.makeTexture(root:gpu,entry:entry,device:device,sRGB:i==0,byteBudget:cap-total)
            total+=max(t.allocatedSize,entry.bytes);guard total<=cap else{throw V8PackError.invalid("interior resident cap")}
            textures.append(t);bytes.append(entry.bytes)
        }
        mesh=buffer;vertices=g.vertices;maps=textures;sizes=bytes;parts=m.parts;surfaces=surfaceList
    }
    func draw(encoder:MTLRenderCommandEncoder,pipeline:MTLRenderPipelineState,glass:MTLRenderPipelineState,depth:MTLDepthStencilState,glassDepth:MTLDepthStencilState,params:SIMD4<Float>,mode:SIMD4<Float>,at:SIMD3<Float>,heading:Float)->Int{
        var u=params,m=mode,placement=SIMD4<Float>(at.x,at.y+mode.y,at.z,1),yaw=heading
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


/// Atomic room assembly: each source model is loaded once; modular copies
/// reuse its buffers and textures. Geometry placements match navigation v15.
final class V14InteriorScene {
    struct Key:Equatable{
        let room:V13InteriorRoom
        let layout:Int?
        var directRetail:Bool=false
        var hospitalRoom:V15HospitalRoom?=nil
        var court:Bool=false
        var active:Bool{layout==15 || V14InteriorAsset.Kind.choose(room,layout:layout) != nil}
    }
    private struct Site{
        let kind:V14InteriorAsset.Kind,at:SIMD3<Float>,yaw:Float
        init(_ kind:V14InteriorAsset.Kind,_ x:Float=0,_ z:Float=0,_ yaw:Float=0){self.kind=kind;at=SIMD3(x,0,z);self.yaw=yaw}
    }
    let key:Key,vertices:Int
    private let sites:[Site],assets:[V14InteriorAsset.Kind:V14InteriorAsset]
    private let retailLabels:V15RetailLabelRenderer?
    private let sourceProp:V15RetailSourceProp?
    var replacesRetailEquipment:Bool{sourceProp?.kind == .checkout || sourceProp?.kind == .espresso}
    var hasCareFixture:Bool{sourceProp?.kind == .aid}
    var retailLabelTriangles:Int{retailLabels?.triangles ?? 0}
    var resources:[V12ResourceAuthority.TrackedGPUResource]{assets.values.flatMap{$0.resources}+(retailLabels?.resources ?? [])+(sourceProp?.resources ?? [])}
    init(device:MTLDevice,world:URL,key:Key)throws{
        self.key=key
        if key.court{
            let asset=try V15RetailSourceProp(device:device,world:world,kind:.court,budget:48*1024*1024)
            guard asset.vertices/3==V15CivicCourt.sourceTriangles else{throw V8PackError.invalid("court triangle parity")}
            sites=[];assets=[:];vertices=asset.vertices;sourceProp=asset;retailLabels=nil
            return
        }
        if let room=key.hospitalRoom{
            guard let kind=V15RetailSourceProp.Kind(rawValue:room.rawValue) else{throw V8PackError.invalid("hospital room kind")}
            let asset=try V15RetailSourceProp(device:device,world:world,kind:kind,budget:48*1024*1024)
            guard asset.vertices/3<=room.triangleBudget else{throw V8PackError.invalid("hospital room triangle cap")}
            sites=[];assets=[:];vertices=asset.vertices;sourceProp=asset;retailLabels=nil
            return
        }
        var plan=[Site]()
        if key.layout==15{
            switch key.room{
            case .lobby:
                for z:Float in [-4.8,-2.4,0,2.4,4.8]{
                    plan += [Site(.hotelFloor,0,z),Site(.hotelCeiling,0,z),Site(.hotelWall,-1.2,z,.pi/2)]
                    if z != -2.4 && z != 0{plan.append(Site(.hotelDoor,1.2,z,-.pi/2))}
                }
                plan += [Site(.lift,1.2,-1.2,-.pi/2),Site(.hotelDoor,0,-6),Site(.hotelDoor,0,6,.pi)]
            case .gallery:plan=[Site(.apartment)]
            case .cafe:
                for z:Float in [-3,3]{
                    plan += [Site(.mallFloor,0,z),Site(.mallCeiling,0,z),Site(.mallWall,-3,z,.pi/2),Site(.mallWall,3,z,-.pi/2)]
                }
                plan += [Site(.mallFront,0,-6),Site(.mallWall,0,6,.pi),Site(.coffee,-1.9,-2)]
            case .concourse:plan=[Site(.hall)]
            case .platform:
                for x:Float in [-6,0,6]{
                    plan += [Site(.platformSection,x),Site(.platformWall,x),Site(.platformVault,x),Site(.platformLamp,x),Site(.platformColumn,x,-3.35)]
                }
                plan.append(Site(.platformStairs,9))
            }
        }else if let kind=V14InteriorAsset.Kind.choose(key.room,layout:key.layout){
            switch kind{
            case .coffee:plan=[Site(kind,-2.7,-2)]
            case .lift:plan=[Site(kind,4.70,0,-.pi/2)]
            default:plan=[Site(kind)]
            }
        }
        guard !plan.isEmpty,plan.count<=32 else{throw V8PackError.invalid("interior site count")}
        let catalogueURL=world.appendingPathComponent("V14Environment/GPU/GPU_TEXTURE_MANIFEST.json")
        let data=try Data(contentsOf:catalogueURL,options:.mappedIfSafe)
        guard data.count>0,data.count<=2*1024*1024 else{throw V8PackError.invalid("interior catalogue extent")}
        let catalogue=try JSONDecoder().decode(V14GPUTexture.Manifest.self,from:data)
        try V14GPUTexture.validate(catalogue)
        var loaded=[V14InteriorAsset.Kind:V14InteriorAsset](),resident=0
        for site in plan where loaded[site.kind]==nil{
            let asset=try autoreleasepool{try V14InteriorAsset(device:device,world:world,kind:site.kind,budget:48*1024*1024-resident,catalogue:catalogue)}
            resident+=asset.resources.reduce(0){$0+$1.bytes}
            guard resident<=48*1024*1024 else{throw V8PackError.invalid("interior assembly resident cap")}
            loaded[site.kind]=asset
        }
        let candidate:V15RetailSourceProp? = {
            guard key.layout==15 else{return nil}
            let kind:V15RetailSourceProp.Kind
            switch key.room{
            case .cafe:kind=key.directRetail ? .checkout:.espresso
            case .lobby:kind = .aid
            default:return nil
            }
            return try? V15RetailSourceProp(device:device,world:world,kind:kind,budget:48*1024*1024-resident-3*1024*1024)
        }()
        if let candidate,candidate.vertices/3+plan.reduce(0,{$0+$1.kind.vertices})/3<=32768{
            sourceProp=candidate
            resident+=candidate.resources.reduce(0){$0+$1.bytes}
            if candidate.kind == .checkout{plan.removeAll{$0.kind == .coffee};loaded.removeValue(forKey:.coffee)}
        }else{sourceProp=nil}
        let count=plan.reduce(0){$0+$1.kind.vertices}+(sourceProp?.vertices ?? 0)
        guard count%3==0,count/3<=32768 else{throw V8PackError.invalid("interior assembly triangle cap")}
        sites=plan;assets=loaded;vertices=count
        if key.layout==15 && key.room == .cafe,let catalog=try? V15RetailCatalog.standard(){
            retailLabels=try? V15RetailLabelRenderer(device:device,catalog:catalog,budget:48*1024*1024-resident)
        }else if key.layout==15,key.room == .lobby,let layout=V15RetailLabelLayout.lodgingCorridor(){
            retailLabels=try? V15RetailLabelRenderer(device:device,layout:layout,budget:48*1024*1024-resident)
        }else{retailLabels=nil}
    }
    func drawRetailLabels(encoder:MTLRenderCommandEncoder,depth:MTLDepthStencilState,params:SIMD4<Float>,mode:SIMD4<Float>)->Int{
        retailLabels?.draw(encoder:encoder,depth:depth,params:params,mode:mode) ?? 0
    }
    func draw(encoder:MTLRenderCommandEncoder,pipeline:MTLRenderPipelineState,glass:MTLRenderPipelineState,depth:MTLDepthStencilState,glassDepth:MTLDepthStencilState,params:SIMD4<Float>,mode:SIMD4<Float>)->Int{
        var count=0
        for site in sites{
            guard let asset=assets[site.kind] else{continue}
            count+=asset.draw(encoder:encoder,pipeline:pipeline,glass:glass,depth:depth,glassDepth:glassDepth,params:params,mode:mode,at:site.at,heading:site.yaw)
        }
        count += sourceProp?.draw(encoder:encoder,pipeline:pipeline,glass:glass,depth:depth,glassDepth:glassDepth,params:params,mode:mode) ?? 0
        return count
    }
}
