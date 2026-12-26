import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
let valid=V8ObserverCheckpoint(x:-128.5,z:320.25,yaw:0.5)
let encoded=try JSONEncoder().encode(valid)
precondition(V8ObserverCheckpoint.decode(encoded)==valid)
precondition(V8ObserverCheckpoint.decode(Data("{}".utf8))==nil)
precondition(!V8ObserverCheckpoint(x:1_000_001,z:0,yaw:0).valid)
let j=V8RuntimeJournal()
j.transition(.metal);j.transition(.streaming)
precondition(!j.completed(massing:200,triangles:0,issue:nil))
precondition(!j.completed(massing:200,triangles:200,issue:"resource error"))
precondition(!j.completed(massing:200,triangles:200,issue:nil,resourcesReady:false))
precondition(j.snapshot().firstFrameMS==nil)
precondition(j.completed(massing:200,triangles:200,issue:nil))
precondition(j.snapshot().phase == .firstFrame)
precondition(!j.completed(massing:200,triangles:200,issue:nil))
precondition(j.snapshot().phase == .running)
j.transition(.suspended)
precondition(!j.completed(massing:200,triangles:200,issue:nil))
precondition(j.snapshot().phase == .suspended)
j.resume();precondition(j.snapshot().phase == .running)
j.transition(.failed);j.resume()
precondition(!j.completed(massing:200,triangles:200,issue:nil))
precondition(j.snapshot().phase == .failed)
for i in 0..<200 {j.record("metric","\(i)")}
precondition(j.snapshot().events.count==128 && j.snapshot().dropped>0)
print("V8 runtime: checkpoint validation, same-frame evidence, suspend/resume, sticky failure, bounded journal PASS")

var watchdog=V8StartupWatchdog()
for i in 0...20 {precondition(!watchdog.sample(now:Double(i),active:true,ready:false))}
precondition(!watchdog.sample(now:21,active:false,ready:false))
precondition(!watchdog.sample(now:1000,active:true,ready:false))
for i in 1001..<1040 {precondition(!watchdog.sample(now:Double(i),active:true,ready:false))}
precondition(watchdog.sample(now:1040,active:true,ready:false))
let timeout=V8RuntimeJournal();timeout.transition(.streaming)
precondition(timeout.expireStartup())
precondition(!timeout.completed(massing:500,triangles:500,issue:nil))
precondition(!j.expireStartup())
let started=V8RuntimeJournal();started.transition(.streaming)
precondition(started.completed(massing:500,triangles:500,issue:nil))
precondition(!started.expireStartup())
print("V8 startup watchdog: active-time accounting and first-frame race protection PASS")

let parked=V12ParkedSedan(x:12,z:34,y:0.16,heading:1)
let saved=V8ObserverCheckpoint(x:15,z:34,yaw:0,parked:parked)
let savedBytes=try JSONEncoder().encode(saved)
precondition(V8ObserverCheckpoint.decode(savedBytes)?.parked==parked)
let badParked=V8ObserverCheckpoint(x:0,z:0,yaw:0,parked:.init(x:1_000_001,z:0,y:0,heading:0))
precondition(!badParked.valid)

let scoped=V8RuntimeJournal()
scoped.transition(.streaming)
let epoch0=scoped.scope()
let r0=scoped.beginGPUFrame(epoch:epoch0,now:1)!
let r1=scoped.beginGPUFrame(epoch:epoch0,now:2)!
precondition(scoped.beginGPUFrame(epoch:epoch0,now:3)==nil)
scoped.setSurfacePaused(true,now:3)
precondition(!scoped.checkGPUStall(now:100))
scoped.setSurfacePaused(false,now:101)
precondition(!scoped.finishGPUFrame(r0,now:102))
precondition(!scoped.completed(massing:500,triangles:500,issue:nil,scope:epoch0))
// The old receipt receives a fresh active grace interval at resume,
// not an extension when another stale receipt completes at 102.
precondition(!scoped.checkGPUStall(now:115.99))
precondition(scoped.checkGPUStall(now:116))
precondition(scoped.currentPhase() == .failed)
precondition(!scoped.finishGPUFrame(r1,now:118))
precondition(scoped.diagnosticSnapshot().gpuOutstanding==0)
let root=scoped.diagnosticSnapshot().firstFault?.sequence
for i in 0..<1400 {scoped.record("metric","\(i)")}
let full=scoped.diagnosticSnapshot()
precondition(full.normal.count==1024 && full.droppedNormal>0 && full.firstFault?.sequence==root && root != nil)
precondition(full.staleCallbacks==2)
print("V12 architecture: scoped GPU receipts, pause-safe independent stall predicate, bounded diagnostic rings and first fault PASS")

let resource=V12ResourceAuthority()
let measured=V12ResourceAuthority.Sample(nearCPU:140,coarseCPU:200,nearGPU:100,coarseGPU:300,hdr:40,shadow:20,metalAllocated:500,headroom:1024*1024*1024,nearBudget:136,pendingIO:3,epoch:1,timestamp:1)
precondition(resource.observe(measured) && resource.snapshot().trimRecommended)
precondition(resource.admit(id:1,epoch:1,bytes:20))
precondition(resource.admit(id:2,epoch:2,bytes:20))
precondition(!resource.admit(id:3,epoch:2,bytes:20))
precondition(!resource.release(id:1,epoch:2))
precondition(resource.snapshot().leasedBytes==40)
precondition(resource.release(id:1,epoch:1))
precondition(!resource.release(id:1,epoch:1))
precondition(resource.snapshot().leases==1 && resource.snapshot().peakLeasedBytes==40)
let simHealth=V8RuntimeJournal()
simHealth.transition(.streaming)
simHealth.expectSimulation(now:1)
simHealth.pulseSimulation(epoch:simHealth.scope(),now:5)
precondition(!simHealth.checkSimulationStall(now:19.9))
simHealth.setSurfacePaused(true,now:20)
precondition(!simHealth.checkSimulationStall(now:100))
simHealth.setSurfacePaused(false,now:101)
precondition(!simHealth.checkSimulationStall(now:101))
precondition(simHealth.checkSimulationStall(now:116))
precondition(simHealth.currentPhase() == .failed)
print("V12 resource ownership, scoped lease and independent simulation health PASS")

let ioLedger=V12ResourceAuthority()
let io1=ioLedger.reserveIO(bytes:32*1024*1024,now:1)!
let io2=ioLedger.reserveIO(bytes:32*1024*1024,now:2)!
precondition(ioLedger.reserveIO(bytes:1,now:3)==nil)
ioLedger.finishIO(io1)
precondition(ioLedger.oldestUnfinishedIO()==2 && ioLedger.snapshot().ioBytes==64*1024*1024)
ioLedger.releaseIO(io1)
precondition(ioLedger.reserveIO(bytes:1,now:4) != nil)
ioLedger.releaseIO(io2)
precondition(!ioLedger.authorizeAllocation(bytes:1,headroom:64*1024*1024))
precondition(ioLedger.authorizeAllocation(bytes:1,headroom:128*1024*1024))
let ioJournal=V8RuntimeJournal()
ioJournal.transition(.streaming);ioJournal.expectSimulation(now:0)
let ticket=ioJournal.resources.reserveIO(bytes:1,now:0)!
precondition(!ioJournal.checkIOStall(now:0))
precondition(!ioJournal.checkIOStall(now:44))
ioJournal.setSurfacePaused(true,now:44)
ioJournal.acknowledgeSimulationFreeze(epoch:ioJournal.scope())
precondition(ioJournal.diagnosticSnapshot().simulationFreezeEpoch==ioJournal.scope())
precondition(!ioJournal.checkIOStall(now:500))
ioJournal.setSurfacePaused(false,now:501)
precondition(!ioJournal.checkIOStall(now:501))
precondition(!ioJournal.checkIOStall(now:545))
precondition(ioJournal.checkIOStall(now:546))
ioJournal.resources.releaseIO(ticket)
let reproof=V8RuntimeJournal()
reproof.transition(.streaming)
precondition(reproof.completed(massing:200,triangles:200,issue:nil,scope:reproof.scope()))
precondition(reproof.hasCurrentRenderProof())
reproof.setSurfacePaused(true,now:1);reproof.setSurfacePaused(false,now:2)
precondition(!reproof.hasCurrentRenderProof())
_ = reproof.completed(massing:200,triangles:200,issue:nil,scope:reproof.scope())
precondition(reproof.hasCurrentRenderProof())
print("V12 IO admission, payload lifetime, pause-aware timeout and current epoch reproof PASS")

let rapid=V8RuntimeJournal()
rapid.transition(.streaming);rapid.expectSimulation(now:0)
let prePause=rapid.scope()
precondition(rapid.completed(massing:200,triangles:200,issue:nil,scope:prePause))
let oldGPU=rapid.beginGPUFrame(epoch:prePause,now:1)!
rapid.setSurfacePaused(true,now:2)
let freeze=rapid.freezeRequest()!
rapid.setSurfacePaused(false,now:3)
let resumedEpoch=rapid.scope()
precondition(freeze != resumedEpoch && rapid.freezeRequest()==freeze)
precondition(!rapid.accepts(resumedEpoch))
precondition(rapid.beginGPUFrame(epoch:resumedEpoch,now:3)==nil)
precondition(!rapid.completed(massing:200,triangles:200,issue:nil,scope:resumedEpoch))
precondition(!rapid.acknowledgeSimulationFreeze(epoch:resumedEpoch))
precondition(rapid.acknowledgeSimulationFreeze(epoch:freeze))
precondition(rapid.accepts(resumedEpoch) && rapid.waitingForResumeProof())
precondition(!rapid.finishGPUFrame(oldGPU,now:4))
precondition(!rapid.hasCurrentRenderProof())
precondition(!rapid.checkResumeProofStall(now:4))
precondition(!rapid.checkResumeProofStall(now:33.9))
_ = rapid.completed(massing:200,triangles:200,issue:nil,scope:resumedEpoch)
precondition(rapid.hasCurrentRenderProof() && !rapid.waitingForResumeProof())
precondition(!rapid.checkResumeProofStall(now:40))
rapid.transition(.suspended)
let appFreeze=rapid.freezeRequest()!
rapid.setSurfacePaused(true,now:41)
let newerFreeze=rapid.freezeRequest()!
rapid.resume();rapid.setSurfacePaused(false,now:42)
precondition(!rapid.acknowledgeSimulationFreeze(epoch:appFreeze))
precondition(rapid.acknowledgeSimulationFreeze(epoch:newerFreeze))
precondition(!rapid.checkResumeProofStall(now:42))
precondition(!rapid.checkResumeProofStall(now:71.9))
precondition(rapid.checkResumeProofStall(now:72))
precondition(rapid.currentPhase() == .failed)
print("V12 rapid lifecycle freeze barrier, stale callback rejection, resume reproof timeout PASS")

let retiring=V8RuntimeJournal()
retiring.transition(.streaming);retiring.expectSimulation(now:0)
let retiringFrame=retiring.beginGPUFrame(epoch:retiring.scope(),now:1)!
precondition(retiring.resources.admit(id:retiringFrame.id,epoch:retiringFrame.epoch,bytes:4096))
let retiringIO=retiring.resources.reserveIO(bytes:4096,now:1)!
let retiringAllocation=retiring.resources.reserveAllocation(bytes:4096,headroom:0)!
let retirementEpoch=retiring.beginRetirement()
precondition(retiring.beginRetirement()==retirementEpoch)
precondition(!retiring.accepts(retirementEpoch))
precondition(retiring.beginGPUFrame(epoch:retirementEpoch,now:2)==nil)
precondition(retiring.resources.reserveIO(bytes:1,now:2)==nil)
precondition(!retiring.resources.authorizeAllocation(bytes:1,headroom:0))
precondition(!retiring.acknowledgeRetirement(.audio,epoch:retirementEpoch-1))
for owner in V8RuntimeJournal.RetirementOwner.allCases {
    precondition(retiring.acknowledgeRetirement(owner,epoch:retirementEpoch))
    precondition(!retiring.acknowledgeRetirement(owner,epoch:retirementEpoch))
}
precondition(!retiring.retirementStatus().drained)
precondition(!retiring.finishGPUFrame(retiringFrame,now:3))
precondition(!retiring.retirementStatus().drained)
precondition(retiring.resources.release(id:retiringFrame.id,epoch:retiringFrame.epoch))
retiring.resources.finishIO(retiringIO)
precondition(!retiring.retirementStatus().drained)
retiring.resources.releaseIO(retiringIO)
precondition(!retiring.retirementStatus().drained)
retiringAllocation()
precondition(retiring.retirementStatus().drained)
precondition(!retiring.completed(massing:500,triangles:500,issue:nil,scope:retirementEpoch))
print("V12 retirement: real owner ACKs, admission closed, GPU/IO leases drained, stale proof rejected PASS")

let sceneJournal=V8RuntimeJournal()
sceneJournal.transition(.streaming)
func scene(_ e:UInt64,mass:Int=0,ground:Int=0,terrain:Int=0,encodedTerrain:Int?=nil,ready:Bool=true,flying:Bool=false,build:String=String(repeating:"a",count:40),session:String?=nil)->V8RuntimeJournal.SceneEvidence{
    .init(build:build,session:session ?? sceneJournal.session,epoch:e,tick:42,width:844,height:390,x:12,z:34,altitude:flying ? 80:0,flying:flying,resourcesReady:ready,terrainReady:ready,
          expectedMassing:mass,encodedMassing:mass,expectedStatic:ground,encodedStatic:ground,expectedTerrain:terrain,encodedTerrain:encodedTerrain ?? terrain,boroughVisible:0)
}
let sceneEpoch=sceneJournal.scope()
func completeSceneFixture(_ value:V8RuntimeJournal.SceneEvidence)->(accepted:Bool,first:Bool,qualified:Bool,newEpoch:Bool){
    let receipt=sceneJournal.beginGPUFrame(epoch:sceneJournal.scope())!
    return sceneJournal.completeScene(receipt,evidence:value,issue:nil)
}
precondition(!completeSceneFixture(scene(sceneEpoch)).qualified)
precondition(!completeSceneFixture(scene(sceneEpoch,terrain:10,encodedTerrain:0)).qualified)
precondition(!completeSceneFixture(scene(sceneEpoch,terrain:10,ready:false)).qualified)
precondition(!completeSceneFixture(scene(sceneEpoch,terrain:10,build:"")).qualified)
precondition(!completeSceneFixture(scene(sceneEpoch,terrain:10,session:"other")).qualified)
let initialScene=completeSceneFixture(scene(sceneEpoch,terrain:10))
precondition(initialScene.first && initialScene.newEpoch && initialScene.qualified)
precondition(sceneJournal.diagnosticSnapshot().lastSceneEvidence?.classification=="sparse-land")
precondition(completeSceneFixture(scene(sceneEpoch,terrain:10,flying:true)).qualified)
precondition(sceneJournal.diagnosticSnapshot().lastSceneEvidence?.classification=="airborne-land")
precondition(completeSceneFixture(scene(sceneEpoch,mass:200,ground:200)).qualified)
precondition(sceneJournal.diagnosticSnapshot().lastSceneEvidence?.classification=="urban")
let sceneOld=sceneJournal.beginGPUFrame(epoch:sceneEpoch)!
sceneJournal.setSurfacePaused(true);sceneJournal.setSurfacePaused(false)
precondition(!sceneJournal.completeScene(sceneOld,evidence:scene(sceneEpoch,terrain:10),issue:nil).accepted)
precondition(!sceneJournal.completeScene(sceneOld,evidence:scene(sceneEpoch,terrain:10),issue:nil).accepted)
precondition(!sceneJournal.hasCurrentRenderProof())
let currentScene=sceneJournal.scope()
let resumedScene=completeSceneFixture(scene(currentScene,terrain:10))
precondition(resumedScene.qualified && resumedScene.newEpoch && !resumedScene.first)
precondition(!completeSceneFixture(scene(currentScene,terrain:10)).newEpoch)
precondition(sceneJournal.hasCurrentRenderProof())
print("V12 scene evidence: dense/sparse/airborne land, missing geometry and stale/duplicate receipts PASS")

