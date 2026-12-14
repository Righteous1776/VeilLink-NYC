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
        let steering,wheelPhase:Double
        let triangles,coverage,distinctColors:Int
        let gpuMilliseconds:Double
        let digest:String
        let image:UIImage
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
    static let coexistResident=20295432
    static let qualifiedRoadResident=2503400
    static func run(root:URL)throws->[ResultRow]{
        guard enabled,let device=MTLCreateSystemDefaultDevice(),let library=device.makeDefaultLibrary(),
              let queue=device.makeCommandQueue() else{throw Fault.device}
        // Reserve before reading, hashing or decoding the candidate.
        // This instance remains diagnostic-only; no live road mask changes.
        let ledger=V12ResourceAuthority()
        // Instantiate the same four renderers as the production low-LOD
        // path, with the production source pins and budget, not mock buffers.
        let fleet=V15RoadRuntimePack.open(directory:root.deletingLastPathComponent(),
            device:device,library:library,depth:.depth32Float,
            requested:V15RoadRuntimePack.qualifiedMask,reserve:{bytes in
                ledger.reserveAllocation(bytes:bytes,headroom:UInt64(os_proc_available_memory()))
            },notice:{print("V15_PICKUP_COEXIST_FLEET",$0)})
        try require(Set(fleet.keys)==Set([UInt32(1),2,3,4]),"actual qualified renderer inventory")
        let fleetBytes=fleet.values.reduce(0){$0+$1.renderer.residentBytes}
        let fleetTracked=fleet.keys.sorted().flatMap{fleet[$0]!.renderer.trackedResources}
        try require(fleetBytes==qualifiedRoadResident &&
                    fleetTracked.reduce(0){$0+$1.bytes}==fleetBytes,"actual fleet resource census")
        ledger.updateTrackedGPUResident(fleetTracked)
        defer{ledger.updateTrackedGPUResident([])}
        // The existing GPU objects stay alive during the entire pickup load
        // and all eight frames. The reservation counts only new load bytes.
        guard let finishLoad=ledger.reserveAllocation(bytes:V15PickupReviewPack.loadReservation,
                headroom:UInt64(os_proc_available_memory())) else{
            throw Fault.receipt("diagnostic load headroom")
        }
        let renderer:V14VehicleCandidateRenderer
        let budget:V15PickupReviewBudget
        do{
            defer{finishLoad()}
            let prepared=try V15PickupReviewPack.open(root:root,digest:hash)
            budget=prepared.budget
            renderer=try V14VehicleCandidateRenderer(device:device,library:library,color:.rgba16Float,depth:.depth32Float,
                candidate:prepared.candidate,textureRoot:prepared.root.appendingPathComponent("GPU",isDirectory:true),
                textureManifest:prepared.manifest,budget:resident-12)
            try require(renderer.residentBytes==resident,"intact renderer bytes")
            try renderer.prepareRoadWheelRig()
        }
        let tracked=renderer.trackedResources
        try require(tracked.reduce(0){$0+$1.bytes}==budget.rendererBytes,"actual renderer resource census")
        let combined=fleetTracked+tracked
        try require(combined.reduce(0){$0+$1.bytes}==coexistResident,"combined renderer resource census")
        ledger.updateTrackedGPUResident(combined)
        try require(ledger.snapshot().trackedGPUResidentBytes==coexistResident,"actual shared ledger census")
        defer{ledger.updateTrackedGPUResident(fleetTracked)}
        var rows=[ResultRow]()
        for yaw:Float in [0.45,2.15]{
            for steering in [-0.48,0.0,0.48]{
                rows.append(try render(renderer:renderer,device:device,queue:queue,yaw:yaw,steering:steering,
                    budget:budget,ledger:ledger,frameID:UInt64(rows.count+1),wheelPhase:0.9,coResident:fleetTracked))
            }
        }
        // Isolate wheel roll from steering: the two neutral-steer views
        // above are the matched reference frames for these extra samples.
        for yaw:Float in [0.45,2.15]{
            rows.append(try render(renderer:renderer,device:device,queue:queue,yaw:yaw,steering:0,
                budget:budget,ledger:ledger,frameID:UInt64(rows.count+1),wheelPhase:2.1,coResident:fleetTracked))
        }
        let census=ledger.snapshot()
        try require(census.leases==0 && census.allocationTickets==0 && census.allocationReservedBytes==0 &&
                    census.trackedGPUInFlightBytes==0 && census.trackedGPUResidentBytes==coexistResident &&
                    census.trackedGPURetiredBytes==0 && census.allocationDenied==0 && census.duplicateReleases==0,
                    "diagnostic resource fence balance")
        ledger.updateTrackedGPUResident(fleetTracked)
        try require(ledger.snapshot().trackedGPUResidentBytes==qualifiedRoadResident,
                    "pickup retirement preserves fleet accounting")
        ledger.updateTrackedGPUResident([])
        try require(ledger.snapshot().trackedGPUResidentBytes==0,"diagnostic retirement")
        // Keep all renderer objects live through the retirement checks.
        withExtendedLifetime(fleet){}
        print("V15_PICKUP_ACTUAL_COEXISTENCE",fleetBytes,resident,coexistResident,"balanced")
        print("V15_PICKUP_RESOURCE_LEDGER",budget.rendererBytes,budget.uploadScratchBytes,budget.loadReservation,
              budget.frameBytes,budget.modeledPeak,census.peakAllocationReservedBytes ?? -1,"balanced")
        try require(rows.count==8 && rows.reduce(0){$0+$1.triangles}==145400,"draw census")
        // Same camera, lighting and wheel phase. A changed steering state
        // must produce a changed raw rendered frame at least at one view.
        try require([0,3].contains{Set(rows[$0..<($0+3)].map(\.digest)).count==3},"visible steering response")
        try require(rows[1].yaw==rows[6].yaw && rows[4].yaw==rows[7].yaw &&
                    rows[1].steering==rows[6].steering && rows[4].steering==rows[7].steering,
                    "matched wheel roll views")
        try require(rows[1].digest != rows[6].digest || rows[4].digest != rows[7].digest,
                    "visible wheel roll response")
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
                               budget:V15PickupReviewBudget,ledger:V12ResourceAuthority,frameID:UInt64,wheelPhase:Double,
                               coResident:[V12ResourceAuthority.TrackedGPUResource])throws->ResultRow {
        let overrides=try renderer.roadWheelOverrides(steering:steering,wheel:wheelPhase)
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
        ledger.updateTrackedGPUResident(coResident+rendererResources+targets)
        defer{ledger.updateTrackedGPUResident(coResident+rendererResources)}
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
        return .init(yaw:yaw,steering:steering,wheelPhase:wheelPhase,triangles:triangles,coverage:coverage,
                     distinctColors:colors.count,gpuMilliseconds:ms,digest:hash(raw),image:UIImage(cgImage:image))
    }
}


