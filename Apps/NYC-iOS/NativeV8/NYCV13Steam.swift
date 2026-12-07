import Foundation
import Metal
import CryptoKit
import simd

/// Source-authored steam particles. No runtime web view or particle texture synthesis.
final class V13SteamRenderer {
    private struct Manifest:Decodable {
        let schema,textureSHA256,particleSHA256,sourceSHA256,shaftSourceSHA256:String
        let shafts:[[Float]]
        let width,height,mips,particles,textureBytes,particleBytes:Int
    }
    private struct Puff {
        let origin,wind,params:SIMD4<Float>
    }
    private let particles:[Puff]
    private let texture:MTLTexture
    private let pipeline,shaftPipeline:MTLRenderPipelineState
    private let shaftRows:[SIMD4<Float>]
    private let depth:MTLDepthStencilState
    let bytes:Int
    init(device:MTLDevice,library:MTLLibrary,directory:URL,depthFormat:MTLPixelFormat)throws {
        let m=try JSONDecoder().decode(Manifest.self,from:Data(contentsOf:directory.appendingPathComponent("steam.index.json")))
        guard m.schema=="nyc-source-steam.v1",m.width==256,m.height==256,m.mips==9,m.particles==504,
              m.textureBytes==349524,m.particleBytes==504*48,
              [m.sourceSHA256,m.shaftSourceSHA256].allSatisfy({$0.count==64 && $0.allSatisfy{"0123456789abcdef".contains($0)}}),
              m.shafts.count==6,m.shafts.allSatisfy({r in r.count==8 && r.allSatisfy{$0.isFinite} && abs(r[0])<=100000 && abs(r[2])<=100000 && (0...100).contains(r[1]) && r[3]==0 && r[4]==0.12 && abs(r[5])<=1 && abs(r[6])<=1 && r[7]==0})
        else{throw V8PackError.invalid("Steam manifest")}
        func checked(_ name:String,_ size:Int,_ hash:String)throws->Data{
            let url=directory.appendingPathComponent(name)
            guard try url.resourceValues(forKeys:[.fileSizeKey]).fileSize==size else{throw V8PackError.invalid("Steam asset size")}
            let data=try Data(contentsOf:url,options:.mappedIfSafe)
            guard data.count==size,SHA256.hash(data:data).map({String(format:"%02x",$0)}).joined()==hash else{throw V8PackError.invalid("Steam asset checksum")}
            return data
        }
        let mesh=try checked("steam-particles.bin",m.particleBytes,m.particleSHA256)
        let art=try checked("steam.rgba",m.textureBytes,m.textureSHA256)
        var rows=[SIMD4<Float>](repeating:.zero,count:m.particles*3)
        _=rows.withUnsafeMutableBytes{mesh.copyBytes(to:$0)}
        var p=[Puff]();p.reserveCapacity(m.particles)
        for i in 0..<m.particles{
            let a=rows[i*3],b=rows[i*3+1],c=rows[i*3+2]
            guard [a.x,a.y,a.z,a.w,b.x,b.y,b.z,b.w,c.x,c.y,c.z,c.w].allSatisfy({$0.isFinite}),
                  abs(a.x)<=100000,abs(a.z)<=100000,a.y==2.75,a.w==0,b.w==0,
                  abs(b.x)<=1.01,abs(b.z)<=0.23,abs(b.y-7.4)<0.01,
                  c.x>=0,c.x<1,abs(c.y)<=0.74,c.z>=0,c.z<=2*Float.pi,c.w>=0.85,c.w<=1.23
            else{throw V8PackError.invalid("Steam particle")}
            p.append(Puff(origin:a,wind:b,params:c))
        }
        let td=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rgba8Unorm,width:256,height:256,mipmapped:true)
        td.storageMode = .shared;td.usage = .shaderRead
        guard let t=device.makeTexture(descriptor:td),let vs=library.makeFunction(name:"nycV13SteamVertex"),
              let fs=library.makeFunction(name:"nycV13SteamFragment") else{throw V8PackError.invalid("Steam resources")}
        art.withUnsafeBytes{raw in
            guard let base=raw.baseAddress else{return}
            var offset=0
            for level in 0..<9{
                let w=256>>level
                t.replace(region:MTLRegionMake2D(0,0,w,w),mipmapLevel:level,withBytes:base.advanced(by:offset),bytesPerRow:w*4)
                offset+=w*w*4
            }
        }
        let d=MTLRenderPipelineDescriptor()
        d.vertexFunction=vs;d.fragmentFunction=fs;d.depthAttachmentPixelFormat=depthFormat
        let ca=d.colorAttachments[0]!
        ca.pixelFormat = .rgba16Float;ca.isBlendingEnabled=true
        ca.sourceRGBBlendFactor = .sourceAlpha;ca.destinationRGBBlendFactor = .oneMinusSourceAlpha
        ca.sourceAlphaBlendFactor = .one;ca.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        let ds=MTLDepthStencilDescriptor();ds.depthCompareFunction = .lessEqual;ds.isDepthWriteEnabled=false
        guard let state=device.makeDepthStencilState(descriptor:ds) else{throw V8PackError.invalid("Steam depth")}
        pipeline=try device.makeRenderPipelineState(descriptor:d);depth=state;texture=t;particles=p
        guard let shaftVS=library.makeFunction(name:"nycV13ShaftVertex"),let shaftFS=library.makeFunction(name:"nycV13ShaftFragment") else{throw V8PackError.invalid("Canyon shaft shaders")}
        d.vertexFunction=shaftVS;d.fragmentFunction=shaftFS
        ca.destinationRGBBlendFactor = .one
        ca.sourceAlphaBlendFactor = .zero;ca.destinationAlphaBlendFactor = .one
        shaftPipeline=try device.makeRenderPipelineState(descriptor:d)
        shaftRows=m.shafts.flatMap{[SIMD4($0[0],$0[1],$0[2],$0[3]),SIMD4($0[4],$0[5],$0[6],$0[7])]}
        bytes=m.textureBytes+m.particleBytes+6*32
    }
    func drawShafts(encoder:MTLRenderCommandEncoder,params:SIMD4<Float>,mode:SIMD4<Float>,time:Double)->Int{
        guard mode.w<0.5,time.isFinite else{return 0}
        // Original six fixed planes, with GPU clipping against the scene.
        encoder.setRenderPipelineState(shaftPipeline);encoder.setDepthStencilState(depth);encoder.setCullMode(.none)
        var u=params,m=mode,t=Float(time.truncatingRemainder(dividingBy:86400))
        encoder.setVertexBytes(&u,length:16,index:1);encoder.setVertexBytes(&m,length:16,index:3)
        encoder.setFragmentBytes(&t,length:4,index:9)
        shaftRows.withUnsafeBufferPointer{ptr in
            if let base=ptr.baseAddress{encoder.setVertexBytes(base,length:ptr.count*16,index:0)}
        }
        encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:6,instanceCount:shaftRows.count/2)
        return shaftRows.count
    }
    func draw(encoder:MTLRenderCommandEncoder,params:SIMD4<Float>,mode:SIMD4<Float>,time:Double)->Int{
        guard mode.w<0.5,time.isFinite else{return 0}
        // Match NYCV10Camera.h for sorting; positions are observer-relative.
        let yaw=params.w
        let eye:SIMD3<Float>;var target:SIMD3<Float>
        if mode.x<0.5{
            eye=SIMD3(sin(yaw)*110,75,cos(yaw)*110);target=SIMD3(0,10,0)
        }else if mode.z<0{
            let a=Float.pi-(mode.x-1)*8
            let seat:SIMD2<Float> = mode.x<1.5 ? SIMD2(0.38*cos(a)-0.12*sin(a),-0.38*sin(a)-0.12*cos(a)):.zero
            eye=SIMD3(seat.x,mode.y-mode.z,seat.y);target=eye+SIMD3(-sin(yaw)*10,0,-cos(yaw)*10)
        }else{
            let d=max(mode.x>1.5 ? 1.5:2.5,mode.z)
            eye=SIMD3(sin(yaw)*d,mode.y+(mode.x>1.5 ? max(1.8,d*0.4):max(2.8,d*0.5)),cos(yaw)*d)
            let td:Float=mode.x>1.5 ? 0.5:4
            target=SIMD3(-sin(yaw)*td,mode.y+1.2,-cos(yaw)*td)
        }
        target.y=eye.y+V14CameraPitch.elevation(horizontal:hypot(target.x-eye.x,target.z-eye.z),vertical:target.y-eye.y,packed:mode.w)
        let forward=simd_normalize(target-eye)
        var visible=[(depth:Float,id:Int,center:SIMD4<Float>,state:SIMD4<Float>)]()
        visible.reserveCapacity(particles.count)
        for (i,p) in particles.enumerated(){
            let origin=SIMD3(p.origin.x-params.x,p.origin.y,p.origin.z-params.y)
            // Full 36-puff source density within 220m of the actual eye.
            guard simd_length_squared(origin-eye)<220*220 else{continue}
            let phase=Double(p.params.x)+time*0.16
            let l=Float(phase-floor(phase))
            let lift=pow(l,0.78)*p.wind.y,drift=pow(l,1.68)*4.6
            let phaseCurl=Double(l*5.4+p.params.z)+time*0.85
            let curl=Float(phaseCurl.truncatingRemainder(dividingBy:2*Double.pi))
            let verticalCurl=Float((phaseCurl*1.3).truncatingRemainder(dividingBy:2*Double.pi))
            let amp=pow(l,1.15)*0.68
            let center=origin+SIMD3(p.wind.x*drift-p.wind.z*sin(curl)*amp,lift+cos(verticalCurl)*l*0.25,p.wind.z*drift+p.wind.x*cos(curl)*amp)
            let z=simd_dot(center-eye,forward)
            guard z > -6 else{continue}
            let size=(0.88+(4.35-0.88)*pow(l,0.72))*p.params.w
            let spin=Float((Double(p.params.z)+time*Double(p.params.y)).truncatingRemainder(dividingBy:2*Double.pi))
            let fade=1-max(0,min(1,(simd_length(origin-eye)-180)/40))
            visible.append((z,i,SIMD4(center.x,center.y,center.z,size),SIMD4(l,spin,fade,0)))
        }
        visible.sort{$0.depth==$1.depth ? $0.id<$1.id:$0.depth>$1.depth}
        guard !visible.isEmpty else{return 0}
        encoder.setRenderPipelineState(pipeline);encoder.setDepthStencilState(depth);encoder.setCullMode(.none)
        encoder.setFragmentTexture(texture,index:7)
        var u=params,m=mode
        encoder.setVertexBytes(&u,length:16,index:1);encoder.setVertexBytes(&m,length:16,index:3)
        for start in stride(from:0,to:visible.count,by:64){
            let end=min(start+64,visible.count)
            let batch=visible[start..<end].flatMap{[$0.center,$0.state]}
            batch.withUnsafeBufferPointer{ptr in
                if let base=ptr.baseAddress{encoder.setVertexBytes(base,length:ptr.count*16,index:0)}
            }
            encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:6,instanceCount:end-start)
        }
        return visible.count
    }
}