// Device callbacks are simulated here only to exercise identity and ordering.
// No synthetic timestamp is accepted as physical presentation evidence.
for presentationFirst in [true,false] {
    let owner=V8RuntimeJournal()
    owner.transition(.streaming)
    let epoch=owner.scope()
    let bad=owner.beginGPUFrame(epoch:epoch)!
    precondition(owner.registerStartupPresentation(bad))
    precondition(!owner.observeStartupPresentation(bad,time:ProcessInfo.processInfo.systemUptime))
    precondition(!owner.completeScene(bad,evidence:scene(epoch,session:owner.session),issue:nil).qualified)
    precondition(owner.diagnosticSnapshot().startupPresentation==nil)
    let receipt=owner.beginGPUFrame(epoch:epoch)!
    precondition(owner.registerStartupPresentation(receipt))
    precondition(!owner.registerStartupPresentation(receipt))
    precondition(!owner.observeStartupPresentation(receipt,time:Double.nan))
    if presentationFirst{
        precondition(!owner.observeStartupPresentation(receipt,time:ProcessInfo.processInfo.systemUptime))
        precondition(owner.diagnosticSnapshot().startupPresentation==nil)
    }
    precondition(owner.completeScene(receipt,evidence:scene(epoch,mass:200,ground:200,session:owner.session),issue:nil).qualified)
    if !presentationFirst{
        precondition(owner.diagnosticSnapshot().startupPresentation==nil)
        precondition(owner.observeStartupPresentation(receipt,time:ProcessInfo.processInfo.systemUptime))
    }
    let proof=owner.diagnosticSnapshot().startupPresentation!
    let gpu=owner.diagnosticSnapshot().startupGPUCompletion!
    precondition(gpu.epoch==epoch && gpu.receipt==receipt.id && gpu.scene=="urban")
    precondition(proof.receipt==receipt.id && proof.epoch==epoch && proof.elapsedMS>=0 && proof.scene=="urban")
    precondition(!owner.observeStartupPresentation(receipt,time:ProcessInfo.processInfo.systemUptime))
    let snapshot=try JSONDecoder().decode(V8RuntimeJournal.Diagnostics.self,from:JSONEncoder().encode(owner.diagnosticSnapshot()))
    precondition(snapshot.startupPresentation==proof && snapshot.startupGPUCompletion==gpu)
}
do{
    let owner=V8RuntimeJournal()
    owner.transition(.streaming)
    let epoch=owner.scope()
    let receipt=owner.beginGPUFrame(epoch:epoch)!
    precondition(owner.registerStartupPresentation(receipt))
    precondition(owner.completeScene(receipt,evidence:scene(epoch,terrain:10,session:owner.session),issue:nil).qualified)
    owner.setSurfacePaused(true);owner.setSurfacePaused(false)
    precondition(!owner.observeStartupPresentation(receipt,time:ProcessInfo.processInfo.systemUptime))
    precondition(owner.diagnosticSnapshot().startupPresentation==nil)
    let next=owner.beginGPUFrame(epoch:owner.scope())!
    precondition(owner.registerStartupPresentation(next))
    precondition(owner.finishGPUFrame(next))
    precondition(!owner.observeStartupPresentation(next,time:ProcessInfo.processInfo.systemUptime))
}
print("V15_STARTUP_PRESENTATION_PAIR PASS bothOrders=true invalidAndStaleRejected=true exactReceipt=true")

do {
    let owner=V8RuntimeJournal()
    owner.transition(.streaming)
    let receipt=owner.beginGPUFrame(epoch:owner.scope())!
    precondition(owner.finishGPUFrame(receipt,completedSuccessfully:true))
    let sample=V8RuntimeJournal.RenderPassSample(shadowCPUms:0.75,sceneCPUms:4,
        compositeCPUms:0.5,gpuCommandMS:-1,shadowConsidered:Int.max,shadowCulled:Int.max,
        shadowDraws:0,shadowTriangles:0,shadowMass:Int.max,meshDraws:Int.max,
        meshPipelineChanges:Int.max,meshFrustumCulled:Int.max,meshFrustumTriangles:Int.max,
        meshCullEnabled:true,visualFault:false,massingContinuity:false,actorRejected:nil)
    owner.recordRenderPass(sample,receipt:receipt)
    let rows=owner.diagnosticSnapshot().normal.suffix(3)
    precondition(rows.map(\.kind)==["v15RenderPass","v15RenderCulling","v15RenderMesh"])
    precondition(rows.allSatisfy{$0.epoch==receipt.epoch && $0.detail.hasPrefix("receipt="+String(receipt.id)+" ")})
    precondition(rows.first!.detail.contains("gpuCommandMS=unavailable"))
    precondition(rows.last!.detail.hasSuffix("meshFrustumTriangles="+String(Int.max)))
    owner.setSurfacePaused(true)
    owner.recordRenderPass(sample,receipt:receipt)
    precondition(owner.diagnosticSnapshot().normal.suffix(3).elementsEqual(rows,by:{$0.sequence==$1.sequence}))
    print("V15_RENDER_PASS_RECEIPTS PASS bounded detail, same-frame correlation and stale rejection")
}

let recoveryPolicy=V12RecoveryBudget()
let ample:UInt64=768*1024*1024
recoveryPolicy.sample(now:0,active:true,healthy:false)
precondition(!recoveryPolicy.claim(active:true,eligible:false,checkpoint:true,headroom:ample))
precondition(!recoveryPolicy.claim(active:true,eligible:true,checkpoint:false,headroom:ample))
precondition(!recoveryPolicy.claim(active:true,eligible:true,checkpoint:true,headroom:ample-1))
precondition(recoveryPolicy.claim(active:true,eligible:true,checkpoint:true,headroom:ample))
precondition(!recoveryPolicy.claim(active:true,eligible:true,checkpoint:true,headroom:ample))
for n in 1...60{recoveryPolicy.sample(now:Double(n),active:true,healthy:true)}
precondition(recoveryPolicy.claim(active:true,eligible:true,checkpoint:true,headroom:ample))
for n in 61...120{recoveryPolicy.sample(now:Double(n),active:true,healthy:true)}
precondition(!recoveryPolicy.claim(active:true,eligible:true,checkpoint:true,headroom:ample))
recoveryPolicy.sample(now:10000,active:false,healthy:false)
recoveryPolicy.sample(now:20000,active:true,healthy:true)
precondition(recoveryPolicy.count==2)
for n in 1...600{recoveryPolicy.sample(now:20000+Double(n),active:true,healthy:true)}
precondition(recoveryPolicy.count==0)
precondition(recoveryPolicy.claim(active:true,eligible:true,checkpoint:true,headroom:ample))
precondition(rapid.eligibleForRecovery())
precondition(!retiring.eligibleForRecovery())
print("V12 bounded recovery: typed fault, one per episode, two per active window, checkpoint/headroom and inactive time PASS")

var nearCoverage=V12MassingCoverage()
for id:UInt32 in [10,11,10,12,11]{_ = nearCoverage.include(id)}
precondition(nearCoverage.count==3)
var wholeCoverage=V12MassingCoverage(ids:nearCoverage.ids)
var emittedSkyline=0
for id:UInt32 in [11,12,13,13,14,10]{if wholeCoverage.include(id){emittedSkyline+=1}}
precondition(emittedSkyline==2 && wholeCoverage.count==5)
precondition(wholeCoverage.count==nearCoverage.count+emittedSkyline)
print("V12 scene proof massing: near cross-cell duplicates and near/skyline overlap use unique source identities PASS")

precondition(!V12RuntimeSelection.candidate(arguments:[],preference:false,optInAvailable:true))
precondition(V12RuntimeSelection.candidate(arguments:[],preference:true,optInAvailable:true))
precondition(!V12RuntimeSelection.candidate(arguments:[],preference:true,optInAvailable:false))
precondition(V12RuntimeSelection.candidate(arguments:["--nyc-v12-simulation-candidate"],preference:false,optInAvailable:false))
for flag in ["--nyc-v12-legacy-runtime","--nyc-v8-gpu-test","--nyc-v9-facade-comparison","--nyc-v11-liberty-capture"] {
    precondition(!V12RuntimeSelection.candidate(arguments:[flag,"--nyc-v12-simulation-candidate"],preference:true,optInAvailable:true))
}
print("V12 RC runtime selection: legacy default, explicit opt-in, diagnostic precedence PASS")

let deviceTrace=V12DeviceTrace()
deviceTrace.start(now:0)
func traceSample(_ now:Double,_ epoch:UInt64,_ active:Bool,_ frames:UInt64){
    deviceTrace.sample(now:now,active:active,epoch:epoch,phase:"running",mode:"walk",completed:frames,submitted:frames,backpressure:0,headroom:500,footprint:400,metalAllocated:100,cacheBytes:50,thermal:0,sceneDomain:now==1 ? "indoor":"outdoor")
}
traceSample(0,1,true,0)
deviceTrace.simulation(epoch:1,tick:1,mode:"walk",x:0,z:0)
deviceTrace.simulation(epoch:1,tick:2,mode:"walk",x:3,z:4)
deviceTrace.simulation(epoch:1,tick:2,mode:"walk",x:3,z:4)
for _ in 0..<30{deviceTrace.frame(cpuMS:4.1,gpuMS:7.1,pressure:0)}
deviceTrace.frame(cpuMS:9,gpuMS:-1,pressure:1)
traceSample(1,1,true,31)
let trace=deviceTrace.report()
precondition(trace.samples.count==2 && trace.samples[1].completedFPS==31)
precondition(trace.samples[1].cpuP50==4.5 && trace.samples[1].cpuP99==9)
precondition(trace.samples[1].gpuCount==30 && trace.samples[1].gpuP95==7.5)
precondition(trace.samples[1].travelMeters["walk"]==5)
precondition(trace.samples.map{$0.sceneDomain}==["outdoor","indoor"])
let encodedTrace=try JSONEncoder().encode(trace)
let decodedTrace=try JSONDecoder().decode(V12DeviceTrace.Report.self,from:encodedTrace)
precondition(decodedTrace.samples[1].sceneDomain=="indoor")
deviceTrace.simulation(epoch:2,tick:3,mode:"walk",x:200,z:200)
traceSample(100,2,false,31)
traceSample(101,2,true,31)
precondition(deviceTrace.report().samples.suffix(2).allSatisfy{$0.completedFPS==nil && !$0.continuous})
precondition(deviceTrace.report().samples.last?.travelMeters["walk"]==5)
deviceTrace.stop();traceSample(102,2,true,31)
precondition(deviceTrace.report().samples.count==4)
print("V12 device QA: completed frame intervals, P50/P95/P99 bins, invalid GPU time, movement, lifecycle gaps, bounded stop PASS")


var pavilion=V13InteriorState()
precondition(pavilion.valid && pavilion.interaction == .exit)
for room in V13InteriorRoom.allCases{
    let mesh=V13InteriorState.mesh(room)
    // V13 09D3: detailed per-room geometry remains in the existing bounded
    // single-room budget. Material and fixture diversity must survive packing.
    precondition(mesh.count%3==0 && mesh.count/3>700 && mesh.count/3<=4096)
    let colors=Set(mesh.map{UInt32($0.w)})
    precondition([UInt32(0x747c80),0x5b6265,0x9b968b,0xfefdf1,0x53646b].allSatisfy{colors.contains($0)})
    precondition(mesh.allSatisfy{abs($0.x)<=5.2 && abs($0.z)<=6.2 && $0.y>=room.floor-0.3 && $0.y<=room.floor+3.6})
    precondition(mesh.allSatisfy{$0.x.isFinite && $0.y.isFinite && $0.z.isFinite && $0.w.isFinite})
    precondition(pavilion.room==room)
    pavilion.x=0;pavilion.z=0
    precondition(pavilion.interact() == .amenity)
    if let next=V13InteriorRoom(rawValue:room.rawValue+1){
        for _ in 0..<25{pavilion.move(x:0,z:-1,dt:0.1)}
        precondition(pavilion.interact() == .door(next) && pavilion.valid)
    }
}
precondition(pavilion.visited==31 && pavilion.used==31 && pavilion.room.floor == -5)
for room in V13InteriorRoom.allCases.reversed().dropLast(){
    pavilion.x=0;pavilion.z=4.8
    precondition(pavilion.interact() == .door(V13InteriorRoom(rawValue:room.rawValue-1)!))
}
precondition(pavilion.room == .lobby && pavilion.interaction == .door(.gallery))
pavilion.z=4.8
precondition(pavilion.interact() == .exit)
pavilion.x=0;pavilion.z = -1
for _ in 0..<100{pavilion.move(x:-1,z:0,dt:0.1)}
precondition(pavilion.valid && pavilion.x > -1.5)
var indoorEvidence=scene(currentScene)
indoorEvidence.interiorRoom=0;indoorEvidence.interiorTriangles=120;indoorEvidence.expectedInteriorTriangles=120
precondition(indoorEvidence.classification=="interior")
indoorEvidence.interiorTriangles=119
precondition(indoorEvidence.classification==nil)
indoorEvidence.interiorTriangles=0
precondition(indoorEvidence.classification==nil)
print("V13 pavilion all five rooms, amenities, collision, return and geometry evidence PASS")
for (room,expected) in [(V13InteriorRoom.gallery,178),(.concourse,1720)]{
    let grid=V14InteriorNavigation.grid(room)!
    precondition(grid.count==expected)
    for p in [grid.entry,grid.exit,grid.amenity]{precondition(grid.clear(p.x,p.y))}
    var state=V13InteriorState(room:room,x:grid.entry.x,z:grid.entry.y,visited:UInt32(1)<<UInt32(room.rawValue),sourceLayout:14)
    precondition(state.valid && state.interaction == .door(V13InteriorRoom(rawValue:room.rawValue-1)!))
    state.x=grid.amenity.x;state.z=grid.amenity.y;precondition(state.interact() == .amenity)
    state.x=grid.exit.x;state.z=grid.exit.y;precondition(state.interact() == .door(V13InteriorRoom(rawValue:room.rawValue+1)!) && state.valid)
    precondition(grid.mesh(floorY:room.floor,sourceReady:false).count/3>100)
    precondition(grid.mesh(floorY:room.floor,sourceReady:true).count==(room == .gallery ? 42:18))
}
precondition(!V14InteriorNavigation.hall.clear(0,-1.5))
print("V14 authored interior navigation, original checkpoint compatibility, portal transitions PASS")
for (room,count) in [(V13InteriorRoom.lobby,264),(.cafe,840),(.platform,753)]{
    let grid=V14InteriorNavigation.grid(room,layout:15)!
    precondition(grid.count==count)
    for pos in [grid.entry,grid.exit,grid.amenity]{precondition(grid.clear(pos.x,pos.y))}
    precondition(grid.mesh(floorY:room.floor,sourceReady:false).count/3>100)
    precondition(grid.mesh(floorY:room.floor,sourceReady:true).count==18)
}
var authoredTour=V13InteriorState(x:V14InteriorNavigation.hotel.entry.x,z:V14InteriorNavigation.hotel.entry.y,sourceLayout:15)
precondition(authoredTour.valid && authoredTour.interaction == .exit)
for room in V13InteriorRoom.allCases{
    precondition(authoredTour.valid && authoredTour.room==room)
    let progress=V15PavilionTour(completed:authoredTour.used,room:room)
    precondition(progress.completedCount==room.rawValue && progress.nextStep == .activity(room))
    let grid=authoredTour.navigation!
    authoredTour.x=grid.amenity.x;authoredTour.z=grid.amenity.y
    precondition(authoredTour.interact() == .amenity)
    authoredTour.x=grid.exit.x;authoredTour.z=grid.exit.y
    let updated=V15PavilionTour(completed:authoredTour.used,room:room)
    precondition(updated.completedCount==room.rawValue+1)
    if let next=V13InteriorRoom(rawValue:room.rawValue+1){
        precondition(updated.nextStep == .door(next))
        precondition(authoredTour.interact() == .door(next))
    }else{
        precondition(updated.nextStep == .complete)
        precondition(authoredTour.interact() == .none)
    }
}
precondition(authoredTour.visited==31 && authoredTour.used==31)
for room in V13InteriorRoom.allCases.reversed().dropLast(){
    let grid=authoredTour.navigation!
    authoredTour.x=grid.entry.x;authoredTour.z=grid.entry.y
    precondition(authoredTour.interact() == .door(V13InteriorRoom(rawValue:room.rawValue-1)!))
}
precondition(authoredTour.valid && authoredTour.room == .lobby)
let returnForLobby=V15PavilionTour(completed:0b11110,room:.platform)
precondition(returnForLobby.completedCount==4 && returnForLobby.nextStep == .door(.concourse))
let passedThroughGallery=V15PavilionTour(completed:0b11101,room:.lobby)
precondition(passedThroughGallery.completedCount==4 && passedThroughGallery.nextStep == .door(.gallery))
precondition(V15PavilionTour(completed:0b11101,room:.gallery).nextStep == .activity(.gallery))
print("V15 pavilion tour: authored room activities, forward and return guidance, completion and portal safety PASS")

