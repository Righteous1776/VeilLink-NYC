import Foundation
import MetalKit
import simd

/// Real 3D diagnostic renderer using source road meshes and native walking.
/// No existing city, traffic, save, networking, weapons or other game state.
final class V15GroundPilotRenderer:NSObject,MTKViewDelegate {
    struct Report {
        let status:String
        let ready:Bool
        let cells:Int
        let triangles:Int
        let groundY:Double
        let distance:Double
        let chargedBytes:Int
        var gpuFrames:Int=0
        var buildingTriangles:Int=0
        var padTriangles:Int=0
        var urbanGPUFrames:Int=0
        var streetTriangles:Int=0
        var streetInstances:Int=0
        var streetSolids:Int=0
        var streetGPUFrames:Int=0
        var paintTriangles:Int=0
        var paintGPUFrames:Int=0
        var roofTriangles:Int=0
        var roofGPUFrames:Int=0
        var roofAirBoxes:Int=0
        var trees:Int=0
        var treeTriangles:Int=0
        var treeGPUFrames:Int=0
    }
    private struct Uniform{
        var matrix:simd_float4x4
        var origin:SIMD4<Float>
    }
    private struct GPUCell{
        let road:MTLBuffer
        let terrain,index,street,paint,roof:MTLBuffer?
        let roadCount,indexCount:Int
        let triangles,buildingTriangles,padTriangles:Int
        let streetTriangles,streetInstances,streetSolids,paintTriangles,roofTriangles,roofAirBoxes:Int
        let trees:V15TreeGPU.Draw?
    }
    private let worker:V15PilotRuntimeWorker
    private let urban:Bool
    private let street:Bool
    private let input=NSLock()
    private let owner=NSLock()
    private let inFlight=DispatchSemaphore(value:2)
    private let gpuReceiptLock=NSLock()
    private var completedGPUFrames=0
    private var completedUrbanFrames=0
    private var completedStreetFrames=0
    private var completedPaintFrames=0
    private var completedRoofFrames=0
    private var completedTreeFrames=0
    private var lastTreeTriangles=0
    private var treeGPU:V15TreeGPU?
    private var sharedTreeBytes=0
    private var submittedGeneration:UInt64=1
    private var completedGeneration:UInt64=0
    private var movement=SIMD2<Double>.zero
    private var yaw:Double=0
    private var active=true
    private var region:V15PilotRegion?
    private var ledger=V15PilotResidency()
    private var gpu=[V8CellID:GPUCell]()
    private var world:OpaquePointer?
    private var device:MTLDevice?
    private var queue:MTLCommandQueue?
    private var pipeline:MTLRenderPipelineState?
    private var depth:MTLDepthStencilState?
    private var failure:String?
    private var spawned=false
    private var last=0.0
    private var lastReport=0.0
    private let report:(Report)->Void
    init(root:URL,urban:Bool=false,street:Bool=false,paint:Bool=false,roof:Bool=false,trees:Bool=false,report:@escaping(Report)->Void){
        self.report=report;self.urban=urban || street;self.street=street
        worker=V15PilotRuntimeWorker(root:root,urban:urban || street,street:street,paint:paint,roof:roof,trees:trees)
        super.init()
        world=nyc_world_create()
        if world==nil{failure="Native world allocation failed"}
    }
    deinit{
        worker.close()
        if let world{nyc_world_destroy(world)}
    }
    func setInput(x:Double,z:Double,yaw:Double,active:Bool){
        input.lock();defer{input.unlock()}
        movement=x.isFinite && z.isFinite ? SIMD2(x,z):.zero;self.yaw=yaw.isFinite ? yaw:0;self.active=active
    }
    func configure(_ view:MTKView){
        guard let d=MTLCreateSystemDefaultDevice(),let q=d.makeCommandQueue(),let library=d.makeDefaultLibrary(),
              let vertex=library.makeFunction(name:"nycV15GroundPilotVertex"),
              let fragment=library.makeFunction(name:"nycV15GroundPilotFragment") else{failure="Metal pilot pipeline unavailable";return}
        view.device=d;view.colorPixelFormat = .bgra8Unorm
        view.depthStencilPixelFormat = .depth32Float
        view.clearColor=MTLClearColor(red:0.55,green:0.66,blue:0.73,alpha:1)
        view.preferredFramesPerSecond=30
        view.framebufferOnly=true
        let desc=MTLRenderPipelineDescriptor()
        desc.vertexFunction=vertex;desc.fragmentFunction=fragment
        desc.colorAttachments[0].pixelFormat=view.colorPixelFormat
        desc.depthAttachmentPixelFormat=view.depthStencilPixelFormat
        let dd=MTLDepthStencilDescriptor()
        dd.depthCompareFunction = .less;dd.isDepthWriteEnabled=true
        do{
            pipeline=try d.makeRenderPipelineState(descriptor:desc)
            depth=d.makeDepthStencilState(descriptor:dd)
            guard depth != nil else{failure="Metal depth allocation failed";return}
            device=d;queue=q
        }catch{failure=String(describing:error)}
    }
    func mtkView(_ view:MTKView,drawableSizeWillChange size:CGSize){}
    private func upload<T>(_ rows:[T],device:MTLDevice)->MTLBuffer?{
        guard !rows.isEmpty else{return nil}
        return rows.withUnsafeBufferPointer{ptr in
            guard let base=ptr.baseAddress else{return nil}
            return device.makeBuffer(bytes:base,length:rows.count*MemoryLayout<T>.stride,options:.storageModeShared)
        }
    }
    private func spawn(_ cell:V15PilotRuntimeCell,world:OpaquePointer)->Bool{
        if let start=cell.spawn{
            guard nyc_world_restore_observer(world,start.x,start.y) != 0 else{return false}
            nyc_world_reset_walk(world,0);spawned=true;return true
        }
        let v=cell.contact
        var best:SIMD3<Float>?,score=Float.infinity
        for i in stride(from:0,to:v.count,by:3){
            let p=(v[i]+v[i+1]+v[i+2])/3
            let localX=p.x-Float(cell.id.x)*64,localZ=p.z-Float(cell.id.z)*64
            if localX<2||localX>62||localZ<2||localZ>62{continue}
            let d=(localX-32)*(localX-32)+(localZ-32)*(localZ-32)
            if d<score{score=d;best=p}
        }
        guard let best,nyc_world_restore_observer(world,Double(best.x),Double(best.z)) != 0 else{return false}
        nyc_world_reset_walk(world,0)
        spawned=true
        return true
    }
    private func install(_ cell:V15PilotRuntimeCell,device:MTLDevice,world:OpaquePointer)->Bool{
        // Background survey is a visual reference only. Native collision
        // receives the exact prepared source contact triangles, not DEM ocean
        // or arbitrary land coverage.
        guard let road=upload(cell.visual,device:device) else{return false}
        var terrain:MTLBuffer?,index:MTLBuffer?,indexCount=0
        if let b=cell.background{
            guard let t=upload(b.renderVertices(rgb:0x667563),device:device),
                  let i=upload(b.indices,device:device) else{return false}
            terrain=t;index=i;indexCount=b.indices.count
        }
        var streetBuffer:MTLBuffer?
        if let layer=cell.street,!layer.visual.isEmpty{
            guard let b=upload(layer.visual,device:device) else{return false}
            streetBuffer=b
        }
        var paintBuffer:MTLBuffer?
        if let layer=cell.paint,!layer.visual.isEmpty{
            guard let b=upload(layer.visual,device:device) else{return false}
            paintBuffer=b
        }
        var roofBuffer:MTLBuffer?
        if let layer=cell.roof,!layer.visual.isEmpty{
            guard let b=upload(layer.visual,device:device) else{return false}
            roofBuffer=b
        }
        var treeDraw:V15TreeGPU.Draw?
        if let trees=cell.trees{
            guard let gpu=treeGPU,let draw=gpu.prepare(trees,device:device) else{return false}
            treeDraw=draw
        }
        let v=cell.contact
        var tris=[NYCGroundTriangle]();tris.reserveCapacity(v.count/3)
        for i in stride(from:0,to:v.count,by:3){
            let a=v[i],b=v[i+1],c=v[i+2]
            tris.append(NYCGroundTriangle(ax:a.x,ay:a.y,az:a.z,bx:b.x,by:b.y,bz:b.z,cx:c.x,cy:c.y,cz:c.z))
        }
        let boxes=cell.boxes.map{b in
            NYCObstacle(x:b.x,z:b.z,halfX:b.halfX,halfZ:b.halfZ,yaw:b.yaw)
        }
        let air=cell.air.map{a in
            NYCAirObstacle(x:a.box.x,z:a.box.z,halfX:a.box.halfX,halfZ:a.box.halfZ,yaw:a.box.yaw,minY:a.minY,maxY:a.maxY)
        }
        guard !tris.isEmpty,V8PhysicsBridge.installComplete(world:world,id:cell.id,boxes:boxes,triangles:tris,air:air,surveyed:true) else{return false}
        guard ledger.complete(cell.id,bytes:cell.chargedBytes) else{
            nyc_world_remove_physics_cell(world,cell.id.x,cell.id.z)
            return false
        }
        submittedGeneration &+= 1
        gpu[cell.id]=GPUCell(road:road,terrain:terrain,index:index,street:streetBuffer,paint:paintBuffer,roof:roofBuffer,roadCount:cell.visual.count,indexCount:indexCount,triangles:cell.visual.count/3+cell.streetTriangles+cell.paintTriangles+cell.roofTriangles,buildingTriangles:cell.buildingTriangles,padTriangles:cell.padTriangles,streetTriangles:cell.streetTriangles,streetInstances:cell.streetInstances,streetSolids:cell.streetSolids,paintTriangles:cell.paintTriangles,roofTriangles:cell.roofTriangles,roofAirBoxes:cell.roof?.air.count ?? 0,trees:treeDraw)
        return true
    }
    private func perspective(aspect:Float)->simd_float4x4{
        let y=1/tan(Float.pi/6),x=y/max(0.1,aspect),n:Float=0.1,f:Float=350
        return simd_float4x4(columns:(SIMD4(x,0,0,0),SIMD4(0,y,0,0),SIMD4(0,0,f/(n-f),-1),SIMD4(0,0,n*f/(n-f),0)))
    }
    private func camera(yaw:Float,aspect:Float)->simd_float4x4{
        let forward=SIMD3<Float>(sin(yaw),0,-cos(yaw))
        let eye=SIMD3<Float>(0,3.5,0)-forward*4
        let target=SIMD3<Float>(0,0.7,0)+forward*10
        let z=simd_normalize(eye-target)
        let x=simd_normalize(simd_cross(SIMD3<Float>(0,1,0),z))
        let y=simd_cross(z,x)
        let v=simd_float4x4(columns:(SIMD4(x.x,y.x,z.x,0),SIMD4(x.y,y.y,z.y,0),SIMD4(x.z,y.z,z.z,0),SIMD4(-simd_dot(x,eye),-simd_dot(y,eye),-simd_dot(z,eye),1)))
        return perspective(aspect:aspect)*v
    }
    private func notify(now:Double,ready:Bool,status:String){
        guard now-lastReport>=0.25 else{return}
        lastReport=now
        let walk=world.map{nyc_world_walk_stats($0)} ?? NYCWalkStats()
        gpuReceiptLock.lock();let frames=completedGPUFrames,urbanFrames=completedUrbanFrames,streetFrames=completedStreetFrames,paintFrames=completedPaintFrames,roofFrames=completedRoofFrames,treeFrames=completedTreeFrames,generation=completedGeneration;gpuReceiptLock.unlock()
        let streetTriangles=gpu.values.reduce(0){$0+$1.streetTriangles}
        // A valid cell may have no selected furniture or building. Require
        // actual current-generation GPU receipts for readiness, not an
        // arbitrary object count that could freeze movement in empty cells.
        let r=Report(status:status,ready:ready && frames>0 && generation==submittedGeneration,
                     cells:gpu.count,triangles:gpu.values.reduce(0){$0+$1.triangles},groundY:walk.groundY,
                     distance:walk.distance,chargedBytes:ledger.charged+sharedTreeBytes,gpuFrames:frames,
                     buildingTriangles:gpu.values.reduce(0){$0+$1.buildingTriangles},
                     padTriangles:gpu.values.reduce(0){$0+$1.padTriangles},urbanGPUFrames:urbanFrames,
                     streetTriangles:streetTriangles,streetInstances:gpu.values.reduce(0){$0+$1.streetInstances},
                     streetSolids:gpu.values.reduce(0){$0+$1.streetSolids},streetGPUFrames:streetFrames,paintTriangles:gpu.values.reduce(0){$0+$1.paintTriangles},paintGPUFrames:paintFrames,roofTriangles:gpu.values.reduce(0){$0+$1.roofTriangles},roofGPUFrames:roofFrames,roofAirBoxes:gpu.values.reduce(0){$0+$1.roofAirBoxes},trees:gpu.values.reduce(0){$0+($1.trees?.sites ?? 0)},treeTriangles:lastTreeTriangles,treeGPUFrames:treeFrames)
        DispatchQueue.main.async{[report] in report(r)}
    }
    func draw(in view:MTKView){
        guard owner.try() else{return}
        defer{owner.unlock()}
        let now=ProcessInfo.processInfo.systemUptime
        input.lock();let move=movement,angle=yaw,enabled=active;input.unlock()
        let dt=last==0 ? 0:min(0.05,max(0,now-last));last=now
        if let failure{notify(now:now,ready:false,status:failure);return}
        guard let world,let device,let queue,let pipeline,let depth else{
            notify(now:now,ready:false,status:"Metal initialization");return
        }
        for reply in worker.drain(){
            switch reply{
            case .vegetation(let shared):
                guard treeGPU==nil,ledger.entries.isEmpty,ledger.pending==nil,
                      let library=device.makeDefaultLibrary(),shared.chargedBytes<ledger.budget-ledger.perJob else{
                    failure="Vegetation shared budget";continue
                }
                do{
                    treeGPU=try V15TreeGPU(device:device,library:library,shared:shared,color:view.colorPixelFormat,depth:view.depthStencilPixelFormat)
                    sharedTreeBytes=shared.chargedBytes
                    ledger=V15PilotResidency(budget:ledger.budget-sharedTreeBytes,perJob:ledger.perJob)
                }catch{failure="Vegetation GPU allocation: "+String(describing:error)}
            case .opened(let r):region=r
            case .failed(let id,let error):
                if let id{ledger.fail(id)}
                failure="Survey asset error: "+error
            case .cell(let id,let cell):
                guard ledger.pending==id else{continue}
                if !spawned{
                    guard id==V8CellID(x:0,z:0),spawn(cell,world:world) else{
                        ledger.fail(id);failure="No valid diagnostic spawn";continue
                    }
                }
                let s=nyc_world_stats(world)
                guard let region,region.demand(x:s.x,z:s.z).contains(id) else{ledger.fail(id);continue}
                if !install(cell,device:device,world:world){
                    ledger.fail(id);failure="Cell allocation or native admission failed"
                }
            }
        }
        if let failure{notify(now:now,ready:false,status:failure);return}
        guard let region else{notify(now:now,ready:false,status:"Verifying bundled terrain");return}
        let before=nyc_world_stats(world)
        let requested=spawned ? region.demand(x:before.x,z:before.z):[V8CellID(x:0,z:0)]
        let demand=Set(requested)
        for id in ledger.retain(demand){
            gpu.removeValue(forKey:id)
            submittedGeneration &+= 1
            nyc_world_remove_physics_cell(world,id.x,id.z)
        }
        if let next=requested.first(where:{gpu[$0]==nil}),ledger.request(next){worker.request(next)}
        let ready=spawned && ledger.ready(demand) && demand.count==9
        gpuReceiptLock.lock();let currentFrame=completedGeneration==submittedGeneration;gpuReceiptLock.unlock()
        if ready,enabled,currentFrame{
            let dx=move.x*cos(angle)-move.y*sin(angle),dz=move.x*sin(angle)+move.y*cos(angle)
            let q=region.movement(x:before.x,z:before.z,dx:dx,dz:dz)
            // Full analog input would run; diagnostic mode uses walk speed.
            nyc_world_walk_step(world,q.x*0.65,q.y*0.65,dt)
        }else if spawned{
            nyc_world_walk_step(world,0,0,dt)
        }
        let s=nyc_world_stats(world),walk=nyc_world_walk_stats(world)
        let status=ready ? (walk.ready != 0 ? "Survey walking ready":"No contact at current position"):"Loading support halo"
        notify(now:now,ready:ready && walk.ready != 0,status:status)
        guard spawned,inFlight.wait(timeout:.now()) == .success else{return}
        var submitted=false
        defer{if !submitted{inFlight.signal()}}
        guard let drawable=view.currentDrawable,let pass=view.currentRenderPassDescriptor,
              let command=queue.makeCommandBuffer(),let encoder=command.makeRenderCommandEncoder(descriptor:pass) else{return}
        encoder.setRenderPipelineState(pipeline);encoder.setDepthStencilState(depth);encoder.setCullMode(.none)
        let m=camera(yaw:Float(angle),aspect:Float(max(1,view.drawableSize.width)/max(1,view.drawableSize.height)))
        var h=walk.groundY
        if walk.ready==0{
            var q=0.0
            if nyc_world_actor_ground(world,s.x,s.z,&q) != 0{h=q}
        }
        for (id,g) in gpu{
            let offset=SIMD4<Float>(Float(Double(id.x)*64-s.x),Float(-h),Float(Double(id.z)*64-s.z),0)
            // Bare-earth context is lowered for this diagnostic layer only;
            // source road/contact geometry stays exactly aligned.
            var u=Uniform(matrix:m,origin:offset)
            if let terrain=g.terrain,let index=g.index{
                u.origin=offset-SIMD4(0,0.20,0,0)
                encoder.setVertexBytes(&u,length:MemoryLayout<Uniform>.stride,index:1)
                encoder.setVertexBuffer(terrain,offset:0,index:0)
                encoder.drawIndexedPrimitives(type:.triangle,indexCount:g.indexCount,indexType:.uint16,indexBuffer:index,indexBufferOffset:0)
            }
            u.origin=offset
            encoder.setVertexBytes(&u,length:MemoryLayout<Uniform>.stride,index:1)
            encoder.setVertexBuffer(g.road,offset:0,index:0)
            encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:g.roadCount)
            if let roof=g.roof,g.roofTriangles>0{
                encoder.setVertexBuffer(roof,offset:0,index:0)
                encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:g.roofTriangles*3)
            }
            if let paint=g.paint,g.paintTriangles>0{
                encoder.setVertexBuffer(paint,offset:0,index:0)
                encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:g.paintTriangles*3)
            }
            if let street=g.street,g.streetTriangles>0{
                encoder.setVertexBuffer(street,offset:0,index:0)
                encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:g.streetTriangles*3)
            }
        }
        var treeTriangles=0
        if let treeGPU{
            for (id,g) in gpu{
                if let trees=g.trees{
                    treeTriangles+=treeGPU.draw(trees,encoder:encoder,matrix:m,observer:SIMD3(Float(s.x),Float(h),Float(s.z)),id:id,time:Float(now.truncatingRemainder(dividingBy:4096)))
                }
            }
        }
        lastTreeTriangles=treeTriangles
        encoder.endEncoding();command.present(drawable)
        let permits=inFlight
        let urbanGeometry=urban && gpu.values.contains{$0.buildingTriangles>0} && gpu.values.contains{$0.padTriangles>0}
        let streetGeometry=street && gpu.values.contains{$0.streetTriangles>0 && $0.street != nil}
        let paintGeometry=gpu.values.contains{$0.paintTriangles>0 && $0.paint != nil}
        let roofGeometry=gpu.values.contains{$0.roofTriangles>0 && $0.roof != nil}
        let treeGeometry=treeTriangles>0
        let generation=submittedGeneration
        command.addCompletedHandler{[weak self] buffer in
            defer{permits.signal()}
            guard buffer.status == .completed,let self else{return}
            self.gpuReceiptLock.lock();self.completedGPUFrames+=1
            if urbanGeometry{self.completedUrbanFrames+=1}
            if streetGeometry{self.completedStreetFrames+=1}
            if paintGeometry{self.completedPaintFrames+=1}
            if roofGeometry{self.completedRoofFrames+=1}
            if treeGeometry{self.completedTreeFrames+=1}
            self.completedGeneration=max(self.completedGeneration,generation)
            self.gpuReceiptLock.unlock()
        }
        submitted=true;command.commit()
    }
}
