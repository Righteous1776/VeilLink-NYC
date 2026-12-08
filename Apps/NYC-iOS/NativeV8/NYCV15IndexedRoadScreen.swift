import Foundation
import CryptoKit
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
    @Published var lod="near"
    @Published var nearFrames=0
    @Published var farFrames=0
    @Published var requestedDistance=60.0
    @Published var contactStable=true
}
private final class V15IndexedRoadRenderer:NSObject,MTKViewDelegate{
    private struct Fixture:Decodable{let x,z:Int32;let triangles:Int;let farTriangles:Int?}
    private struct LODReceipt:Decodable{
        let schema,status,nearParentSHA256,nearIndexSHA256,farParentSHA256,farIndexSHA256:String
        let cells:[LODCell]
    }
    private struct LODCell:Decodable{
        let x,z:Int32
        let status:String
        let nearTriangles,farTriangles:Int?
        let nearRevision,farRevision:String?
    }
    private let lodEnabled:Bool
    private var farGPU:V15IndexedRoadGPU?
    private var policy=V15RoadLODPolicy()!
    private var probe:(Double,Double,Double)?
    private var contactID:V8CellID?
    private var originalContactCount:UInt32=0
    private static func digest(_ url:URL)throws->String{
        SHA256.hash(data:try Data(contentsOf:url)).map{String(format:"%02x",$0)}.joined()
    }
    private let model:V15IndexedRoadModel
    private var gpu:V15IndexedRoadGPU?
    private var world:OpaquePointer?
    private var queue:MTLCommandQueue?
    private var depth:MTLDepthStencilState?
    private var height:Float=0
    private var submitted=false
    private let budget=128*1024*1024
    init(model:V15IndexedRoadModel,lodEnabled:Bool){self.model=model;self.lodEnabled=lodEnabled}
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
            let bundle=Bundle.main.bundleURL
            let lodRoot=bundle.appendingPathComponent("NativeWorld/V15RoadLODFixture",isDirectory:true)
            let root=lodEnabled ? lodRoot.appendingPathComponent("Near",isDirectory:true):bundle.appendingPathComponent("NativeWorld/V15IndexedRoadFixture",isDirectory:true)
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
                    height=Float(y);probe=(x,z,y);valid=true;break
                }
            }
            guard valid else{throw Invalid.contact}
            let g=try V15IndexedRoadGPU(cell:cell,device:device,color:view.colorPixelFormat,depth:view.depthStencilPixelFormat,limit:budget-native)
            contactID=id;originalContactCount=receipt.groundCount
            if lodEnabled{
                let farRoot=lodRoot.appendingPathComponent("Far",isDirectory:true)
                let r=try JSONDecoder().decode(LODReceipt.self,from:Data(contentsOf:lodRoot.appendingPathComponent("lod.json")))
                guard r.schema=="nyc-v15-road-lod.v1",r.status=="diagnostic-only",
                      try Self.digest(root.appendingPathComponent("curve-roads.json"))==r.nearParentSHA256,
                      try Self.digest(root.appendingPathComponent("indexed.json"))==r.nearIndexSHA256,
                      try Self.digest(farRoot.appendingPathComponent("curve-roads.json"))==r.farParentSHA256,
                      try Self.digest(farRoot.appendingPathComponent("indexed.json"))==r.farIndexSHA256,
                      let row=r.cells.first(where:{$0.x==id.x && $0.z==id.z}),row.status=="paired",
                      row.nearTriangles==cell.triangles,cell.revision=="v15-indexed:"+(row.nearRevision ?? ""),
                      let expected=fixture.farTriangles,expected==row.farTriangles,expected<cell.triangles else{throw Invalid.fixture}
                let farPack=try V15IndexedRoadPack(directory:farRoot,parentManifest:farRoot.appendingPathComponent("curve-roads.json"))
                guard let far=try farPack.load(id),far.triangles==expected,far.revision=="v15-indexed:"+(row.farRevision ?? ""),
                      far.charge+cell.charge<budget else{throw Invalid.budget}
                // Far geometry is render-only. Never call native install
                // with far.contact; the original near receipt remains live.
                farGPU=try V15IndexedRoadGPU(cell:far,device:device,color:view.colorPixelFormat,depth:view.depthStencilPixelFormat,
                                             limit:budget-native-g.allocatedBytes)
            }
            gpu=g
            model.nativeBytes=native;model.gpuBytes=g.allocatedBytes+(farGPU?.allocatedBytes ?? 0);model.triangles=g.triangles
            model.groundOK=true;model.status="Native ready · waiting for GPU"
        }catch{
            gpu=nil;farGPU=nil;contactID=nil;probe=nil
            if let w=world{nyc_world_destroy(w);world=nil}
            model.groundOK=false;model.contactStable=false
            model.status="Fixture error: "+String(describing:error)
        }
    }
    func mtkView(_ view:MTKView,drawableSizeWillChange size:CGSize){}
    private func camera(_ aspect:Float,distance:Double)->simd_float4x4{
        let target=SIMD3<Float>(32,height,32)
        let eye=target+(lodEnabled ? SIMD3<Float>(0,Float(distance)*0.65+20,Float(distance)+32):SIMD3<Float>(54,78,68))
        let z=simd_normalize(eye-target),x=simd_normalize(simd_cross(SIMD3<Float>(0,1,0),z)),y=simd_cross(z,x)
        let v=simd_float4x4(columns:(SIMD4(x.x,y.x,z.x,0),SIMD4(x.y,y.y,z.y,0),SIMD4(x.z,y.z,z.z,0),SIMD4(-simd_dot(x,eye),-simd_dot(y,eye),-simd_dot(z,eye),1)))
        let sy:Float=1/tan(Float.pi/7),sx=sy/max(0.1,aspect),n:Float=0.1,f:Float=800
        let p=simd_float4x4(columns:(SIMD4(sx,0,0,0),SIMD4(0,sy,0,0),SIMD4(0,0,f/(n-f),-1),SIMD4(0,0,n*f/(n-f),0)))
        return p*v
    }
    func draw(in view:MTKView){
        guard !submitted,let gpu,let queue,let depth,let drawable=view.currentDrawable,
              let pass=view.currentRenderPassDescriptor,let command=queue.makeCommandBuffer(),
              let e=command.makeRenderCommandEncoder(descriptor:pass) else{return}
        submitted=true
        e.setDepthStencilState(depth)
        let distance=model.requestedDistance
        let level=policy.update(distance:distance,farReady:farGPU != nil,physicsCritical:false)
        let selected=level == .far ? (farGPU ?? gpu):gpu
        selected.draw(encoder:e,matrix:camera(Float(view.drawableSize.width/max(1,view.drawableSize.height)),distance:distance))
        let triangleCount=selected.triangles
        e.endEncoding();command.present(drawable)
        command.addCompletedHandler{[weak self] b in
            let success=b.status == .completed
            DispatchQueue.main.async{
                guard let self else{return}
                self.submitted=false
                if success{
                    self.model.frames+=1;self.model.lod=level.rawValue;self.model.triangles=triangleCount
                    if level == .near{self.model.nearFrames+=1}else{self.model.farFrames+=1}
                    if let w=self.world,let id=self.contactID,let p=self.probe{
                        let m=nyc_world_physics_memory(w,id.x,id.z)
                        var y=0.0
                        self.model.contactStable=self.model.contactStable && m.present != 0 && m.groundCount==self.originalContactCount &&
                            nyc_world_actor_ground(w,p.0,p.1,&y)==2 && y==p.2
                    }else{self.model.contactStable=false}
                    self.model.status=self.model.contactStable ? "Indexed GPU ready":"Native contact changed"
                }
                else{self.model.status="GPU error"}
            }
        }
        command.commit()
    }
}
private struct V15IndexedRoadView:UIViewRepresentable{
    @ObservedObject var model:V15IndexedRoadModel
    let lodEnabled:Bool
    func makeCoordinator()->V15IndexedRoadRenderer{V15IndexedRoadRenderer(model:model,lodEnabled:lodEnabled)}
    func makeUIView(context:Context)->MTKView{
        let v=MTKView();context.coordinator.configure(v);v.delegate=context.coordinator;return v
    }
    func updateUIView(_ view:MTKView,context:Context){}
    static func dismantleUIView(_ view:MTKView,coordinator:V15IndexedRoadRenderer){view.isPaused=true;view.delegate=nil}
}
struct V15IndexedRoadScreen:View{
    var lodEnabled=false
    @StateObject private var model=V15IndexedRoadModel()
    var body:some View{
        ZStack(alignment:.topLeading){
            V15IndexedRoadView(model:model,lodEnabled:lodEnabled).ignoresSafeArea()
            VStack(alignment:.leading,spacing:6){
                Text("V15 · Indexed Road Fixture").font(.headline)
                Text(model.status).accessibilityIdentifier("v15-index-status")
                Text("Triangles \(model.triangles)").accessibilityIdentifier("v15-index-triangles").accessibilityValue(String(model.triangles))
                Text("GPU frames \(model.frames)").accessibilityIdentifier("v15-index-frames").accessibilityValue(String(model.frames))
                Text("Native contact \(model.groundOK ? "ready":"waiting")").accessibilityIdentifier("v15-index-contact")
                Text(String(format:"GPU %.2f MiB · Native %.2f MiB",Double(model.gpuBytes)/1048576,Double(model.nativeBytes)/1048576))
                if lodEnabled{
                    Text("LOD "+model.lod).accessibilityIdentifier("v15-index-lod")
                    Text("Near frames "+String(model.nearFrames)).accessibilityIdentifier("v15-near-frames").accessibilityValue(String(model.nearFrames))
                    Text("Far frames "+String(model.farFrames)).accessibilityIdentifier("v15-far-frames").accessibilityValue(String(model.farFrames))
                    Text(model.contactStable ? "Contact unchanged":"Contact changed").accessibilityIdentifier("v15-lod-contact")
                    HStack{
                        Button("Near"){model.requestedDistance=60}.accessibilityIdentifier("v15-lod-near")
                        Button("Middle"){model.requestedDistance=105}.accessibilityIdentifier("v15-lod-middle")
                        Button("Far"){model.requestedDistance=180}.accessibilityIdentifier("v15-lod-far")
                    }.buttonStyle(.bordered)
                }
                Text("Single-cell diagnostic · not playable city")
            }.font(.caption.monospacedDigit()).padding(14).background(.ultraThinMaterial,in:RoundedRectangle(cornerRadius:14)).padding()
        }
    }
}