let rooms=V13InteriorRoom.allCases
let allActivities=UInt32((1<<rooms.count)-1)
let pavilionLayouts:[Int?]=[nil,14,15]
for layout in pavilionLayouts{
    for room in rooms{
        let grid=V14InteriorNavigation.grid(room,layout:layout)
        let position=grid?.amenity ?? .zero
        let state=V13InteriorState(room:room,x:position.x,z:position.y,visited:1<<UInt32(room.rawValue),sourceLayout:layout)
        precondition(state.valid && state.interaction == .amenity)
        let pending=V15PavilionTour(completed:0,room:room)
        precondition(pending.mapTarget(in:state)==position)
        let complete=V15PavilionTour(completed:allActivities,room:room)
        precondition(complete.mapTarget(in:state)==nil)
        if room != .platform{
            let remaining=allActivities & ~(1<<UInt32(room.rawValue+1))
            let forward=V15PavilionTour(completed:remaining,room:room)
            precondition(forward.mapTarget(in:state)==(grid?.exit ?? SIMD2(0,-4.8)))
        }
        if room != .lobby{
            let remaining=allActivities & ~1
            let back=V15PavilionTour(completed:remaining,room:room)
            precondition(back.mapTarget(in:state)==(grid?.entry ?? SIMD2(0,4.8)))
        }
        let plan=state.floorPlan()
        func showsWalkable(x:Double,z:Double)->Bool{
            let point=CGPoint(x:x,y:z)
            return plan.walkable.contains{$0.contains(point)} && !plan.obstacles.contains{$0.contains(point)}
        }
        if let grid{
            for row in grid.rows.indices{
                for col in 0..<grid.width{
                    let x=grid.minX+(Double(col)+0.5)*0.25,z=grid.minZ+(Double(row)+0.5)*0.25
                    precondition(showsWalkable(x:x,z:z)==state.clear(x,z))
                }
            }
        }else{
            precondition(showsWalkable(x:0,z:0))
            precondition(!showsWalkable(x:5,z:0))
            for obstacle in room.furniture{
                precondition(!showsWalkable(x:obstacle.x,z:obstacle.z))
            }
        }
    }
}
print("V15 pavilion map: layout clearance, amenity and door markers, cleared completion marker PASS")


var domainGate=V13DomainReceiptGate()
precondition(!domainGate.accept(epoch:1,frame:0))
precondition(domainGate.accept(epoch:1,frame:10))
precondition(!domainGate.accept(epoch:1,frame:10))
precondition(!domainGate.accept(epoch:1,frame:9))
precondition(domainGate.accept(epoch:1,frame:11))
precondition(domainGate.accept(epoch:2,frame:12))
precondition(!domainGate.accept(epoch:1,frame:13))
print("V13 05J ordered domain receipts PASS")

let perfTrace=V12DeviceTrace()
perfTrace.start(now:10)
let perfResource=V12ResourceAuthority.Sample(nearCPU:100,coarseCPU:50,nearGPU:80,coarseGPU:40,hdr:20,shadow:10,metalAllocated:200,headroom:1000,nearBudget:200,pendingIO:2,epoch:7,timestamp:10)
func perfSample(_ now:Double,_ epoch:UInt64,_ level:Double?,_ resource:V12ResourceAuthority.Sample?,_ age:Double?){
    let p=V12DeviceTrace.Perf10(targetFPS:60,lowPowerMode:true,batteryLevel:level,batteryState:1,resourceAgeSeconds:age,resource:resource,leasedBytes:20,ioBytes:40,unfinishedIO:2,allocationDenied:1,ioDenied:2)
    perfTrace.sample(now:now,active:true,epoch:epoch,phase:"running",mode:"walk",completed:0,submitted:0,backpressure:0,headroom:nil,footprint:nil,metalAllocated:nil,cacheBytes:nil,thermal:0,perf10:p)
}
perfSample(10,7,0.75,perfResource,0)
perfSample(11,7,nil,nil,nil)
perfSample(12,7,1.5,nil,nil)
perfSample(13,8,0.75,perfResource,2)
let perfReport=perfTrace.report()
precondition(perfReport.samples[0].perf10?.resource?.nearCPU==100 && perfReport.samples[0].perf10?.targetFPS==60)
precondition(perfReport.samples[1].perf10?.batteryLevel==nil && perfReport.samples[1].perf10?.lowPowerMode==true)
precondition(perfReport.samples[2].perf10==nil && perfReport.samples[3].perf10==nil)
let perfEncoded=try JSONEncoder().encode(perfReport)
let perfDecoded=try JSONDecoder().decode(V12DeviceTrace.Report.self,from:perfEncoded)
precondition(perfDecoded.samples[0].perf10?.ioBytes==40)
var oldReport=try JSONSerialization.jsonObject(with:perfEncoded) as! [String:Any]
var oldIntervals=oldReport["samples"] as! [[String:Any]]
for i in oldIntervals.indices{oldIntervals[i].removeValue(forKey:"perf10")}
oldReport["samples"]=oldIntervals
let oldDecoded=try JSONDecoder().decode(V12DeviceTrace.Report.self,from:JSONSerialization.data(withJSONObject:oldReport))
precondition(oldDecoded.samples.allSatisfy{$0.perf10==nil})
print("V13 PERF10 additive telemetry: valid resource, unknown battery, invalid range, stale epoch and legacy export decode PASS")

let presentTrace=V12DeviceTrace()
presentTrace.start(now:1)
func submitPresent(_ id:UInt64,_ time:Double,_ fps:Int=60,_ epoch:UInt64=1){
    let token=presentTrace.registerPresentation()!
    presentTrace.presented(token:token,epoch:epoch,frame:id,time:time,targetFPS:fps)
}
submitPresent(1,1)
submitPresent(2,1+1.0/60)
submitPresent(3,1.15)
submitPresent(2,1.16) // stale frame
submitPresent(4,1.17,30) // cadence change must not generate gap
let oldToken=presentTrace.registerPresentation()!
presentTrace.presentationLifecycle(active:false)
precondition(presentTrace.registerPresentation()==nil)
presentTrace.presentationLifecycle(active:true)
presentTrace.presented(token:oldToken,epoch:1,frame:5,time:10,targetFPS:30)
submitPresent(6,10,30)
submitPresent(7,10.0334,30)
submitPresent(8,11,30,2) // epoch change
let shown=presentTrace.report().presentation!
precondition(shown.byTargetFPS?["60"]?.count == 2 && shown.byTargetFPS?["30"]?.count == 1)
precondition(shown.byTargetFPS?.values.reduce(0,{$0+$1.count}) == shown.intervals.count)
precondition(shown.registered==9 && shown.observed==7 && shown.rejected==1)
precondition(shown.intervals.count==3 && shown.longFrames==1 && shown.estimatedMissedSlots==7)
precondition(shown.maxIntervalMS!>130 && shown.maxIntervalMS!<135)
presentTrace.stop()
precondition(presentTrace.registerPresentation()==nil)
print("V13 PERF10 actual presentation telemetry: cadence, long intervals, stale frame, suspend token and epoch boundaries PASS")

let windowTrace=V12DeviceTrace()
windowTrace.start(now:1)
func windowPresent(_ id:UInt64,_ time:Double){
    let token=windowTrace.registerPresentation()!
    windowTrace.presented(token:token,epoch:1,frame:id,time:time,targetFPS:60)
}
func windowSample(_ now:Double){
    windowTrace.sample(now:now,active:true,epoch:1,phase:"running",mode:"walk",completed:0,submitted:0,backpressure:0,headroom:nil,footprint:nil,metalAllocated:nil,cacheBytes:nil,thermal:0)
}
windowPresent(1,1);windowPresent(2,1.02);windowSample(1.1)
windowPresent(3,1.2);windowSample(1.3)
windowSample(1.4)
let windows=windowTrace.report().samples.compactMap{$0.presentation}
precondition(windows.count==3 && windows[0].intervalCount==1 && windows[1].longFrames==1 && windows[2].intervalCount==0)
precondition(windows.reduce(0){$0+$1.intervalCount}==windowTrace.report().presentation!.intervals.count)
print("V13 PERF10 presentation windows: bounded interval aggregation, reset and conservation PASS")

let pressureLedger=V12ResourceAuthority()
let mib=1024*1024
let firstPressureIO=pressureLedger.reserveIO(bytes:24*mib,now:1,headroom:UInt64(100*mib))!
precondition(pressureLedger.reserveIO(bytes:16*mib,now:2,headroom:UInt64(100*mib))==nil)
precondition(!pressureLedger.authorizeAllocation(bytes:16*mib,headroom:UInt64(100*mib)))
precondition(pressureLedger.authorizeAllocation(bytes:12*mib,headroom:UInt64(100*mib)))
pressureLedger.finishIO(firstPressureIO)
precondition(pressureLedger.authorizeAllocation(bytes:16*mib,headroom:UInt64(100*mib)))
// Finished reply retains its budget until consumption; it is no longer a
// future allocation in headroom preflight.
let secondPressureIO=pressureLedger.reserveIO(bytes:40*mib,now:3,headroom:UInt64(104*mib))!
precondition(pressureLedger.reserveIO(bytes:1,now:4,headroom:0)==nil)
precondition(pressureLedger.snapshot().ioBytes==64*mib)
pressureLedger.releaseIO(firstPressureIO);pressureLedger.releaseIO(secondPressureIO)
precondition(pressureLedger.snapshot().ioBytes==0 && pressureLedger.snapshot().unfinishedIO==0)
precondition(pressureLedger.snapshot().ioDenied==2 && pressureLedger.snapshot().allocationDenied==1)
pressureLedger.closeAdmission()
precondition(pressureLedger.reserveIO(bytes:1,headroom:0)==nil)
print("V13 PERF10 shared IO/headroom preflight: outstanding reservations, completion, cap and close PASS")

let gpuLedger=V12ResourceAuthority()
let gpuFinish=gpuLedger.reserveAllocation(bytes:24*mib,headroom:UInt64(100*mib))!
precondition(gpuLedger.reserveAllocation(bytes:16*mib,headroom:UInt64(100*mib))==nil)
precondition(gpuLedger.reserveIO(bytes:16*mib,headroom:UInt64(100*mib))==nil)
let ioFinishTicket=gpuLedger.reserveIO(bytes:12*mib,headroom:UInt64(100*mib))!
precondition(gpuLedger.snapshot().allocationReservedBytes==24*mib)
gpuFinish();gpuFinish() // idempotent release of the same ticket
precondition(gpuLedger.snapshot().allocationTickets==0)
let gpuLarge=gpuLedger.reserveAllocation(bytes:256*mib,headroom:0)!
precondition(gpuLedger.reserveAllocation(bytes:1,headroom:0)==nil)
precondition(gpuLedger.snapshot().peakAllocationReservedBytes==256*mib)
gpuLedger.closeAdmission()
precondition(gpuLedger.reserveAllocation(bytes:1,headroom:0)==nil)
gpuLarge();gpuLedger.releaseIO(ioFinishTicket)
precondition(gpuLedger.snapshot().allocationReservedBytes==0 && gpuLedger.snapshot().ioBytes==0)
print("V13 PERF10 GPU creation reservations: IO cross-admission, aggregate cap, idempotent finish, drain PASS")

let bootstrapCap=V13BootstrapBudget.cap
let bootstrapSmall=try V13BootstrapBudget.estimate([(bytes:10,multiplier:2),(bytes:30,multiplier:4)])
let bootstrapExact=try V13BootstrapBudget.estimate([(bytes:bootstrapCap/4,multiplier:4)])
precondition(bootstrapSmall==140 && bootstrapExact==bootstrapCap)
for invalid in [[(bytes:0,multiplier:2)],[(bytes:1,multiplier:5)],[(bytes:bootstrapCap,multiplier:2)],[(bytes:bootstrapCap,multiplier:1),(bytes:1,multiplier:1)]]{
    do{_=try V13BootstrapBudget.estimate(invalid);preconditionFailure("invalid bootstrap budget accepted")}catch{}
}
print("V13 PERF10 bootstrap declared file reservation: exact boundary, multiplier and overflow rejection PASS")

let residentLedger=V12ResourceAuthority()
let sharedGPU=NSObject(),retiredGPUObject=NSObject(),newGPU=NSObject()
let sharedRef=V12ResourceAuthority.TrackedGPUResource(object:sharedGPU,bytes:100)
let oldRef=V12ResourceAuthority.TrackedGPUResource(object:retiredGPUObject,bytes:200)
let newRef=V12ResourceAuthority.TrackedGPUResource(object:newGPU,bytes:300)
residentLedger.updateTrackedGPUResident([sharedRef,oldRef,sharedRef])
precondition(residentLedger.snapshot().trackedGPUResidentBytes==300)
precondition(residentLedger.admit(id:1,epoch:1,bytes:10,tracked:[sharedRef,oldRef]))
residentLedger.updateTrackedGPUResident([sharedRef,newRef])
precondition(residentLedger.admit(id:2,epoch:1,bytes:10,tracked:[sharedRef,newRef]))
precondition(residentLedger.snapshot().trackedGPUInFlightBytes==600)
precondition(residentLedger.snapshot().trackedGPURetiredBytes==200)
precondition(!residentLedger.release(id:1,epoch:2))
precondition(residentLedger.snapshot().trackedGPURetiredBytes==200)
precondition(residentLedger.release(id:1,epoch:1))
precondition(residentLedger.snapshot().trackedGPURetiredBytes==0)
residentLedger.updateTrackedGPUResident([])
precondition(residentLedger.snapshot().trackedGPURetiredBytes==400)
precondition(residentLedger.release(id:2,epoch:1))
precondition(residentLedger.snapshot().trackedGPUInFlightBytes==0 && residentLedger.snapshot().peakTrackedGPURetiredBytes==400)
print("V13 PERF10 tracked GPU residency: identity dedup, retired fence scope, stale release and peak PASS")

let memoryEvidence=V12DeviceTrace.MemoryLedger(snapshot:residentLedger.snapshot())!
precondition(memoryEvidence.valid && memoryEvidence.trackedGPURetiredBytes==0 && memoryEvidence.peakTrackedGPURetiredBytes==400)
let memoryEncoded=try JSONEncoder().encode(memoryEvidence)
let memoryDecoded=try JSONDecoder().decode(V12DeviceTrace.MemoryLedger.self,from:memoryEncoded)
precondition(memoryDecoded.valid && memoryDecoded.peakTrackedGPURetiredBytes==400)
print("V13 PERF10 memory ledger sample: reservation and retired resource Codable evidence PASS")

// Completion releases its reservation at consumption, not while a ready reply is unclaimed.
let bootstrapLedger=V12ResourceAuthority()
let bootstrapLoader=V13BootstrapLoader<Int>(candidate:true,estimate:{.success(4096)},admit:{bytes in
    bootstrapLedger.reserveAllocation(bytes:bytes,headroom:0)
},load:{
    precondition(bootstrapLedger.snapshot().allocationReservedBytes==4096)
    return .success(42)
})
var bootstrapReply:Result<Int,Error>?
let bootstrapDeadline=ProcessInfo.processInfo.systemUptime+5
while bootstrapReply==nil && ProcessInfo.processInfo.systemUptime<bootstrapDeadline{
    bootstrapReply=bootstrapLoader.poll()
    if bootstrapReply==nil{Thread.sleep(forTimeInterval:0.005)}
}
precondition(bootstrapReply != nil,"bootstrap worker did not complete")
let bootstrapValue=try bootstrapReply!.get()
precondition(bootstrapValue==42 && bootstrapLedger.snapshot().allocationTickets==0)
precondition(bootstrapLoader.poll()==nil,"terminal reply must be consumed exactly once")
print("V14 bootstrap consumption releases reservation PASS")
let heldLedger=V12ResourceAuthority()
func heldLoader()->V13BootstrapLoader<Int>{
    V13BootstrapLoader(candidate:true,estimate:{.success(4096)},admit:{heldLedger.reserveAllocation(bytes:$0,headroom:0)},load:{.success(7)})
}
func drainBootstrapLane(){
    let marker=V13BootstrapLoader<Int>(candidate:false,estimate:{.success(1)},admit:nil,load:{.success(99)})
    var value:Result<Int,Error>?
    let deadline=ProcessInfo.processInfo.systemUptime+5
    while value==nil && ProcessInfo.processInfo.systemUptime<deadline{
        value=marker.poll()
        if value==nil{Thread.sleep(forTimeInterval:0.005)}
    }
    precondition((try? value?.get())==99)
}
let held=heldLoader()
precondition(held.poll()==nil)
drainBootstrapLane()
precondition(heldLedger.snapshot().allocationReservedBytes==4096)
held.cancel();held.cancel()
precondition(heldLedger.snapshot().allocationTickets==0 && held.poll()==nil)
var abandoned:V13BootstrapLoader<Int>?=heldLoader()
precondition(abandoned?.poll()==nil)
drainBootstrapLane()
precondition(heldLedger.snapshot().allocationReservedBytes==4096)
abandoned=nil
precondition(heldLedger.snapshot().allocationTickets==0)
print("V14 ready-but-unclaimed bootstrap reservation, cancellation and destruction PASS")

