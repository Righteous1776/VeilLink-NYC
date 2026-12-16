import Foundation

let root=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
let mass=try V8LinePack(directory:root,kind:.massing)
let staticMesh=try V8LinePack(directory:root,kind:.staticMesh)
guard let world=nyc_world_create() else { fatalError("World allocation failed") }
defer { nyc_world_destroy(world) }
let bridge=V8PhysicsBridge()
let preparedLandmarks=V8PhysicsBridge.prepareLandmarks(directory:root)
precondition(bridge.installed.isEmpty && bridge.versions.isEmpty)
let landmarkStatus=bridge.installLandmarks(preparedLandmarks)
precondition(landmarkStatus.hasPrefix("landmarkCollision parts="),landmarkStatus)
let referenceBridge=V8PhysicsBridge()
precondition(referenceBridge.configureLandmarks(directory:root)==landmarkStatus)
print("V15_LANDMARK_PREPARE_PUBLICATION PASS")
var masses=[V8LineChunk](),ground=[V8LineChunk]()
for x in -2...2 {
    for z in -2...2 {
        let id=V8CellID(x:Int32(x),z:Int32(z))
        masses.append(try mass.read(id));ground.append(try staticMesh.read(id))
    }
}
precondition(bridge.reconcile(world:world,massing:masses,ground:ground)==nil)
var clear=0,collision=0,noGround=0
var sample:(Double,Double)?
for x in stride(from:-100,through:100,by:5) {
    for z in stride(from:-100,through:100,by:5) {
        let p=nyc_world_probe_drive(world,Double(x),Double(z))
        switch p.blocked {
        case UInt32(NYC_DRIVE_CLEAR):
            precondition(p.ready != 0 && p.groundY >= -0.1 && p.groundY <= 0.5)
            clear += 1;sample=(Double(x),Double(z))
        case UInt32(NYC_DRIVE_COLLISION): collision += 1
        case UInt32(NYC_DRIVE_NO_GROUND): noGround += 1
        default: fatalError("Unexpected unavailable installed cell")
        }
    }
}
precondition(clear>0 && collision>0)
guard let sample else { fatalError("No clear Midtown point") }
precondition(bridge.reconcile(world:world,massing:[],ground:[])==nil)
let unloaded=nyc_world_probe_drive(world,sample.0,sample.1)
precondition(unloaded.ready==0 && unloaded.blocked==UInt32(NYC_DRIVE_WAITING))
print("V8 original Midtown physics: clear=\(clear), collision=\(collision), noGround=\(noGround), eviction=PASS")

var inbox=V12PhysicsInbox()
precondition(inbox.offer(.init(epoch:1,massing:masses,ground:ground)))
precondition(inbox.offer(.init(epoch:2,massing:[],ground:[])))
precondition(inbox.replaced==1)
precondition(inbox.take(epoch:1)==nil && inbox.rejected==1)
precondition(inbox.take(epoch:2)==nil)
precondition(!inbox.offer(.init(epoch:3,massing:[masses[0],masses[0]],ground:ground)))
precondition(inbox.offer(.init(epoch:3,massing:masses,ground:ground)))
let batch=inbox.take(epoch:3)!
precondition(bridge.reconcile(world:world,massing:batch.massing,ground:batch.ground)==nil)
precondition(bridge.installed.count==25)
inbox.reset()
precondition(inbox.take(epoch:3)==nil)
print("V12 collision inbox: coalescing, stale scope, duplicate rejection, real cell ingestion PASS")


