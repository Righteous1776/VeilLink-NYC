import Foundation
import CryptoKit
import Metal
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
    init(device:MTLDevice,directory:URL)throws {
        func read(_ name:String,_ cap:Int)throws->Data{
            let url=directory.appendingPathComponent(name)
            guard let size=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize,size>0,size<=cap else{throw V8PackError.invalid("Furniture file size "+name)}
            return try Data(contentsOf:url)
        }
        func buffer(_ name:String,_ bytes:Int,_ sha:String,_ cap:Int)throws->MTLBuffer{
            let b=try read(name,cap)
            guard b.count==bytes,SHA256.hash(data:b).map({String(format:"%02x",$0)}).joined()==sha,
                  let result=b.withUnsafeBytes({p -> MTLBuffer? in
                    guard let base=p.baseAddress else{return nil}
                    return device.makeBuffer(bytes:base,length:p.count,options:.storageModeShared)
                  }) else{throw V8PackError.invalid("Furniture buffer "+name)}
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
        mesh=try buffer("furniture-mesh.bin",mc,idx.meshSHA256,64*1024*1024)
        poses=try buffer("furniture-poses.bin",pc,idx.poseSHA256,128*1024*1024)
        index=idx
    }
}
final class V9FurnitureRenderer {
    private let pipeline:MTLRenderPipelineState
    private let lock=NSLock()
    private var reply:Result<V9FurnitureAssets,Error>?
    private var assets:V9FurnitureAssets?
    private(set) var error:String?
    private(set) var pending=1
    private(set) var instanceCount=0
    var ready:Bool {assets != nil && error==nil}
    var gpuBytes:Int {(assets?.mesh.length ?? 0)+(assets?.poses.length ?? 0)}
    init(device:MTLDevice,library:MTLLibrary,directory:URL,depth:MTLPixelFormat,reserve:((Int)->V8StreamPermit?)?=nil)throws{
        let d=MTLRenderPipelineDescriptor()
        guard let vs=library.makeFunction(name:"nycV9FurnitureVertex"),let fs=library.makeFunction(name:"nycV13FurnitureFragment") else{throw V8PackError.invalid("Furniture shader")}
        d.vertexFunction=vs;d.fragmentFunction=fs;d.colorAttachments[0].pixelFormat = .rgba16Float;d.depthAttachmentPixelFormat=depth
        pipeline=try device.makeRenderPipelineState(descriptor:d)
        let permit=reserve?(0)
        if reserve != nil && permit==nil{error="Asset worker admission rejected";return}
        DispatchQueue.global(qos:.userInitiated).async{[weak self,permit] in
            defer{permit?.finish()}
            let result=Result{try V9FurnitureAssets(device:device,directory:directory)}
            guard let self else{return}
            self.lock.lock();self.reply=result;self.lock.unlock()
        }
    }
    func draw(encoder:MTLRenderCommandEncoder,params:SIMD4<Float>,mode:SIMD4<Float>,pressure:UInt32)->Int{
        lock.lock();let r=reply;reply=nil;lock.unlock()
        if let r{pending=0;switch r{case .success(let a):assets=a;case .failure(let e):error=e.localizedDescription}}
        instanceCount=0
        guard let a=assets else{return 0}
        let radius:Double=pressure>=2 ? 192:pressure==1 ? 320:576
        let x=Double(params.x),z=Double(params.y)
        var u=params,m=mode,triangles=0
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
            if proxy || detail{
                // Same packed Float32 origin and strict 30m predicate as
                // the vertex shader. No discarded LOD vertices submitted.
                let records=a.poses.contents().advanced(by:g.offset).assumingMemoryBound(to:SIMD4<Float>.self)
                var start:Int?=nil
                for i in 0..<g.count{
                    let pose=records[i*5+3],dx=pose.x-params.x,dz=pose.z-params.y
                    let near=dx*dx+dz*dz<900
                    if near==detail{
                        if start==nil{start=i}
                    }else if let first=start{submit(first,i-first);start=nil}
                }
                if let first=start{submit(first,g.count-first)}
            }else{submit(0,g.count)}
        }
        return triangles
    }
}
