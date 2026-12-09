import Foundation
import MetalKit
import SwiftUI
import simd

/// Diagnostic only. Geometry is lossless and each cell is published as a
/// complete GPU/native pair. No production save, actor or city replacement.
private final class V15CompleteUrbanGPUCell {
    struct Uniform{
        var matrix:simd_float4x4
        var origin:SIMD4<Float>
    }
    enum Invalid:Error{case allocation,budget,geometry}
    let road:V15IndexedRoadGPU?
    let compactRoad:V15FaceRoadGPU?
    let compactContext,compactFoundation:V15FlatLayerGPU?
    let context,foundation:MTLBuffer?
    let id:V8CellID
    let terrainRevision:String
    let contextTriangles,foundationTriangles,buildingTriangles,padTriangles:Int
    var triangles:Int{(road?.triangles ?? compactRoad?.receipt.triangles ?? 0)+contextTriangles+foundationTriangles}
    var bytes:Int{(road?.allocatedBytes ?? compactRoad?.allocatedBytes ?? 0) +
        V15MetalBufferCharge.bytes(context)+V15MetalBufferCharge.bytes(foundation) +
        (compactContext?.bytes ?? 0)+(compactFoundation?.bytes ?? 0)}

    init(cell:V15CompleteUrbanStreamCell,road:V15IndexedRoadGPU,device:MTLDevice,limit:Int)throws{
        id=cell.id;terrainRevision=cell.terrainRevision
        contextTriangles=cell.contextTriangles;foundationTriangles=cell.foundationTriangles
        buildingTriangles=cell.buildingTriangles;padTriangles=cell.padTriangles
        guard cell.context.count==contextTriangles*48,cell.foundation.count==foundationTriangles*48,
              buildingTriangles+padTriangles==foundationTriangles,limit>0 else{throw Invalid.geometry}
        guard road.triangles==cell.road.triangles else{throw Invalid.geometry}
        self.road=road;compactRoad=nil;compactContext=nil;compactFoundation=nil
        func upload(_ data:Data)throws->MTLBuffer?{
            if data.isEmpty{return nil}
            guard let result=data.withUnsafeBytes({p -> MTLBuffer? in
                guard let base=p.baseAddress else{return nil}
                return device.makeBuffer(bytes:base,length:p.count,options:.storageModeShared)
            }) else{throw Invalid.allocation}
            return result
        }
        context=try upload(cell.context)
        foundation=try upload(cell.foundation)
        guard bytes<=limit else{throw Invalid.budget}
    }

    init(native:V15CompleteUrbanNativeCell,road:V15FaceRoadGPU,
         context:V15FlatLayerGPU,foundation:V15FlatLayerGPU,limit:Int)throws{
        guard native.id==road.receipt.id,native.id==context.id,native.id==foundation.id,
              context.kind == .context,foundation.kind == .foundation,
              context.triangles==native.contextTriangles,foundation.triangles==native.foundationTriangles,
              road.receipt.triangles==native.roadTriangles,
              native.buildingTriangles+native.padTriangles==native.foundationTriangles else{throw Invalid.geometry}
        id=native.id;terrainRevision=native.terrainRevision
        contextTriangles=native.contextTriangles;foundationTriangles=native.foundationTriangles
        buildingTriangles=native.buildingTriangles;padTriangles=native.padTriangles
        self.road=nil;self.context=nil;self.foundation=nil
        compactRoad=road;compactContext=context;compactFoundation=foundation
        guard bytes<=limit else{throw Invalid.budget}
    }

    func draw(encoder:MTLRenderCommandEncoder,matrix:simd_float4x4,origin:SIMD4<Float>,
              flatPipeline:MTLRenderPipelineState){
        var u=Uniform(matrix:matrix,origin:origin)
        encoder.setRenderPipelineState(flatPipeline)
        encoder.setCullMode(.none)
        encoder.setVertexBytes(&u,length:MemoryLayout<Uniform>.stride,index:1)
        if let context,contextTriangles>0{
            encoder.setVertexBuffer(context,offset:0,index:0)
            encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:contextTriangles*3)
        }
        if let foundation,foundationTriangles>0{
            encoder.setVertexBuffer(foundation,offset:0,index:0)
            encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:foundationTriangles*3)
        }
        compactContext?.draw(encoder:encoder)
        compactFoundation?.draw(encoder:encoder)
        var translation=matrix_identity_float4x4
        translation.columns.3=SIMD4(origin.x,origin.y,origin.z,1)
        road?.draw(encoder:encoder,matrix:matrix*translation)
        compactRoad?.draw(encoder:encoder,matrix:matrix*translation)
    }
}