// Release blocker: completed bootstrap IO must not trip the 45s watchdog
// while the renderer has not yet consumed its decoded payload.
let trackedLedger=V12ResourceAuthority()
let trackedLoader=V13BootstrapLoader<Int>(candidate:true,estimate:{.success(4096)},admit:nil,trackedAdmit:{bytes in
    guard let io=trackedLedger.reserveIO(bytes:0,now:1) else{return nil}
    guard let release=trackedLedger.reserveAllocation(bytes:bytes,headroom:0) else{trackedLedger.releaseIO(io);return nil}
    return .init(completed:{trackedLedger.finishIO(io)},release:{release();trackedLedger.releaseIO(io)})
},load:{
    precondition(trackedLedger.oldestUnfinishedIO()==1)
    return .success(17)
})
precondition(trackedLoader.poll()==nil)
drainBootstrapLane()
precondition(trackedLedger.oldestUnfinishedIO()==nil,"ready reply is not stalled I/O")
precondition(trackedLedger.snapshot().allocationReservedBytes==4096,"unclaimed bytes remain charged")
let trackedReply=trackedLoader.poll()
precondition((try? trackedReply?.get())==17)
precondition(trackedLedger.snapshot().allocationReservedBytes==0 && trackedLedger.oldestUnfinishedIO()==nil)
print("V14 tracked bootstrap: I/O completion separated from decoded memory retirement PASS")

// Exact-scale startup liveness: furniture + trees can leave no headroom
// for an ordinary HDR request. A ready-only service must drain both tickets
// without requiring a GPU frame, allowing a denied person loader to retry.
let startupLedger=V12ResourceAuthority()
let startupMiB=1024*1024
func startupAsset(_ size:Int,_ value:Int)->V13BootstrapLoader<Int>{
    V13BootstrapLoader(candidate:true,estimate:{.success(size)},admit:{startupLedger.reserveAllocation(bytes:$0,headroom:0)},load:{.success(value)})
}
let bootFurniture=startupAsset(124*startupMiB,1),bootTrees=startupAsset(129*startupMiB,2)
let bootPerson=startupAsset(20*startupMiB,3)
precondition(bootFurniture.poll(allowStart:false)==nil)
drainBootstrapLane()
precondition(startupLedger.snapshot().allocationTickets==0,"ready-only service never launches a loader")
_ = bootFurniture.poll();_ = bootTrees.poll();drainBootstrapLane()
precondition(startupLedger.snapshot().allocationReservedBytes==253*startupMiB)
precondition(startupLedger.reserveAllocation(bytes:16*startupMiB,headroom:0)==nil,"reproduce old first-frame allocation cycle")
_ = bootPerson.poll();drainBootstrapLane()
precondition(startupLedger.snapshot().allocationTickets==2)
precondition((try? bootFurniture.poll(allowStart:false)?.get())==1)
precondition((try? bootTrees.poll(allowStart:false)?.get())==2)
let firstFramePermit=startupLedger.reserveAllocation(bytes:16*startupMiB,headroom:0)
precondition(firstFramePermit != nil,"pre-encoding service must unblock first-frame allocation")
firstFramePermit?()
var bootPersonReply:Result<Int,Error>?
let bootDeadline=ProcessInfo.processInfo.systemUptime+5
while bootPersonReply==nil && ProcessInfo.processInfo.systemUptime<bootDeadline{
    bootPersonReply=bootPerson.poll()
    if bootPersonReply==nil{Thread.sleep(forTimeInterval:0.005)}
}
precondition((try? bootPersonReply?.get())==3 && startupLedger.snapshot().allocationTickets==0)
print("V14 first-frame liveness: 253 MiB buffered bootstrap releases before GPU admission PASS")

let readyVehicleLedger=V12ResourceAuthority()
// A normal LOD exchange may retain exactly the last admitted family.
precondition(V14DynamicVehicleContinuity.retain(displayed:"sedan:1",requested:"sedan:2",modeChanged:false,pressure:0,firstPerson:false),"retain during outbound LOD load")
precondition(V14DynamicVehicleContinuity.retain(displayed:"sedan:2",requested:"sedan:1",modeChanged:false,pressure:0,firstPerson:false),"retain during inbound LOD load")
precondition(!V14DynamicVehicleContinuity.retain(displayed:"sedan:1",requested:"bicycle:2",modeChanged:true,pressure:0,firstPerson:false),"never cross family")
precondition(!V14DynamicVehicleContinuity.retain(displayed:"sedan:1",requested:"sedan:2",modeChanged:true,pressure:0,firstPerson:false),"mode epoch fence")
precondition(!V14DynamicVehicleContinuity.retain(displayed:"sedan:1",requested:"sedan:2",modeChanged:false,pressure:1,firstPerson:false),"trim old renderer")
precondition(!V14DynamicVehicleContinuity.retain(displayed:"sedan:1",requested:"sedan:2",modeChanged:false,pressure:0,firstPerson:true),"no exterior retention in cockpit")
precondition(!V14DynamicVehicleContinuity.retain(displayed:"sedan:1",requested:nil,modeChanged:false,pressure:0,firstPerson:false),"disabled policy removes renderer")
precondition(!V14DynamicVehicleContinuity.retain(displayed:"sedan:9",requested:"sedan:2",modeChanged:false,pressure:0,firstPerson:false),"unqualified LOD cannot be retained")
let readyVehicleSlot=V14DynamicAssetSlot<Int>()
readyVehicleSlot.select("sedan")
precondition(readyVehicleSlot.poll(key:"sedan",now:1,mayStart:true,admit:{readyVehicleLedger.reserveAllocation(bytes:200*startupMiB,headroom:0)},load:{.success(4)})==nil)
drainBootstrapLane()
precondition(readyVehicleLedger.reserveAllocation(bytes:64*startupMiB,headroom:0)==nil)
precondition(readyVehicleSlot.takeReady(key:"bicycle")==nil && readyVehicleLedger.snapshot().allocationTickets==1)
precondition((try? readyVehicleSlot.takeReady(key:"sedan")?.get())==4)
precondition(readyVehicleSlot.takeReady(key:"sedan")==nil && readyVehicleLedger.snapshot().allocationTickets==0)
let afterVehicleDrain=readyVehicleLedger.reserveAllocation(bytes:64*startupMiB,headroom:0)
precondition(afterVehicleDrain != nil);afterVehicleDrain?()
print("V14 dynamic vehicle ready-only drain releases current ticket before frame admission PASS")



// Legacy and candidate bootstrap jobs must share one bounded heavy-load lane.
let bootstrapConcurrencyLock=NSLock()
var bootstrapActive=0,bootstrapPeak=0
func bootstrapJob(_ candidate:Bool)->V13BootstrapLoader<Int>{
    V13BootstrapLoader(candidate:candidate,estimate:{.success(1)},admit:nil,load:{
        bootstrapConcurrencyLock.lock();bootstrapActive+=1;bootstrapPeak=max(bootstrapPeak,bootstrapActive);bootstrapConcurrencyLock.unlock()
        Thread.sleep(forTimeInterval:0.025)
        bootstrapConcurrencyLock.lock();bootstrapActive-=1;bootstrapConcurrencyLock.unlock()
        return .success(1)
    })
}
let serialBootstraps=[bootstrapJob(false),bootstrapJob(true),bootstrapJob(false)]
var serialReplies=Set<Int>()
let serialDeadline=ProcessInfo.processInfo.systemUptime+5
while serialReplies.count<serialBootstraps.count && ProcessInfo.processInfo.systemUptime<serialDeadline{
    for (i,job) in serialBootstraps.enumerated() where !serialReplies.contains(i){
        if let reply=job.poll(){let value=try reply.get();precondition(value==1);serialReplies.insert(i)}
    }
    Thread.sleep(forTimeInterval:0.005)
}
precondition(serialReplies.count==3 && bootstrapPeak==1 && bootstrapActive==0)
print("V14 bounded bootstrap concurrency across runtime modes PASS")
// Cancellation is verified before execution and while a real reservation is
// held. A following sentinel runs on the same worker, proving prior work ended.
let entered=DispatchSemaphore(value:0),resume=DispatchSemaphore(value:0)
let cancelLedger=V12ResourceAuthority()
let activeJob=V13BootstrapLoader<Int>(candidate:true,estimate:{.success(4096)},admit:{bytes in
    cancelLedger.reserveAllocation(bytes:bytes,headroom:0)
},load:{
    entered.signal();_ = resume.wait(timeout:.now()+5)
    return .success(8)
})
precondition(activeJob.poll()==nil)
precondition(entered.wait(timeout:.now()+5) == .success)
let queuedJob=V13BootstrapLoader<Int>(candidate:false,estimate:{.success(1)},admit:nil,load:{fatalError("cancelled queued job executed")})
precondition(queuedJob.poll()==nil)
queuedJob.cancel();activeJob.cancel()
resume.signal()
let sentinel=V13BootstrapLoader<Int>(candidate:false,estimate:{.success(1)},admit:nil,load:{.success(99)})
var sentinelReply:Result<Int,Error>?
let cancelDeadline=ProcessInfo.processInfo.systemUptime+5
while sentinelReply==nil && ProcessInfo.processInfo.systemUptime<cancelDeadline{
    sentinelReply=sentinel.poll()
    if sentinelReply==nil{Thread.sleep(forTimeInterval:0.005)}
}
precondition((try? sentinelReply?.get())==99)
precondition(queuedJob.poll()==nil && activeJob.poll()==nil && cancelLedger.snapshot().allocationTickets==0)
print("V14 cancelled queued/running bootstrap and reservation retirement PASS")
var residency=V14OptionalResidencyPolicy()
precondition(residency.mayLoad(now:0,active:true,pressure:0,inFlight:false))
residency.suspend(now:10)
precondition(!residency.mayLoad(now:14.99,active:true,pressure:0,inFlight:false))
precondition(!residency.mayLoad(now:16,active:false,pressure:0,inFlight:false))
precondition(!residency.mayLoad(now:16,active:true,pressure:1,inFlight:false))
precondition(!residency.mayLoad(now:16,active:true,pressure:0,inFlight:true))
precondition(residency.mayLoad(now:16,active:true,pressure:0,inFlight:false))
residency.suspend(now:20);residency.suspend(now:22)
precondition(!residency.mayLoad(now:26,active:true,pressure:0,inFlight:false))
precondition(residency.mayLoad(now:27,active:true,pressure:0,inFlight:false))
print("V14 reversible outdoor residency cooldown, pressure and GPU fence gate PASS")

// Dynamic candidate lease selection uses exact resource identities, not global
// city frame count. A retired candidate must remain charged until completion.
let vehicleLedger=V12ResourceAuthority()
let vehicleObject=NSObject(),otherObject=NSObject()
let vehicleResource=V12ResourceAuthority.TrackedGPUResource(object:vehicleObject,bytes:4096)
let otherResource=V12ResourceAuthority.TrackedGPUResource(object:otherObject,bytes:4096)
precondition(vehicleLedger.admit(id:1,epoch:1,bytes:4096,tracked:[vehicleResource]))
precondition(vehicleLedger.hasTrackedInFlight([vehicleResource.key]))
precondition(!vehicleLedger.hasTrackedInFlight([otherResource.key]))
let slot=V14DynamicAssetSlot<Int>()
slot.select("sedan")
var starts=0
let blocked=slot.poll(key:"sedan",now:1,mayStart:false,admit:{starts+=1;return {}},load:{.success(1)})
precondition(blocked==nil && starts==0)
slot.select("bicycle")
let stale=slot.poll(key:"sedan",now:2,mayStart:true,admit:{starts+=1;return {}},load:{.success(1)})
precondition(stale==nil && starts==0)
slot.failCurrent()
let failed=slot.poll(key:"bicycle",now:2,mayStart:true,admit:{starts+=1;return {}},load:{.success(1)})
precondition(failed==nil && starts==0)
slot.close()
slot.select("helicopter")
precondition(slot.poll(key:"helicopter",now:3,mayStart:true,admit:{starts+=1;return {}},load:{.success(1)})==nil && starts==0)
print("V14_DYNAMIC_VEHICLE_POLICY PASS")

// Auto-discovery is candidate-only, missing data cannot force a switch.
// A developer override remains available even after complete packaging.
let policyRoot=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at:policyRoot,withIntermediateDirectories:true)
func fakePack(_ mode:String,_ lod:Int)throws{
    let (folder,id)=V14AuthoredVehiclePolicy.root(mode,lod:lod)
    let g=policyRoot.appendingPathComponent(folder+"/geometry/"+id)
    try FileManager.default.createDirectory(at:g,withIntermediateDirectories:true)
    for ext in ["json","meshbin"]{try Data([1]).write(to:g.appendingPathComponent("lod"+String(lod)+"."+ext))}
}
try fakePack("sedan",1);try fakePack("sedan",2);try fakePack("bicycle",1)
let autoPolicy=V14AuthoredVehiclePolicy.inspect(candidate:true,args:[],directory:policyRoot)
precondition(autoPolicy.dynamic && autoPolicy.traffic && autoPolicy.automatic && autoPolicy.lod)
precondition(autoPolicy.preferred(mode:"sedan",wanted:2,firstPerson:false,pressure:0)==2)
precondition(autoPolicy.preferred(mode:"sedan",wanted:2,firstPerson:true,pressure:0)==1)
precondition(autoPolicy.preferred(mode:"bicycle",wanted:2,firstPerson:false,pressure:0)==1)
precondition(autoPolicy.preferred(mode:"bicycle",wanted:2,firstPerson:false,pressure:1)==nil)
precondition(autoPolicy.preferred(mode:"sedan",wanted:2,firstPerson:true,pressure:1)==nil)
precondition(autoPolicy.preferred(mode:"sedan",wanted:1,firstPerson:false,pressure:2)==nil)
precondition(autoPolicy.preferred(mode:"helicopter",wanted:1,firstPerson:false,pressure:0)==nil)
precondition(!V14AuthoredVehiclePolicy.inspect(candidate:false,args:["--nyc-v14-dynamic-vehicles"],directory:policyRoot).dynamic)
precondition(!V14AuthoredVehiclePolicy.inspect(candidate:true,args:["--nyc-v14-disable-authored-vehicles","--nyc-v14-dynamic-vehicles"],directory:policyRoot).dynamic)
precondition(!V14AuthoredVehiclePolicy.inspect(candidate:true,args:["--nyc-v14-sedan-pilot"],directory:policyRoot).dynamic)
// A coarse-only pack activates the dynamic player path and stays visible
// at both exterior distances; cabin and critical-pressure gates are unchanged.
let coarseRoot=policyRoot.appendingPathComponent("coarse-only")
let (coarseFolder,coarseID)=V14AuthoredVehiclePolicy.root("motorcycle",lod:2)
let coarseGeometry=coarseRoot.appendingPathComponent(coarseFolder+"/geometry/"+coarseID)
try FileManager.default.createDirectory(at:coarseGeometry,withIntermediateDirectories:true)
for ext in ["json","meshbin"]{try Data([1]).write(to:coarseGeometry.appendingPathComponent("lod2."+ext))}
let coarse=V14AuthoredVehiclePolicy.inspect(candidate:true,args:[],directory:coarseRoot)
precondition(coarse.dynamic && coarse.automatic && coarse.lod)
for wanted in [1,2]{
    for pressure in [UInt32(0),UInt32(1)]{
        precondition(coarse.preferred(mode:"motorcycle",wanted:wanted,firstPerson:false,pressure:pressure)==2)
        precondition(coarse.preferred(mode:"motorcycle",wanted:wanted,firstPerson:true,pressure:pressure)==nil)
    }
    precondition(coarse.preferred(mode:"motorcycle",wanted:wanted,firstPerson:false,pressure:2)==nil)
    precondition(coarse.preferred(mode:"sedan",wanted:wanted,firstPerson:false,pressure:0)==nil)
}
precondition(autoPolicy.preferred(mode:"sedan",wanted:1,firstPerson:false,pressure:0)==1)
precondition(!V14AuthoredVehiclePolicy.inspect(candidate:true,args:["--nyc-v14-disable-authored-vehicles"],directory:coarseRoot).dynamic)
try FileManager.default.removeItem(at:policyRoot)
print("V14_CANDIDATE_ASSET_DISCOVERY PASS")

// Opposite-axis samples never drive a fixture; ambiguous and absent are dark.
let signalSamples=[V14StreetSignalSample(x:0,z:0,dx:0,dz:1,state:2),V14StreetSignalSample(x:1,z:0,dx:1,dz:0,state:1)]
precondition(V14StreetSignalPhase.resolve(x:0,z:1,avenue:true,samples:signalSamples)==2)
precondition(V14StreetSignalPhase.resolve(x:0,z:1,avenue:false,samples:signalSamples)==1)
precondition(V14StreetSignalPhase.resolve(x:99,z:99,avenue:true,samples:signalSamples)==0)
precondition(V14StreetSignalPhase.resolve(x:0,z:1,avenue:true,samples:signalSamples+[.init(x:1,z:1,dx:0,dz:-1,state:1)])==0)
print("V14_STREET_SIGNAL_AUTHORITY PASS")