// Verify actual source boxes against the real C++ ground and flight API.
// Blank massing and explicit test ground isolate the new collision sidecars.
struct CollisionPack:Decodable{let rows:[V14LandmarkBox]}
for scope in ["manhattan","outer"]{
    let pack=try JSONDecoder().decode(CollisionPack.self,from:Data(contentsOf:root.appendingPathComponent("landmark-collision-"+scope+".json")))
    guard let box=pack.rows.first(where:{$0.blocksGround && $0.maxY>5 && $0.maxY<1000 && $0.maxX-$0.minX>1 && $0.maxZ-$0.minZ>1}) else{fatalError("No solid source landmark "+scope)}
    let x=Double(box.minX+box.maxX)*0.5,z=Double(box.minZ+box.maxZ)*0.5
    let cx=Int32(floor(x/64)),cz=Int32(floor(z/64))
    var emptyMass=[V8LineChunk](),testGround=[V8LineChunk]()
    let plane:[SIMD4<Float>]=[.init(0,0,0,0),.init(64,0,0,0),.init(64,0,64,0),.init(0,0,0,0),.init(64,0,64,0),.init(0,0,64,0)]
    for dx in Int32(-1)...1{for dz in Int32(-1)...1{
        let id=V8CellID(x:cx+dx,z:cz+dz)
        emptyMass.append(.init(id:id,vertices:[]));testGround.append(.init(id:id,vertices:plane))
    }}
    guard let fixture=nyc_world_create() else{fatalError("landmark world")}
    defer{nyc_world_destroy(fixture)}
    let collisionBridge=V8PhysicsBridge()
    precondition(collisionBridge.configureLandmarks(directory:root)?.hasPrefix("landmarkCollision parts=")==true)
    precondition(nyc_world_restore_observer(fixture,x,z) != 0)
    collisionBridge.resetAfterWorldRestore()
    precondition(collisionBridge.reconcile(world:fixture,massing:emptyMass,ground:testGround)==nil)
    precondition(nyc_world_probe_drive(fixture,x,z).blocked==UInt32(NYC_DRIVE_COLLISION),scope+" ground")
    var flight=NYCPlayerMotion();flight.mode=5;flight.altitude=min(300,Double(box.minY+box.maxY)*0.5)
    precondition(nyc_world_restore_motion(fixture,&flight,0)==UInt32(NYC_DRIVE_COLLISION),scope+" air")
    precondition(nyc_world_restore_observer(fixture,x,z) != 0)
    collisionBridge.resetAfterWorldRestore()
    precondition(collisionBridge.installed.isEmpty)
    precondition(collisionBridge.reconcile(world:fixture,massing:emptyMass,ground:testGround)==nil)
    precondition(nyc_world_probe_drive(fixture,x,z).blocked==UInt32(NYC_DRIVE_COLLISION),scope+" restored ground")
    precondition(collisionBridge.reconcile(world:fixture,massing:[],ground:[])==nil)
    precondition(nyc_world_probe_drive(fixture,x,z).blocked==UInt32(NYC_DRIVE_WAITING))
    print("V14_LANDMARK_GROUND_AIR \(scope) PASS")
}

