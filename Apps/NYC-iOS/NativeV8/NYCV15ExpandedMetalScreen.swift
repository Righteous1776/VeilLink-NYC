import Foundation
import Metal
import simd
import UIKit
import SwiftUI
import Combine

/// Isolated candidate lab. One serial owner publishes physics and draws.
/// A separate bounded worker may construct unpublished arrivals only.
/// No production actor, save or parking authority.
private final class V15ExpandedMetalLab{
    enum Fault:Error{case device,buffer,budget,identity,native,frame,route,injectedPublication}
    struct Snapshot{
        let center:V8CellID
        let cells,triangles,contacts,gpuBytes,nativeBytes,peak,frames,installed,retired:Int
        let outerVisited:Bool
        let walkingTicks,walkedMillimeters,maxStepMicrometers:Int
        let facadeInstances,facadeBytes,padFaces,excludedFaces,facadeOverlap:Int
        let facadePixelsChanged:Bool
        let census:DrawCensus
        let rollbackChecks:Int
        let manualCommands,manualHolds:Int
        let prefetchRequests,prefetchHits,prefetchWaits,prefetchDiscards:Int
        let observer:SIMD3<Double>?
        let image:UIImage
    }
    struct DrawCensus{
        var context=0,roads=0,foundation=0,facades=0
        var total:Int{context+roads+foundation+facades}
    }
    private struct RenderedFrame{
        let image:UIImage
        let census:DrawCensus
    }
    private struct Page{
        let vertex,index,face,material:MTLBuffer
        let triangles:Int
        var bytes:Int{[vertex,index,face,material].reduce(0){$0+V15MetalBufferCharge.bytes($1)}}
    }
    private struct Cell{
        let id:V8CellID
        let pages:[Page]
        let context,foundation:V15FlatLayerGPU
        let contactCount,nativeBytes:Int
        let surface:V15PrimaryOwnership.Surface?
        var gpuBytes:Int{pages.reduce(0){$0+$1.bytes}+context.bytes+foundation.bytes}
        var triangles:Int{pages.reduce(0){$0+$1.triangles}+context.triangles+foundation.triangles}
        var bytes:Int{gpuBytes+nativeBytes}
    }
    /// Retains a separate native world until its nodes have been transferred.
    /// Destruction also handles stale, rejected or failed speculative work.
    private final class StagedHalo{
        let plan:V15PrimaryHaloPlan
        let world:OpaquePointer
        let cells:[V8CellID:Cell]
        init(plan:V15PrimaryHaloPlan,world:OpaquePointer,cells:[V8CellID:Cell]){
            self.plan=plan;self.world=world;self.cells=cells
        }
        deinit{nyc_world_destroy(world)}
    }
    private struct FacadeGPU{
        let plan:V15PrimaryOwnership.ExpandedPresentation
        let buffer:MTLBuffer?
        var bytes:Int{V15MetalBufferCharge.bytes(buffer)}
    }
    private var facade:FacadeGPU?
    private var facadeOverlap=0,facadePixelsChanged=false
    private let ownership:V15PrimaryOwnership?
    private let facadePipeline:MTLRenderPipelineState?
    private struct FlatUniform{var matrix:simd_float4x4;var origin:SIMD4<Float>}
    private let device:MTLDevice
    private let queue:MTLCommandQueue
    private let roadPipeline,flatPipeline:MTLRenderPipelineState
    private let depth:MTLDepthStencilState
    private let colorTexture,depthTexture:MTLTexture
    private let source:V15ExpandedRuntimeSource
    private let world:OpaquePointer
    private var resident=[V8CellID:Cell]()
    private var center=V8CellID(x:0,z:0)
    private var peak=0,frames=0,installed=0,retired=0
    private var outerVisited=false
    private var rollbackChecks=0
    private var manualCommands=0,manualHolds=0
    private let prefetchEnabled:Bool
    private let preparationQueue=DispatchQueue(label:"NYC.expanded.prepare",qos:.userInitiated)
    private let preparationSlot=V15PrimaryAsyncSlot<StagedHalo>()
    private var preparationTicket=V15ExpandedPreparationTicket()
    private var lastCompletedFrame:RenderedFrame?
    private var prepared:StagedHalo?
    private var prefetchRequests=0,prefetchHits=0,prefetchWaits=0,prefetchDiscards=0
    private var walkingTicks=0,walked=0.0,maxStep=0.0
    private var lastHeight:Double?
    private let continuousWalk:Bool
    private static let width=640,height=360
    private var width:Int{Self.width}
    private var height:Int{Self.height}
    private var fixed:Int{V15ExpandedRuntimeSource.shared+V15ExpandedRuntimeSource.staging+V15ExpandedRuntimeSource.presentation}
    private var bytes:Int{fixed+resident.values.reduce(0){$0+$1.bytes}}

