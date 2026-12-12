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
        materialTable=buffer;materialCount=materials.count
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
        guard geometry.receipt.pageCount==geometry.pages.count,!geometry.pages.isEmpty,
              geometry.pages.reduce(0,{$0+$1.triangles})==geometry.receipt.triangles else{throw Invalid.identity}
        encoder.setRenderPipelineState(road)
        uniforms(encoder,id:geometry.receipt.id,params:params,mode:mode)
        encoder.setFragmentBuffer(materialTable,offset:0,index:8)
        for p in geometry.pages{
            guard p.triangles>0,p.indices.length==p.triangles*6,
                  p.materials.length==p.triangles*2,p.faces.length==p.triangles*8 else{throw Invalid.identity}
            encoder.setVertexBuffer(p.vertices,offset:0,index:0)
            encoder.setVertexBuffer(p.indices,offset:0,index:4)
            encoder.setVertexBuffer(p.materials,offset:0,index:5)
            encoder.setVertexBuffer(p.faces,offset:0,index:6)
            encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:p.triangles*3)
        }
        return geometry.receipt.triangles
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
        guard geometry.receipt.pageCount==geometry.pages.count,!geometry.pages.isEmpty,
              geometry.pages.reduce(0,{$0+$1.triangles})==geometry.receipt.triangles else{throw Invalid.identity}
        encoder.setRenderPipelineState(shadowRoad)
        shadowUniforms(encoder,id:geometry.receipt.id,params:params,environment:environment)
        for p in geometry.pages{
            guard p.triangles>0,p.indices.length==p.triangles*6,
                  p.vertices.length>0,p.vertices.length%20==0 else{throw Invalid.identity}
            encoder.setVertexBuffer(p.vertices,offset:0,index:0)
            encoder.setVertexBuffer(p.indices,offset:0,index:4)
            encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:p.triangles*3)
        }
        return geometry.receipt.triangles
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
    static let enabled = ProcessInfo.processInfo.arguments.contains("--nyc-v15-primary-surface")
    typealias Failure = V15PrimaryUrbanPipelines.Invalid
    private struct Resident {
        let road: V15FaceRoadGPU
        let context, foundation: V15FlatLayerGPU
        let visual: V15PrimaryOwnership.Surface
        let paint,street: MTLBuffer?
        let paintTriangles,streetTriangles:Int
        let trees:V15PrimaryTreeGPU.Batch?
    }
    private let cells: [Resident]
    private let pipeline: V15PrimaryUrbanPipelines
    private let world: OpaquePointer
    private let treeGPU:V15PrimaryTreeGPU?
    private let lamps:V15PrimaryLampPool?
    let buildings: MTLBuffer
    let count: Int
    private var accumulator = 0.0

    init(root: URL, device: MTLDevice, library: MTLLibrary, depth: MTLPixelFormat,
         reserve: (Int) -> (() -> Void)?) throws {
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
        var residentLampProps=Set<UInt32>()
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
        for id in order {
            let streetRequest=try streetPack?.requestCharge(id) ?? 0
            let trees=try treePack?.load(id)
            let treeRequest=trees.map{65536+$0.chargedBytes+$0.solids.count*1024+$0.sites.count*240} ?? 0
            let extras=streetRequest+treeRequest
            guard let model = source.budget.cells[id], let request = source.requestLimits[id],
                  request <= limit - charged,extras<=limit-charged-request else { throw Failure.budget }
            let street=try streetPack?.load(id)
            if let street{
                for item in street.instances where item.kind==2{residentLampProps.insert(item.id)}
            }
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
            if let trees,let treeRenderer{
                treeBatch=try treeRenderer.prepare(trees,device:device,limit:treeRequest)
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
            staged.append(Resident(road:road,context:ground,foundation:pads,visual:pair.visual,
                                   paint:paintBuffer,street:streetBuffer,
                                   paintTriangles:paintTriangles,streetTriangles:streetTriangles,trees:treeBatch))
        }
        let instances = try ownership.facadeInstances(staged.map(\.visual))
        guard !instances.isEmpty, let buffer = instances.withUnsafeBytes({ p -> MTLBuffer? in
            guard let base = p.baseAddress else { return nil }
            return device.makeBuffer(bytes:base,length:p.count,options:.storageModeShared)
        }), V15MetalBufferCharge.bytes(buffer) <= limit - charged else { throw Failure.allocation }
        nyc_world_reset_walk(w,0)
        var y = 0.0
        guard nyc_world_actor_ground(w,5,50,&y) == 2, y.isFinite,
              nyc_world_probe_drive(w,5,50).ready != 0 else { throw Failure.identity }
        let residentLamps=try lampAsset?.resident(allowedProps:residentLampProps,cells:demand)
        guard !wantsLamps || residentLamps?.sites.isEmpty==false else{throw Failure.identity}
        world = w; cells = staged; pipeline = states; buildings = buffer; treeGPU=treeRenderer
        lamps=residentLamps
        count = instances.count / 3
        committed = true
    }
    deinit { nyc_world_destroy(world) }

    func camera(input: V10MobilityState, dt: Double, aspect: Float) throws -> (SIMD4<Float>, SIMD4<Float>) {
        let yaw = Double(input.yaw), c = cos(yaw), s = sin(yaw)
        let v = input.input
        accumulator += min(max(dt,0),0.1)
        while accumulator >= 1.0/60 {
            nyc_world_walk_step(world,v.x*c+v.y*s,-v.x*s+v.y*c,1.0/60)
            accumulator -= 1.0/60
        }
        let p = nyc_world_stats(world)
        var height = 0.0
        guard nyc_world_actor_ground(world,p.x,p.z,&height) == 2, height.isFinite else { throw Failure.identity }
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