/// The compact readers are immutable. A single serial mailbox owns all
/// decoding and GPU staging. No partially prepared layer is published.
private final class V15CompleteUrbanCompactSource{
    let face:V15FaceRoadPack
    let flat:V15FlatLayerPack
    let budget:V15CombinedVisualBudget
    init(root:URL,complete:URL)throws{
        budget=try V15CombinedVisualBudget(root:root.appendingPathComponent("Budget"))
        face=try V15FaceRoadPack(root:root.appendingPathComponent("FaceRoads"),complete:complete,
            expectedComplete:V15CombinedVisualBudget.completeRevision,
            expectedCompact:V15CombinedVisualBudget.faceRevision)
        flat=try V15FlatLayerPack(root:root.appendingPathComponent("FlatLayers"),
            completeManifest:complete.appendingPathComponent("complete.json"),
            expectedRevision:V15CombinedVisualBudget.flatRevision)
        guard face.cellCount==81,flat.ids.count==81,Set(flat.ids)==Set(budget.cells.keys) else{
            throw V15CompleteUrbanGPUCell.Invalid.geometry
        }
    }
}
private struct V15CompleteUrbanPrepared {
    let gpu:V15CompleteUrbanGPUCell
    let contact:Data
    let ground:[NYCObstacle]
    let air:[NYCAirObstacle]
    let contactTriangles:Int
    var stagingBytes:Int{
        contact.count + ground.count*MemoryLayout<NYCObstacle>.stride +
            air.count*MemoryLayout<NYCAirObstacle>.stride
    }

    init(frozen:V15FrozenUrbanSource,terrainRevision:String,device:MTLDevice,
         color:MTLPixelFormat,depth:MTLPixelFormat,ticket:V15RoadStreamLedger.Load)throws{
        let id=ticket.key.cell
        guard let row=frozen.budget.cells[id],row.finalBytes==ticket.finalLimit,
              frozen.requestLimits[id]==ticket.reservation else{throw V15CompleteUrbanGPUCell.Invalid.budget}
        let road=try V15FaceRoadGPU(pack:frozen.face,id:id,device:device,color:color,depth:depth,
            limit:row.gpuBufferModel,deriveContact:true)
        guard let contact=road.takeDerivedContact() else{throw V15CompleteUrbanGPUCell.Invalid.geometry}
        let remaining=row.gpuBufferModel-road.allocatedBytes
        func stageContext()throws->V15FlatLayerGPU{
            let source=try frozen.flat.load(id,.context)
            return try V15FlatLayerGPU(layer:source,device:device,limit:remaining)
        }
        let context=try stageContext()
        // Native reconstruction needs the same verified foundation view.
        // Scope it to this closure so its CPU payload is not retained.
        func stageFoundation()throws->(V15FlatLayerGPU,V15CompleteUrbanNativeCell){
            let source=try frozen.flat.load(id,.foundation)
            let native=try frozen.native(id:id,receipt:road.receipt,contact:contact,foundation:source,
                contextTriangles:context.triangles)
            let gpu=try V15FlatLayerGPU(layer:source,device:device,limit:remaining-context.bytes)
            return (gpu,native)
        }
        let (foundation,native)=try stageFoundation()
        guard native.terrainRevision==terrainRevision else{throw V15CompleteUrbanGPUCell.Invalid.geometry}
        gpu=try V15CompleteUrbanGPUCell(native:native,road:road,context:context,foundation:foundation,
            limit:row.gpuBufferModel)
        self.contact=native.contact;contactTriangles=native.contactTriangles
        ground=native.boxes.map{NYCObstacle(x:$0.x,z:$0.z,halfX:$0.halfX,halfZ:$0.halfZ,yaw:$0.yaw)}
        air=native.air.map{NYCAirObstacle(x:$0.box.x,z:$0.box.z,halfX:$0.box.halfX,
            halfZ:$0.box.halfZ,yaw:$0.box.yaw,minY:$0.minY,maxY:$0.maxY)}
        guard contactTriangles>0,contact.count==contactTriangles*36,
              gpu.bytes+native.stagingBytes+stagingBytes-contact.count<=ticket.reservation else{
            throw V15CompleteUrbanGPUCell.Invalid.budget
        }
    }

