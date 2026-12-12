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
