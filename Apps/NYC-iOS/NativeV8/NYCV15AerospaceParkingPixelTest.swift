import Foundation
import Metal
import simd
import CryptoKit
import SwiftUI

/// Offscreen simulator-only asset regression. There is no playable scene,
/// facility location, player, ownership transaction or production receipt.
enum V15ParkingPixelRegression {
    static var enabled:Bool {
        #if targetEnvironment(simulator)
        return ProcessInfo.processInfo.arguments.contains("--nyc-v15-parking-pixel-test")
        #else
        return false
        #endif
    }
    enum Fault:Error {case device,target,encoder,completion,pixels(String)}
    struct ResultRow {
        let family:String
        let triangles,coverage,distinctColors:Int
        let gpuMilliseconds:Double
    }
    private static let side=256
    private static let rowBytes=side*8

    static func run(root:URL)throws->[ResultRow] {
        guard enabled,let device=MTLCreateSystemDefaultDevice(),
              let library=device.makeDefaultLibrary(),let queue=device.makeCommandQueue()
        else{throw Fault.device}
        let models=try V15ParkingMetalPack.open(root:root){
            SHA256.hash(data:$0).map{String(format:"%02x",$0)}.joined()
        }
        guard models.count==4 else{throw Fault.device}
        var rows=[ResultRow]()
        for model in models {
            // Each renderer is released before the next family. Use the
            // real original geometry and GPU material texture blocks.
            try autoreleasepool {
                let renderer=try V14VehicleCandidateRenderer(device:device,library:library,
                    color:.rgba16Float,depth:.depth32Float,candidate:model.candidate,
                    textureRoot:root.appendingPathComponent("GPU",isDirectory:true),
                    textureManifest:model.manifest,budget:V15ParkingMetalPack.modelBudget,
                    rootFit:model.fit)
                for yaw:Float in [0.45,2.15]{
                    rows.append(try render(model:model,renderer:renderer,device:device,queue:queue,yaw:yaw))
                }
            }
        }
        guard rows.count==8 else{throw Fault.completion}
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

    private static func render(model:V15ParkingMetalPack.Model,renderer:V14VehicleCandidateRenderer,
                               device:MTLDevice,queue:MTLCommandQueue,yaw:Float)throws->ResultRow {
        let color=try texture(device,.rgba16Float)
        let depth=try texture(device,.depth32Float)
        let shadow=try texture(device,.depth32Float,shaderRead:true)
        guard let command=queue.makeCommandBuffer(),
              let read=device.makeBuffer(length:rowBytes*side,options:.storageModeShared)
        else{throw Fault.target}
        command.label="V15 offscreen parking material regression"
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
            try renderer.drawShadow(encoder:shadowEncoder,pose:matrix_identity_float4x4,overrides:[:])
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
                params:params,mode:mode,camera:eye,overrides:[:],transparent:false)
            let transparent=try renderer.draw(encoder:encoder,pose:matrix_identity_float4x4,
                params:params,mode:mode,camera:eye,overrides:[:],transparent:true)
            triangles=opaque+transparent
        }
        guard triangles==model.asset.triangles,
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
        for pixel in 0..<(side*side){
            let i=pixel*4
            let r=values[i],g=values[i+1],b=values[i+2],a=values[i+3]
            guard [r,g,b,a].allSatisfy({$0 & 0x7c00 != 0x7c00}) else{
                throw Fault.pixels(model.asset.id+" nonfinite")
            }
            if a & 0x7fff == 0{continue}
            coverage+=1
            colors.insert(UInt64(r)<<32 | UInt64(g)<<16 | UInt64(b))
        }
        guard coverage>=64,coverage<side*side,colors.count>=8 else{
            throw Fault.pixels(model.asset.id+" coverage="+String(coverage)+" colors="+String(colors.count))
        }
        let ms=command.gpuEndTime>command.gpuStartTime ?
            (command.gpuEndTime-command.gpuStartTime)*1000:0
        return .init(family:model.asset.id,triangles:triangles,coverage:coverage,
                     distinctColors:colors.count,gpuMilliseconds:ms)
    }
}

/// Explicit simulator diagnostic status only. No preview, navigation or
/// additional gameplay path is presented to the user.
struct V15ParkingPixelTestScreen:View {
    @State private var status="RUNNING"
    @State private var started=false
    var body:some View{
        Text(status).font(.system(.caption,design:.monospaced))
            .accessibilityIdentifier("nyc.parking.pixelTest")
            .task{
                guard !started else{return}
                started=true
                let root=Bundle.main.bundleURL.appendingPathComponent("NativeWorld/V15ParkingMetal",isDirectory:true)
                DispatchQueue.global(qos:.userInitiated).async{
                    let result=Result{try V15ParkingPixelRegression.run(root:root)}
                    DispatchQueue.main.async{
                        switch result{
                        case .success(let rows):
                            for r in rows{
                                print("V15_PARKING_GPU_PIXELS",r.family,r.triangles,r.coverage,r.distinctColors,r.gpuMilliseconds)
                            }
                            status="PASS models=4 views=\(rows.count) triangles=\(rows.reduce(0){$0+$1.triangles}) minPixels=\(rows.map(\.coverage).min() ?? 0)"
                        case .failure(let error):status="FAIL "+String(describing:error)
                        }
                    }
                }
            }
    }
}
