import Foundation
import Metal
import simd

/// GPU-only consumer: no traffic handle or pedestrian simulation.
final class V8ActorRenderer {
    private var assets:V12ActorMeshes?
    private var buffer:MTLBuffer?
    private var taxiBuffer:MTLBuffer?
    private var suvBuffer,busBuffer:MTLBuffer?
    private var busSignTexture:MTLTexture?
    private var wheelPhases=[UInt32:(time:Double,angle:Float)]()
    func install(_ meshes:V12ActorMeshes){precondition(assets==nil);assets=meshes}
    private var samples=[UInt32:(speed:Float,time:Double,brake:Float)]()
    private(set) var taxiCount=0
    private(set) var brakeCount=0
    private(set) var playerBrakeIndicator:Float=0
    var gpuBytes:Int {
        let sedanBytes=buffer?.length ?? 0
        let taxiBytes=taxiBuffer?.length ?? 0
        let suvBytes=suvBuffer?.length ?? 0
        let busBytes=busBuffer?.length ?? 0
        let signBytes:Int
        if let texture=busSignTexture {signBytes=texture.width*texture.height*4}
        else {signBytes=0}
        return sedanBytes+taxiBytes+suvBytes+busBytes+signBytes
    }
    private(set) var error:String?
    var ready:Bool {assets != nil && buffer != nil && taxiBuffer != nil && busSignTexture != nil && (assets?.busMesh == nil || (busBuffer != nil && suvBuffer != nil)) && error == nil}
    private let pipeline:MTLRenderPipelineState
    private let glassPipeline:MTLRenderPipelineState
    private let glassDepth:MTLDepthStencilState
    private let contactPipeline,flarePipeline:MTLRenderPipelineState
    private var flareInstances=[SIMD4<Float>]()
    private var contactInstances=[SIMD4<Float>]()
    private var nearBusGlass:[SIMD4<Float>]=[]
    private var authoredPhases=[UInt32:(time:Double,angle:Float)]()
    typealias TrafficInstance=V14VehicleDrawPlan.TrafficInstance
    private let signalPipeline:MTLRenderPipelineState
    private let cockpitPipeline:MTLRenderPipelineState
    private let cockpitGlassPipeline:MTLRenderPipelineState
    init(device:MTLDevice,library:MTLLibrary,color:MTLPixelFormat,depth:MTLPixelFormat) throws {
        guard let vs=library.makeFunction(name:"nycV8ActorVertex"),let fs=library.makeFunction(name:"nycV8ActorFragment") else { throw V8PackError.invalid("Actor shader unavailable") }
        let desc=MTLRenderPipelineDescriptor()
        desc.vertexFunction=vs;desc.fragmentFunction=fs
        desc.colorAttachments[0].pixelFormat=color;desc.depthAttachmentPixelFormat=depth
        pipeline=try device.makeRenderPipelineState(descriptor:desc)
        guard let glass=library.makeFunction(name:"nycV13BusGlassFragment") else{throw V8PackError.invalid("Bus glazing shader")}
        desc.fragmentFunction=glass
        let attachment=desc.colorAttachments[0]!
        attachment.isBlendingEnabled=true
        attachment.sourceRGBBlendFactor = .sourceAlpha
        attachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
        attachment.sourceAlphaBlendFactor = .one
        attachment.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        glassPipeline=try device.makeRenderPipelineState(descriptor:desc)
        let gd=MTLDepthStencilDescriptor()
        gd.depthCompareFunction = .lessEqual;gd.isDepthWriteEnabled=false
        guard let gds=device.makeDepthStencilState(descriptor:gd) else{throw V8PackError.invalid("Bus glazing depth")}
        glassDepth=gds
        guard let contactVS=library.makeFunction(name:"nycV13ContactVertex"),let contactFS=library.makeFunction(name:"nycV13ContactFragment") else{throw V8PackError.invalid("Vehicle contact shader")}
        desc.vertexFunction=contactVS;desc.fragmentFunction=contactFS
        contactPipeline=try device.makeRenderPipelineState(descriptor:desc)
        guard let flareVS=library.makeFunction(name:"nycV13FlareVertex"),let flareFS=library.makeFunction(name:"nycV13FlareFragment") else{throw V8PackError.invalid("Vehicle flare shader")}
        desc.vertexFunction=flareVS;desc.fragmentFunction=flareFS
        attachment.sourceRGBBlendFactor = .one;attachment.destinationRGBBlendFactor = .one
        attachment.sourceAlphaBlendFactor = .zero;attachment.destinationAlphaBlendFactor = .one
        flarePipeline=try device.makeRenderPipelineState(descriptor:desc)
        guard let sv=library.makeFunction(name:"nycV13SignalVertex"),let sf=library.makeFunction(name:"nycV13SignalFragment") else {throw V8PackError.invalid("Traffic signal shader unavailable")}
        let sd=MTLRenderPipelineDescriptor()
        sd.vertexFunction=sv;sd.fragmentFunction=sf
        sd.colorAttachments[0].pixelFormat=color;sd.depthAttachmentPixelFormat=depth
        signalPipeline=try device.makeRenderPipelineState(descriptor:sd)
        guard let cv=library.makeFunction(name:"nycV13CockpitVertex"),let cf=library.makeFunction(name:"nycV13CockpitFragment") else{throw V8PackError.invalid("Sedan cockpit shader")}
        let cd=MTLRenderPipelineDescriptor()
        cd.vertexFunction=cv;cd.fragmentFunction=cf
        cd.colorAttachments[0].pixelFormat=color;cd.depthAttachmentPixelFormat=depth
        cockpitPipeline=try device.makeRenderPipelineState(descriptor:cd)
        guard let cg=library.makeFunction(name:"nycV13CockpitGlassFragment") else{throw V8PackError.invalid("Cockpit glazing shader")}
        cd.fragmentFunction=cg
        let ca=cd.colorAttachments[0]!
        ca.isBlendingEnabled=true
        ca.sourceRGBBlendFactor = .sourceAlpha;ca.destinationRGBBlendFactor = .oneMinusSourceAlpha
        ca.sourceAlphaBlendFactor = .one;ca.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        cockpitGlassPipeline=try device.makeRenderPipelineState(descriptor:cd)
    }
    /// One accepted snapshot for both shadow and visible replacement.
    private func sampleBrake(_ id:UInt32,_ speed:Float,_ elapsed:Double)->Float{
        let old=samples[id]
        if let old,elapsed>=old.time,elapsed-old.time<0.15{return old.brake}
        let value=V14VehicleDrawPlan.trafficBrake(previousSpeed:old?.speed,speed:speed,elapsed:elapsed-(old?.time ?? elapsed),previousBrake:old?.brake ?? 0)
        samples[id]=(abs(speed),elapsed,value);return value
    }
    func prepareAuthoredTraffic(presentation:V12ActorPresentation,stats:NYCWorldStats,ready:Set<V8CellID>,params:SIMD4<Float>,taxi:Bool,bus:Bool,sedan:Bool,suv:Bool,road:Set<UInt32>=[])->(taxis:[TrafficInstance],buses:[TrafficInstance],sedans:[TrafficInstance],suvs:[TrafficInstance],roads:[UInt32:[TrafficInstance]]){
        guard let assets,taxi || bus || sedan || suv || !road.isEmpty else{return ([],[],[],[],[:])}
        let live=Set(presentation.traffic.map(\.id))
        authoredPhases=authoredPhases.filter{live.contains($0.key)}
        var taxis=[(instance:TrafficInstance,distance:Double)](),buses=[(instance:TrafficInstance,distance:Double)](),sedans=[(instance:TrafficInstance,distance:Double)](),suvs=[(instance:TrafficInstance,distance:Double)]()
        var roads=[UInt32:[(instance:TrafficInstance,distance:Double)]]()
        for p in presentation.traffic{
            let kind=nyc_traffic_vehicle_kind(p.id,assets.busMesh != nil ? 1:0)
            guard kind<=3 else{continue}
            let old=authoredPhases[p.id],elapsed=presentation.elapsed
            let family=presentation.roadFamilies[p.id]
            var profile=NYCRoadDriveProfile()
            let radius:Float=family.map{nyc_road_drive_profile($0,&profile) != 0 ? Float(profile.wheelRadius):0.334} ?? (kind==3 ? 0.48:kind==2 ? 0.355:kind==1 ? 0.335:0.334)
            let phase=V14VehicleDrawPlan.trafficWheelPhase(previous:old?.angle ?? 0,speed:p.speed,elapsed:elapsed-(old?.time ?? elapsed),radius:radius)
            authoredPhases[p.id]=(elapsed,phase)
            let cell=V8CellID(x:Int32(floor(Double(p.x)/64)),z:Int32(floor(Double(p.z)/64)))
            guard ready.contains(cell) else{continue}
            let distance=hypot(Double(p.x)-stats.x,Double(p.z)-stats.z)
            let instance=TrafficInstance(id:p.id,pose:SIMD4(p.x-params.x,presentation.renderGroundY(for:p.id)+0.03,p.z-params.y,Float.pi-p.heading),phase:phase,brake:sampleBrake(p.id,p.speed,elapsed),paint:V14VehiclePaint.traffic(p.id),surfaceAngles:presentation.renderAngles(for:p.id))
            if suv && kind==2 && assets.suvMesh != nil && distance>=20 && distance<=65{suvs.append((instance,distance))}
            if let family,road.contains(family),distance<=175{roads[family,default:[]].append((instance,distance))}
            else if sedan && kind==0 && distance>=20 && distance<=65{sedans.append((instance,distance))}
            if taxi && kind==1 && distance>=18 && distance<=70{taxis.append((instance,distance))}
            if bus && kind==3 && distance>=50 && distance<=90 && (presentation.busDoors[p.id] ?? 0)==0 && (presentation.busIndicators[p.id] ?? 0)==0{buses.append((instance,distance))}
        }
        func select(_ entries:[(instance:TrafficInstance,distance:Double)],_ limit:Int)->[TrafficInstance]{
            let ids=V14VehicleDrawPlan.selectTraffic(entries.map{($0.instance.id,$0.distance)},limit:limit)
            return entries.filter{ids.contains($0.instance.id)}.map{$0.instance}
        }
        let selectedRoad=roads.mapValues{select($0,V14VehicleDrawPlan.trafficBatchLimit)}
        return (select(taxis,8),select(buses,2),select(sedans,6),select(suvs,4),selectedRoad)
    }
    func draw(device:MTLDevice,encoder:MTLRenderCommandEncoder,stats:NYCWorldStats,drive:NYCDriveStats,dynamics:NYCDriveDynamics,
              driving:Bool,firstPersonSedan:Bool=false,externalPlayerSedan:Bool=false,parked:V12ParkedSedan?,presentation:V12ActorPresentation,ready:Set<V8CellID>,params:SIMD4<Float>,mode:SIMD4<Float>,showSignals:Bool=true,playerPaint:Int=5,reserveGPU:((Int)->(() -> Void)?)?=nil,authoredTaxiIDs:Set<UInt32>=[],authoredBusIDs:Set<UInt32>=[],authoredSedanIDs:Set<UInt32>=[],authoredSUVIDs:Set<UInt32>=[]) -> Int {
        playerBrakeIndicator=0
        var taxiIDs=[UInt32](),busIDs=[UInt32](),sedanIDs=[UInt32](),suvIDs=[UInt32]()
        nearBusGlass.removeAll(keepingCapacity:true)
        contactInstances.removeAll(keepingCapacity:true)
        flareInstances.removeAll(keepingCapacity:true)
        guard let assets else { return 0 }
        func allocate(_ data:Data)->MTLBuffer?{
            let finish:(() -> Void)?
            if let reserveGPU{guard let admitted=reserveGPU(data.count) else{return nil};finish=admitted}else{finish=nil}
            defer{finish?()}
            return data.withUnsafeBytes{raw in
                guard let base=raw.baseAddress else{return nil}
                return device.makeBuffer(bytes:base,length:raw.count,options:.storageModeShared)
            }
        }
        if buffer==nil {
            buffer=allocate(assets.mesh)
            if buffer==nil {error="Sedan GPU allocation failed";return 0}
        }
        if taxiBuffer==nil {
            taxiBuffer=allocate(assets.taxiMesh)
            if taxiBuffer==nil {error="Taxi GPU allocation failed";return 0}
        }
        if let suv=assets.suvMesh,suvBuffer==nil{suvBuffer=allocate(suv);if suvBuffer==nil{error="SUV GPU allocation failed";return 0}}
        if let bus=assets.busMesh,busBuffer==nil{busBuffer=allocate(bus);if busBuffer==nil{error="Bus GPU allocation failed";return 0}}
        if busSignTexture==nil {
            let w=assets.busSign==nil ? 1:256,h=assets.busSign==nil ? 1:64
            let desc=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rgba8Unorm_srgb,width:w,height:h,mipmapped:false)
            desc.usage = .shaderRead
            desc.storageMode = .shared
            let finish:(() -> Void)?
            if let reserveGPU{guard let admitted=reserveGPU(w*h*4) else{error="Bus sign GPU allocation deferred";return 0};finish=admitted}else{finish=nil}
            defer{finish?()}
            guard let texture=device.makeTexture(descriptor:desc) else{error="Bus sign GPU allocation failed";return 0}
            let bytes=assets.busSign ?? Data([12,15,20,255])
            bytes.withUnsafeBytes{raw in
                if let p=raw.baseAddress{texture.replace(region:MTLRegionMake2D(0,0,w,h),mipmapLevel:0,withBytes:p,bytesPerRow:w*4)}
            }
            busSignTexture=texture
        }
        guard let buffer,let taxiBuffer,let busSignTexture else{return 0}
        // Allocation failures are retryable; once the whole set is ready,
        // clear the transient fault instead of poisoning readiness forever.
        error=nil
        let poses=presentation.traffic,elapsed=presentation.elapsed
        var sedans=[SIMD4<Float>](),taxis=[SIMD4<Float>](),suvs=[SIMD4<Float>](),buses=[SIMD4<Float>](),nearBuses=[SIMD4<Float>]()
        var glassInstances=[(distance:Double,pose:SIMD4<Float>,state:SIMD4<Float>,surface:SIMD4<Float>)]()
        let live=Set(poses.map(\.id))
        samples=samples.filter{live.contains($0.key)||$0.key==UInt32.max}
        wheelPhases=wheelPhases.filter{live.contains($0.key)}
        taxiCount=0;brakeCount=0
        for p in poses {
            let b=sampleBrake(p.id,p.speed,elapsed)
            let cell=V8CellID(x:Int32(floor(Double(p.x)/64)),z:Int32(floor(Double(p.z)/64)))
            guard ready.contains(cell),hypot(Double(p.x)-stats.x,Double(p.z)-stats.z)<=175 else{continue}
            let kind=nyc_traffic_vehicle_kind(p.id,assets.busMesh != nil ? 1:0)
            let taxi=kind==1
            let pose=SIMD4(p.x,presentation.renderGroundY(for:p.id)+0.03,p.z,Float.pi-p.heading)
            var phase=Float(V14VehiclePaint.traffic(p.id))
            if kind==3 {
                let old=wheelPhases[p.id]
                let dt=max(0,min(0.25,elapsed-(old?.time ?? elapsed)))
                phase=((old?.angle ?? 0)+abs(p.speed)*Float(dt)/0.48).truncatingRemainder(dividingBy:2 * .pi)
                wheelPhases[p.id]=(elapsed,phase)
            }
            let distance=hypot(Double(p.x)-stats.x,Double(p.z)-stats.z)
            let near=kind==3 && assets.hasBusInterior && distance<=45 && mode.w<0.5
            // Fractional bus variant bits retain their existing state encoding.
            let variant:Float=kind==3 ? Float(near ? 3:2)+Float(presentation.busIndicators[p.id] ?? 0)*0.125:kind==2 ? 0.25:0
            let state=SIMD4<Float>(phase,b,kind==3 ? (presentation.busDoors[p.id] ?? 0):(taxi ? 1:0),variant)
            let angles=presentation.renderAngles(for:p.id)
            let surface=SIMD4<Float>(angles.x,angles.y,0,0)
            if kind==3 {
                if near{nearBuses.append(contentsOf:[pose,state,surface]);glassInstances.append((distance,pose,state,surface))}
                else{buses.append(contentsOf:[pose,state,surface]);busIDs.append(p.id)}
            }
            else if kind==2 {suvs.append(contentsOf:[pose,state,surface]);suvIDs.append(p.id)}
            else if taxi {taxis.append(contentsOf:[pose,state,surface]);taxiIDs.append(p.id);taxiCount+=1}
            else {sedans.append(contentsOf:[pose,state,surface]);sedanIDs.append(p.id)}
            if mode.w<0.5 && kind != 3 {
                // Only real accepted moving traffic poses; no invented highway cars.
                flareInstances.append(pose)
                flareInstances.append(SIMD4(kind==2 ? 1:0,angles.x,angles.y,0))
            }
            if b>0{brakeCount+=1}
        }
        if let parked,parked.valid,ready.contains(V8CellID(x:Int32(floor(parked.x/64)),z:Int32(floor(parked.z/64)))) {
            sedans.append(contentsOf:[SIMD4(Float(parked.x),Float(parked.y),Float(parked.z),Float.pi-Float(parked.heading)),SIMD4(Float(max(0,min(11,playerPaint))),0,0,1),.zero])
        }
        if driving && drive.ready != 0 {
            let b=sampleBrake(UInt32.max,Float(drive.speed),elapsed)
            playerBrakeIndicator=b
            if !externalPlayerSedan{
                sedans.append(contentsOf:[SIMD4(Float(stats.x),Float(drive.groundY),Float(stats.z),Float.pi-Float(drive.heading)),SIMD4(Float(max(0,min(11,playerPaint))),b,Float(dynamics.steering),1.125),.zero])
            }
            if b>0{brakeCount+=1}
        }
        // Reuse exactly the accepted opaque vehicle poses; no separate traffic simulation.
        if mode.w<0.5{
            func contact(_ values:[SIMD4<Float>],_ width:Float,_ length:Float){
                for i in stride(from:0,to:values.count,by:3){
                    contactInstances.append(values[i])
                    contactInstances.append(SIMD4(width,length,values[i+2].x,values[i+2].y))
                }
            }
            contact(sedans,2.22,5.05);contact(taxis,2.22,5.05);contact(suvs,2.22,5.05)
            contact(buses,2.92,12.1);contact(nearBuses,2.92,12.1)
            if (firstPersonSedan && !driving || externalPlayerSedan && driving) && drive.ready != 0{
                contactInstances.append(SIMD4(Float(stats.x),Float(drive.groundY),Float(stats.z),Float.pi-Float(drive.heading)))
                contactInstances.append(SIMD4(2.22,5.05,0,0))
            }
        }
        // Filter the exact IDs prepared before the shadow pass, retaining
        // contact shadows and original actor counts.
        func exclude(_ values:[SIMD4<Float>],ids:[UInt32],selected:Set<UInt32>)->[SIMD4<Float>]{
            guard !selected.isEmpty else{return values}
            return ids.enumerated().filter{!selected.contains($0.element)}.flatMap{[values[$0.offset*3],values[$0.offset*3+1],values[$0.offset*3+2]]}
        }
        let replaced=taxiIDs.filter{authoredTaxiIDs.contains($0)}.count+busIDs.filter{authoredBusIDs.contains($0)}.count+sedanIDs.filter{authoredSedanIDs.contains($0)}.count+suvIDs.filter{authoredSUVIDs.contains($0)}.count
        // Only NPC prefix is indexed; player and parked suffix remains intact.
        let npcEnd=sedanIDs.count*3
        let npcSedans=Array(sedans.prefix(npcEnd)),otherSedans=Array(sedans.dropFirst(npcEnd))
        sedans=exclude(npcSedans,ids:sedanIDs,selected:authoredSedanIDs)+otherSedans
        suvs=exclude(suvs,ids:suvIDs,selected:authoredSUVIDs)
        taxis=exclude(taxis,ids:taxiIDs,selected:authoredTaxiIDs)
        buses=exclude(buses,ids:busIDs,selected:authoredBusIDs)
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentTexture(busSignTexture,index:2)
        var u=params,c=mode
        var suspension=SIMD4<Float>(Float(dynamics.pitch),Float(dynamics.roll),Float(dynamics.heave),Float(dynamics.wheel))
        encoder.setVertexBytes(&suspension,length:16,index:4)
        encoder.setVertexBytes(&u,length:16,index:1);encoder.setVertexBytes(&c,length:16,index:3)
        func submit(_ values:[SIMD4<Float>],_ mesh:MTLBuffer,_ vertices:Int){
            guard !values.isEmpty else{return}
            encoder.setVertexBuffer(mesh,offset:0,index:0)
            // Three float4s per actor, with a whole-instance 4080-byte cap.
            values.withUnsafeBufferPointer{ptr in
                guard let p=ptr.baseAddress else{return}
                for range in V15TrafficInstanceABI.ranges(vectorCount:ptr.count){
                    encoder.setVertexBytes(p.advanced(by:range.lowerBound),length:range.count*16,index:2)
                    encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:vertices,instanceCount:range.count/3)
                }
            }
        }
        submit(sedans,buffer,assets.vertexCount);submit(taxis,taxiBuffer,assets.taxiVertices)
        if let suvBuffer{submit(suvs,suvBuffer,assets.suvVertices)}
        if let busBuffer{
            submit(buses,busBuffer,assets.busVertices-assets.busInteriorVertices)
            submit(nearBuses,busBuffer,assets.busVertices)
            nearBusGlass=glassInstances.sorted{$0.distance>$1.distance}.flatMap{[$0.pose,$0.state,$0.surface]}
        }
        if showSignals {
            var lights=[SIMD4<Float>]()
            // All traffic lenses are rendered on curb-validated city furniture.
            // Do not spawn duplicate lane-offset black posts in the roadway.
            // Distinct state 4 draws the simulated transit stop sign.
            // It never changes traffic signal state or participates in merging.
            for stop in (presentation.surveyedDomain ? presentation.simulatedStops:assets.simulatedStops){
                let x=stop.position.x,z=stop.position.y
                guard hypot(x-stats.x,z-stats.z)<=175,
                      ready.contains(V8CellID(x:Int32(floor(x/64)),z:Int32(floor(z/64)))) else{continue}
                guard let y=presentation.stopHeight(lane:stop.lane) else{continue}
                lights.append(SIMD4(Float(x),Float(z),Float(stop.heading),4))
                lights.append(SIMD4(y,0,0,0))
            }
            if !lights.isEmpty {
                encoder.setRenderPipelineState(signalPipeline)
                lights.withUnsafeBufferPointer{ ptr in
                    guard let base=ptr.baseAddress else{return}
                    for start in stride(from:0,to:ptr.count,by:256){
                        let count=min(256,ptr.count-start)
                        encoder.setVertexBytes(base.advanced(by:start),length:count*16,index:2)
                        encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:180,instanceCount:count/2)
                    }
                }
            }
        }
        if firstPersonSedan && drive.ready != 0 && mode.z<0 && mode.w<0.5 {
            // World-space geometry with shared camera and scene depth. No HUD overlay.
            var cockpit=SIMD4<Float>(Float.pi-Float(drive.heading),Float(drive.groundY),Float(abs(drive.speed)),Float(dynamics.steering))
            encoder.setRenderPipelineState(cockpitPipeline)
            encoder.setVertexBytes(&cockpit,length:16,index:2)
            encoder.setVertexBytes(&suspension,length:16,index:4)
            encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:16*36+32*8*6+13*36+47*36)
        }
        return (sedans.count+taxis.count+suvs.count+buses.count+nearBuses.count)/3+replaced+(externalPlayerSedan && driving && drive.ready != 0 ? 1:0)
    }
    /// Draw only after all opaque world geometry. The source shadow plane
    /// is depth tested against roads, vehicles and foreground geometry.
    func drawContactShadows(encoder:MTLRenderCommandEncoder,params:SIMD4<Float>,mode:SIMD4<Float>)->Int{
        guard mode.w<0.5,!contactInstances.isEmpty else{return 0}
        encoder.setRenderPipelineState(contactPipeline);encoder.setDepthStencilState(glassDepth);encoder.setCullMode(.none)
        var u=params,m=mode
        encoder.setVertexBytes(&u,length:16,index:1);encoder.setVertexBytes(&m,length:16,index:3)
        contactInstances.withUnsafeBufferPointer{ptr in
            guard let p=ptr.baseAddress else{return}
            for start in stride(from:0,to:ptr.count,by:256){
                let count=min(256,ptr.count-start)
                encoder.setVertexBytes(p.advanced(by:start),length:count*16,index:2)
                encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:6,instanceCount:count/2)
            }
        }
        return contactInstances.count
    }
    /// Source additive lamp flares, bound to the accepted native traffic
    /// snapshot; no extra physics or distant traffic population.
    func drawLampFlares(encoder:MTLRenderCommandEncoder,params:SIMD4<Float>,mode:SIMD4<Float>,height:Int,night:Float)->Int{
        guard mode.w<0.5,night>0.65,!flareInstances.isEmpty,height>0 else{return 0}
        encoder.setRenderPipelineState(flarePipeline);encoder.setDepthStencilState(glassDepth);encoder.setCullMode(.none)
        var u=params,m=mode
        // Native projection uses 60 degree vertical FOV, unlike browser FOV.
        var pixelScale:Float=1.154700538/Float(max(360,height))
        encoder.setVertexBytes(&u,length:16,index:1);encoder.setVertexBytes(&m,length:16,index:3)
        encoder.setVertexBytes(&pixelScale,length:4,index:4)
        flareInstances.withUnsafeBufferPointer{ptr in
            guard let p=ptr.baseAddress else{return}
            for start in stride(from:0,to:ptr.count,by:256){
                let count=min(256,ptr.count-start)
                encoder.setVertexBytes(p.advanced(by:start),length:count*16,index:2)
                encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:24,instanceCount:count/2)
            }
        }
        return flareInstances.count*4
    }
    // After other opaque geometry and bus glass: the near windshield
    // blends against the actual scene; it never writes depth.
    func drawCockpitGlazing(encoder:MTLRenderCommandEncoder,params:SIMD4<Float>,mode:SIMD4<Float>,drive:NYCDriveStats,dynamics:NYCDriveDynamics){
        guard drive.ready != 0,mode.w<0.5,V13SedanCamera.isSeat(mode) else{return}
        var u=params,m=mode
        var car=SIMD4<Float>(Float.pi-Float(drive.heading),Float(drive.groundY),Float(abs(drive.speed)),Float(dynamics.steering))
        var spring=SIMD4<Float>(Float(dynamics.pitch),Float(dynamics.roll),Float(dynamics.heave),Float(dynamics.wheel))
        encoder.setRenderPipelineState(cockpitGlassPipeline);encoder.setDepthStencilState(glassDepth);encoder.setCullMode(.none)
        encoder.setVertexBytes(&u,length:16,index:1);encoder.setVertexBytes(&car,length:16,index:2)
        encoder.setVertexBytes(&m,length:16,index:3);encoder.setVertexBytes(&spring,length:16,index:4)
        encoder.drawPrimitives(type:.triangle,vertexStart:2580+47*36,vertexCount:6)
    }
    func drawBusGlazing(encoder:MTLRenderCommandEncoder,params:SIMD4<Float>,mode:SIMD4<Float>){
        guard let assets,let busBuffer,!nearBusGlass.isEmpty else{return}
        let exterior=assets.busVertices-assets.busInteriorVertices
        guard exterior>0 else{return}
        encoder.setRenderPipelineState(glassPipeline)
        encoder.setDepthStencilState(glassDepth)
        encoder.setCullMode(.none)
        var u=params,m=mode,suspension=SIMD4<Float>.zero
        encoder.setVertexBytes(&suspension,length:16,index:4)
        encoder.setVertexBytes(&u,length:16,index:1)
        encoder.setVertexBytes(&m,length:16,index:3)
        encoder.setVertexBuffer(busBuffer,offset:0,index:0)
        for i in stride(from:0,to:nearBusGlass.count,by:3){
            let pair=[nearBusGlass[i],nearBusGlass[i+1],nearBusGlass[i+2]]
            pair.withUnsafeBufferPointer{p in
                if let base=p.baseAddress{
                    encoder.setVertexBytes(base,length:48,index:2)
                    encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:exterior)
                }
            }
        }
    }
}