    init(root:URL,continuousWalk:Bool=false,withFacades:Bool=false,prefetch:Bool=false)throws{
        self.continuousWalk=continuousWalk;self.prefetchEnabled=prefetch
        guard let device=MTLCreateSystemDefaultDevice(),let queue=device.makeCommandQueue(),
              let library=device.makeDefaultLibrary() else{throw Fault.device}
        self.device=device;self.queue=queue
        source=try V15ExpandedRuntimeSource(root:root)
        func pipeline(_ vertex:String,_ fragment:String)throws->MTLRenderPipelineState{
            guard let v=library.makeFunction(name:vertex),let f=library.makeFunction(name:fragment) else{throw Fault.device}
            let d=MTLRenderPipelineDescriptor()
            d.vertexFunction=v;d.fragmentFunction=f
            d.colorAttachments[0].pixelFormat = .bgra8Unorm
            d.depthAttachmentPixelFormat = .depth32Float
            return try device.makeRenderPipelineState(descriptor:d)
        }
        roadPipeline=try pipeline("nycV15FaceRoadVertex","nycV15FaceRoadFragment")
        flatPipeline=try pipeline("nycV15GroundPilotVertex","nycV15GroundPilotFragment")
        if withFacades{
            let data=try Data(contentsOf:root.appendingPathComponent("Ownership/ownership.json"))
            ownership=try V15PrimaryOwnership(data:data,expectedRevision:V15PrimaryOwnership.expandedRevision,
                expandedWorld:V15PrimaryOwnership.expandedWorld)
            facadePipeline=try pipeline("nycV15ExpandedFacadeVertex","nycV15ExpandedFacadeFragment")
        }else{ownership=nil;facadePipeline=nil}
        let ds=MTLDepthStencilDescriptor()
        ds.depthCompareFunction = .lessEqual;ds.isDepthWriteEnabled=true
        guard let depth=device.makeDepthStencilState(descriptor:ds) else{throw Fault.device}
        self.depth=depth
        let c=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:Self.width,height:Self.height,mipmapped:false)
        c.usage=[.renderTarget];c.storageMode = .shared
        let d=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.depth32Float,width:Self.width,height:Self.height,mipmapped:false)
        d.usage=[.renderTarget];d.storageMode = .private
        guard let color=device.makeTexture(descriptor:c),let depths=device.makeTexture(descriptor:d),
              let w=nyc_world_create() else{throw Fault.device}
        colorTexture=color;depthTexture=depths;world=w
    }
    deinit{nyc_world_destroy(world)}

    private func upload(_ data:Data)throws->MTLBuffer{
        guard !data.isEmpty,let b=data.withUnsafeBytes({p -> MTLBuffer? in
            guard let base=p.baseAddress else{return nil}
            return device.makeBuffer(bytes:base,length:p.count,options:.storageModeShared)
        }) else{throw Fault.buffer}
        return b
    }
    private func stage(_ id:V8CellID,into target:OpaquePointer,charged:Int)throws->Cell{
        guard let cost=source.costs[id],cost.requestBytes<=V15ExpandedRuntimeSource.global-charged,
              nyc_world_physics_memory(target,id.x,id.z).present==0 else{throw Fault.budget}
        var pages=[Page](),context:V15FlatLayerGPU?,foundation:V15FlatLayerGPU?
        var gpu=0
        var surface:V15PrimaryOwnership.Surface?
        let n=try source.stream(id,roadPage:{p in
            guard p.bytes<=cost.gpuBufferModel-gpu else{throw Fault.budget}
            let page=try Page(vertex:upload(p.vertices),index:upload(p.indices),
                              face:upload(p.faces),material:upload(p.materials),triangles:p.triangles)
            guard page.bytes<=cost.gpuBufferModel-gpu else{throw Fault.budget}
            gpu+=page.bytes;pages.append(page)
        },flatLayer:{layer in
            let staged=try V15FlatLayerGPU(layer:layer,device:device,limit:cost.gpuBufferModel-gpu)
            gpu+=staged.bytes
            if layer.kind == .context{
                guard context==nil else{throw Fault.identity};context=staged
            }else{
                guard foundation==nil else{throw Fault.identity};foundation=staged
            }
        },verifySurface:{road,contact,contextID,layer,native in
            if let owner=self.ownership{
                surface=try owner.prepareExpandedSurface(road:road,contact:contact,
                    contextID:contextID,foundation:layer,native:native)
            }
        })
        guard let context,let foundation,n.road.id==id,n.road.pageCount==pages.count,
              n.road.contactTriangles>0,MemoryLayout<NYCGroundTriangle>.stride==36,
              n.contact.count==n.road.contactTriangles*36 else{throw Fault.identity}
        var tris=[NYCGroundTriangle](repeating:NYCGroundTriangle(),count:n.road.contactTriangles)
        _=tris.withUnsafeMutableBytes{n.contact.copyBytes(to:$0)}
        let boxes=n.obstacles.ground.map{NYCObstacle(x:$0.x,z:$0.z,halfX:$0.halfX,halfZ:$0.halfZ,yaw:$0.yaw)}
        let air=n.obstacles.air.map{NYCAirObstacle(x:$0.box.x,z:$0.box.z,halfX:$0.box.halfX,
            halfZ:$0.box.halfZ,yaw:$0.box.yaw,minY:$0.minY,maxY:$0.maxY)}
        guard V8PhysicsBridge.installComplete(world:target,id:id,boxes:boxes,triangles:tris,air:air,surveyed:true)
        else{throw Fault.native}
        var success=false
        defer{if !success{nyc_world_remove_physics_cell(target,id.x,id.z)}}
        let r=nyc_world_physics_memory(target,id.x,id.z)
        let native=Int(r.groundBytes+r.binBytes+r.obstacleBytes+r.airBytes+r.cellBytes)
        let cell=Cell(id:id,pages:pages,context:context,foundation:foundation,
                      contactCount:n.road.contactTriangles,nativeBytes:native,surface:surface)
        let temporary = n.contact.count*2 + n.obstacles.originalPayload.count +
            boxes.count*MemoryLayout<NYCObstacle>.stride + air.count*MemoryLayout<NYCAirObstacle>.stride +
            n.obstacles.ground.count*MemoryLayout<V15UrbanBox>.stride +
            n.obstacles.air.count*MemoryLayout<V15UrbanAirBox>.stride
        guard r.present != 0,r.groundCount==UInt32(cell.contactCount),native>0,
              cell.gpuBytes==gpu,cell.bytes<=cost.finalBytes,
              cell.bytes+temporary<=cost.requestBytes else{throw Fault.budget}
        // The caller accounts for the conservative admission peak.
        // This function can run on the isolated preparation queue.
        success=true
        return cell
    }

    private func stageFacade(_ cells:[V8CellID:Cell],center:V8CellID)throws->FacadeGPU?{
        guard let owner=ownership else{return nil}
        let surfaces=cells.values.compactMap(\.surface)
        let plan=try owner.expandedPresentation(center:center,surfaces:surfaces)
        let modeled=try facade.map{try owner.expandedPresentationOverlap(from:$0.plan,to:plan)}
            ?? (plan.modeledGPUBytes+plan.modeledStagingBytes)
        guard modeled<=V15PrimaryOwnership.expandedPresentationLimit else{throw Fault.budget}
        let buffer:MTLBuffer?
        if plan.rawBytes==0{buffer=nil}
        else{
            buffer=plan.instances.withUnsafeBytes{raw in
                guard let base=raw.baseAddress else{return nil}
                return device.makeBuffer(bytes:base,length:raw.count,options:.storageModeShared)
            }
            guard buffer != nil else{throw Fault.buffer}
        }
        let next=FacadeGPU(plan:plan,buffer:buffer)
        let actual=next.bytes+(facade?.bytes ?? 0)+plan.modeledStagingBytes+(facade?.plan.rawBytes ?? 0)
        guard next.bytes<=plan.modeledGPUBytes,actual<=V15PrimaryOwnership.expandedPresentationLimit else{throw Fault.budget}
        facadeOverlap=max(facadeOverlap,actual)
        return next
    }

    private func probe(_ id:V8CellID,in w:OpaquePointer)throws->SIMD3<Double>{
        // Only sampled candidate terrain support for a diagnostic camera.
        for z in stride(from:32,through:4,by:-4){
            for x in stride(from:4,through:60,by:4){
                let X=Double(id.x)*64+Double(x),Z=Double(id.z)*64+Double(z)
                var y=0.0
                if nyc_world_actor_ground(w,X,Z,&y)==2,y.isFinite{return .init(X,y,Z)}
            }
        }
        throw Fault.native
    }

    private func camera()->simd_float4x4{
        let eye=SIMD3<Float>(0,72,84),target=SIMD3<Float>(0,0,-8)
        let z=simd_normalize(eye-target),x=simd_normalize(simd_cross(SIMD3<Float>(0,1,0),z))
        let y=simd_cross(z,x)
        let view=simd_float4x4(columns:(SIMD4(x.x,y.x,z.x,0),SIMD4(x.y,y.y,z.y,0),
            SIMD4(x.z,y.z,z.z,0),SIMD4(-simd_dot(x,eye),-simd_dot(y,eye),-simd_dot(z,eye),1)))
        let sy=1/tan(Float.pi/6),sx=sy/(Float(width)/Float(height)),near:Float=0.1,far:Float=400
        let projection=simd_float4x4(columns:(SIMD4(sx,0,0,0),SIMD4(0,sy,0,0),
            SIMD4(0,0,far/(near-far),-1),SIMD4(0,0,near*far/(near-far),0)))
        return projection*view
    }

    /// Wait only in this independent diagnostic worker. A completion fence
    /// covers all previous draws before a later transaction can retire them.
    private func render(_ cells:[V8CellID:Cell],position:SIMD3<Double>,
                        presentation:FacadeGPU?=nil,drawFacades:Bool=true)throws->RenderedFrame{
        guard cells.count==9,let cmd=queue.makeCommandBuffer() else{throw Fault.frame}
        let p=MTLRenderPassDescriptor()
        p.colorAttachments[0].texture=colorTexture;p.colorAttachments[0].loadAction = .clear
        p.colorAttachments[0].storeAction = .store
        p.colorAttachments[0].clearColor=MTLClearColor(red:0.55,green:0.66,blue:0.73,alpha:1)
        p.depthAttachment.texture=depthTexture;p.depthAttachment.loadAction = .clear
        p.depthAttachment.storeAction = .dontCare;p.depthAttachment.clearDepth=1
        guard let enc=cmd.makeRenderCommandEncoder(descriptor:p) else{throw Fault.frame}
        var encodingEnded=false
        defer{if !encodingEnded{enc.endEncoding()}}
        var census=DrawCensus()
        enc.setDepthStencilState(depth);enc.setCullMode(.none)
        let matrix=camera()
        for id in cells.keys.sorted(by:V15ExpandedRuntimeSource.order){
            guard let c=cells[id] else{continue}
            let origin=SIMD4(Float(Double(id.x)*64-position.x),Float(-position.y),Float(Double(id.z)*64-position.z),0)
            var u=FlatUniform(matrix:matrix,origin:origin)
            enc.setRenderPipelineState(flatPipeline)
            enc.setVertexBytes(&u,length:MemoryLayout<FlatUniform>.stride,index:1)
            c.context.draw(encoder:enc)
            census.context+=c.context.triangles
            if let presentation{
                guard let spans=presentation.plan.padRuns[id] else{throw Fault.identity}
                let drawn=try c.foundation.draw(encoder:enc,spans:spans)
                guard drawn==spans.reduce(0,{$0+$1.count}) else{throw Fault.identity}
                census.foundation+=drawn
            }else{
                c.foundation.draw(encoder:enc)
                census.foundation+=c.foundation.triangles
            }
            var translation=matrix_identity_float4x4;translation.columns.3=SIMD4(origin.x,origin.y,origin.z,1)
            var m=matrix*translation
            enc.setRenderPipelineState(roadPipeline)
            enc.setVertexBytes(&m,length:MemoryLayout<simd_float4x4>.stride,index:1)
            for page in c.pages{
                enc.setVertexBuffer(page.vertex,offset:0,index:0);enc.setVertexBuffer(page.index,offset:0,index:2)
                enc.setVertexBuffer(page.face,offset:0,index:3);enc.setFragmentBuffer(page.material,offset:0,index:0)
                enc.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:page.triangles*3)
                census.roads+=page.triangles
            }
        }
        if drawFacades,let presentation,let buffer=presentation.buffer{
            guard let pipeline=facadePipeline else{throw Fault.identity}
            var u=FlatUniform(matrix:matrix,origin:SIMD4(Float(-position.x),Float(-position.y),Float(-position.z),0))
            enc.setRenderPipelineState(pipeline)
            enc.setVertexBuffer(buffer,offset:0,index:0)
            enc.setVertexBytes(&u,length:MemoryLayout<FlatUniform>.stride,index:1)
            enc.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:36,instanceCount:presentation.plan.buildingIDs.count)
            census.facades+=presentation.plan.buildingIDs.count*12
        }
        let expectedFoundation=presentation.map{$0.plan.padRuns.values.flatMap{$0}.reduce(0){$0+$1.count}}
            ?? cells.values.reduce(0){$0+$1.foundation.triangles}
        let expectedFacades=drawFacades ? (presentation?.plan.buildingIDs.count ?? 0)*12:0
        guard census.context==cells.values.reduce(0,{$0+$1.context.triangles}),
              census.roads==cells.values.reduce(0,{$0+$1.pages.reduce(0){$0+$1.triangles}}),
              census.foundation==expectedFoundation,census.facades==expectedFacades,
              census.total>0 else{throw Fault.identity}
        enc.endEncoding();encodingEnded=true
        cmd.commit();cmd.waitUntilCompleted()
        guard cmd.status == .completed else{throw Fault.frame}
        var pixels=Data(count:width*height*4)
        pixels.withUnsafeMutableBytes{(raw:UnsafeMutableRawBufferPointer) in
            colorTexture.getBytes(raw.baseAddress!,bytesPerRow:width*4,
                from:MTLRegionMake2D(0,0,width,height),mipmapLevel:0)
        }
        // A cleared texture alone is not evidence of rendered geometry.
        let distinct=pixels.withUnsafeBytes{raw -> Bool in
            let q=raw.bindMemory(to:UInt32.self)
            let first=q[0]
            return q.dropFirst().contains{$0 != first}
        }
        guard distinct,let provider=CGDataProvider(data:pixels as CFData),
              let image=CGImage(width:width,height:height,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:width*4,
                space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:[.byteOrder32Little,CGBitmapInfo(rawValue:CGImageAlphaInfo.premultipliedFirst.rawValue)],
                provider:provider,decode:nil,shouldInterpolate:false,intent:.defaultIntent) else{throw Fault.frame}
        return RenderedFrame(image:UIImage(cgImage:image),census:census)
    }
    private func snapshot(_ frame:RenderedFrame)->Snapshot{
        lastCompletedFrame=frame
        let instances=facade?.plan.buildingIDs.count ?? 0
        let pads=facade?.plan.padRuns.values.flatMap{$0}.reduce(0){$0+$1.count} ?? 0
        let excluded=facade == nil ? 0:resident.values.reduce(0){$0+$1.foundation.triangles}-pads
        return Snapshot(center:center,cells:resident.count,triangles:frame.census.total,
            contacts:resident.values.reduce(0){$0+$1.contactCount},gpuBytes:resident.values.reduce(0){$0+$1.gpuBytes}+(facade?.bytes ?? 0),
            nativeBytes:resident.values.reduce(0){$0+$1.nativeBytes},peak:peak,frames:frames,installed:installed,
            retired:retired,outerVisited:outerVisited,walkingTicks:walkingTicks,
            walkedMillimeters:Int((walked*1000).rounded()),maxStepMicrometers:Int((maxStep*1000000).rounded()),
            facadeInstances:instances,facadeBytes:facade?.bytes ?? 0,
            padFaces:pads,excludedFaces:excluded,
            facadeOverlap:facadeOverlap,facadePixelsChanged:facadePixelsChanged,
            census:frame.census,rollbackChecks:rollbackChecks,
            manualCommands:manualCommands,manualHolds:manualHolds,
            prefetchRequests:prefetchRequests,prefetchHits:prefetchHits,prefetchWaits:prefetchWaits,prefetchDiscards:prefetchDiscards,
            observer:continuousWalk ? (try? livePosition()):nil,image:frame.image)
    }

    func start()throws->Snapshot{
        guard resident.isEmpty else{throw Fault.identity}
        let p=try source.initialPlan(center)
        var staged=[V8CellID:Cell](),charged=fixed
        guard let w=nyc_world_create() else{throw Fault.native}
        defer{nyc_world_destroy(w)}
        for id in p.load{
            let cell=try autoreleasepool{try stage(id,into:w,charged:charged)}
            staged[id]=cell;charged+=cell.bytes
        }
        let pos:SIMD3<Double>
        if continuousWalk{
            // Restore before moving staged physics into the live observer.
            guard nyc_world_restore_observer(world,5,50) != 0 else{throw Fault.native}
            var y=0.0
            guard nyc_world_actor_ground(w,5,50,&y)==2,y.isFinite,
                  nyc_world_probe_walk(w,5,50).ready != 0 else{throw Fault.native}
            pos = .init(5,y,50);lastHeight=y
        }else{pos=try probe(center,in:w)}
        let proposedFacade=try stageFacade(staged,center:center)
        let image:RenderedFrame
        if let proposedFacade{
            // Keep readback scratch scoped to this diagnostic comparison.
            // The result is also the frame published by start().
            image=try autoreleasepool{
                let baseline=try render(staged,position:pos,presentation:proposedFacade,drawFacades:false)
                let rendered=try render(staged,position:pos,presentation:proposedFacade)
                guard let a=baseline.image.cgImage?.dataProvider?.data,let b=rendered.image.cgImage?.dataProvider?.data,
                      !CFEqual(a,b) else{throw Fault.frame}
                facadePixelsChanged=true
                return rendered
            }
        }else{image=try render(staged,position:pos)}
        let keys=p.load.flatMap{[$0.x,$0.z]}
        guard keys.withUnsafeBufferPointer({nyc_world_transfer_surveyed_cells(world,w,$0.baseAddress,UInt32(p.load.count))}) != 0
        else{throw Fault.native}
        resident=staged;facade=proposedFacade;installed=9;frames=1;peak=max(peak,p.peak)
        if continuousWalk{nyc_world_reset_walk(world,0)}
        return snapshot(image)
    }

    private func livePosition()throws->SIMD3<Double>{
        let p=nyc_world_stats(world)
        var y=0.0
        guard nyc_world_actor_ground(world,p.x,p.z,&y)==2,y.isFinite else{throw Fault.native}
        return .init(p.x,y,p.z)
    }
    private func observerCell(_ p:SIMD3<Double>)->V8CellID{
        .init(x:Int32(floor(p.x/64)),z:Int32(floor(p.z/64)))
    }
    private func stepWalk(_ dz:Double)throws->SIMD3<Double>{
        let p=try nativeWalkTick(dx:0,dz:dz)
        guard abs(p.x-5)<0.01 else{throw Fault.native}
        return p
    }
    private func nativeWalkTick(dx:Double,dz:Double)throws->SIMD3<Double>{
        guard dx.isFinite,dz.isFinite,hypot(dx,dz)<=1.000001 else{throw Fault.route}
        let old=try livePosition()
        nyc_world_walk_step(world,dx,dz,1.0/60)
        let p=try livePosition(),receipt=nyc_world_walk_stats(world)
        let delta=abs(p.y-(lastHeight ?? old.y))
        let displacement=hypot(p.x-old.x,p.z-old.z)
        guard receipt.ready != 0,abs(receipt.groundY-p.y)<0.001,
              displacement<=0.070001,delta<=0.350001 else{throw Fault.native}
        walkingTicks+=1;walked+=displacement
        maxStep=max(maxStep,delta);lastHeight=p.y
        return p
    }

    /// Build only the three entering cells. No mutable owner state or
    /// live native world is accessed here. The staging pointer is uniquely
    /// owned until returned, and destroyed even if a decoder throws.
    private func prepareArrival(_ plan:V15PrimaryHaloPlan,charge:Int)throws->StagedHalo{
        guard plan.load.count==3,charge>=0,charge<=V15ExpandedRuntimeSource.global,
              let stageWorld=nyc_world_create() else{throw Fault.native}
        var transferred=false
        defer{if !transferred{nyc_world_destroy(stageWorld)}}
        var cells=[V8CellID:Cell](),charged=charge
        for id in plan.load{
            let cell=try autoreleasepool{try stage(id,into:stageWorld,charged:charged)}
            guard cells.updateValue(cell,forKey:id)==nil else{throw Fault.identity}
            charged+=cell.bytes
        }
        guard Set(cells.keys)==Set(plan.load),charged<=V15ExpandedRuntimeSource.global else{throw Fault.budget}
        transferred=true
        return StagedHalo(plan:plan,world:stageWorld,cells:cells)
    }

    /// Single outstanding allocation, including an unpublished completion.
    /// A direction reversal invalidates the old result; its memory stays
    /// charged until the worker returns and the result is discarded.
    private func pollPreparation(wanted:V8CellID?)throws{
        preparationTicket.want(wanted)
        if let completed=preparationSlot.take(){
            let accepted=preparationTicket.finish(wanted:wanted)
            switch completed{
            case .success(let arrival):
                if accepted,arrival.plan.source==center,arrival.plan.target==wanted{
                    prepared=arrival
                }else{prefetchDiscards+=1}
            case .failure(let error):
                if accepted{throw error}
                prefetchDiscards+=1
            }
        }
        if let ready=prepared,wanted != ready.plan.target || ready.plan.source != center{
            prepared=nil;prefetchDiscards+=1
        }
    }
    private func requestPreparation(_ wanted:V8CellID)throws{
        guard prepared==nil,!preparationSlot.busy,!preparationTicket.busy else{return}
        let charge=bytes
        guard let plan=try? source.transition(from:center,to:wanted,active:Set(resident.keys),
                                             observedBytes:charge) else{return}
        guard preparationTicket.begin(wanted) else{throw Fault.identity}
        if preparationSlot.start(queue:preparationQueue,work:{[self] in
            try prepareArrival(plan,charge:charge)
        }){
            prefetchRequests+=1
            peak=max(peak,plan.modeledPeak)
        }else{
            _=preparationTicket.finish(wanted:nil)
            throw Fault.identity
        }
    }

    /// Stop/release invalidates the outstanding ticket immediately. The
    /// staged native world is released only when the worker has finished.
    func cancelSpeculation(){
        preparationTicket.cancel()
        if prepared != nil{prepared=nil;prefetchDiscards+=1}
    }
    /// Called only on the serial owner. Never invalidates a new valid
    /// request started after the cancellation. No new frame/readback.
    func drainCancelled()->(Snapshot?,Bool){
        guard preparationTicket.busy,!preparationTicket.valid else{
            return (lastCompletedFrame.map{snapshot($0)},false)
        }
        if preparationSlot.take() != nil{
            _=preparationTicket.finish(wanted:nil)
            prefetchDiscards+=1
        }
        return (lastCompletedFrame.map{snapshot($0)},preparationTicket.busy && !preparationTicket.valid)
    }

    /// User-selected movement on the same surveyed physics and renderer.
    /// Bounded commands run on the serial owner, not on the UI thread.
    func manualMove(dx:Double,dz:Double,ticks:Int=120)throws->Snapshot{
        let magnitude=hypot(dx,dz)
        guard continuousWalk,dx.isFinite,dz.isFinite,magnitude>0,magnitude<=1.000001,
              (prefetchEnabled || abs(dx)+abs(dz)==1),(1...120).contains(ticks),
              resident.count==9 else{throw Fault.route}
        var held=false
        for _ in 0..<ticks{
            let old=try livePosition()
            guard observerCell(old)==center else{throw Fault.identity}
            var input=SIMD2(dx,dz)
            if prefetchEnabled{
                let predicted=V15PrimaryHaloPlan.forward(x:old.x,z:old.z,dx:dx,dz:dz,from:center)
                try pollPreparation(wanted:predicted)
                if let predicted{try requestPreparation(predicted)}
                // Restrict only axes that would cross an unprepared seam.
                // At a corner the existing planner admits one axis first.
                input=V15PrimaryHaloPlan.crossing(x:old.x,z:old.z,dx:dx,dz:dz,
                                                 from:center,ready:prepared?.plan.target)
                if input == .zero{
                    prefetchWaits+=1;held=true;break
                }
            }
            guard let intended=V15PrimaryHaloPlan.intent(x:old.x,z:old.z,dx:input.x,dz:input.y)
            else{throw Fault.route}
            if intended != center{
                guard (try? source.transition(from:center,to:intended,
                    active:Set(resident.keys),observedBytes:bytes)) != nil else{
                    held=true;break
                }
                if prefetchEnabled,prepared?.plan.target != intended{
                    prefetchWaits+=1;held=true;break
                }
            }
            let p=try nativeWalkTick(dx:input.x,dz:input.y)
            let actual=observerCell(p)
            if actual != center{
                guard actual==intended else{throw Fault.identity}
                if prefetchEnabled{
                    guard let arrival=prepared else{throw Fault.identity}
                    prepared=nil
                    _=try publish(to:actual,observer:p,arrival:arrival)
                    prefetchHits+=1
                }else{_=try advance(to:actual,observer:p)}
            }
            if hypot(p.x-old.x,p.z-old.z)<0.000001{held=true;break}
        }
        let position=try livePosition()
        guard observerCell(position)==center else{throw Fault.identity}
        let image=try render(resident,position:position,presentation:facade)
        frames+=1;manualCommands+=1
        if held{manualHolds+=1}
        return snapshot(image)
    }
    /// Continuous observer traversal over the measured original block.
    /// All steps are real native fixed ticks; the lab is not a FPS test.
    /// The old halo supports the observer until the target publication.
    func walkLeg(to next:V8CellID)throws->Snapshot{
        guard continuousWalk,next.x==0,center.x==0,
              (center.z==0 && next.z == -1)||(center.z == -1 && next.z==0) else{throw Fault.route}
        let dz:Double=next.z == -1 ? -1:1
        let targetZ:Double=next.z == -1 ? -22:50
        var crossed=false
        for _ in 0..<1800{
            let p=try stepWalk(dz)
            if observerCell(p)==next{
                _=try advance(to:next,observer:p)
                crossed=true;break
            }
            guard observerCell(p)==center else{throw Fault.route}
        }
        guard crossed else{throw Fault.route}
        for _ in 0..<1800{
            let p=try stepWalk(dz)
            guard observerCell(p)==next else{throw Fault.route}
            if (dz<0 && p.z<=targetZ)||(dz>0 && p.z>=targetZ){
                let image=try render(resident,position:p,presentation:facade);frames+=1
                return snapshot(image)
            }
        }
        throw Fault.route
    }

    private func publish(to next:V8CellID,observer:SIMD3<Double>?=nil,
                         injectPublicationFailure:Bool=false,arrival:StagedHalo?=nil)throws->Snapshot{
        if continuousWalk{
            guard let observer,observerCell(observer)==next,observerCell(try livePosition())==next else{throw Fault.route}
        }else if observer != nil{throw Fault.route}
        let plan=try source.transition(from:center,to:next,active:Set(resident.keys),observedBytes:bytes)
        let staged:StagedHalo
        if let arrival{
            guard arrival.plan.source==plan.source,arrival.plan.target==plan.target,
                  arrival.plan.load==plan.load,arrival.plan.keep==plan.keep,
                  arrival.plan.retire==plan.retire,Set(arrival.cells.keys)==Set(plan.load)
            else{throw Fault.identity}
            staged=arrival
        }else{staged=try prepareArrival(plan,charge:bytes)}
        let charged=bytes+staged.cells.values.reduce(0){$0+$1.bytes}
        var proposed=resident.filter{plan.keep.contains($0.key)}
        proposed.merge(staged.cells){a,_ in a}
        guard Set(proposed.keys)==V15ExpandedRuntimeSource.halo(next),charged<=V15ExpandedRuntimeSource.global
        else{throw Fault.identity}
        let proposedFacade=try stageFacade(proposed,center:next)
        let keys=plan.load.flatMap{[$0.x,$0.z]}
        guard keys.withUnsafeBufferPointer({nyc_world_transfer_surveyed_cells(world,staged.world,$0.baseAddress,UInt32(plan.load.count))}) != 0
        else{throw Fault.native}
        var committed=false
        defer{
            if !committed{for id in plan.load{nyc_world_remove_physics_cell(world,id.x,id.z)}}
        }
        // The old cells remain installed and retained until a successful
        // draw of the entire proposed halo. Failure removes only arrivals.
        let pos:SIMD3<Double>
        if let observer{
            pos=try livePosition()
            guard abs(pos.y-observer.y)<0.000001,abs(pos.x-observer.x)<0.000001,
                  abs(pos.z-observer.z)<0.000001 else{throw Fault.native}
        }else{pos=try probe(next,in:world)}
        let image=try render(proposed,position:pos,presentation:proposedFacade)
        // Diagnostic fault injection after actual GPU completion but before
        // retiring the old halo or publishing any new counters or image.
        if injectPublicationFailure{throw Fault.injectedPublication}
        for id in plan.retire{nyc_world_remove_physics_cell(world,id.x,id.z)}
        resident=proposed;facade=proposedFacade;center=next;installed+=plan.load.count;retired+=plan.retire.count;frames+=1
        outerVisited=outerVisited || abs(next.x)>3 || next.z < -3
        peak=max(peak,plan.modeledPeak)
        committed=true
        return snapshot(image)
    }

    func advance(to next:V8CellID,observer:SIMD3<Double>?=nil,
                 injectPublicationFailure:Bool=false)throws->Snapshot{
        try publish(to:next,observer:observer,injectPublicationFailure:injectPublicationFailure)
    }

    /// Exercise the actual transaction rollback, not a mocked scheduler.
    /// The old physics cells, visual identity, and publication counters
    /// must remain unchanged after a fully drawn but uncommitted arrival.
    func verifyRollback(to next:V8CellID)throws{
        guard !continuousWalk,ownership != nil else{throw Fault.route}
        let oldCenter=center,oldIDs=Set(resident.keys)
        let oldFacade=facade?.plan.buildingIDs
        let oldFrames=frames,oldInstalled=installed,oldRetired=retired
        let oldBytes=bytes,oldOuter=outerVisited
        let plan=try source.transition(from:center,to:next,active:oldIDs,observedBytes:bytes)
        guard !plan.load.isEmpty,!plan.retire.isEmpty else{throw Fault.route}
        var oldNative=[V8CellID:Int]()
        for id in oldIDs{
            let r=nyc_world_physics_memory(world,id.x,id.z)
            guard let cell=resident[id],r.present != 0,
                  r.groundCount==UInt32(cell.contactCount) else{throw Fault.native}
            oldNative[id]=Int(r.groundBytes+r.binBytes+r.obstacleBytes+r.airBytes+r.cellBytes)
        }
        for id in plan.load{
            guard nyc_world_physics_memory(world,id.x,id.z).present==0 else{throw Fault.native}
        }
        do{
            _=try advance(to:next,injectPublicationFailure:true)
            throw Fault.identity
        }catch Fault.injectedPublication{
            // The defer in advance has already removed all arrivals.
        }
        guard center==oldCenter,Set(resident.keys)==oldIDs,
              facade?.plan.buildingIDs==oldFacade,frames==oldFrames,
              installed==oldInstalled,retired==oldRetired,
              bytes==oldBytes,outerVisited==oldOuter else{throw Fault.identity}
        for id in oldIDs{
            let r=nyc_world_physics_memory(world,id.x,id.z)
            guard let cell=resident[id],r.present != 0,
                  r.groundCount==UInt32(cell.contactCount),
                  oldNative[id]==Int(r.groundBytes+r.binBytes+r.obstacleBytes+r.airBytes+r.cellBytes)
            else{throw Fault.native}
        }
        for id in plan.load{
            guard nyc_world_physics_memory(world,id.x,id.z).present==0 else{throw Fault.native}
        }
        rollbackChecks+=1
    }

    /// Select a reachable outer center by shortest cardinal candidate path.
    /// This is a synthetic view sequence, not evidence of continuous walking.
    func outerRoute()throws->[V8CellID]{
        var parent=[V8CellID:V8CellID](),queue=[center],seen:Set<V8CellID>=[center]
        var target:V8CellID?
        while !queue.isEmpty{
            let a=queue.removeFirst()
            if abs(a.x)>3 || a.z < -3{target=a;break}
            for d in [SIMD2<Int32>(1,0),.init(0,1),.init(-1,0),.init(0,-1)]{
                let b=V8CellID(x:a.x+d.x,z:a.z+d.y)
                guard !seen.contains(b),(try? source.transition(from:a,to:b,
                    active:V15ExpandedRuntimeSource.halo(a),observedBytes:0)) != nil else{continue}
                seen.insert(b);parent[b]=a;queue.append(b)
            }
        }
        guard var node=target else{throw Fault.route}
        var path=[node]
        while node != center{
            guard let p=parent[node] else{throw Fault.route};node=p;path.append(node)
        }
        return Array(path.reversed())
    }
}