    init(pack:V15CompleteUrbanPack,compact:V15CompleteUrbanCompactSource,
         terrainRevision:String,device:MTLDevice,color:MTLPixelFormat,depth:MTLPixelFormat,
         ticket:V15RoadStreamLedger.Load)throws{
        let id=ticket.key.cell
        guard let model=compact.budget.cells[id],model.finalBytes==ticket.finalLimit,
              model.requestBytes==ticket.reservation else{throw V15CompleteUrbanGPUCell.Invalid.budget}
        let road=try V15FaceRoadGPU(pack:compact.face,id:id,device:device,color:color,depth:depth,limit:model.gpuBufferModel)
        let receipt=road.receipt
        guard let native=try pack.loadCompactNative(id,roadRevision:receipt.sourceRoadRevision,
            contactRevision:receipt.sourceContactRevision,roadTriangles:receipt.triangles,
            contactTriangles:receipt.contactTriangles,pageCount:receipt.pageCount),
              native.terrainRevision==terrainRevision else{throw V15CompleteUrbanGPUCell.Invalid.geometry}
        // Decode and upload one compact layer at a time. Source-expanded
        // visual arrays have already left loadCompactNative's scope.
        func stage(_ kind:V15FlatLayer.Kind,remaining:Int)throws->V15FlatLayerGPU{
            let layer=try compact.flat.load(id,kind)
            guard remaining>=0,layer.renderBytes<=remaining else{throw V15CompleteUrbanGPUCell.Invalid.budget}
            return try V15FlatLayerGPU(layer:layer,device:device,limit:remaining)
        }
        let context=try stage(.context,remaining:model.gpuBufferModel-road.allocatedBytes)
        let foundation=try stage(.foundation,remaining:model.gpuBufferModel-road.allocatedBytes-context.bytes)
        gpu=try V15CompleteUrbanGPUCell(native:native,road:road,context:context,foundation:foundation,
                                        limit:model.gpuBufferModel)
        contact=native.contact;contactTriangles=native.contactTriangles
        ground=native.boxes.map{NYCObstacle(x:$0.x,z:$0.z,halfX:$0.halfX,halfZ:$0.halfZ,yaw:$0.yaw)}
        air=native.air.map{NYCAirObstacle(x:$0.box.x,z:$0.box.z,halfX:$0.box.halfX,
            halfZ:$0.box.halfZ,yaw:$0.box.yaw,minY:$0.minY,maxY:$0.maxY)}
        guard contactTriangles>0,contact.count==contactTriangles*36,
              gpu.bytes+native.stagingBytes+stagingBytes-contact.count<=ticket.reservation else{
            throw V15CompleteUrbanGPUCell.Invalid.budget
        }
    }

    init(pack:V15CompleteUrbanPack,terrainRevision:String,device:MTLDevice,color:MTLPixelFormat,
         depth:MTLPixelFormat,ticket:V15RoadStreamLedger.Load)throws{
        var decoded:V15CompleteUrbanStreamCell?
        let road=try V15IndexedRoadGPU(device:device,color:color,depth:depth,limit:ticket.finalLimit){accept in
            guard let cell=try pack.loadStreaming(ticket.key.cell,visit:accept),
                  cell.terrainRevision==terrainRevision else{
                throw V15CompleteUrbanGPUCell.Invalid.geometry
            }
            decoded=cell
            return cell.road.triangles
        }
        guard let cell=decoded,cell.id==ticket.key.cell,cell.requestModelBytes==ticket.reservation,
              cell.residentModelBytes==ticket.finalLimit else{throw V15CompleteUrbanGPUCell.Invalid.budget}
        gpu=try V15CompleteUrbanGPUCell(cell:cell,road:road,device:device,limit:ticket.finalLimit)
        contact=cell.contact;contactTriangles=cell.road.contactTriangles
        ground=cell.boxes.map{NYCObstacle(x:$0.x,z:$0.z,halfX:$0.halfX,halfZ:$0.halfZ,yaw:$0.yaw)}
        air=cell.air.map{NYCAirObstacle(x:$0.box.x,z:$0.box.z,halfX:$0.box.halfX,
            halfZ:$0.box.halfZ,yaw:$0.box.yaw,minY:$0.minY,maxY:$0.maxY)}
        guard contact.count==contactTriangles*36,contactTriangles>0,
              gpu.bytes+cell.remainingCPUBytes+stagingBytes-contact.count<=ticket.reservation else{
            throw V15CompleteUrbanGPUCell.Invalid.budget
        }
    }
}

private final class V15CompleteUrbanRenderer:NSObject,MTKViewDelegate{
    // Pin the verified complete pack, not a mutable latest download.
    static let revision="bb35e394a71106fbab149810c341e348379b21506b9f53230c355f8c8f5e763d"
    enum Invalid:Error{case device,pack,ownership,native,budget,frame,probe}
    struct Report {
        var status="Opening verified complete city"
        var generation=0
        var renderedGeneration=0
        var ready=false
        var cells=0
        var triangles=0
        var buildings=0
        var pads=0
        var contacts=0
        var gpuBytes=0
        var nativeBytes=0
        var chargedBytes=0
        var peakBytes=0
        var installs=0
        var releases=0
        var frames=0
        var loadingFrames=0
        var rejectedCenters=0
        var height=0.0
        var centerA="A"
        var centerB="B"
        var centerCount=0
        var currentCenter=""
        var compact=false
        var frozen=false
        var visitedCenters=0
        var heightMillimeters=0
    }
    private struct Resident{
        let gpu:V15CompleteUrbanGPUCell
        let nativeBytes:Int
        let contactTriangles:Int
        var bytes:Int{gpu.bytes+nativeBytes}
    }
    private struct Fence{
        let frame:UInt64
        let generation:Int
        let completeHalo:Bool
        let success:Bool
    }