// Boundary-spanning landmark solids enter both ground and air cells.
let landmark=V14LandmarkBox(minX:63,maxX:65,minY:0,maxY:120,minZ:-1,maxZ:1)
precondition(landmark.valid && landmark.blocksGround)
precondition(Set(landmark.cells)==Set([SIMD2<Int32>(0,-1),SIMD2<Int32>(0,0),SIMD2<Int32>(1,-1),SIMD2<Int32>(1,0)]))
let elevated=V14LandmarkBox(minX:63,maxX:65,minY:8,maxY:120,minZ:-1,maxZ:1)
precondition(elevated.valid && !elevated.blocksGround)
precondition(!V14LandmarkBox(minX:0,maxX:0,minY:0,maxY:2,minZ:0,maxZ:1).valid)
print("V14_LANDMARK_CELL_MEMBERSHIP PASS")

let indexSamples=signalSamples+[.init(x:-32.1,z:0,dx:1,dz:0,state:2),.init(x:32.1,z:0,dx:0,dz:1,state:3),.init(x:.nan,z:0,dx:1,dz:0,state:1)]
let indexedSignals=V14StreetSignalIndex(indexSamples)
for x in stride(from:Float(-96),through:96,by:3.5){for z in stride(from:Float(-48),through:48,by:4.5){for avenue in [true,false]{
    precondition(indexedSignals.resolve(x:x,z:z,avenue:avenue)==V14StreetSignalPhase.resolve(x:x,z:z,avenue:avenue,samples:indexSamples))
}}}
print("V14_SIGNAL_SPATIAL_PARITY PASS")

final class V14LifetimeProbe {
    let retired:DispatchSemaphore
    init(_ retired:DispatchSemaphore){self.retired=retired}
    deinit{retired.signal()}
}
// Stale work must not consume decoder time or release an allocation ticket
// before its last resource reference is dropped.
let queueEntered=DispatchSemaphore(value:0),queueRelease=DispatchSemaphore(value:0)
let staleFinished=DispatchSemaphore(value:0),staleDecode=DispatchSemaphore(value:0)
V13AssetLoadQueue.shared.async{queueEntered.signal();queueRelease.wait()}
precondition(queueEntered.wait(timeout:.now()+5) == .success)
let queued=V14DynamicAssetSlot<Int>();queued.select("old")
precondition(queued.poll(key:"old",now:1,mayStart:true,admit:{ {staleFinished.signal()} },load:{staleDecode.signal();return .success(1)})==nil)
queued.select("new");queueRelease.signal()
precondition(staleFinished.wait(timeout:.now()+5) == .success)
precondition(staleDecode.wait(timeout:.now()) == .timedOut)
let inFlight=V14DynamicAssetSlot<V14LifetimeProbe>()
let decodeEntered=DispatchSemaphore(value:0),decodeRelease=DispatchSemaphore(value:0),retired=DispatchSemaphore(value:0),finished=DispatchSemaphore(value:0)
inFlight.select("old")
_ = inFlight.poll(key:"old",now:1,mayStart:true,admit:{
    {precondition(retired.wait(timeout:.now()) == .success);finished.signal()}
},load:{decodeEntered.signal();decodeRelease.wait();return .success(V14LifetimeProbe(retired))})
precondition(decodeEntered.wait(timeout:.now()+5) == .success)
inFlight.close();decodeRelease.signal()
precondition(finished.wait(timeout:.now()+5) == .success)
let buffered=V14DynamicAssetSlot<V14LifetimeProbe>()
let bufferedRetired=DispatchSemaphore(value:0),bufferedFinished=DispatchSemaphore(value:0),barrier=DispatchSemaphore(value:0)
buffered.select("old")
_ = buffered.poll(key:"old",now:1,mayStart:true,admit:{
    {precondition(bufferedRetired.wait(timeout:.now()) == .success);bufferedFinished.signal()}
},load:{.success(V14LifetimeProbe(bufferedRetired))})
V13AssetLoadQueue.shared.async{barrier.signal()}
precondition(barrier.wait(timeout:.now()+5) == .success)
buffered.select("new")
precondition(bufferedFinished.wait(timeout:.now()+5) == .success)
print("V14_ASSET_STALE_LIFETIME PASS")
// Destruction of an owner with a completed, unclaimed reply must
// release the resource and its exact reservation once, in that order.
let abandonedDynamicLedger=V12ResourceAuthority()
let dynamicRetired=DispatchSemaphore(value:0),dynamicFinished=DispatchSemaphore(value:0)
var abandonedDynamic:V14DynamicAssetSlot<V14LifetimeProbe>?=V14DynamicAssetSlot()
abandonedDynamic?.select("road")
_ = abandonedDynamic?.poll(key:"road",now:1,mayStart:true,admit:{
    guard let finish=abandonedDynamicLedger.reserveAllocation(bytes:8192,headroom:0) else{return nil}
    return {
        precondition(dynamicRetired.wait(timeout:.now()) == .success)
        finish();dynamicFinished.signal()
    }
},load:{.success(V14LifetimeProbe(dynamicRetired))})
let dynamicBarrier=DispatchSemaphore(value:0)
V13AssetLoadQueue.shared.async{dynamicBarrier.signal()}
precondition(dynamicBarrier.wait(timeout:.now()+5) == .success)
precondition(abandonedDynamicLedger.snapshot().allocationReservedBytes==8192)
abandonedDynamic=nil
precondition(dynamicFinished.wait(timeout:.now()+5) == .success)
precondition(abandonedDynamicLedger.snapshot().allocationTickets==0)
// Completion callbacks may query/close the slot. Never invoke under its lock.
let reentrant=V14DynamicAssetSlot<Int>(),reentrantFinished=DispatchSemaphore(value:0)
reentrant.select("a")
_ = reentrant.poll(key:"a",now:1,mayStart:true,admit:{
    {reentrant.close();reentrantFinished.signal()}
},load:{.success(42)})
let reentrantBarrier=DispatchSemaphore(value:0)
V13AssetLoadQueue.shared.async{reentrantBarrier.signal()}
precondition(reentrantBarrier.wait(timeout:.now()+5) == .success)
reentrant.select("b")
precondition(reentrantFinished.wait(timeout:.now()+5) == .success)
precondition(reentrant.poll(key:"b",now:2,mayStart:true,admit:{fatalError("closed slot admitted")},load:{.success(1)})==nil)
print("V14_DYNAMIC_ASSET_OWNER_DESTRUCTION_AND_UNLOCKED_RETIREMENT PASS")


// Actual journal and publication mailbox: compiler completion before/after
// suspend, modal resume order, terminal failure and explicit retirement.
do{
    let owner=V8RuntimeJournal()
    owner.transition(.metal)
    let ticket=V15StartupWorkTicket(journal:owner)
    try ticket.check()
    owner.transition(.suspended)
    try ticket.check()
    owner.resume()
    precondition(owner.expireStartup())
    precondition((try? ticket.check())==nil)
    let active=V8RuntimeJournal()
    let replaced=V15StartupWorkTicket(journal:active)
    replaced.cancel()
    precondition((try? replaced.check())==nil)
    try V15StartupWorkTicket(journal:active).check()
    let retiring=V15StartupWorkTicket(journal:active)
    _=active.beginRetirement()
    precondition((try? retiring.check())==nil)
    print("V15_STARTUP_WORK_TICKET PASS watchdog and retirement stop queued compiler work")
}
do{
    let owner=V8RuntimeJournal()
    var slot=V15StartupPublication<Int>()
    owner.transition(.metal)
    owner.setSurfacePaused(true)
    precondition(slot.offer(17))
    precondition(!slot.offer(18))
    precondition(slot.take(owner.startupPublicationState())==nil && slot.hasPending)
    owner.transition(.suspended)
    owner.setSurfacePaused(false)
    precondition(slot.take(owner.startupPublicationState())==nil && slot.hasPending)
    owner.resume()
    precondition(slot.take(owner.startupPublicationState())==17 && !slot.hasPending)
    precondition(slot.take(owner.startupPublicationState())==nil)
    owner.transition(.streaming)
    precondition(slot.offer(19))
    precondition(slot.take(owner.startupPublicationState())==nil && !slot.hasPending)
    precondition(owner.expectSimulation(now:1))
    precondition(!owner.expectSimulation(now:2))
    _=owner.beginRetirement()
    precondition(!owner.expectSimulation(now:3))
    precondition(slot.offer(20))
    precondition(slot.take(owner.startupPublicationState())==nil && !slot.hasPending)
}
do{
    let owner=V8RuntimeJournal()
    var slot=V15StartupPublication<Int>()
    owner.transition(.suspended)
    owner.setSurfacePaused(true)
    precondition(slot.offer(1))
    owner.resume()
    precondition(slot.take(owner.startupPublicationState())==nil && slot.hasPending)
    owner.setSurfacePaused(false)
    precondition(slot.take(owner.startupPublicationState())==1)
    owner.transition(.failed)
    precondition(slot.offer(2))
    precondition(slot.take(owner.startupPublicationState())==nil && !slot.hasPending)
    precondition(!owner.expectSimulation(now:1))
}
do{
    let owner=V8RuntimeJournal()
    var slot=V15StartupPublication<Int>()
    owner.transition(.metal)
    owner.setSurfacePaused(true)
    precondition(slot.offer(1))
    slot.cancel()
    owner.setSurfacePaused(false)
    precondition(slot.take(owner.startupPublicationState())==nil)
    precondition(!owner.expectSimulation(now:.nan))
    _=owner.beginRetirement()
    precondition(!owner.expectSimulation(now:1))
}
print("V15_STARTUP_PUBLICATION PASS paused_completion=true both_resume_orders=true terminal_discard=true retirement_timer_admission=true")


// Commit time is independent of presentation remainder, pause and rejected
// leases. Repeated partial updates must never invent checkpoint progress.
do{
    var clock=V15ActorQuantumClock()
    precondition(!clock.offer(.nan) && !clock.offer(-1))
    precondition(!clock.offer(0.06))
    precondition(clock.committed==0 && clock.fraction==0.06)
    clock.resetFraction()
    precondition(clock.committed==0 && clock.fraction==0 && clock.presentationFraction==1)
    precondition(clock.offer(0.1))
    precondition(!clock.offer(0.1) && clock.awaitingResult)
    precondition(clock.resolve(accepted:true) && clock.committed==0.1)
    precondition(!clock.resolve(accepted:true))
    precondition(!clock.offer(0.05))
    precondition(clock.committed==0.1 && abs(clock.presentationFraction-0.5)<1e-10)
    precondition(clock.offer(0.1))
    precondition(clock.resolve(accepted:false) && clock.committed==0.1)
    precondition(clock.fraction==0 && clock.presentationFraction==1)
    for _ in 0..<100{
        precondition(clock.offer(0.1))
        precondition(clock.resolve(accepted:false))
    }
    precondition(clock.committed==0.1)
    precondition(clock.restore(123.456))
    precondition(!clock.restore(.infinity) && clock.committed==123.456)
    for _ in 0..<6000{
        if clock.offer(1.0/60){precondition(clock.resolve(accepted:true))}
    }
    precondition(abs(clock.committed-223.456)<1e-7 && clock.fraction<1e-7)
    precondition(!clock.offer(0.02))
    clock.resetFraction()
    precondition(abs(clock.committed-223.456)<1e-7 && clock.fraction==0)
}
print("V15_ACTOR_COMMITTED_CLOCK PASS partial_pause=true rejected_quantum=true legacy_restore=true 60hz_replay=true")


// Known actor faults cannot falsify visual receipts, and visual receipts
// alone cannot authorize gameplay evidence. Unknown faults stay blocking.
do{
    let crossing="Traffic snapshot rejected: active crossing conflict tick=7 active=2"
    let obstacle="Traffic snapshot rejected: obstacles count=11"
    let unknown="Actor asset admission exhausted"
    let good=V15FrameFaultDomains(visual:[nil,nil],actor:nil)
    precondition(good.visualIssue==nil && good.allowsSimulationDependentEvidence)
    for (message,kind) in [(crossing,V15ActorRejectionKind.crossing),(obstacle,.obstacles)]{
        let fault=V15FrameFaultDomains(visual:[nil,nil],actor:message)
        precondition(fault.visualIssue==nil && fault.fullIssue==message)
        precondition(fault.recoverableActor==kind && !fault.allowsSimulationDependentEvidence)
        let owner=V8RuntimeJournal()
        owner.transition(.streaming)
        let epoch=owner.scope()
        let evidence=scene(epoch,mass:200,ground:200,session:owner.session)
        let receipt=owner.beginGPUFrame(epoch:epoch)!
        let result=owner.completeScene(receipt,evidence:evidence,issue:fault.visualIssue)
        precondition(result.qualified && result.first && owner.hasCurrentRenderProof())
        precondition(!fault.allowsSimulationDependentEvidence)
        let stale=owner.beginGPUFrame(epoch:epoch)!
        owner.setSurfacePaused(true)
        precondition(!owner.completeScene(stale,evidence:evidence,issue:fault.visualIssue).accepted)
    }
    let combined=V15FrameFaultDomains(visual:[nil,"Metal buffer allocation failed"],actor:crossing)
    precondition(combined.visualIssue=="Metal buffer allocation failed" && !combined.allowsSimulationDependentEvidence)
    for message in [unknown,"Traffic snapshot rejected: unknown","", "Actor mesh invalid"]{
        let blocked=V15FrameFaultDomains(visual:[nil],actor:message)
        precondition(blocked.visualIssue==message && !blocked.allowsSimulationDependentEvidence)
    }
    let owner=V8RuntimeJournal()
    let epoch=owner.scope()
    let receipt=owner.beginGPUFrame(epoch:epoch)!
    precondition(!owner.completeScene(receipt,evidence:scene(epoch,mass:200,ground:200,session:owner.session),issue:combined.visualIssue).qualified)
}
do{
    var ledger=V15ActorRejectionLedger()
    precondition(!ledger.accept())
    ledger.reject(.obstacles,trafficTick:41)
    ledger.reject(.crossing,trafficTick:41)
    for _ in 0..<98{ledger.reject(.crossing,trafficTick:41)}
    precondition(ledger.obstacleTicks==1 && ledger.crossingTicks==99)
    precondition(ledger.firstKind == .obstacles && ledger.firstTrafficTick==41)
    precondition(ledger.currentKind == .crossing && ledger.longest==100)
    precondition(ledger.consecutiveAttemptSeconds==10)
    precondition(ledger.accept() && ledger.lastRecoveredLength==100 && ledger.recoveries==1)
    precondition(ledger.currentKind==nil && ledger.consecutive==0 && !ledger.accept())
    ledger.reject(.crossing,trafficTick:42)
    precondition(ledger.longest==100 && ledger.firstTrafficTick==41 && ledger.crossingTicks==100)
    precondition(ledger.accept() && ledger.recoveries==2 && ledger.lastRecoveredLength==1)
}
print("V15_ACTOR_VISUAL_FAULT_ISOLATION PASS known_rejects=true unknown_fail_closed=true stale_receipt=true checkpoint_gate=true rejection_ledger=true")


