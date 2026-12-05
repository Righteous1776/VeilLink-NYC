import Foundation
import CryptoKit
import Metal
import simd

private struct V8ActorIndex: Decodable {
    struct Lane: Decodable { let id:Int; let x,z,dx,dz,length:Float; let links:[Int] }
    let schema:String
    let vertices,bytes:Int
    let sha256:String
    struct Taxi:Decodable {let vertices,bytes:Int;let sha256:String}
    let taxi:Taxi
    struct Curve:Decodable { let from,to:UInt32;let x0,z0,x1,z1,x2,z2,x3,z3:Float }
    let lanes:[Lane]
    let curves:[Curve]
    struct Pedestrians:Decodable {let schema:String;let count,bytes:Int;let sha256:String}
    let pedestrians:Pedestrians?
}
private final class V8ActorAssets {
    let mesh:Data
    let taxiMesh:Data
    let taxiVertices:Int
    let vertexCount:Int
    let traffic:OpaquePointer
    let pedestrians:V12PedestrianSimulation?
    init(directory:URL) throws {
        let url=directory.appendingPathComponent("actors.index.json")
        guard let size=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize,size>0,size<=32*1024*1024 else { throw V8PackError.invalid("Actor index size") }
        let index=try JSONDecoder().decode(V8ActorIndex.self,from:Data(contentsOf:url))
        guard index.schema=="nyc-native-actors.v2",index.vertices>0,index.vertices<=200_000,index.vertices%3==0,
              index.bytes==index.vertices*48,!index.lanes.isEmpty,index.lanes.count<=100_000 else { throw V8PackError.invalid("Actor pack schema") }
        let binary=directory.appendingPathComponent("sedan.bin")
        guard try binary.resourceValues(forKeys:[.fileSizeKey]).fileSize==index.bytes else { throw V8PackError.invalid("Actor pack length") }
        let data=try Data(contentsOf:binary)
        guard data.count==index.bytes,SHA256.hash(data:data).map({String(format:"%02x",$0)}).joined()==index.sha256 else { throw V8PackError.invalid("Actor checksum") }
        try data.withUnsafeBytes { (raw:UnsafeRawBufferPointer) in
            for i in stride(from:0,to:data.count,by:48) {
                for j in 0..<12 {
                    let offset=i+j*4
                    let bits=(0..<4).reduce(UInt32(0)){$0|UInt32(raw[offset+$1])<<($1*8)}
                    let f=Float(bitPattern:bits)
                    guard f.isFinite,(j>=3 || abs(f)<=10),(j != 3 || (f>=0 && f<=8 && f.rounded()==f)) else { throw V8PackError.invalid("Invalid sedan vertex") }
                }
            }
        }
        let taxiURL=directory.appendingPathComponent("taxi.bin")
        guard index.taxi.vertices>0,index.taxi.vertices<=200_000,index.taxi.vertices%3==0,
              index.taxi.bytes==index.taxi.vertices*48,
              try taxiURL.resourceValues(forKeys:[.fileSizeKey]).fileSize==index.taxi.bytes else{throw V8PackError.invalid("Taxi span")}
        let taxi=try Data(contentsOf:taxiURL)
        guard taxi.count==index.taxi.bytes,SHA256.hash(data:taxi).map({String(format:"%02x",$0)}).joined()==index.taxi.sha256 else{throw V8PackError.invalid("Taxi checksum")}
        taxiMesh=taxi;taxiVertices=index.taxi.vertices
        var lanes=[NYCLane]();lanes.reserveCapacity(index.lanes.count)
        for (i,l) in index.lanes.enumerated() {
            guard l.id==i,l.links.allSatisfy({$0>=0 && $0<index.lanes.count}) else { throw V8PackError.invalid("Invalid road graph links") }
            lanes.append(NYCLane(x:l.x,z:l.z,dx:l.dx,dz:l.dz,length:l.length))
        }
        guard let core=lanes.withUnsafeBufferPointer({nyc_traffic_create($0.baseAddress,UInt32($0.count))}) else { throw V8PackError.invalid("Native traffic rejected graph") }
        guard index.curves.count<=200_000 else {nyc_traffic_destroy(core);throw V8PackError.invalid("Curve table size")}
        let curves=index.curves.map{NYCLaneLink(from:$0.from,to:$0.to,x0:$0.x0,z0:$0.z0,x1:$0.x1,z1:$0.z1,x2:$0.x2,z2:$0.z2,x3:$0.x3,z3:$0.z3)}
        guard curves.withUnsafeBufferPointer({nyc_traffic_set_links(core,$0.baseAddress,UInt32($0.count))}) != 0 else {
            nyc_traffic_destroy(core);throw V8PackError.invalid("Native traffic rejected connector table")
        }
        do {
            if let p=index.pedestrians {
                let url=directory.appendingPathComponent("pedestrian-routes.json")
                guard p.schema=="nyc-native-pedestrians.v1",p.bytes>0,p.bytes<=64*1024*1024,
                      try url.resourceValues(forKeys:[.fileSizeKey]).fileSize==p.bytes else{throw V8PackError.invalid("Pedestrian route span")}
                let raw=try Data(contentsOf:url)
                guard raw.count==p.bytes,SHA256.hash(data:raw).map({String(format:"%02x",$0)}).joined()==p.sha256 else{throw V8PackError.invalid("Pedestrian route checksum")}
                let rows=try JSONDecoder().decode([[Double]].self,from:raw)
                guard rows.count==p.count else{throw V8PackError.invalid("Pedestrian route count")}
                pedestrians=try V12PedestrianSimulation(rows:rows)
            }else{pedestrians=nil} // old V11 packs remain readable
        }catch{nyc_traffic_destroy(core);throw error}
        traffic=core; mesh=data; vertexCount=index.vertices
    }
    deinit { nyc_traffic_destroy(traffic) }
}
/// Build-time asset files only. Worker opens and validates once; render owner
/// consumes the completed object and exclusively advances its C++ simulation.
final class V8ActorRenderer {
    private let lock=NSLock()
    private var reply:Result<V8ActorAssets,Error>?
    private var assets:V8ActorAssets?
    private var buffer:MTLBuffer?
    private var taxiBuffer:MTLBuffer?
    private var elapsed:Double=0
    private var poses:[NYCTrafficPose]=[]
    private var copyBuffer=[NYCTrafficPose](repeating:NYCTrafficPose(),count:Int(NYC_TRAFFIC_CAPACITY))
    private var actorAccumulator=0.0
    private var observations:[V12EntityObservation]=[]
    private(set) var revision:UInt64=0
    private(set) var simulationMS:Double=0
    private(set) var peakSimulationMS:Double=0
    private(set) var skippedFrames:UInt64=0
    private(set) var pedestrianWork=(near:UInt64(0),far:UInt64(0),checks:UInt64(0),rebuilds:UInt64(0),candidates:UInt64(0))
    func resetFraction(){actorAccumulator=0}
    var audioSources:[V12AudioSource]{poses.map{.init(id:$0.id,x:Double($0.x),y:0.6,z:Double($0.z),speed:Double($0.speed))}}
    private(set) var dynamicCircles:[NYCDynamicCircle]=[]
    private var samples=[UInt32:(speed:Float,time:Double,brake:Float)]()
    private(set) var taxiCount=0
    private(set) var brakeCount=0
    private(set) var trafficStats=NYCTrafficStats()
    private(set) var pedestrianPoses:[V12PedestrianPose]=[]
    private(set) var pedestrianMetrics=(spawned:0,retired:0,transitions:0)
    var gpuBytes:Int {(buffer?.length ?? 0)+(taxiBuffer?.length ?? 0)}
    private(set) var error:String?
    var ready:Bool {assets != nil && buffer != nil && taxiBuffer != nil && error == nil}
    private let pipeline:MTLRenderPipelineState
    init(device:MTLDevice,library:MTLLibrary,directory:URL,color:MTLPixelFormat,depth:MTLPixelFormat) throws {
        guard let vs=library.makeFunction(name:"nycV8ActorVertex"),let fs=library.makeFunction(name:"nycV8ActorFragment") else { throw V8PackError.invalid("Actor shader unavailable") }
        let desc=MTLRenderPipelineDescriptor()
        desc.vertexFunction=vs;desc.fragmentFunction=fs
        desc.colorAttachments[0].pixelFormat=color;desc.depthAttachmentPixelFormat=depth
        pipeline=try device.makeRenderPipelineState(descriptor:desc)
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            let result=Result{try V8ActorAssets(directory:directory)}
            guard let self else { return }
            self.lock.lock();self.reply=result;self.lock.unlock()
        }
    }
    func advance(stats:NYCWorldStats,dt:Double,target:UInt32,pedestrianTarget:Int,playerRadius:Double) -> [V12EntityObservation] {
        lock.lock();let received=reply;reply=nil;lock.unlock()
        if let received {
            switch received {
            case .success(let value): assets=value
            case .failure(let e): error=e.localizedDescription
            }
        }
        guard let assets else { return [] }
        let quantum=0.1
        let admitted=dt.isFinite ? max(0,min(dt,quantum)):0
        elapsed+=admitted;actorAccumulator+=admitted
        nyc_traffic_set_target(assets.traffic,target)
        guard actorAccumulator>=quantum-1e-10 else{skippedFrames &+= 1;return observations}
        actorAccumulator=max(0,actorAccumulator-quantum)
        let start=ProcessInfo.processInfo.systemUptime
        nyc_traffic_step(assets.traffic,stats.x,stats.z,quantum)
        trafficStats=nyc_traffic_stats(assets.traffic)
        let count=copyBuffer.withUnsafeMutableBufferPointer{Int(nyc_traffic_copy(assets.traffic,$0.baseAddress,UInt32($0.count)))}
        poses.removeAll(keepingCapacity:true)
        poses.append(contentsOf:copyBuffer.prefix(count))
        if let p=assets.pedestrians {
            p.advance(x:stats.x,z:stats.z,dt:quantum,target:pedestrianTarget,playerRadius:playerRadius)
            pedestrianPoses=p.poses
            pedestrianMetrics=(p.spawned,p.retired,p.transitions)
            pedestrianWork=(p.nearUpdates,p.farUpdates,p.avoidanceChecks,p.candidateRebuilds,p.candidateChecks)
        }
        observations.removeAll(keepingCapacity:true)
        dynamicCircles.removeAll(keepingCapacity:true)
        for p in poses {
            observations.append(.init(key:.init(kind:.traffic,id:p.id),x:Double(p.x),z:Double(p.z)))
            dynamicCircles.append(.init(x:p.x,z:p.z,radius:2.2))
        }
        for p in pedestrianPoses {
            observations.append(.init(key:.init(kind:.pedestrian,id:p.id),x:p.x,z:p.z))
            dynamicCircles.append(.init(x:Float(p.x),z:Float(p.z),radius:0.35))
        }
        revision &+= 1
        simulationMS=(ProcessInfo.processInfo.systemUptime-start)*1000
        peakSimulationMS=max(peakSimulationMS,simulationMS)
        return observations
    }
    func draw(device:MTLDevice,encoder:MTLRenderCommandEncoder,stats:NYCWorldStats,drive:NYCDriveStats,
              driving:Bool,parked:V12ParkedSedan?,ready:Set<V8CellID>,params:SIMD4<Float>,mode:SIMD4<Float>) -> Int {
        guard let assets else { return 0 }
        if buffer==nil {
            buffer=assets.mesh.withUnsafeBytes { raw in
                guard let base=raw.baseAddress else { return nil }
                return device.makeBuffer(bytes:base,length:raw.count,options:.storageModeShared)
            }
            if buffer==nil {error="Sedan GPU allocation failed";return 0}
        }
        if taxiBuffer==nil {
            taxiBuffer=assets.taxiMesh.withUnsafeBytes{raw in
                guard let p=raw.baseAddress else{return nil}
                return device.makeBuffer(bytes:p,length:raw.count,options:.storageModeShared)
            }
            if taxiBuffer==nil {error="Taxi GPU allocation failed";return 0}
        }
        guard let buffer,let taxiBuffer else{return 0}
        // Poses are copied by advance(), independent of encoder success.
        var sedans=[SIMD4<Float>](),taxis=[SIMD4<Float>]()
        let live=Set(poses.map(\.id))
        samples=samples.filter{live.contains($0.key)||$0.key==UInt32.max}
        func brake(_ id:UInt32,_ speed:Float)->Float{
            let speed=abs(speed)
            if let old=samples[id],elapsed-old.time<0.15{return old.brake}
            let decel=samples[id].map{(speed-$0.speed)/Float(max(0.15,elapsed-$0.time))} ?? 0
            let b:Float=(speed<0.3 || decel < -0.8) ? 1:0
            samples[id]=(speed,elapsed,b);return b
        }
        taxiCount=0;brakeCount=0
        for p in poses {
            let b=brake(p.id,p.speed)
            let cell=V8CellID(x:Int32(floor(Double(p.x)/64)),z:Int32(floor(Double(p.z)/64)))
            guard ready.contains(cell),hypot(Double(p.x)-stats.x,Double(p.z)-stats.z)<=175 else{continue}
            let taxi=p.id%5==0
            let pose=SIMD4(p.x,0.03,p.z,Float.pi-p.heading)
            let state=SIMD4<Float>(Float(p.id%5),b,taxi ? 1:0,0)
            if taxi {taxis.append(contentsOf:[pose,state]);taxiCount+=1}
            else {sedans.append(contentsOf:[pose,state])}
            if b>0{brakeCount+=1}
        }
        if let parked,parked.valid,ready.contains(V8CellID(x:Int32(floor(parked.x/64)),z:Int32(floor(parked.z/64)))) {
            sedans.append(contentsOf:[SIMD4(Float(parked.x),Float(parked.y),Float(parked.z),Float.pi-Float(parked.heading)),SIMD4(0,0,0,1)])
        }
        if driving && drive.ready != 0 {
            let b=brake(UInt32.max,Float(drive.speed))
            sedans.append(contentsOf:[SIMD4(Float(stats.x),Float(drive.groundY),Float(stats.z),Float.pi-Float(drive.heading)),SIMD4(0,b,0,1)])
            if b>0{brakeCount+=1}
        }
        encoder.setRenderPipelineState(pipeline)
        var u=params,c=mode
        encoder.setVertexBytes(&u,length:16,index:1);encoder.setVertexBytes(&c,length:16,index:3)
        func submit(_ values:[SIMD4<Float>],_ mesh:MTLBuffer,_ vertices:Int){
            guard !values.isEmpty else{return}
            encoder.setVertexBuffer(mesh,offset:0,index:0)
            values.withUnsafeBufferPointer{ptr in
                if let p=ptr.baseAddress {
                    encoder.setVertexBytes(p,length:ptr.count*16,index:2)
                    encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:vertices,instanceCount:ptr.count/2)
                }
            }
        }
        submit(sedans,buffer,assets.vertexCount);submit(taxis,taxiBuffer,assets.taxiVertices)
        return (sedans.count+taxis.count)/2
    }
}
