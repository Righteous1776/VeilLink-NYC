import Foundation
import CryptoKit
import Metal
import simd

private struct V10PersonIndex:Decodable{
    struct Person:Decodable{
        let vertices,meshBytes,poseBytes,walkFrames,runFrames:Int
        let meshSHA256,poseSHA256:String
    }
    let person:Person
}
private final class V10PersonAssets{
    let mesh,poses:MTLBuffer
    let index:V10PersonIndex.Person
    init(device:MTLDevice,directory:URL)throws{
        let idx=try JSONDecoder().decode(V10PersonIndex.self,from:Data(contentsOf:directory.appendingPathComponent("actors.index.json"))).person
        guard idx.vertices>0,idx.vertices<=200_000,idx.vertices%3==0,idx.meshBytes==idx.vertices*48,
            (10...180).contains(idx.walkFrames),(10...180).contains(idx.runFrames),
            idx.poseBytes==(1+idx.walkFrames+idx.runFrames)*480 else{throw V8PackError.invalid("Person layout")}
        func load(_ name:String,_ size:Int,_ sha:String)throws->MTLBuffer{
            let url=directory.appendingPathComponent(name)
            guard try url.resourceValues(forKeys:[.fileSizeKey]).fileSize==size else{throw V8PackError.invalid("Person size")}
            let data=try Data(contentsOf:url)
            guard data.count==size,SHA256.hash(data:data).map({String(format:"%02x",$0)}).joined()==sha,
              let buf=data.withUnsafeBytes({p -> MTLBuffer? in
                guard let ptr=p.baseAddress else{return nil}
                return device.makeBuffer(bytes:ptr,length:p.count,options:.storageModeShared)
              }) else{throw V8PackError.invalid("Person checksum/allocation")}
            return buf
        }
        mesh=try load("person-mesh.bin",idx.meshBytes,idx.meshSHA256)
        poses=try load("person-poses.bin",idx.poseBytes,idx.poseSHA256)
        index=idx
    }
}
final class V10PersonRenderer{
    private let pipeline:MTLRenderPipelineState
    private let lock=NSLock()
    private var reply:Result<V10PersonAssets,Error>?
    private var assets:V10PersonAssets?
    private var gait:Double=0
    private var lastDistance:Double=0
    private var phase:Double=0
    private(set) var error:String?
    var ready:Bool{assets != nil && error==nil}
    var gpuBytes:Int{(assets?.mesh.length ?? 0)+(assets?.poses.length ?? 0)}
    init(device:MTLDevice,library:MTLLibrary,directory:URL,depth:MTLPixelFormat)throws{
        let d=MTLRenderPipelineDescriptor()
        guard let vs=library.makeFunction(name:"nycV10PersonVertex"),let fs=library.makeFunction(name:"nycV8StaticFragment") else{throw V8PackError.invalid("Person shader")}
        d.vertexFunction=vs;d.fragmentFunction=fs;d.colorAttachments[0].pixelFormat = .rgba16Float;d.depthAttachmentPixelFormat=depth
        pipeline=try device.makeRenderPipelineState(descriptor:d)
        DispatchQueue.global(qos:.userInitiated).async{[weak self] in
            let r=Result{try V10PersonAssets(device:device,directory:directory)}
            guard let self else{return}
            self.lock.lock();self.reply=r;self.lock.unlock()
        }
    }
    func draw(encoder:MTLRenderCommandEncoder,params:SIMD4<Float>,mode:SIMD4<Float>,walk:NYCWalkStats,visible:Bool,dt:Double)->Int{
        lock.lock();let r=reply;reply=nil;lock.unlock()
        if let r{switch r{case .success(let a):assets=a;case .failure(let e):error=e.localizedDescription}}
        guard let a=assets,visible else{gait=0;lastDistance=0;phase=0;return 0}
        let running=walk.speed>2.35
        let count=running ? a.index.runFrames:a.index.walkFrames
        let start=running ? 1+a.index.walkFrames:1
        let stride=(running ? 4.2:1.55)*Double(count)/60
        let distance=max(0,min(0.5,walk.distance-lastDistance));lastDistance=walk.distance
        phase=(phase+distance/max(0.1,stride)).truncatingRemainder(dividingBy:1)
        gait+=(min(1,walk.speed/0.85)-gait)*(1-exp(-max(0,min(0.1,dt))*9))
        let frame=phase*Double(count),i=min(count-1,Int(frame))
        var f=SIMD4<Float>(Float(start+i),Float(start+(i+1)%count),Float(frame-Double(i)),Float(gait))
        var u=params,m=mode,h=Float.pi-Float(walk.heading)
        encoder.setRenderPipelineState(pipeline);encoder.setCullMode(.none)
        encoder.setVertexBuffer(a.mesh,offset:0,index:0);encoder.setVertexBuffer(a.poses,offset:0,index:2)
        encoder.setVertexBytes(&u,length:16,index:1);encoder.setVertexBytes(&m,length:16,index:3)
        encoder.setVertexBytes(&f,length:16,index:4);encoder.setVertexBytes(&h,length:4,index:5)
        encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:a.index.vertices)
        return a.index.vertices/3
    }
}
