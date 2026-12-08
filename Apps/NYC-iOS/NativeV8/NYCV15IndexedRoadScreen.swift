import Foundation
import MetalKit
import SwiftUI
import simd

/// Isolated real-asset GPU/native ownership check. No save state, player
/// controls, traffic, or incomplete-city publication.
private final class V15IndexedRoadModel:ObservableObject{
    @Published var status="Opening indexed road fixture"
    @Published var frames=0
    @Published var triangles=0
    @Published var nativeBytes=0
    @Published var gpuBytes=0
    @Published var groundOK=false
}
private final class V15IndexedRoadRenderer:NSObject,MTKViewDelegate{
    private struct Fixture:Decodable{let x,z:Int32;let triangles:Int}
    private let model:V15IndexedRoadModel
    private var gpu:V15IndexedRoadGPU?
    private var world:OpaquePointer?
    private var queue:MTLCommandQueue?
    private var depth:MTLDepthStencilState?
    private var height:Float=0
    private var submitted=false
    private let budget=128*1024*1024
    init(model:V15IndexedRoadModel){self.model=model}
    deinit{if let world{nyc_world_destroy(world)}}
    private enum Invalid:Error{case device,fixture,contact,budget}
    func configure(_ view:MTKView){
        guard let device=MTLCreateSystemDefaultDevice(),let q=device.makeCommandQueue() else{model.status="Metal unavailable";return}
        view.device=device;view.colorPixelFormat = .bgra8Unorm;view.depthStencilPixelFormat = .depth32Float
        view.clearColor=MTLClearColor(red:0.55,green:0.66,blue:0.73,alpha:1)
        view.preferredFramesPerSecond=30
        let d=MTLDepthStencilDescriptor();d.depthCompareFunction = .less;d.isDepthWriteEnabled=true
        guard let depth=device.makeDepthStencilState(descriptor:d) else{model.status="Depth unavailable";return}
        self.depth=depth;queue=q
        do{
            let root=Bundle.main.bundleURL.appendingPathComponent("NativeWorld/V15IndexedRoadFixture",isDirectory:true)
            let fixture=try JSONDecoder().decode(Fixture.self,from:Data(contentsOf:root.appendingPathComponent("fixture.json")))
            let pack=try V15IndexedRoadPack(directory:root,parentManifest:root.appendingPathComponent("curve-roads.json"))
            let id=V8CellID(x:fixture.x,z:fixture.z)
            guard let cell=try pack.load(id),cell.triangles==fixture.triangles,cell.charge<budget else{throw Invalid.fixture}
            guard let w=nyc_world_create() else{throw Invalid.device}
            world=w
            let size=MemoryLayout<NYCGroundTriangle>.stride
            guard size==36,cell.contact.count==cell.contactTriangles*size,cell.contactTriangles>0 else{throw Invalid.contact}
            // Explicitly aligned staging storage. Native install copies
            // synchronously; neither this allocation nor cell Data survives.
            let p=UnsafeMutablePointer<NYCGroundTriangle>.allocate(capacity:cell.contactTriangles)
            defer{p.deallocate()}
            cell.contact.withUnsafeBytes{raw in
                UnsafeMutableRawPointer(p).copyMemory(from:raw.baseAddress!,byteCount:raw.count)
            }
            guard nyc_world_set_surveyed_physics_cell(w,id.x,id.z,nil,0,p,UInt32(cell.contactTriangles)) != 0 else{throw Invalid.contact}
            let receipt=nyc_world_physics_memory(w,id.x,id.z)
            guard receipt.present != 0,receipt.groundCount==UInt32(cell.contactTriangles) else{throw Invalid.contact}
            let native=Int(receipt.groundBytes+receipt.binBytes+receipt.obstacleBytes+receipt.airBytes+receipt.cellBytes)
            guard native<budget else{throw Invalid.budget}
            var valid=false
            for i in stride(from:0,to:cell.contactTriangles,by:max(1,cell.contactTriangles/128)){
                let t=p[i]
                let x=(Double(t.ax)+Double(t.bx)+Double(t.cx))/3
                let z=(Double(t.az)+Double(t.bz)+Double(t.cz))/3
                if x<=Double(id.x)*64 + 0.01 || x>=Double(id.x+1)*64 - 0.01 || z<=Double(id.z)*64 + 0.01 || z>=Double(id.z+1)*64 - 0.01{continue}
                var y=0.0
                if nyc_world_actor_ground(w,x,z,&y)==2{
                    height=Float(y);valid=true;break
                }
            }
            guard valid else{throw Invalid.contact}
            let g=try V15IndexedRoadGPU(cell:cell,device:device,color:view.colorPixelFormat,depth:view.depthStencilPixelFormat,limit:budget-native)
            gpu=g
            model.nativeBytes=native;model.gpuBytes=g.allocatedBytes;model.triangles=g.triangles
            model.groundOK=true;model.status="Native ready · waiting for GPU"
        }catch{model.status="Fixture error: "+String(describing:error)}
    }
    func mtkView(_ view:MTKView,drawableSizeWillChange size:CGSize){}
    private func camera(_ aspect:Float)->simd_float4x4{
        let target=SIMD3<Float>(32,height,32),eye=target+SIMD3<Float>(54,78,68)
        let z=simd_normalize(eye-target),x=simd_normalize(simd_cross(SIMD3<Float>(0,1,0),z)),y=simd_cross(z,x)
        let v=simd_float4x4(columns:(SIMD4(x.x,y.x,z.x,0),SIMD4(x.y,y.y,z.y,0),SIMD4(x.z,y.z,z.z,0),SIMD4(-simd_dot(x,eye),-simd_dot(y,eye),-simd_dot(z,eye),1)))
        let sy:Float=1/tan(Float.pi/7),sx=sy/max(0.1,aspect),n:Float=0.1,f:Float=400
        let p=simd_float4x4(columns:(SIMD4(sx,0,0,0),SIMD4(0,sy,0,0),SIMD4(0,0,f/(n-f),-1),SIMD4(0,0,n*f/(n-f),0)))
        return p*v
    }
    func draw(in view:MTKView){
        guard !submitted,let gpu,let queue,let depth,let drawable=view.currentDrawable,
              let pass=view.currentRenderPassDescriptor,let command=queue.makeCommandBuffer(),
              let e=command.makeRenderCommandEncoder(descriptor:pass) else{return}
        submitted=true
        e.setDepthStencilState(depth)
        gpu.draw(encoder:e,matrix:camera(Float(view.drawableSize.width/max(1,view.drawableSize.height))))
        e.endEncoding();command.present(drawable)
        command.addCompletedHandler{[weak self] b in
            let success=b.status == .completed
            DispatchQueue.main.async{
                guard let self else{return}
                self.submitted=false
                if success{self.model.frames+=1;self.model.status="Indexed GPU ready"}
                else{self.model.status="GPU error"}
            }
        }
        command.commit()
    }
}
private struct V15IndexedRoadView:UIViewRepresentable{
    @ObservedObject var model:V15IndexedRoadModel
    func makeCoordinator()->V15IndexedRoadRenderer{V15IndexedRoadRenderer(model:model)}
    func makeUIView(context:Context)->MTKView{
        let v=MTKView();context.coordinator.configure(v);v.delegate=context.coordinator;return v
    }
    func updateUIView(_ view:MTKView,context:Context){}
    static func dismantleUIView(_ view:MTKView,coordinator:V15IndexedRoadRenderer){view.isPaused=true;view.delegate=nil}
}
struct V15IndexedRoadScreen:View{
    @StateObject private var model=V15IndexedRoadModel()
    var body:some View{
        ZStack(alignment:.topLeading){
            V15IndexedRoadView(model:model).ignoresSafeArea()
            VStack(alignment:.leading,spacing:6){
                Text("V15 · Indexed Road Fixture").font(.headline)
                Text(model.status).accessibilityIdentifier("v15-index-status")
                Text("Triangles \(model.triangles)").accessibilityIdentifier("v15-index-triangles").accessibilityValue(String(model.triangles))
                Text("GPU frames \(model.frames)").accessibilityIdentifier("v15-index-frames").accessibilityValue(String(model.frames))
                Text("Native contact \(model.groundOK ? "ready":"waiting")").accessibilityIdentifier("v15-index-contact")
                Text(String(format:"GPU %.2f MiB · Native %.2f MiB",Double(model.gpuBytes)/1048576,Double(model.nativeBytes)/1048576))
                Text("Single-cell diagnostic · not playable city")
            }.font(.caption.monospacedDigit()).padding(14).background(.ultraThinMaterial,in:RoundedRectangle(cornerRadius:14)).padding()
        }
    }
}
