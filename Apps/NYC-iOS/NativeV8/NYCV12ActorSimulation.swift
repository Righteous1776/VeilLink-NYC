import Foundation
import CryptoKit

private struct V8ActorIndex: Decodable {
    struct Lane: Decodable { let id:Int; let x,z,dx,dz,length:Float; let links:[Int] }
    let schema:String
    let vertices,bytes:Int
    let sha256:String
    struct Taxi:Decodable {let vertices,bytes:Int;let sha256:String}
    let taxi:Taxi
    let suv,bus:Taxi?
    struct BusSign:Decodable {let width,height,bytes:Int;let sha256:String}
    let busSign:BusSign?
    let busInteriorVertices:Int?
    struct Curve:Decodable { let from,to:UInt32;let x0,z0,x1,z1,x2,z2,x3,z3:Float }
    struct TransitStop:Decodable {let lane:UInt32;let s:Double}
    let transitStops:[TransitStop]?
    let transitLines:[[UInt32]]?
    let lanes:[Lane]
    let curves:[Curve]
    struct Pedestrians:Decodable {let schema:String;let count,bytes:Int;let sha256:String}
    let pedestrians:Pedestrians?
}
struct V12ActorMeshes {
    let mesh,taxiMesh:Data
    let taxiVertices,vertexCount:Int
    let suvMesh,busMesh:Data?
    let busSign:Data?
    let hasBusInterior:Bool
    let busInteriorVertices:Int
    let suvVertices,busVertices:Int
    let simulatedStops:[V14SimulatedBusStop]
}
/// Exclusive CPU simulation state, no Metal dependencies.
private final class V12ActorCore {
    let traffic:OpaquePointer
    let pedestrians:V12PedestrianSimulation?
    init(traffic:OpaquePointer,pedestrians:V12PedestrianSimulation?){
        self.traffic=traffic;self.pedestrians=pedestrians
    }
    deinit {nyc_traffic_destroy(traffic)}
}
private struct V13PopulationLandUseIndex:Decodable {
    let schema,sha256:String
    let width,height,bytes:Int
    let minX,maxX,minZ,maxZ:Double
}
private struct V12LoadedActors {
    let meshes:V12ActorMeshes
    let core:V12ActorCore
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
        func loadFleet(_ name:String,_ meta:V8ActorIndex.Taxi?)throws->Data?{
            guard let meta else{return nil}
            let url=directory.appendingPathComponent(name+".bin")
            guard meta.vertices>0,meta.vertices<=200_000,meta.vertices%3==0,meta.bytes==meta.vertices*48,
                  try url.resourceValues(forKeys:[.fileSizeKey]).fileSize==meta.bytes else{throw V8PackError.invalid("Fleet mesh span")}
            let data=try Data(contentsOf:url)
            guard data.count==meta.bytes,SHA256.hash(data:data).map({String(format:"%02x",$0)}).joined()==meta.sha256 else{throw V8PackError.invalid("Fleet mesh checksum")}
            try data.withUnsafeBytes{(raw:UnsafeRawBufferPointer) in
                for i in stride(from:0,to:data.count,by:48){
                    for j in 0..<12{
                        let o=i+j*4
                        let bits=(0..<4).reduce(UInt32(0)){$0|UInt32(raw[o+$1])<<($1*8)}
                        let v=Float(bitPattern:bits)
                        guard v.isFinite,(j>=3 || abs(v)<=10),(j != 3 || (v>=0 && v<=8 && v.rounded()==v)) else{throw V8PackError.invalid("Fleet vertex")}
                    }
                }
            }
            return data
        }
        let suv=try loadFleet("suv",index.suv),bus=try loadFleet("bus",index.bus)
        guard (suv==nil)==(bus==nil) else{throw V8PackError.invalid("Incomplete fleet pack")}
        let interior=index.busInteriorVertices ?? 0
        guard interior==0 || (bus != nil && interior>=360 && interior%3==0 && interior<(index.bus?.vertices ?? 0)) else{throw V8PackError.invalid("Bus interior span")}
        var sign:Data?
        if let meta=index.busSign{
            let url=directory.appendingPathComponent("bus-sign.rgba")
            guard bus != nil,meta.width==256,meta.height==64,meta.bytes==65536,
                  try url.resourceValues(forKeys:[.fileSizeKey]).fileSize==meta.bytes else{throw V8PackError.invalid("Bus sign span")}
            let bytes=try Data(contentsOf:url)
            guard bytes.count==meta.bytes,SHA256.hash(data:bytes).map({String(format:"%02x",$0)}).joined()==meta.sha256 else{throw V8PackError.invalid("Bus sign checksum")}
            sign=bytes
        }
        var pedestrians:V12PedestrianSimulation?
        var lanes=[NYCLane]();lanes.reserveCapacity(index.lanes.count)
        for (i,l) in index.lanes.enumerated() {
            guard l.id==i,l.links.allSatisfy({$0>=0 && $0<index.lanes.count}) else { throw V8PackError.invalid("Invalid road graph links") }
            lanes.append(NYCLane(x:l.x,z:l.z,dx:l.dx,dz:l.dz,length:l.length))
        }
        // Reuse the decoded traffic index: no second city-scale JSON load.
        let sourceStops=index.transitStops ?? []
        guard sourceStops.count<=lanes.count,Set(sourceStops.map(\.lane)).count==sourceStops.count else{throw V8PackError.invalid("Transit stop identity")}
        let simulatedStops=try sourceStops.map{row -> V14SimulatedBusStop in
            let id=Int(row.lane)
            guard index.lanes.indices.contains(id) else{throw V8PackError.invalid("Transit stop lane")}
            let l=index.lanes[id]
            return try V14SimulatedBusStop.project(lane:id,x:Double(l.x),z:Double(l.z),dx:Double(l.dx),dz:Double(l.dz),length:Double(l.length),s:row.s)
        }
        guard let core=lanes.withUnsafeBufferPointer({nyc_traffic_create($0.baseAddress,UInt32($0.count))}) else { throw V8PackError.invalid("Native traffic rejected graph") }
        guard index.curves.count<=200_000 else {nyc_traffic_destroy(core);throw V8PackError.invalid("Curve table size")}
        let curves=index.curves.map{NYCLaneLink(from:$0.from,to:$0.to,x0:$0.x0,z0:$0.z0,x1:$0.x1,z1:$0.z1,x2:$0.x2,z2:$0.z2,x3:$0.x3,z3:$0.z3)}
        guard curves.withUnsafeBufferPointer({nyc_traffic_set_links(core,$0.baseAddress,UInt32($0.count))}) != 0 else {
            nyc_traffic_destroy(core);throw V8PackError.invalid("Native traffic rejected connector table")
        }
        nyc_traffic_enable_fleet(core,suv != nil && bus != nil ? 1:0)
        if let stops=index.transitStops{
            guard !stops.isEmpty,stops.count<=lanes.count else{nyc_traffic_destroy(core);throw V8PackError.invalid("Transit stop count")}
            let values=stops.map{NYCTransitStop(lane:$0.lane,s:$0.s)}
            guard values.withUnsafeBufferPointer({nyc_traffic_set_transit_stops(core,$0.baseAddress,UInt32($0.count))}) != 0 else{
                nyc_traffic_destroy(core);throw V8PackError.invalid("Transit stop table")
            }
        }
        if let lines=index.transitLines{
            guard !lines.isEmpty,lines.count<=64,lines.allSatisfy({$0.count>=2 && $0.count<=512}) else{
                nyc_traffic_destroy(core);throw V8PackError.invalid("Transit line count")
            }
            var words:[UInt32]=[1,UInt32(lines.count)]
            for leg in lines{words.append(UInt32(leg.count));words.append(contentsOf:leg)}
            guard words.withUnsafeBufferPointer({nyc_traffic_set_transit_lines(core,$0.baseAddress,UInt32($0.count))}) != 0 else{
                nyc_traffic_destroy(core);throw V8PackError.invalid("Transit lines")
            }
        }
        do {
            if let p=index.pedestrians {
                let url=directory.appendingPathComponent("pedestrian-routes.json")
                guard ["nyc-native-pedestrians.v1","nyc-native-pedestrians.v2"].contains(p.schema),p.bytes>0,p.bytes<=64*1024*1024,
                      try url.resourceValues(forKeys:[.fileSizeKey]).fileSize==p.bytes else{throw V8PackError.invalid("Pedestrian route span")}
                let raw=try Data(contentsOf:url)
                guard raw.count==p.bytes,SHA256.hash(data:raw).map({String(format:"%02x",$0)}).joined()==p.sha256 else{throw V8PackError.invalid("Pedestrian route checksum")}
                let rows=try JSONDecoder().decode([[Double]].self,from:raw)
                guard rows.count==p.count, p.schema != "nyc-native-pedestrians.v1" || rows.allSatisfy({$0.count>4 && $0[4] != 2}) else{throw V8PackError.invalid("Pedestrian route count/schema")}
                let luIndex=directory.appendingPathComponent("world-land-use.index.json")
                let luRaw=directory.appendingPathComponent("world-land-use.rgba")
                let hasIndex=FileManager.default.fileExists(atPath:luIndex.path)
                let hasRaw=FileManager.default.fileExists(atPath:luRaw.path)
                guard hasIndex==hasRaw else{throw V8PackError.invalid("Incomplete population land-use pack")}
                var landUse:V13PopulationLandUse?
                if hasIndex{
                    let size=try luIndex.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
                    guard size>0,size<=4096 else{throw V8PackError.invalid("Population land-use metadata size")}
                    let m=try JSONDecoder().decode(V13PopulationLandUseIndex.self,from:Data(contentsOf:luIndex))
                    guard m.schema=="nyc-land-use.v1",m.width==1024,m.height==1664,m.bytes==1024*1664*4,
                          m.minX == -14000,m.maxX==18000,m.minZ == -24000,m.maxZ==28000,
                          try luRaw.resourceValues(forKeys:[.fileSizeKey]).fileSize==m.bytes else{throw V8PackError.invalid("Population land-use metadata")}
                    let bytes=try Data(contentsOf:luRaw,options:.mappedIfSafe)
                    guard SHA256.hash(data:bytes).map({String(format:"%02x",$0)}).joined()==m.sha256,
                          let decoded=V13PopulationLandUse(data:bytes) else{throw V8PackError.invalid("Population land-use digest")}
                    landUse=decoded
                }
                pedestrians=try V12PedestrianSimulation(rows:rows,landUse:landUse)
            }else{pedestrians=nil} // old V11 packs remain readable
        }catch{nyc_traffic_destroy(core);throw error}
        self.core=V12ActorCore(traffic:core,pedestrians:pedestrians)
        meshes=V12ActorMeshes(mesh:data,taxiMesh:taxi,taxiVertices:index.taxi.vertices,vertexCount:index.vertices,suvMesh:suv,busMesh:bus,busSign:sign,hasBusInterior:interior>0,busInteriorVertices:interior,suvVertices:index.suv?.vertices ?? 0,busVertices:index.bus?.vertices ?? 0,simulatedStops:simulatedStops)
    }
}

