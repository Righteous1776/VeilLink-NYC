import Foundation
let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
defer{try? FileManager.default.removeItem(at:root)}
let build=String(repeating:"a",count:40),session=UUID().uuidString
let store=V12CheckpointStore(folder:root,build:build)
let state=V12CheckpointState(observer:.init(x:15,z:30,yaw:0),mode:"walk",heading:0,speed:1,altitude:0,firstPerson:true,tick:120,timeMode:"cycle",weatherMode:"rain",weatherPhase:"rain",cycleElapsed:2,weatherElapsed:2,cloud:0.4,rain:0.3,fog:0.2,water:0.1)
precondition(state.valid)
store.activate(session:session)
store.submit(session:session,epoch:1,frameID:1,state:state)
precondition(store.load()?.sequence==1)
store.submit(session:session,epoch:1,frameID:2,state:state)
precondition(store.load()?.sequence==2)
precondition(store.cachedReadback()?.sequence==2)
store.submit(session:session,epoch:1,frameID:1,state:state)
precondition(store.load()?.sequence==2)
let other=V12CheckpointStore(folder:root,build:String(repeating:"b",count:40))
precondition(other.load()==nil)
other.activate(session:session);other.submit(session:session,epoch:1,frameID:3,state:state)
precondition(other.load()==nil && other.error() != nil)
precondition(store.load()?.sequence==2)
try Data("corrupt".utf8).write(to:root.appendingPathComponent("B.json"),options:.atomic)
// Cache represents prior successful readback, not a new disk inspection.
precondition(store.cachedReadback()?.sequence==2)
precondition(store.load()?.sequence==1)
precondition(store.cachedReadback()?.sequence==1)
store.submit(session:session,epoch:1,frameID:3,state:state)
precondition(store.load()?.sequence==3)
let replacement=UUID().uuidString
store.activate(session:replacement)
precondition(store.cachedReadback()?.session==session)
store.submit(session:session,epoch:1,frameID:4,state:state)
precondition(store.load()?.sequence==3)
store.submit(session:replacement,epoch:2,frameID:1,state:state)
precondition(store.load()?.session==replacement && store.cachedReadback()?.epoch==2)
print("V13 cached disk evidence, explicit revalidation and retired session isolation PASS")
print("V12 V3 checkpoint: atomic slots, checksum fallback, monotonic sequence, stale receipt, session and build isolation PASS")
let migratedBuild=String(repeating:"c",count:40)
let migratedSession=UUID().uuidString
let migrated=V12CheckpointStore(folder:root,build:migratedBuild,compatiblePredecessors:[build])
let beforeMigration=store.load()
precondition(beforeMigration != nil && migrated.load()==beforeMigration)
migrated.activate(session:migratedSession)
migrated.submit(session:migratedSession,epoch:1,frameID:1,state:state)
let newRecord=migrated.load()
precondition(newRecord?.build==migratedBuild && newRecord?.sequence==(beforeMigration!.sequence+1))
precondition(newRecord?.state==state)
let unknown=V12CheckpointStore(folder:root,build:String(repeating:"d",count:40))
precondition(unknown.load()==nil)
print("V13 exact compatible predecessor checkpoint upgrade and unknown-build isolation PASS")

let sedan=V13SedanContinuation(pitch:0.05,roll:0.03,heave:0.01,steering:0.2,wheel:1,pitchVelocity:0.1,rollVelocity:0.2,heaveVelocity:0.03,reverse:true)
let sedanMotion=V12PlayerMotionState(viewYaw:0,look:0,verticalSpeed:0,walkDistance:0,lean:0,wheel:0,crank:0,pitch:0,roll:0,rotor:0,sedan:sedan)
precondition(sedanMotion.valid)
let motionBytes=try JSONEncoder().encode(sedanMotion)
let decodedMotion=try JSONDecoder().decode(V12PlayerMotionState.self,from:motionBytes)
precondition(decodedMotion==sedanMotion)
var wrongMode=state;wrongMode.motion=sedanMotion
precondition(!wrongMode.valid)
let badSedan=V13SedanContinuation(pitch:1,roll:0,heave:0,steering:0,wheel:0,pitchVelocity:0,rollVelocity:0,heaveVelocity:0,reverse:false)
precondition(!badSedan.valid)
print("V13 sedan suspension and gear checkpoint validation PASS")