    private let report:(Report)->Void
    private let owner=NSLock()
    private let inputLock=NSLock()
    private let fenceLock=NSLock()
    private let worker=V15RoadAsyncMailbox<V15CompleteUrbanPrepared>()
    private var target=0
    private var selected = -1
    private var state=Report()
    private var pack:V15CompleteUrbanPack?
    private var compact:V15CompleteUrbanCompactSource?
    private var frozen:V15FrozenUrbanSource?
    private let useCompact:Bool
    private let useFrozen:Bool
    private var visited=Set<V8CellID>()
    private var ledger:V15RoadStreamLedger?
    private var specs=[V8CellID:V15CompleteUrbanPack.RuntimeSpec]()
    private var resources=[UInt64:Resident]()
    private var centers=[V8CellID]()
    private var world:OpaquePointer?
    private var queue:MTLCommandQueue?
    private var depth:MTLDepthStencilState?
    private var flatPipeline:MTLRenderPipelineState?
    private var pendingFence:Fence?
    private var inFlight=false
    private var frame:UInt64=0
    private var failed=false
    private var observer:SIMD3<Double>?
    private var lastReport:Double=0

    init(useCompact:Bool,useFrozen:Bool,report:@escaping(Report)->Void){self.useCompact=useCompact;self.useFrozen=useFrozen;self.report=report}
    deinit{worker.close();if let world{nyc_world_destroy(world)}}

    func setTarget(_ n:Int){
        inputLock.lock();target=n;inputLock.unlock()
    }

    func close(){
        owner.lock();defer{owner.unlock()}
        worker.close();failed=true
    }

    private static func distance(_ a:V8CellID,_ b:V8CellID)->Int{
        abs(Int(a.x-b.x))+abs(Int(a.z-b.z))
    }

    private static func demand(_ center:V8CellID)->Set<V15RoadResourceKey>{
        var ids=Set<V15RoadResourceKey>()
        for z in -1...1{for x in -1...1{
            ids.insert(.init(cell:.init(x:center.x+Int32(x),z:center.z+Int32(z)),kind:.near))
        }}
        return ids
    }