private final class V15ExpandedLabModel:ObservableObject{
    @Published var status="Preparing expanded candidate"
    @Published var snapshot:V15ExpandedMetalLab.Snapshot?
    @Published private(set) var manualReady=false
    let liveInput=ProcessInfo.processInfo.arguments.contains("--nyc-v15-expanded-metal-live-input")
    let manual=ProcessInfo.processInfo.arguments.contains("--nyc-v15-expanded-metal-interactive") ||
        ProcessInfo.processInfo.arguments.contains("--nyc-v15-expanded-metal-live-input")
    let prefetch=ProcessInfo.processInfo.arguments.contains("--nyc-v15-expanded-metal-prefetch") ||
        ProcessInfo.processInfo.arguments.contains("--nyc-v15-expanded-metal-live-input")
    private let worker=DispatchQueue(label:"NYC.expanded.metal.lab",qos:.userInitiated)
    // Only the serial worker accesses the live diagnostic owner.
    private var interactiveLab:V15ExpandedMetalLab?
    private var started=false
    // Serial owner queue: at most one cancellation drain chain. A new
    // request can begin only after its predecessor is fully reclaimed.
    private var drainingCancellation=false
    func stopInput(){
        guard prefetch else{return}
        worker.async{[weak self] in
            guard let self,let lab=self.interactiveLab else{return}
            lab.cancelSpeculation()
            guard !self.drainingCancellation else{return}
            self.drainingCancellation=true
            self.drainCancellation()
        }
    }
    private func drainCancellation(){
        guard let lab=interactiveLab else{drainingCancellation=false;return}
        let (receipt,pending)=lab.drainCancelled()
        if let receipt{
            DispatchQueue.main.async{[weak self] in
                guard let self,self.manualReady else{return}
                self.snapshot=receipt
            }
        }
        if pending{
            worker.asyncAfter(deadline:.now()+0.1){[weak self] in self?.drainCancellation()}
        }else{drainingCancellation=false}
    }
    func move(dx:Double,dz:Double,ticks:Int=120){
        guard manual,manualReady else{return}
        manualReady=false
        status="Expanded interactive moving"
        worker.async{[weak self] in
            guard let self else{return}
            do{
                guard let lab=self.interactiveLab else{throw V15ExpandedMetalLab.Fault.route}
                let s=try lab.manualMove(dx:dx,dz:dz,ticks:ticks)
                DispatchQueue.main.async{
                    self.snapshot=s
                    self.status="Expanded interactive ready"
                    self.manualReady=true
                }
            }catch{
                self.interactiveLab=nil
                DispatchQueue.main.async{
                    self.status="Expanded Metal held: \(error)"
                    self.manualReady=false
                }
            }
        }
    }
    func start(){
        guard !started else{return};started=true
        worker.async{[weak self] in
            guard let self else{return}
            do{
                let root=Bundle.main.bundleURL.appendingPathComponent("NativeWorld/V15ExpandedReader")
                let walking=self.manual || ProcessInfo.processInfo.arguments.contains("--nyc-v15-expanded-metal-walk")
                let facades=self.manual || ProcessInfo.processInfo.arguments.contains("--nyc-v15-expanded-metal-facades")
                let lab=try V15ExpandedMetalLab(root:root,continuousWalk:walking,withFacades:facades,prefetch:self.manual && self.prefetch)
                let initial=try lab.start()
                DispatchQueue.main.async{self.snapshot=initial;self.status="Initial halo rendered"}
                if self.manual{
                    self.interactiveLab=lab
                    DispatchQueue.main.async{
                        self.status="Expanded interactive ready"
                        self.manualReady=true
                    }
                    return
                }
                if walking{
                    for leg in 0..<6{
                        let target=V8CellID(x:0,z:leg%2==0 ? -1:0)
                        let s=try lab.walkLeg(to:target)
                        DispatchQueue.main.async{self.snapshot=s;self.status="Continuous leg \(leg+1) rendered"}
                    }
                    DispatchQueue.main.async{self.status="Expanded Metal continuous walk PASS"}
                    return
                }
                let path=try lab.outerRoute()
                if ProcessInfo.processInfo.arguments.contains("--nyc-v15-expanded-metal-rollback"){
                    guard facades,let first=path.dropFirst().first else{throw V15ExpandedMetalLab.Fault.route}
                    try lab.verifyRollback(to:first)
                }
                for target in path.dropFirst(){
                    let s=try lab.advance(to:target)
                    DispatchQueue.main.async{self.snapshot=s;self.status="Expanded halo rendered"}
                }
                for target in path.dropLast().reversed(){
                    let s=try lab.advance(to:target)
                    DispatchQueue.main.async{self.snapshot=s;self.status="Return halo rendered"}
                }
                DispatchQueue.main.async{self.status="Expanded Metal roundtrip PASS"}
            }catch{DispatchQueue.main.async{self.status="Expanded Metal held: \(error)"}}
        }
    }
}

