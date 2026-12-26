import Foundation
import simd

struct V12CameraSnapshot {
    let yaw,distance:Float
    var pitch:Float=0
}
struct V12SimulationFrame {
    let active:V10MobilityMode
    let yaw,lookOffset:Float
    let viewPitch:Float
    let firstPerson:Bool
    let stats:NYCWorldStats
    let drive:NYCDriveStats
    let driveDynamics:NYCDriveDynamics
    let walk:NYCWalkStats
    let ride:NYCRideStats
    let flight:NYCFlightStats
    let timeMode:V9TimeMode
    let environment:V9Environment
    let weatherUniform:SIMD4<Float>
    let worldHour:Double
    let roofCovered:Bool
    let surfaceWater:V13SurfaceWater
    let interior:V13InteriorState?
    let interiorNotice:String?
    let weatherPhase:String
    let timestep:Double
    let actors:V12ActorPresentation
    let tiles:[NYCTile]
    let installed:Set<V8CellID>
    var physicsVersions:[V8CellID:V15CellRevision]=[:]
    let physicsError,actorError:String?
    let roadFleet:V15ParkedRoadFleet
    let parkedVehicles:[V13ParkedVehicle]
    let seconds:Double
    let tick:UInt64
    let camera:V12CameraSnapshot?
    let continuation:V12CheckpointState?
    let mobilityFence:V15MobilityCheckpointFence
    var roadFamily:UInt32 = 0
    var roadTrialUnsaved=false
    var passenger:V15PassengerViewState = .disabled
    var retailEntrance:V15RetailPortal?=nil
    var retailNearby:[V15RetailPortal]=[]
    // Only the live simulation authority may publish this snapshot.
    // Candidate expansion inventories never populate it.
    var parkingScene:V15ParkingSceneSnapshot?=nil
    var parkingHints:[V15ParkingInteractionHint]=[]
    var fixedVehicleMap:V15FixedVehicleMapIndex?
    var fixedVehicleReadySlots:Set<String>=[]
    var fixedVehicleStatus:V15FixedVehicleStatus?
    var roadTelemetry:V15RoadTelemetryReading?=nil
}