    func configure(_ view:MTKView){
        owner.lock();defer{owner.unlock()}
        do{
            guard let device=MTLCreateSystemDefaultDevice(),let q=device.makeCommandQueue(),
                  let library=device.makeDefaultLibrary(),
                  let v=library.makeFunction(name:"nycV15GroundPilotVertex"),
                  let f=library.makeFunction(name:"nycV15GroundPilotFragment") else{throw Invalid.device}
            view.device=device;view.colorPixelFormat = .bgra8Unorm
            view.depthStencilPixelFormat = .depth32Float
            view.clearColor=MTLClearColor(red:0.55,green:0.66,blue:0.73,alpha:1)
            view.preferredFramesPerSecond=30
            let pd=MTLRenderPipelineDescriptor()
            pd.vertexFunction=v;pd.fragmentFunction=f
            pd.colorAttachments[0].pixelFormat=view.colorPixelFormat
            pd.depthAttachmentPixelFormat=view.depthStencilPixelFormat
            flatPipeline=try device.makeRenderPipelineState(descriptor:pd)
            let dd=MTLDepthStencilDescriptor()
            dd.depthCompareFunction = .less;dd.isDepthWriteEnabled=true
            guard let ds=device.makeDepthStencilState(descriptor:dd) else{throw Invalid.device}
            depth=ds;queue=q
            let root=Bundle.main.bundleURL.appendingPathComponent("NativeWorld/V15CompleteUrban",isDirectory:true)
            let p:V15CompleteUrbanPack?
            if useFrozen{
                let resources=Bundle.main.bundleURL.appendingPathComponent("NativeWorld/V15FrozenUrban",isDirectory:true)
                let staging=Bundle.main.bundleURL.appendingPathComponent("NativeWorld/V15FrozenStaging",isDirectory:true)
                let raw=try V15CombinedVisualBudget.read(staging.appendingPathComponent("receipt.json"),limit:8*1024*1024)
                let pin=try V15CombinedVisualBudget.read(staging.appendingPathComponent("receipt.sha256"),limit:128)
                guard let digest=String(data:pin,encoding:.utf8) else{throw Invalid.pack}
                frozen=try V15FrozenUrbanSource(root:resources,stagingData:raw,
                    stagingRevision:digest.trimmingCharacters(in:.whitespacesAndNewlines))
                p=nil
            }else{
                p=try V15CompleteUrbanPack(root:root,expectedRevision:Self.revision)
                if useCompact{
                    let compactRoot=Bundle.main.bundleURL.appendingPathComponent("NativeWorld/V15CompactUrban",isDirectory:true)
                    compact=try V15CompleteUrbanCompactSource(root:compactRoot,complete:root)
                }
            }
            var catalog=[V15RoadResourceKey:V15RoadResourceSpec]()
            let ids=frozen.map{Array($0.rows.keys)} ?? p?.admittedIDs ?? []
            for id in ids{
                let spec:V15CompleteUrbanPack.RuntimeSpec
                if let frozen{
                    guard let row=frozen.budget.cells[id],let identity=frozen.rows[id],let request=frozen.requestLimits[id] else{throw Invalid.pack}
                    spec = .init(residentLimit:row.finalBytes,requestLimit:request,terrainRevision:identity.terrainSHA256)
                }else if let compact{
                    guard let row=compact.budget.cells[id],let revision=p?.terrainIdentity(id) else{throw Invalid.pack}
                    spec = .init(residentLimit:row.finalBytes,requestLimit:row.requestBytes,terrainRevision:revision)
                }else{
                    guard let value=p?.runtimeSpec(id) else{continue}
                    spec=value
                }
                specs[id]=spec
                catalog[.init(cell:id,kind:.near)] = .init(finalLimit:spec.residentLimit,
                    staging:spec.requestLimit-spec.residentLimit)
            }
            let origin=V8CellID(x:0,z:0)
            var candidates=[V8CellID]()
            for z in Int32(-3)...3{for x in Int32(-3)...3{
                let id=V8CellID(x:x,z:z)
                if p?.modeledHaloReady(id)==true && Self.demand(id).allSatisfy({catalog[$0] != nil}){
                    candidates.append(id)
                }
            }}
            candidates.sort{
                let a=Self.distance($0,origin),b=Self.distance($1,origin)
                return a==b ? ($0.x==$1.x ? $0.z<$1.z:$0.x<$1.x):a<b
            }
            if let frozen{
                guard catalog.count==81 else{throw Invalid.pack}
                candidates=frozen.budget.route
                centers=candidates
            }else if let compact{
                guard catalog.count==81 else{throw Invalid.pack}
                candidates=compact.budget.route
                centers=candidates
            }else{
                guard let a=candidates.first,
                      let b=candidates.dropFirst().min(by:{Self.distance($0,a)<Self.distance($1,a)}) else{throw Invalid.pack}
                centers=[a,b]
            }
            guard let a=centers.first,centers.count>=2,
                  let l=V15RoadStreamLedger(budget:p?.residentBudgetBytes ?? V15CombinedVisualBudget.globalLimit,catalog:catalog),
                  let w=nyc_world_create() else{throw Invalid.pack}
            let b=centers[1]
            pack=p;ledger=l;world=w
            state.centerA="\(a.x), \(a.z)";state.centerB="\(b.x), \(b.z)"
            state.rejectedCenters=49-candidates.count
            state.centerCount=centers.count;state.compact=useCompact || useFrozen;state.frozen=useFrozen
            state.status="Preparing complete urban halo"
        }catch{stop(error)}
        publish(force:true)
    }

    private func stop(_ error:Error){
        failed=true;state.ready=false;state.status="Complete city error: "+String(describing:error)
    }

    private func publish(force:Bool=false){
        let now=ProcessInfo.processInfo.systemUptime
        guard force || now-lastReport>=0.15 else{return}
        lastReport=now
        let value=state
        DispatchQueue.main.async{[report] in report(value)}
    }

    private func select(_ index:Int,_ l:inout V15RoadStreamLedger){
        guard centers.indices.contains(index),selected != index else{return}
        selected=index;observer=nil;state.generation+=1
        state.currentCenter="\(centers[index].x),\(centers[index].z)"
        state.ready=false;state.status="Preparing complete urban halo"
        let required=Self.demand(centers[index])
        let missing=Set(required.filter{specs[$0.cell]==nil}.map(\.cell))
        l.reconcile(.init(required:required,optional:[],missing:missing,valid:required.count==9))
    }

    private func prepare(_ ticket:V15RoadStreamLedger.Load,device:MTLDevice,view:MTKView)throws{
        guard let spec=specs[ticket.key.cell] else{throw Invalid.pack}
        let color=view.colorPixelFormat,depth=view.depthStencilPixelFormat
        let source=compact,archive=frozen,original=pack
        guard worker.begin(token:ticket.token,work:{
            if let archive{
                return try V15CompleteUrbanPrepared(frozen:archive,terrainRevision:spec.terrainRevision,
                    device:device,color:color,depth:depth,ticket:ticket)
            }
            guard let pack=original else{throw Invalid.pack}
            if let source{
                return try V15CompleteUrbanPrepared(pack:pack,compact:source,terrainRevision:spec.terrainRevision,
                    device:device,color:color,depth:depth,ticket:ticket)
            }
            return try V15CompleteUrbanPrepared(pack:pack,terrainRevision:spec.terrainRevision,
                device:device,color:color,depth:depth,ticket:ticket)
        }) else{throw Invalid.ownership}
    }

