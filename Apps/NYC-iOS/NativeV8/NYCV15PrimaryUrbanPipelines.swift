import Foundation
import Metal

/// Adapter for the existing primary renderer's HDR and material pipeline.
/// Unlike the simple diagnostic shader, this uses original camera uniforms,
/// face-normal fallback, UV validity, legacy RGB, and the shared material
/// fragment. The caller must bind the same environment, shadow, road
/// textures, material context and frame ledger as an expanded world draw.
/// Not a new owner of simulation or cell residency.
final class V15PrimaryUrbanPipelines{
    enum Invalid:Error{case pipeline,material,allocation,budget,identity}
    private let road,rawFlat,flat16,flat32:MTLRenderPipelineState
    private let shadowRoad,shadowRaw,shadow16,shadow32:MTLRenderPipelineState
    let materialTable:MTLBuffer
    let materialCount:Int
    private let materialDescriptors:[V11MaterialDescriptor]
    var tableBytes:Int{V15MetalBufferCharge.bytes(materialTable)}

    init(device:MTLDevice,library:MTLLibrary,depth:MTLPixelFormat,
         materials:[V11MaterialDescriptor],reserve:(Int)->(() -> Void)?)throws{
        guard !materials.isEmpty,materials.count<=65536,materials.allSatisfy(\.valid) else{throw Invalid.material}
        func pipeline(_ vertex:String,_ fragment:String)throws->MTLRenderPipelineState{
            guard let v=library.makeFunction(name:vertex),let f=library.makeFunction(name:fragment) else{throw Invalid.pipeline}
            let d=MTLRenderPipelineDescriptor()
            d.vertexFunction=v;d.fragmentFunction=f
            d.colorAttachments[0].pixelFormat = .rgba16Float
            d.depthAttachmentPixelFormat=depth
            return try device.makeRenderPipelineState(descriptor:d)
        }
        road=try pipeline("nycV15PrimaryRoadVertex","nycV11MaterialFragment")
        rawFlat=try pipeline("nycV8StaticVertex","nycV8StaticFragment")
        flat16=try pipeline("nycV15PrimaryFlat16Vertex","nycV8StaticFragment")
        flat32=try pipeline("nycV15PrimaryFlat32Vertex","nycV8StaticFragment")
        func shadowPipeline(_ vertex:String)throws->MTLRenderPipelineState{
            guard let v=library.makeFunction(name:vertex) else{throw Invalid.pipeline}
            let d=MTLRenderPipelineDescriptor()
            d.vertexFunction=v;d.depthAttachmentPixelFormat = .depth32Float
            return try device.makeRenderPipelineState(descriptor:d)
        }
        shadowRoad=try shadowPipeline("nycV15PrimaryRoadShadow")
        shadowRaw=try shadowPipeline("nycV9StaticShadow")
        shadow16=try shadowPipeline("nycV15PrimaryFlat16Shadow")
        shadow32=try shadowPipeline("nycV15PrimaryFlat32Shadow")
        let bytes=materials.count*V11MaterialGPU.vectorsPerMaterial*16
        guard let finish=reserve(bytes*2) else{throw Invalid.budget}
        defer{finish()}
        let values=materials.flatMap(V11MaterialGPU.encode)
        guard values.count==materials.count*V11MaterialGPU.vectorsPerMaterial,
              let buffer=values.withUnsafeBufferPointer({p -> MTLBuffer? in
                  guard let base=p.baseAddress else{return nil}
                  return device.makeBuffer(bytes:base,length:bytes,options:.storageModeShared)
              }) else{throw Invalid.allocation}
        materialTable=buffer;materialCount=materials.count;materialDescriptors=materials
    }
    private func uniforms(_ encoder:MTLRenderCommandEncoder,id:V8CellID,
                          params:SIMD4<Float>,mode:SIMD4<Float>){
        var p=params,m=mode,o=SIMD2<Float>(Float(id.x)*64,Float(id.z)*64)
        encoder.setCullMode(.none)
        encoder.setVertexBytes(&p,length:16,index:1)
        encoder.setVertexBytes(&o,length:8,index:2)
        encoder.setVertexBytes(&m,length:16,index:3)
    }
    /// Only verified, already-resident pages are accepted. The source
    /// material table must belong to the same pinned complete manifest.
    func drawRoad(_ geometry:V15FaceRoadGPU,encoder:MTLRenderCommandEncoder,
                  params:SIMD4<Float>,mode:SIMD4<Float>)throws->Int{
        try drawRoadPages(geometry.pages,id:geometry.receipt.id,triangles:geometry.receipt.triangles,
                          pageCount:geometry.receipt.pageCount,encoder:encoder,params:params,mode:mode)
    }
    /// A regional visual candidate uses exactly the same material table,
    /// HDR shader, environment bindings, and source per-face attributes.
    /// This overload does not alter simulation or authorize a live cell.
    func drawRegionalRoad(_ geometry:V15RegionalFaceGPU,encoder:MTLRenderCommandEncoder,
                          params:SIMD4<Float>,mode:SIMD4<Float>)throws->Int{
        guard geometry.materials==materialDescriptors else{throw Invalid.material}
        return try drawRoadPages(geometry.pages,id:geometry.id,triangles:geometry.receipt.triangles,
            pageCount:geometry.receipt.pageCount,encoder:encoder,params:params,mode:mode)
    }
    private func drawRoadPages(_ pages:[V15FaceRoadGPU.Page],id:V8CellID,triangles:Int,pageCount:Int,
                               encoder:MTLRenderCommandEncoder,params:SIMD4<Float>,mode:SIMD4<Float>)throws->Int{
        guard pageCount==pages.count,!pages.isEmpty,
              pages.reduce(0,{$0+$1.triangles})==triangles else{throw Invalid.identity}
        guard pages.allSatisfy({p in
            p.triangles>0 && p.vertices.length>0 && p.vertices.length%20==0 &&
                p.indices.length==p.triangles*6 && p.materials.length==p.triangles*2 &&
                p.faces.length==p.triangles*8
        }) else{throw Invalid.identity}
        encoder.setRenderPipelineState(road)
        uniforms(encoder,id:id,params:params,mode:mode)
        encoder.setFragmentBuffer(materialTable,offset:0,index:8)
        for p in pages{
            encoder.setVertexBuffer(p.vertices,offset:0,index:0)
            encoder.setVertexBuffer(p.indices,offset:0,index:4)
            encoder.setVertexBuffer(p.materials,offset:0,index:5)
            encoder.setVertexBuffer(p.faces,offset:0,index:6)
            encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:p.triangles*3)
        }
        return triangles
    }
    /// Visual-only road paint. The final receipt gives a 12 mm clearance;
    /// no extra shader bias, terrain changes or shadow caster is introduced.
    func drawPaint(_ buffer:MTLBuffer,cell:V8CellID,triangles:Int,
                   encoder:MTLRenderCommandEncoder,params:SIMD4<Float>,mode:SIMD4<Float>)throws{
        guard (1...64000).contains(triangles),buffer.length==triangles*48 else{throw Invalid.identity}
        encoder.setRenderPipelineState(rawFlat)
        uniforms(encoder,id:cell,params:params,mode:mode)
        encoder.setVertexBuffer(buffer,offset:0,index:0)
        encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:triangles*3)
    }
    func drawStreetShadow(_ buffer:MTLBuffer,cell:V8CellID,triangles:Int,
                          encoder:MTLRenderCommandEncoder,params:SIMD4<Float>,environment:V9Environment)throws{
        guard (1...64000).contains(triangles),buffer.length==triangles*48 else{throw Invalid.identity}
        encoder.setRenderPipelineState(shadowRaw)
        shadowUniforms(encoder,id:cell,params:params,environment:environment)
        encoder.setVertexBuffer(buffer,offset:0,index:0)
        encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:triangles*3)
    }
    private func ranges(_ geometry:V15FlatLayerGPU,_ selected:[V15PrimaryOwnership.Span]?)throws->[V15PrimaryOwnership.Span]{
        let spans=selected ?? (geometry.triangles>0 ? [.init(first:0,count:geometry.triangles)]:[])
        _=try V15PrimaryOwnership.count(spans,limit:geometry.triangles)
        if geometry.triangles==0{
            guard geometry.vertices==nil,geometry.indices==nil else{throw Invalid.identity}
        }else{
            guard let vertices=geometry.vertices,vertices.length>0,vertices.length%16==0 else{throw Invalid.identity}
            switch geometry.mode{
            case .raw:
                guard geometry.indices==nil,vertices.length==geometry.triangles*48 else{throw Invalid.identity}
            case .index16,.index32:
                guard let indices=geometry.indices,
                      indices.length==geometry.triangles*3*Int(geometry.mode.rawValue) else{throw Invalid.identity}
            }
        }
        return spans
    }
    /// Submissions use original triangle ordinals in the already verified
    /// flat buffer. Pad-only spans exclude diagnostic box faces while
    /// preserving source procedural massing as the building owner.
    func drawFlat(_ geometry:V15FlatLayerGPU,encoder:MTLRenderCommandEncoder,
                  params:SIMD4<Float>,mode:SIMD4<Float>,
                  selected:[V15PrimaryOwnership.Span]?=nil)throws->Int{
        let spans=try ranges(geometry,selected)
        guard !spans.isEmpty,let vertices=geometry.vertices else{return 0}
        switch geometry.mode{
        case .raw:encoder.setRenderPipelineState(rawFlat)
        case .index16,.index32:
            encoder.setRenderPipelineState(geometry.mode == .index16 ? flat16:flat32)
            encoder.setVertexBuffer(geometry.indices,offset:0,index:4)
        }
        uniforms(encoder,id:geometry.id,params:params,mode:mode)
        encoder.setVertexBuffer(vertices,offset:0,index:0)
        var triangles=0
        for r in spans{
            // vertex_id includes vertexStart, maintaining primitive-corner
            // identity and the original face-normal calculation.
            encoder.drawPrimitives(type:.triangle,vertexStart:r.first*3,vertexCount:r.count*3)
            triangles+=r.count
        }
        return triangles
    }
    private func shadowUniforms(_ encoder:MTLRenderCommandEncoder,id:V8CellID,
                                params:SIMD4<Float>,environment:V9Environment){
        var p=params,e=environment,o=SIMD2<Float>(Float(id.x)*64,Float(id.z)*64)
        encoder.setCullMode(.none)
        encoder.setVertexBytes(&p,length:16,index:1)
        encoder.setVertexBytes(&o,length:8,index:2)
        encoder.setVertexBytes(&e,length:MemoryLayout<V9Environment>.stride,index:6)
    }
    /// The production directional-shadow projection consumes the same
    /// immutable compact vertices and indices as the color pass.
    func drawRoadShadow(_ geometry:V15FaceRoadGPU,encoder:MTLRenderCommandEncoder,
                        params:SIMD4<Float>,environment:V9Environment)throws->Int{
        try drawRoadShadowPages(geometry.pages,id:geometry.receipt.id,triangles:geometry.receipt.triangles,
            pageCount:geometry.receipt.pageCount,encoder:encoder,params:params,environment:environment)
    }
    func drawRegionalRoadShadow(_ geometry:V15RegionalFaceGPU,encoder:MTLRenderCommandEncoder,
                                params:SIMD4<Float>,environment:V9Environment)throws->Int{
        guard geometry.materials==materialDescriptors else{throw Invalid.material}
        return try drawRoadShadowPages(geometry.pages,id:geometry.id,triangles:geometry.receipt.triangles,
            pageCount:geometry.receipt.pageCount,encoder:encoder,params:params,environment:environment)
    }
    private func drawRoadShadowPages(_ pages:[V15FaceRoadGPU.Page],id:V8CellID,triangles:Int,pageCount:Int,
                                     encoder:MTLRenderCommandEncoder,params:SIMD4<Float>,
                                     environment:V9Environment)throws->Int{
        guard pageCount==pages.count,!pages.isEmpty,
              pages.reduce(0,{$0+$1.triangles})==triangles,
              pages.allSatisfy({p in p.triangles>0 && p.indices.length==p.triangles*6 &&
                p.vertices.length>0 && p.vertices.length%20==0}) else{throw Invalid.identity}
        encoder.setRenderPipelineState(shadowRoad)
        shadowUniforms(encoder,id:id,params:params,environment:environment)
        for p in pages{
            encoder.setVertexBuffer(p.vertices,offset:0,index:0)
            encoder.setVertexBuffer(p.indices,offset:0,index:4)
            encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:p.triangles*3)
        }
        return triangles
    }
    func drawFlatShadow(_ geometry:V15FlatLayerGPU,encoder:MTLRenderCommandEncoder,
                        params:SIMD4<Float>,environment:V9Environment,
                        selected:[V15PrimaryOwnership.Span]?=nil)throws->Int{
        let spans=try ranges(geometry,selected)
        guard !spans.isEmpty,let vertices=geometry.vertices else{return 0}
        switch geometry.mode{
        case .raw:encoder.setRenderPipelineState(shadowRaw)
        case .index16,.index32:
            encoder.setRenderPipelineState(geometry.mode == .index16 ? shadow16:shadow32)
            encoder.setVertexBuffer(geometry.indices,offset:0,index:4)
        }
        shadowUniforms(encoder,id:geometry.id,params:params,environment:environment)
        encoder.setVertexBuffer(vertices,offset:0,index:0)
        var triangles=0
        for r in spans{
            encoder.drawPrimitives(type:.triangle,vertexStart:r.first*3,vertexCount:r.count*3)
            triangles+=r.count
        }
        return triangles
    }
}