/// Value-only actor data consumed by render and audio. Arrays are copy-on-write.
struct V12ActorPresentation {
    let traffic:[NYCTrafficPose]
    let pedestrians:[V12PedestrianPose]
    let signals:[NYCTrafficSignalPose]
    let busDoors:[UInt32:Float]
    let busIndicators:[UInt32:UInt32]
    let elapsed:Double
    var fleetEnabled=false
    var roadFamilies:[UInt32:UInt32]=[:]
    var trafficGround:[UInt32:Float]=[:]
    var trafficSurface:[UInt32:V15TrafficSurface]=[:]
    var surveyedDomain=false
    var simulatedStops:[V14SimulatedBusStop]=[]
    var stopGround:[Int:Float]=[:]
    var transitVehicles:[V15TransitVehicle]=[]
    var civilian:V15CivilianLocalSnapshot?=nil
    /// Only the simulation owner samples native cells. A legacy world does
    /// not execute actor height queries. In mixed domains, missing surveyed
    /// surfaces suppress presentation instead of inventing a zero height.
    func grounded(world:OpaquePointer)->Self{
        guard nyc_world_has_surveyed_ground(world) != 0 else{return self}
        func sample(_ x:Double,_ z:Double)->Double?{
            var y=0.0
            let result=nyc_world_actor_ground(world,x,z,&y)
            return result != 0 && y.isFinite ? y:nil
        }
        var heights=[UInt32:Float]()
        var supports=[UInt32:V15TrafficSurface]()
        var busFrames=[UInt32:NYCBusFrame]()
        let visibleTraffic=traffic.filter{p in
            guard let y=sample(Double(p.x),Double(p.z)) else{return false}
            let kind=nyc_traffic_vehicle_kind(p.id,fleetEnabled ? 1:0)
            if kind==3{
                var frame=NYCBusFrame()
                guard nyc_world_bus_frame(world,Double(p.x),Double(p.z),Double(p.heading),&frame) != 0 else{return false}
                busFrames[p.id]=frame
                heights[p.id]=Float(frame.y)
                let support=V15TrafficSurface(center:y,pitch:frame.pitch,roll:frame.roll,residual:frame.residual,supportHeight:frame.y)
                if support.valid{supports[p.id]=support}
                return true
            }
            heights[p.id]=Float(y)
            var profile=NYCRoadDriveProfile()
            let family=roadFamilies[p.id]
            let footprint:V15TrafficSurface.Footprint? = family.flatMap{value in
                guard nyc_road_drive_profile(value,&profile) != 0 else{return nil}
                return .init(halfTrack:profile.halfTrack,halfWheelbase:profile.halfWheelbase)
            } ?? V15TrafficSurface.Footprint.source(kind:kind)
            if let footprint{
                let fit=V15TrafficSurface.assess(position:SIMD2(Double(p.x),Double(p.z)),heading:Double(p.heading),footprint:footprint){point in
                    var h=0.0
                    return nyc_world_actor_ground(world,point.x,point.y,&h)==2 ? h:nil
                }
                if case .supported(let support)=fit{supports[p.id]=support}
            }
            return true
        }
        let visiblePeople=pedestrians.compactMap{p -> V12PedestrianPose? in
            var q=p
            if let bus=p.supportBusID {
                guard var frame=busFrames[bus] else{return nil}
                let yaw=Double.pi-frame.heading,cs=cos(yaw),sn=sin(yaw)
                let dx=p.x-frame.x,dz=p.z-frame.z
                let lx=dx*cs-dz*sn,lz=dx*sn+dz*cs
                var point=NYCBusPoint()
                guard nyc_bus_frame_point(&frame,lx,0.49,lz,&point) != 0 else{return nil}
                let blend=max(0,min(1,p.supportBlend))
                let ground:Double
                if blend>=1{ground=point.y}
                else{
                    guard let base=sample(p.x,p.z) else{return nil}
                    ground=base+(point.y-base)*blend
                }
                q = .init(id:p.id,x:p.x+(point.x-p.x)*blend,z:p.z+(point.z-p.z)*blend,
                          heading:p.heading,speed:p.speed,distance:p.distance,
                          elevation:p.elevation,inTransit:p.inTransit,
                          groundOffset:ground-p.elevation,supportBusID:bus,supportBlend:blend)
            }else{
                guard let h=sample(p.x,p.z) else{return nil}
                q.groundOffset=h
            }
            return q
        }
        let surveyedTransit=transitVehicles.compactMap { vehicle -> V15TransitVehicle? in
            guard heights[vehicle.id] != nil else { return nil }
            var result=vehicle
            result.surveyedGround=V15TransitGround.sample(position:vehicle.position,heading:vehicle.heading) { point in
                var height=0.0
                // A legacy cell may render normally but must not produce a
                // surveyed slope receipt. Never extrapolate into a missing cell.
                return nyc_world_actor_ground(world,point.x,point.y,&height)==2 ? height:nil
            }
            return result
        }
        var stopHeights=[Int:Float]()
        let observer=nyc_world_stats(world)
        let localStops=simulatedStops.filter{
            abs($0.position.x-observer.x)<=175 && abs($0.position.y-observer.z)<=175 &&
            hypot($0.position.x-observer.x,$0.position.y-observer.z)<=175
        }
        for stop in localStops {
            if let h=sample(stop.position.x,stop.position.y){stopHeights[stop.lane]=Float(h)}
        }
        return Self(traffic:visibleTraffic,pedestrians:visiblePeople,signals:signals,busDoors:busDoors,busIndicators:busIndicators,elapsed:elapsed,fleetEnabled:fleetEnabled,roadFamilies:roadFamilies,trafficGround:heights,trafficSurface:supports,surveyedDomain:true,simulatedStops:localStops,stopGround:stopHeights,transitVehicles:surveyedTransit,civilian:civilian)
    }
    func groundY(for id:UInt32)->Float{trafficGround[id] ?? 0}
    func renderGroundY(for id:UInt32)->Float{
        trafficSurface[id].map{Float($0.supportHeight)} ?? groundY(for:id)
    }
    func renderAngles(for id:UInt32)->SIMD2<Float>{trafficSurface[id]?.shaderAngles ?? .zero}
    func stopHeight(lane:Int)->Float?{surveyedDomain ? stopGround[lane]:0}
    var audioSources:[V12AudioSource] {
        let vehicles=traffic.map{p in V12AudioSource(id:p.id,x:Double(p.x),y:Double(groundY(for:p.id))+0.6,z:Double(p.z),speed:Double(p.speed),kind:nyc_traffic_vehicle_kind(p.id,fleetEnabled ? 1:0)==3 ? .bus:.car)}
        let people=pedestrians.filter{abs($0.elevation)<0.2}.map{p in V12AudioSource(id:p.id,x:p.x,y:p.groundOffset+0.15,z:p.z,speed:p.speed,kind:.pedestrian)}
        return vehicles+people
    }
    static let empty=Self(traffic:[],pedestrians:[],signals:[],busDoors:[:],busIndicators:[:],elapsed:0)
}