// Real temporary-file regression for the production diagnostic archive.
// The latest projection must not regress on delayed callbacks; segments
// retain separate epochs and never touch unrelated checkpoint data.
do{
    let fm=FileManager.default
    let folder=fm.temporaryDirectory.appendingPathComponent("nyc-diagnostics-"+UUID().uuidString)
    try fm.createDirectory(at:folder,withIntermediateDirectories:true)
    defer{try? fm.removeItem(at:folder)}
    let unrelated=folder.appendingPathComponent("checkpoint.json")
    try Data("keep".utf8).write(to:unrelated)
    let journal=V8RuntimeJournal()
    journal.transition(.streaming)
    journal.record("metric","initial")
    var earliest=journal.diagnosticSnapshot()
    let distribution=V8RuntimeJournal.FrameEvidenceRecord.Distribution(samples:1,p50MS:12,p95MS:12,p99MS:12,maximumMS:12,overBudget:0,over100MS:0)
    let captured=V8RuntimeJournal.FrameEvidenceRecord(epoch:earliest.epoch,completed:1,invalidGPU:0,presented:1,invalidPresentation:0,cpu:distribution,gpu:distribution,presentation:distribution,presentedFPS:nil)
    earliest.frameEvidence=captured
    try V15DiagnosticSegments.write(earliest,folder:folder)
    let legacy=journal.diagnosticSnapshot()
    let decodedLegacy=try JSONDecoder().decode(V8RuntimeJournal.Diagnostics.self,from:JSONEncoder().encode(legacy))
    precondition(decodedLegacy.frameEvidence==nil)
    journal.record("metric","event-only update")
    let eventOnly=journal.diagnosticSnapshot()
    try V15DiagnosticSegments.write(eventOnly,folder:folder)
    let initialSegment=folder.appendingPathComponent(journal.session+"."+String(earliest.epoch)+".segment.json")
    let storedSegment=try JSONDecoder().decode(V8RuntimeJournal.Diagnostics.self,from:Data(contentsOf:initialSegment))
    precondition(storedSegment.frameEvidence==captured)
    precondition(V15DiagnosticSegments.sequence(storedSegment)==V15DiagnosticSegments.sequence(eventOnly))
    let initialLatest=folder.appendingPathComponent(journal.session+".json")
    let storedLatest=try JSONDecoder().decode(V8RuntimeJournal.Diagnostics.self,from:Data(contentsOf:initialLatest))
    precondition(storedLatest.frameEvidence==captured)
    var invalid=eventOnly
    invalid.frameEvidence = .init(epoch:eventOnly.epoch+1,completed:1,invalidGPU:0,presented:1,invalidPresentation:0,cpu:distribution,gpu:distribution,presentation:distribution,presentedFPS:nil)
    do{
        try V15DiagnosticSegments.write(invalid,folder:folder)
        preconditionFailure("accepted frame evidence from a different epoch")
    }catch{}
    var invalidBacklog=[V8RuntimeJournal.Diagnostics]()
    V15DiagnosticSegments.enqueue(invalid,into:&invalidBacklog)
    precondition(invalidBacklog.isEmpty)
    var backlog=[V8RuntimeJournal.Diagnostics]()
    V15DiagnosticSegments.enqueue(earliest,into:&backlog)
    journal.record("metric","newer")
    let newer=journal.diagnosticSnapshot()
    V15DiagnosticSegments.enqueue(newer,into:&backlog)
    V15DiagnosticSegments.enqueue(earliest,into:&backlog)
    precondition(backlog.count==1 && V15DiagnosticSegments.sequence(backlog[0])==V15DiagnosticSegments.sequence(newer))
    precondition(backlog[0].frameEvidence==captured)
    for i in 1...7{
        journal.setSurfacePaused(true,now:Double(i)*2)
        journal.record("metric","pause")
        let paused=journal.diagnosticSnapshot()
        V15DiagnosticSegments.enqueue(paused,into:&backlog)
        try V15DiagnosticSegments.write(paused,folder:folder)
        journal.setSurfacePaused(false,now:Double(i)*2+1)
        journal.record("metric","resume")
        let resumed=journal.diagnosticSnapshot()
        V15DiagnosticSegments.enqueue(resumed,into:&backlog)
        try V15DiagnosticSegments.write(resumed,folder:folder)
    }
    let current=journal.diagnosticSnapshot()
    try V15DiagnosticSegments.write(earliest,folder:folder)
    let latest=folder.appendingPathComponent(journal.session+".json")
    let stored=try JSONDecoder().decode(V8RuntimeJournal.Diagnostics.self,from:Data(contentsOf:latest))
    precondition(stored.epoch==current.epoch && V15DiagnosticSegments.sequence(stored)==V15DiagnosticSegments.sequence(current))
    precondition(backlog.count==4)
    let segments=try fm.contentsOfDirectory(atPath:folder.path).filter{$0.hasSuffix(".segment.json")}
    precondition(segments.count==4 && !segments.contains(journal.session+"."+String(earliest.epoch)+".segment.json"))
    for _ in 0..<7{
        let other=V8RuntimeJournal()
        try V15DiagnosticSegments.write(other.diagnosticSnapshot(),folder:folder)
    }
    let files=try fm.contentsOfDirectory(atPath:folder.path)
    precondition(files.filter{UUID(uuidString:URL(fileURLWithPath:$0).deletingPathExtension().lastPathComponent) != nil}.count==5)
    precondition(files.filter{$0.hasSuffix(".segment.json")}.count<=20)
    let unrelatedBytes=try Data(contentsOf:unrelated)
    precondition(unrelatedBytes==Data("keep".utf8))
}
print("V15 DIAGNOSTIC real segment persistence, stale snapshot rejection and bounded retention PASS")

do {
    let a=String(repeating:"1",count:40)
    let b=String(repeating:"2",count:40)
    let owner=V8RuntimeJournal(sourceCommit:a)
    let known=owner.diagnosticSnapshot()
    var legacy=known
    legacy.sourceCommit=nil
    let decoded=try JSONDecoder().decode(V8RuntimeJournal.Diagnostics.self,from:JSONEncoder().encode(legacy))
    precondition(decoded.sourceCommit==nil)
    precondition(V15DiagnosticSegments.merge(legacy,with:known).sourceCommit==a)
    var conflicting=known
    conflicting.sourceCommit=b
    var pending=[known]
    V15DiagnosticSegments.enqueue(conflicting,into:&pending)
    precondition(pending.count==1 && pending[0].sourceCommit==a)
    let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at:folder) }
    try V15DiagnosticSegments.write(known,folder:folder)
    do {
        try V15DiagnosticSegments.write(conflicting,folder:folder)
        fatalError("accepted another build for the same session")
    } catch let error as CocoaError {
        precondition(error.code == .fileReadCorruptFile)
    }
    let latest=folder.appendingPathComponent(owner.session+".json")
    let segment=folder.appendingPathComponent(owner.session+".0.segment.json")
    let bytes=try Data(contentsOf:latest)
    let other=try JSONEncoder().encode(conflicting)
    try other.write(to:segment,options:.atomic)
    let recovery=try V15DiagnosticSegments.recover(folder:folder,preserving:owner.session)
    precondition(recovery.conflictingSourceSessions==1 && recovery.reconciledCopies==0)
    let afterLatest=try Data(contentsOf:latest),afterSegment=try Data(contentsOf:segment)
    precondition(afterLatest==bytes && afterSegment==other)
    print("V15_ARCHIVE_BUILD_BINDING PASS legacy decode, conflict rejection and no conflicting recovery write")
}


// Simulate both atomic copy interruption points and a fresh archive
// process opening the same directory. No current-session write should
// prune a valid segment-only historical session.
do{
    let fm=FileManager.default
    let folder=fm.temporaryDirectory.appendingPathComponent("nyc-recover-"+UUID().uuidString)
    try fm.createDirectory(at:folder,withIntermediateDirectories:true)
    defer{try? fm.removeItem(at:folder)}
    let j=V8RuntimeJournal()
    j.transition(.streaming);j.record("metric","before interruption")
    let first=j.diagnosticSnapshot()
    let latest=folder.appendingPathComponent(j.session+".json")
    let segment=folder.appendingPathComponent(j.session+"."+String(first.epoch)+".segment.json")
    let encoder=JSONEncoder(),decoder=JSONDecoder()
    try encoder.encode(first).write(to:segment,options:.atomic)
    let next=V8RuntimeJournal()
    // Even callers that have not run recovery yet must retain the orphan.
    try V15DiagnosticSegments.write(next.diagnosticSnapshot(),folder:folder)
    precondition(fm.fileExists(atPath:segment.path) && !fm.fileExists(atPath:latest.path))
    let recovered=try V15DiagnosticSegments.recover(folder:folder,preserving:next.session)
    precondition(recovered.rebuiltLatest==1 && recovered.corruptFiles==0 && recovered.sessions==2)
    let projection=try decoder.decode(V8RuntimeJournal.Diagnostics.self,from:Data(contentsOf:latest))
    precondition(projection.session==j.session && projection.epoch==first.epoch)
    // Same epoch, newer event on disk: reconcile without dropping
    // a richer frame summary held by the other atomic copy.
    let dist=V8RuntimeJournal.FrameEvidenceRecord.Distribution(samples:1,p50MS:10,p95MS:10,p99MS:10,maximumMS:10,overBudget:0,over100MS:0)
    var richer=first
    let frames=V8RuntimeJournal.FrameEvidenceRecord(epoch:first.epoch,completed:1,invalidGPU:0,presented:1,invalidPresentation:0,cpu:dist,gpu:dist,presentation:dist,presentedFPS:nil)
    richer.frameEvidence=frames
    try encoder.encode(richer).write(to:latest,options:.atomic)
    j.record("metric","same epoch newer event")
    let newerEvent=j.diagnosticSnapshot()
    try encoder.encode(newerEvent).write(to:segment,options:.atomic)
    let merged=try V15DiagnosticSegments.recover(folder:folder,preserving:next.session)
    precondition(merged.reconciledCopies==2)
    let mergedLatest=try decoder.decode(V8RuntimeJournal.Diagnostics.self,from:Data(contentsOf:latest))
    precondition(mergedLatest.frameEvidence==frames && V15DiagnosticSegments.sequence(mergedLatest)==V15DiagnosticSegments.sequence(newerEvent))
    // Interruption after writing a newer segment, before updating latest.
    j.setSurfacePaused(true,now:2);j.record("metric","after pause")
    let newer=j.diagnosticSnapshot()
    let newerSegment=folder.appendingPathComponent(j.session+"."+String(newer.epoch)+".segment.json")
    try encoder.encode(newer).write(to:newerSegment,options:.atomic)
    let resumed=try V15DiagnosticSegments.recover(folder:folder,preserving:next.session)
    precondition(resumed.reconciledCopies==1)
    let updated=try decoder.decode(V8RuntimeJournal.Diagnostics.self,from:Data(contentsOf:latest))
    precondition(updated.epoch==newer.epoch && V15DiagnosticSegments.sequence(updated)==V15DiagnosticSegments.sequence(newer))
    // Projection-only legacy/interrupted copy: rebuild a missing segment.
    try fm.removeItem(at:newerSegment)
    let rebuilt=try V15DiagnosticSegments.recover(folder:folder,preserving:next.session)
    precondition(rebuilt.rebuiltSegments==1)
    // Invalid bytes and identity mismatches are counted, retained as
    // forensic evidence, never preferred over the valid alternate copy.
    let corrupt=Data("truncated JSON".utf8)
    try corrupt.write(to:latest,options:.atomic)
    let bad=folder.appendingPathComponent(j.session+".999.segment.json")
    try encoder.encode(next.diagnosticSnapshot()).write(to:bad)
    let audited=try V15DiagnosticSegments.recover(folder:folder,preserving:next.session)
    precondition(audited.corruptFiles==2 && audited.rebuiltLatest==0)
    let preserved=try Data(contentsOf:latest)
    precondition(preserved==corrupt && fm.fileExists(atPath:newerSegment.path))
    let stable=try V15DiagnosticSegments.recover(folder:folder,preserving:next.session)
    precondition(stable.rebuiltLatest==0 && stable.rebuiltSegments==0 && stable.reconciledCopies==0)
    // Orphan sessions share the same quota, and unrelated files survive.
    let other=folder.appendingPathComponent("unrelated.json")
    try corrupt.write(to:other)
    for i in 0..<6{
        let orphan=V8RuntimeJournal(),value=orphan.diagnosticSnapshot()
        let url=folder.appendingPathComponent(orphan.session+"."+String(value.epoch)+".segment.json")
        try encoder.encode(value).write(to:url)
        try fm.setAttributes([.modificationDate:Date(timeIntervalSince1970:Double(i+1))],ofItemAtPath:url.path)
    }
    let bounded=try V15DiagnosticSegments.recover(folder:folder,preserving:next.session)
    precondition(bounded.sessions==5 && fm.fileExists(atPath:other.path))
    let names=try fm.contentsOfDirectory(atPath:folder.path)
    precondition(names.filter{$0.hasSuffix(".segment.json")}.count<=20)
    precondition(names.filter{UUID(uuidString:URL(fileURLWithPath:$0).deletingPathExtension().lastPathComponent) != nil}.count<=5)
}
print("V15_DIAGNOSTIC_RESTART_RECOVERY PASS orphan=true interruptedProjection=true corruptPreserved=true retention=true")



do{
    let fm=FileManager.default
    let folder=fm.temporaryDirectory.appendingPathComponent("nyc-history-export-"+UUID().uuidString)
    try fm.createDirectory(at:folder,withIntermediateDirectories:true)
    defer{try? fm.removeItem(at:folder)}
    let current=V8RuntimeJournal(),old=V8RuntimeJournal()
    old.record("metric","retained old recording")
    let saved=old.diagnosticSnapshot()
    try V15DiagnosticSegments.write(saved,folder:folder)
    old.setSurfacePaused(true,now:3);old.record("metric","new epoch")
    try V15DiagnosticSegments.write(old.diagnosticSnapshot(),folder:folder)
    current.record("metric","current recording")
    try V15DiagnosticSegments.write(current.diagnosticSnapshot(),folder:folder)
    let before=try fm.contentsOfDirectory(atPath:folder.path).sorted()
    let complete=V15DiagnosticSegments.exportRetained(folder:folder,currentSession:current.session)
    precondition(complete.complete && complete.recognizedFiles==5 && complete.copies.count==5)
    precondition(complete.copies.first?.session==current.session)
    precondition(complete.copies.contains{$0.session==old.session && $0.epoch==saved.epoch && $0.kind=="segment"})
    precondition(complete.copies.allSatisfy{$0.session==$0.snapshot.session && $0.sequence==V15DiagnosticSegments.sequence($0.snapshot)})
    precondition(V15DiagnosticSegments.sourceCRC32(Data("123456789".utf8))=="cbf43926")
    precondition(V15DiagnosticSegments.sourceCRC32(Data())=="00000000")
    for copy in complete.copies{
        let name=copy.kind=="segment" ? copy.session+"."+String(copy.epoch)+".segment.json":copy.session+".json"
        let source=try Data(contentsOf:folder.appendingPathComponent(name))
        precondition(copy.sourceBytes==source.count && copy.sourceCRC32==V15DiagnosticSegments.sourceCRC32(source))
        let coverage=copy.sequenceCoverage
        precondition(coverage==V15DiagnosticSegments.SequenceCoverage.measure(copy.snapshot))
    }
    let bytes=try JSONEncoder().encode(complete)
    let object=try JSONSerialization.jsonObject(with:bytes) as? [String:Any]
    precondition(object?["complete"] as? Bool == true)
    let limited=V15DiagnosticSegments.exportRetained(folder:folder,currentSession:current.session,payloadLimit:0)
    precondition(!limited.complete && limited.copies.isEmpty && limited.omittedByByteLimit==5 && limited.inspectedFiles==5)
    let after=try fm.contentsOfDirectory(atPath:folder.path).sorted()
    precondition(before==after)
    // Corrupt the latest projection and add a recognized symbolic link.
    // Neither must conceal the readable segment or modify archive bytes.
    let bad=folder.appendingPathComponent(old.session+".json")
    let corrupt=Data("invalid archive".utf8)
    try corrupt.write(to:bad)
    let link=folder.appendingPathComponent(UUID().uuidString+".json")
    try fm.createSymbolicLink(at:link,withDestinationURL:bad)
    let unrelated=folder.appendingPathComponent("unrelated.json")
    try corrupt.write(to:unrelated)
    let partial=V15DiagnosticSegments.exportRetained(folder:folder,currentSession:current.session)
    precondition(!partial.complete && partial.recognizedFiles==6 && partial.issues.count==2 && partial.copies.count==4)
    precondition(partial.copies.contains{$0.session==old.session && $0.kind=="segment"})
    let preserved=try Data(contentsOf:bad)
    precondition(preserved==corrupt)
    for _ in 0..<30{
        let invalid=folder.appendingPathComponent(UUID().uuidString+".json")
        try corrupt.write(to:invalid)
    }
    let bounded=V15DiagnosticSegments.exportRetained(folder:folder,currentSession:current.session)
    precondition(bounded.recognizedFiles==36 && bounded.inspectedFiles==25 && bounded.omittedByFileLimit==11 && !bounded.complete)
    let missing=V15DiagnosticSegments.exportRetained(folder:folder.appendingPathComponent("missing"),currentSession:current.session)
    precondition(missing.complete && missing.recognizedFiles==0)
}
print("V15_DIAGNOSTIC_HISTORY_EXPORT PASS retained=true bounded=true corruptReported=true readOnly=true")


do{
    // Reproduce a stale latest projection with a newer retained segment.
    // Six historical sessions confront the five-session quota. Before
    // pruning, the actual newest interrupted recording must survive.
    let fm=FileManager.default,encoder=JSONEncoder()
    let folder=fm.temporaryDirectory.appendingPathComponent("nyc-recency-"+UUID().uuidString)
    try fm.createDirectory(at:folder,withIntermediateDirectories:true)
    defer{try? fm.removeItem(at:folder)}
    let interrupted=V8RuntimeJournal()
    interrupted.record("metric","old projection")
    let previous=interrupted.diagnosticSnapshot()
    let projection=folder.appendingPathComponent(interrupted.session+".json")
    try encoder.encode(previous).write(to:projection)
    try fm.setAttributes([.modificationDate:Date(timeIntervalSince1970:1)],ofItemAtPath:projection.path)
    interrupted.setSurfacePaused(true,now:3);interrupted.record("metric","newest segment")
    let recent=interrupted.diagnosticSnapshot()
    precondition(recent.epoch>previous.epoch)
    let segment=folder.appendingPathComponent(interrupted.session+"."+String(recent.epoch)+".segment.json")
    try encoder.encode(recent).write(to:segment)
    try fm.setAttributes([.modificationDate:Date(timeIntervalSince1970:100)],ofItemAtPath:segment.path)
    var otherFiles=[URL]()
    for i in 0..<5{
        let other=V8RuntimeJournal(),snapshot=other.diagnosticSnapshot()
        let file=folder.appendingPathComponent(other.session+".json")
        try encoder.encode(snapshot).write(to:file)
        try fm.setAttributes([.modificationDate:Date(timeIntervalSince1970:Double(10+i))],ofItemAtPath:file.path)
        otherFiles.append(file)
    }
    let recovery=try V15DiagnosticSegments.recover(folder:folder,preserving:UUID().uuidString)
    precondition(recovery.sessions==5 && fm.fileExists(atPath:projection.path) && fm.fileExists(atPath:segment.path))
    precondition(!fm.fileExists(atPath:otherFiles[0].path))
    let repaired=try JSONDecoder().decode(V8RuntimeJournal.Diagnostics.self,from:Data(contentsOf:projection))
    precondition(repaired.epoch==recent.epoch)
    // Export diagnostics are measured without inventing missing events.
    let coverage=V15DiagnosticSegments.SequenceCoverage.measure(repaired)
    precondition(coverage.uniqueNumbered>0 && coverage.first != nil && coverage.last != nil)
}
print("V15_DIAGNOSTIC_INTERRUPTED_RECENCY PASS latestSegment=true checksumSource=true")

