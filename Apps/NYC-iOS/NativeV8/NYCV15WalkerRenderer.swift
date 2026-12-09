import Foundation
import CryptoKit
import Metal

final class V15WalkerAsset{
    let record:V15WalkerRecord
    let mesh,index,palette:MTLBuffer
    let texture:MTLTexture
    var bytes:Int{mesh.length+index.length+palette.length+texture.allocatedSize}
    static let budget=12*1024*1024
    static func read(_ url:URL,cap:Int)throws->Data{
        let v=try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
        guard v.isRegularFile==true,v.isSymbolicLink != true,let n=v.fileSize,n>0,n<=cap else{throw V8PackError.invalid("walker resource extent")}
        let data=try Data(contentsOf:url,options:.mappedIfSafe)
        guard data.count==n else{throw V8PackError.invalid("walker resource size")}
        return data
    }
    init(device:MTLDevice,root:URL)throws{
        let manifest=try JSONDecoder().decode(V15WalkerCatalogue.self,from:Self.read(root.appendingPathComponent("WALKER.json"),cap:65536))
        guard manifest.valid,let row=manifest.records.first(where:{$0.lod==2}) else{throw V8PackError.invalid("walker catalogue")}
        record=row
        func verified(_ p:V15WalkerPayload)throws->Data{
            let d=try Self.read(root.appendingPathComponent(p.path),cap:Self.budget)
            guard d.count==p.bytes,SHA256.hash(data:d).map({String(format:"%02x",$0)}).joined()==p.sha256 else{throw V8PackError.invalid("walker payload digest")}
            return d
        }
        let v=try verified(row.mesh),i=try verified(row.index),p=try verified(row.palette)
        let checked=v.withUnsafeBytes{raw in
            for vertex in 0..<row.vertices{
                let offset=vertex*64
                let f=(0..<16).map{raw.loadUnaligned(fromByteOffset:offset+$0*4,as:Float.self)}
                guard f.allSatisfy({$0.isFinite}),f[8..<12].allSatisfy({$0>=0 && $0<Float(row.jointCount) && $0.rounded()==$0}),
                      f[12..<16].allSatisfy({$0>=0 && $0<=1}),
                      abs(f[12..<16].reduce(0,+)-1)<0.001 else{return false}
            }
            return true
        }
        let indicesValid=i.withUnsafeBytes{raw in
            (0..<row.indices).allSatisfy{raw.loadUnaligned(fromByteOffset:$0*4,as:UInt32.self)<UInt32(row.vertices)}
        }
        let matricesValid=p.withUnsafeBytes{raw in
            (0..<(p.count/4)).allSatisfy{
                let f=raw.loadUnaligned(fromByteOffset:$0*4,as:Float.self)
                return f.isFinite && abs(f)<=100000
            }
        }
        guard checked,indicesValid,matricesValid else{throw V8PackError.invalid("walker binary ABI")}
        let gpu=root.appendingPathComponent("GPU")
        let textures=try JSONDecoder().decode(V14GPUTexture.Manifest.self,from:Self.read(gpu.appendingPathComponent("GPU_TEXTURE_MANIFEST.json"),cap:2*1024*1024))
        try V14GPUTexture.validate(textures)
        guard let entry=textures.textures.first(where:{$0.sourceSHA256==row.baseTexture}),
              v.count+i.count+p.count+entry.bytes<=Self.budget else{throw V8PackError.invalid("walker texture budget")}
        func buffer(_ bytes:Data)throws->MTLBuffer{
            guard let result=bytes.withUnsafeBytes({raw in raw.baseAddress.flatMap{device.makeBuffer(bytes:$0,length:bytes.count,options:.storageModeShared)}}) else{throw V8PackError.invalid("walker buffer")}
            return result
        }
        let vb=try buffer(v),ib=try buffer(i),pb=try buffer(p)
        let t=try V14GPUTexture.makeTexture(root:gpu,entry:entry,device:device,sRGB:true,byteBudget:Self.budget-vb.length-ib.length-pb.length)
        guard vb.length+ib.length+pb.length+max(t.allocatedSize,entry.bytes)<=Self.budget else{throw V8PackError.invalid("walker allocated budget")}
        mesh=vb;index=ib;palette=pb;texture=t
    }
}
final class V15WalkerRenderer{
    private let pipeline:MTLRenderPipelineState
    private var motion=[UInt32:V15WalkerMotion]()
    init(device:MTLDevice,library:MTLLibrary,depth:MTLPixelFormat)throws{
        let d=MTLRenderPipelineDescriptor()
        guard let v=library.makeFunction(name:"nycV15WalkerVertex"),let f=library.makeFunction(name:"nycV15WalkerFragment") else{throw V8PackError.invalid("walker shader")}
        d.vertexFunction=v;d.fragmentFunction=f
        d.colorAttachments[0].pixelFormat = .rgba16Float;d.depthAttachmentPixelFormat=depth
        pipeline=try device.makeRenderPipelineState(descriptor:d)
    }
    func draw(asset:V15WalkerAsset,encoder:MTLRenderCommandEncoder,params:SIMD4<Float>,mode:SIMD4<Float>,poses:[V12PedestrianPose],dt:Double)->(Set<UInt32>,Int){
        let eligible=poses.filter{!$0.inTransit && abs($0.elevation)<0.001 && $0.speed<2.4}
        let selection=V15WalkerSelection.choose(eligible.map{($0.id,hypot($0.x-Double(params.x),$0.z-Double(params.y)))},previous:Set(motion.keys))
        motion=motion.filter{selection.contains($0.key)}
        var instances=[SIMD4<Float>]()
        var rendered=Set<UInt32>()
        for pose in eligible where selection.contains(pose.id) && rendered.insert(pose.id).inserted{
            var state=motion[pose.id] ?? V15WalkerMotion()
            let pair=state.sample(record:asset.record,id:pose.id,speed:pose.speed,distance:pose.distance,dt:dt)
            motion[pose.id]=state
            instances.append(.init(Float(pose.x),Float(0.16+pose.groundOffset),Float(pose.z),Float.pi-Float(pose.heading)))
            instances.append(pair.0);instances.append(pair.1)
        }
        guard !rendered.isEmpty else{return ([],0)}
        let row=asset.record
        var u=params,m=mode,config=SIMD4<Float>(Float(row.jointCount),row.min[1],0,0)
        var color=SIMD4(row.baseColor[0],row.baseColor[1],row.baseColor[2],row.baseColor[3])
        encoder.setRenderPipelineState(pipeline);encoder.setCullMode(.none)
        encoder.setVertexBuffer(asset.mesh,offset:0,index:0)
        encoder.setVertexBuffer(asset.palette,offset:0,index:2)
        encoder.setVertexBytes(&u,length:16,index:1)
        encoder.setVertexBytes(&m,length:16,index:3)
        encoder.setVertexBytes(&config,length:16,index:5)
        encoder.setFragmentTexture(asset.texture,index:0)
        encoder.setFragmentBytes(&color,length:16,index:0)
        instances.withUnsafeBufferPointer{p in
            if let base=p.baseAddress{
                encoder.setVertexBytes(base,length:p.count*16,index:4)
                encoder.drawIndexedPrimitives(type:.triangle,indexCount:row.indices,indexType:.uint32,indexBuffer:asset.index,indexBufferOffset:0,instanceCount:rendered.count)
            }
        }
        return (rendered,row.triangles*rendered.count)
    }
}