/// Sole owner of the C++ world and mutable actor state after preflight.
/// Candidate mode runs on one serial queue; legacy mode is caller-serialized.
/// Neither candidate rendering nor GPU completion receives the world handle.
final class V12SimulationHost {
    let candidate:Bool
    private let model:NYCV8PreviewModel
    private let audio:V12CityAudio
    private var audioMixer=V12AudioMixer()
    private var audioElapsed=0.0
    private var lastProbeTime:Double = -1
    private var world=nyc_world_create()
    var ready:Bool {world != nil}
    private let physics=V8PhysicsBridge()
    private var physicsError:String?
    private var actorSimulation:V12ActorSimulation?
    private let passengerPilot=V15PassengerPilot.enabled ? V15PassengerPilot():nil
    private var previousMode:V10MobilityMode = .orbit
    private var worldAuthority=V12WorldAuthority()
    private var roadFleet=V15ParkedRoadFleet()
    private var admittedRoadMask:UInt32=0
    private var roadTrialUnsaved=false
    private var roadTrip=V15RoadTripAccumulator()
    private var lastRoadWetness=0.0
    private var parkedVehicles:[V13ParkedVehicle]=[]
    private var authorityVehicles:[V13ParkedVehicle]=[]
    private func parkedCircles(excluding:String?=nil,roadFamily:UInt32?=nil)->[NYCDynamicCircle]{
        var result=parkedVehicles.filter{$0.mode != excluding}.map{NYCDynamicCircle(x:Float($0.x),z:Float($0.z),radius:Float($0.radius))}
        result.append(contentsOf:roadFleet.others(excluding:roadFamily).map{.init(x:Float($0.x),z:Float($0.z),radius:Float($0.radius))})
        return result
    }
    // Keep the exact boxes aligned with the leading circle entries.
    // Traffic actors remain first, then parked cars, then pedestrians
    // and other parked rides. No second entity owner or new spawn policy.
    private func dynamicFootprints(excludingRoad:UInt32?=nil,excludingRide:String?=nil)->(circles:[NYCDynamicCircle],boxes:[NYCObstacle])?{
        let actorCircles=actorSimulation?.dynamicCircles ?? []
        var boxes=actorSimulation?.dynamicVehicles ?? []
        guard boxes.count<=actorCircles.count else{return nil}
        let trafficCount=boxes.count
        var circles=Array(actorCircles.prefix(trafficCount))
        for parked in roadFleet.others(excluding:excludingRoad){
            var profile=NYCRoadDriveProfile()
            guard parked.valid,nyc_road_drive_profile(parked.roadFamily,&profile) != 0 else{return nil}
            let shape=parked.footprint
            guard abs(shape.halfX-profile.halfX)<1e-8,abs(shape.halfZ-profile.halfZ)<1e-8 else{return nil}
            let x=Float(parked.x),z=Float(parked.z)
            circles.append(.init(x:x,z:z,radius:Float(parked.radius)))
            boxes.append(.init(x:x,z:z,halfX:Float(profile.halfX),halfZ:Float(profile.halfZ),
                               yaw:Float.pi-Float(parked.heading)))
        }
        circles.append(contentsOf:actorCircles.dropFirst(trafficCount))
        circles.append(contentsOf:parkedVehicles.filter{$0.mode != excludingRide}.map{.init(x:Float($0.x),z:Float($0.z),radius:Float($0.radius))})
        guard circles.count<=Int(NYC_DYNAMIC_CAPACITY),boxes.count<=Int(NYC_DYNAMIC_VEHICLE_CAPACITY) else{return nil}
        return (circles,boxes)
    }
    private func installDynamic(_ snapshot:(circles:[NYCDynamicCircle],boxes:[NYCObstacle]),world:OpaquePointer)->Bool{
        snapshot.circles.withUnsafeBufferPointer{nyc_world_set_dynamic(world,$0.baseAddress,UInt32($0.count))} != 0 &&
        snapshot.boxes.withUnsafeBufferPointer{nyc_world_set_dynamic_vehicles(world,$0.baseAddress,UInt32($0.count))} != 0
    }
    private var lastWorldLog:Double=0
    private var actorRevision:UInt64?
    private var reportedActorRestore=false
    private var pendingPlayerRestore:V12CheckpointState?
    private var restoreToken:UInt64?
    private var restoreWait=0.0
    private var playerRestoreRejected=false
    private var authorityRoadFleet=V15ParkedRoadFleet()
    private var authorityObserver:SIMD2<Double>?
    private var cycleElapsed:Double=0
    private var weather=V12Weather()
    private var surfaceWater=V13SurfaceWater()
    private var interior:V13InteriorState?
    private var retailPortals=V15RetailPortalIndex()
    private var retailAssetAvailable=false
    private var retailNearbyCache:[V15RetailPortal]=[]
    private var retailNearbySample:Double = -1
    private var interiorNotice:String?
    private var previousTimeMode:V9TimeMode = .golden
    private var cameraRig=V10CameraRig()
    private var cadence=V12SimulationCadence()
    private var ownerEpoch:UInt64?
    private var timer:DispatchSourceTimer?
    private var failure:((String)->Void)?
    private let executor=DispatchQueue(label:"nyc.native.simulation.owner",qos:.userInteractive)
    private let exchange=V12ScopedMailbox<V12SimulationFrame>()
    // Raw completed command receipts, not parking authorization. Future
    // owner-lane publication revalidates live slot and visibility evidence.
    let parkingCompletions=V15ParkingCompletionInbox<V15ParkingMetalCompletion>()
    // Installed only during qualified native-world composition, before
    // starting the existing simulation timer. No candidate file is read.
    private var parkingOwner:V15ParkingOwnerSession?
    private var parkingAccess:((V12SimulationFrame,UInt64)->V15ParkingOwnerAccess?)?
    /// Batch 01/03 composition supplies real scene and controller evidence.
    /// Nil by default; candidate asset data cannot install this adapter.
    struct FixedVehicleSceneAdapter{
        let entry:(V12SimulationFrame,V15ParkingOwnerAccess,V15ParkingDisplay)->V15FixedVehicleSceneEvidence?
        // False must leave no attached scene or external resource ownership.
        let attach:(V15FixedVehicleDriveSession)->Bool
        let live:(V12SimulationFrame,UInt64,V15FixedVehicleDriveSession)->V15FixedVehicleLiveEvidence?
        let returnWitness:(V12SimulationFrame,UInt64,V15FixedVehicleDriveSession)->V15FixedVehicleReturnWitness?
        let present:(V15FixedVehicleStatus)->Void
        let detach:(V15ExternalMobilityOwner)->Void
    }
    private var fixedVehicleAdapter:FixedVehicleSceneAdapter?
    private var fixedVehicleDriver=V15FixedVehicleOwnerDriver()
    func configureFixedVehicleScene(_ adapter:FixedVehicleSceneAdapter){
        precondition(candidate && timer==nil && parkingOwner != nil && fixedVehicleAdapter==nil)
        fixedVehicleAdapter=adapter
    }
    func configureParkingAuthority(session:V15ParkingOwnerSession,
        access:@escaping (V12SimulationFrame,UInt64)->V15ParkingOwnerAccess?){
        precondition(candidate && timer==nil && parkingOwner==nil)
        parkingOwner=session;parkingAccess=access
    }
    private func serviceParking(_ frame:inout V12SimulationFrame,epoch:UInt64){
        guard var owner=parkingOwner else{return}
        guard model.journal.hasCurrentRenderProof(),!model.journal.waitingForResumeProof(),
              let access=parkingAccess?(frame,epoch),access.scope==epoch,
              access.tick==frame.tick,access.world==owner.world,
              access.valid,physicsError==nil else{
            owner.suspend();parkingOwner=owner
            fixedVehicleDriver.suspend()
            model.suspendFixedSceneInput(owner:fixedVehicleDriver.drive?.owner)
            model.clearFixedVehicleRequests(scope:epoch)
            parkingCompletions.discardThrough(scope:epoch,frame:frame.tick);return
        }
        let completed=parkingCompletions.take(scope:epoch)?.completedFrame(current:access.world,
            visibleSlots:access.confirmedVisible,currentDisplay:owner.registry.display)
        let walking=frame.active == .walk && frame.walk.ready != 0 &&
            frame.interior==nil && !frame.passenger.aboard &&
            model.inputSnapshot().externalOwner==nil
        let visitor=V15ParkingVisitor(epoch:access.world.epoch,frame:frame.tick,
            position:.init(x:frame.stats.x,y:frame.walk.groundY,z:frame.stats.z),
            onFoot:walking,outdoors:frame.interior==nil,gameSeconds:access.gameSeconds)
        do{
            let output=try owner.step(access:access,visitor:visitor,completions:[],completedFrame:completed)
            frame.parkingScene=output.scene;frame.parkingHints=output.hints
            serviceFixedVehicle(&frame,owner:&owner,access:access,visitor:visitor,epoch:epoch)
            // Use post-transaction registry state so the map never shows a
            // just-claimed vehicle as parked for another visitor.
            frame.fixedVehicleMap=V15FixedVehicleMapIndex.make(world:owner.world,
                display:owner.registry.display,tick:frame.tick,gameSeconds:access.gameSeconds)
            parkingOwner=owner
        }catch{
            owner.suspend();parkingOwner=owner
            fixedVehicleDriver.suspend()
            model.suspendFixedSceneInput(owner:fixedVehicleDriver.drive?.owner)
            model.clearFixedVehicleRequests(scope:epoch)
            parkingCompletions.discardThrough(scope:epoch,frame:frame.tick)
            model.journal.record("v15Parking","owner rejected scene context: "+String(describing:error))
        }
    }
    private func serviceFixedVehicle(_ frame:inout V12SimulationFrame,
        owner:inout V15ParkingOwnerSession,access:V15ParkingOwnerAccess,
        visitor:V15ParkingVisitor,epoch:UInt64){
        guard let adapter=fixedVehicleAdapter else{return}
        let now=ProcessInfo.processInfo.systemUptime
        let current=V15ParkingMobilityBridge.World(revision:access.world.revision,epoch:access.world.epoch)
        let observer=visitor.position
        let snapshot=model.inputSnapshot()
        if let drive=fixedVehicleDriver.drive{
            let live=adapter.live(frame,epoch,drive)
            let liveReady=live?.matches(drive,scope:epoch,frame:frame.tick)==true
            let axes=model.fixedSceneAxes(owner:drive.owner,ready:liveReady,now:now)
            let result=fixedVehicleDriver.step(scope:epoch,frame:frame.tick,seconds:frame.timestep,
                owner:snapshot.externalOwner,axes:axes,evidence:live)
            // A freshly rotated or invalid scene can require a hold even
            // when its incoming adapter evidence looked ready.
            if fixedVehicleDriver.drive?.paused==true {model.suspendFixedSceneInput(owner:drive.owner)}
            let witness=fixedVehicleDriver.drive.flatMap{adapter.returnWitness(frame,epoch,$0)}
            if result == .recoveryRequired{
                owner.transactRegistry{registry in model.retireParkingWorld(registry:&registry)}
                fixedVehicleDriver.retire(detach:adapter.detach)
                model.clearFixedVehicleRequests(scope:epoch)
                frame.parkingScene=nil;frame.parkingHints=[];frame.fixedVehicleReadySlots=[]
                return
            }
            if let request=model.takeFixedVehicleReturn(scope:epoch,now:now){
                let finished=owner.transactRegistry{registry in
                    fixedVehicleDriver.finish(request:request,scope:epoch,frame:frame.tick,
                        now:now,observer:observer,gameSeconds:access.gameSeconds,witness:witness,
                        commit:{exit in try model.returnParkedVehicle(registry:&registry,exit:exit,current:current)},
                        detach:adapter.detach)
                }
                if finished == .returned{
                    frame.parkingScene=nil
                    frame.parkingHints=[]
                    return
                }
            }
            if let status=fixedVehicleDriver.status(scope:epoch,frame:frame.tick,
                evidence:live,witness:witness,observer:observer,gameSeconds:access.gameSeconds){
                frame.fixedVehicleStatus=status
                adapter.present(status)
            }
            frame.parkingHints=[]
            return
        }
        guard visitor.onFoot,visitor.outdoors,snapshot.legacyControlsAllowed,
              snapshot.pending==nil,!fixedVehicleDriver.recoveryRequired,
              frame.walk.speed.isFinite,frame.walk.speed<=1.5 else{return}
        let nearby=owner.registry.nearby(visitor)
        var receipts=[String:V15FixedVehicleSceneEvidence]()
        for row in nearby where access.clearance.contains(row.id) &&
                                access.confirmedVisible.contains(row.id){
            if let evidence=adapter.entry(frame,access,row),
               let source=evidence.source,V15ParkingMetalPack.qualifiesSource(source),
               evidence.matches(row,current:current,frame:frame.tick){
                receipts[row.id]=evidence
            }
        }
        frame.fixedVehicleReadySlots=Set(receipts.keys)
        guard let request=model.takeFixedVehicleEntry(scope:epoch,now:now),
              let receipt=receipts[request.slotID],
              let prepared=V15FixedVehicleAdmission.prepare(request:request,scope:epoch,now:now,
                current:current,registry:owner.registry,visitor:visitor,
                mobilityGeneration:snapshot.generation,walking:visitor.onFoot,
                passengerFree:!frame.passenger.aboard,evidence:receipt) else{return}
        let result=owner.transactRegistry{registry in
            fixedVehicleDriver.begin(prepared,observer:observer,
                claim:{try model.claimParkedVehicle(registry:&registry,entry:prepared.entry,
                                                     visitor:visitor,current:current)},
                attach:adapter.attach,
                rollback:{token in try model.rollbackParkedVehicle(registry:&registry,owner:token,current:current)})
        }
        if result == .started || result == .rolledBack || result == .recoveryRequired{
            frame.parkingScene=nil
            frame.parkingHints=[]
            frame.fixedVehicleReadySlots=[]
        }
        if result == .recoveryRequired{
            owner.transactRegistry{registry in model.retireParkingWorld(registry:&registry)}
            fixedVehicleDriver.retire(detach:adapter.detach)
        }
    }
    // Only copied control data crosses this short lock; never run physics,
    // camera probes, pack decoding, Metal work or arbitrary callbacks under it.
    private let control=NSLock()
    private var inbox=V12PhysicsInbox()
    private var pressure:UInt32=0
    private var pendingMeshes:V12ActorMeshes?
    init(model:NYCV8PreviewModel,audio:V12CityAudio){
        self.model=model;self.audio=audio;roadFleet=V15ParkedRoadFleet(model.checkpoint?.parkedRoads ?? [])
        parkedVehicles=model.checkpoint?.parkedVehicles ?? []
        candidate=V12RuntimeComposition.candidateEnabled
    }
    deinit{timer?.cancel();nyc_world_destroy(world)}
    // All setup happens before the first scheduled pulse or legacy draw.
    func restore(x:Double,z:Double)->Bool{
        precondition(timer==nil)
        guard let world else{return false}
        guard nyc_world_restore_observer(world,x,z) != 0 else{return false}
        physics.resetAfterWorldRestore();retailPortals.clear();retailNearbyCache=[];retailNearbySample = -1
        control.lock();inbox.reset();control.unlock()
        physicsError=nil
        return true
    }
    func restoreContinuation(_ state:V12CheckpointState)->Bool{
        precondition(timer==nil)
        guard candidate,state.valid,let t=V9TimeMode(rawValue:state.timeMode),let phase=V12WeatherMode(rawValue:state.weatherPhase),
              worldAuthority.restoreClock(tick:state.tick),weather.restore(elapsed:state.weatherElapsed,cloud:state.cloud,rain:state.rain,fog:state.fog,water:state.water,phase:phase) else{return false}
        cycleElapsed=state.cycleElapsed;previousTimeMode=t;roadFleet=V15ParkedRoadFleet(state.observer.parkedRoads)
        parkedVehicles=state.observer.parkedVehicles ?? []
        if let saved=state.surfaceWater{surfaceWater=saved}else{surfaceWater.seed(global:state.water,time:state.weatherElapsed)}
        pendingPlayerRestore=state;restoreToken=model.inputSnapshot().generation
        return true
    }
    func configure(directory:URL,reserve:((Int)->V8StreamPermit?)?=nil,roadMask:UInt32=0,
                   preparedLandmarks:V8PhysicsBridge.PreparedLandmarks?=nil,failure:@escaping(String)->Void){
        precondition(timer==nil && actorSimulation==nil)
        let status=physics.installLandmarks(preparedLandmarks ?? V8PhysicsBridge.prepareLandmarks(directory:directory))
        model.journal.record("landmarkCollision",status)
        retailAssetAvailable=FileManager.default.fileExists(atPath:directory.appendingPathComponent("V14Environment/GPU/GPU_TEXTURE_MANIFEST.json").path)
        admittedRoadMask=roadMask
        self.failure=failure;actorSimulation=V12ActorSimulation(directory:directory,restore:candidate ? model.continuation?.actors:nil,capturesCheckpoint:candidate,reserve:reserve,roadMask:roadMask)
    }
    // Retire on the owner queue after any current native step has returned.
    // No other thread destroys the candidate world or actor core.
    func retire(epoch:UInt64){
        precondition(candidate)
        executor.async{[self] in
            timer?.cancel();timer=nil
            resetFraction();audioMixer.reset();audioElapsed=0
            actorSimulation=nil
            if var owner=parkingOwner{
                owner.transactRegistry{registry in model.retireParkingWorld(registry:&registry)}
            }
            if let adapter=fixedVehicleAdapter{fixedVehicleDriver.retire(detach:adapter.detach)}
            fixedVehicleAdapter=nil
            model.clearFixedVehicleRequests(scope:epoch)
            parkingOwner=nil;parkingAccess=nil;parkingCompletions.close()
            control.lock();inbox.reset();pendingMeshes=nil;control.unlock()
            if let world{nyc_world_destroy(world);self.world=nil}
            _ = model.journal.acknowledgeRetirement(.simulation,epoch:epoch)
        }
    }
    func start(){
        guard candidate else{return}
        // Timer creation and destruction use the same owner lane. A start
        // queued after retirement cannot resurrect a destroyed native world.
        executor.async{[self] in
            guard timer==nil,world != nil,model.journal.expectSimulation() else{return}
            let t=DispatchSource.makeTimerSource(queue:executor)
            t.schedule(deadline:.now(),repeating:.nanoseconds(16_666_667),leeway:.milliseconds(1))
            t.setEventHandler{[weak self] in self?.pulse()}
            timer=t
            model.journal.record("simulationOwner","candidate exclusive native owner; independent executor and scoped snapshots")
            t.resume()
        }
    }
    private func resetFraction(){
        cadence.reset();worldAuthority.resetFraction();actorSimulation?.resetFraction()
    }
    func legacyPause(){precondition(!candidate);resetFraction()}
    func setPressure(_ value:UInt32){control.lock();pressure=value;control.unlock()}
    func offer(_ demand:V12PhysicsDemand)->Bool{
        precondition(candidate)
        control.lock();defer{control.unlock()}
        return inbox.offer(demand)
    }
    func read(epoch:UInt64)->V12SimulationFrame?{exchange.read(epoch:epoch)}
    func takeMeshes()->V12ActorMeshes?{
        control.lock();defer{control.unlock()}
        let value=pendingMeshes;pendingMeshes=nil;return value
    }
    private func transferMeshes(){
        guard let meshes=actorSimulation?.takeMeshes() else{return}
        control.lock();pendingMeshes=meshes;control.unlock()
    }
    private func pulse(){
        // Serial executor has finished all previous native mutations. Acknowledge
        // even if UI already resumed; do not publish or step in this pulse.
        if let freeze=model.journal.freezeRequest(){
            parkingOwner?.suspend()
            fixedVehicleDriver.suspend()
            model.suspendAllExternalSceneInput()
            model.clearFixedVehicleRequests(scope:freeze)
            resetFraction();audioMixer.reset();audioElapsed=0
            audio.setActive(false,epoch:model.journal.scope())
            _ = model.journal.acknowledgeSimulationFreeze(epoch:freeze)
            return
        }
        let epoch=model.journal.scope(),phase=model.journal.currentPhase()
        let enabled=model.journal.accepts(epoch)
        if ownerEpoch != epoch {
            fixedVehicleDriver.suspend()
            model.suspendAllExternalSceneInput()
            model.clearFixedVehicleRequests(scope:epoch)
            ownerEpoch=epoch;resetFraction();audioMixer.reset();audioElapsed=0
            audio.setActive(false,epoch:epoch)
        }
        let now=ProcessInfo.processInfo.systemUptime
        let dt=cadence.sample(now:now,active:enabled)
        guard enabled,let world else{
            audio.setActive(false,epoch:epoch);audioMixer.reset();audioElapsed=0
            return
        }
        control.lock()
        let batch=inbox.take(epoch:epoch),p=pressure
        control.unlock()
        if let batch {
            physicsError=physics.reconcile(world:world,massing:batch.massing,ground:batch.ground)
            recordExcludedElevatedContact()
            if retailAssetAvailable,physicsError==nil{
                let sources=batch.massing.map{V15RetailPortalSource(cell:.init(x:$0.id.x,z:$0.id.z),revision:$0.revision,vertices:$0.vertices)}
                if retailPortals.reconcile(sources,installed:retailInstalled()){
                    retailNearbyCache=[];retailNearbySample = -1
                }
            }else{retailPortals.clear();retailNearbyCache=[];retailNearbySample = -1}
        }
        guard model.journal.accepts(epoch) else{return}
        let admitted=model.journal.waitingForResumeProof() ? 0:dt
        let frame=stepSimulation(world:world,now:now,dt:admitted,intent:model.inputSnapshot(),
            canMove:(phase == .firstFrame || phase == .running) && model.journal.hasCurrentRenderProof(),pressureLevel:p,facadeComparison:false)
        transferMeshes()
        if var frame,model.journal.accepts(epoch){
            serviceParking(&frame,epoch:epoch)
            exchange.publish(frame,epoch:epoch);model.journal.pulseSimulation(epoch:epoch)
            model.journal.deviceTrace.simulation(epoch:epoch,tick:frame.tick,mode:frame.active.rawValue,x:frame.stats.x,z:frame.stats.z)
            updateAudio(frame,epoch:epoch,pressure:p)
            if model.architectureProbeEnabled && now-lastProbeTime>=0.25 {
                lastProbeTime=now;model.publishArchitectureProbe(tick:worldAuthority.clock.tick,epoch:epoch,now:now)
            }
        }
    }
    private func updateAudio(_ f:V12SimulationFrame,epoch:UInt64,pressure:UInt32){
        let enable=model.journal.accepts(epoch) && model.journal.hasCurrentRenderProof() && model.wantsSound()
        audio.setActive(enable,epoch:epoch)
        if let cue=model.takeActivityCue(epoch:epoch,eligible:enable){audio.submitActivityCue(cue)}
        guard enable else{audio.setActive(false,epoch:epoch);audioMixer.reset();audioElapsed=0;return}
        audioElapsed+=f.timestep
        guard audioElapsed>=0.1-1e-10 else{return}
        audioElapsed=max(0,audioElapsed-0.1)
        if let room=f.interior{
            let zone=V13AcousticZone(rawValue:room.room.rawValue+2) ?? .lobby
            audio.submit(audioMixer.sampleIndoor(zone:zone,x:room.x,z:room.z,yaw:Double(f.yaw),dt:0.1,pressure:pressure),epoch:epoch)
            return
        }
        audioMixer.leaveIndoor()
        guard let camera=f.camera else{return}
        let active=f.active,angle=Double(camera.yaw),distance=Double(camera.distance)
        let flying=active == .helicopter,walking=active == .walk,riding=active == .bicycle || active == .motorcycle
        let ground=flying ? f.flight.altitude:riding ? f.ride.groundY:walking ? f.walk.groundY:f.drive.groundY
        let offset=active == .orbit ? 110:distance<0 ? 0:max(active == .sedan ? 2.5:1.5,distance)
        let eyeY=active == .orbit ? 75:ground+(distance<0 ? -distance:active == .sedan ? max(2.8,offset*0.5):max(1.8,offset*0.4))
        let speed=f.passenger.aboard ? f.passenger.speed:flying ? hypot(f.stats.vx,f.stats.vz):riding ? f.ride.speed:walking ? f.walk.speed:abs(f.drive.speed)
        let kind=flying ? 2:active == .sedan || active == .motorcycle ? 1:0
        let seat=active == .sedan && distance<0 ? V13SedanCamera.offset(encoded:V13SedanCamera.encode(heading:f.drive.heading)):SIMD2<Float>.zero
        audio.submit(audioMixer.sample(sources:f.actors.audioSources,x:f.stats.x+sin(angle)*offset+Double(seat.x),y:eyeY,z:f.stats.z+cos(angle)*offset+Double(seat.y),yaw:angle,playerSpeed:speed,playerKind:kind,walking:walking && !f.passenger.aboard,walkDistance:f.walk.distance,rain:Double(f.weatherUniform.y)*V13Atmosphere.coverage(x:f.stats.x,z:f.stats.z,time:Double(f.weatherUniform.x))*((active == .sedan && distance<0) || f.roofCovered ? 0.25:1),pressure:pressure,zone:(active == .sedan || active == .helicopter || f.passenger.aboard) && distance<0 ? .cabin:.outdoor,synchronizedFootsteps:walking && !f.passenger.aboard && !f.firstPerson && !ProcessInfo.processInfo.arguments.contains("--nyc-v8-legacy-facade")),epoch:epoch)
    }
    func legacyStep(now:Double,dt:Double,intent:V10MobilityState,canMove:Bool,pressureLevel:UInt32,facadeComparison:Bool)->V12SimulationFrame?{
        precondition(!candidate)
        guard let world else{return nil}
        let frame=stepSimulation(world:world,now:now,dt:dt,intent:intent,canMove:canMove,pressureLevel:pressureLevel,facadeComparison:facadeComparison)
        transferMeshes();return frame
    }
    func legacyReconcile(massing:[V8LineChunk],ground:[V8LineChunk])->(String?,Set<V8CellID>){
        precondition(!candidate)
        guard let world else{return ("World unavailable",[])}
        physicsError=physics.reconcile(world:world,massing:massing,ground:ground)
        recordExcludedElevatedContact()
        return (physicsError,physics.installed)
    }
    // Report only changed collision revisions, with a bounded cell sample.
    // The absence of a deck semantic is never an authorization to drive on it.
    private func recordExcludedElevatedContact(){
        guard physics.elevationExcludedTriangles>0 else{return}
        let cells=physics.elevationExcludedCells.map{"\($0.x),\($0.z)"}.joined(separator:";")
        model.journal.record("v15ElevatedContactExcluded","triangles=\(physics.elevationExcludedTriangles) sampleCells=\(cells)")
    }
    func legacyCamera(_ f:V12SimulationFrame,dt:Double)->V12CameraSnapshot{
        precondition(!candidate)
        guard let world else{return .init(yaw:f.yaw,distance:f.active.chaseDistance,pitch:f.viewPitch)}
        return sampleCamera(world:world,active:f.active,yaw:f.yaw,lookOffset:f.lookOffset,viewPitch:f.viewPitch,firstPerson:f.firstPerson,
            stats:f.stats,drive:f.drive,walk:f.walk,ride:f.ride,flight:f.flight,dt:dt)
    }
    private func sampleCamera(world:OpaquePointer,active:V10MobilityMode,yaw:Float,lookOffset:Float,viewPitch:Float,firstPerson:Bool,
        stats:NYCWorldStats,drive:NYCDriveStats,walk:NYCWalkStats,ride:NYCRideStats,flight:NYCFlightStats,dt:Double)->V12CameraSnapshot{
        let flying=active == .helicopter,riding=active == .bicycle || active == .motorcycle,driving=active == .sedan,walking=active == .walk
        let targetYaw=flying ? -Float(flight.heading)+lookOffset : riding ? -Float(ride.heading)+lookOffset : driving ? -Float(drive.heading)+lookOffset : yaw
        let renderedYaw=cameraRig.sampleYaw(mode:active,targetYaw:targetYaw,dt:dt)
        var distance=active.chaseDistance
        if (driving && drive.ready != 0) || (walking && walk.ready != 0) || (riding && ride.ready != 0) {
            for d in stride(from:walking || riding ? 2.0:3.0,through:Double(distance),by:0.5) {
                let p=nyc_world_probe_drive(world,stats.x+Double(sin(renderedYaw))*d,stats.z+Double(cos(renderedYaw))*d)
                if p.blocked==UInt32(NYC_DRIVE_COLLISION){distance=Float(max(walking || riding ? 1.5:2.5,d-0.5));break}
            }
        }
        let chase=cameraRig.sampleDistance(limit:distance,dt:dt)
        return .init(yaw:renderedYaw,distance:active != .orbit && firstPerson ? -active.eyeHeight:chase,pitch:cameraRig.samplePitch(viewPitch,dt:dt))
    }
    private func retailInstalled()->Set<V15RetailPortalCell>{Set(physics.installed.map{.init(x:$0.x,z:$0.z)})}
    private func retailGround(world:OpaquePointer,point:SIMD2<Double>)->V15RetailGroundSample?{
        var height=0.0
        let code=nyc_world_actor_ground(world,point.x,point.y,&height)
        let datum:V15RetailGroundSample.Datum
        if code==2{datum = .surveyed}
        else if code==1{datum = .legacy}
        else{return nil}
        let probe=nyc_world_probe_walk(world,point.x,point.y)
        guard probe.ready != 0,abs(probe.groundY-height)<=0.02 else{return nil}
        return .init(height:height,datum:datum,walkable:true)
    }
    private func nearbyMarkets(world:OpaquePointer,now:Double,eligible:Bool)->[V15RetailPortal]{
        guard eligible,candidate,retailAssetAvailable,physicsError==nil,interior==nil else{
            retailNearbyCache=[];retailNearbySample = -1;return []
        }
        let stats=nyc_world_stats(world),walk=nyc_world_walk_stats(world)
        guard walk.ready != 0 else{return []}
        let installed=retailInstalled()
        if retailNearbySample<0 || now<retailNearbySample || now-retailNearbySample>=0.5{
            retailNearbySample=now
            let nearby=retailPortals.nearby(x:stats.x,z:stats.z,installed:installed)
            retailNearbyCache=Array(nearby.filter{portal in
                V15RetailAccess.frontage(portal:portal,sample:{self.retailGround(world:world,point:$0)}) != nil
            }.prefix(8))
        }
        return retailNearbyCache.filter{portal in
            guard let approach=portal.approachCell else{return false}
            return installed.contains(portal.cell) && installed.contains(approach) &&
                portal.distance(x:stats.x,z:stats.z)<=48
        }
    }
    private func qualifiedMarket(world:OpaquePointer,requested:String?=nil)->V15RetailPortal?{
        guard candidate,retailAssetAvailable,physicsError==nil,interior==nil else{return nil}
        let stats=nyc_world_stats(world),walk=nyc_world_walk_stats(world)
        guard walk.ready != 0,abs(walk.speed)<=0.8 else{return nil}
        let candidates=retailPortals.candidates(x:stats.x,z:stats.z,ground:walk.groundY,installed:retailInstalled())
        return candidates.first{portal in
            guard requested==nil || requested==portal.id else{return false}
            return V15RetailAccess.entry(portal:portal,actor:.init(stats.x,stats.z),ground:walk.groundY,
                sample:{self.retailGround(world:world,point:$0)}) != nil
        }
    }
    private func stepSimulation(world:OpaquePointer,now:Double,dt:Double,intent:V10MobilityState,
        canMove:Bool,pressureLevel:UInt32,facadeComparison:Bool)->V12SimulationFrame? {
        var intent=intent
        // During post-resume GPU reproof, retain existing mode and native
        // pose; do not reset vehicle state to orbit or advance player motion.
        let holdForProof=candidate && !canMove && model.journal.waitingForResumeProof()
        var active=holdForProof || !intent.legacyControlsAllowed ? previousMode:canMove ? intent.active:.orbit
        nyc_world_set_pressure(world,pressureLevel)
        let timestep = worldAuthority.advance(dt)
        var yaw=intent.yaw
        var lookOffset=intent.look
        let priorHeading: Double
        switch previousMode {
        case .helicopter: priorHeading=nyc_world_flight_stats(world).heading
        case .bicycle,.motorcycle: priorHeading=nyc_world_ride_stats(world).heading
        case .walk: priorHeading=nyc_world_walk_stats(world).heading
        case .sedan: priorHeading=nyc_world_drive_stats(world).heading
        case .orbit: priorHeading = -Double(yaw)
        }
        // Copied previous simulation snapshots: no GPU/worker pointers.
        guard let dynamic=dynamicFootprints(),installDynamic(dynamic,world:world) else{
            failure?("Invalid dynamic actor snapshot");return nil
        }
        var transitionHeading=priorHeading
        var resumedMotion=false
        if let saved=pendingPlayerRestore,canMove,intent.legacyControlsAllowed {
            let currentToken=intent.generation
            let actorReady=actorSimulation?.checkpoint != nil
            restoreWait+=timestep
            func reject(_ reason:String){
                pendingPlayerRestore=nil;playerRestoreRejected=true
                model.journal.record("restoreV3","player restore rejected: "+reason+"; V3 writes inhibited")
            }
            if currentToken != restoreToken || intent.pending != nil {reject("superseded by user/lifecycle input")}
            else if actorSimulation?.restoreRejected==true {reject("actor state rejected")}
            else if restoreWait>15 {reject("collision/actor readiness deadline")}
            else if actorReady,let mode=V10MobilityMode(rawValue:saved.mode),let token=restoreToken {
                let extra=saved.motion
                let codes:[V10MobilityMode:UInt32]=[.orbit:0,.sedan:1,.walk:2,.bicycle:3,.motorcycle:4,.helicopter:5]
                var motion=NYCPlayerMotion(mode:codes[mode] ?? 0,heading:saved.heading,
                    speed:extra == nil ? 0:saved.speed,altitude:mode == .helicopter ? max(0.25,saved.altitude):0,
                    verticalSpeed:mode == .helicopter ? extra?.verticalSpeed ?? 0:0,
                    walkDistance:extra?.walkDistance ?? 0,lean:extra?.lean ?? 0,wheel:extra?.wheel ?? 0,crank:extra?.crank ?? 0,
                    pitch:extra?.pitch ?? 0,roll:extra?.roll ?? 0,rotor:extra?.rotor ?? 0)
                let sedan=mode == .sedan ? extra?.sedan:nil
                var dynamics=NYCDriveContinuation()
                if let sedan{
                    dynamics=NYCDriveContinuation(pitch:sedan.pitch,roll:sedan.roll,heave:sedan.heave,steering:sedan.steering,wheel:sedan.wheel,pitchVelocity:sedan.pitchVelocity,rollVelocity:sedan.rollVelocity,heaveVelocity:sedan.heaveVelocity)
                }
                let road=extra?.road
                let status:UInt32
                if let road{
                    if road.valid,admittedRoadMask & (1<<road.family) != 0,sedan != nil{
                        status=nyc_world_restore_road_family(world,road.family,road.profileRevision,&motion,&dynamics,0)
                    }else{status=UInt32(NYC_DRIVE_NO_GROUND)}
                }else{
                    status=sedan != nil && nyc_world_restore_drive_continuation(world,&dynamics,0)==0 ? UInt32(NYC_DRIVE_NO_GROUND):nyc_world_restore_motion(world,&motion,0)
                }
                if status==UInt32(NYC_DRIVE_CLEAR) {
                    let restoredYaw=Float(extra?.viewYaw ?? saved.observer.yaw)
                    if let committed=model.restoreSavedMode(mode,token:token,yaw:restoredYaw,look:Float(extra?.look ?? 0),firstPerson:saved.firstPerson,reverse:sedan?.reverse ?? false,indoor:saved.interior != nil){
                        if let road{
                            guard nyc_world_restore_road_family(world,road.family,road.profileRevision,&motion,&dynamics,1)==0
                            else{failure?("Road family restore commit mismatch");return nil}
                            model.journal.record("v15RoadFleet","restored exact family \(road.family) profile \(road.profileRevision)")
                        }else{
                            guard nyc_world_restore_motion(world,&motion,1)==0 else{failure?("Player restore commit mismatch");return nil}
                            if sedan != nil && nyc_world_restore_drive_continuation(world,&dynamics,1)==0{failure?("Sedan continuation commit mismatch");return nil}
                        }
                        intent=committed;active=mode;previousMode=mode;yaw=committed.yaw;lookOffset=committed.look
                        transitionHeading=saved.heading;pendingPlayerRestore=nil;resumedMotion=true
                        interior=saved.interior;interiorNotice=interior == nil ? nil:"Indoor state restored"
                        model.journal.record("restoreV3","player mode=\(mode.rawValue) restored after native clearance")
                    }else{reject("generation changed at commit")}
                }else if status != UInt32(NYC_DRIVE_WAITING) && status != UInt32(NYC_DRIVE_COLLISION){reject("no valid ground")}
                // Dynamic overlap or unavailable cells may clear on later ticks;
                // do not move the observer while the restore transaction waits.
            }
        }
        var changedPassenger=false
        if let pilot=passengerPilot,!facadeComparison,pendingPlayerRestore==nil,intent.legacyControlsAllowed{
            pilot.refresh(world:world,actors:actorSimulation,walking:active == .walk,outdoors:interior==nil)
            if pilot.occupied{active = .walk}
            if canMove,active == .walk,interior==nil,intent.pending==nil,
               model.claimPassengerAction(generation:intent.generation){
                changedPassenger=pilot.interact(world:world,actors:actorSimulation,walking:true,outdoors:true)
                model.finishPassengerAction(occupied:pilot.occupied)
                if changedPassenger{
                    model.journal.record("passengerPilot",pilot.occupied ? "native cabin attachment committed":"verified sidewalk exit committed")
                }
            }
            if let reason=pilot.fatalReason{failure?(reason);return nil}
        }
        let passengerOccupied=passengerPilot?.occupied==true
        // Interior domain has exclusive local movement; exterior remains
        // at its verified return anchor and continues streaming.
        var changedInterior=false
        if canMove,intent.legacyControlsAllowed,!facadeComparison,!passengerOccupied,!changedPassenger,pendingPlayerRestore==nil,active == .walk,intent.pending==nil,
           let interiorAction=model.takeInteriorAction(generation:intent.generation){
            // Existing native restore preflight includes dynamic actors, unlike
            // the simpler static spawn probe. Outdoor position stays unchanged.
            let walk=nyc_world_walk_stats(world)
            var anchor=NYCPlayerMotion(mode:2,heading:-Double(yaw),speed:0,altitude:0,verticalSpeed:0,
                walkDistance:walk.distance,lean:0,wheel:0,crank:0,pitch:0,roll:0,rotor:0)
            func clearAnchor()->Bool{walk.ready != 0 && nyc_world_restore_motion(world,&anchor,0)==NYC_DRIVE_CLEAR}
            if !interiorAction.matches(room:interior?.room.rawValue,
                contextPortalID:interior?.retailPortalID,
                prompt:interior?.prompt ?? (interiorAction.portalID != nil ? "Enter city market":"Enter city pavilion")){
                interiorNotice="Interaction changed · approach and retry"
            }else if var space=interior{
                let token:String? = {
                    switch space.interaction{case .lodging(let action):return action.token;case .hospital(let action):return action.token;case .court(let action):return action.token;default:return nil}
                }()
                if token != nil,interiorAction.lodgingToken != token{
                    interiorNotice="Guest service unavailable · wait for room render"
                }else if interiorAction.lodgingToken != nil,
                         token==nil{
                    interiorNotice="Guest service changed · retry"
                }else{
                let action=space.interact()
                if action == .exit{
                    if clearAnchor(){
                        if model.commitInteriorAction(generation:intent.generation,occupied:false,request:interiorAction){
                            guard nyc_world_restore_motion(world,&anchor,1)==NYC_DRIVE_CLEAR else{failure?("Interior return commit mismatch");return nil}
                            interior=nil;interiorNotice=nil;changedInterior=true
                            model.journal.record("interior","returned to verified exterior anchor")
                        }
                    }else{interiorNotice="Return area occupied · retry";model.journal.record("interior","return anchor obstructed; retained indoor state")}
                }else if action != .none && model.commitInteriorAction(generation:intent.generation,occupied:true,request:interiorAction){
                    interior=space;changedInterior=true
                    if case .lodging(let service)=action{interiorNotice=service.title(chinese:false)}
                    else if case .hospital(let service)=action{interiorNotice=service.title}
                    else if case .court(let service)=action{interiorNotice=service.title}
                    else{interiorNotice=action == .amenity ? space.room.actionFeedback:nil}
                    model.journal.record("interior","interaction room=\(space.room.rawValue) used=\(space.used)")
                }
                }
            }else if let portalID=interiorAction.portalID{
                if let portal=qualifiedMarket(world:world,requested:portalID),clearAnchor(){
                    let entry=V14InteriorNavigation.mall.entry
                    let market=V13InteriorState(room:.cafe,x:entry.x,z:entry.y,visited:4,sourceLayout:15,retailPortalID:portal.id)
                    if market.valid,model.commitInteriorAction(generation:intent.generation,occupied:true,request:interiorAction){
                        guard nyc_world_restore_motion(world,&anchor,1)==NYC_DRIVE_CLEAR else{failure?("Market entry commit mismatch");return nil}
                        interior=market;interiorNotice="City market entered";changedInterior=true
                        model.journal.record("interior","game-assigned market portal entered with verified outdoor return anchor")
                    }
                }else{interiorNotice="Market entrance unavailable · approach the frontage"}
            }else if clearAnchor(){
                if model.commitInteriorAction(generation:intent.generation,occupied:true,request:interiorAction){
                    guard nyc_world_restore_motion(world,&anchor,1)==NYC_DRIVE_CLEAR else{failure?("Interior entry commit mismatch");return nil}
                    let source=Bundle.main.bundleURL.appendingPathComponent("NativeWorld/V14Environment/CATALOG.json")
                    if FileManager.default.fileExists(atPath:source.path){
                        let entry=V14InteriorNavigation.hotel.entry
                        interior=V13InteriorState(x:entry.x,z:entry.y,sourceLayout:15)
                    }else{interior=V13InteriorState()}
                    interiorNotice="Fictional city pavilion";changedInterior=true
                    model.journal.record("interior","fictional pavilion entered from verified walking anchor")
                }
            }else{interiorNotice="Clear walkway required · retry"}
        }
        #if targetEnvironment(simulator)
        // Test-only: place the observer at an already admitted forward
        // portal, then execute the same domain interaction as gameplay.
        // This is source-render qualification, not continuous walk QA.
        if canMove,intent.legacyControlsAllowed,!changedInterior,active == .walk,pendingPlayerRestore==nil,
           var space=interior,space.sourceLayout==15,space.hospitalRoom==nil,!space.courtActive,let g=space.navigation,
           space.room != .platform,model.takeInteriorProbeDoor(generation:intent.generation){
            space.x=g.exit.x;space.z=g.exit.y
            if case .door=space.interact(),space.valid,model.commitInteriorAction(generation:intent.generation,occupied:true){
                interior=space;changedInterior=true;interiorNotice="Simulator source-render probe"
            }
        }
        #endif
        var enteredParkedVehicle=false
        var modeChanged=false
        if canMove,intent.legacyControlsAllowed,!resumedMotion,!passengerOccupied,!changedPassenger,pendingPlayerRestore==nil,interior==nil,let target=intent.pending {
            let pos=nyc_world_stats(world)
            let f=nyc_world_flight_stats(world)
            let d=nyc_world_drive_stats(world),r=nyc_world_ride_stats(world)
            let speed=active == .sedan ? d.speed:active == .helicopter ? max(abs(f.speed),hypot(pos.vx,pos.vz)):r.speed
            let stored=parkedVehicles.first{$0.mode==target.rawValue}
            let chosenFamily=target == .sedan ? roadFleet.selected(requested:intent.pendingRoadFamily,fallback:model.selectedRoadFamily()):0
            let storedRoad=target == .sedan ? roadFleet.car(chosenFamily):nil
            let returning=stored != nil || storedRoad != nil
            let road=V15RoadSelection(requested:chosenFamily,parked:storedRoad?.roadFamily,fallback:0)
            let roadEntry=target == .sedan && (chosenFamily != 0 || !roadFleet.cars.isEmpty)
            let spawnRadius:Double=target == .walk ? 0.35:target == .bicycle ? 0.65:target == .motorcycle ? 1.15:target == .helicopter ? 6.5:1.05
            let clearance=returning ? UInt32(NYC_DRIVE_CLEAR):nyc_world_probe_spawn(world,target == .helicopter ? 1:0,spawnRadius)
            var decision=V10TransitionDecision.evaluate(from:active,to:target,altitude:f.altitude,verticalSpeed:f.verticalSpeed,speed:speed,clearance:clearance)
            var transfer:(x:Double,z:Double,radius:Double,aircraft:UInt32)?
            var nextRoadFleet=roadFleet
            var nextVehicles=parkedVehicles
            var enteringOriginalParkedVehicle=false
            var acceptedRoadEntry:(x:Double,z:Double,heading:Double)?
            func result(_ value:UInt32)->V10TransitionDecision{
                value==0 ? .accept:value==1 ? .wait:.reject("No clear transfer path")
            }
            func vacant(_ x:Double,_ z:Double,_ radius:Double,excluding:String?=nil)->Bool{
                let circles=(actorSimulation?.dynamicCircles ?? [])+parkedCircles(excluding:excluding,roadFamily:excluding=="sedan" && storedRoad != nil ? chosenFamily:nil)
                return !circles.contains{hypot(x-Double($0.x),z-Double($0.z))<radius+Double($0.radius)}
            }
            func pathVacant(_ x:Double,_ z:Double,_ radius:Double,excluding:String?=nil)->Bool{
                guard let snapshot=dynamicFootprints(excludingRoad:excluding=="sedan" ? storedRoad?.roadFamily:nil,
                                                      excludingRide:excluding) else{return false}
                for box in snapshot.boxes{
                    let shape=V15RoadFootprint(x:Double(box.x),z:Double(box.z),yaw:Double(box.yaw),
                                               halfX:Double(box.halfX),halfZ:Double(box.halfZ))
                    if !shape.clearTransfer(ax:pos.x,az:pos.z,bx:x,bz:z,radius:0.3,endRadius:radius){return false}
                }
                let dx=x-pos.x,dz=z-pos.z,len=dx*dx+dz*dz
                for circle in snapshot.circles.dropFirst(snapshot.boxes.count){
                    let cx=Double(circle.x)-pos.x,cz=Double(circle.z)-pos.z
                    let t=len>0 ? max(0,min(1,(cx*dx+cz*dz)/len)):0
                    let minimum=hypot(cx-dx*t,cz-dz*t)-Double(circle.radius)
                    let start=hypot(cx,cz)-Double(circle.radius)
                    let end=hypot(cx-dx,cz-dz)-Double(circle.radius)
                    if end<radius || minimum<min(0.3,start)-1e-8{return false}
                }
                return true
            }
            if decision == .accept && active.powered {
                let ready=active == .sedan ? d.ready:active == .helicopter ? f.ready:r.ready
                if ready==0{decision = .wait}
                else{
                    let family=nyc_world_drive_family(world)
                    let parkedRadius:Double=active == .sedan ? V12ParkedSedan(x:pos.x,z:pos.z,y:d.groundY,heading:priorHeading,family:family==0 ? nil:family).radius:active == .helicopter ? 6.5:active == .motorcycle ? 1.2:0.8
                    let shape=V12ParkedSedan(x:pos.x,z:pos.z,y:d.groundY,heading:priorHeading,family:family==0 ? nil:family).footprint
                    let offset=active == .sedan ? shape.halfX+0.5:parkedRadius+0.5
                    let aircraft:UInt32=active == .helicopter ? 2:0
                    var waiting=false
                    // Use the same complete road body and contact footprint
                    // as entry, instead of rejecting empty circle corners.
                    let parkingClearance=active == .sedan ?
                        nyc_world_enter_drive_family(world,family,pos.x,pos.z,priorHeading,0):
                        (vacant(pos.x,pos.z,parkedRadius) ? UInt32(NYC_DRIVE_CLEAR):UInt32(NYC_DRIVE_COLLISION))
                    if parkingClearance != UInt32(NYC_DRIVE_CLEAR){decision=result(parkingClearance)}
                    else{
                        for side in [1.0,-1.0]{
                            let x=pos.x+cos(priorHeading)*side*offset,z=pos.z+sin(priorHeading)*side*offset
                            let status=nyc_world_park_transfer(world,x,z,0.35,aircraft,0)
                            if status==1{waiting=true}
                            if status==0 && pathVacant(x,z,0.35){transfer=(x,z,0.35,aircraft);break}
                        }
                        if transfer != nil{
                            if active == .sedan{
                                let p=V12ParkedSedan(x:pos.x,z:pos.z,y:d.groundY,heading:priorHeading,family:family==0 ? nil:family)
                                if !nextRoadFleet.park(p){decision = .reject("Invalid or occupied road parking slot")}
                            }
                            else{
                                let p=V13ParkedVehicle(mode:active.rawValue,x:pos.x,z:pos.z,
                                    y:active == .helicopter ? f.altitude:r.groundY,heading:priorHeading,
                                    wheel:active == .helicopter ? 0:r.wheel,crank:active == .helicopter ? 0:r.crank,rotor:active == .helicopter ? f.rotor:0)
                                if !p.valid{decision = .reject("Invalid parking state")}
                                else{nextVehicles.removeAll{$0.mode==p.mode};nextVehicles.append(p);nextVehicles.sort{$0.id<$1.id}}
                            }
                        }else{decision=waiting ? .wait:.reject("No clear exit beside vehicle")}
                    }
                }
            }else if decision == .accept && returning {
                let x=stored?.x ?? storedRoad?.x ?? pos.x,z=stored?.z ?? storedRoad?.z ?? pos.z
                let range=target == .helicopter ? 8.0:4.0
                let aircraft:UInt32=target == .helicopter ? 1:0
                if hypot(x-pos.x,z-pos.z)>range {
                    // A remote mode selection recalls the single parked
                    // vehicle to the current location, not the player to
                    // the old location. Commit removal only after fresh
                    // local spawn and dynamic clearance checks succeed.
                    decision=result(nyc_world_probe_spawn(world,aircraft,spawnRadius))
                    if decision == .accept && !roadEntry && !vacant(pos.x,pos.z,spawnRadius,excluding:target.rawValue){
                        decision = .reject("Vehicle recall area occupied")
                    }
                    if decision == .accept {
                        if target == .sedan{nextRoadFleet.take(chosenFamily)}else{nextVehicles.removeAll{$0.mode==target.rawValue}}
                    }
                }else{
                    // Walk to the selected road-car center; its body is
                    // separately admitted by the native family preflight.
                    let transferRadius=roadEntry ? 0.35:spawnRadius
                    decision=result(nyc_world_park_transfer(world,x,z,transferRadius,aircraft,0))
                    if decision == .accept && !pathVacant(x,z,transferRadius,excluding:target.rawValue){decision = .reject("Vehicle entry obstructed")}
                    if decision == .accept{
                        transfer=(x,z,transferRadius,aircraft)
                        enteringOriginalParkedVehicle=true
                        transitionHeading=stored?.heading ?? storedRoad?.heading ?? priorHeading
                        if target == .sedan{nextRoadFleet.take(chosenFamily)}else{nextVehicles.removeAll{$0.mode==target.rawValue}}
                    }
                }
            }else if decision == .accept && target.powered && !roadEntry && !vacant(pos.x,pos.z,spawnRadius){
                decision = .reject("Vehicle spawn occupied")
            }
            if decision == .accept && roadEntry{
                if !road.admitted(mask:admittedRoadMask){
                    decision = .reject("Selected road model is not available")
                }else{
                    let x=transfer?.x ?? pos.x,z=transfer?.z ?? pos.z
                    // Only the selected parked family is excluded from the
                    // probe. All other owned cars remain physical obstacles.
                    guard let probe=dynamicFootprints(excludingRoad:storedRoad?.roadFamily),
                          installDynamic(probe,world:world) else{
                        failure?("Road entry collision snapshot rejected");return nil
                    }
                    let check=nyc_world_enter_drive_family(world,chosenFamily,x,z,transitionHeading,0)
                    // Restore the live snapshot before resolving the UI generation.
                    guard installDynamic(dynamic,world:world)
                    else{failure?("Road entry snapshot rollback failed");return nil}
                    decision=result(check)
                    if decision == .accept{
                        acceptedRoadEntry=(x,z,transitionHeading)

                    }
                }
            }
            if model.resolveMode(target,generation:intent.generation,decision:decision,heading:transitionHeading) {
                if let p=transfer{
                    guard nyc_world_park_transfer(world,p.x,p.z,p.radius,p.aircraft,1)==0 else{failure?("Transfer commit mismatch");return nil}
                }
                roadFleet=nextRoadFleet;parkedVehicles=nextVehicles
                guard let updatedDynamic=dynamicFootprints(),installDynamic(updatedDynamic,world:world)
                else{failure?("Parking snapshot rejected");return nil}
                if active == .sedan && nyc_world_drive_family(world) != 0{
                    guard nyc_world_leave_drive_family(world) != 0 else{failure?("Road exit commit mismatch");return nil}
                }
                if let entry=acceptedRoadEntry{
                    guard nyc_world_enter_drive_family(world,chosenFamily,entry.x,entry.z,entry.heading,1)==0
                    else{failure?("Road family entry commit mismatch");return nil}
                    enteredParkedVehicle=true
                    model.journal.record("v15RoadFleet","player family \(chosenFamily) committed; exact family continuation enabled")
                }
                if enteringOriginalParkedVehicle,let p=stored{
                    var m=NYCPlayerMotion(mode:target == .helicopter ? 5:target == .motorcycle ? 4:3,heading:p.heading,speed:0,
                        altitude:target == .helicopter ? p.y:0,verticalSpeed:0,walkDistance:0,lean:0,wheel:p.wheel,crank:p.crank,pitch:0,roll:0,rotor:p.rotor)
                    guard nyc_world_restore_motion(world,&m,1)==0 else{failure?("Parked vehicle restore mismatch");return nil}
                    enteredParkedVehicle=true
                }
                // Resolve the same local input generation, not a newer UI
                // request. The first published pose now uses the committed
                // perspective and gear, with neutral controls for this tick.
                guard intent.resolve(target,generation:intent.generation,decision:.accept,heading:transitionHeading) else{failure?("Local transition snapshot mismatch");return nil}
                modeChanged=true;active=intent.active;yaw=intent.yaw;lookOffset=intent.look
                model.journal.record("mobility","\(previousMode.rawValue) -> \(target.rawValue) at \(pos.x),\(pos.z)")
            }
        }
        let acceptsControls=canMove && intent.legacyControlsAllowed && !passengerOccupied && !changedPassenger && intent.pending == nil && pendingPlayerRestore==nil && !resumedMotion && !modeChanged && !changedInterior
        let selection=model.environmentSelection()
        let timeMode=facadeComparison ? V9TimeMode.golden:selection.0
        if timeMode != previousTimeMode {cycleElapsed=0;previousTimeMode=timeMode}
        if timeMode == .cycle {cycleElapsed+=timestep}
        if !facadeComparison {
            weather.advance(dt:timestep,mode:selection.1)
            surfaceWater.advance(dt:timestep,rain:weather.rain,time:weather.elapsed)
        }
        let baseline=timeMode.sample(elapsed:cycleElapsed)
        let input=acceptsControls ? intent.effectiveInput : SIMD2<Double>.zero
        let motionStep=resumedMotion || holdForProof || !intent.legacyControlsAllowed || changedInterior || changedPassenger || passengerOccupied ? 0:timestep
        let c=Double(cos(yaw)),s=Double(sin(yaw))
        switch active {
        case .sedan:
            if previousMode != active && !enteredParkedVehicle { nyc_world_reset_drive(world,transitionHeading) }
            let command=acceptsControls ? intent.driveCommand:V13DriveCommand()
            let position=nyc_world_stats(world)
            let water=V12Weather.roadWetness(baseline:baseline,regional:surfaceWater.sample(x:position.x,z:position.z,fallback:weather.water))
            lastRoadWetness=water
            nyc_world_drive_surface(world,command.steer,command.gas,command.brake,command.reverse ? 1:0,water,motionStep)
        case .walk:
            if previousMode != active { nyc_world_reset_walk(world,transitionHeading) }
            if interior != nil{
                if acceptsControls{interior?.move(x:input.x*c+input.y*s,z:-input.x*s+input.y*c,dt:motionStep)}
            }else{nyc_world_walk_step(world,input.x*c+input.y*s,-input.x*s+input.y*c,motionStep)}
        case .helicopter:
            if previousMode != active && !enteredParkedVehicle { nyc_world_reset_flight(world,transitionHeading) }
            nyc_world_flight_controls(world,acceptsControls ? intent.effectiveFlightYaw:0,-input.y,input.x,acceptsControls ? intent.effectiveLift:0,motionStep)
        case .bicycle,.motorcycle:
            if previousMode != active && !enteredParkedVehicle { nyc_world_reset_ride(world,transitionHeading) }
            nyc_world_ride_step(world,input.x,-input.y,active == .motorcycle ? 1:0,motionStep)
        case .orbit:
            nyc_world_step(world,input.x*c+input.y*s,-input.x*s+input.y*c,motionStep)
        }
        previousMode=active
        let flight=nyc_world_flight_stats(world)
        let ride=nyc_world_ride_stats(world)
        var walk=nyc_world_walk_stats(world)
        let drive=nyc_world_drive_stats(world)
        var stats = nyc_world_stats(world)
        // The actor simulation owns its mutable state during this step.
        // Density changes govern new admissions; do not delete nearby actors.
        // Sample one environment snapshot before all dependent simulation/rendering.
        // Weather and its dry-floor baseline were sampled before motion
        // so the tyre model and renderer consume the same environment tick.
        let localCloud=V13Atmosphere.coverage(x:stats.x,z:stats.z,time:weather.elapsed)
        let environment=facadeComparison ? baseline:weather.apply(to:baseline,localCoverage:localCloud)
        // Use the player eye, not the orbit camera. Only apply roof shelter
        // to the first-person walking view; missing cells remain exposed.
        let roofCovered=passengerOccupied || interior != nil || (active == .helicopter && intent.firstPerson) || (active == .walk && intent.firstPerson && walk.ready != 0 &&
            nyc_world_roof_cover(world,stats.x,stats.z,walk.groundY+Double(active.eyeHeight))==1)
        let weatherUniform:SIMD4<Float> = facadeComparison ? .zero:weather.shader
        let weatherPhase=facadeComparison ? "diagnostic-clear":weather.current.rawValue
        let trafficNight=environment.state.w
        let trafficTarget=UInt32(pressureLevel>=2 ? 24:pressureLevel==1 ? 36:trafficNight>0.65 ? 32:48)
        let populationHour=timeMode.hour(elapsed:cycleElapsed)
        let observations=actorSimulation?.advance(stats:stats,dt:facadeComparison || passengerPilot?.holdTraffic==true ? 0:timestep,target:trafficTarget,pedestrianTarget:pressureLevel>=2 ? 32:pressureLevel==1 ? 48:96,playerRadius:passengerOccupied || active == .orbit || (active == .helicopter && flight.altitude>=4) ? 0:active == .helicopter ? 6.5:active == .walk ? 0.35:active == .sedan ? (nyc_world_drive_family(world)==0 ? 2.2:V12ParkedSedan(x:stats.x,z:stats.z,y:drive.groundY,heading:drive.heading,family:nyc_world_drive_family(world)).radius):1.2,populationHour:populationHour,populationRain:weather.rain,parkedRoads:roadFleet.cars,parkedVehicles:parkedVehicles) ?? []
        if let pilot=passengerPilot,!facadeComparison,pendingPlayerRestore==nil,intent.legacyControlsAllowed{
            // Traffic owns the latest bus pose. Apply that exact seat before
            // camera, world authority, map, and render snapshot publication.
            pilot.refresh(world:world,actors:actorSimulation,walking:active == .walk,outdoors:interior==nil)
            if let reason=pilot.fatalReason{failure?(reason);return nil}
            if pilot.occupied{
                stats=nyc_world_stats(world)
                walk=nyc_world_walk_stats(world)
            }
        }
        if actorSimulation?.restoreRejected==true && !reportedActorRestore {
            reportedActorRestore=true;model.journal.record("restoreV3","NPC checkpoint rejected by native graph; fresh population; V3 writes inhibited")
        }
        let parkedObservations=roadFleet.cars.map{V12EntityObservation(key:.init(kind:.parkedVehicle,id:$0.roadFamily==0 ? 1:16+$0.roadFamily),x:$0.x,z:$0.z)}+parkedVehicles.map{V12EntityObservation(key:.init(kind:.parkedVehicle,id:$0.id),x:$0.x,z:$0.z)}
        let revision=actorSimulation?.revision ?? 0
        let observer=SIMD2(stats.x,stats.z)
        let displaced=authorityObserver.map{hypot($0.x-stats.x,$0.y-stats.z)>=8} ?? true
        if actorRevision != revision || authorityRoadFleet != roadFleet || authorityVehicles != parkedVehicles || displaced {
            worldAuthority.reconcile(observations+parkedObservations,observerX:stats.x,observerZ:stats.z)
            actorRevision=revision;authorityRoadFleet=roadFleet;authorityVehicles=parkedVehicles;authorityObserver=observer
        }
        if now-lastWorldLog>=1 {
            lastWorldLog=now
            let snapshot=worldAuthority.snapshot
            if let a=actorSimulation {
                let p=a.pedestrianMetrics
                let work=a.pedestrianWork
                model.journal.record("entityBudget","simMS=\(a.simulationMS) peakMS=\(a.peakSimulationMS) reusedFrames=\(a.skippedFrames) near=\(work.near) far=\(work.far) neighborChecks=\(work.checks) routeRebuilds=\(work.rebuilds) routeChecks=\(work.candidates)")
                let population=a.populationMetrics
                model.journal.record("populationSchedule","target=\(population.target) scheduled=\(population.scheduled) trips=\(population.trips) arrivals=\(population.arrivals)")
                let civilian=a.civilianScheduleMetrics
                let purposes=civilian.purposes.keys.sorted().map{"\($0):\(civilian.purposes[$0] ?? 0)"}.joined(separator:",")
                model.journal.record("v15CivilianSchedule","expanded=\(civilian.expanded) discovered=\(civilian.discovered) active=\(civilian.activities) purposes=\(purposes) began=\(civilian.events.began) completed=\(civilian.events.completed) retired=\(civilian.events.streamedOut) boarded=\(civilian.events.boarded) consistent=\(civilian.consistent)")
                let admission=a.loadAdmission
                model.journal.record("v15ActorAdmission","phase=\(admission.phase) attempts=\(admission.attempts) deferrals=\(admission.deferrals) starts=\(admission.starts) completed=\(admission.completed)")
                let crossing=a.crossingMetrics
                let separation=a.pedestrianSeparationMetrics
                model.journal.record("v15PedestrianSeparation","checks=\(separation.checks) conflicts=\(separation.conflicts) headOnYields=\(separation.headOnYields) junctionYields=\(separation.junctionYields) followingLimited=\(separation.followingLimited) followingHeld=\(separation.followingHeld)")
                model.journal.record("v15ActorHealth","rejected=\(a.rejectedActorTicks) consecutive=\(a.consecutiveActorRejects) recovered=\(a.recoveredActorStalls) preLeaseRetired=\(a.preLeaseRetirements) completedCrossingRecovered=\(a.completedCrossingRecoveries) remainingCrossingRecovered=\(a.remainingCrossingRecoveries)")
                let rejected=a.rejectionLedger
                model.journal.record("v15ActorRejectDetail","obstacles=\(rejected.obstacleTicks) crossing=\(rejected.crossingTicks) firstKind=\(rejected.firstKind?.rawValue ?? "none") firstTick=\(rejected.firstTrafficTick.map(String.init) ?? "none") current=\(rejected.currentKind?.rawValue ?? "none") longest=\(rejected.longest) lastRecovered=\(rejected.lastRecoveredLength) attemptedSeconds=\(rejected.consecutiveAttemptSeconds)")
                model.journal.record("pedestrianSimulation","active=\(a.pedestrianPoses.count) spawned=\(p.spawned) retired=\(p.retired) transitions=\(p.transitions) crossing=\(crossing.active) entries=\(crossing.entries) waits=\(crossing.waits)")
            }
            if let t=actorSimulation?.trafficStats {
                model.journal.record("trafficSimulation","tick=\(t.tick) active=\(t.active) target=\(t.target) signals=\(t.signalizedLanes) waiting=\(t.waiting) redWait=\(t.redWaitTicks) congestionChoices=\(t.congestionChoices) spawned=\(t.spawned) retired=\(t.retired)")
            }
            model.journal.record("worldSimulation","tick=\(snapshot.tick) actors=\(snapshot.entities.count) cells=\(snapshot.cells.count) admissions=\(worldAuthority.admitted) retirements=\(worldAuthority.retired) rejected=\(worldAuthority.rejectedSnapshots) discarded=\(worldAuthority.clock.discardedSeconds)")
        }
        var tiles=[NYCTile](repeating:NYCTile(),count:Int(NYC_TILE_CAPACITY))
        let count=tiles.withUnsafeMutableBufferPointer{Int(nyc_world_copy_tiles(world,$0.baseAddress,UInt32($0.count)))}
        let camera=candidate ? sampleCamera(world:world,active:active,yaw:yaw,lookOffset:lookOffset,viewPitch:intent.viewPitch,firstPerson:intent.firstPerson,
            stats:stats,drive:drive,walk:walk,ride:ride,flight:flight,dt:timestep):nil
        let heading=active == .helicopter ? flight.heading:active == .sedan ? drive.heading:active == .walk ? walk.heading:active.groundVehicle ? ride.heading:-Double(yaw)
        let speed=active == .helicopter ? flight.speed:active == .sedan ? drive.speed:active == .walk ? walk.speed:active.groundVehicle ? ride.speed:hypot(stats.vx,stats.vz)
        var motion=V12PlayerMotionState(viewYaw:Double(yaw),look:Double(lookOffset),verticalSpeed:active == .helicopter ? flight.verticalSpeed:0,walkDistance:walk.distance,lean:ride.lean,wheel:ride.wheel,crank:ride.crank,pitch:flight.pitch,roll:flight.roll,rotor:flight.rotor)
        if active == .sedan{
            let d=nyc_world_capture_drive_continuation(world)
            motion.sedan = .init(pitch:d.pitch,roll:d.roll,heave:d.heave,steering:d.steering,wheel:d.wheel,pitchVelocity:d.pitchVelocity,rollVelocity:d.rollVelocity,heaveVelocity:d.heaveVelocity,reverse:intent.reverseSelected)
            let family=nyc_world_drive_family(world)
            if family != 0{motion.road = .init(schema:1,family:family,profileRevision:1)}
        }
        let continuation:V12CheckpointState? = candidate && intent.checkpointAllowed && !roadTrialUnsaved && !passengerOccupied && !facadeComparison && pendingPlayerRestore==nil && !playerRestoreRejected && actorSimulation?.checkpoint != nil && actorSimulation?.restoreRejected != true ? .init(observer:.init(x:stats.x,z:stats.z,yaw:Double(camera?.yaw ?? yaw),roadFleet:roadFleet,parkedVehicles:parkedVehicles.isEmpty ? nil:parkedVehicles),mode:active.rawValue,heading:heading,speed:speed,altitude:active == .helicopter ? flight.altitude:0,firstPerson:intent.firstPerson,tick:worldAuthority.clock.tick,timeMode:timeMode.rawValue,weatherMode:selection.1.rawValue,weatherPhase:weather.current.rawValue,cycleElapsed:cycleElapsed,weatherElapsed:weather.elapsed,cloud:weather.cloud,rain:weather.rain,fog:weather.fog,water:weather.water,actors:actorSimulation?.checkpoint,motion:motion,surfaceWater:surfaceWater,interior:interior):nil
        let dynamics=nyc_world_drive_dynamics(world)
        var roadReading:V15RoadTelemetryReading?
        if NYCV8PreviewModel.roadTelemetryEnabled && active == .sedan &&
            intent.pending==nil && pendingPlayerRestore==nil && !playerRestoreRejected &&
            !passengerOccupied && !facadeComparison && canMove{
            roadReading=roadTrip.observe(V15RoadTelemetryNative.capture(world:world,
                tick:worldAuthority.clock.tick,seconds:worldAuthority.clock.seconds,
                wetness:lastRoadWetness,reverse:intent.reverseSelected))
        }else{roadTrip.clear()}
        return .init(active:active,yaw:yaw,lookOffset:lookOffset,viewPitch:intent.viewPitch,firstPerson:intent.firstPerson,
            stats:stats,drive:drive,driveDynamics:dynamics,walk:walk,ride:ride,flight:flight,timeMode:timeMode,
            environment:environment,weatherUniform:weatherUniform,worldHour:populationHour,roofCovered:roofCovered,surfaceWater:surfaceWater,interior:interior,interiorNotice:interiorNotice,weatherPhase:weatherPhase,timestep:timestep,actors:(actorSimulation?.presentation ?? .empty).grounded(world:world),tiles:Array(tiles.prefix(count)),installed:physics.installed,physicsVersions:physics.versions,physicsError:physicsError,actorError:actorSimulation?.error,roadFleet:roadFleet,parkedVehicles:parkedVehicles,seconds:worldAuthority.clock.seconds,tick:worldAuthority.clock.tick,camera:camera,continuation:continuation,mobilityFence:intent.checkpointFence,roadFamily:active == .sedan ? nyc_world_drive_family(world):0,roadTrialUnsaved:roadTrialUnsaved || (admittedRoadMask != 0 && continuation == nil),passenger:passengerPilot?.state ?? .disabled,retailEntrance:active == .walk && intent.legacyControlsAllowed && !passengerOccupied && !facadeComparison && canMove && intent.pending==nil ? qualifiedMarket(world:world):nil,retailNearby:nearbyMarkets(world:world,now:now,eligible:active == .walk && intent.legacyControlsAllowed && !passengerOccupied && !facadeComparison && canMove && intent.pending==nil),roadTelemetry:roadReading)
    }


}
