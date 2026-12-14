import Foundation
import Metal
import simd
import CryptoKit
import SwiftUI
import UIKit
import CoreGraphics
import Darwin

/// Isolated simulator diagnostic. No player, traffic, world slot, or
/// production admission is granted by this renderer regression.
enum V15PickupPixelRegression{
    static var enabled:Bool{
        #if targetEnvironment(simulator)
        return ProcessInfo.processInfo.arguments.contains("--nyc-v15-pickup-pixel-test")
        #else
        return false
        #endif
    }
    enum Fault:Error{case device,target,encoder,completion,pixels(String),receipt(String)}
    struct ResultRow{
        let yaw:Float
        let steering:Double
        let triangles,coverage,distinctColors:Int
        let gpuMilliseconds:Double
        let digest:String
        let image:UIImage
    }
    struct Receipt:Decodable{
        struct File:Decodable{let path,sha256:String;let bytes:Int}
        let schema,graftRun,gpuRun,triangles,payloadBytes:Int
        let recipe,bodySourceSHA256,donorSourceSHA256,derivedSourceSHA256:String
        let runtimeAdmitted,fullTextureMips:Bool
        let files:[File]
    }
    private static let side=V15PickupReviewBudget.side
    private static let rowBytes=side*8
    private static let resident=17792032
    private static func hash(_ bytes:Data)->String{
        SHA256.hash(data:bytes).map{String(format:"%02x",$0)}.joined()
    }
    private static func require(_ ok:Bool,_ label:String)throws{
        if !ok{throw Fault.receipt(label)}
    }
    static func run(root:URL)throws->[ResultRow]{
        guard enabled,let device=MTLCreateSystemDefaultDevice(),let library=device.makeDefaultLibrary(),
              let queue=device.makeCommandQueue() else{throw Fault.device}
        let receipt=try JSONDecoder().decode(Receipt.self,from:Data(contentsOf:root.appendingPathComponent("PICKUP_REVIEW_PACK.json")))
        try require(receipt.schema==1 && receipt.graftRun==49116991649 && receipt.gpuRun==49115942310 &&
                    receipt.recipe=="pickup-gt-wheel-graft-boundary-v2" && receipt.triangles==18175 &&
                    !receipt.runtimeAdmitted && receipt.fullTextureMips,"candidate receipt")
        try require(receipt.bodySourceSHA256=="304caa308fcedf3650eb9786ebf9274ff86e3f2333f102a3322c7c12a7076a9c" &&
                    receipt.donorSourceSHA256=="0a6ae1eb931161d7310bfaebaa1bab22948d28a3cdcdbb162e9917946440b837","source identities")
        try require(receipt.files.count==10 && Set(receipt.files.map(\.path)).count==10 &&
                    receipt.files.allSatisfy{(1...32*1024*1024).contains($0.bytes)} &&
                    receipt.files.reduce(0){$0+$1.bytes}==receipt.payloadBytes &&
                    receipt.payloadBytes==18018897,"complete bounded payload")
        let manifest=try JSONDecoder().decode(V14GPUTexture.Manifest.self,from:Data(contentsOf:root.appendingPathComponent("GPU_TEXTURE_MANIFEST.json")))
        try V14GPUTexture.validate(manifest)
        try require(manifest.textures.count==6,"source texture count")
        var expected=Set(["lod0.json","lod0.meshbin","PICKUP_WHEEL_GRAFT.json","GPU_TEXTURE_MANIFEST.json"])
        expected.formUnion(manifest.textures.map{"GPU/"+$0.path})
        try require(Set(receipt.files.map(\.path))==expected,"file membership")
        for file in receipt.files{
            let url=root.appendingPathComponent(file.path)
            let meta=try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
            try require(meta.isRegularFile==true && meta.isSymbolicLink != true && meta.fileSize==file.bytes,"file extent")
            let data=try Data(contentsOf:url,options:.mappedIfSafe)
            try require(data.count==file.bytes && hash(data)==file.sha256,"file hash")
        }
        for entry in manifest.textures{
            let file=receipt.files.first{$0.path=="GPU/"+entry.path}
            try require(file?.sha256==entry.sha256 && file?.bytes==entry.bytes,"texture parity")
        }
        let raw=try Data(contentsOf:root.appendingPathComponent("lod0.json"))
        let geometry=try Data(contentsOf:root.appendingPathComponent("lod0.meshbin"))
        let candidate=try V14IndexedVehicle.validate(indexData:raw,geometry:geometry,expectedIndexHash:hash(raw),digest:hash)
        try require(candidate.index.sourceSHA256==receipt.derivedSourceSHA256 && candidate.index.triangles==18175,"candidate binding")
        let plan=try V14VehicleDrawPlan.build(candidate:candidate,textures:manifest,budget:resident-12)
        let budget=try V15PickupReviewBudget(plan:plan,manifest:manifest,indexBytes:raw.count,payloadBytes:receipt.payloadBytes)
        try require(budget.rendererBytes==resident,"intact plan bytes")
        // Same authority implementation as the city renderer, but a
        // separate diagnostic instance: never grant a production lease.
        let ledger=V12ResourceAuthority()
        guard let finishLoad=ledger.reserveAllocation(bytes:budget.loadReservation,headroom:UInt64(os_proc_available_memory())) else{
            throw Fault.receipt("diagnostic load headroom")
        }
        let renderer:V14VehicleCandidateRenderer
        do{
            defer{finishLoad()}
            renderer=try V14VehicleCandidateRenderer(device:device,library:library,color:.rgba16Float,depth:.depth32Float,
                candidate:candidate,textureRoot:root.appendingPathComponent("GPU",isDirectory:true),
                textureManifest:manifest,budget:resident-12)
            try require(renderer.residentBytes==resident,"intact renderer bytes")
            try renderer.prepareRoadWheelRig()
        }
        let tracked=renderer.trackedResources
        try require(tracked.reduce(0){$0+$1.bytes}==budget.rendererBytes,"actual renderer resource census")
        ledger.updateTrackedGPUResident(tracked)
        defer{ledger.updateTrackedGPUResident([])}
        var rows=[ResultRow]()
        for yaw:Float in [0.45,2.15]{
            for steering in [-0.48,0.0,0.48]{
                rows.append(try render(renderer:renderer,device:device,queue:queue,yaw:yaw,steering:steering,
                    budget:budget,ledger:ledger,frameID:UInt64(rows.count+1)))
            }
        }
        let census=ledger.snapshot()
        try require(census.leases==0 && census.allocationTickets==0 && census.allocationReservedBytes==0 &&
                    census.trackedGPUInFlightBytes==0 && census.trackedGPUResidentBytes==resident &&
                    census.trackedGPURetiredBytes==0 && census.allocationDenied==0 && census.duplicateReleases==0,
                    "diagnostic resource fence balance")
        ledger.updateTrackedGPUResident([])
        try require(ledger.snapshot().trackedGPUResidentBytes==0,"diagnostic retirement")
        print("V15_PICKUP_RESOURCE_LEDGER",budget.rendererBytes,budget.uploadScratchBytes,budget.loadReservation,
              budget.frameBytes,budget.modeledPeak,census.peakAllocationReservedBytes ?? -1,"balanced")
        try require(rows.count==6 && rows.reduce(0){$0+$1.triangles}==109050,"draw census")
        // Same camera, lighting and wheel phase. A changed steering state
        // must produce a changed raw rendered frame at least at one view.
        try require([0,3].contains{Set(rows[$0..<($0+3)].map(\.digest)).count==3},"visible steering response")
        return rows
    }
    private static func texture(_ device:MTLDevice,_ format:MTLPixelFormat,
                                shaderRead:Bool=false)throws->MTLTexture {
        let d=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:format,width:side,height:side,mipmapped:false)
        d.storageMode = .private
        d.usage=shaderRead ? [.renderTarget,.shaderRead]:[.renderTarget]
        guard let texture=device.makeTexture(descriptor:d) else{throw Fault.target}
        return texture
    }

    private static func render(renderer:V14VehicleCandidateRenderer,
                               device:MTLDevice,queue:MTLCommandQueue,yaw:Float,steering:Double,
                               budget:V15PickupReviewBudget,ledger:V12ResourceAuthority,frameID:UInt64)throws->ResultRow {
        let overrides=try renderer.roadWheelOverrides(steering:steering,wheel:0.9)
        guard let finish=ledger.reserveAllocation(bytes:budget.frameBytes,headroom:UInt64(os_proc_available_memory())) else{
            throw Fault.receipt("frame target headroom")
        }
        defer{finish()}
        let color=try texture(device,.rgba16Float)
        let depth=try texture(device,.depth32Float)
        let shadow=try texture(device,.depth32Float,shaderRead:true)
        guard let command=queue.makeCommandBuffer(),
              let read=device.makeBuffer(length:rowBytes*side,options:.storageModeShared)
        else{throw Fault.target}
        let rendererResources=renderer.trackedResources
        let targets:[V12ResourceAuthority.TrackedGPUResource]=[
            .init(object:color as AnyObject,bytes:budget.colorBytes),
            .init(object:depth as AnyObject,bytes:budget.depthBytes),
            .init(object:shadow as AnyObject,bytes:budget.shadowBytes),
            .init(object:read as AnyObject,bytes:budget.readbackBytes)
        ]
        try require(read.length==budget.readbackBytes,"readback buffer extent")
        ledger.updateTrackedGPUResident(rendererResources+targets)
        defer{ledger.updateTrackedGPUResident(rendererResources)}
        guard ledger.admit(id:frameID,epoch:1,bytes:budget.rendererBytes+budget.frameBytes,tracked:rendererResources+targets)
        else{throw Fault.receipt("diagnostic GPU frame lease")}
        defer{_ = ledger.release(id:frameID,epoch:1)}
        finish()
        command.label="V15 offscreen pickup wheel and material regression"
        // Deliberately use the existing scene camera conventions and
        // original lighting; all coordinates here are local to a test.
        let params=SIMD4<Float>(0,0,1,yaw)
        let mode=SIMD4<Float>(2,0,14,0)
        let eye=V14SedanPilot.eye(params:params,mode:mode)
        var environment=V9Environment.midday

        let shadowPass=MTLRenderPassDescriptor()
        shadowPass.depthAttachment.texture=shadow
        shadowPass.depthAttachment.loadAction = .clear
        shadowPass.depthAttachment.storeAction = .store
        shadowPass.depthAttachment.clearDepth=1
        guard let shadowEncoder=command.makeRenderCommandEncoder(descriptor:shadowPass) else{throw Fault.encoder}
        do{
            defer{shadowEncoder.endEncoding()}
            shadowEncoder.setVertexBytes(&environment,length:MemoryLayout<V9Environment>.stride,index:6)
            try renderer.drawShadow(encoder:shadowEncoder,pose:matrix_identity_float4x4,overrides:overrides)
        }

        let pass=MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture=color
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor=MTLClearColorMake(0,0,0,0)
        pass.depthAttachment.texture=depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .dontCare
        pass.depthAttachment.clearDepth=1
        guard let encoder=command.makeRenderCommandEncoder(descriptor:pass) else{throw Fault.encoder}
        let triangles:Int
        do{
            defer{encoder.endEncoding()}
            encoder.setFragmentTexture(shadow,index:0)
            encoder.setFragmentBytes(&environment,length:MemoryLayout<V9Environment>.stride,index:6)
            let opaque=try renderer.draw(encoder:encoder,pose:matrix_identity_float4x4,
                params:params,mode:mode,camera:eye,overrides:overrides,transparent:false)
            let transparent=try renderer.draw(encoder:encoder,pose:matrix_identity_float4x4,
                params:params,mode:mode,camera:eye,overrides:overrides,transparent:true)
            triangles=opaque+transparent
        }
        guard triangles==18175,
              let blit=command.makeBlitCommandEncoder() else{throw Fault.encoder}
        blit.copy(from:color,sourceSlice:0,sourceLevel:0,sourceOrigin:.init(x:0,y:0,z:0),
                  sourceSize:.init(width:side,height:side,depth:1),to:read,destinationOffset:0,
                  destinationBytesPerRow:rowBytes,destinationBytesPerImage:rowBytes*side)
        blit.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        guard command.status == .completed,command.error==nil else{throw Fault.completion}
        // Decode half-float bit patterns without converting or tonemapping.
        // Alpha zero identifies cleared background; all written components
        // must be finite. Coverage and color variation rule out empty/flat
        // clears, but are not a claim of subjective art quality.
        let values=read.contents().assumingMemoryBound(to:UInt16.self)
        var coverage=0,colors=Set<UInt64>()
        var rgba=[UInt8](repeating:0,count:side*side*4)
        // Presentation evidence only. The raw half-float samples are still
        // validated and hashed before display conversion.
        func display(_ bits:UInt16)->UInt8{
            let linear=max(0,Double(Float16(bitPattern:bits)))
            return UInt8((pow(linear/(1+linear),1/2.2)*255).rounded())
        }
        for pixel in 0..<(side*side){
            let i=pixel*4
            let r=values[i],g=values[i+1],b=values[i+2],a=values[i+3]
            guard [r,g,b,a].allSatisfy({$0 & 0x7c00 != 0x7c00}) else{
                throw Fault.pixels("pickup"+" nonfinite")
            }
            if a & 0x7fff == 0{continue}
            rgba[i]=display(r);rgba[i+1]=display(g);rgba[i+2]=display(b);rgba[i+3]=255
            coverage+=1
            colors.insert(UInt64(r)<<32 | UInt64(g)<<16 | UInt64(b))
        }
        guard coverage>=64,coverage<side*side,colors.count>=8 else{
            throw Fault.pixels("pickup"+" coverage="+String(coverage)+" colors="+String(colors.count))
        }
        let ms=command.gpuEndTime>command.gpuStartTime ?
            (command.gpuEndTime-command.gpuStartTime)*1000:0
        let raw=Data(bytes:read.contents(),count:rowBytes*side)
        guard let provider=CGDataProvider(data:Data(rgba) as CFData),
              let image=CGImage(width:side,height:side,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:side*4,
                space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.last.rawValue),
                provider:provider,decode:nil,shouldInterpolate:false,intent:.defaultIntent) else{throw Fault.target}
        return .init(yaw:yaw,steering:steering,triangles:triangles,coverage:coverage,
                     distinctColors:colors.count,gpuMilliseconds:ms,digest:hash(raw),image:UIImage(cgImage:image))
    }
}