/// Worker validates the pack and transfers ownership exactly once. The
/// simulation owner alone advances/destroys the CPU graph; render only gets mesh bytes.
final class V12ActorSimulation {
    private let loadMailbox=V15ActorLoadMailbox<Result<V12LoadedActors,Error>>()
    private var admission=V15ActorLoadAdmission()
    private let assetDirectory:URL
    private let reserveActor:((Int)->V8StreamPermit?)?
    var loadAdmission:V15ActorLoadAdmission.Snapshot{admission.snapshot}
    private var assets:V12ActorCore?
    private var pendingMeshes:V12ActorMeshes?
    private var pendingRestore:V12ActorCheckpoint?
    private let capturesCheckpoint:Bool
    private let requestedRoadMask:UInt32
    private(set) var checkpoint:V12ActorCheckpoint?
    private(set) var restoreRejected=false
    func takeMeshes()->V12ActorMeshes? {
        let value=pendingMeshes;pendingMeshes=nil;return value
    }
    var presentation:V12ActorPresentation {
        // One actor tick of presentation latency, no extrapolation into traffic.
        let a=actorClock.presentationFraction
        let smooth=pedestrianPoses.map{p -> V12PedestrianPose in
            guard let old=previousPedestrians[p.id],hypot(p.x-old.x,p.z-old.z)<=0.35 else{return p}
            let delta=atan2(sin(p.heading-old.heading),cos(p.heading-old.heading))
            return .init(id:p.id,x:old.x+(p.x-old.x)*a,z:old.z+(p.z-old.z)*a,
                         heading:old.heading+delta*a,speed:old.speed+(p.speed-old.speed)*a,
                         distance:old.distance+(p.distance-old.distance)*a)
        }
        var visible=V13TransitMotion.compose(street:smooth,motions:transitMotions,tick:trafficStats.tick,fraction:a)
        if hasBusInterior {
            let byID=Dictionary(uniqueKeysWithValues:poses.map{($0.id,$0)})
            var used=Set(visible.map(\.id))
            for r in onboardPassengers where !used.contains(r.id){
                guard let bus=byID[r.bus],hypot(Double(bus.x)-observer.x,Double(bus.z)-observer.y)<=45,
                      let pose=V13TransitMotion.onboard(r,busX:Double(bus.x),busZ:Double(bus.z),heading:Double(bus.heading)) else{continue}
                visible.append(pose);used.insert(r.id)
            }
        }
        return .init(traffic:poses,pedestrians:visible,signals:signalPoses,busDoors:busDoors,busIndicators:busIndicators,elapsed:actorClock.committed,fleetEnabled:fleetEnabled,roadFamilies:roadFamilies,simulatedStops:simulatedStops,transitVehicles:transitVehicles,civilian:localCivilianSnapshot())
    }
    private var cachedCivilianSnapshot:V15CivilianLocalSnapshot?
    private var civilianLastKey:V12PedestrianSimulation.CivilianSnapshotKey?
    private func localCivilianSnapshot()->V15CivilianLocalSnapshot?{
        guard let pedestrians=assets?.pedestrians else{
            cachedCivilianSnapshot=nil
            civilianLastKey=nil
            return nil
        }
        let key=pedestrians.civilianSnapshotKey
        if civilianLastKey==key{return cachedCivilianSnapshot}
        let snapshot=pedestrians.civilianLocalSnapshot
        cachedCivilianSnapshot=snapshot.valid ? snapshot:nil
        civilianLastKey=key
        return cachedCivilianSnapshot
    }
    private var previousPedestrians:[UInt32:V12PedestrianPose]=[:]
    private var transitMotions:[V13TransitMotion]=[]
    private var onboardPassengers:[V12PedestrianCheckpoint.Passenger]=[]
    private var hasBusInterior=false
    private var simulatedStops:[V14SimulatedBusStop]=[]
    private var fleetEnabled=false
    private var observer=SIMD2<Double>.zero
    var populationMetrics:(target:Int,scheduled:Int,trips:UInt64,arrivals:UInt64) {
        guard let p=assets?.pedestrians else{return (0,0,0,0)}
        return (p.scheduledTarget,p.scheduledPeople,p.plannedTrips,p.arrivals)
    }
    var civilianScheduleMetrics:(expanded:UInt64,discovered:UInt64,activities:Int,purposes:[Int:Int],
                                 events:V15CivilianEventJournal.Totals,consistent:Bool){
        guard let p=assets?.pedestrians else{return (0,0,0,[:],.init(),true)}
        let activities=p.civilianActivities
        var counts=[Int:Int]()
        for item in activities{counts[item.purpose.rawValue,default:0]+=1}
        return (p.itineraryExpanded,p.itineraryDiscovered,activities.count,counts,
                p.civilianEvents.totals,p.civilianEvents.consistent(with:activities))
    }
    var pedestrianSeparationMetrics:(checks:UInt64,conflicts:UInt64,headOnYields:UInt64){
        guard let p=assets?.pedestrians else{return (0,0,0)}
        return (p.reservationChecks,p.reservationConflicts,p.headOnYields)
    }
    var crossingMetrics:(active:Int,entries:UInt64,waits:UInt64) {
        guard let p=assets?.pedestrians else{return (0,0,0)}
        return (p.crossingCount,p.crossingEntries,p.crossingWaits)
    }
    private var signalPoses:[NYCTrafficSignalPose]=[]
    private var busDoors:[UInt32:Float]=[:]
    private var busIndicators:[UInt32:UInt32]=[:]
    private var transitVehicles:[V15TransitVehicle]=[]
    // The simulation owner is the sole caller of these passenger methods.
    // No SwiftUI or renderer thread receives the traffic handle.
    func playerBoardCandidate(x:Double,z:Double)->V15TransitVehicle?{
        guard fleetEnabled,hasBusInterior,let pedestrians=assets?.pedestrians,
              x.isFinite,z.isFinite,abs(x)<=1e6,abs(z)<=1e6 else{return nil}
        let player=SIMD2(x,z)
        return transitVehicles.filter{
            guard $0.readyAtOrigin,pedestrians.availablePlayerSeat(bus:$0.id) != nil,
                  hypot($0.doorPosition.x-x,$0.doorPosition.y-z)<=2 else{return false}
            return pedestrians.passengerCurbCandidates(doorX:$0.doorPosition.x,doorZ:$0.doorPosition.y)
                .contains{hypot($0.x-player.x,$0.y-player.y)<=1.5}
        }.min{
            let a=hypot($0.doorPosition.x-x,$0.doorPosition.y-z)
            let b=hypot($1.doorPosition.x-x,$1.doorPosition.y-z)
            return a==b ? $0.id<$1.id:a<b
        }
    }

