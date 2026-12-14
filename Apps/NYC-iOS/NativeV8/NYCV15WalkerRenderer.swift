import Foundation
import CryptoKit
import Metal

final class V15WalkerAsset{
    let record:V15WalkerRecord
    let mesh,index,palette:MTLBuffer
    let texture:MTLTexture
    let normal:MTLTexture?
    let surface:MTLTexture?
    let bytes:Int
    static let maximumPayload=16*1024*1024
    static func read(_ url:URL,cap:Int)throws->Data{
        let v=try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
        guard v.isRegularFile==true,v.isSymbolicLink != true,let n=v.fileSize,n>0,n<=cap else{throw V8PackError.invalid("walker resource extent")}
        let data=try Data(contentsOf:url,options:.mappedIfSafe)
        guard data.count==n else{throw V8PackError.invalid("walker resource size")}
        return data
    }
    init(device:MTLDevice,root:URL,row:V15WalkerRecord,textures:V14GPUTexture.Manifest,budget:Int)throws{
        guard row.valid,budget>0 else{throw V8PackError.invalid("walker row budget")}
        record=row
        func verified(_ p:V15WalkerPayload)throws->Data{
            let d=try Self.read(root.appendingPathComponent(p.path),cap:Self.maximumPayload)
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
        guard let entry=textures.textures.first(where:{$0.sourceSHA256==row.baseTexture}),
              v.count+i.count+p.count+entry.bytes<=budget else{throw V8PackError.invalid("walker texture budget")}
        func buffer(_ bytes:Data)throws->MTLBuffer{
            guard let result=bytes.withUnsafeBytes({raw in raw.baseAddress.flatMap{device.makeBuffer(bytes:$0,length:bytes.count,options:.storageModeShared)}}) else{throw V8PackError.invalid("walker buffer")}
            return result
        }
        let vb=try buffer(v),ib=try buffer(i),pb=try buffer(p)
        var resident=vb.length+ib.length+pb.length
        let t=try V14GPUTexture.makeTexture(root:gpu,entry:entry,device:device,sRGB:true,byteBudget:budget-resident)
        resident+=max(t.allocatedSize,entry.bytes)
        guard resident<=budget else{throw V8PackError.invalid("walker allocated budget")}
        func optional(_ key:String?)throws->MTLTexture?{
            guard let key else{return nil}
            guard let e=textures.textures.first(where:{$0.sourceSHA256==key}) else{throw V8PackError.invalid("walker material map")}
            guard e.bytes<=budget-resident else{return nil}
            let tex=try V14GPUTexture.makeTexture(root:gpu,entry:e,device:device,sRGB:false,byteBudget:budget-resident)
            let count=max(tex.allocatedSize,e.bytes)
            guard count<=budget-resident else{return nil}
            resident+=count
            return tex
        }
        let n=try optional(row.normalTexture),s=try optional(row.surfaceTexture)
        mesh=vb;index=ib;palette=pb;texture=t;normal=n;surface=s;bytes=resident
    }
}
/// Admit the lowest LOD first and only add higher variants if the same
/// aggregate budget permits. Missing or invalid optional tiers never block
/// the original actor renderer. No upload occurs inside draw().
final class V15WalkerFamily{
    static let budget=24*1024*1024
    let variants:[Int:V15WalkerAsset]
    let bytes:Int
    let rigAvailability:V15AnimationAvailability?
    init(device:MTLDevice,root:URL)throws{
        let manifest=try JSONDecoder().decode(V15WalkerCatalogue.self,from:V15WalkerAsset.read(root.appendingPathComponent("WALKER.json"),cap:256*1024))
        guard manifest.valid else{throw V8PackError.invalid("walker catalogue")}
        let rigURL=root.appendingPathComponent("RIG.json")
        if FileManager.default.fileExists(atPath:rigURL.path){
            let rig=try JSONDecoder().decode(V15RigManifest.self,
                from:V15WalkerAsset.read(rigURL,cap:2*1024*1024))
            let compatible=try V15WalkerRigCompatibility(catalogue:manifest,manifest:rig).validate()
            // Keep the original GPU palettes in use. The local pose sidecar
            // is validated at import, never decoded on the draw path.
            for row in rig.records{
                let data=try V15WalkerAsset.read(root.appendingPathComponent(row.localSamples.path),
                    cap:V15WalkerAsset.maximumPayload)
                guard data.count==row.localSamples.bytes,
                      SHA256.hash(data:data).map({String(format:"%02x",$0)}).joined()==row.localSamples.sha256
                else{throw V8PackError.invalid("walker local rig digest")}
            }
            rigAvailability=compatible
            print("V15_WALKER_RIG_COMPATIBILITY",compatible.bound.map{$0.role.rawValue},
                "missing",compatible.missing.map{$0.rawValue})
        }else{
            // Previously qualified legacy pack remains usable, without
            // claiming new cross-rig or authored-clip support.
            rigAvailability=nil
        }
        let gpu=root.appendingPathComponent("GPU")
        let textures=try JSONDecoder().decode(V14GPUTexture.Manifest.self,from:V15WalkerAsset.read(gpu.appendingPathComponent("GPU_TEXTURE_MANIFEST.json"),cap:2*1024*1024))
        try V14GPUTexture.validate(textures)
        var used=0,loaded=[Int:V15WalkerAsset]()
        for lod in [2,1,0]{
            guard let row=manifest.records.first(where:{$0.lod==lod}) else{continue}
            do{
                let variant=try V15WalkerAsset(device:device,root:root,row:row,textures:textures,budget:Self.budget-used)
                used+=variant.bytes;loaded[lod]=variant
            }catch{print("V15_WALKER_LOD_REJECTED",lod,error)}
        }
        guard loaded[2] != nil,used<=Self.budget else{throw V8PackError.invalid("walker mandatory LOD")}
        variants=loaded;bytes=used
        print("V15_WALKER_RESIDENT",loaded.keys.sorted(),used)
    }
}
final class V15WalkerRenderer{
    private let pipeline:MTLRenderPipelineState
    private var presentation=V15WalkerPresentationOwner()
    init(device:MTLDevice,library:MTLLibrary,depth:MTLPixelFormat)throws{
        let d=MTLRenderPipelineDescriptor()
        guard let v=library.makeFunction(name:"nycV15WalkerVertex"),let f=library.makeFunction(name:"nycV15WalkerFragment") else{throw V8PackError.invalid("walker shader")}
        d.vertexFunction=v;d.fragmentFunction=f
        d.colorAttachments[0].pixelFormat = .rgba16Float;d.depthAttachmentPixelFormat=depth
        pipeline=try device.makeRenderPipelineState(descriptor:d)
    }
    func reset(){presentation.reset()}
    func draw(family:V15WalkerFamily,encoder:MTLRenderCommandEncoder,params:SIMD4<Float>,mode:SIMD4<Float>,poses:[V12PedestrianPose],dt:Double,environment:V9Environment,shadow:MTLTexture)->(Set<UInt32>,Int){
        let inputs=poses.map{
            V15WalkerPresentationInput(id:$0.id,x:$0.x,z:$0.z,heading:$0.heading,
                speed:$0.speed,distance:$0.distance,elevation:$0.elevation,
                groundOffset:$0.groundOffset,inTransit:$0.inTransit)
        }
        let records=family.variants.mapValues(\.record)
        let frame=presentation.prepare(inputs:inputs,records:records,observerX:Double(params.x),observerZ:Double(params.y),dt:dt)
        return drawPrepared(family:family,encoder:encoder,params:params,mode:mode,frame:frame,environment:environment,shadow:shadow)
    }
    func drawPrepared(family:V15WalkerFamily,encoder:MTLRenderCommandEncoder,params:SIMD4<Float>,mode:SIMD4<Float>,frame:V15WalkerPresentationFrame,environment:V9Environment,shadow:MTLTexture)->(Set<UInt32>,Int){
        guard frame.valid(records:family.variants.mapValues(\.record)) else{return ([],0)}
        var triangles=0,rendered=Set<UInt32>()
        for batch in frame.batches{
            guard let asset=family.variants[batch.lod] else{continue}
            let drawn=drawBatch(asset:asset,encoder:encoder,params:params,mode:mode,
                instances:batch.shaderVectors,environment:environment,shadow:shadow)
            if drawn==batch.triangles{triangles+=drawn;rendered.formUnion(batch.ids)}
        }
        return (rendered,triangles)
    }
    private func drawBatch(asset:V15WalkerAsset,encoder:MTLRenderCommandEncoder,params:SIMD4<Float>,mode:SIMD4<Float>,instances:[SIMD4<Float>],environment:V9Environment,shadow:MTLTexture)->Int{
        let row=asset.record,count=instances.count/3
        guard count>0,count<=V15WalkerLODPolicy.maximumActors else{return 0}
        var e=environment
        var u=params,m=mode,config=SIMD4<Float>(Float(row.jointCount),0,0,0)
        var color=SIMD4(row.baseColor[0],row.baseColor[1],row.baseColor[2],row.baseColor[3])
        var surface=SIMD4<Float>(row.roughness ?? 1,row.metallic ?? 0,asset.normal == nil ? 0:(row.normalScale ?? 1),asset.surface == nil ? 0:1)
        encoder.setRenderPipelineState(pipeline);encoder.setCullMode(.none)
        encoder.setVertexBuffer(asset.mesh,offset:0,index:0)
        encoder.setVertexBuffer(asset.palette,offset:0,index:2)
        encoder.setVertexBytes(&u,length:16,index:1)
        encoder.setVertexBytes(&m,length:16,index:3)
        encoder.setVertexBytes(&config,length:16,index:5)
        encoder.setFragmentTexture(asset.texture,index:0)
        encoder.setFragmentTexture(asset.normal ?? asset.texture,index:1)
        encoder.setFragmentTexture(asset.surface ?? asset.texture,index:2)
        encoder.setFragmentBytes(&color,length:16,index:0)
        encoder.setFragmentBytes(&surface,length:16,index:1)
        encoder.setFragmentBytes(&e,length:MemoryLayout<V9Environment>.stride,index:6)
        encoder.setFragmentTexture(shadow,index:3)
        instances.withUnsafeBufferPointer{p in
            if let base=p.baseAddress{
                encoder.setVertexBytes(base,length:p.count*16,index:4)
                encoder.drawIndexedPrimitives(type:.triangle,indexCount:row.indices,indexType:.uint32,indexBuffer:asset.index,indexBufferOffset:0,instanceCount:count)
            }
        }
        return row.triangles*count
    }
}
