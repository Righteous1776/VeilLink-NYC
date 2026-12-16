import Foundation
import CryptoKit
import Metal
import simd

private struct V9TreeIndex:Decodable {
    struct Template:Decodable {let name:String;let offset,vertices:Int}
    struct Mip:Decodable {let width,offset,bytes:Int}
    struct File:Decodable {let bytes:Int;let sha256:String}
    let schema:String;let types:[Template];let mips:[Mip];let count:Int
    let files:[String:File]
    let sourceSitesSHA256:String
}
private struct V9TreePlacement:Decodable {
    let matrix,tint,center:[Float];let tier:Int;let types:[Int]
}
private struct V9TreeInstance {
    let a,b,c,d,tint:SIMD4<Float>
}
private final class V9TreeAssets {
    struct Site {
        let instance:V9TreeInstance;let center:SIMD3<Float>;let tier:Int;let types:[Int];let radius:Float
    }
    let index:V9TreeIndex;let mesh:MTLBuffer;let atlas:MTLTexture
    let sites:[Site];let cells:[V8CellID:[Int]]
    let gpuBytes:Int
    let excludedRoadSites:Int
    init(device:MTLDevice,directory:URL)throws {
        func require(_ pass:Bool,_ reason:String)throws {if !pass{throw V8PackError.invalid(reason)}}
        func read(_ name:String,_ max:Int)throws->Data {
            let url=directory.appendingPathComponent(name)
            let size=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
            try require(size>0 && size<=max,"Tree file size "+name)
            return try Data(contentsOf:url)
        }
        func digest(_ b:Data)->String{SHA256.hash(data:b).map{String(format:"%02x",$0)}.joined()}
        let idx=try JSONDecoder().decode(V9TreeIndex.self,from:read("trees.index.json",64*1024))
        try require(idx.schema=="nyc-native-trees.v1" && idx.types.count==15 && idx.mips.count==11 && idx.count>100 && idx.count<=100_000,"Tree index")
        func verified(_ name:String,_ max:Int)throws->Data {
            guard let meta=idx.files[name] else{throw V8PackError.invalid("Tree metadata "+name)}
            return try V14BlockFile.verifiedData(url:directory.appendingPathComponent(name),expected:meta.bytes,maximum:max,sha256:meta.sha256)
        }
        let data=try verified("trees-mesh.bin",64*1024*1024)
        let rgba=try verified("trees-atlas.bin",8*1024*1024)
        let poses=try verified("trees-placements.json",64*1024*1024)
        try require(digest(try read("world-tree-sites.json",32*1024*1024))==idx.sourceSitesSHA256,"Tree source sites")
        var offset=0
        for t in idx.types {
            try require(t.offset==offset && t.vertices>0 && t.vertices%3==0 && t.vertices<1_000_000,"Tree mesh span")
            offset+=t.vertices*48
        }
        try require(offset==data.count,"Tree mesh extent")
        guard let buf=data.withUnsafeBytes({raw -> MTLBuffer? in
            guard let p=raw.baseAddress else{return nil}
            return device.makeBuffer(bytes:p,length:raw.count,options:.storageModeShared)
        }) else{throw V8PackError.invalid("Tree mesh allocation")}
        let desc=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rgba8Unorm,width:1024,height:1024,mipmapped:true)
        desc.storageMode = .shared;desc.usage=[.shaderRead]
        guard let tex=device.makeTexture(descriptor:desc) else{throw V8PackError.invalid("Tree atlas allocation")}
        offset=0
        for (i,m) in idx.mips.enumerated(){
            let w=1024>>i
            try require(m.width==w && m.offset==offset && m.bytes==w*w*4 && offset+m.bytes<=rgba.count,"Tree mip span")
            rgba.withUnsafeBytes{raw in
                tex.replace(region:MTLRegionMake2D(0,0,w,w),mipmapLevel:i,withBytes:raw.baseAddress!.advanced(by:m.offset),bytesPerRow:w*4)
            }
            offset+=m.bytes
        }
        try require(offset==rgba.count,"Tree atlas extent")
        let placements=try JSONDecoder().decode([V9TreePlacement].self,from:poses)
        try require(placements.count==idx.count,"Tree placement count")
        let corridor=try V14LaneCorridor(directory:directory)
        var excluded=0
        var list=[Site](),map=[V8CellID:[Int]]()
        func f4(_ a:[Float],_ i:Int)->SIMD4<Float>{SIMD4(a[i],a[i+1],a[i+2],a[i+3])}
        for p in placements {
            try require(p.matrix.count==16 && p.tint.count==4 && p.center.count==3 && p.types.count==3 &&
                (0...2).contains(p.tier) && p.types.allSatisfy{(0..<15).contains($0)} &&
                (p.matrix+p.tint+p.center).allSatisfy{$0.isFinite && abs($0)<=1_000_000},"Tree placement")
            let a=f4(p.matrix,0),b=f4(p.matrix,4),c=f4(p.matrix,8),d=f4(p.matrix,12)
            // Test the trunk origin, never the crown center. Leave raised
            // planters and other non-ground-level source vegetation intact.
            if d.y >= -0.1 && d.y <= 0.4 && corridor.contains(x:Double(d.x),z:Double(d.z)){
                excluded+=1;continue
            }
            let radius=20*max(simd_length(a.xyz),max(simd_length(b.xyz),simd_length(c.xyz)))
            let center=SIMD3<Float>(p.center[0],p.center[1],p.center[2])
            let id=V8CellID(x:Int32(floor(center.x/200)),z:Int32(floor(center.z/200)))
            map[id,default:[]].append(list.count)
            list.append(Site(instance:.init(a:a,b:b,c:c,d:d,tint:f4(p.tint,0)),center:center,tier:p.tier,types:p.types,radius:radius))
        }
        index=idx;mesh=buf;atlas=tex;sites=list;cells=map;gpuBytes=data.count+rgba.count;excludedRoadSites=excluded
        print("V14_TREE_LANE_EXCLUSION original=\(placements.count) excluded=\(excluded) visible=\(list.count)")
    }
}
private extension SIMD4 where Scalar==Float {
    var xyz:SIMD3<Float>{SIMD3(x,y,z)}
}
final class V9TreeRenderer {
    private let pipeline:MTLRenderPipelineState
    private let loader:V13BootstrapLoader<V9TreeAssets>
    private var assets:V9TreeAssets?
    private var groups=[(type:Int,count:Int,offset:Int)]()
    private var instances:MTLBuffer?
    private var last=SIMD3<Float>(repeating:.infinity)
    private var lastYaw:Float = .infinity
    private var lastPitch:Float = .infinity
    private var lastAspect:Float = .infinity
    private var lastMode:Float = .infinity
    private var lastFirstPerson=false
    private var lastPressure:UInt32=99
    private var levels=[UInt8]()
    private(set) var error:String?
    private(set) var pending=1
    private(set) var gpuBytes=0
    private(set) var cpuBytes=0
    private(set) var triangleCount=0
    var ready:Bool {assets != nil && error==nil}
    init(device:MTLDevice,library:MTLLibrary,directory:URL,depth:MTLPixelFormat,reserve:((Int)->V8StreamPermit?)?=nil,reserveBootstrap:((Int)->(() -> Void)?)?=nil,startBootstrap:Bool=true)throws {
        let d=MTLRenderPipelineDescriptor()
        d.vertexFunction=library.makeFunction(name:"nycV9TreeVertex")
        d.fragmentFunction=library.makeFunction(name:"nycV9TreeFragment")
        d.colorAttachments[0].pixelFormat = .rgba16Float;d.depthAttachmentPixelFormat=depth
        pipeline=try device.makeRenderPipelineState(descriptor:d)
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
                let assets:[(String,Int,Int)]=[("trees.index.json",64*1024,4),("trees-mesh.bin",64*1024*1024,2),("trees-atlas.bin",8*1024*1024,2),("trees-placements.json",64*1024*1024,4),("world-tree-sites.json",32*1024*1024,1),("actors.index.json",32*1024*1024,4)]
                var files=try assets.map{row in
                    (bytes:try V14BlockFile.logicalSize(url:directory.appendingPathComponent(row.0),maximum:row.1),multiplier:row.2)
                }
                files.append((bytes:3*V14BlockFile.blockBytes+1,multiplier:1))
                return try V13BootstrapBudget.estimate(files)
            }
        },admit:nil,trackedAdmit:admission,load:{Result{try V9TreeAssets(device:device,directory:directory)}})
        if startBootstrap{_=loader.poll()}
    }
    // Consume completed bootstrap work even if no render command can be admitted.
    func startBootstrap(){_=loader.poll()}
    func serviceBootstrap(){
        if let r=loader.poll(){
            pending=0
            switch r {
            case .success(let a):assets=a;levels=Array(repeating:255,count:a.sites.count)
                cpuBytes=a.sites.count*128+a.cells.values.reduce(0){$0+$1.count*MemoryLayout<Int>.stride}
            case .failure(let e):error=e.localizedDescription
            }
        }
    }
    func draw(device:MTLDevice,encoder:MTLRenderCommandEncoder,params:SIMD4<Float>,mode:SIMD4<Float>,time:Float,pressure:UInt32,reserveGPU:((Int)->(() -> Void)?)?=nil)->Int{
        serviceBootstrap()
        guard let a=assets else{return 0}
        let frustum=V8ViewFrustum(params:params,mode:mode)
        let eye=frustum.eye,forward=frustum.forward,right=frustum.right
        let firstPerson=mode.x>0.5 && mode.z<0
        if !last.x.isFinite || simd_distance(eye,last)>=4 || abs((params.w-lastYaw).remainder(dividingBy:2 * .pi))>0.035 || abs(V14CameraPitch.decode(mode.w)-lastPitch)>0.035 || pressure != lastPressure || params.z != lastAspect || mode.x != lastMode || firstPerson != lastFirstPerson {
            let range:Float=pressure>=2 ? 420:pressure==1 ? 950:1600
            let radius=Int(ceil(range/200))+1
            let cx=Int32(floor(eye.x/200)),cz=Int32(floor(eye.z/200))
            var buckets=Array(repeating:[V9TreeInstance](),count:15)
            for dx in -radius...radius {for dz in -radius...radius {
                guard let indices=a.cells[V8CellID(x:cx+Int32(dx),z:cz+Int32(dz))] else{continue}
                for i in indices {
                    let site=a.sites[i],delta=site.center-eye,d=simd_length(delta)
                    let tierMax:[Float]=[3000,1600,950]
                    let maxD=min(range,eye.y<40 ? min(1150,tierMax[site.tier]):tierMax[site.tier])
                    if d>maxD+6 {levels[i]=255;continue}
                    let z=simd_dot(delta,forward)
                    // Conservative horizontal frustum with a generous crown bound.
                    if z+site.radius<0 || abs(simd_dot(delta,right))>max(0,z)*max(0.1,params.z)/1.7320508+site.radius*2 {continue}
                    var lod=d<105 ? 0:d<420 ? 1:d<maxD ? 2:3
                    let old=levels[i]==255 ? 3:Int(levels[i])
                    if abs(lod-old)==1 {
                        let edge:[Float]=[105,420,maxD]
                        if abs(d-edge[min(lod,old)])<6 {lod=old}
                    }
                    levels[i]=lod==3 ? 255:UInt8(lod)
                    if lod<3 {buckets[site.types[lod]].append(site.instance)}
                }
            }}
            var flat=[V9TreeInstance](),next=[(type:Int,count:Int,offset:Int)]()
            for i in buckets.indices where !buckets[i].isEmpty {
                next.append((i,buckets[i].count,flat.count*MemoryLayout<V9TreeInstance>.stride))
                flat.append(contentsOf:buckets[i])
            }
            if flat.isEmpty {instances=nil;groups=[]}
            else {
                let finish:(() -> Void)?
                if let reserveGPU{
                    guard let admitted=reserveGPU(flat.count*MemoryLayout<V9TreeInstance>.stride) else{error="Tree instance allocation deferred";return 0}
                    finish=admitted
                }else{finish=nil}
                defer{finish?()}
                guard let b=flat.withUnsafeBufferPointer({ptr -> MTLBuffer? in
                    guard let p=ptr.baseAddress else{return nil}
                    return device.makeBuffer(bytes:p,length:ptr.count*MemoryLayout<V9TreeInstance>.stride,options:.storageModeShared)
                }) else{error="Tree instance allocation";return 0}
                instances=b;groups=next
            }
            error=nil
            last=eye;lastYaw=params.w;lastPitch=V14CameraPitch.decode(mode.w);lastPressure=pressure;lastAspect=params.z;lastMode=mode.x;lastFirstPerson=firstPerson
        }
        gpuBytes=a.gpuBytes+(instances?.length ?? 0)
        triangleCount=0
        guard let instances else{return 0}
        var u=params,m=mode,t=time
        encoder.setRenderPipelineState(pipeline);encoder.setCullMode(.none)
        encoder.setVertexBytes(&u,length:16,index:1);encoder.setVertexBytes(&m,length:16,index:3)
        encoder.setVertexBytes(&t,length:4,index:4);encoder.setFragmentTexture(a.atlas,index:1)
        for group in groups {
            let mesh=a.index.types[group.type]
            encoder.setVertexBuffer(a.mesh,offset:mesh.offset,index:0)
            encoder.setVertexBuffer(instances,offset:group.offset,index:2)
            encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:mesh.vertices,instanceCount:group.count)
            triangleCount+=mesh.vertices/3*group.count
        }
        return groups.reduce(0){$0+$1.count}
    }
}
