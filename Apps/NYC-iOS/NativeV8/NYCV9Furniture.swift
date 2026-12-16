import Foundation
import CryptoKit
import Metal
import MetalKit
import simd
private struct V9FurnitureIndex:Decodable {
    struct Template:Decodable {let name:String;let offset,vertices:Int}
    struct Group:Decodable {let type,offset,count,x,z:Int;let minX,minZ,maxX,maxZ:Double}
    let schema:String;let types:[Template];let groups:[Group]
    let instanceCount,expandedTriangles,meshBytes,poseBytes:Int
    let meshSHA256,poseSHA256:String
}
private final class V9FurnitureAssets {
    let index:V9FurnitureIndex;let mesh,poses:MTLBuffer
    let escapeRetained:[Int:[Range<Int>]]
    let escapeRetainedWithFlight:[Int:[Range<Int>]]
    let escapeLadderTypes:Set<Int>
    init(device:MTLDevice,directory:URL)throws {
        func read(_ name:String,_ cap:Int)throws->Data{
            let url=directory.appendingPathComponent(name)
            guard let size=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize,size>0,size<=cap else{throw V8PackError.invalid("Furniture file size "+name)}
            return try Data(contentsOf:url)
        }
        func buffer(_ name:String,_ bytes:Int,_ sha:String,_ cap:Int)throws->MTLBuffer{
            guard bytes>0,bytes<=cap else{throw V8PackError.invalid("Furniture logical size "+name)}
            let file=try V14BlockFile(url:directory.appendingPathComponent(name),expected:bytes)
            guard let result=device.makeBuffer(length:bytes,options:.storageModeShared) else{throw V8PackError.invalid("Furniture allocation "+name)}
            var digest=SHA256(),offset=0
            // Upload directly into shared Metal storage; do not materialize
            // a second full-size copy of the furniture instance payload.
            while offset<bytes{
                let data=try file.read(offset:offset,count:min(V14BlockFile.blockBytes,bytes-offset))
                digest.update(data:data)
                data.withUnsafeBytes{(raw:UnsafeRawBufferPointer) in
                    result.contents().advanced(by:offset).copyMemory(from:raw.baseAddress!,byteCount:raw.count)
                }
                offset+=data.count
            }
            guard digest.finalize().map({String(format:"%02x",$0)}).joined()==sha else{throw V8PackError.invalid("Furniture checksum "+name)}
            return result
        }
        let idx=try JSONDecoder().decode(V9FurnitureIndex.self,from:read("furniture.index.json",32*1024*1024))
        guard idx.schema=="nyc-native-furniture.v1",!idx.types.isEmpty,idx.types.count<=512,idx.groups.count<=300_000,
              idx.instanceCount>0,idx.instanceCount<=1_600_000,idx.poseBytes==idx.instanceCount*80 else{throw V8PackError.invalid("Furniture index")}
        var mc=0,pc=0,triangles=0
        for t in idx.types{
            guard t.offset==mc,t.vertices>0,t.vertices%3==0,t.vertices<=4_000_000 else{throw V8PackError.invalid("Furniture template span")}
            mc+=t.vertices*16
        }
        for g in idx.groups{
            guard idx.types.indices.contains(g.type),g.offset==pc,g.count>0,g.count<=idx.instanceCount,
                  [g.minX,g.minZ,g.maxX,g.maxZ].allSatisfy({$0.isFinite && abs($0)<=2_000_000}),
                  g.minX<=g.maxX,g.minZ<=g.maxZ else{throw V8PackError.invalid("Furniture group span")}
            pc+=g.count*80;triangles+=g.count*idx.types[g.type].vertices/3
        }
        guard mc==idx.meshBytes,pc==idx.poseBytes,triangles==idx.expandedTriangles else{throw V8PackError.invalid("Furniture coverage")}
        let meshBuffer=try buffer("furniture-mesh.bin",mc,idx.meshSHA256,64*1024*1024)
        mesh=meshBuffer
        poses=try buffer("furniture-poses.bin",pc,idx.poseSHA256,128*1024*1024)
        var cached=[Int:[Range<Int>]](),flights=[Int:[Range<Int>]](),ladderTypes=Set<Int>()
        for (type,t) in idx.types.enumerated() where t.name.hasPrefix("Architecture-Escape-"){
            let source=meshBuffer.contents().advanced(by:t.offset).assumingMemoryBound(to:SIMD4<Float>.self)
            var retained:[Range<Int>]=[],begin:Int?=nil,guardCount=0,flightCount=0
            for j in stride(from:0,to:t.vertices,by:3){
                let tags=(0..<3).map{source[j+$0].w}
                guard tags.allSatisfy({$0.isFinite && $0>=0 && $0<16777216 && $0.rounded()==$0}) else{throw V8PackError.invalid("escape packed tag")}
                let parts=tags.map{UInt32($0)>>21}
                guard parts[0]<=4,parts.allSatisfy({$0==parts[0]}) else{throw V8PackError.invalid("escape part mismatch")}
                if parts[0]==4{ladderTypes.insert(type)}
                // Authored floors replace landing, guard and the bottom ladder.
                // Keep native flight only when the separate flight budget denies replacement.
                if parts[0]==2 || parts[0]==3{if begin==nil{begin=j};flightCount+=3}
                else{if parts[0]==0 || parts[0]==1{guardCount+=3};if let start=begin{retained.append(start..<j);begin=nil}}
            }
            if let start=begin{retained.append(start..<t.vertices)}
            if guardCount>0{cached[type]=retained}
            if guardCount>0 && flightCount>0{flights[type]=[]}
        }
        escapeRetained=cached
        escapeRetainedWithFlight=flights
        escapeLadderTypes=ladderTypes
        index=idx
    }
}
private final class V14SignalLensGeometry {
    private struct Index:Decodable {
        struct Row:Decodable{let id,path,sha256,sourceSHA256:String;let bytes,vertices:Int}
        let schema:Int;let rows:[Row]
    }
    let mesh:MTLBuffer
    let vertices:Int
    init(device:MTLDevice,directory:URL)throws{
        let root=directory.appendingPathComponent("V14Infrastructure",isDirectory:true)
        let manifest=root.appendingPathComponent("INFRASTRUCTURE.json")
        guard let size=try manifest.resourceValues(forKeys:[.fileSizeKey]).fileSize,size>0,size<=65536 else{throw V8PackError.invalid("signal lens manifest")}
        let index=try JSONDecoder().decode(Index.self,from:Data(contentsOf:manifest))
        guard index.schema==1,let row=index.rows.first(where:{$0.id=="traffic-signal-lenses"}),row.path=="traffic-signal-lenses.meshbin",row.sourceSHA256=="18dd751d007f29e577ace71a77146e739d1c220a3f3341cdfdfb375b5f2460b9",row.vertices==684,row.bytes==684*16 else{throw V8PackError.invalid("signal lens index")}
        let url=root.appendingPathComponent(row.path)
        let v=try url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey])
        guard v.fileSize==row.bytes,v.isRegularFile==true,v.isSymbolicLink != true else{throw V8PackError.invalid("signal lens file")}
        let data=try Data(contentsOf:url)
        guard SHA256.hash(data:data).map({String(format:"%02x",$0)}).joined()==row.sha256 else{throw V8PackError.invalid("signal lens hash")}
        let valid=data.withUnsafeBytes{raw -> Bool in
            for i in 0..<row.vertices{
                let x=raw.loadUnaligned(fromByteOffset:i*16,as:Float.self)
                let y=raw.loadUnaligned(fromByteOffset:i*16+4,as:Float.self)
                let z=raw.loadUnaligned(fromByteOffset:i*16+8,as:Float.self)
                guard x.isFinite,y.isFinite,z.isFinite,abs(x)<=0.146,abs(y)<=0.506,abs(z)>=0.13,abs(z)<=0.154 else{return false}
            }
            return true
        }
        guard valid,let b=data.withUnsafeBytes({raw -> MTLBuffer? in
            guard let p=raw.baseAddress else{return nil}
            return device.makeBuffer(bytes:p,length:data.count,options:.storageModeShared)
        }) else{throw V8PackError.invalid("signal lens allocation")}
        mesh=b;vertices=row.vertices
    }
}
private final class V14StreetPropGeometry {
    struct Manifest:Decodable {
        struct Texture:Decodable{let path,sha256,role:String;let bytes:Int}
        struct Part:Decodable {let nodeName:String?;let firstVertex,vertexCount:Int;let bounds:[[Double]];let hasUV:Bool}
        struct Row:Decodable {let id,path,sha256,sourceSHA256,uvEncoding:String;let bytes,vertices,triangles:Int;let fitSize:[Double];let textureFiles:[Texture];let parts:[Part]?}
        let schema:Int;let rows:[Row]
    }
    let mesh:MTLBuffer,vertices:Int
    let textures:[MTLTexture]
    var bytes:Int{mesh.length+textures.reduce(0){$0+V14StreetTextureAccounting.bytes($1)}}
    var resources:[V12ResourceAuthority.TrackedGPUResource]{[.init(object:mesh as AnyObject,bytes:mesh.length)]+textures.map{.init(object:$0 as AnyObject,bytes:V14StreetTextureAccounting.bytes($0))}}
    func bind(_ encoder:MTLRenderCommandEncoder,aged:Bool=false,component:UInt32=1){
        var authored=component;encoder.setVertexBytes(&authored,length:4,index:4)
        let offset=(aged || component==3) && textures.count==6 ? 3:0
        for i in 0..<3{encoder.setFragmentTexture(textures[offset+i],index:13+i)}
    }
    // Stable site selection, independent of camera movement and draw order.
    static func agedSite(_ p:SIMD4<Float>)->Bool{
        let x=UInt32(truncatingIfNeeded:Int64((Double(p.x)*10).rounded()))
        let z=UInt32(truncatingIfNeeded:Int64((Double(p.z)*10).rounded()))
        return ((x &* 0x9E3779B1) ^ (z &* 0x85EBCA77)).nonzeroBitCount % 2 == 0
    }
    init(device:MTLDevice,directory:URL,id:String)throws{
        let root=directory.appendingPathComponent("V14Infrastructure",isDirectory:true)
        let escape=id=="modular_fire_escape"
        let pin=escape ? "3a28e24cf2b6fc32c86f4fd378a372f9c3babfb9c2206036c6276d5bb47df2fd":id=="fire-hydrant" ? "aaca81b2904e6e5f1fb10a854c7b9a921232624387d1f8757b5c6bdaedcd9eb0":"5d0358ede168b5e04547780b99d8e6d651cbe644e468e67cb505019047cbd5c8"
        let limits:[Double]=escape ? [6.67,9.77,1.43]:id=="fire-hydrant" ? [0.52,0.85,0.52]:[0.8,3.84,0.8]
        let manifestURL=root.appendingPathComponent("INFRASTRUCTURE.json")
        guard let size=try manifestURL.resourceValues(forKeys:[.fileSizeKey]).fileSize,size>0,size<=65536 else{throw V8PackError.invalid("hydrant manifest size")}
        let manifest=try JSONDecoder().decode(Manifest.self,from:Data(contentsOf:manifestURL))
        guard manifest.schema==1,(2...4).contains(manifest.rows.count),let row=manifest.rows.first(where:{$0.id==id}),
              row.path==id+".meshbin",row.sourceSHA256==pin,
              row.vertices>0,row.vertices<=300000,row.vertices%3==0,row.bytes==row.vertices*16,row.triangles==row.vertices/3,
              row.fitSize.count==3,zip(row.fitSize,limits).allSatisfy({$0.0.isFinite && $0.0>0 && $0.0<=$0.1+0.000001})
        else{throw V8PackError.invalid("hydrant metadata")}
        if escape{
            guard let parts=row.parts,parts.count==7,row.vertices==33966 else{throw V8PackError.invalid("escape component inventory")}
            let specs:[(Int,String,Int,Int,[Double],[Double])]=[
                (0,"modular_fire_escape_railing_middle",0,2796,[-2.359984,5.123857,-0.784862],[2.351318,6.107989,0.601813]),
                (2,"modular_fire_escape_platform_middle",4932,3732,[-2.400880,3.351438,-0.766777],[2.392214,4.123857,0.597655]),
                (3,"modular_fire_escape_stairs",8664,17430,[-1.607875,-0.897312,-0.766777],[1.386764,3.108213,0.604781]),
                (4,"modular_fire_escape_ladder_bottom",26094,1896,[3.485347,-2.137506,0.571489],[4.260320,4.328366,0.635903])]
            for spec in specs{
                let part=parts[spec.0]
                guard part.nodeName==spec.1,part.firstVertex==spec.2,part.vertexCount==spec.3,part.hasUV,part.bounds.count==2,
                    part.bounds[0].count==3,part.bounds[1].count==3,
                    zip(part.bounds[0],spec.4).allSatisfy({abs($0.0-$0.1)<0.00001}),
                    zip(part.bounds[1],spec.5).allSatisfy({abs($0.0-$0.1)<0.00001}) else{throw V8PackError.invalid("escape component span")}
            }
        }
        let url=root.appendingPathComponent(row.path)
        guard try url.resourceValues(forKeys:[.fileSizeKey]).fileSize==row.bytes else{throw V8PackError.invalid("hydrant bytes")}
        let data=try Data(contentsOf:url,options:.mappedIfSafe)
        guard SHA256.hash(data:data).map({String(format:"%02x",$0)}).joined()==row.sha256 else{throw V8PackError.invalid("hydrant digest")}
        guard let buffer=data.withUnsafeBytes({p -> MTLBuffer? in
            guard let base=p.baseAddress else{return nil}
            return device.makeBuffer(bytes:base,length:data.count,options:.storageModeShared)
        }) else{throw V8PackError.invalid("hydrant allocation")}
        let expected:[String:[(String,Int,String)]]=[
"modular_fire_escape":[("modular_fire_escape/modular_fire_escape_01_diff_1k.jpg",591379,"50b15363269bee95c4c4aeb54a4a4df31a3e52680877fe286259c92885c17b74"),("modular_fire_escape/modular_fire_escape_01_nor_gl_1k.jpg",685951,"2db2bfc1d9d487cec32f68a846883ded440a1d10a328d81d8dcc522be45e7734"),("modular_fire_escape/modular_fire_escape_01_arm_1k.jpg",711858,"ca4ada942209b9b880b180f0646e1bf7c86f46b7599b12ff56b4ef6ad533c44d"),("modular_fire_escape/modular_fire_escape_02_diff_1k.jpg",615280,"9e969f5912b61aee6a6aa6dac3d98a4be3a4c92bf3b8f71e80fedc068493aa18"),("modular_fire_escape/modular_fire_escape_02_nor_gl_1k.jpg",939689,"d9024407844f8baf514d005354ea4a729aff3659753e36cbab92fb09d0df3565"),("modular_fire_escape/modular_fire_escape_02_arm_1k.jpg",732941,"b4b65ebcd05e6c4502240a46eebd6535e9f83c0c65e0baaebaf25dae207c7c95")],
"fire-hydrant":[("fire-hydrant/fire_hydrant_diff_1k.jpg",570746,"a3d0b8b6fcd8a39c8d5067f8ef95e3290053131887398f89baf57c1f8d24ab45"),("fire-hydrant/fire_hydrant_nor_gl_1k.jpg",490552,"f6786775276c7b48f0582fdd7c43984b63b15b7a8e0ea0e2f2af8cdab98c06d7"),("fire-hydrant/fire_hydrant_arm_1k.jpg",671743,"d15bf8fc6389ae48a1060a38057c2093469e62f585c8033d300b80af81d40f9d"),("fire-hydrant/fire_hydrant_aged_diff_1k.jpg",629331,"3198cabcaf5107e59109bd07dfe8e4c87b3f0533173d10fafdaf86f8024a291e"),("fire-hydrant/fire_hydrant_aged_nor_gl_1k.jpg",543768,"6fadc78fd5d696bf594ff021aaf93a0c6aced761830f9aa6971c51b17c869c35"),("fire-hydrant/fire_hydrant_aged_arm_1k.jpg",665642,"9c46b014735a4e8df5a80e4c030ddb321c9aeaa715ad4ea3eb60e6f0909c9d0a")],
"street_lamp_01":[("street_lamp_01/street_lamp_01_diff_1k.jpg",307889,"3e9d3471b33eb1f8075ed741c2b1932103598626d057ca12ef38005ea5fcb165"),("street_lamp_01/street_lamp_01_nor_gl_1k.jpg",438623,"172af0fd7ed4999e9f520b9f56e1f357a6dba87adbd7b8aa87e0a0b95840c63d"),("street_lamp_01/street_lamp_01_arm_1k.jpg",664324,"4b5487a6c7ee300c3cf5449629e01c35409e5c7ac1695edb9fe69d4821853c7c")]
        ]
        guard row.uvEncoding=="uv11x2-emission-bit22",let pins=expected[id],row.textureFiles.count==pins.count else{throw V8PackError.invalid("street prop UV")}
        let loader=MTKTextureLoader(device:device)
        var maps=[MTLTexture]()
        let roles=["diff","nor_gl","arm","aged_diff","aged_nor_gl","aged_arm"]
        for i in pins.indices{
            let t=row.textureFiles[i],p=pins[i]
            guard t.path==p.0,t.bytes==p.1,t.sha256==p.2,t.role==(escape ? (i<3 ? "01_":"02_")+roles[i%3]:roles[i]) else{throw V8PackError.invalid("street prop texture manifest")}
            let url=root.appendingPathComponent(t.path)
            let v=try url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey])
            guard v.fileSize==p.1,v.isRegularFile==true,v.isSymbolicLink != true else{throw V8PackError.invalid("street prop texture file")}
            let data=try Data(contentsOf:url,options:.mappedIfSafe)
            guard SHA256.hash(data:data).map({String(format:"%02x",$0)}).joined()==p.2 else{throw V8PackError.invalid("street prop texture hash")}
            let tex=try loader.newTexture(data:data,options:[.SRGB:i%3==0,.generateMipmaps:true,.textureUsage:NSNumber(value:MTLTextureUsage.shaderRead.rawValue),.textureStorageMode:NSNumber(value:MTLStorageMode.private.rawValue)])
            guard tex.width==1024,tex.height==1024,tex.mipmapLevelCount>1 else{throw V8PackError.invalid("street prop texture extent")}
            maps.append(tex)
        }
        let cap=(id=="fire-hydrant" || escape ? 44:24)*1024*1024
        guard buffer.length+maps.reduce(0,{$0+V14StreetTextureAccounting.bytes($1)})<=cap else{throw V8PackError.invalid("street prop GPU budget")}
        mesh=buffer;vertices=row.vertices;textures=maps
    }
}

