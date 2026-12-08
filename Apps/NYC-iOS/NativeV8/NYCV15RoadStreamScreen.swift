import Foundation
import CryptoKit
import MetalKit
import SwiftUI
import simd

/// Real multi-cell diagnostic. One owner, one GPU command in flight, one
/// synchronous resource transfer per draw. No player or production state.
private final class V15RoadStreamModel:ObservableObject{
    @Published var target=0
    @Published var status="Opening road stream"
    @Published var generation=0
    @Published var renderedGeneration = -1
    @Published var contacts=0
    @Published var near=0
    @Published var far=0
    @Published var triangles=0
    @Published var bytes=0
    @Published var peak=0
    @Published var loads=0
    @Published var releases=0
    @Published var probes=0
}
private final class V15RoadStreamRenderer:NSObject,MTKViewDelegate{
    private struct Center:Decodable{let x,z:Int32;let peakEstimate:Int}
    private struct Row:Decodable{let x,z:Int32;let kind,finalLimit,staging,triangles:Int}
    private struct Contact:Decodable{let x,z:Int32;let file,sha256:String;let bytes,triangles:Int}
    private struct Fixture:Decodable{
        let schema,status,sourceCatalogSHA256:String
        let centers:[Center]
        let rows:[Row]
        let contacts:[Contact]
        let selectedCells,overlapCells:Int
    }
    private struct Catalog:Decodable{let schema,status,sourceNearSHA256,sourceFarSHA256:String;let rows:[Row]}
    private enum Resource{
        case gpu(V15IndexedRoadGPU)
        case native(V8CellID,Int,Double,Double,Double)
    }
    private enum Invalid:Error{case fixture,device,geometry,contact,budget,ownership}
    private let model:V15RoadStreamModel
    private var root:URL?
    private var nearPack:V15IndexedRoadPack?
    private var farPack:V15IndexedRoadPack?
    private var planner:V15RoadStreamPlanner?
    private var ledger:V15RoadStreamLedger?
    private var resources=[UInt64:Resource]()
    private var contacts=[V8CellID:Contact]()
    private var counts=[V15RoadResourceKey:Int]()
    private var centers=[Center]()
    private var world:OpaquePointer?
    private var queue:MTLCommandQueue?
    private var depth:MTLDepthStencilState?
    private var inFlight=false
    private var failed=false
    private var selected = -1
    private var frame:UInt64=0
    private var height:Float=0
    init(model:V15RoadStreamModel){self.model=model}
    deinit{if let world{nyc_world_destroy(world)}}
    private static func hash(_ d:Data)->String{
        SHA256.hash(data:d).map{String(format:"%02x",$0)}.joined()
    }
    private static func read(_ u:URL,limit:Int)throws->Data{
        guard let n=try u.resourceValues(forKeys:[.fileSizeKey]).fileSize,n>0,n<=limit else{throw Invalid.fixture}
        let d=try Data(contentsOf:u)
        guard d.count==n else{throw Invalid.fixture}
        return d
    }
    private func key(_ r:Row)throws->V15RoadResourceKey{
        guard let kind=V15RoadResourceKind(rawValue:r.kind),r.triangles>0 else{throw Invalid.fixture}
        return .init(cell:.init(x:r.x,z:r.z),kind:kind)
    }
    func configure(_ view:MTKView){
        do{
            guard let device=MTLCreateSystemDefaultDevice(),let q=device.makeCommandQueue() else{throw Invalid.device}
            view.device=device;view.colorPixelFormat = .bgra8Unorm;view.depthStencilPixelFormat = .depth32Float
            view.clearColor=MTLClearColor(red:0.55,green:0.66,blue:0.73,alpha:1)
            view.preferredFramesPerSecond=30
            let d=MTLDepthStencilDescriptor();d.depthCompareFunction = .less;d.isDepthWriteEnabled=true
            guard let depth=device.makeDepthStencilState(descriptor:d) else{throw Invalid.device}
            self.depth=depth;queue=q
            let r=Bundle.main.bundleURL.appendingPathComponent("NativeWorld/V15RoadStreamFixture",isDirectory:true)
            root=r
            let j=JSONDecoder()
            let fixture=try j.decode(Fixture.self,from:Self.read(r.appendingPathComponent("fixture.json"),limit:2*1024*1024))
            let raw=try Self.read(r.appendingPathComponent("catalog.json"),limit:2*1024*1024)
            guard fixture.schema=="nyc-v15-road-stream-fixture.v1",fixture.status=="diagnostic-only",
                  fixture.centers.count==2,Self.hash(raw)==fixture.sourceCatalogSHA256 else{throw Invalid.fixture}
            let catalogue=try j.decode(Catalog.self,from:raw)
            guard catalogue.schema=="nyc-v15-road-stream-catalog.v1",catalogue.status=="diagnostic-only" else{throw Invalid.fixture}
            let near=r.appendingPathComponent("Near",isDirectory:true),far=r.appendingPathComponent("Far",isDirectory:true)
            guard try Self.hash(Self.read(near.appendingPathComponent("indexed.json"),limit:8*1024*1024))==catalogue.sourceNearSHA256,
                  try Self.hash(Self.read(far.appendingPathComponent("indexed.json"),limit:8*1024*1024))==catalogue.sourceFarSHA256 else{throw Invalid.fixture}
            nearPack=try V15IndexedRoadPack(directory:near,parentManifest:near.appendingPathComponent("curve-roads.json"))
            farPack=try V15IndexedRoadPack(directory:far,parentManifest:far.appendingPathComponent("curve-roads.json"))
            var source=[V15RoadResourceKey:Row]()
            for row in catalogue.rows{
                let k=try key(row)
                guard source[k]==nil else{throw Invalid.fixture}
                source[k]=row
            }
            var specs=[V15RoadResourceKey:V15RoadResourceSpec]()
            for row in fixture.rows{
                let k=try key(row)
                guard specs[k]==nil,let s=source[k],s.finalLimit==row.finalLimit,s.staging==row.staging,s.triangles==row.triangles else{throw Invalid.fixture}
                specs[k] = .init(finalLimit:row.finalLimit,staging:row.staging);counts[k]=row.triangles
            }
            for row in fixture.contacts{
                let id=V8CellID(x:row.x,z:row.z),k=V15RoadResourceKey(cell:id,kind:.contact)
                guard contacts[id]==nil,counts[k]==row.triangles,(1...131072).contains(row.triangles),
                      row.bytes==row.triangles*36,row.file=="\(row.x)_\(row.z).tri" else{throw Invalid.fixture}
                contacts[id]=row
            }
            guard contacts.count==fixture.selectedCells,
                  specs.keys.filter({$0.kind == .contact}).count==contacts.count,
                  let l=V15RoadStreamLedger(catalog:specs),let w=nyc_world_create() else{throw Invalid.fixture}
            centers=fixture.centers;ledger=l;planner=V15RoadStreamPlanner(catalog:specs);world=w
            model.status="Loading first halo"
        }catch{stop(error)}
    }
    private func stop(_ error:Error){
        failed=true;model.status="Stream error: "+String(describing:error)
    }
    private func nativeBytes(_ w:OpaquePointer,_ id:V8CellID)->Int{
        let r=nyc_world_physics_memory(w,id.x,id.z)
        return Int(r.groundBytes+r.binBytes+r.obstacleBytes+r.airBytes+r.cellBytes)
    }
    private func load(_ ticket:V15RoadStreamLedger.Load,device:MTLDevice,view:MTKView)throws->(Resource,Int){
        let k=ticket.key,id=k.cell
        guard let root,let w=world,let count=counts[k] else{throw Invalid.fixture}
        if k.kind == .contact{
            guard let row=contacts[id],row.triangles==count,MemoryLayout<NYCGroundTriangle>.stride==36,
                  nyc_world_physics_memory(w,id.x,id.z).present==0 else{throw Invalid.contact}
            let raw=try Self.read(root.appendingPathComponent("Contact/"+row.file),limit:131072*36)
            guard raw.count==row.bytes,Self.hash(raw)==row.sha256,raw.count*2<=ticket.staging else{throw Invalid.contact}
            let p=UnsafeMutablePointer<NYCGroundTriangle>.allocate(capacity:count)
            defer{p.deallocate()}
            raw.withUnsafeBytes{b in UnsafeMutableRawPointer(p).copyMemory(from:b.baseAddress!,byteCount:b.count)}
            guard nyc_world_set_surveyed_physics_cell(w,id.x,id.z,nil,0,p,UInt32(count)) != 0 else{throw Invalid.contact}
            var keep=false
            defer{if !keep{nyc_world_remove_physics_cell(w,id.x,id.z)}}
            let bytes=nativeBytes(w,id)
            guard bytes>0,bytes<=ticket.finalLimit else{throw Invalid.budget}
            for i in stride(from:0,to:count,by:max(1,count/128)){
                let t=p[i],x=(Double(t.ax)+Double(t.bx)+Double(t.cx))/3,z=(Double(t.az)+Double(t.bz)+Double(t.cz))/3
                if x<=Double(id.x)*64+0.01 || x>=Double(id.x+1)*64-0.01 || z<=Double(id.z)*64+0.01 || z>=Double(id.z+1)*64-0.01{continue}
                var y=0.0
                if nyc_world_actor_ground(w,x,z,&y)==2{
                    keep=true;return (.native(id,count,x,z,y),bytes)
                }
            }
            throw Invalid.contact
        }
        let pack=k.kind == .near ? nearPack:farPack
        guard let cell=try pack?.loadRenderOnly(id),cell.triangles==count,cell.contact.isEmpty else{throw Invalid.geometry}
        // This allowance is modeled, not a measured allocator peak.
        let pageScratch=cell.pages.map{$0.triangles*36}.max() ?? 0
        guard cell.renderBytes+pageScratch<=ticket.staging else{throw Invalid.budget}
        let gpu=try V15IndexedRoadGPU(cell:cell,device:device,color:view.colorPixelFormat,depth:view.depthStencilPixelFormat,limit:ticket.finalLimit)
        return (.gpu(gpu),gpu.allocatedBytes)
    }
    private func release(_ a:V15RoadStreamLedger.Allocation)throws{
        guard let resource=resources.removeValue(forKey:a.token) else{throw Invalid.ownership}
        if case .native(let id,_,_,_,_)=resource{
            guard let world else{throw Invalid.ownership}
            nyc_world_remove_physics_cell(world,id.x,id.z)
            guard nyc_world_physics_memory(world,id.x,id.z).present==0 else{throw Invalid.ownership}
        }
        // Returning drops the local reference before ledger acknowledgment.
    }
    private func drain(_ l:inout V15RoadStreamLedger)throws{
        for a in l.releasable{
            try release(a)
            guard l.acknowledgeRelease(a.token) else{throw Invalid.ownership}
            model.releases+=1
        }
    }
    private func validateContacts(_ l:V15RoadStreamLedger)throws{
        guard let w=world else{throw Invalid.contact}
        for a in l.active.values where a.key.kind == .contact{
            guard case .native(let id,let count,let x,let z,let expected)?=resources[a.token] else{throw Invalid.ownership}
            let r=nyc_world_physics_memory(w,id.x,id.z)
            var y=0.0
            guard r.present != 0,r.groundCount==UInt32(count),nyc_world_actor_ground(w,x,z,&y)==2,y==expected else{throw Invalid.contact}
            model.probes+=1
            if centers.indices.contains(selected),id.x==centers[selected].x,id.z==centers[selected].z{height=Float(y)}
        }
    }
    func mtkView(_ view:MTKView,drawableSizeWillChange size:CGSize){}
    private func camera(_ aspect:Float)->simd_float4x4{
        let c=centers[selected]
        let target=SIMD3<Float>(Float(c.x)*64+32,height,Float(c.z)*64+32),eye=target+SIMD3<Float>(80,180,180)
        let z=simd_normalize(eye-target),x=simd_normalize(simd_cross(SIMD3<Float>(0,1,0),z)),y=simd_cross(z,x)
        let v=simd_float4x4(columns:(SIMD4(x.x,y.x,z.x,0),SIMD4(x.y,y.y,z.y,0),SIMD4(x.z,y.z,z.z,0),SIMD4(-simd_dot(x,eye),-simd_dot(y,eye),-simd_dot(z,eye),1)))
        let sy:Float=1/tan(Float.pi/7),sx=sy/max(0.1,aspect),n:Float=0.1,f:Float=1000
        return simd_float4x4(columns:(SIMD4(sx,0,0,0),SIMD4(0,sy,0,0),SIMD4(0,0,f/(n-f),-1),SIMD4(0,0,n*f/(n-f),0)))*v
    }
    func draw(in view:MTKView){
        guard !failed,!inFlight,var l=ledger,var p=planner,let device=view.device,let queue,let depth else{return}
        do{
            if selected != model.target{
                guard centers.indices.contains(model.target) else{throw Invalid.fixture}
                selected=model.target;model.generation+=1;model.renderedGeneration = -1;model.status="Loading halo"
                let c=centers[selected]
                l.reconcile(p.demand(x:Double(c.x)*64+32,z:Double(c.z)*64+32))
                planner=p
            }
            try drain(&l)
            if let ticket=l.begin(){
                model.peak=max(model.peak,l.charged)
                do{
                    let (resource,bytes)=try load(ticket,device:device,view:view)
                    resources[ticket.token]=resource
                    guard l.complete(ticket,actualBytes:bytes) else{throw Invalid.ownership}
                    model.loads+=1
                }catch{
                    _=l.fail(ticket)
                    throw error
                }
            }
            try drain(&l)
            try validateContacts(l)
            model.bytes=l.charged;model.peak=max(model.peak,l.charged)
            model.contacts=l.active.keys.filter{$0.kind == .contact}.count
            let draw=l.drawables
            model.near=draw.filter{$0.key.kind == .near}.count;model.far=draw.filter{$0.key.kind == .far}.count
            ledger=l
            guard let drawable=view.currentDrawable,let pass=view.currentRenderPassDescriptor,let command=queue.makeCommandBuffer(),let e=command.makeRenderCommandEncoder(descriptor:pass) else{return}
            let m=camera(Float(view.drawableSize.width/max(1,view.drawableSize.height)))
            var tris=0
            e.setDepthStencilState(depth)
            for a in draw{
                guard case .gpu(let gpu)?=resources[a.token] else{e.endEncoding();throw Invalid.ownership}
                var transform=matrix_identity_float4x4
                transform.columns.3=SIMD4(Float(a.key.cell.x)*64,0,Float(a.key.cell.z)*64,1)
                gpu.draw(encoder:e,matrix:m*transform);tris+=gpu.triangles
            }
            e.endEncoding()
            frame+=1
            guard l.submit(frame:frame,tokens:Set(draw.map(\.token))) else{throw Invalid.ownership}
            ledger=l;inFlight=true
            let completed=frame,generation=model.generation,ready=l.ready,triangles=tris
            command.present(drawable)
            command.addCompletedHandler{[weak self] b in
                let success=b.status == .completed
                DispatchQueue.main.async{
                    guard let self,var l=self.ledger else{return}
                    self.inFlight=false
                    guard l.finish(frame:completed) else{self.stop(Invalid.ownership);return}
                    self.ledger=l
                    if !success{self.stop(Invalid.device);return}
                    self.model.triangles=triangles
                    if ready && generation==self.model.generation{
                        self.model.renderedGeneration=generation;self.model.status="Complete halo rendered"
                    }
                }
            }
            command.commit()
        }catch{ledger=l;stop(error)}
    }
}
private struct V15RoadStreamView:UIViewRepresentable{
    @ObservedObject var model:V15RoadStreamModel
    func makeCoordinator()->V15RoadStreamRenderer{V15RoadStreamRenderer(model:model)}
    func makeUIView(context:Context)->MTKView{
        let v=MTKView();context.coordinator.configure(v);v.delegate=context.coordinator;return v
    }
    func updateUIView(_ view:MTKView,context:Context){}
    static func dismantleUIView(_ view:MTKView,coordinator:V15RoadStreamRenderer){view.isPaused=true;view.delegate=nil}
}
struct V15RoadStreamScreen:View{
    @StateObject private var model=V15RoadStreamModel()
    private func metric(_ name:String,_ id:String,_ n:Int)->some View{
        Text(name+" "+String(n)).accessibilityIdentifier(id).accessibilityValue(String(n))
    }
    var body:some View{
        ZStack(alignment:.topLeading){
            V15RoadStreamView(model:model).ignoresSafeArea()
            VStack(alignment:.leading,spacing:5){
                Text("V15 · Multi-cell road diagnostic").font(.headline)
                Text(model.status).accessibilityIdentifier("v15-stream-status")
                metric("Rendered generation","v15-stream-generation",model.renderedGeneration)
                metric("Native cells","v15-stream-contacts",model.contacts)
                metric("Near cells","v15-stream-near",model.near)
                metric("Far cells","v15-stream-far",model.far)
                metric("Triangles","v15-stream-triangles",model.triangles)
                metric("Loads","v15-stream-loads",model.loads)
                metric("Releases","v15-stream-releases",model.releases)
                metric("Height probes","v15-stream-probes",model.probes)
                metric("Peak modeled bytes","v15-stream-peak",model.peak)
                HStack{
                    Button("Region A"){model.target=0}.accessibilityIdentifier("v15-stream-a")
                    Button("Region B"){model.target=1}.accessibilityIdentifier("v15-stream-b")
                }.buttonStyle(.bordered)
                Text("Road-only · no player movement")
            }.font(.caption.monospacedDigit()).padding(12).background(.ultraThinMaterial,in:RoundedRectangle(cornerRadius:14)).padding()
        }
    }
}