// Deferred startup owners cannot reserve memory or start a decoder
// before the main publication gate. A cancelled unpublished owner remains
// terminal even when another configuration is admitted later.
do{
    let authority=V12ResourceAuthority()
    let unpublished=V13BootstrapLoader<Int>(candidate:true,estimate:{.success(4096)},admit:{
        authority.reserveAllocation(bytes:$0,headroom:0)
    },load:{.success(11)})
    for _ in 0..<10{precondition(unpublished.poll(allowStart:false)==nil)}
    drainBootstrapLane()
    precondition(authority.snapshot().allocationTickets==0)
    unpublished.cancel()
    precondition(unpublished.poll()==nil)
    drainBootstrapLane()
    precondition(authority.snapshot().allocationTickets==0)
    let published=V13BootstrapLoader<Int>(candidate:true,estimate:{.success(4096)},admit:{
        authority.reserveAllocation(bytes:$0,headroom:0)
    },load:{.success(12)})
    precondition(published.poll(allowStart:false)==nil)
    _=published.poll()
    drainBootstrapLane()
    precondition(authority.snapshot().allocationReservedBytes==4096)
    let value=published.poll(allowStart:false)
    precondition((try? value?.get())==12)
    precondition(authority.snapshot().allocationTickets==0)
}
print("V15 deferred unpublished startup asset cancellation and publication PASS")


// Active rendering starvation must not depend on a pending GPU lease.
// Use explicit monotonic clocks; these are deterministic watchdog fixtures,
// not physical device or frame-rate measurements.
do{
    func started(_ time:Double)->(V8RuntimeJournal,UInt64){
        let j=V8RuntimeJournal()
        j.transition(.streaming)
        let epoch=j.scope()
        let receipt=j.beginGPUFrame(epoch:epoch,now:time)!
        precondition(j.finishGPUFrame(receipt,now:time,completedSuccessfully:true))
        precondition(j.completed(massing:500,triangles:500,issue:nil,scope:epoch))
        return (j,epoch)
    }
    let (noDraw,e)=started(1)
    precondition(!noDraw.checkGPUStall(now:16))
    precondition(noDraw.checkRenderStarvation(now:15.999)==nil)
    precondition(noDraw.checkRenderStarvation(now:16) == .noDraw)
    precondition(noDraw.currentPhase() == .failed)
    precondition(noDraw.diagnosticSnapshot().firstFault?.detail.contains("noDraw")==true)
    precondition(noDraw.beginGPUFrame(epoch:e,now:17)==nil)
    precondition(noDraw.checkRenderStarvation(now:50)==nil)

    let (noSubmit,epoch)=started(10)
    // Admission reservations that are rejected before commit do not
    // extend the progress clock, even with continuous draw callbacks.
    for t in 11...24{
        noSubmit.noteDrawEntry(epoch:epoch,now:Double(t))
        noSubmit.noteRenderBlocked("drawable unavailable",epoch:epoch,now:Double(t))
        let rejected=noSubmit.beginGPUFrame(epoch:epoch,now:Double(t))!
        precondition(noSubmit.finishGPUFrame(rejected,now:Double(t)))
        precondition(noSubmit.checkRenderStarvation(now:Double(t))==nil)
    }
    precondition(noSubmit.checkRenderStarvation(now:25) == .noSubmission)
    let detail=noSubmit.diagnosticSnapshot().firstFault?.detail ?? ""
    precondition(detail.contains("drawable unavailable") && detail.contains("noSubmission"))

    let (recovering,current)=started(1)
    recovering.noteDrawEntry(epoch:current,now:14)
    recovering.noteRenderBlocked("temporary allocation denial",epoch:current,now:14)
    let real=recovering.beginGPUFrame(epoch:current,now:15)!
    precondition(recovering.finishGPUFrame(real,now:15,completedSuccessfully:true))
    // Duplicate and stale callbacks cannot extend the new completion floor.
    precondition(!recovering.finishGPUFrame(real,now:27,completedSuccessfully:true))
    precondition(recovering.checkRenderStarvation(now:29.99)==nil)
    precondition(recovering.checkRenderStarvation(now:30) == .noDraw)
    precondition(recovering.diagnosticSnapshot().firstFault?.detail.contains("lastBlock=none")==true)

    let (paused,old)=started(1)
    let delayed=paused.beginGPUFrame(epoch:old,now:2)!
    paused.setSurfacePaused(true,now:3)
    precondition(paused.checkRenderStarvation(now:1000)==nil)
    paused.setSurfacePaused(false,now:1001)
    let fresh=paused.scope()
    precondition(paused.checkRenderStarvation(now:1001)==nil)
    precondition(!paused.finishGPUFrame(delayed,now:1005,completedSuccessfully:true))
    paused.noteDrawEntry(epoch:old,now:1015)
    paused.noteRenderBlocked("stale reason",epoch:old,now:1015)
    precondition(paused.checkRenderStarvation(now:1015.99)==nil)
    precondition(paused.checkRenderStarvation(now:1016) == .noDraw)
    precondition(fresh != old && paused.diagnosticSnapshot().firstFault?.detail.contains("stale reason")==false)

    let (pending,active)=started(1)
    let held=pending.beginGPUFrame(epoch:active,now:2)!
    pending.noteDrawEntry(epoch:active,now:20)
    precondition(pending.checkRenderStarvation(now:20)==nil)
    precondition(pending.checkGPUStall(now:20))
    precondition(pending.diagnosticSnapshot().gpuOutstanding==1)
    precondition(!pending.finishGPUFrame(held,now:21,completedSuccessfully:true))
    precondition(pending.diagnosticSnapshot().gpuOutstanding==0)

    let cold=V8RuntimeJournal()
    cold.transition(.streaming)
    precondition(cold.checkRenderStarvation(now:10000)==nil)
    let (retired,_)=started(1)
    _=retired.beginRetirement()
    precondition(retired.checkRenderStarvation(now:10000)==nil)

    // A valid completed candidate GPU command may be unqualified scene
    // evidence without implying a GPU stall. The two clocks are independent.
    let (candidate,candidateEpoch)=started(1)
    let candidateReceipt=candidate.beginGPUFrame(epoch:candidateEpoch,now:14)!
    let evidence=V8RuntimeJournal.SceneEvidence(build:String(repeating:"a",count:40),session:candidate.session,
        epoch:candidateEpoch,tick:4,width:844,height:390,x:0,z:0,altitude:0,flying:false,
        resourcesReady:false,terrainReady:false,expectedMassing:500,encodedMassing:0,
        expectedStatic:600,encodedStatic:0,expectedTerrain:0,encodedTerrain:0,boroughVisible:0)
    let result=candidate.completeScene(candidateReceipt,evidence:evidence,issue:nil,now:14)
    precondition(result.accepted && !result.qualified)
    precondition(candidate.checkRenderStarvation(now:28.99)==nil)
    precondition(candidate.checkRenderStarvation(now:29) == .noDraw)
}
print("V15_RENDER_STARVATION PASS draw starvation, cancellation, completion, lifecycle, outstanding ownership and candidate proof separation")

do{
    let journal=V8RuntimeJournal()
    journal.transition(.streaming)
    let epoch=journal.scope()
    let stuck=journal.beginGPUFrame(epoch:epoch,now:1)!
    for t in 2...15{
        let other=journal.beginGPUFrame(epoch:epoch,now:Double(t))!
        precondition(journal.finishGPUFrame(other,now:Double(t),completedSuccessfully:t%2==0))
        precondition(!journal.checkGPUStall(now:Double(t)))
    }
    precondition(journal.checkGPUStall(now:16))
    precondition(journal.diagnosticSnapshot().firstFault?.detail.contains("receipt=\(stuck.id)")==true)
    precondition(journal.diagnosticSnapshot().gpuOutstanding==1)
    precondition(!journal.finishGPUFrame(stuck,now:17,completedSuccessfully:true))
    precondition(journal.diagnosticSnapshot().gpuOutstanding==0)
}
print("V15_GPU_RECEIPT_WATCHDOG PASS unrelated completions and cancellations cannot mask an older outstanding receipt")

do{
    let journal=V8RuntimeJournal()
    journal.transition(.streaming)
    let old=journal.scope()
    journal.setSurfacePaused(true,now:1)
    journal.setSurfacePaused(false,now:2)
    let current=journal.scope()
    precondition(!journal.acceptsReport(epoch:old,terminal:true))
    precondition(journal.acceptsReport(epoch:current,terminal:false))
    precondition(journal.scopedFailure("indoor command failed",epoch:current))
    precondition(!journal.acceptsReport(epoch:current,terminal:false))
    precondition(journal.acceptsReport(epoch:current,terminal:true))
    _=journal.beginRetirement()
    precondition(!journal.acceptsReport(epoch:current,terminal:true))
}
print("V15_TERMINAL_REPORT PASS exact failed epoch can report, ordinary and retired callbacks denied")


// Presentation callbacks are a separate source of evidence. Exercise
// exact receipt pairing, GPU-only gaps, recovery, bounded storage and
// lifecycle fences without simulating physical display output.
do{
    var health=V15PresentationHealth(epoch:5)
    precondition(health.snapshot.valid && health.snapshot.registered==0)
    precondition(!health.check(now:50))
    precondition(health.register(frame:1,now:1))
    precondition(!health.register(frame:1,now:1))
    precondition(health.observe(frame:1,time:1.01,now:1.02).accepted)
    health.complete(frame:1,success:true,now:1.03)
    precondition(health.snapshot.observed==1 && health.snapshot.successfulGPU==1 && health.snapshot.pending==0)
    precondition(!health.observe(frame:1,time:1.04,now:1.05).accepted)
    precondition(health.register(frame:2,now:2))
    health.complete(frame:2,success:true,now:2.01)
    precondition(health.observe(frame:2,time:2.02,now:2.03).accepted)
    precondition(health.snapshot.pending==0 && health.snapshot.valid)
    precondition(health.register(frame:3,now:3))
    precondition(!health.observe(frame:3,time:Double.nan,now:3.01).accepted)
    precondition(!health.observe(frame:3,time:4,now:3.01).accepted)
    precondition(!health.observe(frame:3,time:1,now:3.01).accepted)
    health.complete(frame:3,success:false,now:3.02)
    precondition(!health.observe(frame:3,time:3.03,now:3.04).accepted)
    precondition(health.snapshot.cancelled==1 && health.snapshot.observed==2)
    precondition(!health.check(now:3.1))
    for id in 4...40 {
        let time=3+Double(id-3)*0.4
        precondition(health.register(frame:UInt64(id),now:time))
        health.complete(frame:UInt64(id),success:true,now:time+0.01)
    }
    precondition(health.snapshot.completedSincePresentation==37)
    precondition(!health.check(now:18.09))
    precondition(health.check(now:18.11))
    precondition(health.snapshot.gapActive && health.snapshot.episodes==1)
    precondition(!health.check(now:18.2))
    // A very delayed old presentation is an observation, not a fresh recovery.
    let delayed=health.observe(frame:30,time:13.81,now:18.3)
    precondition(delayed.accepted && !delayed.recovered && health.snapshot.gapActive)
    precondition(health.register(frame:41,now:18.4))
    health.complete(frame:41,success:true,now:18.41)
    let fresh=health.observe(frame:41,time:18.42,now:18.43)
    precondition(fresh.accepted && fresh.recovered)
    precondition(!health.snapshot.gapActive && health.snapshot.recoveries==1 && health.snapshot.valid)
    precondition(!health.observe(frame:40,time:18,now:18.44).accepted)

    var bounded=V15PresentationHealth(epoch:8)
    for i in 1...512 {
        precondition(bounded.register(frame:UInt64(i),now:Double(i)))
        bounded.complete(frame:UInt64(i),success:true,now:Double(i))
    }
    precondition(bounded.snapshot.pending==64 && bounded.snapshot.evicted==448)
    precondition(!bounded.observe(frame:1,time:1,now:512).accepted)
    precondition(bounded.snapshot.valid)
    // Old completions with no recently successful GPU command cannot
    // independently label a presentation gap.
    precondition(!bounded.check(now:1000))
    precondition(!bounded.check(now:1030))
    print("V15_PRESENTATION_HEALTH_VALUE PASS exact callback identity, order, invalid/cancelled timestamps, bounded missing callbacks, GPU-only gap and timely recovery")
}

do{
    let journal=V8RuntimeJournal()
    journal.transition(.streaming)
    let epoch=journal.scope()
    let start=1.0
    let first=journal.beginGPUFrame(epoch:epoch,now:start)!
    precondition(journal.registerPresentationHealth(first,now:start))
    let evidence=V8RuntimeJournal.SceneEvidence(
        build:String(repeating:"a",count:40),session:journal.session,epoch:epoch,tick:1,
        width:844,height:390,x:12,z:34,altitude:0,flying:false,resourcesReady:true,
        terrainReady:true,expectedMassing:200,encodedMassing:200,expectedStatic:200,
        encodedStatic:200,expectedTerrain:0,encodedTerrain:0,boroughVisible:0)
    precondition(journal.completeScene(first,evidence:evidence,issue:nil,now:start+0.01).qualified)
    precondition(journal.observePresentationHealth(first,time:start+0.02,now:start+0.03).accepted)
    precondition(!journal.checkPresentationGap(now:start+0.1))
    for i in 1...30{
        let time=start+Double(i)*0.5
        let receipt=journal.beginGPUFrame(epoch:epoch,now:time)!
        precondition(journal.registerPresentationHealth(receipt,now:time))
        precondition(journal.finishGPUFrame(receipt,now:time+0.01,completedSuccessfully:true))
    }
    precondition(journal.checkPresentationGap(now:start+15.5))
    for i in 31...60{
        let time=start+Double(i)*0.5
        let receipt=journal.beginGPUFrame(epoch:epoch,now:time)!
        precondition(journal.registerPresentationHealth(receipt,now:time))
        precondition(journal.finishGPUFrame(receipt,now:time+0.01,completedSuccessfully:true))
    }
    precondition(!journal.presentationRecoveryEligible(now:start+30.49))
    precondition(journal.presentationRecoveryEligible(now:start+30.5))
    precondition(journal.presentationRecoveryEligible(now:start+31.5))
    let recoveryFrame=journal.beginGPUFrame(epoch:epoch,now:start+31.6)!
    precondition(journal.registerPresentationHealth(recoveryFrame,now:start+31.6))
    precondition(journal.finishGPUFrame(recoveryFrame,now:start+31.61,completedSuccessfully:true))
    precondition(journal.observePresentationHealth(recoveryFrame,time:start+31.62,now:start+31.63).recovered)
    precondition(!journal.presentationRecoveryEligible(now:start+31.7))
    print("V15_PRESENTATION_RECOVERY_GATE PASS first-gap deferred, two-window persistence, recent GPU completion, empty receipts and real callback recovery")
}