/// Source LOD2 street entrance, fitted to the original rail instance's
/// 2.1 x 6.2 m footprint. Existing solid collision stays authoritative.
/// This is a street facade, not a newly connected underground station.
private final class V14SubwayEntrance {
    private struct Model:Decodable {
        struct Geometry:Decodable{let path,sha256:String;let stride,vertices,bytes:Int}
        struct Part:Decodable{let name:String;let firstVertex,vertexCount:Int;let material:Int;let hasUV:Bool}
        let id:String;let schema,lod:Int;let geometry:Geometry;let parts:[Part]
    }
    let mesh:MTLBuffer, maps:[MTLTexture], sizes:[Int], spans:[Range<Int>]
    var vertices:Int{spans.reduce(0){$0+$1.count}}
    var resources:[V12ResourceAuthority.TrackedGPUResource]{
        [.init(object:mesh as AnyObject,bytes:mesh.length)]+zip(maps,sizes).map{.init(object:$0.0 as AnyObject,bytes:max($0.0.allocatedSize,$0.1))}
    }
    private static func hash(_ data:Data)->String{SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()}
    init(device:MTLDevice,directory:URL)throws{
        let root=directory.appendingPathComponent("V14Environment"),folder=root.appendingPathComponent("subway-entrance/lod2")
        let info=try Data(contentsOf:folder.appendingPathComponent("MODEL.json"),options:.mappedIfSafe)
        guard info.count<=128*1024,Self.hash(info)=="e3f80a320118178fccf6f3946cd3fea7ac0a942e4c8934f3f4e31b109e9c4b34" else{throw V8PackError.invalid("subway manifest")}
        let row=try JSONDecoder().decode(Model.self,from:info),g=row.geometry
        let expected=[("ceiling_light",0,36,0),("globe_L",36,234,1),("globe_R",270,234,1),("sign_plate",504,36,2),("subway-entrance",540,3972,3)]
        guard row.schema==1,row.id=="subway-entrance",row.lod==2,g.path=="geometry.meshbin",g.stride==32,g.vertices==4512,g.bytes==144384,row.parts.count==expected.count else{throw V8PackError.invalid("subway ABI")}
        for (part,pin) in zip(row.parts,expected){
            guard part.name==pin.0,part.firstVertex==pin.1,part.vertexCount==pin.2,part.material==pin.3,part.hasUV==(pin.3==3) else{throw V8PackError.invalid("subway span")}
        }
        let raw=try Data(contentsOf:folder.appendingPathComponent(g.path),options:.mappedIfSafe)
        guard raw.count==g.bytes,Self.hash(raw)==g.sha256 else{throw V8PackError.invalid("subway mesh digest")}
        // Pack to the existing Float4 furniture ABI; preserve every surface triangle,
        // except wholly subterranean triangles and the ceiling fixture. Keep
        // crossing triangles; the original terrain and collision remain intact.
        var packed=[SIMD4<Float>]();packed.reserveCapacity(g.vertices-36)
        var ranges=[Range<Int>]()
        try raw.withUnsafeBytes{b in
            for part in row.parts.dropFirst(){
                let start=packed.count
                for i in stride(from:part.firstVertex,to:part.firstVertex+part.vertexCount,by:3){
                    var triangle=[SIMD4<Float>](),below=true
                    for j in i..<i+3{
                        let v=(0..<8).map{b.loadUnaligned(fromByteOffset:j*32+$0*4,as:Float.self)}
                        guard v.allSatisfy({$0.isFinite}),abs(v[0])<=1.211,v[1]>=(-3.201),v[1]<=2.601,v[2]>=(-4.251),v[2]<=2.281 else{throw V8PackError.invalid("subway vertex")}
                        guard !part.hasUV || (v[6]>=0 && v[6]<=1 && v[7]>=0 && v[7]<=1) else{throw V8PackError.invalid("subway UV")}
                        if v[1]>=0{below=false}
                        let u=UInt32((max(0,min(1,v[6]))*2047).rounded()),w=UInt32((max(0,min(1,v[7]))*2047).rounded())
                        triangle.append(.init(v[0]/2.42,(v[1]-0.8)/1.15,(v[2]+0.985)/6.53,Float(u+w*2048)))
                    }
                    if !below{packed.append(contentsOf:triangle)}
                }
                ranges.append(start..<packed.count)
            }
        }
        guard packed.count==2157,ranges.map({$0.count})==[234,234,36,1653],let buffer=packed.withUnsafeBufferPointer({b->MTLBuffer? in
            guard let base=b.baseAddress else{return nil}
            return device.makeBuffer(bytes:base,length:packed.count*16,options:.storageModeShared)
        }) else{throw V8PackError.invalid("subway buffer")}
        let gpu=root.appendingPathComponent("GPU"),catalogue=try JSONDecoder().decode(V14GPUTexture.Manifest.self,from:Data(contentsOf:gpu.appendingPathComponent("GPU_TEXTURE_MANIFEST.json"),options:.mappedIfSafe))
        try V14GPUTexture.validate(catalogue)
        let pins=["41425ef18aedfda75abe476d986dc7b262e525cb0b9b314a4df3953447ea1183","cfc05d88934762364db6f911df88ff301e37763aa34816496ef989a690bf4821","a660e1ed3fc8e728749c2db6895f3f019619ffbaf8f93aa99b4c09368a70e351"]
        var textures=[MTLTexture](),sizes=[Int](),total=buffer.length
        for (i,pin) in pins.enumerated(){
            guard let entry=catalogue.textures.first(where:{$0.sourceSHA256==pin}) else{throw V8PackError.invalid("subway texture")}
            let t=try V14GPUTexture.makeTexture(root:gpu,entry:entry,device:device,sRGB:i==0,byteBudget:12*1024*1024-total)
            total+=max(t.allocatedSize,entry.bytes)
            guard total<=12*1024*1024 else{throw V8PackError.invalid("subway resident cap")}
            textures.append(t);sizes.append(entry.bytes)
        }
        mesh=buffer;maps=textures;self.sizes=sizes;spans=ranges
    }
    func draw(_ encoder:MTLRenderCommandEncoder){
        encoder.setVertexBuffer(mesh,offset:0,index:0)
        for i in 0..<3{encoder.setFragmentTexture(maps[i],index:13+i)}
        for (i,span) in spans.enumerated(){
            var authored:UInt32=i<2 ? 8:i==2 ? 9:7
            encoder.setVertexBytes(&authored,length:4,index:4)
            encoder.drawPrimitives(type:.triangle,vertexStart:span.lowerBound,vertexCount:span.count,instanceCount:1)
        }
    }
}