    private func install(_ value:V15CompleteUrbanPrepared,ticket:V15RoadStreamLedger.Load)throws->Resident{
        guard let world,value.gpu.id==ticket.key.cell,
              MemoryLayout<NYCGroundTriangle>.stride==36,
              MemoryLayout<NYCObstacle>.stride==20,MemoryLayout<NYCAirObstacle>.stride==28 else{throw Invalid.native}
        let id=ticket.key.cell
        guard nyc_world_physics_memory(world,id.x,id.z).present==0 else{throw Invalid.ownership}
        let p=UnsafeMutablePointer<NYCGroundTriangle>.allocate(capacity:value.contactTriangles)
        defer{p.deallocate()}
        value.contact.withUnsafeBytes{raw in
            UnsafeMutableRawPointer(p).copyMemory(from:raw.baseAddress!,byteCount:raw.count)
        }
        let result=value.ground.withUnsafeBufferPointer{g in
            value.air.withUnsafeBufferPointer{a in
                nyc_world_set_complete_physics_cell(world,id.x,id.z,g.baseAddress,UInt32(g.count),
                    p,UInt32(value.contactTriangles),a.baseAddress,UInt32(a.count),1)
            }
        }
        guard result != 0 else{throw Invalid.native}
        var retain=false
        defer{if !retain{nyc_world_remove_physics_cell(world,id.x,id.z)}}
        let r=nyc_world_physics_memory(world,id.x,id.z)
        let actual=Int(r.groundBytes+r.binBytes+r.obstacleBytes+r.airBytes+r.cellBytes)
        let final=value.gpu.bytes+actual
        guard r.present != 0,r.groundCount==UInt32(value.contactTriangles),actual>0,
              final<=ticket.finalLimit,
              final+value.stagingBytes+value.contact.count<=ticket.reservation else{throw Invalid.budget}
        retain=true
        return .init(gpu:value.gpu,nativeBytes:actual,contactTriangles:value.contactTriangles)
    }

    private func consume(_ l:inout V15RoadStreamLedger)throws{
        guard let ticket=l.pending else{return}
        var result=worker.take()
        guard result != nil else{return}
        guard result!.token==ticket.token else{throw Invalid.ownership}
        guard l.demand.valid,l.demand.required.contains(ticket.key) else{
            result=nil
            guard l.fail(ticket) else{throw Invalid.ownership}
            return
        }
        do{
            let resource=try install(result!.result.get(),ticket:ticket)
            // CPU preparation data is dropped before final admission.
            result=nil
            guard l.complete(ticket,actualBytes:resource.bytes) else{
                if let world{nyc_world_remove_physics_cell(world,ticket.key.cell.x,ticket.key.cell.z)}
                throw Invalid.ownership
            }
            resources[ticket.token]=resource
            state.installs+=1
        }catch{
            result=nil;_ = l.fail(ticket)
            throw error
        }
    }

    private func release(_ l:inout V15RoadStreamLedger)throws{
        guard let world else{throw Invalid.native}
        for allocation in l.releasable{
            guard let value=resources.removeValue(forKey:allocation.token) else{throw Invalid.ownership}
            let id=value.gpu.id
            nyc_world_remove_physics_cell(world,id.x,id.z)
            guard nyc_world_physics_memory(world,id.x,id.z).present==0 else{throw Invalid.native}
            // value is scoped to this iteration, which ends before new
            // preparation begins. Metal fence is already acknowledged.
            guard l.acknowledgeRelease(allocation.token) else{throw Invalid.ownership}
            state.releases+=1
        }
    }

    private func takeFence(_ l:inout V15RoadStreamLedger)throws{
        fenceLock.lock();let receipt=pendingFence;pendingFence=nil;fenceLock.unlock()
        guard let receipt else{return}
        inFlight=false
        guard receipt.success,l.finish(frame:receipt.frame) else{throw Invalid.frame}
        state.frames+=1
        if !receipt.completeHalo{state.loadingFrames+=1}
        if receipt.completeHalo && receipt.generation==state.generation && l.ready{
            state.renderedGeneration=receipt.generation;state.ready=true
            if centers.indices.contains(selected){visited.insert(centers[selected]);state.visitedCenters=visited.count}
        }
    }