    func leasePlayerPassenger(candidate:V15TransitVehicle,x:Double,z:Double)->NYCTransitPassengerPose?{
        guard let core=assets,let pedestrians=core.pedestrians,
              let current=playerBoardCandidate(x:x,z:z),current.id==candidate.id,
              current.originLane==candidate.originLane,current.destinationLane==candidate.destinationLane,
              let origin=UInt32(exactly:current.originLane),let destination=UInt32(exactly:current.destinationLane),
              let seat=pedestrians.reservePlayerSeat(bus:current.id) else{return nil}
        var pose=NYCTransitPassengerPose()
        let result=nyc_traffic_passenger_board(core.traffic,current.id,origin,destination,UInt32(seat),x,z,&pose)
        guard result==NYC_PASSENGER_OK else{
            _=pedestrians.releasePlayerSeat(bus:current.id,seat:seat)
            return nil
        }
        return pose
    }

    func currentPlayerPassenger(token:UInt64)->NYCTransitPassengerPose?{
        guard let core=assets else{return nil}
        var pose=NYCTransitPassengerPose()
        guard nyc_traffic_passenger_pose(core.traffic,token,&pose)==NYC_PASSENGER_OK else{return nil}
        return pose
    }

    func playerPassengerExit(token:UInt64,apply:Bool)->NYCTransitPassengerPose?{
        guard let core=assets,let pedestrians=core.pedestrians else{return nil}
        var pose=NYCTransitPassengerPose()
        guard nyc_traffic_passenger_exit(core.traffic,token,apply ? 1:0,&pose)==NYC_PASSENGER_OK else{return nil}
        if apply,!pedestrians.releasePlayerSeat(bus:pose.actor,seat:Int(pose.seat)){
            error="Player cabin seat ownership mismatch"
            return nil
        }
        return pose
    }