struct V15PickupPixelTestScreen:View{
    @State private var status="RUNNING"
    @State private var rows:[V15PickupPixelRegression.ResultRow]=[]
    @State private var started=false
    var body:some View{
        VStack(spacing:8){
            Text(status).font(.system(.caption,design:.monospaced))
                .accessibilityIdentifier("nyc.pickup.pixelTest")
            if !rows.isEmpty{
                HStack(spacing:8){
                    ForEach(0..<rows.count,id:\.self){i in
                        VStack(spacing:4){
                            Image(uiImage:rows[i].image).resizable().aspectRatio(1,contentMode:.fit)
                            Text(String(format:"%.2f / %.2f",Double(rows[i].yaw),rows[i].steering))
                                .font(.system(.caption2,design:.monospaced))
                        }
                    }
                }
            }
        }.padding()
        .task{
            guard !started else{return}
            started=true
            let root=Bundle.main.bundleURL.appendingPathComponent("NativeWorld/V15PickupReview",isDirectory:true)
            DispatchQueue.global(qos:.userInitiated).async{
                let result=Result{try V15PickupPixelRegression.run(root:root)}
                DispatchQueue.main.async{
                    switch result{
                    case .success(let rendered):
                        rows=rendered
                        for r in rendered{
                            print("V15_PICKUP_GPU_PIXELS",r.yaw,r.steering,r.triangles,r.coverage,r.distinctColors,r.digest,r.gpuMilliseconds)
                        }
                        status="PASS views=6 triangles=109050 resident=17792032 minPixels=\(rendered.map(\.coverage).min() ?? 0)"
                    case .failure(let error):status="FAIL "+String(describing:error)
                    }
                }
            }
        }
    }
}
