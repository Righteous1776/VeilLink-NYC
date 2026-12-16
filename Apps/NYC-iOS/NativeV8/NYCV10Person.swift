import Foundation
import CryptoKit
import Metal
import simd

private struct V10PersonIndex:Decodable{
    struct Person:Decodable{
        let vertices,meshBytes,poseBytes,walkFrames,runFrames:Int
        let meshSHA256,poseSHA256:String
    }
    struct Mesh:Decodable{let vertices,bytes:Int;let sha256:String}
    struct Poses:Decodable{let bytes,frames:Int;let sha256:String}
    struct Ride:Decodable{let bike,motorcycle:Mesh;let poses:Poses}
    let person:Person
    let ride:Ride
    let helicopter:Mesh
}
private final class V10PersonAssets{
    let mesh,poses,bike,motorcycle,rider,helicopter:MTLBuffer
    let helicopterVertices:Int
    let rideIndex:V10PersonIndex.Ride
    let index:V10PersonIndex.Person
    let authoredGait:V14GaitCurves?
    let authoredTurns:V14TurnCurves?
    init(device:MTLDevice,directory:URL)throws{
        let decoded=try JSONDecoder().decode(V10PersonIndex.self,from:Data(contentsOf:directory.appendingPathComponent("actors.index.json")))
        let idx=decoded.person,ri=decoded.ride
        guard [ri.bike,ri.motorcycle].allSatisfy({$0.vertices>0 && $0.vertices<=200_000 && $0.vertices%3==0 && $0.bytes==$0.vertices*48}),ri.poses.frames==49,ri.poses.bytes==49*480 else{throw V8PackError.invalid("Ride layout")}
        guard idx.vertices>0,idx.vertices<=200_000,idx.vertices%3==0,idx.meshBytes==idx.vertices*48,
            (10...180).contains(idx.walkFrames),(10...180).contains(idx.runFrames),
            idx.poseBytes==(1+idx.walkFrames+idx.runFrames)*480 else{throw V8PackError.invalid("Person layout")}
        func load(_ name:String,_ size:Int,_ sha:String)throws->MTLBuffer{
            let url=directory.appendingPathComponent(name)
            guard try url.resourceValues(forKeys:[.fileSizeKey]).fileSize==size else{throw V8PackError.invalid("Person size")}
            let data=try Data(contentsOf:url)
            guard data.count==size,SHA256.hash(data:data).map({String(format:"%02x",$0)}).joined()==sha,
              let buf=data.withUnsafeBytes({p -> MTLBuffer? in
                guard let ptr=p.baseAddress else{return nil}
                return device.makeBuffer(bytes:ptr,length:p.count,options:.storageModeShared)
              }) else{throw V8PackError.invalid("Person checksum/allocation")}
            return buf
        }
        mesh=try load("person-mesh.bin",idx.meshBytes,idx.meshSHA256)
        poses=try load("person-poses.bin",idx.poseBytes,idx.poseSHA256)
        bike=try load("bike.bin",ri.bike.bytes,ri.bike.sha256)
        motorcycle=try load("motorcycle.bin",ri.motorcycle.bytes,ri.motorcycle.sha256)
        rider=try load("rider-poses.bin",ri.poses.bytes,ri.poses.sha256)
        let hi=decoded.helicopter
        guard hi.vertices>0,hi.vertices<=200_000,hi.vertices%3==0,hi.bytes==hi.vertices*48 else{throw V8PackError.invalid("Helicopter layout")}
        helicopter=try load("helicopter.bin",hi.bytes,hi.sha256);helicopterVertices=hi.vertices
        index=idx;rideIndex=ri
        let root=directory.appendingPathComponent("V14Motion",isDirectory:true)
        let gaitURL=root.appendingPathComponent("GAIT.json")
        if FileManager.default.fileExists(atPath:gaitURL.path){
            do{
                let info=try gaitURL.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey])
                guard info.isRegularFile==true,info.isSymbolicLink != true,let bytes=info.fileSize,(1...65536).contains(bytes) else{throw V8PackError.invalid("gait extent")}
                let data=try Data(contentsOf:gaitURL,options:.mappedIfSafe)
                let digest=try String(contentsOf:root.appendingPathComponent("GAIT.sha256"),encoding:.utf8).trimmingCharacters(in:.whitespacesAndNewlines)
                guard data.count==bytes,digest==V14GaitCurves.dataSHA256,SHA256.hash(data:data).map({String(format:"%02x",$0)}).joined()==digest else{throw V8PackError.invalid("gait digest")}
                let gait=try JSONDecoder().decode(V14GaitCurves.self,from:data)
                guard gait.valid else{throw V8PackError.invalid("gait contract")}
                authoredGait=gait;print("V14_AUTHORED_GAIT_LOADED",gait.curves.count)
            }catch{authoredGait=nil;print("V14_AUTHORED_GAIT_REJECTED",error)}
        }else{authoredGait=nil}
        let turnURL=root.appendingPathComponent("TURNS.json")
        if FileManager.default.fileExists(atPath:turnURL.path){
            do{
                let info=try turnURL.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey])
                guard info.isRegularFile==true,info.isSymbolicLink != true,let bytes=info.fileSize,(1...65536).contains(bytes) else{throw V8PackError.invalid("turn extent")}
                let data=try Data(contentsOf:turnURL,options:.mappedIfSafe)
                guard data.count==bytes,SHA256.hash(data:data).map({String(format:"%02x",$0)}).joined()==V14TurnCurves.dataSHA256 else{throw V8PackError.invalid("turn digest")}
                let turns=try JSONDecoder().decode(V14TurnCurves.self,from:data)
                guard turns.valid else{throw V8PackError.invalid("turn contract")}
                authoredTurns=turns;print("V14_AUTHORED_TURNS_LOADED",turns.turns.count)
            }catch{authoredTurns=nil;print("V14_AUTHORED_TURNS_REJECTED",error)}
        }else{authoredTurns=nil}
    }
}
final class V10PersonRenderer{
    private let pipeline:MTLRenderPipelineState
    private let ridePipeline:MTLRenderPipelineState
    private let crowdPipeline,crowdIKPipeline:MTLRenderPipelineState
    private let sourceWalker:V15WalkerRenderer?
    private let walkerLoader:V13BootstrapLoader<V15WalkerFamily>?
    private var walkerFamily:V15WalkerFamily?
    private var crowdRigs=[UInt32:V13PlantedRig]()
    private let flightPipeline,flightCockpitPipeline:MTLRenderPipelineState
    private let loader:V13BootstrapLoader<V10PersonAssets>
    private var assets:V10PersonAssets?
    private var gait:Double=0
    private var runBlend:Double=0
    private var lastDistance:Double=0
    private var phase:Double=0
    private var plantedRig=V13PlantedRig()
    private(set) var landedGain:Float=0
    private(set) var error:String?
    var ready:Bool{assets != nil && error==nil}
    var gpuBytes:Int{guard let a=assets else{return 0};return a.mesh.length+a.poses.length+a.bike.length+a.motorcycle.length+a.rider.length+a.helicopter.length+(walkerFamily?.bytes ?? 0)}
    init(device:MTLDevice,library:MTLLibrary,directory:URL,depth:MTLPixelFormat,reserve:((Int)->V8StreamPermit?)?=nil,reserveBootstrap:((Int)->(() -> Void)?)?=nil,startBootstrap:Bool=true)throws{
        let d=MTLRenderPipelineDescriptor()
        guard let vs=library.makeFunction(name:"nycV10PersonVertex"),let fs=library.makeFunction(name:"nycV13DetailedActorFragment") else{throw V8PackError.invalid("Person shader")}
        d.vertexFunction=vs;d.fragmentFunction=fs;d.colorAttachments[0].pixelFormat = .rgba16Float;d.depthAttachmentPixelFormat=depth
        pipeline=try device.makeRenderPipelineState(descriptor:d)
        let importedRenderer=try? V15WalkerRenderer(device:device,library:library,depth:depth)
        sourceWalker=importedRenderer
        guard let crowdVS=library.makeFunction(name:"nycV12CrowdVertex") else{throw V8PackError.invalid("Crowd shader")}
        d.vertexFunction=crowdVS;crowdPipeline=try device.makeRenderPipelineState(descriptor:d)
        guard let liveVS=library.makeFunction(name:"nycV13CrowdIKVertex") else{throw V8PackError.invalid("Crowd IK shader")}
        d.vertexFunction=liveVS;crowdIKPipeline=try device.makeRenderPipelineState(descriptor:d)
        guard let rideVS=library.makeFunction(name:"nycV10RideVertex") else{throw V8PackError.invalid("Ride shader")}
        d.vertexFunction=rideVS;ridePipeline=try device.makeRenderPipelineState(descriptor:d)
        guard let flightVS=library.makeFunction(name:"nycV10FlightVertex") else{throw V8PackError.invalid("Flight shader")}
        d.vertexFunction=flightVS;flightPipeline=try device.makeRenderPipelineState(descriptor:d)
        guard let cockpitVS=library.makeFunction(name:"nycV14FlightCockpitVertex"),let cockpitFS=library.makeFunction(name:"nycV13CockpitFragment") else{throw V8PackError.invalid("Flight cockpit shader")}
        d.vertexFunction=cockpitVS;d.fragmentFunction=cockpitFS
        flightCockpitPipeline=try device.makeRenderPipelineState(descriptor:d)
        let admission:((Int)->V13BootstrapReservation?)?
        if let reserve,let reserveBootstrap{
            admission={bytes in
                guard let permit=reserve(0) else{return nil}
                guard let finish=reserveBootstrap(bytes) else{permit.finish();return nil}
                return .init(completed:{permit.finish()},release:{finish();withExtendedLifetime(permit){}})
            }
        }else{admission=nil}
        loader=V13BootstrapLoader(candidate:reserve != nil,estimate:{
            Result{try V13BootstrapBudget.estimate(directory:directory,files:[("actors.index.json",4),("person-mesh.bin",2),("person-poses.bin",2),("bike.bin",2),("motorcycle.bin",2),("rider-poses.bin",2),("helicopter.bin",2)])}
        },admit:nil,trackedAdmit:admission,load:{Result{try V10PersonAssets(device:device,directory:directory)}})
        let root=directory.appendingPathComponent("V15Walker",isDirectory:true)
        if importedRenderer != nil,reserve != nil,
           FileManager.default.fileExists(atPath:root.appendingPathComponent("WALKER.json").path){
            walkerLoader=V13BootstrapLoader(candidate:true,estimate:{.success(V15WalkerFamily.budget*2)},admit:nil,trackedAdmit:admission,load:{Result{try V15WalkerFamily(device:device,root:root)}})
        }else{walkerLoader=nil}
        if startBootstrap{_=loader.poll()}
    }
    func startBootstrap(){_=loader.poll()}
    func serviceBootstrap(){
        if let r=loader.poll(){switch r{case .success(let a):assets=a;plantedRig=V13PlantedRig(authoredGait:a.authoredGait,authoredTurns:a.authoredTurns);case .failure(let e):error=e.localizedDescription}}
    }
    func draw(encoder:MTLRenderCommandEncoder,params:SIMD4<Float>,mode:SIMD4<Float>,walk:NYCWalkStats,visible:Bool,dt:Double)->Int{
        landedGain=0;serviceBootstrap()
        guard let a=assets,visible else{gait=0;runBlend=0;lastDistance=0;phase=0;plantedRig.reset();return 0}
        let t=max(0,min(1,(walk.speed-1.9)/1.1))
        let target=t*t*(3-2*t)
        runBlend+=(target-runBlend)*(1-exp(-max(0,min(0.1,dt))*8))
        if abs(runBlend-target)<0.001{runBlend=target}
        let walkStride=1.55*Double(a.index.walkFrames)/60
        let runStride=4.2*Double(a.index.runFrames)/60
        let stride=walkStride+(runStride-walkStride)*runBlend
        let distance=max(0,min(0.5,walk.distance-lastDistance));lastDistance=walk.distance
        phase=(phase+distance/max(0.1,stride)).truncatingRemainder(dividingBy:1)
        gait+=(min(1,walk.speed/0.85)-gait)*(1-exp(-max(0,min(0.1,dt))*9))
        func clip(_ start:Int,_ count:Int,_ weight:Double)->SIMD4<Float>{
            let frame=phase*Double(count),i=min(count-1,Int(frame))
            return SIMD4(Float(start+i),Float(start+(i+1)%count),Float(frame-Double(i)),Float(weight))
        }
        var f=clip(1,a.index.walkFrames,gait)
        var alternate=clip(1+a.index.walkFrames,a.index.runFrames,runBlend)
        var u=params,m=mode,h=SIMD4<Float>(Float.pi-Float(walk.heading),0,0,0)
        encoder.setRenderPipelineState(pipeline);encoder.setCullMode(.none)
        encoder.setVertexBuffer(a.mesh,offset:0,index:0);encoder.setVertexBuffer(a.poses,offset:0,index:2)
        encoder.setVertexBytes(&u,length:16,index:1);encoder.setVertexBytes(&m,length:16,index:3)
        encoder.setVertexBytes(&f,length:16,index:4);encoder.setVertexBytes(&h,length:16,index:5)
        // Native walking presentation uses the same 15-bone ABI as the
        // original captured clips. Solve once per visible player, not per vertex.
        if mode.w<0.5 {
            let solved=plantedRig.update(x:Double(params.x),z:Double(params.y),ground:walk.groundY,heading:Double.pi-walk.heading,dt:dt,authoritativeSpeed:abs(walk.speed))
            if solved.count==30 {
                if plantedRig.landed{landedGain=Float(0.12+0.12*min(1,abs(walk.speed)/4.2))}
                var direct=SIMD4<Float>(0,0,0,1),noBlend=SIMD4<Float>.zero,worldHeading=SIMD4<Float>.zero
                solved.withUnsafeBufferPointer{ptr in
                    if let base=ptr.baseAddress{encoder.setVertexBytes(base,length:480,index:2)}
                }
                encoder.setVertexBytes(&direct,length:16,index:4)
                encoder.setVertexBytes(&worldHeading,length:16,index:5)
                encoder.setVertexBytes(&noBlend,length:16,index:7)
            }else{encoder.setVertexBytes(&alternate,length:16,index:7)}
        }else{
            plantedRig.reset()
            encoder.setVertexBytes(&alternate,length:16,index:7)
        }
        encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:a.index.vertices)
        return a.index.vertices/3
    }
    func drawCrowd(encoder:MTLRenderCommandEncoder,params:SIMD4<Float>,mode:SIMD4<Float>,poses:[V12PedestrianPose],ready:Set<V8CellID>,dt:Double,environment:V9Environment,shadow:MTLTexture)->Int{
        guard let a=assets else{crowdRigs.removeAll();return 0}
        var instances:[SIMD4<Float>]=[],liveOrigins:[SIMD4<Float>]=[],liveBones:[SIMD4<Float>]=[]
        var identities:[UInt32]=[],liveIDs:[UInt32]=[]
        var seen=Set<UInt32>()
        let resident=poses.filter{p in
            guard [p.x,p.z,p.heading,p.speed,p.distance,p.elevation,p.groundOffset].allSatisfy({$0.isFinite}),
                  abs(p.x)<=100000,abs(p.z)<=100000,p.speed>=0,p.distance>=0 else{return false}
            return ready.contains(V8CellID(x:Int32(floor(p.x/64)),z:Int32(floor(p.z/64)))) && seen.insert(p.id).inserted
        }
        // A separate optional job starts only after the legacy actor assets
        // and actual resident street actors are ready. A denied allocation
        // cannot hold the startup ready flag hostage.
        if let result=walkerLoader?.poll(allowStart:mode.w<0.5 && !resident.isEmpty){
            switch result{
            case .success(let family):walkerFamily=family
            case .failure(let error):print("V15_WALKER_OPTIONAL_REJECTED",error)
            }
        }
        let replacement:(Set<UInt32>,Int)
        if let walker=walkerFamily,let sourceWalker,mode.w<0.5{
            replacement=sourceWalker.draw(family:walker,encoder:encoder,params:params,mode:mode,poses:resident,dt:dt,environment:environment,shadow:shadow)
        }else{sourceWalker?.reset();replacement=([],0)}
        // Restore shared actor material bindings even when every resident
        // was replaced. Ride/flight/parked draws may follow immediately.
        var e=environment
        encoder.setFragmentTexture(shadow,index:0)
        encoder.setFragmentBytes(&e,length:MemoryLayout<V9Environment>.stride,index:6)
        let eligible=resident.filter{!replacement.0.contains($0.id)}
        // Elevated boarding/onboard actors retain the existing clip path;
        // their surface moves with the bus, not the world-space sidewalk.
        let candidates=eligible.filter{!$0.inTransit && abs($0.elevation)<0.001}.map{p in
            (id:p.id,distance:hypot(p.x-Double(params.x),p.z-Double(params.y)))
        }
        let active=mode.w<0.5 ? Set(V13CrowdIKSelection.choose(candidates,previous:Set(crowdRigs.keys))):Set<UInt32>()
        crowdRigs=crowdRigs.filter{active.contains($0.key)}
        for p in eligible {
            if active.contains(p.id) && !p.inTransit && abs(p.elevation)<0.001{
                var rig=crowdRigs[p.id] ?? V13PlantedRig(seed:Double(p.id%65536)/65536,authoredGait:a.authoredGait,authoredTurns:a.authoredTurns)
                let bones=rig.update(x:p.x,z:p.z,ground:0.16+p.groundOffset+p.elevation,heading:Double.pi-p.heading,dt:dt)
                if bones.count==30{
                    crowdRigs[p.id]=rig
                    liveIDs.append(p.id);liveOrigins.append(SIMD4(Float(p.x),Float(0.16+p.groundOffset+p.elevation),Float(p.z),0))
                    liveBones.append(contentsOf:bones)
                    continue
                }
                crowdRigs.removeValue(forKey:p.id)
            }
            let running=p.speed>2.5
            let count=running ? a.index.runFrames:a.index.walkFrames
            let start=running ? 1+a.index.walkFrames:1
            let stride=max(0.1,(running ? 4.2:1.55)*Double(count)/60)
            let frame=(p.distance/stride).truncatingRemainder(dividingBy:1)*Double(count)
            let i=min(count-1,Int(frame))
            identities.append(p.id)
            instances.append(SIMD4(Float(p.x),Float(0.16+p.groundOffset+p.elevation),Float(p.z),Float.pi-Float(p.heading)))
            instances.append(SIMD4(Float(start+i),Float(start+(i+1)%count),Float(frame-Double(i)),Float(min(1,p.speed/0.85))))
        }
        guard !instances.isEmpty || !liveIDs.isEmpty else{return replacement.1}
        var u=params,m=mode
        encoder.setRenderPipelineState(crowdPipeline);encoder.setCullMode(.none)
        encoder.setVertexBuffer(a.mesh,offset:0,index:0);encoder.setVertexBuffer(a.poses,offset:0,index:2)
        encoder.setVertexBytes(&u,length:16,index:1);encoder.setVertexBytes(&m,length:16,index:3)
        // Keep each inline instance payload at or below Metal's 4 KiB limit.
        // The stable identity buffer uses the same batch offset as the poses.
        instances.withUnsafeBufferPointer{p in
            identities.withUnsafeBufferPointer{ids in
                guard let base=p.baseAddress,let idBase=ids.baseAddress else{return}
                for start in stride(from:0,to:ids.count,by:128){
                    let count=min(128,ids.count-start)
                    encoder.setVertexBytes(base.advanced(by:start*2),length:count*32,index:4)
                    encoder.setVertexBytes(idBase.advanced(by:start),length:count*MemoryLayout<UInt32>.stride,index:5)
                    encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:a.index.vertices,instanceCount:count)
                }
            }
        }
        if !liveIDs.isEmpty{
            encoder.setRenderPipelineState(crowdIKPipeline)
            // Eight actors x 480 bytes = 3840 bytes, under Metal's 4 KiB cap.
            liveBones.withUnsafeBufferPointer{bones in
                liveOrigins.withUnsafeBufferPointer{origins in
                    liveIDs.withUnsafeBufferPointer{ids in
                        guard let b=bones.baseAddress,let o=origins.baseAddress,let id=ids.baseAddress else{return}
                        for start in stride(from:0,to:ids.count,by:8){
                            let count=min(8,ids.count-start)
                            encoder.setVertexBytes(b.advanced(by:start*30),length:count*480,index:2)
                            encoder.setVertexBytes(o.advanced(by:start),length:count*16,index:4)
                            encoder.setVertexBytes(id.advanced(by:start),length:count*4,index:5)
                            encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:a.index.vertices,instanceCount:count)
                        }
                    }
                }
            }
        }
        return replacement.1+a.index.vertices/3*(instances.count/2+liveIDs.count)
    }
    func drawRide(encoder:MTLRenderCommandEncoder,params:SIMD4<Float>,mode:SIMD4<Float>,ride:NYCRideStats,motor:Bool,visible:Bool,paint:Int=5,externalVehicle:Bool=false)->Int{
        guard let a=assets,visible else{return 0}
        var u=params,m=mode,h=SIMD4<Float>(Float.pi-Float(ride.heading),-Float(ride.lean),Float(ride.wheel),Float(ride.crank))
        var type:UInt32=motor ? 1:0
        let count=externalVehicle ? 0:(motor ? a.rideIndex.motorcycle.vertices:a.rideIndex.bike.vertices)
        encoder.setRenderPipelineState(ridePipeline);encoder.setCullMode(.none)
        encoder.setVertexBuffer(motor ? a.motorcycle:a.bike,offset:0,index:0)
        encoder.setVertexBytes(&u,length:16,index:1);encoder.setVertexBytes(&m,length:16,index:3)
        var offset=SIMD4<Float>(0,mode.y,0,Float(max(0,min(11,paint))))
        encoder.setVertexBytes(&offset,length:16,index:6)
        encoder.setVertexBytes(&h,length:16,index:5);encoder.setVertexBytes(&type,length:4,index:4)
        if count>0{encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:count)}
        // First-person rider sees the original bike/motorcycle mesh, never
        // the rider's own head or torso clipping through the eye.
        if mode.z<0{return count/3}
        let cycle=(ride.crank/(2*Double.pi)+1).truncatingRemainder(dividingBy:1)*48
        let i=min(47,max(0,Int(cycle)))
        var f=motor ? SIMD4<Float>(48,48,0,1):SIMD4<Float>(Float(i),Float((i+1)%48),Float(cycle-Double(i)),1)
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBuffer(a.mesh,offset:0,index:0);encoder.setVertexBuffer(a.rider,offset:0,index:2)
        encoder.setVertexBytes(&f,length:16,index:4);encoder.setVertexBytes(&h,length:16,index:5)
        var alternate=SIMD4<Float>.zero
        encoder.setVertexBytes(&alternate,length:16,index:7)
        encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:a.index.vertices)
        return (count+a.index.vertices)/3
    }
    func drawFlight(encoder:MTLRenderCommandEncoder,params:SIMD4<Float>,mode:SIMD4<Float>,flight:NYCFlightStats,visible:Bool,paint:Int=5)->Int{
        guard let a=assets,visible else{return 0}
        var u=params,m=mode,state=SIMD4<Float>(Float.pi-Float(flight.heading),Float(flight.roll),Float(flight.pitch),Float(flight.rotor))
        if mode.z<0{
            // A dedicated open-window interior avoids drawing opaque
            // exterior helicopter glass in front of the player eye.
            encoder.setRenderPipelineState(flightCockpitPipeline);encoder.setCullMode(.none)
            encoder.setVertexBytes(&u,length:16,index:1);encoder.setVertexBytes(&m,length:16,index:3)
            encoder.setVertexBytes(&state,length:16,index:5)
            encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:24*36)
            return 24*12
        }
        encoder.setRenderPipelineState(flightPipeline);encoder.setCullMode(.none)
        encoder.setVertexBuffer(a.helicopter,offset:0,index:0)
        encoder.setVertexBytes(&u,length:16,index:1);encoder.setVertexBytes(&m,length:16,index:3)
        var offset=SIMD4<Float>(0,mode.y,0,Float(max(0,min(11,paint))))
        encoder.setVertexBytes(&offset,length:16,index:6)
        encoder.setVertexBytes(&state,length:16,index:5)
        encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:a.helicopterVertices)
        return a.helicopterVertices/3
    }
    func drawParked(encoder:MTLRenderCommandEncoder,params:SIMD4<Float>,mode:SIMD4<Float>,vehicles:[V13ParkedVehicle],ready:Set<V8CellID>,paints:V14PaintSettings=V14PaintSettings())->Int{
        guard let a=assets else{return 0}
        var count=0,u=params,m=mode
        for p in vehicles where p.valid{
            let cell=V8CellID(x:Int32(floor(p.x/64)),z:Int32(floor(p.z/64)))
            guard ready.contains(cell),hypot(p.x-Double(params.x),p.z-Double(params.y))<=250 else{continue}
            guard let paintMode=V14PaintVehicle(rawValue:p.mode) else{continue}
            var offset=SIMD4<Float>(Float(p.x)-params.x,Float(p.y),Float(p.z)-params.y,Float(paints[paintMode].rawValue))
            var h=SIMD4<Float>(Float.pi-Float(p.heading),0,Float(p.wheel),Float(p.crank))
            let vertices:Int
            if p.mode=="helicopter"{
                h=SIMD4(Float.pi-Float(p.heading),0,0,Float(p.rotor))
                encoder.setRenderPipelineState(flightPipeline);encoder.setVertexBuffer(a.helicopter,offset:0,index:0)
                vertices=a.helicopterVertices
            }else{
                var motor:UInt32=p.mode=="motorcycle" ? 1:0
                encoder.setRenderPipelineState(ridePipeline);encoder.setVertexBuffer(motor==1 ? a.motorcycle:a.bike,offset:0,index:0)
                encoder.setVertexBytes(&motor,length:4,index:4)
                vertices=motor==1 ? a.rideIndex.motorcycle.vertices:a.rideIndex.bike.vertices
            }
            encoder.setCullMode(.none)
            encoder.setVertexBytes(&u,length:16,index:1);encoder.setVertexBytes(&m,length:16,index:3)
            encoder.setVertexBytes(&h,length:16,index:5);encoder.setVertexBytes(&offset,length:16,index:6)
            encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:vertices);count+=vertices/3
        }
        return count
    }

}