struct V15PickupPixelTestScreen:View{
    @State private var status="RUNNING"
    @State private var rows:[V15PickupPixelRegression.ResultRow]=[]
    @State private var started=false
    @State private var selected=0
    var body:some View{
        VStack(spacing:8){
            Text(status).font(.system(.caption,design:.monospaced))
                .accessibilityIdentifier("nyc.pickup.pixelTest")
            if !rows.isEmpty{
                let row=rows[selected]
                HStack(spacing:16){
                    Image(uiImage:row.image)
                        .resizable().interpolation(.none)
                        .aspectRatio(1,contentMode:.fit)
                        .frame(maxWidth:256,maxHeight:256)
                        .accessibilityIdentifier("nyc.pickup.focusedImage")
                    VStack(alignment:.leading,spacing:6){
                        Text("View \(selected+1)/\(rows.count)")
                            .accessibilityIdentifier("nyc.pickup.viewIndex")
                        Text(String(format:"Yaw %.2f / steer %.2f / roll %.2f",
                            Double(row.yaw),row.steering,row.wheelPhase))
                        Text("Pixels \(row.coverage) / colors \(row.distinctColors)")
                        Text("SHA256 "+row.digest).font(.system(.caption2,design:.monospaced))
                            .textSelection(.enabled)
                            .accessibilityIdentifier("nyc.pickup.viewDigest")
                        HStack{
                            Button("Previous"){selected=max(0,selected-1)}
                                .disabled(selected==0)
                            Button("Next"){selected=min(rows.count-1,selected+1)}
                                .disabled(selected==rows.count-1)
                                .accessibilityIdentifier("nyc.pickup.nextView")
                        }
                    }.font(.system(.caption,design:.monospaced))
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
                            print("V15_PICKUP_GPU_PIXELS",r.yaw,r.steering,r.wheelPhase,r.triangles,r.coverage,r.distinctColors,r.digest,r.gpuMilliseconds)
                        }
                        status="PASS views=8 triangles=145400 resident=17792032 coexist=20295432 fleet=4 minPixels=\(rendered.map(\.coverage).min() ?? 0)"
                    case .failure(let error):status="FAIL "+String(describing:error)
                    }
                }
            }
        }
    }
}