    func abortPlayerPassenger(_ pose:NYCTransitPassengerPose)->Bool{
        guard let core=assets,let pedestrians=core.pedestrians,
              nyc_traffic_passenger_abort(core.traffic,pose.token) != 0 else{return false}
        return pedestrians.releasePlayerSeat(bus:pose.actor,seat:Int(pose.seat))
    }

    func passengerExitCandidates(_ pose:NYCTransitPassengerPose)->[SIMD2<Double>]{
        assets?.pedestrians?.passengerCurbCandidates(doorX:pose.doorX,doorZ:pose.doorZ) ?? []
    }
    private var signalBuffer=[NYCTrafficSignalPose](repeating:NYCTrafficSignalPose(),count:Int(NYC_TRAFFIC_SIGNAL_CAPACITY))
    private var actorClock=V15ActorQuantumClock()
    private var poses:[NYCTrafficPose]=[]
    private var copyBuffer=[NYCTrafficPose](repeating:NYCTrafficPose(),count:Int(NYC_TRAFFIC_CAPACITY))
    private var observations:[V12EntityObservation]=[]
    private(set) var revision:UInt64=0
    private(set) var simulationMS:Double=0
    private(set) var peakSimulationMS:Double=0
    private(set) var skippedFrames:UInt64=0
    private(set) var rejectedActorTicks:UInt64=0
    private(set) var consecutiveActorRejects:UInt64=0
    private(set) var recoveredActorStalls:UInt64=0
    private(set) var rejectionLedger=V15ActorRejectionLedger()
    private(set) var preLeaseRetirements:UInt64=0
    private(set) var completedCrossingRecoveries:UInt64=0
    private(set) var remainingCrossingRecoveries:UInt64=0
    private(set) var pedestrianWork=(near:UInt64(0),far:UInt64(0),checks:UInt64(0),rebuilds:UInt64(0),candidates:UInt64(0))
    func resetFraction(){actorClock.resetFraction();previousPedestrians.removeAll(keepingCapacity:true)}
    private(set) var dynamicCircles:[NYCDynamicCircle]=[]
    private(set) var dynamicVehicles:[NYCObstacle]=[]
    private var roadFamilies:[UInt32:UInt32]=[:]
    private(set) var trafficStats=NYCTrafficStats()
    private(set) var pedestrianPoses:[V12PedestrianPose]=[]
    private(set) var pedestrianMetrics=(spawned:0,retired:0,transitions:0)
    private(set) var error:String?
    init(directory:URL,restore:V12ActorCheckpoint?=nil,capturesCheckpoint:Bool=false,reserve:((Int)->V8StreamPermit?)?=nil,roadMask:UInt32=0){
        pendingRestore=restore;self.capturesCheckpoint=capturesCheckpoint;requestedRoadMask=roadMask
        assetDirectory=directory;reserveActor=reserve
        requestAssets(now:ProcessInfo.processInfo.systemUptime)
    }
    deinit{loadMailbox.close()}
    private func requestAssets(now:Double){
        guard assets==nil,let token=admission.begin(now:now) else{return}
        let permit=reserveActor?(0)
        if reserveActor != nil && permit==nil{
            _=admission.denied(token,now:now)
            error=admission.terminal ? "Actor asset admission exhausted":"Actor asset admission deferred"
            if admission.terminal && pendingRestore != nil{restoreRejected=true;pendingRestore=nil}
            return
        }
        guard loadMailbox.arm(token),admission.admitted(token) else{
            permit?.finish()
            loadMailbox.close();admission.retire()
            error="Actor loader transaction rejected"
            if pendingRestore != nil{restoreRejected=true;pendingRestore=nil}
            return
        }
        let directory=assetDirectory
        let mailbox=loadMailbox
        DispatchQueue.global(qos:.userInitiated).async{[weak mailbox,permit] in
            defer{permit?.finish()}
            let result=Result{try V12LoadedActors(directory:directory)}
            _=mailbox?.publish(result,token:token)
        }
    }
    private func capture(core:V12ActorCore)->V12ActorCheckpoint?{
        var meta=NYCTrafficCheckpointMeta()
        var rows=[NYCTrafficCheckpointCar](repeating:NYCTrafficCheckpointCar(),count:Int(NYC_TRAFFIC_CAPACITY))
        let mask=nyc_traffic_road_family_mask(core.traffic)
        var policy=NYCTrafficFleetPolicy()
        let count=rows.withUnsafeMutableBufferPointer{buffer in
            Int(mask==0 ? nyc_traffic_capture(core.traffic,&meta,buffer.baseAddress,UInt32(buffer.count)) : nyc_traffic_capture_fleet(core.traffic,&policy,&meta,buffer.baseAddress,UInt32(buffer.count)))
        }
        if mask != 0 && (policy.schema != 1 || policy.roadFamilyMask != mask){return nil}
        let cars=rows.prefix(count).map{V12TrafficCheckpoint.Car(slot:$0.slot,id:$0.id,lane:$0.lane,terminalTicks:$0.terminalTicks,link:$0.link,s:$0.s,speed:$0.speed,progress:$0.progress)}
        var traffic=V12TrafficCheckpoint(tick:meta.tick,turns:meta.turns,cursor:meta.cursor,nextID:meta.nextID,junctionCursor:meta.junctionCursor,target:meta.target,cars:cars)
        if mask != 0{traffic.roadPolicy = .init(schema:policy.schema,legacyFleetEnabled:policy.legacyFleetEnabled,roadFamilyMask:policy.roadFamilyMask)}
        var words=[UInt32](repeating:0,count:Int(NYC_TRAFFIC_TRIP_WORD_CAPACITY))
        let tripCount=words.withUnsafeMutableBufferPointer{Int(nyc_traffic_capture_trips(core.traffic,$0.baseAddress,UInt32($0.count)))}
        guard tripCount>=3 else{return nil}
        traffic.tripWords=Array(words.prefix(tripCount))
        let value=V12ActorCheckpoint(traffic:traffic,pedestrians:core.pedestrians?.capture(),elapsed:actorClock.committed)
        return value.valid ? value:nil
    }
    private func restore(_ saved:V12ActorCheckpoint,core:V12ActorCore)->Bool{
        guard saved.valid else{return false}
        if let p=saved.pedestrians {
            guard core.pedestrians?.canRestore(p)==true else{return false}
        }
        let t=saved.traffic
        var meta=NYCTrafficCheckpointMeta(tick:t.tick,turns:t.turns,cursor:t.cursor,nextID:t.nextID,junctionCursor:t.junctionCursor,target:t.target)
        let rows=t.cars.map{NYCTrafficCheckpointCar(slot:$0.slot,id:$0.id,lane:$0.lane,terminalTicks:$0.terminalTicks,link:$0.link,s:$0.s,speed:$0.speed,progress:$0.progress)}
        let mask=nyc_traffic_road_family_mask(core.traffic)
        guard (t.roadPolicy?.roadFamilyMask ?? 0)==mask else{return false}
        var policy=NYCTrafficFleetPolicy(schema:1,legacyFleetEnabled:t.roadPolicy?.legacyFleetEnabled ?? 0,roadFamilyMask:mask)
        guard rows.withUnsafeBufferPointer({buffer in
            mask==0 ? nyc_traffic_restore(core.traffic,&meta,buffer.baseAddress,UInt32(buffer.count)) : nyc_traffic_restore_fleet(core.traffic,&policy,&meta,buffer.baseAddress,UInt32(buffer.count))
        }) != 0 else{return false}
        if let words=t.tripWords {
            guard words.withUnsafeBufferPointer({nyc_traffic_restore_trips(core.traffic,$0.baseAddress,UInt32($0.count))}) != 0 else{
                // Reject the continuation without retaining a partial actor restore.
                var empty=NYCTrafficCheckpointMeta(tick:0,turns:0,cursor:0,nextID:1,junctionCursor:0,target:0)
                if mask==0{_ = nyc_traffic_restore(core.traffic,&empty,nil,0)}
                else{_ = nyc_traffic_restore_fleet(core.traffic,&policy,&empty,nil,0)}
                return false
            }
        }
        if let p=saved.pedestrians { _ = core.pedestrians?.restore(p) }
        return actorClock.restore(saved.elapsed)
    }
    func advance(stats:NYCWorldStats,dt:Double,target:UInt32,pedestrianTarget:Int,playerRadius:Double,populationHour:Double?=nil,populationRain:Double=0,parkedRoads:[V12ParkedSedan]=[],parkedVehicles:[V13ParkedVehicle]=[]) -> [V12EntityObservation] {
        requestAssets(now:ProcessInfo.processInfo.systemUptime)
        var restored=false
        if let (token,received)=loadMailbox.take(),admission.received(token) {
            switch received {
            case .success(let value):
                // Validate the native policy before making either the core
                // or meshes visible. A failed policy must never resume on
                // the next pulse using an accidentally published core.
                guard nyc_traffic_configure_road_families(value.core.traffic,requestedRoadMask) != 0 else{
                    _=admission.reject(token,reason:.nativePolicy)
                    error="V15 road family policy rejected";restoreRejected=true;pendingRestore=nil
                    return []
                }
                if let saved=pendingRestore {
                    restored=restore(saved,core:value.core)
                    restoreRejected = !restored
                    pendingRestore=nil
                }
                guard admission.validated(token) else{return []}
                assets=value.core;pendingMeshes=value.meshes
                simulatedStops=value.meshes.simulatedStops
                hasBusInterior=value.meshes.hasBusInterior
                fleetEnabled=value.meshes.suvMesh != nil && value.meshes.busMesh != nil
                error=nil
            case .failure(let e):
                _=admission.reject(token,reason:.invalidAsset)
                error=e.localizedDescription
                if pendingRestore != nil{restoreRejected=true;pendingRestore=nil}
            }
        }
        guard let assets else { return [] }
        observer = .init(stats.x,stats.z)
        let quantum=V15ActorQuantumClock.quantum
        let shouldStep=actorClock.offer(dt)
        // A requested population target is not committed until an actor
        // quantum is admitted; a restore-only or rejected pulse must not
        // overwrite the native target held by the last committed checkpoint.
        guard shouldStep || restored else{skippedFrames &+= 1;return observations}
        let start=ProcessInfo.processInfo.systemUptime
        var stepped=false
        if shouldStep {
            var obstacles=[NYCDynamicCircle]()
            if playerRadius>0 {obstacles.append(.init(x:Float(stats.x),z:Float(stats.z),radius:Float(playerRadius)))}
            for parked in parkedRoads where parked.valid{obstacles.append(.init(x:Float(parked.x),z:Float(parked.z),radius:Float(parked.radius)))}
            for p in parkedVehicles where p.valid{obstacles.append(.init(x:Float(p.x),z:Float(p.z),radius:Float(p.radius)))}
            let accepted=obstacles.withUnsafeBufferPointer{nyc_traffic_set_obstacles(assets.traffic,$0.baseAddress,UInt32($0.count))}
            // Single simulation owner: restore active crossing leases, advance
            // pedestrians (which may acquire more), then advance the vehicles.
            // An active conflicting lease fails closed before either population moves.
            if accepted != 0 && (assets.pedestrians?.crossingCount ?? 0)>0 {
                preLeaseRetirements &+= UInt64(assets.pedestrians?.retireOutsideObserver(x:stats.x,z:stats.z) ?? 0)
            }
            let entry:(V12PedestrianRoute)->Bool = {r in
                nyc_traffic_try_crossing_entry(assets.traffic,r.ax,r.az,r.bx,r.bz) != 0
            }
            // Renew every active route as one transaction. A late conflict
            // must not erase the previous lease set or leave a partial prefix.
            // Invalid obstacles never enter the lease transaction.
            var crossingsAccepted=false
            if accepted != 0{
                let renewSegments:([V12PedestrianSimulation.CrossingSegment])->Bool = {segments in
                    let corridors=segments.map{
                        NYCTrafficCrossingSegment(ax:$0.ax,az:$0.az,bx:$0.bx,bz:$0.bz)
                    }
                    return corridors.withUnsafeBufferPointer{
                        nyc_traffic_replace_crossings(assets.traffic,$0.baseAddress,UInt32($0.count)) != 0
                    }
                }
                let renew:([V12PedestrianRoute])->Bool = {routes in
                    renewSegments(routes.map{.init($0)})
                }
                crossingsAccepted=renew(assets.pedestrians?.activeCrossingRoutes ?? [])
                if !crossingsAccepted,let pedestrians=assets.pedestrians{
                    let corrected=pedestrians.recoverCompletedCrossings(
                        available:{r in nyc_traffic_crossing_available(assets.traffic,r.ax,r.az,r.bx,r.bz) != 0},
                        curbClear:{x,z in nyc_traffic_curb_clear(assets.traffic,x,z) != 0},
                        renew:renew,allowEntryRollback:true)
                    if corrected>0{
                        completedCrossingRecoveries &+= UInt64(corrected)
                        crossingsAccepted=true
                    }else{
                        // An occupied segment behind every crossing actor
                        // need not block the remaining route. Renew the
                        // still-required corridor transaction atomically;
                        // native rejection preserves the previous set and
                        // the original fail-closed tick behavior.
                        let full=pedestrians.activeCrossingRoutes.map{V12PedestrianSimulation.CrossingSegment($0)}
                        let remaining=pedestrians.remainingCrossingSegments
                        if remaining != full,renewSegments(remaining){
                            remainingCrossingRecoveries &+= 1
                            crossingsAccepted=true
                        }
                    }
                }
            }
            if crossingsAccepted {
                nyc_traffic_set_target(assets.traffic,target)
                previousPedestrians=Dictionary(uniqueKeysWithValues:pedestrianPoses.map{($0.id,$0)})
                let parkedObstacles=obstacles.dropFirst(playerRadius>0 ? 1:0).map{V13PedestrianObstacle(x:Double($0.x),z:Double($0.z),radius:Double($0.radius))}
                assets.pedestrians?.advance(x:stats.x,z:stats.z,dt:quantum,target:pedestrianTarget,playerRadius:playerRadius,hour:populationHour,rain:populationRain,parkedObstacles:parkedObstacles,reserveCrossing:entry)
                nyc_traffic_step(assets.traffic,stats.x,stats.z,quantum)
                _=actorClock.resolve(accepted:true)
                stepped=true
                if rejectionLedger.accept(){recoveredActorStalls &+= 1;consecutiveActorRejects=0}
                if error?.hasPrefix("Traffic snapshot rejected:")==true {error=nil}
            }else{
                rejectedActorTicks &+= 1;consecutiveActorRejects &+= 1
                rejectionLedger.reject(accepted==0 ? .obstacles:.crossing,
                    trafficTick:nyc_traffic_stats(assets.traffic).tick)
                // Do not accumulate presentation time for rejected simulation
                // quanta; do not replay stale backlog after a recovery.
                _=actorClock.resolve(accepted:false)
                previousPedestrians.removeAll(keepingCapacity:true)
                // Distinguish input validation from lease conflicts; do not
                // silently discard active crossings or advance either population.
                error=accepted == 0 ? "Traffic snapshot rejected: obstacles count=\(obstacles.count)" :
                    "Traffic snapshot rejected: active crossing conflict tick=\(nyc_traffic_stats(assets.traffic).tick) active=\(assets.pedestrians?.crossingCount ?? 0)"
            }
        }
        trafficStats=nyc_traffic_stats(assets.traffic)
        let signalCount=signalBuffer.withUnsafeMutableBufferPointer{Int(nyc_traffic_copy_signals(assets.traffic,stats.x,stats.z,$0.baseAddress,UInt32($0.count)))}
        signalPoses.removeAll(keepingCapacity:true)
        signalPoses.append(contentsOf:signalBuffer.prefix(signalCount))
        let count=copyBuffer.withUnsafeMutableBufferPointer{Int(nyc_traffic_copy(assets.traffic,$0.baseAddress,UInt32($0.count)))}
        poses.removeAll(keepingCapacity:true)
        poses.append(contentsOf:copyBuffer.prefix(count))
        busDoors.removeAll(keepingCapacity:true)
        busIndicators.removeAll(keepingCapacity:true)
        transitVehicles.removeAll(keepingCapacity:true)
        for p in poses where fleetEnabled && nyc_traffic_vehicle_kind(p.id,1)==3 {
            let phase=nyc_traffic_bus_door(assets.traffic,p.id)
            if phase>0{busDoors[p.id]=phase}
            let indicator=nyc_traffic_indicator(assets.traffic,p.id)
            if indicator>0{busIndicators[p.id]=indicator}
            var service=NYCTransitServicePose()
            if nyc_traffic_bus_service(assets.traffic,p.id,&service) != 0 {
                let value=V15TransitVehicle(id:p.id,position:SIMD2(Double(p.x),Double(p.z)),
                    heading:Double(p.heading),speed:Double(p.speed),originLane:Int(service.originLane),
                    destinationLane:Int(service.destinationLane),currentLane:Int(service.currentLane),
                    routeCursor:Int(service.cursor),routeCount:Int(service.count),dwell:service.dwell,door:Double(phase))
                if value.valid{transitVehicles.append(value)}
            }
        }
        if let p=assets.pedestrians {
            if stepped {
                var services=[V13TransitService]()
                var liveBuses=Set<UInt32>()
                for v in poses where nyc_traffic_vehicle_kind(v.id,1)==3 {
                    // Old packs never yield a nonzero dwell, and cannot have passengers.
                    liveBuses.insert(v.id)
                    let dwell=nyc_traffic_bus_dwell(assets.traffic,v.id)
                    guard dwell>=10,dwell<=70,busDoors[v.id]==1 else{continue}
                    let heading=Double(v.heading)
                    // Renderer uses pi-heading: local -X curb side, +Z front.
                    let angle=Double.pi-heading
                    let dx = -1.45*cos(angle)+4.86*sin(angle)
                    let dz = 1.45*sin(angle)+4.86*cos(angle)
                    services.append(.init(bus:v.id,token:trafficStats.tick+UInt64(dwell),doorX:Double(v.x)+dx,doorZ:Double(v.z)+dz))
                }
                p.exchangeTransit(services,liveBuses:liveBuses,trafficTick:trafficStats.tick)
            }
            if restored {previousPedestrians.removeAll(keepingCapacity:true)}
            pedestrianPoses=p.poses
            transitMotions=p.transitMotions
            onboardPassengers=p.onboardPassengers
            pedestrianMetrics=(p.spawned,p.retired,p.transitions)
            pedestrianWork=(p.nearUpdates,p.farUpdates,p.avoidanceChecks,p.candidateRebuilds,p.candidateChecks)
        }
        observations.removeAll(keepingCapacity:true)
        dynamicCircles.removeAll(keepingCapacity:true)
        dynamicVehicles.removeAll(keepingCapacity:true)
        roadFamilies.removeAll(keepingCapacity:true)
        for p in poses {
            observations.append(.init(key:.init(kind:.traffic,id:p.id),x:Double(p.x),z:Double(p.z)))
            var spec=NYCTrafficVehicleSpec()
            // The traffic simulation, not a second Swift ID heuristic, owns
            // the actual footprint and admitted family for this snapshot.
            if nyc_traffic_vehicle_spec(assets.traffic,p.id,&spec) != 0 {
                dynamicCircles.append(.init(x:p.x,z:p.z,radius:Float(spec.radius)))
                dynamicVehicles.append(.init(x:p.x,z:p.z,halfX:Float(spec.halfX),halfZ:Float(spec.halfZ),yaw:Float.pi-p.heading))
                if spec.family != UInt32.max && spec.family != 0 {roadFamilies[p.id]=spec.family}
            }else{
                dynamicCircles.append(.init(x:p.x,z:p.z,radius:2.2))
                dynamicVehicles.append(.init(x:p.x,z:p.z,halfX:1.04,halfZ:2.25,yaw:Float.pi-p.heading))
            }
        }
        for p in pedestrianPoses {
            observations.append(.init(key:.init(kind:.pedestrian,id:p.id),x:p.x,z:p.z))
            dynamicCircles.append(.init(x:Float(p.x),z:Float(p.z),radius:0.35))
        }
        if capturesCheckpoint {
            // Never publish a new checkpoint from a rejected actor tick.
            checkpoint=consecutiveActorRejects==0 ? capture(core:assets):nil
        }
        revision &+= 1
        simulationMS=(ProcessInfo.processInfo.systemUptime-start)*1000
        peakSimulationMS=max(peakSimulationMS,simulationMS)
        return observations
    }
}