    private func probe(_ l:V15RoadStreamLedger)throws{
        guard l.ready,observer==nil,let world,centers.indices.contains(selected) else{return}
        let center=centers[selected]
        let local=(stride(from:5,to:60,by:2)).flatMap{x in
            stride(from:5,to:60,by:2).map{z in SIMD2(Double(x),Double(z))}
        }.sorted{a,b in
            let aa=(a.x-32)*(a.x-32)+(a.y-32)*(a.y-32)
            let bb=(b.x-32)*(b.x-32)+(b.y-32)*(b.y-32)
            return aa<bb
        }
        for p in local{
            let x=Double(center.x)*64+p.x,z=Double(center.z)*64+p.y
            guard nyc_world_probe_drive(world,x,z).ready != 0 else{continue}
            var height=0.0
            if nyc_world_actor_ground(world,x,z,&height)==2,height.isFinite{
                observer=SIMD3(x,height,z);state.height=height;state.heightMillimeters=Int((height*1000).rounded())
                return
            }
        }
        throw Invalid.probe
    }

    private func update(_ l:V15RoadStreamLedger){
        let active=l.active.values.compactMap{resources[$0.token]}
        state.cells=active.count;state.triangles=active.reduce(0){$0+$1.gpu.triangles}
        state.buildings=active.reduce(0){$0+$1.gpu.buildingTriangles}
        state.pads=active.reduce(0){$0+$1.gpu.padTriangles}
        state.contacts=active.reduce(0){$0+$1.contactTriangles}
        state.gpuBytes=resources.values.reduce(0){$0+$1.gpu.bytes}
        state.nativeBytes=resources.values.reduce(0){$0+$1.nativeBytes}
        state.chargedBytes=l.charged;state.peakBytes=max(state.peakBytes,l.charged)
        state.ready=l.ready && state.renderedGeneration==state.generation && observer != nil
        state.status=state.ready ? "Complete urban halo rendered":
            l.ready ? "Waiting for complete Metal frame":
            l.pending != nil ? "Preparing complete urban halo":
            "Waiting for admission budget"
    }

    private func camera(aspect:Float)->simd_float4x4{
        let eye=SIMD3<Float>(0,5,8),target=SIMD3<Float>(0,1,-14)
        let z=simd_normalize(eye-target)
        let x=simd_normalize(simd_cross(SIMD3<Float>(0,1,0),z))
        let y=simd_cross(z,x)
        let view=simd_float4x4(columns:(SIMD4(x.x,y.x,z.x,0),SIMD4(x.y,y.y,z.y,0),
            SIMD4(x.z,y.z,z.z,0),SIMD4(-simd_dot(x,eye),-simd_dot(y,eye),-simd_dot(z,eye),1)))
        let sy=1/tan(Float.pi/6),sx=sy/max(0.1,aspect),near:Float=0.1,far:Float=350
        let projection=simd_float4x4(columns:(SIMD4(sx,0,0,0),SIMD4(0,sy,0,0),
            SIMD4(0,0,far/(near-far),-1),SIMD4(0,0,near*far/(near-far),0)))
        return projection*view
    }

    private func render(_ view:MTKView,_ l:inout V15RoadStreamLedger)throws{
        guard !inFlight,let queue,let depth,let flatPipeline,
              let pass=view.currentRenderPassDescriptor,let drawable=view.currentDrawable,
              let command=queue.makeCommandBuffer(),let encoder=command.makeRenderCommandEncoder(descriptor:pass) else{return}
        guard centers.indices.contains(selected) else{encoder.endEncoding();return}
        let center=centers[selected]
        let position=observer ?? SIMD3(Double(center.x)*64+32,0,Double(center.z)*64+32)
        let m=camera(aspect:Float(max(1,view.drawableSize.width)/max(1,view.drawableSize.height)))
        encoder.setDepthStencilState(depth)
        var tokens=Set<UInt64>()
        for a in l.drawables{
            guard let cell=resources[a.token] else{encoder.endEncoding();throw Invalid.ownership}
            let id=cell.gpu.id
            let origin=SIMD4(Float(Double(id.x)*64-position.x),Float(-position.y),
                             Float(Double(id.z)*64-position.z),0)
            cell.gpu.draw(encoder:encoder,matrix:m,origin:origin,flatPipeline:flatPipeline)
            tokens.insert(a.token)
        }
        encoder.endEncoding()
        guard frame<UInt64.max else{throw Invalid.frame}
        frame+=1
        guard l.submit(frame:frame,tokens:tokens) else{throw Invalid.ownership}
        let f=frame,g=state.generation
        let complete=l.ready && tokens.count==9 && observer != nil
        inFlight=true
        command.present(drawable)
        command.addCompletedHandler{[weak self] buffer in
            guard let self else{return}
            let receipt=Fence(frame:f,generation:g,completeHalo:complete,success:buffer.status == .completed)
            self.fenceLock.lock();self.pendingFence=receipt;self.fenceLock.unlock()
        }
        command.commit()
    }