/// Flush-mounted road detail. Only verified compiler surface anchors can
/// request this asset; ordinary road physics and fallback geometry are unchanged.
private final class V14RoadSurfaceProp {
    private struct Model:Decodable{
        struct Geometry:Decodable{let path,sha256:String;let bytes,vertices,stride:Int}
        struct Part:Decodable{let firstVertex,vertexCount,material:Int;let hasUV:Bool}
        struct Image:Decodable{let index,bytes:Int;let path,sha256,mime:String}
        let schema,lod:Int;let id:String;let geometry:Geometry;let parts:[Part];let images:[Image]
    }
    let mesh:MTLBuffer,maps:[[MTLTexture]],spans:[(Range<Int>,Int)],isDrain:Bool
    var vertices:Int{spans.reduce(0){$0+$1.0.count}}
    var resources:[V12ResourceAuthority.TrackedGPUResource]{
        var seen=Set<ObjectIdentifier>()
        let textures=maps.flatMap{$0}.filter{seen.insert(ObjectIdentifier($0 as AnyObject)).inserted}
        return [.init(object:mesh as AnyObject,bytes:mesh.length)]+textures.map{.init(object:$0 as AnyObject,bytes:V14StreetTextureAccounting.bytes($0))}
    }
    private static func hash(_ b:Data)->String{SHA256.hash(data:b).map{String(format:"%02x",$0)}.joined()}
    private static func read(_ u:URL,cap:Int)throws->Data{
        let v=try u.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey,.isSymbolicLinkKey])
        guard let n=v.fileSize,n>0,n<=cap,v.isRegularFile==true,v.isSymbolicLink != true else{throw V8PackError.invalid("surface prop file")}
        let b=try Data(contentsOf:u,options:.mappedIfSafe);guard b.count==n else{throw V8PackError.invalid("surface prop extent")};return b
    }
    init(device:MTLDevice,world:URL,drain:Bool)throws{
        isDrain=drain
        let id=drain ? "storm-drain":"manhole-cover"
        let pin=drain ? "be753cedb9e5840eff573c663e23ff382f46a1fe8af4ac8cf002ab558808b05c":"afb6b540cf36f7ee4e2942cf4b274ad3791167449cfc5d3d56f5274133731dd1"
        let folder=world.appendingPathComponent("V14Environment/"+id+"/lod0")
        let info=try Self.read(folder.appendingPathComponent("MODEL.json"),cap:128*1024)
        guard Self.hash(info)==pin else{throw V8PackError.invalid("surface prop manifest")}
        let row=try JSONDecoder().decode(Model.self,from:info),g=row.geometry
        guard row.id==id,row.schema==1,row.lod==0,g.path=="geometry.meshbin",g.stride==32,g.vertices==(drain ? 9774:45282),g.bytes==g.vertices*32,
              row.parts.count==(drain ? 8:1),row.images.count==(drain ? 9:3) else{throw V8PackError.invalid("surface prop ABI")}
        let raw=try Self.read(folder.appendingPathComponent(g.path),cap:2*1024*1024)
        guard raw.count==g.bytes,Self.hash(raw)==g.sha256 else{throw V8PackError.invalid("surface prop mesh")}
        let selected=drain ? Array(row.parts.prefix(4)):row.parts
        var vertices=[SIMD4<Float>](),spans=[(Range<Int>,Int)](),cursor=0
        try raw.withUnsafeBytes{b in
            for p in selected{
                guard p.firstVertex==cursor,p.vertexCount>0,p.vertexCount%3==0,p.hasUV,(0...(drain ? 1:0)).contains(p.material),cursor+p.vertexCount<=g.vertices else{throw V8PackError.invalid("surface prop parts")}
                let start=vertices.count
                for i in stride(from:p.firstVertex,to:p.firstVertex+p.vertexCount,by:3){
                    var tri=[SIMD4<Float>]();var visible=false
                    for j in i..<i+3{
                        let v=(0..<8).map{b.loadUnaligned(fromByteOffset:j*32+$0*4,as:Float.self)}
                        guard v.allSatisfy({$0.isFinite}),abs(v[0])<=(drain ? 0.251:0.401),abs(v[2])<=(drain ? 0.251:0.401) else{throw V8PackError.invalid("surface prop vertex")}
                        let lo:Float=drain ? -0.5:0,hi:Float=drain ? 1.5:1
                        guard v[6]>=lo,v[6]<=hi,v[7]>=lo,v[7]<=hi else{throw V8PackError.invalid("surface prop UV range")}
                        if v[1]>=(-0.008){visible=true}
                        let u=UInt32(((v[6]-lo)/(hi-lo)*2047).rounded()),w=UInt32(((v[7]-lo)/(hi-lo)*2047).rounded())
                        // Thin visual relief above the actual flat ground.
                        // Preserve the top atlas and dimensions; no raised obstacle.
                        let y=drain ? max(-0.002,min(0.002,v[1]+0.002)):max(0,min(0.008,v[1]*0.16))
                        tri.append(.init(v[0],y,v[2],Float(u+w*2048)))
                    }
                    if !drain || visible{vertices.append(contentsOf:tri)}
                }
                if vertices.count>start{spans.append((start..<vertices.count,p.material))}
                cursor+=p.vertexCount
            }
        }
        guard vertices.count==(drain ? 4986:45282),let buffer=vertices.withUnsafeBufferPointer({b->MTLBuffer? in
            guard let base=b.baseAddress else{return nil}
            return device.makeBuffer(bytes:base,length:vertices.count*16,options:.storageModeShared)
        }) else{throw V8PackError.invalid("surface prop allocation")}
        // Pinned source glTF texture bindings: color=1, normal=0, ARM=2;
        // worn drain color=3, normal=0, ARM=4.
        let roles=drain ? [[1,0,2],[3,0,4]]:[[1,0,2]]
        let loader=MTKTextureLoader(device:device)
        var sets=[[MTLTexture]](),cache=[String:MTLTexture](),total=buffer.length
        for indices in roles{
            var textures=[MTLTexture]()
            for (role,index) in indices.enumerated(){
                guard let entry=row.images.first(where:{$0.index==index}),entry.path=="image-"+String(index)+".jpg",entry.mime=="image/jpeg" else{throw V8PackError.invalid("surface prop texture role")}
                let cacheKey=entry.sha256+(role==0 ? "-srgb":"-linear")
                if let existing=cache[cacheKey]{textures.append(existing);continue}
                let data=try Self.read(folder.appendingPathComponent(entry.path),cap:4*1024*1024)
                guard data.count==entry.bytes,Self.hash(data)==entry.sha256 else{throw V8PackError.invalid("surface prop texture hash")}
                let texture=try loader.newTexture(data:data,options:[.SRGB:role==0,.generateMipmaps:true,.textureUsage:NSNumber(value:MTLTextureUsage.shaderRead.rawValue),.textureStorageMode:NSNumber(value:MTLStorageMode.private.rawValue)])
                let side=drain ? 1024:2048
                guard texture.width==side,texture.height==side,texture.mipmapLevelCount>1 else{throw V8PackError.invalid("surface prop texture extent")}
                total+=V14StreetTextureAccounting.bytes(texture)
                guard total<=(drain ? 36:72)*1024*1024 else{throw V8PackError.invalid("surface prop resident cap")}
                textures.append(texture);cache[cacheKey]=texture
            }
            sets.append(textures)
        }
        mesh=buffer;maps=sets;self.spans=spans
    }
    func draw(_ encoder:MTLRenderCommandEncoder){
        encoder.setVertexBuffer(mesh,offset:0,index:0)
        var authored:UInt32=isDrain ? 10:1;encoder.setVertexBytes(&authored,length:4,index:4)
        for (span,material) in spans{
            for i in 0..<3{encoder.setFragmentTexture(maps[material][i],index:13+i)}
            encoder.drawPrimitives(type:.triangle,vertexStart:span.lowerBound,vertexCount:span.count,instanceCount:1)
        }
    }
}