/// Fixed nine-cell review inside the primary renderer. The native world is
/// private so incomplete surroundings cannot mutate city saves or simulation.
final class V15PrimarySurfaceReview {
    static let expandedEnabled = ProcessInfo.processInfo.arguments.contains("--nyc-v15-primary-expanded")
    static let enabled = expandedEnabled || ProcessInfo.processInfo.arguments.contains("--nyc-v15-primary-surface")
    typealias Failure = V15PrimaryUrbanPipelines.Invalid
    private struct Resident {
        let road: V15FaceRoadGPU
        let context, foundation: V15FlatLayerGPU
        let visual: V15PrimaryOwnership.Surface
        let paint,street: MTLBuffer?
        let paintTriangles,streetTriangles:Int
        let trees:V15PrimaryTreeGPU.Batch?
        let bytes:Int
        let lampProps:Set<UInt32>
    }
    private struct Presentation{
        let buildings:MTLBuffer
        let count:Int
        let lamps:V15PrimaryLampPool?
    }
    private var cells: [Resident]
    private let pipeline: V15PrimaryUrbanPipelines
    private let world: OpaquePointer
    private let treeGPU:V15PrimaryTreeGPU?
    private var lamps:V15PrimaryLampPool?
    private(set) var buildings: MTLBuffer
    private(set) var count: Int
    private let loader:(OpaquePointer,V8CellID,Int)throws->Resident
    private let present:([Resident],Int)throws->Presentation
    private let reserveTransition:(Int)->(() -> Void)?
    private let costs:[V8CellID:V15PrimaryHaloPlan.Cost]
    private let qualified:Set<V8CellID>
    private let sharedBytes:Int
    private let streaming:Bool
    private let expandedSource:V15ExpandedRuntimeSource?
    private let domain:Set<V8CellID>?
    private(set) var activeCenter=V8CellID(x:0,z:0)
    private(set) var transitions=0
    private(set) var heldTransitions=0
    private(set) var streamStatus="fixed"
    private var retryTarget:V8CellID?
    private var retryAfter:Double=0
    private var elapsed:Double=0
    private var accumulator = 0.0
    private final class StagingWorld{
        let pointer:OpaquePointer
        init()throws{
            guard let p=nyc_world_create() else{throw Failure.allocation}
            pointer=p
        }
        deinit{nyc_world_destroy(pointer)}
    }
    private struct Prepared{
        let plan:V15PrimaryHaloPlan
        let staging:StagingWorld
        let cells:[Resident]
        let presentation:Presentation
        let lease:V15PrimaryAllocationLease
        let milliseconds:Int
    }
    private let worker=DispatchQueue(label:"NYC.primary.halo.prepare",qos:.userInitiated)
    private let mailbox=V15PrimaryAsyncSlot<Prepared>()
    private var requested:V8CellID?
    private var ready:Prepared?
    private var retirement:V15PrimaryRetirementSignal?
    let performance=V15PrimaryFrameEvidence()
    private var lastSubmission:Double?
    private(set) var retiredCells=0
    private var preparedCount=0
    private var discardedCount=0
    private var peakModeledBytes=0
    private var preparedMilliseconds=0
    private var lastInterest=0.0
    private var interest:V8CellID?
    private let stagingAllowance=1024*1024