// Same-source installed street colliders: test every actual entity center
// through the Swift bridge into C++, not merely manifest intersection.
let streetCollisionURL=root.appendingPathComponent("street-fixture-collision.json")
if FileManager.default.fileExists(atPath:streetCollisionURL.path){
    let pack=try JSONDecoder().decode(CollisionPack.self,from:Data(contentsOf:streetCollisionURL))
    precondition(!pack.rows.isEmpty && pack.rows.allSatisfy{$0.valid && $0.blocksGround})
    let cells=Dictionary(grouping:pack.rows){b in
        V8CellID(x:Int32(floor(Double(b.minX+b.maxX)*0.5/64)),z:Int32(floor(Double(b.minZ+b.maxZ)*0.5/64)))
    }
    guard let fixture=nyc_world_create() else{fatalError("street fixture world")}
    defer{nyc_world_destroy(fixture)}
    let collisionBridge=V8PhysicsBridge()
    precondition(collisionBridge.configureLandmarks(directory:root)?.hasPrefix("landmarkCollision parts=")==true)
    let plane:[SIMD4<Float>]=[.init(0,0,0,0),.init(64,0,0,0),.init(64,0,64,0),.init(0,0,0,0),.init(64,0,64,0),.init(0,0,64,0)]
    var checked=0
    for (id,boxes) in cells{
        let focusX=Double(id.x)*64+32,focusZ=Double(id.z)*64+32
        precondition(nyc_world_restore_observer(fixture,focusX,focusZ) != 0)
        collisionBridge.resetAfterWorldRestore()
        var m=[V8LineChunk](),g=[V8LineChunk]()
        for dx in Int32(-1)...1{for dz in Int32(-1)...1{
            let near=V8CellID(x:id.x+dx,z:id.z+dz)
            m.append(.init(id:near,vertices:[]));g.append(.init(id:near,vertices:plane))
        }}
        precondition(collisionBridge.reconcile(world:fixture,massing:m,ground:g)==nil)
        for box in boxes{
            let x=Double(box.minX+box.maxX)*0.5,z=Double(box.minZ+box.maxZ)*0.5
            let p=nyc_world_probe_drive(fixture,x,z)
            // C API ready means DRIVE_CLEAR, not cell residency.
            // COLLISION is distinct from WAITING / NO_GROUND and must set ready=0.
            precondition(p.ready==0 && p.blocked==UInt32(NYC_DRIVE_COLLISION),
                "standing fixture center not solid: x=\(x) z=\(z) state=\(p.blocked) ready=\(p.ready)")
            checked+=1
        }
        precondition(collisionBridge.reconcile(world:fixture,massing:[],ground:[])==nil)
        precondition(nyc_world_probe_drive(fixture,focusX,focusZ).blocked==UInt32(NYC_DRIVE_WAITING))
    }
    precondition(checked==pack.rows.count)
    print("V14_STANDING_PHYSICS PASS \(checked) centers in \(cells.count) cells")
}
let brokenRoot=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at:brokenRoot,withIntermediateDirectories:true)
defer{try? FileManager.default.removeItem(at:brokenRoot)}
for name in ["world-static.index.json","world-terrain.index.json","landmark-collision-manhattan.json","landmark-collision-outer.json"]{
    try FileManager.default.copyItem(at:root.appendingPathComponent(name),to:brokenRoot.appendingPathComponent(name))
}
let brokenURL=brokenRoot.appendingPathComponent("landmark-collision-manhattan.json")
var bad=try Data(contentsOf:brokenURL);bad[bad.count-1]^=1;try bad.write(to:brokenURL)
precondition(!bridge.installed.isEmpty)
let rejectedLandmarks=V8PhysicsBridge.prepareLandmarks(directory:brokenRoot)
precondition(rejectedLandmarks.status.hasPrefix("Landmark collision pack missing or invalid"))
// Preparation alone cannot revoke or replace the live collision state.
precondition(!bridge.installed.isEmpty)
precondition(bridge.installLandmarks(rejectedLandmarks)==rejectedLandmarks.status)
precondition(bridge.versions.isEmpty)
precondition(bridge.reconcile(world:world,massing:masses,ground:ground) != nil && bridge.installed.isEmpty)
precondition(nyc_world_probe_drive(world,sample.0,sample.1).blocked==UInt32(NYC_DRIVE_WAITING))
print("V14_LANDMARK_CORRUPTION_REJECTED PASS")

if FileManager.default.fileExists(atPath:streetCollisionURL.path){
    try FileManager.default.removeItem(at:brokenURL)
    try FileManager.default.copyItem(at:root.appendingPathComponent("landmark-collision-manhattan.json"),to:brokenURL)
    for name in ["world-street.index.json","street-fixture-collision.json"]{
        try FileManager.default.copyItem(at:root.appendingPathComponent(name),to:brokenRoot.appendingPathComponent(name))
    }
    let fixtureURL=brokenRoot.appendingPathComponent("street-fixture-collision.json")
    var damaged=try Data(contentsOf:fixtureURL);damaged[damaged.count-1]^=1;try damaged.write(to:fixtureURL)
    precondition(bridge.configureLandmarks(directory:brokenRoot)?.hasPrefix("Landmark collision pack missing or invalid")==true)
    precondition(bridge.reconcile(world:world,massing:masses,ground:ground) != nil && bridge.installed.isEmpty)
    print("V14_STANDING_COLLISION_CORRUPTION_REJECTED PASS")
}