    func draw(in view:MTKView){
        guard owner.try() else{return}
        defer{owner.unlock()}
        guard !failed,var l=ledger,let device=view.device else{publish();return}
        inputLock.lock();let desired=target;inputLock.unlock()
        do{
            select(desired,&l)
            try takeFence(&l)
            try release(&l)
            try consume(&l)
            if let ticket=l.begin(){try prepare(ticket,device:device,view:view)}
            try probe(l)
            try render(view,&l)
            update(l)
            ledger=l
            publish()
        }catch{
            ledger=l;stop(error);publish(force:true)
        }
    }

    func mtkView(_ view:MTKView,drawableSizeWillChange size:CGSize){}
}

private final class V15CompleteUrbanModel:ObservableObject{
    @Published var report=V15CompleteUrbanRenderer.Report()
    @Published var target=0
}
private struct V15CompleteUrbanMetalView:UIViewRepresentable{
    @ObservedObject var model:V15CompleteUrbanModel
    let useCompact:Bool
    let useFrozen:Bool
    func makeCoordinator()->V15CompleteUrbanRenderer{
        V15CompleteUrbanRenderer(useCompact:useCompact,useFrozen:useFrozen){[weak model] report in model?.report=report}
    }
    func makeUIView(context:Context)->MTKView{
        let view=MTKView();context.coordinator.configure(view)
        view.delegate=context.coordinator;return view
    }
    func updateUIView(_ view:MTKView,context:Context){context.coordinator.setTarget(model.target)}
    static func dismantleUIView(_ view:MTKView,coordinator:V15CompleteUrbanRenderer){
        view.isPaused=true;view.delegate=nil;coordinator.close()
    }
}

struct V15CompleteUrbanScreen:View{
    @StateObject private var model=V15CompleteUrbanModel()
    var useCompact:Bool=false
    var useFrozen:Bool=false
    private func metric(_ name:String,_ value:Int,_ key:String)->some View{
        HStack{Text(name);Spacer();Text(value.formatted()).monospacedDigit()}
            .accessibilityElement(children:.ignore)
            .accessibilityLabel(name).accessibilityValue(String(value))
            .accessibilityIdentifier("v15-complete-"+key)
    }
    var body:some View{
        let r=model.report
        ZStack(alignment:.topLeading){
            V15CompleteUrbanMetalView(model:model,useCompact:useCompact,useFrozen:useFrozen).ignoresSafeArea()
            VStack(alignment:.leading,spacing:5){
                Text(r.frozen ? "V15 · Frozen urban lab":r.compact ? "V15 · Compact urban lab":"V15 · Recovered urban lab").font(.headline)
                Text(r.status).accessibilityIdentifier("v15-complete-status")
                Text("Diagnostic · no production activation").font(.caption2)
                metric("Generation",r.generation,"generation")
                metric("Rendered generation",r.renderedGeneration,"rendered")
                metric("Complete cells",r.cells,"cells")
                metric("Visual triangles",r.triangles,"triangles")
                metric("Building triangles",r.buildings,"buildings")
                metric("Foundation triangles",r.pads,"pads")
                metric("Contact triangles",r.contacts,"contacts")
                metric("GPU charged buffer bytes",r.gpuBytes,"gpu")
                metric("Native allocation bytes",r.nativeBytes,"native")
                metric("Charged peak bytes",r.peakBytes,"peak")
                metric("Install count",r.installs,"installs")
                metric("Release count",r.releases,"releases")
                metric("Completed frames",r.frames,"frames")
                metric("Loading frames",r.loadingFrames,"loading-frames")
                if useFrozen{
                    metric("Verified centers",r.visitedCenters,"visited")
                    metric("Ground elevation (mm)",r.heightMillimeters,"height-mm")
                }
                if useCompact || useFrozen{
                    Text(r.currentCenter).accessibilityIdentifier("v15-compact-center")
                    HStack{
                        Button("Previous"){model.target=max(0,model.target-1)}
                            .accessibilityIdentifier("v15-compact-previous")
                        Button("Next"){model.target=min(max(0,r.centerCount-1),model.target+1)}
                            .accessibilityIdentifier("v15-compact-next")
                        Button("Last"){model.target=max(0,r.centerCount-1)}
                            .accessibilityIdentifier("v15-compact-last")
                    }.buttonStyle(.bordered).disabled(!r.ready)
                }else{
                    HStack{
                        Button("A · "+r.centerA){model.target=0}.accessibilityIdentifier("v15-complete-a")
                        Button("B · "+r.centerB){model.target=1}.accessibilityIdentifier("v15-complete-b")
                    }.buttonStyle(.bordered)
                }
            }
            .font(.caption2).padding(12).frame(width:264)
            .background(.ultraThinMaterial,in:RoundedRectangle(cornerRadius:12))
            .padding()
        }
    }
}