final class V9FurnitureRenderer {
    private let pipeline:MTLRenderPipelineState
    private let glassPipeline:MTLRenderPipelineState
    private let opaqueDepth,glassDepth:MTLDepthStencilState
    private let fallbackTexture:MTLTexture
    private let loader:V13BootstrapLoader<V9FurnitureAssets>
    private var assets:V9FurnitureAssets?
    private var hydrantLoader:V13BootstrapLoader<V14StreetPropGeometry>?
    private var hydrant:V14StreetPropGeometry?
    private var lampLoader:V13BootstrapLoader<V14StreetPropGeometry>?
    private var lamp:V14StreetPropGeometry?
    private var signalLensLoader:V13BootstrapLoader<V14SignalLensGeometry>?
    private var signalLens:V14SignalLensGeometry?
    private var escapeLoader:V13BootstrapLoader<V14StreetPropGeometry>?
    private var escapeGuard:V14StreetPropGeometry?
    private var makePropLoader:((String,Int)->V13BootstrapLoader<V14StreetPropGeometry>)?
    private var makeSignalLoader:(()->V13BootstrapLoader<V14SignalLensGeometry>)?
    private var subwayLoader:V13BootstrapLoader<V14SubwayEntrance>?
    private var subway:V14SubwayEntrance?
    private var surfaceProps=[String:V14RoadSurfaceProp]()
    private var surfaceLoaders=[String:V13BootstrapLoader<V14RoadSurfaceProp>]()
    private var makeSurfaceLoader:((Bool)->V13BootstrapLoader<V14RoadSurfaceProp>)?
    private(set) var authoredSurfaceCount=0
    private var standingAsset:V14StandingPropGPU?
    private var standingLoader:V13BootstrapLoader<V14StandingPropGPU>?
    private var standingName:String?
    private var standingReloadAfter:Double=0
    private var makeStandingLoader:((String)->V13BootstrapLoader<V14StandingPropGPU>?)?
    private(set) var authoredStandingCount=0
    private static let standingKinds:[String:(V14StandingPropPlan.Kind,Int)]=[
        "V14-Standing-Bollard":(.bollard,0),"V14-Standing-Utility":(.utility,0),"V14-Standing-Trash":(.trash,0),
        "V14-Standing-TrashAged":(.trash,1),"V14-Standing-Barrier":(.barrier,0),"V14-Standing-WallLamp":(.wallLamp,0)
    ]
    private func releaseStanding(){
        if let standingAsset{retiredKeys.formUnion(standingAsset.resources.map{$0.key});standingReloadAfter=ProcessInfo.processInfo.systemUptime+2}
        standingLoader?.cancel();standingAsset=nil;standingLoader=nil;standingName=nil
    }
    private var makeSubwayLoader:(()->V13BootstrapLoader<V14SubwayEntrance>)?
    private(set) var authoredSubwayCount=0
    private var failedAuthored=Set<String>()
    private var reloadAfter:Double=0
    private var retiredKeys=Set<ObjectIdentifier>()
    private let canReload:((Set<ObjectIdentifier>)->Bool)?
    private(set) var authoredEscapeCount=0
    private(set) var authoredEscapePlatforms=0
    private(set) var authoredEscapeFlights=0
    private(set) var authoredEscapeLadders=0
    private(set) var authoredSignalCount=0
    private(set) var authoredLampCount=0
    private(set) var synchronizedSignalCount=0
    private(set) var authoredHydrantCount=0
    var authoredReady:Int{(hydrant==nil ? 0:1)+(lamp==nil ? 0:1)}
    var trackedResources:[V12ResourceAuthority.TrackedGPUResource]{
        [hydrant,lamp,escapeGuard].compactMap{$0}.flatMap{$0.resources}+(subway?.resources ?? [])+surfaceProps.values.flatMap{$0.resources}+(standingAsset?.resources ?? [])+(signalLens.map{[V12ResourceAuthority.TrackedGPUResource(object:$0.mesh as AnyObject,bytes:$0.mesh.length)]} ?? [])+[.init(object:fallbackTexture as AnyObject,bytes:V14StreetTextureAccounting.bytes(fallbackTexture))]
    }
    private(set) var error:String?
    private(set) var pending=1
    private(set) var instanceCount=0
    var ready:Bool {assets != nil && error==nil}
    var gpuBytes:Int {
        let base=(assets?.mesh.length ?? 0)+(assets?.poses.length ?? 0)
        return base+trackedResources.reduce(0){$0+$1.bytes}
    }
    init(device:MTLDevice,library:MTLLibrary,directory:URL,depth:MTLPixelFormat,reserve:((Int)->V8StreamPermit?)?=nil,reserveBootstrap:((Int)->(() -> Void)?)?=nil,canReload:((Set<ObjectIdentifier>)->Bool)?=nil,startBootstrap:Bool=true)throws{
        self.canReload=canReload
        let d=MTLRenderPipelineDescriptor()
        guard let vs=library.makeFunction(name:"nycV9FurnitureVertex"),let fs=library.makeFunction(name:"nycV13FurnitureFragment") else{throw V8PackError.invalid("Furniture shader")}
        d.vertexFunction=vs;d.fragmentFunction=fs;d.colorAttachments[0].pixelFormat = .rgba16Float;d.depthAttachmentPixelFormat=depth
        pipeline=try device.makeRenderPipelineState(descriptor:d)
        let blend=d.colorAttachments[0]!
        blend.isBlendingEnabled=true;blend.sourceRGBBlendFactor = .sourceAlpha;blend.destinationRGBBlendFactor = .oneMinusSourceAlpha
        blend.sourceAlphaBlendFactor = .one;blend.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        glassPipeline=try device.makeRenderPipelineState(descriptor:d)
        let dd=MTLDepthStencilDescriptor();dd.depthCompareFunction = .less;dd.isDepthWriteEnabled=true
        guard let solid=device.makeDepthStencilState(descriptor:dd) else{throw V8PackError.invalid("street solid depth")}
        dd.isDepthWriteEnabled=false
        guard let glass=device.makeDepthStencilState(descriptor:dd) else{throw V8PackError.invalid("street glass depth")}
        opaqueDepth=solid;glassDepth=glass
        let td=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rgba8Unorm,width:1,height:1,mipmapped:false)
        td.storageMode = .shared;td.usage = .shaderRead
        guard let fallback=device.makeTexture(descriptor:td) else{throw V8PackError.invalid("furniture texture fallback")}
        let pixel:[UInt8]=[128,128,255,255]
        pixel.withUnsafeBytes{fallback.replace(region:MTLRegionMake2D(0,0,1,1),mipmapLevel:0,withBytes:$0.baseAddress!,bytesPerRow:4)}
        fallbackTexture=fallback
        let admission:((Int)->V13BootstrapReservation?)?
        if let reserve,let reserveBootstrap{
            admission={bytes in
                guard let permit=reserve(0) else{return nil}
                guard let finish=reserveBootstrap(bytes) else{permit.finish();return nil}
                return .init(completed:{permit.finish()},release:{finish();withExtendedLifetime(permit){}})
            }
        }else{admission=nil}
        loader=V13BootstrapLoader(candidate:reserve != nil,estimate:{
            Result{
                let indexBytes=try V14BlockFile.logicalSize(url:directory.appendingPathComponent("furniture.index.json"),maximum:32*1024*1024)
                let meshBytes=try V14BlockFile.logicalSize(url:directory.appendingPathComponent("furniture-mesh.bin"),maximum:64*1024*1024)
                let poseBytes=try V14BlockFile.logicalSize(url:directory.appendingPathComponent("furniture-poses.bin"),maximum:128*1024*1024)
                return try V13BootstrapBudget.estimate([(bytes:indexBytes,multiplier:4),(bytes:meshBytes,multiplier:2),(bytes:poseBytes,multiplier:2),(bytes:3*V14BlockFile.blockBytes+1,multiplier:1)])
            }
        },admit:nil,trackedAdmit:admission,load:{Result{try V9FurnitureAssets(device:device,directory:directory)}})
        if startBootstrap{_=loader.poll()}
        if !ProcessInfo.processInfo.arguments.contains("--nyc-v14-disable-street-props") && FileManager.default.fileExists(atPath:directory.appendingPathComponent("V14Infrastructure/INFRASTRUCTURE.json").path){
            makePropLoader={id,bytes in
                V13BootstrapLoader(candidate:reserve != nil,estimate:{.success(bytes)},admit:reserveBootstrap,load:{Result{try V14StreetPropGeometry(device:device,directory:directory,id:id)}})
            }
            makeSignalLoader={
                V13BootstrapLoader(candidate:reserve != nil,estimate:{.success(256*1024)},admit:reserveBootstrap,load:{Result{try V14SignalLensGeometry(device:device,directory:directory)}})
            }
            makeStandingLoader={name in
                guard let (kind,variant)=Self.standingKinds[name] else{return nil}
                return V13BootstrapLoader(candidate:reserve != nil,estimate:{.success(40*1024*1024)},admit:reserveBootstrap,load:{Result{
                    try V14StandingPropGPU(device:device,root:directory.appendingPathComponent("V14Environment"),kind:kind,variant:variant,budget:24*1024*1024)
                }})
            }
            makeSurfaceLoader={drain in
                V13BootstrapLoader(candidate:reserve != nil,estimate:{.success((drain ? 48:100)*1024*1024)},admit:reserveBootstrap,load:{Result{try V14RoadSurfaceProp(device:device,world:directory,drain:drain)}})
            }
            makeSubwayLoader={
                V13BootstrapLoader(candidate:reserve != nil,estimate:{.success(20*1024*1024)},admit:reserveBootstrap,load:{Result{try V14SubwayEntrance(device:device,directory:directory)}})
            }
        }
    }
    // Keep the city furniture base pack and collider-sized fallback.
    // Only high-detail optional assets are retired during indoor residence.
    func suspendAuthored(now:Double){
        for asset in [hydrant,lamp,escapeGuard].compactMap({$0}){
            retiredKeys.formUnion(asset.resources.map{$0.key})
        }
        if let signalLens{retiredKeys.insert(ObjectIdentifier(signalLens.mesh as AnyObject))}
        if let subway{retiredKeys.formUnion(subway.resources.map{$0.key})}
        subwayLoader?.cancel();subway=nil;subwayLoader=nil
        for asset in surfaceProps.values{retiredKeys.formUnion(asset.resources.map{$0.key})}
        surfaceLoaders.values.forEach{$0.cancel()};surfaceProps.removeAll();surfaceLoaders.removeAll();releaseStanding()
        hydrantLoader?.cancel();lampLoader?.cancel();signalLensLoader?.cancel();escapeLoader?.cancel()
        hydrant=nil;hydrantLoader=nil;lamp=nil;lampLoader=nil;signalLens=nil;signalLensLoader=nil;escapeGuard=nil;escapeLoader=nil
        reloadAfter=max(reloadAfter,now+5)
    }
    func startBootstrap(){_=loader.poll()}
    func serviceBootstrap(){
        if let r=loader.poll(){pending=0;switch r{case .success(let a):assets=a;case .failure(let e):error=e.localizedDescription}}
    }
    // Drain already-started optional loaders independently of render admission.
    // This does not enqueue new work or alter spatial selection.
    func serviceAuthoredReplies(start:Bool=true){
        if let result=hydrantLoader?.poll(allowStart:start){hydrantLoader=nil;switch result{case .success(let h):hydrant=h;case .failure:failedAuthored.insert("fire-hydrant")}}
        if let result=lampLoader?.poll(allowStart:start){lampLoader=nil;switch result{case .success(let h):lamp=h;case .failure:failedAuthored.insert("street_lamp_01")}}
        if let result=signalLensLoader?.poll(allowStart:start){signalLensLoader=nil;switch result{case .success(let h):signalLens=h;case .failure:failedAuthored.insert("traffic-signal-lenses")}}
        if let result=escapeLoader?.poll(allowStart:start){escapeLoader=nil;switch result{case .success(let h):escapeGuard=h;case .failure:failedAuthored.insert("modular_fire_escape")}}
        if let result=subwayLoader?.poll(allowStart:start){subwayLoader=nil;switch result{case .success(let h):subway=h;case .failure(let error):failedAuthored.insert("subway-entrance");print("V14_SUBWAY_ASSET_REJECTED",error)}}
        // Spatial loaders are started only by the normal spatial policy.
        for name in Array(surfaceLoaders.keys){
            if let result=surfaceLoaders[name]?.poll(allowStart:false){
                surfaceLoaders.removeValue(forKey:name)
                switch result{case .success(let prop):surfaceProps[name]=prop;case .failure(let error):failedAuthored.insert(name);print("V14_SURFACE_ASSET_REJECTED",name,error)}
            }
        }
        if let name=standingName,let result=standingLoader?.poll(allowStart:false){
            standingLoader=nil
            switch result{case .success(let asset):standingAsset=asset;case .failure(let error):failedAuthored.insert(name);print("V14_STANDING_ASSET_REJECTED",name,error)}
        }
    }
    func draw(encoder:MTLRenderCommandEncoder,params:SIMD4<Float>,mode:SIMD4<Float>,pressure:UInt32,signals:[V14StreetSignalSample]=[])->Int{
        serviceBootstrap()
        instanceCount=0;authoredHydrantCount=0;authoredLampCount=0;synchronizedSignalCount=0;authoredSignalCount=0;authoredEscapeCount=0;authoredEscapePlatforms=0;authoredEscapeFlights=0;authoredEscapeLadders=0;authoredSubwayCount=0;authoredSurfaceCount=0;authoredStandingCount=0
        guard let a=assets else{return 0}
        let now=ProcessInfo.processInfo.systemUptime
        if pressure>=1{
            suspendAuthored(now:now)
        }else if now>=reloadAfter && (canReload?(retiredKeys) ?? true){
            retiredKeys.removeAll(keepingCapacity:true)
            if hydrant==nil && hydrantLoader==nil && !failedAuthored.contains("fire-hydrant"){hydrantLoader=makePropLoader?("fire-hydrant",64*1024*1024)}
            if lamp==nil && lampLoader==nil && !failedAuthored.contains("street_lamp_01"){lampLoader=makePropLoader?("street_lamp_01",40*1024*1024)}
            if signalLens==nil && signalLensLoader==nil && !failedAuthored.contains("traffic-signal-lenses"){signalLensLoader=makeSignalLoader?()}
            if escapeGuard==nil && escapeLoader==nil && !failedAuthored.contains("modular_fire_escape"){escapeLoader=makePropLoader?("modular_fire_escape",64*1024*1024)}
            if subway==nil && subwayLoader==nil && !failedAuthored.contains("subway-entrance") && a.index.types.contains(where:{$0.name=="V14-Subway-Entrance"}){
                subwayLoader=makeSubwayLoader?()
            }
            serviceAuthoredReplies()
        }
        let radius:Double=pressure>=2 ? 192:pressure==1 ? 320:576
        let x=Double(params.x),z=Double(params.y)
        var u=params,m=mode,triangles=0
        let signalIndex=V14StreetSignalIndex(signals)
        var selectedLamps=Set<SIMD4<Float>>()
        if let lamp,mode.w<0.5,pressure==0{
            var posts=Set<SIMD4<Float>>(),globes=Set<SIMD4<Float>>()
            for g in a.index.groups where g.minX<=x+20 && g.maxX>=x-20 && g.minZ<=z+20 && g.maxZ>=z-20{
                let name=a.index.types[g.type].name
                guard name=="V14-Pedestrian-Post" || name=="V14-Pedestrian-Globe" else{continue}
                let records=a.poses.contents().advanced(by:g.offset).assumingMemoryBound(to:SIMD4<Float>.self)
                for i in 0..<g.count{
                    let p=records[i*5+3],dx=p.x-params.x,dz=p.z-params.y
                    guard dx*dx+dz*dz<=400 else{continue}
                    if name=="V14-Pedestrian-Post"{posts.insert(p)}else{globes.insert(p)}
                }
            }
            func distance(_ p:SIMD4<Float>)->Float{let dx=p.x-params.x,dz=p.z-params.y;return dx*dx+dz*dz}
            let nearest=posts.intersection(globes).sorted{a,b in
                let da=distance(a),db=distance(b)
                if da != db{return da<db};if a.x != b.x{return a.x<b.x};return a.z<b.z
            }
            selectedLamps=Set(nearest.prefix(min(2,62000/max(1,lamp.vertices/3))))
        }
        // Select by observer distance, not compiler/group iteration order.
        // Keep the existing authored-triangle budget and all fallback sites.
        var selectedHydrants=Set<Int>()
        if let h=hydrant,mode.w<0.5,pressure==0{
            var nearest:[(offset:Int,distance:Float)]=[]
            let limit=min(2,100000/max(1,h.vertices/3))
            if limit>0{
                for g in a.index.groups where g.minX<=x+12 && g.maxX>=x-12 && g.minZ<=z+12 && g.maxZ>=z-12{
                    guard a.index.types[g.type].name=="V14-Curb-Hydrant" else{continue}
                    let records=a.poses.contents().advanced(by:g.offset).assumingMemoryBound(to:SIMD4<Float>.self)
                    for i in 0..<g.count{
                        let p=records[i*5+3],dx=p.x-params.x,dz=p.z-params.y
                        let d=dx*dx+dz*dz
                        guard d<=144 else{continue}
                        let offset=g.offset+i*80
                        nearest.append((offset:offset,distance:d))
                        nearest.sort{a,b in a.distance==b.distance ? a.offset<b.offset:a.distance<b.distance}
                        if nearest.count>limit{nearest.removeLast()}
                    }
                }
                selectedHydrants=Set(nearest.map{$0.offset})
            }
        }
        // Select nearest complete floor instances once; no per-draw mesh scan.
        var selectedEscapes=Set<Int>(),selectedFlights=Set<Int>()
        if escapeGuard != nil,mode.w<0.5,pressure==0{
            var nearest:[(offset:Int,distance:Float,height:Float,flight:Bool)]=[]
            for g in a.index.groups where g.minX<=x+20 && g.maxX>=x-20 && g.minZ<=z+20 && g.maxZ>=z-20{
                guard a.escapeRetained[g.type] != nil else{continue}
                let records=a.poses.contents().advanced(by:g.offset).assumingMemoryBound(to:SIMD4<Float>.self)
                for i in 0..<g.count{
                    let q=records[i*5+3],dx=q.x-params.x,dz=q.z-params.y,d=dx*dx+dz*dz
                    guard d.isFinite,d<=400,q.y.isFinite else{continue}
                    nearest.append((g.offset+i*80,d,q.y,a.escapeRetainedWithFlight[g.type] != nil))
                    nearest.sort{l,r in
                        if l.distance != r.distance{return l.distance<r.distance}
                        if l.height != r.height{return l.height<r.height}
                        return l.offset<r.offset
                    }
                    if nearest.count>12{nearest.removeLast()}
                }
            }
            selectedEscapes=Set(nearest.map{$0.offset})
            selectedFlights=Set(nearest.filter{$0.flight}.prefix(4).map{$0.offset})
        }
        // Match the three original groups to one exact site; never remove
        // an orphan fixture or replace a distant entrance.
        var subwaySites=[SIMD2<Float>]()
        if subway != nil,mode.w<0.5,pressure==0{
            var candidates=[SIMD2<Float>](),posts=[SIMD2<Float>](),globes=[SIMD2<Float>]()
            for g in a.index.groups where g.minX<=x+40 && g.maxX>=x-40 && g.minZ<=z+40 && g.maxZ>=z-40{
                let name=a.index.types[g.type].name
                guard name=="V14-Subway-Entrance" || name=="V14-Subway-Post" || name=="V14-Subway-Globe" else{continue}
                let records=a.poses.contents().advanced(by:g.offset).assumingMemoryBound(to:SIMD4<Float>.self)
                for i in 0..<g.count{
                    let q=records[i*5+3],v=SIMD2(q.x,q.z)
                    if name=="V14-Subway-Entrance"{candidates.append(v)}
                    else if name=="V14-Subway-Post"{posts.append(v)}
                    else{globes.append(v)}
                }
            }
            func distance(_ q:SIMD2<Float>)->Float{let dx=q.x-params.x,dz=q.y-params.y;return dx*dx+dz*dz}
            func same(_ a:SIMD2<Float>,_ b:SIMD2<Float>)->Bool{abs(a.x-b.x)<0.01 && abs(a.y-b.y)<0.01}
            for q in candidates.sorted(by:{distance($0)<distance($1)}) where distance(q)<=900{
                let pair=[q+SIMD2<Float>(-0.85,2.9),q+SIMD2<Float>(0.85,2.9)]
                if pair.allSatisfy({v in posts.filter{same($0,v)}.count==1 && globes.filter{same($0,v)}.count==1}){subwaySites.append(q)}
                if subwaySites.count==4{break}
            }
        }
        // Nearest-only detail, no additional authored allocations until
        // a validated site is actually within the observer's local radius.
        var selectedSurface=[String:Set<Int>]()
        if pressure==0,mode.w<0.5,now>=reloadAfter,(canReload?(retiredKeys) ?? true){
            for name in ["V14-Road-Manhole","V14-Road-Drain"]{
                var nearest=[(Int,Float)]()
                for g in a.index.groups where a.index.types[g.type].name==name && g.minX<=x+14 && g.maxX>=x-14 && g.minZ<=z+14 && g.maxZ>=z-14{
                    let records=a.poses.contents().advanced(by:g.offset).assumingMemoryBound(to:SIMD4<Float>.self)
                    for i in 0..<g.count{
                        let q=records[i*5+3],dx=q.x-params.x,dz=q.z-params.y,d=dx*dx+dz*dz
                        guard d<=196 else{continue};nearest.append((g.offset+i*80,d))
                    }
                }
                nearest.sort{l,r in l.1==r.1 ? l.0<r.0:l.1<r.1}
                if nearest.isEmpty{
                    if let asset=surfaceProps.removeValue(forKey:name){retiredKeys.formUnion(asset.resources.map{$0.key})}
                    surfaceLoaders.removeValue(forKey:name)?.cancel();continue
                }
                if surfaceProps[name]==nil && surfaceLoaders[name]==nil && !failedAuthored.contains(name){
                    surfaceLoaders[name]=makeSurfaceLoader?(name=="V14-Road-Drain")
                }
                if let result=surfaceLoaders[name]?.poll(){
                    surfaceLoaders.removeValue(forKey:name)
                    switch result{case .success(let prop):surfaceProps[name]=prop;case .failure(let error):failedAuthored.insert(name);print("V14_SURFACE_ASSET_REJECTED",name,error)}
                }
                if surfaceProps[name] != nil{selectedSurface[name]=Set(nearest.prefix(2).map{$0.0})}
            }
        }
        // Only one standing material set resident, with hysteresis.
        // Distant and pressure LODs retain the same collider-sized fallback.
        var standingSites=Set<Int>()
        if pressure==0 && mode.w<0.5 && now>=reloadAfter{
            var candidates=[(String,Int,Float)]()
            for g in a.index.groups where g.minX<=x+22 && g.maxX>=x-22 && g.minZ<=z+22 && g.maxZ>=z-22{
                let name=a.index.types[g.type].name
                guard Self.standingKinds[name] != nil,!failedAuthored.contains(name) else{continue}
                let records=a.poses.contents().advanced(by:g.offset).assumingMemoryBound(to:SIMD4<Float>.self)
                for i in 0..<g.count{
                    let p=records[i*5+3],dx=p.x-params.x,dz=p.z-params.y,d=dx*dx+dz*dz
                    if d<=484{candidates.append((name,g.offset+i*80,d))}
                }
            }
            candidates.sort{$0.2==$1.2 ? $0.1<$1.1:$0.2<$1.2}
            let desired=candidates.first(where:{$0.0==standingName && $0.2<=484})?.0 ?? candidates.first?.0
            if desired != standingName{releaseStanding()}
            if let desired,now>=standingReloadAfter,(canReload?(retiredKeys) ?? true){
                if standingAsset==nil && standingLoader==nil{
                    standingName=desired;standingLoader=makeStandingLoader?(desired)
                }
                if let result=standingLoader?.poll(){
                    standingLoader=nil
                    switch result{case .success(let asset):standingAsset=asset;case .failure(let error):failedAuthored.insert(desired);print("V14_STANDING_ASSET_REJECTED",desired,error)}
                }
                if standingAsset != nil{standingSites=Set(candidates.filter{$0.0==desired && $0.2<=256}.prefix(2).map{$0.1})}
            }
        }
        var dark:UInt32=0
        func bindOriginal(){var original:UInt32=0;encoder.setVertexBytes(&original,length:4,index:4);for i in 13...15{encoder.setFragmentTexture(fallbackTexture,index:i)}}
        bindOriginal()
        encoder.setFragmentBytes(&dark,length:4,index:15)
        encoder.setRenderPipelineState(pipeline);encoder.setCullMode(.none)
        encoder.setVertexBytes(&u,length:16,index:1);encoder.setVertexBytes(&m,length:16,index:3)
        for g in a.index.groups{
            if g.minX>x+radius || g.maxX<x-radius || g.minZ>z+radius || g.maxZ<z-radius{continue}
            let t=a.index.types[g.type]
            encoder.setVertexBuffer(a.mesh,offset:t.offset,index:0)
            func submit(_ start:Int,_ count:Int){
                guard count>0 else{return}
                encoder.setVertexBuffer(a.poses,offset:g.offset+start*80,index:2)
                encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:t.vertices,instanceCount:count)
                instanceCount+=count;triangles+=count*t.vertices/3
            }
            let proxy=t.name=="Architecture-EscapeProxy",detail=t.name.hasPrefix("Architecture-Escape-")
            if let prop=standingAsset,t.name==standingName,!standingSites.isEmpty{
                var start=0
                for i in 0..<g.count where standingSites.contains(g.offset+i*80){
                    submit(start,i-start)
                    encoder.setVertexBuffer(a.poses,offset:g.offset+i*80,index:2)
                    prop.draw(encoder,opaque:pipeline,glass:glassPipeline,depth:opaqueDepth,glassDepth:glassDepth)
                    bindOriginal();encoder.setVertexBuffer(a.mesh,offset:t.offset,index:0)
                    triangles+=prop.triangles;instanceCount+=1;authoredStandingCount+=1;start=i+1
                }
                submit(start,g.count-start)
            }else if let prop=surfaceProps[t.name],let sites=selectedSurface[t.name],!sites.isEmpty{
                var start=0
                for i in 0..<g.count where sites.contains(g.offset+i*80){
                    submit(start,i-start)
                    encoder.setVertexBuffer(a.poses,offset:g.offset+i*80,index:2)
                    prop.draw(encoder)
                    bindOriginal();encoder.setVertexBuffer(a.mesh,offset:t.offset,index:0)
                    triangles+=prop.vertices/3;instanceCount+=1;authoredSurfaceCount+=1;start=i+1
                }
                submit(start,g.count-start)
            }else if let subway,!subwaySites.isEmpty,["V14-Subway-Entrance","V14-Subway-Post","V14-Subway-Globe"].contains(t.name){
                let records=a.poses.contents().advanced(by:g.offset).assumingMemoryBound(to:SIMD4<Float>.self)
                let entrance=t.name=="V14-Subway-Entrance"
                var start=0
                for i in 0..<g.count{
                    let p=records[i*5+3]
                    let matched=subwaySites.contains{q in
                        entrance ? abs(q.x-p.x)<0.01 && abs(q.y-p.z)<0.01 :
                        abs(abs(q.x-p.x)-0.85)<0.01 && abs(q.y+2.9-p.z)<0.01
                    }
                    guard matched else{continue}
                    submit(start,i-start)
                    if entrance{
                        encoder.setVertexBuffer(a.poses,offset:g.offset+i*80,index:2)
                        subway.draw(encoder)
                        bindOriginal();encoder.setVertexBuffer(a.mesh,offset:t.offset,index:0)
                        triangles+=subway.vertices/3;instanceCount+=1;authoredSubwayCount+=1
                    }
                    start=i+1
                }
                submit(start,g.count-start)
            }else if (t.name=="V14-Pedestrian-Post" || t.name=="V14-Pedestrian-Globe"),let lamp,!selectedLamps.isEmpty{
                let records=a.poses.contents().advanced(by:g.offset).assumingMemoryBound(to:SIMD4<Float>.self)
                var start=0
                for i in 0..<g.count where selectedLamps.contains(records[i*5+3]){
                    submit(start,i-start)
                    if t.name=="V14-Pedestrian-Post"{
                        lamp.bind(encoder)
                        encoder.setVertexBuffer(lamp.mesh,offset:0,index:0)
                        encoder.setVertexBuffer(a.poses,offset:g.offset+i*80,index:2)
                        encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:lamp.vertices,instanceCount:1)
                        bindOriginal();encoder.setVertexBuffer(a.mesh,offset:t.offset,index:0)
                        triangles+=lamp.vertices/3;instanceCount+=1;authoredLampCount+=1
                    }
                    start=i+1
                }
                submit(start,g.count-start)
            }else if (t.name=="V14-Avenue-Signal-Lens" || t.name=="V14-Street-Signal-Lens"),mode.w<0.5,!signals.isEmpty,g.minX<=x+180,g.maxX>=x-180,g.minZ<=z+180,g.maxZ>=z-180{
                let records=a.poses.contents().advanced(by:g.offset).assumingMemoryBound(to:SIMD4<Float>.self)
                var start=0,current:UInt32=0
                var authored=false
                func submitPhase(_ from:Int,_ count:Int,_ phase:UInt32,_ useSource:Bool){
                    guard count>0 else{return}
                    var value=phase;encoder.setFragmentBytes(&value,length:4,index:15)
                    if useSource,let lens=signalLens{
                        encoder.setVertexBuffer(lens.mesh,offset:0,index:0)
                        encoder.setVertexBuffer(a.poses,offset:g.offset+from*80,index:2)
                        encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:lens.vertices,instanceCount:count)
                        encoder.setVertexBuffer(a.mesh,offset:t.offset,index:0)
                        instanceCount+=count;triangles+=count*lens.vertices/3;authoredSignalCount+=count
                    }else{submit(from,count)}
                    if phase != 0{synchronizedSignalCount+=count}
                }
                for i in 0..<g.count{
                    let p=records[i*5+3],dx=p.x-params.x,dz=p.z-params.y
                    let junction=records[i*5+4]
                    let state=dx*dx+dz*dz<=32400 ? signalIndex.resolve(x:junction.z,z:junction.w,avenue:t.name=="V14-Avenue-Signal-Lens"):0
                    let useSource=signalLens != nil && pressure==0 && state != 0 && dx*dx+dz*dz<=1600
                    if state != current || useSource != authored{submitPhase(start,i-start,current,authored);start=i;current=state;authored=useSource}
                }
                submitPhase(start,g.count-start,current,authored);encoder.setFragmentBytes(&dark,length:4,index:15)
            }else if t.name=="V14-Curb-Hydrant",let h=hydrant,mode.w<0.5,pressure==0,
               g.minX<=x+12,g.maxX>=x-12,g.minZ<=z+12,g.maxZ>=z-12{
                // Only replace exact, visible source instances; preserve all
                // other original placements and never draw both LODs at once.
                let records=a.poses.contents().advanced(by:g.offset).assumingMemoryBound(to:SIMD4<Float>.self)
                var start=0
                for i in 0..<g.count{
                    guard selectedHydrants.contains(g.offset+i*80) else{continue}
                    submit(start,i-start)
                    h.bind(encoder,aged:V14StreetPropGeometry.agedSite(records[i*5+3]))
                    encoder.setVertexBuffer(h.mesh,offset:0,index:0)
                    encoder.setVertexBuffer(a.poses,offset:g.offset+i*80,index:2)
                    encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:h.vertices,instanceCount:1)
                    bindOriginal();encoder.setVertexBuffer(a.mesh,offset:t.offset,index:0)
                    instanceCount+=1;triangles+=h.vertices/3;authoredHydrantCount+=1;start=i+1
                }
                submit(start,g.count-start)
            }else if proxy || detail{
                // Packed Float32 anchor is identical across both LODs.
                // No discarded LOD vertices are submitted.
                let records=a.poses.contents().advanced(by:g.offset).assumingMemoryBound(to:SIMD4<Float>.self)
                if detail,let guardMesh=escapeGuard,let retained=a.escapeRetained[g.type],!selectedEscapes.isEmpty{
                    // Source geometry replaces deck/guard, and at most four flights.
                    // Only bottom-floor templates receive the authored ladder.
                    // All unselected floors keep their complete native LOD.
                    V13EscapeLOD.forEachRun(count:g.count,focus:SIMD2(params.x,params.y),detail:true,origin:{records[$0*5+3]}){from,count in
                        var start=from
                        for i in from..<from+count{
                            guard selectedEscapes.contains(g.offset+i*80) else{continue}
                            submit(start,i-start)
                            encoder.setVertexBuffer(a.poses,offset:g.offset+i*80,index:2)
                            let replaceFlight=selectedFlights.contains(g.offset+i*80)
                            let native=replaceFlight ? (a.escapeRetainedWithFlight[g.type] ?? retained):retained
                            for range in native{
                                encoder.drawPrimitives(type:.triangle,vertexStart:range.lowerBound,vertexCount:range.count,instanceCount:1)
                            }
                            encoder.setVertexBuffer(guardMesh.mesh,offset:0,index:0)
                            guardMesh.bind(encoder,component:2)
                            encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:2796,instanceCount:1)
                            guardMesh.bind(encoder,component:3)
                            encoder.drawPrimitives(type:.triangle,vertexStart:4932,vertexCount:3732,instanceCount:1)
                            if replaceFlight{
                                guardMesh.bind(encoder,component:t.name.hasPrefix("Architecture-Escape-1-") ? 5:4)
                                encoder.drawPrimitives(type:.triangle,vertexStart:8664,vertexCount:17430,instanceCount:1)
                                authoredEscapeFlights+=1
                            }
                            let replaceLadder=a.escapeLadderTypes.contains(g.type)
                            if replaceLadder{
                                guardMesh.bind(encoder,component:6)
                                encoder.drawPrimitives(type:.triangle,vertexStart:26094,vertexCount:1896,instanceCount:1)
                                authoredEscapeLadders+=1
                            }
                            bindOriginal();encoder.setVertexBuffer(a.mesh,offset:t.offset,index:0)
                            triangles+=(native.reduce(0){$0+$1.count}+2796+3732+(replaceFlight ? 17430:0)+(replaceLadder ? 1896:0))/3
                            instanceCount+=1;authoredEscapeCount+=1;authoredEscapePlatforms+=1;start=i+1
                        }
                        submit(start,from+count-start)
                    }
                }else{
                    V13EscapeLOD.forEachRun(count:g.count,focus:SIMD2(params.x,params.y),detail:detail,origin:{records[$0*5+3]},submit:submit)
                }
            }else{submit(0,g.count)}
        }
        return triangles
    }
}