let bike=V13ParkedVehicle(mode:"bicycle",x:20,z:30,y:0,heading:0,wheel:1,crank:0.5,rotor:0)
let motor=V13ParkedVehicle(mode:"motorcycle",x:24,z:30,y:0,heading:1,wheel:1,crank:0,rotor:0)
let heli=V13ParkedVehicle(mode:"helicopter",x:50,z:30,y:0.25,heading:0,wheel:0,crank:0,rotor:1)
let parked=V8ObserverCheckpoint(x:15,z:30,yaw:0,parkedVehicles:[bike,motor,heli])
let parkedBytes=try JSONEncoder().encode(parked)
precondition(parked.valid && V8ObserverCheckpoint.decode(parkedBytes)==parked)
precondition(!V8ObserverCheckpoint(x:15,z:30,yaw:0,parkedVehicles:[bike,bike]).valid)
precondition(!V8ObserverCheckpoint(x:15,z:30,yaw:0,parked:.init(x:20,z:30,y:0,heading:0),parkedVehicles:[bike]).valid)

// Surveyed-ground ride parking uses the same absolute support elevation
// domain as road vehicles. The wire format and helicopter limit are unchanged.
func heightRide(_ mode:String,_ height:Double,_ x:Double)->V13ParkedVehicle{
    .init(mode:mode,x:x,z:30,y:height,heading:0,wheel:0.5,crank:0,rotor:0)
}
for mode in ["bicycle","motorcycle"]{
    for height in [-10000.0,-12.25,-0.101,0,0.501,7.5,23.75,10000]{
        let ride=heightRide(mode,height,20)
        precondition(ride.valid,"surveyed parked elevation")
        let observer=V8ObserverCheckpoint(x:15,z:30,yaw:0,parkedVehicles:[ride])
        precondition(observer.schema==1 && observer.valid)
        let bytes=try JSONEncoder().encode(observer)
        precondition(V8ObserverCheckpoint.decode(bytes)==observer)
        let restored=V12CheckpointState(observer:observer,mode:state.mode,heading:state.heading,speed:state.speed,
            altitude:state.altitude,firstPerson:state.firstPerson,tick:state.tick,timeMode:state.timeMode,
            weatherMode:state.weatherMode,weatherPhase:state.weatherPhase,cycleElapsed:state.cycleElapsed,
            weatherElapsed:state.weatherElapsed,cloud:state.cloud,rain:state.rain,fog:state.fog,water:state.water)
        precondition(restored.valid)
        let decoded=try JSONDecoder().decode(V12CheckpointState.self,from:JSONEncoder().encode(restored))
        precondition(decoded==restored)
    }
    for height in [-10000.01,10000.01,Double.nan,Double.infinity,-Double.infinity]{
        precondition(!heightRide(mode,height,20).valid,"invalid elevation rejected")
    }
}
for height in [0.25,0.5]{precondition(heightRide("helicopter",height,50).valid)}
for height in [-1.0,0.249,0.501,8.0,Double.nan]{precondition(!heightRide("helicopter",height,50).valid)}
precondition(!heightRide("unknown",10,20).valid)
print("V15 terrain-compatible parked ground ride checkpoint PASS")