struct V15ExpandedMetalScreen:View{
    @StateObject private var model=V15ExpandedLabModel()
    @Environment(\.scenePhase) private var scenePhase
    @State private var joystick=SIMD2<Double>.zero
    private let inputClock=Timer.publish(every:0.12,on:.main,in:.common).autoconnect()
    var body:some View{
        ZStack(alignment:.topLeading){
            Color.black.ignoresSafeArea()
            if let image=model.snapshot?.image{
                Image(uiImage:image).resizable().scaledToFit().frame(maxWidth:.infinity,maxHeight:.infinity)
            }
            VStack(alignment:.leading,spacing:5){
                Text("V15 · Expanded world lab").font(.headline)
                Text(model.status).accessibilityIdentifier("v15-expanded-status")
                if let s=model.snapshot{
                    Text(verbatim:"Center \(s.center.x),\(s.center.z) · Cells \(s.cells) · Frames \(s.frames)")
                        .accessibilityIdentifier("v15-expanded-center")
                    Text(verbatim:"GPU \(s.gpuBytes) · Native \(s.nativeBytes) · Peak \(s.peak)")
                        .accessibilityValue(Text(verbatim:"\(s.gpuBytes),\(s.nativeBytes),\(s.peak)"))
                        .accessibilityIdentifier("v15-expanded-memory")
                    Text(verbatim:"Triangles \(s.triangles) · Contact \(s.contacts)")
                        .accessibilityValue(Text(verbatim:"\(s.census.context),\(s.census.roads),\(s.census.foundation),\(s.census.facades),\(s.triangles)"))
                        .accessibilityIdentifier("v15-expanded-geometry")
                    if s.rollbackChecks>0{
                        Text(verbatim:"Publication rollbacks verified: \(s.rollbackChecks)")
                            .accessibilityValue(Text(verbatim:"\(s.rollbackChecks)"))
                            .accessibilityIdentifier("v15-expanded-rollback")
                    }
                    Text(verbatim:"Installed \(s.installed) · Retired \(s.retired) · Outer \(s.outerVisited ? 1:0)")
                        .accessibilityValue(Text(verbatim:"\(s.installed),\(s.retired),\(s.outerVisited ? 1:0)"))
                        .accessibilityIdentifier("v15-expanded-transfer")
                }
                if let s=model.snapshot,s.walkingTicks>0{
                    Text(verbatim:"Walk \(s.walkedMillimeters) mm · Ticks \(s.walkingTicks) · Step \(s.maxStepMicrometers) µm")
                        .accessibilityValue(Text(verbatim:"\(s.walkedMillimeters),\(s.walkingTicks),\(s.maxStepMicrometers)"))
                        .accessibilityIdentifier("v15-expanded-walk")
                }
                if let s=model.snapshot,s.facadeInstances>0{
                    Text(verbatim:"Facades \(s.facadeInstances) · Pad \(s.padFaces) · Excluded \(s.excludedFaces)")
                        .accessibilityValue(Text(verbatim:"\(s.facadeInstances),\(s.facadeBytes),\(s.padFaces),\(s.excludedFaces),\(s.facadeOverlap),\(s.facadePixelsChanged ? 1:0)"))
                        .accessibilityIdentifier("v15-expanded-facade")
                }
                if model.manual,let s=model.snapshot,let p=s.observer{
                    Text(verbatim:"Commands \(s.manualCommands) · Holds \(s.manualHolds)")
                        .accessibilityValue(Text(verbatim:"\(s.manualCommands),\(s.manualHolds)"))
                        .accessibilityIdentifier("v15-expanded-manual-count")
                    if model.prefetch{
                        Text(verbatim:"Prefetch \(s.prefetchRequests) · Hits \(s.prefetchHits) · Waits \(s.prefetchWaits)")
                            .accessibilityValue(Text(verbatim:"\(s.prefetchRequests),\(s.prefetchHits),\(s.prefetchWaits),\(s.prefetchDiscards)"))
                            .accessibilityIdentifier("v15-expanded-prefetch")
                    }
                    Text(verbatim:"Observer \(Int((p.x*1000).rounded())),\(Int((p.y*1000).rounded())),\(Int((p.z*1000).rounded())) mm")
                        .accessibilityValue(Text(verbatim:"\(Int((p.x*1000).rounded())),\(Int((p.y*1000).rounded())),\(Int((p.z*1000).rounded()))"))
                        .accessibilityIdentifier("v15-expanded-observer")
                }
                Text(model.manual ? "Interactive candidate · bounded steps":"Diagnostic only · no gameplay authority").font(.caption2)
            }.font(.caption).padding(12).background(.ultraThinMaterial,in:RoundedRectangle(cornerRadius:12)).padding()
            if model.manual{
                VStack{
                    Spacer()
                    HStack{
                        Spacer()
                        if model.liveInput{
                            joystickView
                        }else{
                            VStack(spacing:6){
                                control("North",symbol:"arrow.up",dx:0,dz:-1)
                                HStack(spacing:6){
                                    control("West",symbol:"arrow.left",dx:-1,dz:0)
                                    control("South",symbol:"arrow.down",dx:0,dz:1)
                                    control("East",symbol:"arrow.right",dx:1,dz:0)
                                }
                            }.padding(12).background(.ultraThinMaterial,in:RoundedRectangle(cornerRadius:12))
                        }
                    }
                }.padding()
            }
        }.onAppear{model.start()}
            .onReceive(inputClock){_ in
                guard model.liveInput,scenePhase == .active,joystick != .zero else{return}
                // A busy owner drops the sample instead of accumulating
                // stale commands. Every accepted sample is six fixed ticks.
                model.move(dx:joystick.x,dz:joystick.y,ticks:6)
            }
            .onChange(of:scenePhase){phase in
                if phase != .active{joystick = .zero;model.stopInput()}
            }
            .onDisappear{joystick = .zero;model.stopInput()}
    }
    private var joystickView:some View{
        ZStack{
            Circle().fill(.ultraThinMaterial)
            Circle().strokeBorder(.white.opacity(0.35),lineWidth:1)
            Image(systemName:"arrow.up.and.down.and.arrow.left.and.right")
                .font(.caption).foregroundStyle(.secondary)
            Circle().fill(.white.opacity(0.65)).frame(width:44,height:44)
                .offset(x:CGFloat(joystick.x)*28,y:CGFloat(joystick.y)*28)
        }.frame(width:120,height:120)
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance:0,coordinateSpace:.local)
                .onChanged{v in
                    guard scenePhase == .active else{joystick = .zero;return}
                    let next=V15ExpandedAnalogInput.vector(x:Double(v.location.x-60),z:Double(v.location.y-60))
                    if next == .zero,joystick != .zero{model.stopInput()}
                    joystick=next
                }.onEnded{_ in joystick = .zero;model.stopInput()})
            .accessibilityLabel("Continuous analog movement")
            .accessibilityIdentifier("v15-expanded-joystick")
    }
    private func control(_ name:String,symbol:String,dx:Double,dz:Double)->some View{
        Button{model.move(dx:dx,dz:dz)}label:{
            Image(systemName:symbol).font(.headline).frame(width:44,height:44)
        }.buttonStyle(.bordered).disabled(!model.manualReady)
            .accessibilityLabel(name).accessibilityIdentifier("v15-expanded-move-"+name.lowercased())
    }
}