do{
    guard let live=nyc_world_create(),let stage=nyc_world_create() else{fatalError("surveyed owner worlds")}
    defer{nyc_world_destroy(live);nyc_world_destroy(stage)}
    let bridge=V8PhysicsBridge()
    let a=V8CellID(x:8,z:8),b=V8CellID(x:9,z:8),c=V8CellID(x:10,z:8)
    func stageCell(_ id:V8CellID,_ y:Float){
        let x=Float(id.x)*64,z=Float(id.z)*64
        let g:[NYCGroundTriangle]=[
            .init(ax:x,ay:y,az:z,bx:x,by:y,bz:z+64,cx:x+64,cy:y,cz:z),
            .init(ax:x+64,ay:y,az:z,bx:x,by:y,bz:z+64,cx:x+64,cy:y,cz:z+64)]
        precondition(V8PhysicsBridge.installComplete(world:stage,id:id,boxes:[],triangles:g,air:[],surveyed:true))
    }
    func identity(_ id:V8CellID,_ char:String="a",_ count:UInt32=2)->V8PhysicsBridge.SurveyedCellIdentity{
        .init(id:id,sourceSHA256:String(repeating:char,count:64),triangles:count)
    }
    stageCell(a,1);stageCell(b,2)
    let cap:UInt64=64*1024*1024
    let initial=V8PhysicsBridge.SurveyedDelta(epoch:1,baseRevision:0,incoming:[identity(a),identity(b)],retiring:[])
    precondition(!bridge.transitionSurveyed(world:live,staging:stage,delta:initial,currentEpoch:2,protected:[],occupied:[],nativeBudget:cap))
    precondition(!bridge.transitionSurveyed(world:live,staging:stage,delta:initial,currentEpoch:1,protected:[a],occupied:[],nativeBudget:cap))
    precondition(!bridge.transitionSurveyed(world:live,staging:stage,delta:initial,currentEpoch:1,protected:[],occupied:[b],nativeBudget:cap))
    precondition(!bridge.transitionSurveyed(world:live,staging:stage,delta:initial,currentEpoch:1,protected:[],occupied:[],nativeBudget:1))
    precondition(bridge.surveyedResidents.isEmpty && bridge.surveyedRevision==0)
    precondition(nyc_world_physics_memory(stage,a.x,a.z).present != 0 && nyc_world_physics_memory(live,a.x,a.z).present==0)
    precondition(bridge.transitionSurveyed(world:live,staging:stage,delta:initial,currentEpoch:1,protected:[],occupied:[],nativeBudget:cap))
    precondition(bridge.surveyedResidents.count==2 && bridge.surveyedRevision==1 && bridge.installed.isEmpty)
    stageCell(b,3);stageCell(c,4)
    let delta=V8PhysicsBridge.SurveyedDelta(epoch:1,baseRevision:1,incoming:[identity(b,"b"),identity(c)],retiring:[a,b])
    let old=bridge.surveyedResidents
    let wrongCount=V8PhysicsBridge.SurveyedDelta(epoch:1,baseRevision:1,incoming:[identity(b,"b",3)],retiring:[b])
    precondition(!bridge.transitionSurveyed(world:live,staging:stage,delta:wrongCount,currentEpoch:1,protected:[],occupied:[],nativeBudget:cap))
    precondition(!bridge.transitionSurveyed(world:live,staging:stage,delta:delta,currentEpoch:1,protected:[],occupied:[a],nativeBudget:cap))
    let oldBytes=old.values.reduce(UInt64(0)){$0+$1.nativeBytes}
    precondition(!bridge.transitionSurveyed(world:live,staging:stage,delta:delta,currentEpoch:1,protected:[],occupied:[],nativeBudget:oldBytes))
    precondition(bridge.surveyedResidents==old && bridge.surveyedRevision==1)
    precondition(bridge.transitionSurveyed(world:live,staging:stage,delta:delta,currentEpoch:1,protected:[],occupied:[],nativeBudget:cap))
    precondition(bridge.surveyedResidents[a]==nil && bridge.surveyedResidents[b]?.identity==identity(b,"b") && bridge.surveyedResidents[c] != nil)
    precondition(bridge.surveyedRevision==2 && !bridge.transitionSurveyed(world:live,staging:stage,delta:delta,currentEpoch:1,protected:[],occupied:[],nativeBudget:cap))
    let legacy=V8LineChunk(id:b,vertices:[])
    precondition(bridge.reconcile(world:live,massing:[legacy],ground:[legacy])=="Conflicting surveyed physics ownership")
    precondition(bridge.reconcile(world:live,massing:[],ground:[])==nil)
    precondition(nyc_world_physics_memory(live,b.x,b.z).present != 0)
    precondition(nyc_world_restore_observer(live,0,0) != 0)
    bridge.resetAfterWorldRestore()
    precondition(bridge.surveyedResidents.isEmpty && bridge.surveyedRevision==3)
    print("V15_SURVEYED_OWNER_DELTA PASS epoch revision budget protected occupied legacy isolation")
}