    convenience init(root:URL,device:MTLDevice,library:MTLLibrary,depth:MTLPixelFormat,
                     reserve:@escaping (Int)->(() -> Void)?)throws{
        if Self.expandedEnabled{
            try self.init(expandedRoot:root.appendingPathComponent("V15ExpandedReader"),
                device:device,library:library,depth:depth,reserve:reserve)
        }else{
            try self.init(frozenRoot:root,device:device,library:library,depth:depth,reserve:reserve)
        }
    }

    private init(frozenRoot root: URL, device: MTLDevice, library: MTLLibrary, depth: MTLPixelFormat,
         reserve: @escaping (Int) -> (() -> Void)?) throws {
        let limit = V15CombinedVisualBudget.globalLimit
        guard let finish = reserve(limit) else { throw Failure.budget }
        defer { finish() }
        let ownership = try V15PrimaryOwnership(data: V15CombinedVisualBudget.read(
            root.appendingPathComponent("V15Ownership/ownership.json"), limit: V15PrimaryOwnership.maxReceipt),
            expectedRevision: V15PrimaryOwnership.pinnedRevision)
        let source = try V15FrozenUrbanSource(root: root.appendingPathComponent("V15FrozenUrban"),
            stagingData: V15CombinedVisualBudget.read(root.appendingPathComponent("V15FrozenStaging/receipt.json"),
                                                      limit: 8 << 20),
            stagingRevision: V15FrozenUrbanSource.pinnedStagingRevision)
        let demand = V15CombinedVisualBudget.demand(.init(x: 0, z: 0))
        guard demand.count == 9, !ownership.blockers(for: demand).contains("unresolved-massing"),
              let w = nyc_world_create() else { throw Failure.identity }
        var committed = false
        defer { if !committed { nyc_world_destroy(w) } }
        // Restoring an observer clears physics. Do it before installing any cell.
        guard nyc_world_restore_observer(w, 5, 50) != 0 else { throw Failure.identity }
        let states = try V15PrimaryUrbanPipelines(device: device, library: library, depth: depth,
            materials: source.face.materialTable, reserve: reserve)
        let (_, _, order) = try V15CombinedVisualBudget.schedule(demand, cells: source.budget.cells)
        let wantsPaint=ProcessInfo.processInfo.arguments.contains("--nyc-v15-primary-street-paint")
        let paintPack=wantsPaint ? try V15PaintOverlay(finalRoot:root.appendingPathComponent("V15PrimaryStreet")) : nil
        let wantsStreet=ProcessInfo.processInfo.arguments.contains("--nyc-v15-primary-street-furniture")
        let streetPack=wantsStreet ? try V15StreetPilotPack(finalRoot:root.appendingPathComponent("V15PrimaryStreetMesh")) : nil
        let wantsTrees=ProcessInfo.processInfo.arguments.contains("--nyc-v15-primary-trees")
        let treePack=wantsTrees ? try V15TreePack(finalRoot:root.appendingPathComponent("V15PrimaryTrees")) : nil
        let wantsLamps=ProcessInfo.processInfo.arguments.contains("--nyc-v15-primary-lamps")
        guard !wantsLamps || wantsStreet else{throw Failure.identity}
        let lampAsset=wantsLamps ? try V15PrimaryLampAsset(root:root.appendingPathComponent("V15PrimaryLamps")) : nil
        var treeRenderer:V15PrimaryTreeGPU?
        var staged = [Resident](), charged = states.tableBytes
        if let treePack{
            guard treePack.sharedCharge<=((limit-charged)/2),let shared=treePack.takeShared()
                else{throw Failure.budget}
            let renderer=try V15PrimaryTreeGPU(device:device,library:library,depth:depth,shared:shared)
            guard renderer.bytes<=limit-charged-treePack.sharedCharge else{throw Failure.budget}
            charged+=renderer.bytes
            treeRenderer=renderer
        }
        let renderer=treeRenderer
        let fixedCharge=charged
        func prepare(_ w:OpaquePointer,_ id:V8CellID,_ available:Int)throws->Resident{
            guard available>0,nyc_world_physics_memory(w,id.x,id.z).present==0 else{throw Failure.identity}
            var successful=false
            defer{if !successful{nyc_world_remove_physics_cell(w,id.x,id.z)}}
            let limit=available
            var charged=0
            let streetRequest=try streetPack?.requestCharge(id) ?? 0
            let trees=try treePack?.load(id)
            let treeRequest=trees.map{65536+$0.chargedBytes+$0.solids.count*1024+$0.sites.count*240} ?? 0
            let extras=streetRequest+treeRequest
            guard let model = source.budget.cells[id], let request = source.requestLimits[id],
                  request <= limit - charged,extras<=limit-charged-request else { throw Failure.budget }
            let street=try streetPack?.load(id)
            let residentLampProps=Set((street?.instances ?? []).filter{$0.kind==2}.map(\.id))
            let road = try V15FaceRoadGPU(pack: source.face, id: id, device: device,
                color: .rgba16Float, depth: depth, limit: model.gpuBufferModel, deriveContact: true)
            guard let contact = road.takeDerivedContact() else { throw Failure.identity }
            let context = try source.flat.load(id, .context)
            let foundation = try source.flat.load(id, .foundation)
            let pair = try ownership.prepareSurface(source: source, road: road.receipt,
                contact: contact, context: context, foundation: foundation)
            let remaining = model.gpuBufferModel - road.allocatedBytes
            let ground = try V15FlatLayerGPU(layer: context, device: device, limit: remaining)
            let pads = try V15FlatLayerGPU(layer: foundation, device: device, limit: remaining - ground.bytes)
            let gpu = road.allocatedBytes + ground.bytes + pads.bytes
            let n = pair.physics
            guard MemoryLayout<NYCGroundTriangle>.stride == 36 else { throw Failure.identity }
            var tris = [NYCGroundTriangle](repeating: NYCGroundTriangle(), count: n.contactTriangles)
            _ = tris.withUnsafeMutableBytes { contact.copyBytes(to: $0) }
            let allBoxes=n.boxes+(street?.solids.map(\.box) ?? [])+(trees?.solids.map(\.box) ?? [])
            let allAir=n.air+(street?.solids ?? [])+(trees?.solids ?? [])
            guard allBoxes.count<=8000,allAir.count<=8000 else{throw Failure.budget}
            let boxes = allBoxes.map { NYCObstacle(x:$0.x,z:$0.z,halfX:$0.halfX,halfZ:$0.halfZ,yaw:$0.yaw) }
            let air = allAir.map { NYCAirObstacle(x:$0.box.x,z:$0.box.z,halfX:$0.box.halfX,
                halfZ:$0.box.halfZ,yaw:$0.box.yaw,minY:$0.minY,maxY:$0.maxY) }
            guard V8PhysicsBridge.installComplete(world:w,id:id,boxes:boxes,triangles:tris,air:air,surveyed:true)
                else { throw Failure.identity }
            let r = nyc_world_physics_memory(w,id.x,id.z)
            var streetBuffer:MTLBuffer?
            let streetTriangles=street?.triangles ?? 0
            if let street,streetTriangles>0{
                guard let b=street.visual.withUnsafeBytes({p -> MTLBuffer? in
                    guard let base=p.baseAddress else{return nil}
                    return device.makeBuffer(bytes:base,length:p.count,options:.storageModeShared)
                }) else{throw Failure.allocation}
                streetBuffer=b
            }
            var treeBatch:V15PrimaryTreeGPU.Batch?
            if let trees,let renderer{
                treeBatch=try renderer.prepare(trees,device:device,limit:treeRequest)
            }
            let resident = gpu + V15MetalBufferCharge.bytes(streetBuffer)+(treeBatch?.bytes ?? 0)
                + Int(r.groundBytes+r.binBytes+r.obstacleBytes+r.airBytes+r.cellBytes)
            let staging = n.stagingBytes + contact.count + boxes.count * MemoryLayout<NYCObstacle>.stride
                + air.count * MemoryLayout<NYCAirObstacle>.stride + (street?.chargedBytes ?? 0)+(trees?.chargedBytes ?? 0)
            guard r.present != 0, r.groundCount == UInt32(n.contactTriangles),
                  resident <= model.finalBytes+extras, resident + staging <= request+extras,
                  resident<=limit-charged else { throw Failure.budget }
            charged += resident
            var paintBuffer:MTLBuffer?,paintTriangles=0
            if let paintPack{
                let charge=try paintPack.requestCharge(id)
                guard charge<=limit-charged else{throw Failure.budget}
                let marks=try paintPack.load(id)
                paintTriangles=marks.triangles
                if paintTriangles>0{
                    guard let b=marks.visual.withUnsafeBytes({ p -> MTLBuffer? in
                        guard let base=p.baseAddress else{return nil}
                        return device.makeBuffer(bytes:base,length:p.count,options:.storageModeShared)
                    }),V15MetalBufferCharge.bytes(b)<=charge-marks.chargedBytes,
                       V15MetalBufferCharge.bytes(b)<=limit-charged else{throw Failure.budget}
                    paintBuffer=b;charged+=V15MetalBufferCharge.bytes(b)
                }
            }
            successful=true
            return Resident(road:road,context:ground,foundation:pads,visual:pair.visual,
                            paint:paintBuffer,street:streetBuffer,paintTriangles:paintTriangles,
                            streetTriangles:streetTriangles,trees:treeBatch,bytes:charged,
                            lampProps:residentLampProps)
        }
        func presentation(_ cells:[Resident],_ available:Int)throws->Presentation{
            let instances=try ownership.facadeInstances(cells.map(\.visual))
            let raw=instances.count*16
            guard !instances.isEmpty,raw<=available/2,
                  let buffer=instances.withUnsafeBytes({p -> MTLBuffer? in
                      guard let base=p.baseAddress else{return nil}
                      return device.makeBuffer(bytes:base,length:p.count,options:.storageModeShared)
                  }),V15MetalBufferCharge.bytes(buffer)<=available-raw else{throw Failure.allocation}
            let ids=Set(cells.map{ $0.context.id })
            let props=cells.reduce(into:Set<UInt32>()){$0.formUnion($1.lampProps)}
            let lights=try lampAsset?.resident(allowedProps:props,cells:ids)
            return .init(buildings:buffer,count:instances.count/3,lamps:lights)
        }
        var allCosts=[V8CellID:V15PrimaryHaloPlan.Cost]()
        for (id,model) in source.budget.cells{
            guard let request=source.requestLimits[id] else{throw Failure.identity}
            let s=try streetPack?.requestCharge(id) ?? 0
            let t=try treePack?.load(id)
            let tr=t.map{65536+$0.chargedBytes+$0.solids.count*1024+$0.sites.count*240} ?? 0
            let p=try paintPack?.requestCharge(id) ?? 0
            // Conservative: retain the entire overlay request allowance
            // in the transition model; actual retained bytes are rechecked.
            allCosts[id] = .init(resident:model.finalBytes+s+tr+p,request:request+s+tr+p)
        }
        for id in order{
            let cell=try prepare(w,id,limit-charged)
            staged.append(cell);charged+=cell.bytes
        }
        let initial=try presentation(staged,limit-charged)
        nyc_world_reset_walk(w,0)
        var y = 0.0
        guard nyc_world_actor_ground(w,5,50,&y) == 2, y.isFinite,
              nyc_world_probe_drive(w,5,50).ready != 0 else { throw Failure.identity }
        guard !wantsLamps || initial.lamps?.sites.isEmpty==false else{throw Failure.identity}
        world=w;cells=staged;pipeline=states;buildings=initial.buildings;treeGPU=renderer
        lamps=initial.lamps;count=initial.count
        loader=prepare;present=presentation;reserveTransition=reserve
        costs=allCosts;sharedBytes=fixedCharge
        qualified=Set(ownership.cells.values.filter{!$0.blockers.contains("unresolved-massing")}.map(\.id))
        expandedSource=nil;domain=nil
        streaming=ProcessInfo.processInfo.arguments.contains("--nyc-v15-primary-streaming")
        streamStatus=streaming ? "ready":"fixed"
        committed=true
    }
    /// Reuse the existing primary HDR camera, material/shadow shaders and
    /// asynchronous world publication. Frozen overlay packs have a
    /// different identity: refuse their flags rather than silently mix.
    private init(expandedRoot root:URL,device:MTLDevice,library:MTLLibrary,depth:MTLPixelFormat,
         reserve:@escaping (Int)->(() -> Void)?)throws{
        let args=ProcessInfo.processInfo.arguments
        let incompatible=["--nyc-v15-primary-street-paint","--nyc-v15-primary-street-furniture",
                          "--nyc-v15-primary-trees","--nyc-v15-primary-lamps"]
        guard !incompatible.contains(where:{args.contains($0)}) else{throw Failure.identity}
        let limit=V15ExpandedRuntimeSource.global
        guard let finish=reserve(limit) else{throw Failure.budget}
        defer{finish()}
        let source=try V15ExpandedRuntimeSource(root:root)
        let ownership=try V15PrimaryOwnership(data:V15CombinedVisualBudget.read(
            root.appendingPathComponent("Ownership/ownership.json"),limit:V15PrimaryOwnership.maxReceipt),
            expectedRevision:V15PrimaryOwnership.expandedRevision,expandedWorld:V15PrimaryOwnership.expandedWorld)
        let states=try V15PrimaryUrbanPipelines(device:device,library:library,depth:depth,
            materials:source.face.materialTable,reserve:reserve)
        guard states.tableBytes<=V15ExpandedRuntimeSource.shared else{throw Failure.budget}
        guard let roadVS=library.makeFunction(name:"nycV15FaceRoadVertex"),
              let roadFS=library.makeFunction(name:"nycV15FaceRoadFragment") else{throw Failure.pipeline}
        let desc=MTLRenderPipelineDescriptor()
        desc.vertexFunction=roadVS;desc.fragmentFunction=roadFS
        desc.colorAttachments[0].pixelFormat = .rgba16Float
        desc.depthAttachmentPixelFormat=depth
        let diagnosticState=try device.makeRenderPipelineState(descriptor:desc)
        func upload(_ data:Data)throws->MTLBuffer{
            guard !data.isEmpty,let buffer=data.withUnsafeBytes({p -> MTLBuffer? in
                guard let base=p.baseAddress else{return nil}
                return device.makeBuffer(bytes:base,length:p.count,options:.storageModeShared)
            }) else{throw Failure.allocation}
            return buffer
        }
        func prepare(_ w:OpaquePointer,_ id:V8CellID,_ available:Int)throws->Resident{
            guard let cost=source.costs[id],cost.requestBytes<=available,
                  nyc_world_physics_memory(w,id.x,id.z).present==0 else{throw Failure.budget}
            var pages=[V15FaceRoadGPU.Page](),gpu=0
            var context:V15FlatLayerGPU?,foundation:V15FlatLayerGPU?
            var visual:V15PrimaryOwnership.Surface?
            let native=try source.stream(id,roadPage:{p in
                guard p.bytes<=cost.gpuBufferModel-gpu else{throw Failure.budget}
                let page=try V15FaceRoadGPU.Page(vertices:upload(p.vertices),indices:upload(p.indices),
                    faces:upload(p.faces),materials:upload(p.materials),triangles:p.triangles)
                guard page.allocatedBytes<=cost.gpuBufferModel-gpu else{throw Failure.budget}
                pages.append(page);gpu+=page.allocatedBytes
            },flatLayer:{layer in
                let value=try V15FlatLayerGPU(layer:layer,device:device,limit:cost.gpuBufferModel-gpu)
                gpu+=value.bytes
                if layer.kind == .context{
                    guard context==nil else{throw Failure.identity}
                    context=value
                }else{
                    guard foundation==nil else{throw Failure.identity}
                    foundation=value
                }
            },verifySurface:{road,contact,contextID,layer,obstacles in
                visual=try ownership.prepareExpandedSurface(road:road,contact:contact,
                    contextID:contextID,foundation:layer,native:obstacles)
            })
            guard let context,let foundation,let visual,native.road.id==id,
                  context.id==id,foundation.id==id,native.road.contactTriangles>0,
                  MemoryLayout<NYCGroundTriangle>.stride==36,
                  native.contact.count==native.road.contactTriangles*36 else{throw Failure.identity}
            let road=try V15FaceRoadGPU(verified:native.road,pages:pages,
                diagnosticPipeline:diagnosticState,limit:cost.gpuBufferModel)
            guard road.allocatedBytes+context.bytes+foundation.bytes==gpu else{throw Failure.identity}
            var triangles=[NYCGroundTriangle](repeating:NYCGroundTriangle(),count:native.road.contactTriangles)
            _=triangles.withUnsafeMutableBytes{native.contact.copyBytes(to:$0)}
            let boxes=native.obstacles.ground.map{NYCObstacle(x:$0.x,z:$0.z,halfX:$0.halfX,halfZ:$0.halfZ,yaw:$0.yaw)}
            let air=native.obstacles.air.map{NYCAirObstacle(x:$0.box.x,z:$0.box.z,halfX:$0.box.halfX,
                halfZ:$0.box.halfZ,yaw:$0.box.yaw,minY:$0.minY,maxY:$0.maxY)}
            guard V8PhysicsBridge.installComplete(world:w,id:id,boxes:boxes,triangles:triangles,air:air,surveyed:true)
            else{throw Failure.identity}
            var accepted=false
            defer{if !accepted{nyc_world_remove_physics_cell(w,id.x,id.z)}}
            let r=nyc_world_physics_memory(w,id.x,id.z)
            let physics=Int(r.groundBytes+r.binBytes+r.obstacleBytes+r.airBytes+r.cellBytes)
            let charge=gpu+physics
            let scratch=native.contact.count*2+native.obstacles.originalPayload.count +
                boxes.count*MemoryLayout<NYCObstacle>.stride+air.count*MemoryLayout<NYCAirObstacle>.stride +
                native.obstacles.ground.count*MemoryLayout<V15UrbanBox>.stride +
                native.obstacles.air.count*MemoryLayout<V15UrbanAirBox>.stride
            guard r.present != 0,r.groundCount==UInt32(native.road.contactTriangles),
                  physics>0,charge<=cost.finalBytes,charge+scratch<=cost.requestBytes else{throw Failure.budget}
            accepted=true
            return Resident(road:road,context:context,foundation:foundation,visual:visual,
                paint:nil,street:nil,paintTriangles:0,streetTriangles:0,trees:nil,bytes:charge,lampProps:[])
        }
        func presentation(_ cells:[Resident],_ available:Int)throws->Presentation{
            let ids=cells.map{$0.context.id}
            guard ids.count==9,let minX=ids.map(\.x).min(),let minZ=ids.map(\.z).min()
            else{throw Failure.identity}
            let center=V8CellID(x:minX+1,z:minZ+1)
            let plan=try ownership.expandedPresentation(center:center,surfaces:cells.map(\.visual))
            let vectors=plan.instances.isEmpty ? [SIMD4<Float>.zero]:plan.instances
            let raw=vectors.count*16
            guard raw<=available,let buffer=vectors.withUnsafeBufferPointer({p -> MTLBuffer? in
                guard let base=p.baseAddress else{return nil}
                return device.makeBuffer(bytes:base,length:raw,options:.storageModeShared)
            }) else{throw Failure.allocation}
            let charge=V15MetalBufferCharge.bytes(buffer)+raw*2
            guard charge<=V15ExpandedRuntimeSource.presentation/2,charge<=available else{throw Failure.budget}
            return .init(buildings:buffer,count:plan.buildingIDs.count,lamps:nil)
        }
        let initialPlan=try source.initialPlan(.init(x:0,z:0))
        guard let w=nyc_world_create() else{throw Failure.allocation}
        var committed=false
        defer{if !committed{nyc_world_destroy(w)}}
        guard nyc_world_restore_observer(w,5,50) != 0 else{throw Failure.identity}
        let fixed=V15ExpandedRuntimeSource.shared+V15ExpandedRuntimeSource.presentation
        var charged=fixed+V15ExpandedRuntimeSource.staging,staged=[Resident]()
        for id in initialPlan.load{
            let cell=try prepare(w,id,limit-charged)
            staged.append(cell);charged+=cell.bytes
        }
        let initial=try presentation(staged,limit-charged+V15ExpandedRuntimeSource.presentation)
        nyc_world_reset_walk(w,0)
        var y=0.0
        guard nyc_world_actor_ground(w,5,50,&y)==2,y.isFinite,
              nyc_world_probe_walk(w,5,50).ready != 0 else{throw Failure.identity}
        world=w;cells=staged;pipeline=states;buildings=initial.buildings;count=initial.count
        treeGPU=nil;lamps=nil;loader=prepare;present=presentation;reserveTransition=reserve
        costs=source.costs.mapValues{.init(resident:$0.finalBytes,request:$0.requestBytes)}
        qualified=source.qualified;sharedBytes=fixed;expandedSource=source
        domain=V15ExpandedRuntimeSource.domain();streaming=true;streamStatus="ready"
        peakModeledBytes=initialPlan.peak
        committed=true
    }
    deinit { nyc_world_destroy(world) }