do{
    let journal=V8RuntimeJournal()
    journal.transition(.streaming)
    let epoch=journal.scope()
    let start=ProcessInfo.processInfo.systemUptime
    let receipt=journal.beginGPUFrame(epoch:epoch,now:start)!
    precondition(journal.registerStartupPresentation(receipt))
    precondition(journal.registerPresentationHealth(receipt,now:start))
    precondition(!journal.registerPresentationHealth(receipt,now:start))
    let startup=journal.completeLegacyScene(receipt,massing:500,triangles:500,issue:nil,resourcesReady:true,now:start)
    precondition(startup.accepted && startup.first)
    precondition(journal.diagnosticSnapshot().startupPresentation==nil)
    precondition(journal.observePresentationHealth(receipt,time:start+0.01,now:start+0.02).accepted)
    precondition(journal.observeStartupPresentation(receipt,time:start+0.01,now:start+0.02))
    precondition(journal.diagnosticSnapshot().startupPresentation?.scene=="urban")
    precondition(!journal.completeLegacyScene(receipt,massing:500,triangles:500,issue:nil,resourcesReady:true,now:start+0.03).accepted)
    precondition(!journal.checkPresentationGap(now:start+0.1))
    for i in 1...40{
        let time=start+Double(i)*0.4
        let r=journal.beginGPUFrame(epoch:epoch,now:time)!
        precondition(journal.registerPresentationHealth(r,now:time))
        precondition(journal.completeLegacyScene(r,massing:500,triangles:500,issue:nil,resourcesReady:true,now:time+0.01).accepted)
    }
    precondition(journal.checkPresentationGap(now:start+16.1))
    precondition(journal.currentPhase() == .running && journal.accepts(epoch))
    let gap=journal.diagnosticSnapshot()
    precondition(gap.presentationHealth?.gapActive==true && gap.presentationHealth?.episodes==1)
    precondition(gap.critical.contains{$0.kind=="presentationGap"})
    precondition(gap.firstFault==nil)
    let r=journal.beginGPUFrame(epoch:epoch,now:start+16.2)!
    precondition(journal.registerPresentationHealth(r,now:start+16.2))
    precondition(journal.observePresentationHealth(r,time:start+16.21,now:start+16.22).recovered)
    precondition(journal.completeLegacyScene(r,massing:500,triangles:500,issue:nil,resourcesReady:true,now:start+16.23).accepted)
    let recovered=journal.diagnosticSnapshot()
    precondition(recovered.presentationHealth?.recoveries==1)
    precondition(recovered.critical.contains{$0.kind=="presentationRecovered"})
    precondition(V15DiagnosticSegments.merge(gap,with:recovered).presentationHealth==recovered.presentationHealth)
    let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
    defer{try? FileManager.default.removeItem(at:folder)}
    try V15DiagnosticSegments.write(recovered,folder:folder)
    try V15DiagnosticSegments.write(gap,folder:folder)
    let latest=folder.appendingPathComponent(journal.session+".json")
    let persisted=try JSONDecoder().decode(V8RuntimeJournal.Diagnostics.self,from:Data(contentsOf:latest))
    precondition(persisted.presentationHealth==recovered.presentationHealth)
    journal.setSurfacePaused(true,now:start+17)
    journal.setSurfacePaused(false,now:start+18)
    let newEpoch=journal.scope()
    precondition(journal.diagnosticSnapshot().presentationHealth==nil)
    precondition(!journal.observePresentationHealth(r,time:start+19,now:start+19).accepted)
    precondition(!journal.checkPresentationGap(now:start+100))
    let resumed=journal.beginGPUFrame(epoch:newEpoch,now:start+101)!
    precondition(journal.registerPresentationHealth(resumed,now:start+101))
    precondition(journal.completeLegacyScene(resumed,massing:500,triangles:500,issue:nil,resourcesReady:true,now:start+101.01).accepted)
    precondition(journal.diagnosticSnapshot().presentationHealth?.epoch==newEpoch)
    var mismatched=journal.diagnosticSnapshot()
    mismatched.presentationHealth=recovered.presentationHealth
    var pending=[V8RuntimeJournal.Diagnostics]()
    V15DiagnosticSegments.enqueue(mismatched,into:&pending)
    precondition(pending.isEmpty)
    do{
        try V15DiagnosticSegments.write(mismatched,folder:folder)
        preconditionFailure("cross-epoch presentation health accepted")
    }catch{}
    precondition(!journal.checkPresentationGap(now:start+101.1))
    print("V15_PRESENTATION_HEALTH_JOURNAL PASS nonterminal gap, legacy actual startup pair, archive monotonicity and lifecycle fence")
}

do{
    // Unqualified legacy geometry and diagnostic-only terrain must not
    // create ordinary startup presentation proof, in either callback order.
    for reverse in [false,true]{
        let j=V8RuntimeJournal()
        j.transition(.streaming)
        let t=ProcessInfo.processInfo.systemUptime,e=j.scope()
        let bad=j.beginGPUFrame(epoch:e,now:t)!
        precondition(j.registerStartupPresentation(bad))
        if reverse{precondition(!j.observeStartupPresentation(bad,time:t,now:t))}
        precondition(j.completeLegacyScene(bad,massing:0,triangles:0,issue:nil,resourcesReady:false,now:t).accepted)
        if !reverse{precondition(!j.observeStartupPresentation(bad,time:t,now:t))}
        precondition(j.diagnosticSnapshot().startupPresentation==nil)
        precondition(j.diagnosticSnapshot().startupGPUCompletion==nil)
        let diagnostic=j.beginGPUFrame(epoch:e,now:t+1)!
        precondition(j.registerStartupPresentation(diagnostic))
        if reverse{precondition(!j.observeStartupPresentation(diagnostic,time:t+1,now:t+1))}
        precondition(j.completeLegacyScene(diagnostic,massing:0,triangles:0,issue:nil,resourcesReady:true,diagnosticTerrain:2000,now:t+1).first)
        if !reverse{precondition(!j.observeStartupPresentation(diagnostic,time:t+1,now:t+1))}
        precondition(j.diagnosticSnapshot().startupPresentation==nil)
        let good=j.beginGPUFrame(epoch:e,now:t+2)!
        precondition(j.registerStartupPresentation(good))
        if reverse{precondition(!j.observeStartupPresentation(good,time:t+2,now:t+2))}
        precondition(j.completeLegacyScene(good,massing:500,triangles:500,issue:nil,resourcesReady:true,now:t+2).accepted)
        if !reverse{precondition(j.observeStartupPresentation(good,time:t+2,now:t+2))}
        precondition(j.diagnosticSnapshot().startupPresentation?.receipt==good.id)
        let proof = j.diagnosticSnapshot()
        precondition(proof.startupGPUCompletion?.receipt==good.id)
        var projected = proof
        projected.startupGPUCompletion=nil
        projected.startupPresentation=nil
        precondition(V15DiagnosticSegments.merge(projected,with:proof).startupGPUCompletion==proof.startupGPUCompletion)
        let historical = try JSONDecoder().decode(V8RuntimeJournal.Diagnostics.self,from:JSONEncoder().encode(projected))
        precondition(historical.startupGPUCompletion==nil && historical.startupPresentation==nil)
    }
    print("V15_LEGACY_STARTUP_PRESENTATION PASS no proof for unqualified or diagnostic terrain, exact paired urban receipt in both callback orders")
}

do{
    let j=V8RuntimeJournal()
    j.transition(.streaming)
    let e=j.scope()
    precondition(j.expectSimulation(now:1))
    for i in 1...3{
        let now=Double(i)
        j.pulseSimulation(epoch:e,now:now)
        let r=j.beginGPUFrame(epoch:e,now:now)!
        precondition(j.registerPresentationHealth(r,now:now))
        precondition(j.completeScene(r,evidence:scene(e,mass:200,ground:200,session:j.session),issue:nil,now:now+0.01).qualified)
        if i<3{precondition(j.observePresentationHealth(r,time:now+0.02,now:now+0.03).accepted)}
        precondition(j.consumeRecoveryProgress(now:now+0.04,requiresDisplay:true)==(i==2))
        precondition(!j.consumeRecoveryProgress(now:now+0.05,requiresDisplay:true))
    }
    precondition(j.consumeRecoveryProgress(now:3.1,requiresDisplay:false))
    print("V15_RECOVERY_PROGRESS PASS")
}

do{
    let j=V8RuntimeJournal()
    j.transition(.streaming)
    let epoch=j.scope()
    precondition(j.expectSimulation(now:1))
    func frame(_ now:Double)->V8RuntimeJournal.GPUReceipt{
        let r=j.beginGPUFrame(epoch:epoch,now:now)!
        precondition(j.registerPresentationHealth(r,now:now))
        let evidence=scene(epoch,mass:240,ground:240,session:j.session)
        precondition(j.completeScene(r,evidence:evidence,issue:nil,now:now+0.01).qualified)
        return r
    }
    let first=frame(1)
    precondition(j.observePresentationHealth(first,time:1.02,now:1.03).accepted)
    // A first frame is still in the startup phase. Recovery progress only
    // counts once the owner has published a second running-world frame.
    precondition(!j.consumeRecoveryProgress(now:1.04,requiresDisplay:true))
    let second=frame(2)
    precondition(j.observePresentationHealth(second,time:2.02,now:2.03).accepted)
    precondition(j.consumeRecoveryProgress(now:2.04,requiresDisplay:true))
    precondition(!j.consumeRecoveryProgress(now:2.05,requiresDisplay:false))
    j.setSurfacePaused(true,now:3)
    precondition(j.consumeRecoveryProgress(now:3.1,requiresDisplay:false)==false)
    j.setSurfacePaused(false,now:4)
    precondition(j.consumeRecoveryProgress(now:4.1,requiresDisplay:false)==false)
    print("V15_RECOVERY_PROGRESS PASS exact scene advance, paired display receipt, duplicate rejection and lifecycle invalidation")
}


// Production health owner uses one atomic terminal decision, including the
// exact journal epoch. A secondary caller cannot consume a second fault.
do{
    let j=V8RuntimeJournal()
    j.transition(.streaming)
    let epoch=j.scope()
    precondition(j.expectSimulation(now:1))
    let outstanding=j.beginGPUFrame(epoch:epoch,now:1)!
    precondition(j.pollTerminalHealth(now:15.99)==nil)
    let first=j.pollTerminalHealth(now:16)
    precondition(first?.epoch==epoch && first?.domain == .gpu)
    precondition(j.currentPhase() == .failed)
    precondition(j.pollTerminalHealth(now:17)==nil)
    precondition(!j.checkSimulationStall(now:17))
    precondition(j.retirementStatus().gpuOutstanding==1)
    precondition(!j.finishGPUFrame(outstanding,now:18))
    precondition(j.retirementStatus().gpuOutstanding==0)
    precondition(j.acceptsReport(epoch:epoch,terminal:true))
    _=j.beginRetirement()
    precondition(!j.acceptsReport(epoch:epoch,terminal:true))
    precondition(j.pollTerminalHealth(now:19)==nil)
    print("V15_TERMINAL_HEALTH_OWNER PASS atomic priority, single consumption, real receipt ownership and retired report rejection")
}
do{
    let j=V8RuntimeJournal()
    j.transition(.streaming)
    let epoch=j.scope()
    precondition(j.expectSimulation(now:1))
    j.setSurfacePaused(true,now:2)
    precondition(j.pollTerminalHealth(now:99)==nil)
    j.setSurfacePaused(false,now:100)
    precondition(j.pollTerminalHealth(now:100)==nil)
    precondition(j.pollTerminalHealth(now:114.99)==nil)
    let fault=j.pollTerminalHealth(now:115)
    precondition(fault?.domain == .simulation && fault?.epoch==j.scope() && fault?.epoch != epoch)
    print("V15_TERMINAL_HEALTH_LIFECYCLE PASS paused exclusion and fresh epoch grace")
}

// A simple terminal no-draw/no-submission fault previously had no path to
// the existing bounded exact-checkpoint recovery, even with live simulation
// and no GPU or IO ownership remaining. Test both reasons and deny all
// ambiguous or stale proof cases without restarting a real application.
do{
    func candidate()->(V8RuntimeJournal,UInt64){
        let j=V8RuntimeJournal()
        j.transition(.streaming)
        let e=j.scope()
        precondition(j.expectSimulation(now:1))
        let r=j.beginGPUFrame(epoch:e,now:1)!
        precondition(j.completeScene(r,evidence:scene(e,mass:200,ground:200,session:j.session),
                                     issue:nil,now:1).qualified)
        return (j,e)
    }
    for drawing in [false,true]{
        let (j,e)=candidate()
        for t in 2...15{
            j.pulseSimulation(epoch:e,now:Double(t))
            if drawing{
                j.noteDrawEntry(epoch:e,now:Double(t))
                let attempt=j.beginGPUFrame(epoch:e,now:Double(t))!
                precondition(j.finishGPUFrame(attempt,now:Double(t)))
            }
            precondition(j.pollTerminalHealth(now:Double(t))==nil)
        }
        let fault=j.pollTerminalHealth(now:16)!
        precondition(fault.domain == (drawing ? .noSubmission:.noDraw))
        precondition(j.terminalRecoveryFault()==fault && j.eligibleForRecovery())
        let fence=j.starvationRecoveryFence()!
        precondition(fence.epoch==e && fence.sceneFrame==1 && fence.sceneTick==42)
        precondition(fence.accepts(epoch:e,frame:1,tick:42))
        precondition(!fence.accepts(epoch:e+1,frame:1,tick:42))
        precondition(!fence.accepts(epoch:e,frame:0,tick:42))
        precondition(!fence.accepts(epoch:e,frame:2,tick:42))
        precondition(!fence.accepts(epoch:e,frame:1,tick:43))
        precondition(j.pollTerminalHealth(now:17)==nil)
        precondition(j.retirementStatus().gpuOutstanding==0)
        precondition(j.beginGPUFrame(epoch:e,now:17)==nil)
        // Modal lifecycle invalidates the typed receipt, not just the
        // renderer. Closing the modal cannot resurrect an old restart.
        j.setSurfacePaused(true,now:18)
        precondition(j.terminalRecoveryFault()==nil && j.starvationRecoveryFence()==nil)
        j.setSurfacePaused(false,now:19)
        precondition(!j.eligibleForRecovery())
    }
    let boundary=V8RuntimeJournal.RenderRecoveryFence(epoch:8,sceneFrame:120,sceneTick:1000)
    precondition(boundary.accepts(epoch:8,frame:119,tick:700))
    precondition(!boundary.accepts(epoch:8,frame:119,tick:699))
    precondition(!boundary.accepts(epoch:8,frame:121,tick:1000))

    let (stale,e)=candidate()
    stale.pulseSimulation(epoch:e,now:10)
    precondition(stale.pollTerminalHealth(now:16)?.domain == .noDraw)
    precondition(stale.terminalRecoveryFault()==nil)
    let (sim,_)=candidate()
    precondition(sim.pollTerminalHealth(now:16)?.domain == .simulation)
    precondition(!sim.eligibleForRecovery())
    let (gpu,g)=candidate()
    gpu.pulseSimulation(epoch:g,now:15)
    let pending=gpu.beginGPUFrame(epoch:g,now:2)!
    precondition(gpu.pollTerminalHealth(now:16)==nil)
    precondition(gpu.pollTerminalHealth(now:17)?.domain == .gpu)
    precondition(!gpu.eligibleForRecovery())
    precondition(!gpu.finishGPUFrame(pending,now:18))
    precondition(!gpu.eligibleForRecovery())

    let (oldVisual,v)=candidate()
    oldVisual.pulseSimulation(epoch:v,now:15)
    let unqualified=oldVisual.beginGPUFrame(epoch:v,now:16)!
    precondition(!oldVisual.completeScene(unqualified,evidence:scene(v,ready:false,session:oldVisual.session),
                                         issue:nil,now:16).qualified)
    oldVisual.pulseSimulation(epoch:v,now:30)
    precondition(oldVisual.pollTerminalHealth(now:31)?.domain == .noDraw)
    precondition(!oldVisual.eligibleForRecovery(),"old qualified scene is not a current restore boundary")

    let (io,i)=candidate()
    io.pulseSimulation(epoch:i,now:15)
    let token=io.resources.reserveIO(bytes:32,now:15)!
    precondition(io.pollTerminalHealth(now:16)?.domain == .noDraw)
    precondition(!io.eligibleForRecovery(),"unfinished streaming ownership cannot be treated as drained")
    io.resources.finishIO(token);io.resources.releaseIO(token)
    precondition(!io.eligibleForRecovery(),"a later IO callback cannot upgrade terminal proof")

    let legacy=V8RuntimeJournal()
    legacy.transition(.streaming)
    let l=legacy.scope()
    precondition(legacy.expectSimulation(now:1))
    let oldFrame=legacy.beginGPUFrame(epoch:l,now:1)!
    precondition(legacy.finishGPUFrame(oldFrame,now:1,completedSuccessfully:true))
    precondition(legacy.completed(massing:500,triangles:500,issue:nil,scope:l))
    legacy.pulseSimulation(epoch:l,now:15)
    precondition(legacy.pollTerminalHealth(now:16)?.domain == .noDraw)
    precondition(!legacy.eligibleForRecovery(),"legacy counters are not candidate scene proof")

    let (retired,r)=candidate()
    retired.pulseSimulation(epoch:r,now:15)
    precondition(retired.pollTerminalHealth(now:16)?.domain == .noDraw)
    precondition(retired.eligibleForRecovery())
    _=retired.beginRetirement()
    precondition(!retired.eligibleForRecovery() && retired.starvationRecoveryFence()==nil)

    print("V15_RENDER_STARVATION_RECOVERY PASS typed=true exactCheckpoint=true freshSimulation=true lifecycleFenced=true gpuAndSimulationExcluded=true")
}