var waterState=state
var regionalWater=V13SurfaceWater()
regionalWater.seed(global:0.6,time:2)
waterState.surfaceWater=regionalWater
precondition(waterState.valid)
let waterStateBytes=try JSONEncoder().encode(waterState)
precondition(try! JSONDecoder().decode(V12CheckpointState.self,from:waterStateBytes)==waterState)
precondition(state.surfaceWater==nil)
let invalidWater=try JSONDecoder().decode(V13SurfaceWater.self,from:Data(#"{"values":[0.1],"fraction":0}"#.utf8))
waterState.surfaceWater=invalidWater
precondition(!waterState.valid)
print("V13 checkpoint regional water extension and malformed grid rejection PASS")

var indoorState=state
indoorState.interior=V13InteriorState()
precondition(indoorState.valid)
let indoorBytes=try JSONEncoder().encode(indoorState)
precondition(try! JSONDecoder().decode(V12CheckpointState.self,from:indoorBytes)==indoorState)
indoorState.interior?.x=99
precondition(!indoorState.valid)
print("V13 indoor checkpoint bounds and roundtrip PASS")

let roadRoot=root.appendingPathComponent("RoadFleet",isDirectory:true)
let roadStore=V12CheckpointStore(folder:roadRoot,build:build)
roadStore.activate(session:session)
var traffic=V12TrafficCheckpoint(tick:0,turns:0,cursor:0,nextID:1,junctionCursor:0,target:0,cars:[])
traffic.roadPolicy = .init(schema:1,legacyFleetEnabled:1,roadFamilyMask:30)
let roadActors=V12ActorCheckpoint(traffic:traffic,pedestrians:nil,elapsed:0)
func roadState(_ family:UInt32,revision:UInt32=1,mask:UInt32=30,speed:Double=3)->V12CheckpointState{
    var motion=sedanMotion
    motion.road = .init(schema:1,family:family,profileRevision:revision)
    var actors=roadActors
    var policyTraffic=actors.traffic
    policyTraffic.roadPolicy = .init(schema:1,legacyFleetEnabled:1,roadFamilyMask:mask)
    actors = .init(traffic:policyTraffic,pedestrians:nil,elapsed:0)
    return .init(observer:.init(x:15,z:30,yaw:0),mode:"sedan",heading:0,speed:speed,
        altitude:0,firstPerson:false,tick:121,timeMode:"cycle",weatherMode:"rain",
        weatherPhase:"rain",cycleElapsed:2,weatherElapsed:2,cloud:0.4,rain:0.3,
        fog:0.2,water:0.1,actors:actors,motion:motion)
}
for family:UInt32 in 1...4{
    let saved=roadState(family)
    precondition(saved.valid && saved.requiresRoadPack && saved.roadMask==30)
    let decoded=try JSONDecoder().decode(V12CheckpointState.self,from:JSONEncoder().encode(saved))
    precondition(decoded==saved)
    roadStore.submit(session:session,epoch:1,frameID:UInt64(family),state:saved)
    precondition(roadStore.load()?.state==saved)
}
precondition(!roadState(1,revision:2).valid)
precondition(!roadState(5).valid)
precondition(!roadState(2,mask:2).valid)
precondition(!roadState(4,speed:100).valid)
let parkedRoad=V12ParkedSedan(x:20,z:30,y:3,heading:0,family:3)
let parkedRoadState=V12CheckpointState(observer:.init(x:15,z:30,yaw:0,parked:parkedRoad),
    mode:"walk",heading:0,speed:0,altitude:0,firstPerson:false,tick:122,timeMode:"cycle",
    weatherMode:"rain",weatherPhase:"rain",cycleElapsed:2,weatherElapsed:2,
    cloud:0.4,rain:0.3,fog:0.2,water:0.1,actors:roadActors)
precondition(parkedRoadState.valid && parkedRoadState.requiresRoadPack)
var missingPolicy=parkedRoadState
missingPolicy.actors=nil
precondition(!missingPolicy.valid)
roadStore.submit(session:session,epoch:1,frameID:5,state:parkedRoadState)
precondition(roadStore.load()?.state==parkedRoadState)
let newSession=UUID().uuidString
roadStore.activate(session:newSession)
precondition(roadStore.load()?.state.observer.parked?.roadFamily==3)
precondition(state.valid && !state.requiresRoadPack && decodedMotion.road==nil)
print("V15 road-family V3 identity, mask, version, legacy and parked disk roundtrip PASS")


// V15 multi-road ownership: explicit family slots, schema migration,
// exact restore identity, no cross-family deletion, no active duplicates.
do{
    func parked(_ family:UInt32,_ x:Double)->V12ParkedSedan{
        .init(x:x,z:60,y:2,heading:0,family:family==0 ? nil:family)
    }
    var fleet=V15ParkedRoadFleet()
    for family:UInt32 in [4,2,0,3,1]{
        precondition(fleet.park(parked(family,Double(family)*10)))
    }
    precondition(fleet.valid && fleet.cars.map(\.roadFamily)==[0,1,2,3,4])
    precondition(!fleet.park(parked(1,100)))
    precondition(!fleet.park(parked(6,100)))
    precondition(fleet.selected(requested:4,fallback:0)==4)
    precondition(fleet.selected(requested:nil,fallback:2)==2)
    precondition(fleet.selected(requested:nil,fallback:99)==0)
    precondition(fleet.others(excluding:2).map(\.roadFamily)==[0,1,3,4])
    let snapshot=V8ObserverCheckpoint(x:15,z:30,yaw:0,roadFleet:fleet)
    precondition(snapshot.schema==2 && snapshot.valid && snapshot.parkedRoads==fleet.cars)
    let snapshotBytes=try JSONEncoder().encode(snapshot)
    precondition(V8ObserverCheckpoint.decode(snapshotBytes)==snapshot)
    let legacy=V8ObserverCheckpoint(x:15,z:30,yaw:0,parked:parked(0,0))
    let legacyBytes=try JSONEncoder().encode(legacy)
    precondition(legacy.schema==1 && legacy.valid && V8ObserverCheckpoint.decode(legacyBytes)==legacy)
    precondition(!V8ObserverCheckpoint(x:15,z:30,yaw:0,parked:parked(1,0),additionalParkedRoads:[parked(1,20)]).valid)
    precondition(!V8ObserverCheckpoint(x:15,z:30,yaw:0,parked:parked(1,0),additionalParkedRoads:[parked(2,1)]).valid)
    precondition(fleet.take(2)?.roadFamily==2 && fleet.take(2)==nil)
    precondition(fleet.cars.map(\.roadFamily)==[0,1,3,4])
    let active=roadState(2)
    func combined(_ observer:V8ObserverCheckpoint,_ source:V12CheckpointState)->V12CheckpointState{
        .init(observer:observer,mode:source.mode,heading:source.heading,speed:source.speed,
              altitude:source.altitude,firstPerson:source.firstPerson,tick:source.tick,
              timeMode:source.timeMode,weatherMode:source.weatherMode,weatherPhase:source.weatherPhase,
              cycleElapsed:source.cycleElapsed,weatherElapsed:source.weatherElapsed,cloud:source.cloud,
              rain:source.rain,fog:source.fog,water:source.water,actors:source.actors,motion:source.motion)
    }
    let multi=combined(.init(x:15,z:30,yaw:0,roadFleet:fleet),active)
    precondition(multi.valid && multi.requiresRoadPack)
    precondition(!combined(snapshot,active).valid)
    precondition(!combined(multi.observer,roadState(2,mask:4)).valid)
    roadStore.submit(session:newSession,epoch:1,frameID:1,state:multi)
    precondition(roadStore.load()?.state==multi)
    print("V15 parked road fleet five slots, schema 1/2, ownership and disk roundtrip PASS")
}


// Dense parked road pairs, rotated bodies, exact segment clearance and
// unchanged schema roundtrip. No native or renderer state is required.
do{
    let a=V12ParkedSedan(x:0,z:60,y:2,heading:0)
    let b=V12ParkedSedan(x:2.4,z:60,y:2,heading:0,family:1)
    let overlap=V12ParkedSedan(x:1.9,z:60,y:2,heading:0,family:1)
    precondition(hypot(a.x-b.x,a.z-b.z)<a.radius+b.radius)
    precondition(a.footprint.gap(b.footprint)>0)
    precondition(a.footprint.gap(overlap.footprint)<0)
    var fleet=V15ParkedRoadFleet()
    precondition(fleet.park(a))
    precondition(!fleet.park(overlap))
    precondition(fleet.park(b))
    let observer=V8ObserverCheckpoint(x:10,z:60,yaw:0,roadFleet:fleet)
    precondition(observer.valid && observer.schema==2)
    let bytes=try JSONEncoder().encode(observer)
    precondition(V8ObserverCheckpoint.decode(bytes)==observer)
    for angle in [0.0,Double.pi/6,Double.pi/3,Double.pi/2,Double.pi]{
        let shape=V15RoadFootprint(x:10,z:20,yaw:angle,halfX:1,halfZ:2)
        func world(_ x:Double,_ z:Double)->SIMD2<Double>{
            .init(10+x*cos(angle)+z*sin(angle),20-x*sin(angle)+z*cos(angle))
        }
        func point(_ x:Double,_ z:Double)->Double{
            let p=world(x,z);return shape.pointGap(x:p.x,z:p.y)
        }
        func segment(_ ax:Double,_ az:Double,_ bx:Double,_ bz:Double)->Double{
            let a=world(ax,az),b=world(bx,bz)
            return shape.segmentGap(ax:a.x,az:a.y,bx:b.x,bz:b.y)
        }
        func transfer(_ ax:Double,_ az:Double,_ bx:Double,_ bz:Double)->Bool{
            let a=world(ax,az),b=world(bx,bz)
            return shape.clearTransfer(ax:a.x,az:a.y,bx:b.x,bz:b.y,radius:0.3,endRadius:0.35)
        }
        precondition(abs(point(0,0)+1)<1e-8)
        precondition(abs(point(1.5,0)-0.5)<1e-8)
        precondition(abs(point(2,3)-sqrt(2))<1e-8)
        precondition(abs(segment(1.5,-4,1.5,4)-0.5)<1e-8)
        precondition(segment(-3,0,3,0)<1e-8)
        precondition(transfer(1.5,-4,1.5,4))
        precondition(!transfer(1.2,-4,1.2,4))
        precondition(!transfer(-3,0,3,0))
        precondition(transfer(1.1,0,2,0))
        precondition(!transfer(1.1,0,1.2,0))
        precondition(!transfer(0,0,2,0))
        let next=world(2.1,0)
        let other=V15RoadFootprint(x:next.x,z:next.y,yaw:angle,halfX:1,halfZ:2)
        precondition(abs(shape.gap(other)-0.1)<1e-8)
        precondition(abs(shape.gap(other)-other.gap(shape))<1e-8)
    }
    let bad=V15RoadFootprint(x:.nan,z:0,yaw:0,halfX:1,halfZ:2)
    precondition(!bad.valid && !bad.clearTransfer(ax:0,az:0,bx:2,bz:0,radius:0.3,endRadius:0.35))
    print("V15 dense parked fleet and continuous OBB transfer PASS")
}


// Family 5 can be represented structurally, but only a matching nonzero
// policy can restore it. Existing family masks and observer schemas stay
// byte-compatible. No production renderer is admitted by this harness.
do{
    let pickup=V12ParkedSedan(x:100,z:60,y:8,heading:0,family:5)
    precondition(pickup.valid && pickup.footprint.halfX==1.20 && pickup.footprint.halfZ==2.88)
    precondition(!roadState(5).valid)
    for speed in [-6.0,0,43]{
        let saved=roadState(5,mask:62,speed:speed)
        precondition(saved.valid && saved.requiresRoadPack && saved.roadMask==62)
        let decoded=try JSONDecoder().decode(V12CheckpointState.self,from:JSONEncoder().encode(saved))
        precondition(decoded==saved)
    }
    precondition(!roadState(5,mask:62,speed:43.001).valid)
    precondition(!roadState(5,mask:62,speed:-6.001).valid)
    precondition(!roadState(5,revision:2,mask:62).valid)
    precondition(!roadState(6,mask:126).valid)
    var fleet=V15ParkedRoadFleet()
    for family:UInt32 in [5,2,4,0,3,1]{
        precondition(fleet.park(.init(x:Double(family)*12,z:60,y:8,heading:0,family:family==0 ? nil:family)))
    }
    precondition(fleet.valid && fleet.cars.count==6 && fleet.cars.map(\.roadFamily)==[0,1,2,3,4,5])
    precondition(!fleet.park(pickup))
    let observer=V8ObserverCheckpoint(x:15,z:30,yaw:0,roadFleet:fleet)
    precondition(observer.schema==2 && observer.valid)
    let bytes=try JSONEncoder().encode(observer)
    precondition(V8ObserverCheckpoint.decode(bytes)==observer)
    let active=roadState(5,mask:62)
    func saved(_ observer:V8ObserverCheckpoint,_ source:V12CheckpointState)->V12CheckpointState{
        .init(observer:observer,mode:source.mode,heading:source.heading,speed:source.speed,
              altitude:source.altitude,firstPerson:source.firstPerson,tick:source.tick,
              timeMode:source.timeMode,weatherMode:source.weatherMode,weatherPhase:source.weatherPhase,
              cycleElapsed:source.cycleElapsed,weatherElapsed:source.weatherElapsed,cloud:source.cloud,
              rain:source.rain,fog:source.fog,water:source.water,actors:source.actors,motion:source.motion)
    }
    precondition(!saved(observer,active).valid)
    precondition(fleet.take(5)?.roadFamily==5)
    precondition(saved(.init(x:15,z:30,yaw:0,roadFleet:fleet),active).valid)
    let pickupOnly=V8ObserverCheckpoint(x:15,z:30,yaw:0,parked:pickup)
    precondition(!saved(pickupOnly,roadState(1)).valid)
    precondition(saved(pickupOnly,roadState(1,mask:62)).valid)
    print("V15 pickup structural identity, six parked slots and exact saved mask PASS")
}


do{
    let folder=root.appendingPathComponent("ExactRecovery",isDirectory:true)
    let exact=V12CheckpointStore(folder:folder,build:build)
    let owner=UUID().uuidString
    exact.activate(session:owner)
    exact.submit(session:owner,epoch:1,frameID:1,state:state)
    let first=exact.load()!
    precondition(exact.exactRecoveryReadback(session:owner)==first)
    exact.submit(session:owner,epoch:1,frameID:2,state:roadState(1))
    let second=exact.load()!
    precondition(second.state != first.state)
    precondition(exact.exactRecoveryReadback(session:owner)==second)
    precondition(exact.exactRecoveryReadback(session:owner,expected:first)==nil)
    precondition(exact.exactRecoveryReadback(session:UUID().uuidString)==nil)
    try Data("corrupt".utf8).write(to:folder.appendingPathComponent("B.json"),options:.atomic)
    // Manual inspection may fall back to A. Automatic recovery refuses because
    // the cached exact record and the reserved sequence no longer agree.
    precondition(exact.load()==first)
    precondition(exact.exactRecoveryReadback(session:owner)==nil)
    precondition(exact.cachedReadback()==first)
    print("V15_EXACT_RECOVERY_DISK PASS same-view state change, owner fence, reserved sequence and safe manual fallback")
}


// The production automatic path verifies on the store's disk lane and
// hands off the full validated record without another synchronous read.
do{
    let folder=root.appendingPathComponent("async-recovery")
    let source=V12CheckpointStore(folder:folder,build:build)
    let owner=UUID().uuidString,successor=UUID().uuidString
    source.activate(session:owner)
    source.submit(session:owner,epoch:1,frameID:1,state:state)
    let initial=source.load()!
    func proof(_ expected:V12CheckpointRecord)->V12CheckpointStore.RecoveryProof?{
        let signal=DispatchSemaphore(value:0)
        var result:V12CheckpointStore.RecoveryProof?
        source.prepareRecovery(session:owner,expected:expected){
            precondition(!Thread.isMainThread)
            result=$0
            signal.signal()
        }
        precondition(signal.wait(timeout:.now()+5) == .success)
        return result
    }
    let stale=proof(initial)!
    source.submit(session:owner,epoch:1,frameID:2,state:state)
    let current=source.load()!
    precondition(current.sequence>initial.sequence)
    precondition(source.transferRecovery(stale,successor:successor)==nil)
    precondition(proof(initial)==nil)
    let verified=proof(current)!
    let unrelated=V12CheckpointStore(folder:folder,build:build)
    precondition(unrelated.transferRecovery(verified,successor:successor)==nil)
    precondition(source.transferRecovery(verified,successor:owner)==nil)
    precondition(source.transferRecovery(verified,successor:"bad-id")==nil)
    let handoff=source.transferRecovery(verified,successor:successor)!
    precondition(handoff.successor==successor && handoff.record==current)
    precondition(source.transferRecovery(verified,successor:UUID().uuidString)==nil)
    source.submit(session:owner,epoch:2,frameID:3,state:state)
    precondition(source.load()==current)
    source.submit(session:successor,epoch:1,frameID:1,state:state)
    let next=source.load()!
    precondition(next.session==successor && next.sequence==current.sequence+1)
    print("V15_ASYNC_EXACT_RECOVERY_HANDOFF PASS disk lane, stale proof, cross-store rejection, one-use transfer, full-state identity and successor write")
}
do{
    let folder=root.appendingPathComponent("async-recovery-corrupt")
    let source=V12CheckpointStore(folder:folder,build:build)
    let owner=UUID().uuidString
    source.activate(session:owner)
    source.submit(session:owner,epoch:1,frameID:1,state:state)
    let initial=source.load()!
    try Data("damaged counter".utf8).write(to:folder.appendingPathComponent("sequence.json"),options:.atomic)
    let signal=DispatchSemaphore(value:0)
    source.prepareRecovery(session:owner,expected:initial){result in
        precondition(result==nil)
        signal.signal()
    }
    precondition(signal.wait(timeout:.now()+5) == .success)
    precondition(source.cachedReadback()==initial)
    print("V15_ASYNC_RECOVERY_CORRUPTION PASS invalid counter cannot produce handoff proof")
}