    var residentBytes:Int{
        sharedBytes+cells.reduce(0){$0+$1.bytes}+V15MetalBufferCharge.bytes(buildings)
    }
    var streamReceipt:String{
        (expandedSource == nil ? "" : "Expanded110 · ")+"Halo \(activeCenter.x),\(activeCenter.z) · Moves \(transitions) · Held \(heldTransitions) · Resident \(residentBytes) · Stream \(streamStatus) · Prepared \(preparedCount) · Discarded \(discardedCount) · Peak \(peakModeledBytes) · PrepMS \(preparedMilliseconds) · Retired \(retiredCells)"
    }

    var framePhase:V15PrimaryFrameEvidence.Phase{
        if retirement != nil{return .crossing}
        return requested != nil || ready != nil ? .preparing:.steady
    }
    func submissionInterval(now:Double)->Double?{
        defer{lastSubmission=now}
        guard let previous=lastSubmission,now>=previous else{return nil}
        return (now-previous)*1000
    }

    private func hold(_ target:V8CellID,_ error:Error){
        heldTransitions+=1;retryTarget=target;retryAfter=elapsed+2
        if let reason=error as? V15PrimaryHaloPlan.Invalid{
            switch reason{
            case .domain:streamStatus="boundary"
            case .ownership:streamStatus="ownership"
            case .budget:streamStatus="budget"
            case .identity:streamStatus="identity"
            }
        }else{streamStatus="deferred"}
    }

