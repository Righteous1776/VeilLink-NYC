import SwiftUI
import MetalKit
import simd

private struct V15GalleryUniform {
    var eye:SIMD4<Float>
    var right:SIMD4<Float>
    var up:SIMD4<Float>
    var forward:SIMD4<Float>
    var projection:SIMD4<Float>
    var translation:SIMD4<Float>
    var rotation:SIMD4<Float>
}
final class V15GalleryRenderer:NSObject,MTKViewDelegate {
    private let queue:MTLCommandQueue
    private let pipeline:MTLRenderPipelineState
    private let depth:MTLDepthStencilState
    private let environment:MTLBuffer
    private let craft:MTLBuffer
    private let environmentCount:Int
    private let craftCount:Int
    private let halos:[V15GalleryPalette:MTLBuffer]
    private let haloCounts:[V15GalleryPalette:Int]
    private var motion:V15GalleryMotionMode = .full
    private var snapshot:V15GallerySnapshot
    private let layout:V15GalleryLayout
    private let receipt:(V15GalleryFrameReceipt)->Void
    private let flight=DispatchSemaphore(value:2)
    private(set) var drawCount:UInt64=0
    init(view:MTKView,layout:V15GalleryLayout,snapshot:V15GallerySnapshot,receipt:@escaping(V15GalleryFrameReceipt)->Void)throws {
        guard let device=view.device,
              let queue=device.makeCommandQueue(),
              let library=device.makeDefaultLibrary(),
              let vertex=library.makeFunction(name:"v15_gallery_vertex"),
              let fragment=library.makeFunction(name:"v15_gallery_fragment") else {
            throw V15GalleryError.renderer
        }
        let scene=V15GalleryMesh.gallery(layout)
        let vehicle=V15GalleryMesh.craft()
        guard scene.valid,vehicle.valid,MemoryLayout<V15GalleryVertex>.stride==32,
              MemoryLayout<V15GalleryUniform>.stride==112 else{throw V15GalleryError.renderer}
        func upload(_ mesh:V15GalleryMesh)->MTLBuffer? {
            mesh.vertices.withUnsafeBytes { bytes in
                guard let start=bytes.baseAddress else{return nil}
                return device.makeBuffer(bytes:start,length:bytes.count,options:.storageModeShared)
            }
        }
        guard let environment=upload(scene),let craft=upload(vehicle) else{throw V15GalleryError.renderer}
        var haloBuffers=[V15GalleryPalette:MTLBuffer]()
        var counts=[V15GalleryPalette:Int]()
        for palette in V15GalleryPalette.allCases{
            let mesh=V15GalleryAnimation.halo(for:palette)
            guard mesh.valid,let buffer=upload(mesh) else{throw V15GalleryError.renderer}
            haloBuffers[palette]=buffer;counts[palette]=mesh.vertices.count
        }
        self.halos=haloBuffers;self.haloCounts=counts
        let descriptor=MTLRenderPipelineDescriptor()
        descriptor.label="V15 original gallery"
        descriptor.vertexFunction=vertex
        descriptor.fragmentFunction=fragment
        descriptor.colorAttachments[0].pixelFormat=view.colorPixelFormat
        descriptor.depthAttachmentPixelFormat=view.depthStencilPixelFormat
        descriptor.sampleCount=view.sampleCount
        let depthDescriptor=MTLDepthStencilDescriptor()
        depthDescriptor.depthCompareFunction = .lessEqual
        depthDescriptor.isDepthWriteEnabled=true
        guard let depth=device.makeDepthStencilState(descriptor:depthDescriptor) else {
            throw V15GalleryError.renderer
        }
        self.queue=queue
        self.pipeline=try device.makeRenderPipelineState(descriptor:descriptor)
        self.depth=depth
        self.environment=environment
        self.craft=craft
        environmentCount=scene.vertices.count
        craftCount=vehicle.vertices.count
        self.snapshot=snapshot
        self.layout=layout
        self.receipt=receipt
        super.init()
    }
    func update(_ value:V15GallerySnapshot,motion:V15GalleryMotionMode) {
        snapshot=value;self.motion=motion
    }
    func mtkView(_ view:MTKView,drawableSizeWillChange size:CGSize) {}
    private func uniform(aspect:Float)->V15GalleryUniform {
        let camera=V15GalleryCamera.frame(pose:snapshot.pose,layout:layout)
        let eye=V15GalleryMesh.vector(camera.eye)
        let target=V15GalleryMesh.vector(camera.target)
        let forward=simd_normalize(target-eye)
        let right=simd_normalize(simd_cross(forward,SIMD3<Float>(0,1,0)))
        let up=simd_normalize(simd_cross(right,forward))
        func packed(_ v:SIMD3<Float>)->SIMD4<Float> {SIMD4(v.x,v.y,v.z,0)}
        let scale:Float=1.5
        return .init(eye:packed(eye),right:packed(right),up:packed(up),forward:packed(forward),
                     projection:SIMD4(scale/max(aspect,0.1),scale,0.1,100),
                     translation:.zero,rotation:SIMD4(1,0,0,0))
    }
    func draw(in view:MTKView) {
        guard view.drawableSize.width>0,view.drawableSize.height>0,
              flight.wait(timeout:.now()) == .success else{return}
        guard let drawable=view.currentDrawable,
              let pass=view.currentRenderPassDescriptor,
              let command=queue.makeCommandBuffer(),
              let encoder=command.makeRenderCommandEncoder(descriptor:pass) else {
            flight.signal()
            return
        }
        encoder.label="V15 gallery scene"
        encoder.setRenderPipelineState(pipeline)
        encoder.setDepthStencilState(depth)
        encoder.setCullMode(.none)
        var uniforms=uniform(aspect:Float(view.drawableSize.width/view.drawableSize.height))
        encoder.setVertexBuffer(environment,offset:0,index:0)
        encoder.setVertexBytes(&uniforms,length:MemoryLayout<V15GalleryUniform>.stride,index:1)
        encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:environmentCount)
        let p=V15GalleryMesh.vector(snapshot.pose.position)
        let yaw=Float(snapshot.pose.yaw)
        uniforms.translation=SIMD4(p.x,p.y,p.z,0)
        uniforms.rotation=SIMD4(cos(yaw),sin(yaw),0,0)
        encoder.setVertexBuffer(craft,offset:0,index:0)
        encoder.setVertexBytes(&uniforms,length:MemoryLayout<V15GalleryUniform>.stride,index:1)
        encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:craftCount)
        for exhibit in layout.exhibits{
            guard let buffer=halos[exhibit.palette],let count=haloCounts[exhibit.palette] else{continue}
            let pose=V15GalleryAnimation.pose(for:exhibit,tick:snapshot.tick,motion:motion,collected:snapshot.collected.contains(exhibit.id))
            let center=V15GalleryMesh.vector(pose.translation)
            let angle=Float(pose.angle)
            uniforms.translation=SIMD4(center.x,center.y,center.z,0)
            uniforms.rotation=SIMD4(cos(angle),sin(angle),0,0)
            encoder.setVertexBuffer(buffer,offset:0,index:0)
            encoder.setVertexBytes(&uniforms,length:MemoryLayout<V15GalleryUniform>.stride,index:1)
            encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:count)
        }
        encoder.endEncoding()
        command.present(drawable)
        let gate=flight
        drawCount &+= 1
        let submission=drawCount
        let tick=snapshot.tick
        let publish=receipt
        command.addCompletedHandler { result in
            gate.signal()
            let finished=V15GalleryFrameReceipt(submission:submission,
                                                simulationTick:tick,
                                                completed:result.status == .completed)
            DispatchQueue.main.async {publish(finished)}
        }
        command.commit()
    }
}
struct V15GalleryMetalView:UIViewRepresentable {
    let layout:V15GalleryLayout
    let snapshot:V15GallerySnapshot
    let motion:V15GalleryMotionMode
    let failure:()->Void
    let receipt:(V15GalleryFrameReceipt)->Void
    final class Coordinator {
        var renderer:V15GalleryRenderer?
    }
    func makeCoordinator()->Coordinator {Coordinator()}
    func makeUIView(context:Context)->MTKView {
        let view=MTKView(frame:.zero,device:MTLCreateSystemDefaultDevice())
        view.colorPixelFormat = .bgra8Unorm
        view.depthStencilPixelFormat = .depth32Float
        view.clearColor=MTLClearColor(red:0.035,green:0.055,blue:0.10,alpha:1)
        view.clearDepth=1
        view.sampleCount=1
        view.isPaused=true
        view.enableSetNeedsDisplay=true
        view.framebufferOnly=true
        do {
            let renderer=try V15GalleryRenderer(view:view,layout:layout,snapshot:snapshot,receipt:receipt)
            context.coordinator.renderer=renderer
            view.delegate=renderer
        } catch {
            DispatchQueue.main.async {failure()}
        }
        return view
    }
    func updateUIView(_ view:MTKView,context:Context) {
        context.coordinator.renderer?.update(snapshot,motion:motion)
        view.setNeedsDisplay()
    }
    static func dismantleUIView(_ view:MTKView,coordinator:Coordinator) {
        view.isPaused=true
        view.delegate=nil
        coordinator.renderer=nil
    }
}
