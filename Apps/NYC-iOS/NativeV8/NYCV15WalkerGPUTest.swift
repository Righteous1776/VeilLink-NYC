#if targetEnvironment(simulator)
import Foundation
import Metal
import SwiftUI
import CoreGraphics
import UIKit

/// Explicit isolated simulator proof of the same original walker draw path.
/// No world load, save access, player control or presentation override.
enum V15WalkerGPURegression{
    static var enabled:Bool{ProcessInfo.processInfo.arguments.contains("--nyc-v15-walker-gpu-test")}
    enum Fault:Error{
        case device,asset,command,draw,readback,continuity
    }
    struct Row{
        let lod:Int
        let clip:String
        let lighting:String
        let triangles:Int
        let pixels:V15WalkerPixelEvidence
        let gpuMilliseconds:Double
        let preview:Data
        let hdr:Data
    }
    struct Probe:Codable{
        let lod:Int
        let samples:Int
        let vertices:Int
        let maximumPositionError,maximumNormalError:Float
    }
    struct Result{
        let rows:[Row]
        let probes:[Probe]
        let totalBytes:Int
        var vertices:Int{probes.reduce(0){$0+$1.vertices}}
        var triangles:Int{rows.reduce(0){$0+$1.triangles}}
        var maxPositionError:Float{probes.map(\.maximumPositionError).max() ?? 0}
        var maxNormalError:Float{probes.map(\.maximumNormalError).max() ?? 0}
        var summary:String{
            "PASS lods=\(probes.count) views=\(rows.count) vertices=\(vertices) triangles=\(triangles) bytes=\(totalBytes)"
        }
    }
    private static let side=256
    private static let rowBytes=side*8
    private struct Context{
        let device:MTLDevice
        let library:MTLLibrary
        let queue:MTLCommandQueue
        let probe:MTLComputePipelineState
        let renderer:V15WalkerRenderer
        let depthState:MTLDepthStencilState
        let shadow:MTLTexture
    }
    private static func makeContext()throws->Context{
        guard enabled,let device=MTLCreateSystemDefaultDevice(),
              let library=device.makeDefaultLibrary(),let queue=device.makeCommandQueue(),
              let kernel=library.makeFunction(name:"nycV15WalkerProbe")
        else{throw Fault.device}
        let probe=try device.makeComputePipelineState(function:kernel)
        let renderer=try V15WalkerRenderer(device:device,library:library,depth:.depth32Float)
        let d=MTLDepthStencilDescriptor()
        d.depthCompareFunction = .lessEqual
        d.isDepthWriteEnabled=true
        guard let depthState=device.makeDepthStencilState(descriptor:d) else{throw Fault.device}
        let shadow=try texture(device,.depth32Float,side:64,readable:true)
        // Clear a real depth texture. The same receiver function is exercised
        // without an unrelated world caster in this isolated test.
        let pass=MTLRenderPassDescriptor()
        pass.depthAttachment.texture=shadow
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .store
        pass.depthAttachment.clearDepth=1
        guard let command=queue.makeCommandBuffer(),let e=command.makeRenderCommandEncoder(descriptor:pass)
        else{throw Fault.command}
        e.endEncoding()
        try complete(command)
        return .init(device:device,library:library,queue:queue,probe:probe,
            renderer:renderer,depthState:depthState,shadow:shadow)
    }
    private static func texture(_ device:MTLDevice,_ format:MTLPixelFormat,side:Int,readable:Bool=false)throws->MTLTexture{
        let d=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:format,width:side,height:side,mipmapped:false)
        d.storageMode = .private
        d.usage=readable ? [.renderTarget,.shaderRead]:[.renderTarget]
        guard let t=device.makeTexture(descriptor:d) else{throw Fault.device}
        return t
    }
    private static func complete(_ command:MTLCommandBuffer)throws{
        command.commit()
        command.waitUntilCompleted()
        guard command.status == .completed,command.error==nil else{throw Fault.command}
    }
    private static func elapsed(_ command:MTLCommandBuffer)->Double{
        command.gpuEndTime>command.gpuStartTime ?
            (command.gpuEndTime-command.gpuStartTime)*1000:0
    }
    static func run(root:URL)throws->Result{
        let context=try makeContext()
        let family=try V15WalkerFamily(device:context.device,root:root)
        guard Set(family.variants.keys)==[0,1,2],family.rigAvailability != nil,
              family.bytes<=V15WalkerFamily.budget else{throw Fault.asset}
        var rows=[Row](),probes=[Probe]()
        for lod in [0,1,2]{
            guard let asset=family.variants[lod] else{throw Fault.asset}
            try autoreleasepool{
                let row=asset.record
                // Read verified original binaries independently of the live
                // renderer's Metal buffers. The probe consumes those buffers.
                let bank=try V15WalkerSkinBank(record:row,
                    mesh:V15WalkerAsset.read(root.appendingPathComponent(row.mesh.path),cap:V15WalkerAsset.maximumPayload),
                    index:V15WalkerAsset.read(root.appendingPathComponent(row.index.path),cap:V15WalkerAsset.maximumPayload),
                    palette:V15WalkerAsset.read(root.appendingPathComponent(row.palette.path),cap:V15WalkerAsset.maximumPayload))
                probes.append(try verifyVertices(context:context,asset:asset,bank:bank))
                let cases=try visualSamples(record:row)
                var masks=Set<UInt64>()
                for item in cases{
                    let day=try render(context:context,family:family,asset:asset,sample:item.sample,
                        name:item.name,environment:.midday,lighting:"day")
                    let night=try render(context:context,family:family,asset:asset,sample:item.sample,
                        name:item.name,environment:.midnight,lighting:"night")
                    try day.pixels.validateDayNight(night.pixels)
                    masks.insert(day.pixels.maskFingerprint)
                    rows.append(day)
                    rows.append(night)
                }
                guard masks.count>=3 else{throw Fault.continuity}
            }
        }
        guard rows.count==30,probes.count==3 else{throw Fault.draw}
        return .init(rows:rows,probes:probes,totalBytes:family.bytes)
    }
    private struct VisualSample{
        let name:String
        let sample:V15WalkerSkinSample
    }
    private static func visualSamples(record:V15WalkerRecord)throws->[VisualSample]{
        [
            .init(name:"idle",sample:try .init(record:record,from:.idle,fromPhase:0.25,to:.idle,toPhase:0.25,blend:1)),
            .init(name:"walk",sample:try .init(record:record,from:.walk,fromPhase:0.4,to:.walk,toPhase:0.4,blend:1)),
            .init(name:"look",sample:try .init(record:record,from:.look,fromPhase:0.5,to:.look,toPhase:0.5,blend:1)),
            .init(name:"wave",sample:try .init(record:record,from:.wave,fromPhase:0.6,to:.wave,toPhase:0.6,blend:1)),
            .init(name:"blend",sample:try .init(record:record,from:.idle,fromPhase:0.2,to:.walk,toPhase:0.7,blend:0.5))
        ]
    }
    private static func verifyVertices(context:Context,asset:V15WalkerAsset,bank:V15WalkerSkinBank)throws->Probe{
        let samples=try visualSamples(record:asset.record)
        let bytes=bank.vertices.count*32
        guard let output=context.device.makeBuffer(length:bytes,options:.storageModeShared) else{throw Fault.device}
        var count=0,positionError:Float=0,normalError:Float=0
        for item in samples{
            guard let command=context.queue.makeCommandBuffer(),
                  let encoder=command.makeComputeCommandEncoder() else{throw Fault.command}
            var shape=SIMD2(UInt32(asset.record.jointCount),UInt32(asset.record.vertices))
            let vectors=[item.sample.a,item.sample.b]
            encoder.setComputePipelineState(context.probe)
            encoder.setBuffer(asset.mesh,offset:0,index:0)
            encoder.setBuffer(asset.palette,offset:0,index:2)
            vectors.withUnsafeBufferPointer{
                if let base=$0.baseAddress{encoder.setBytes(base,length:32,index:4)}
            }
            encoder.setBytes(&shape,length:8,index:5)
            encoder.setBuffer(output,offset:0,index:8)
            let threads=max(1,min(context.probe.maxTotalThreadsPerThreadgroup,context.probe.threadExecutionWidth))
            encoder.dispatchThreads(.init(width:asset.record.vertices,height:1,depth:1),
                threadsPerThreadgroup:.init(width:threads,height:1,depth:1))
            encoder.endEncoding()
            try complete(command)
            let raw=Data(bytes:output.contents(),count:bytes)
            let check=try V15WalkerProbeEvidence.compare(bank:bank,sample:item.sample,data:raw)
            count+=check.count
            positionError=max(positionError,check.maximumPositionError)
            normalError=max(normalError,check.maximumNormalError)
        }
        return .init(lod:asset.record.lod,samples:samples.count,vertices:count,
            maximumPositionError:positionError,maximumNormalError:normalError)
    }
    private static func render(context:Context,family:V15WalkerFamily,asset:V15WalkerAsset,
                               sample:V15WalkerSkinSample,name:String,environment:V9Environment,
                               lighting:String)throws->Row{
        let color=try texture(context.device,.rgba16Float,side:side)
        let depth=try texture(context.device,.depth32Float,side:side)
        guard let command=context.queue.makeCommandBuffer(),
              let read=context.device.makeBuffer(length:rowBytes*side,options:.storageModeShared)
        else{throw Fault.device}
        command.label="V15 original walker "+name+" "+lighting
        let input=V15WalkerPresentationInput(id:1,x:0,z:0,heading:Double.pi,
            speed:0,distance:0,elevation:0,groundOffset:0,inTransit:false)
        let instance=try V15WalkerPresentationInstance.prepare(input:input,record:asset.record,sample:sample)
        let frame=V15WalkerPresentationFrame(batches:[.init(lod:asset.record.lod,instances:[instance])])
        let params=SIMD4<Float>(0,0,1,0.42)
        let mode=SIMD4<Float>(2,0,3.6,0)
        let pass=MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture=color
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor=MTLClearColorMake(0,0,0,0)
        pass.depthAttachment.texture=depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .dontCare
        pass.depthAttachment.clearDepth=1
        guard let encoder=command.makeRenderCommandEncoder(descriptor:pass) else{throw Fault.command}
        encoder.setDepthStencilState(context.depthState)
        let drawn=context.renderer.drawPrepared(family:family,encoder:encoder,params:params,mode:mode,
            frame:frame,environment:environment,shadow:context.shadow)
        encoder.endEncoding()
        guard drawn.0==[1],drawn.1==asset.record.triangles,
              let blit=command.makeBlitCommandEncoder() else{throw Fault.draw}
        blit.copy(from:color,sourceSlice:0,sourceLevel:0,sourceOrigin:.init(x:0,y:0,z:0),
            sourceSize:.init(width:side,height:side,depth:1),to:read,destinationOffset:0,
            destinationBytesPerRow:rowBytes,destinationBytesPerImage:rowBytes*side)
        blit.endEncoding()
        try complete(command)
        let data=Data(bytes:read.contents(),count:rowBytes*side)
        let evidence=try V15WalkerPixelEvidence.decode(data:data,width:side,height:side,rowBytes:rowBytes)
        let preview=try V15WalkerPixelEvidence.preview(data:data,width:side,height:side,rowBytes:rowBytes)
        return .init(lod:asset.record.lod,clip:name,lighting:lighting,triangles:drawn.1,pixels:evidence,
            gpuMilliseconds:elapsed(command),preview:preview,hdr:data)
    }
}
/// An independently inspectable, simulator-only export. The UUID is
/// supplied by the test runner and is never used as a production save path.
/// Actual raw Metal readback is retained, not synthesized from UI images.
private enum V15WalkerDirectEvidence {
    struct PixelRow:Codable {
        let lod:Int
        let clip,lighting:String
        let triangles:Int
        let pixels:V15WalkerPixelEvidence
        let gpuMilliseconds:Double
        let rawFile:String
    }
    struct Report:Codable {
        let schema:Int
        let token:String
        let totalBytes:Int
        let probes:[V15WalkerGPURegression.Probe]
        let rows:[PixelRow]
    }
    enum Fault:Error {case identity,extent,duplicate}
    static var token:String?{
        let args=ProcessInfo.processInfo.arguments
        guard let i=args.firstIndex(of:"--nyc-v15-walker-gpu-evidence"),
              args.indices.contains(i+1),
              let id=UUID(uuidString:args[i+1]) else{return nil}
        return id.uuidString.lowercased()
    }
    private static func directory(_ token:String)throws->URL{
        guard UUID(uuidString:token)?.uuidString.lowercased()==token,
              let root=FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask).first
        else{throw Fault.identity}
        return root.appendingPathComponent("NYC-Walker-GPU-Evidence",isDirectory:true)
            .appendingPathComponent(token,isDirectory:true)
    }
    static func write(_ value:V15WalkerGPURegression.Result,token:String)throws{
        let root=try directory(token)
        guard value.rows.count==30,value.probes.count==3,
              !FileManager.default.fileExists(atPath:root.path)
        else{throw Fault.duplicate}
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        var files=Set<String>()
        var rows=[PixelRow]()
        for row in value.rows{
            guard (0...2).contains(row.lod),
                  ["idle","walk","look","wave","blend"].contains(row.clip),
                  ["day","night"].contains(row.lighting),
                  row.pixels.width==256,row.pixels.height==256,
                  row.hdr.count==256*256*8,
                  row.gpuMilliseconds.isFinite,row.gpuMilliseconds>=0
            else{throw Fault.extent}
            let name="lod\(row.lod)-\(row.clip)-\(row.lighting).rgba16f"
            guard files.insert(name).inserted else{throw Fault.duplicate}
            try row.hdr.write(to:root.appendingPathComponent(name),options:.atomic)
            rows.append(.init(lod:row.lod,clip:row.clip,lighting:row.lighting,
                triangles:row.triangles,pixels:row.pixels,
                gpuMilliseconds:row.gpuMilliseconds,rawFile:name))
        }
        let report=Report(schema:1,token:token,totalBytes:value.totalBytes,
            probes:value.probes,rows:rows)
        let encoder=JSONEncoder()
        encoder.outputFormatting=[.sortedKeys,.prettyPrinted]
        // Commit report last. A runner must not accept an incomplete directory.
        try encoder.encode(report).write(to:root.appendingPathComponent("report.json"),options:.atomic)
    }
    static func fail(_ error:Error,token:String){
        guard let root=try? directory(token) else{return}
        try? FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        try? Data(String(describing:error).utf8).write(
            to:root.appendingPathComponent("failure.txt"),options:.atomic)
    }
}
struct V15WalkerGPUTestScreen:View{
    @State private var status="RUNNING"
    @State private var result:V15WalkerGPURegression.Result?
    @State private var started=false
    private func image(_ row:V15WalkerGPURegression.Row)->UIImage?{
        let p=row.pixels
        guard let provider=CGDataProvider(data:row.preview as CFData),
              let cg=CGImage(width:p.width,height:p.height,bitsPerComponent:8,bitsPerPixel:32,
                  bytesPerRow:p.width*4,space:CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.last.rawValue),
                  provider:provider,decode:nil,shouldInterpolate:true,intent:.defaultIntent)
        else{return nil}
        return UIImage(cgImage:cg)
    }
    var body:some View{
        VStack(spacing:8){
            Text(status).font(.caption.monospacedDigit()).accessibilityIdentifier("nyc.walker.gpu.status")
            if let result{
                ScrollView{
                    LazyVGrid(columns:Array(repeating:GridItem(.flexible()),count:5),spacing:6){
                        ForEach(Array(result.rows.enumerated()),id:\.offset){_,row in
                            VStack(spacing:2){
                                if let image=image(row){
                                    Image(uiImage:image).resizable().scaledToFit()
                                        .background(Color.gray.opacity(0.15))
                                }
                                Text("L\(row.lod) \(row.clip) \(row.lighting)").font(.caption2)
                                Text("\(row.pixels.coverage) px").font(.caption2.monospacedDigit())
                            }
                        }
                    }
                }
            }
        }.padding(10)
        .task{
            guard !started else{return}
            started=true
            let root=Bundle.main.bundleURL.appendingPathComponent("NativeWorld/V15Walker",isDirectory:true)
            DispatchQueue.global(qos:.userInitiated).async{
                let outcome=Swift.Result{
                    let value=try V15WalkerGPURegression.run(root:root)
                    if let token=V15WalkerDirectEvidence.token{
                        try V15WalkerDirectEvidence.write(value,token:token)
                    }
                    return value
                }
                if case .failure(let error)=outcome,let token=V15WalkerDirectEvidence.token{
                    V15WalkerDirectEvidence.fail(error,token:token)
                }
                DispatchQueue.main.async{
                    switch outcome{
                    case .success(let value):
                        for probe in value.probes{
                            print("V15_WALKER_GPU_PROBE",probe.lod,probe.samples,probe.vertices,
                                  probe.maximumPositionError,probe.maximumNormalError)
                        }
                        for row in value.rows{
                            print("V15_WALKER_GPU_PIXELS",row.lod,row.clip,row.lighting,row.triangles,
                                  row.pixels.coverage,row.pixels.distinctColors,row.pixels.meanLuminance,row.gpuMilliseconds)
                        }
                        result=value
                        status=value.summary
                    case .failure(let error):status="FAIL "+String(describing:error)
                    }
                }
            }
        }
    }
}
#endif