    private func poll(){
        if retirement?.finished==true{retirement=nil}
        if let ready,elapsed-lastInterest>=2{
            // Do not retain an unused prepared halo indefinitely. No live
            // physics was transferred, so dropping it is a safe rollback.
            if V15PrimaryHaloPlan.center(x:nyc_world_stats(world).x,z:nyc_world_stats(world).z)==activeCenter{
                self.ready=nil;discardedCount+=1;streamStatus="idle"
                withExtendedLifetime(ready){}
            }
        }
        guard let result=mailbox.take() else{return}
        let target=requested;requested=nil
        switch result{
        case .success(let value):
            guard value.plan.source==activeCenter,
                  interest==value.plan.target,elapsed-lastInterest<2 else{
                discardedCount+=1;streamStatus="idle";return
            }
            ready=value;preparedCount+=1;preparedMilliseconds=value.milliseconds
            streamStatus="prepared"
        case .failure(let error):
            if let target{hold(target,error)}
        }
    }

    /// Schedule only one isolated preparation. The worker owns its own
    /// native world; it never reads or changes the live observer or physics.
    private func request(_ target:V8CellID){
        guard target != activeCenter,requested==nil,ready==nil,retirement==nil,
              !(retryTarget==target && elapsed<retryAfter) else{return}
        do{
            let limit=V15CombinedVisualBudget.globalLimit
            let active=Set(cells.map{$0.context.id})
            let current=residentBytes
            let plan:V15PrimaryHaloPlan
            let extra:Int
            if let expandedSource{
                plan=try expandedSource.transition(from:activeCenter,to:target,active:active,
                    observedBytes:current+stagingAllowance)
                extra=plan.modeledPeak-current
            }else{
                plan=try V15PrimaryHaloPlan(source:activeCenter,target:target,active:active,
                    qualified:qualified,costs:costs,currentBytes:current,
                    presentationAllowance:256*1024,limit:limit-stagingAllowance)
                extra=plan.modeledPeak-current+stagingAllowance
            }
            guard extra>0,let finish=reserveTransition(extra) else{throw Failure.budget}
            let lease=V15PrimaryAllocationLease(finish)
            let retained=cells.filter{plan.keep.contains($0.context.id)}
            let load=loader,makePresentation=present
            let allowance=stagingAllowance
            let worldDomain=domain
            let expanded=expandedSource != nil
            let started=ProcessInfo.processInfo.systemUptime
            guard mailbox.start(queue:worker,work:{
                let staging=try StagingWorld()
                var entering=[Resident](),charged=current+allowance
                for id in plan.load{
                    let cell=try load(staging.pointer,id,limit-charged)
                    entering.append(cell);charged+=cell.bytes
                }
                let next=retained+entering
                guard next.count==9,Set(next.map{$0.context.id})==V15PrimaryHaloPlan.halo(target,domain:worldDomain)
                    else{throw Failure.identity}
                let presentation=try makePresentation(next,limit-charged+(expanded ? V15ExpandedRuntimeSource.presentation:0))
                return Prepared(plan:plan,staging:staging,cells:next,presentation:presentation,lease:lease,
                    milliseconds:Int(max(0,ProcessInfo.processInfo.systemUptime-started)*1000))
            }) else{throw Failure.identity}
            requested=target
            peakModeledBytes=max(peakModeledBytes,plan.modeledPeak+(expanded ? 0:allowance))
            streamStatus="preparing"
        }catch{hold(target,error)}
    }

    /// Publish after the actual observer crosses a center seam. The old
    /// halo still supports that observer, so even a failed commit does not
    /// strand it over missing ground. No render-thread wait on GPU or IO.
    private func commit(_ prepared:Prepared,fence:(@escaping ()->Void)->Bool)->Bool{
        let plan=prepared.plan
        guard plan.source==activeCenter,retirement==nil else{return false}
        let observer=nyc_world_stats(world)
        var y=0.0
        guard V15PrimaryHaloPlan.center(x:observer.x,z:observer.z)==plan.target,
              plan.keep.contains(plan.target),nyc_world_actor_ground(world,observer.x,observer.z,&y)==2,
              y.isFinite else{return false}
        let retiring=cells.filter{plan.retire.contains($0.context.id)}
        let oldBuildings=buildings,lease=prepared.lease
        let signal=V15PrimaryRetirementSignal{lease.finish()}
        // Enqueue behind every submitted old-world frame. Explicitly retain
        // retired GPU resources and the memory lease through that fence.
        let keys=plan.load.flatMap{[$0.x,$0.z]}
        let moved=keys.withUnsafeBufferPointer{p in
            nyc_world_transfer_surveyed_cells(world,prepared.staging.pointer,p.baseAddress,UInt32(plan.load.count))
        }
        guard moved != 0 else{return false}
        guard fence({
            withExtendedLifetime(retiring){withExtendedLifetime(oldBuildings){}}
            signal.complete()
        }) else{
            let restored=keys.withUnsafeBufferPointer{p in
                nyc_world_transfer_surveyed_cells(prepared.staging.pointer,world,p.baseAddress,UInt32(plan.load.count))
            }
            precondition(restored != 0,"isolated surveyed transfer rollback")
            return false
        }
        for id in plan.retire{nyc_world_remove_physics_cell(world,id.x,id.z)}
        cells=prepared.cells;buildings=prepared.presentation.buildings
        count=prepared.presentation.count;lamps=prepared.presentation.lamps
        activeCenter=plan.target;transitions+=1;retiredCells+=plan.retire.count;streamStatus="ready"
        ready=nil;retirement=signal;retryTarget=nil
        signal.publish()
        return true
    }

    func camera(input: V10MobilityState, dt: Double, aspect: Float,
                fence:(@escaping ()->Void)->Bool = {_ in false}) throws -> (SIMD4<Float>, SIMD4<Float>) {
        let yaw=Double(input.yaw),c=cos(yaw),s=sin(yaw),v=input.input
        let delta=dt.isFinite ? min(max(dt,0),0.1):0
        elapsed+=delta;accumulator+=delta
        if streaming{poll()}
        while accumulator>=1.0/60{
            var dx=v.x*c+v.y*s,dz = -v.x*s+v.y*c
            if streaming{
                let p=nyc_world_stats(world)
                guard let current=V15PrimaryHaloPlan.center(x:p.x,z:p.z) else{throw Failure.identity}
                if current != activeCenter{
                    interest=current;lastInterest=elapsed
                    // A prior step entered the overlap, but publication
                    // was delayed. Retry without leaving surveyed support.
                    if let ready,ready.plan.target==current{
                        if !commit(ready,fence:fence){dx=0;dz=0}
                    }else{
                        request(current);dx=0;dz=0
                    }
                }else{
                    let target=V15PrimaryHaloPlan.forward(x:p.x,z:p.z,dx:dx,dz:dz,from:activeCenter)
                    if let target{
                        interest=target;lastInterest=elapsed
                    }
                    if let ready,let target,ready.plan.target != target{
                        self.ready=nil;discardedCount+=1;streamStatus="idle"
                    }
                    if let target{request(target)}
                    let permitted=V15PrimaryHaloPlan.crossing(x:p.x,z:p.z,dx:dx,dz:dz,
                        from:activeCenter,ready:ready?.plan.target)
                    dx=permitted.x;dz=permitted.y
                }
            }
            nyc_world_walk_step(world,dx,dz,1.0/60)
            if streaming,let ready{
                let p=nyc_world_stats(world)
                if V15PrimaryHaloPlan.center(x:p.x,z:p.z)==ready.plan.target{
                    _=commit(ready,fence:fence)
                }
            }
            accumulator-=1.0/60
        }
        let p=nyc_world_stats(world)
        var height=0.0
        guard nyc_world_actor_ground(world,p.x,p.z,&height)==2,height.isFinite else{throw Failure.identity}
        return (.init(Float(p.x),Float(p.z),aspect,input.yaw),
                .init(2,Float(height),-1.65,V14CameraPitch.encode(input.viewPitch,legacy:false)))
    }

    func shadow(_ encoder: MTLRenderCommandEncoder, params: SIMD4<Float>, environment: V9Environment) throws {
        for cell in cells {
            _ = try pipeline.drawRoadShadow(cell.road,encoder:encoder,params:params,environment:environment)
            _ = try pipeline.drawFlatShadow(cell.context,encoder:encoder,params:params,environment:environment)
            _ = try pipeline.drawFlatShadow(cell.foundation,encoder:encoder,params:params,
                                             environment:environment,selected:cell.visual.padRuns)
            if let street=cell.street{
                try pipeline.drawStreetShadow(street,cell:cell.context.id,triangles:cell.streetTriangles,
                                               encoder:encoder,params:params,environment:environment)
            }
        }
    }

    func sampleLamps(params:SIMD4<Float>,environment:V9Environment)->V15PrimaryLampPool.Sample{
        lamps?.sample(x:params.x,z:params.y,glow:environment.state.x,pressure:0) ??
            .init(records:Array(repeating:.zero,count:V15PrimaryLampPool.vectorCount),ids:[])
    }

    func draw(_ encoder: MTLRenderCommandEncoder, params: SIMD4<Float>, mode: SIMD4<Float>,time:Float) throws -> (paint:Int,street:Int,trees:Int,treeTriangles:Int) {
        var paintCount=0,streetCount=0
        for cell in cells {
            _ = try pipeline.drawRoad(cell.road,encoder:encoder,params:params,mode:mode)
            _ = try pipeline.drawFlat(cell.context,encoder:encoder,params:params,mode:mode)
            _ = try pipeline.drawFlat(cell.foundation,encoder:encoder,params:params,mode:mode,
                                      selected:cell.visual.padRuns)
        }
        // Draw only admitted paint after all terrain/pad layers. No physics
        // replacement and no duplicate legacy paint are introduced.
        for cell in cells{
            if let paint=cell.paint{
                try pipeline.drawPaint(paint,cell:cell.context.id,triangles:cell.paintTriangles,
                                       encoder:encoder,params:params,mode:mode)
                paintCount+=cell.paintTriangles
            }
            if let street=cell.street{
                try pipeline.drawPaint(street,cell:cell.context.id,triangles:cell.streetTriangles,
                                       encoder:encoder,params:params,mode:mode)
                streetCount+=cell.streetTriangles
            }
        }
        var treeCount=0,treeTriangles=0
        if let treeGPU{
            // Keep the same graded lamp records bound for trees, roads,
            // building facades and street meshes. Only replace the atlas.
            for cell in cells{
                if let batch=cell.trees{
                    let count=try treeGPU.draw(batch,encoder:encoder,params:params,mode:mode,time:time)
                    treeCount+=count.sites;treeTriangles+=count.triangles
                }
            }
        }
        return (paintCount,streetCount,treeCount,treeTriangles)
    }
}
