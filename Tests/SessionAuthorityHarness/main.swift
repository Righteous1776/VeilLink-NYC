import Foundation
typealias S=NYCRuntimeSupervisor
@MainActor final class MockHost:NYCSessionHost{
 var enabled=false;var releases=0;var stops=0;var detached=0
 func setInput(_ x:Bool){enabled=x}
 func releaseInputs(){releases+=1}
 func stopGPU(){stops+=1}
 func detach(){detached+=1}
}
func check(_ x:Bool,_ name:String){precondition(x,name);print("PASS",name)}
@main struct Harness{
 @MainActor static func main(){
    let world=NYCCheckpointV2Store.World(worldSchema:"nyc",worldAssetHash:String(repeating:"a",count:64),engineVersion:"187")
    var t:Double=0;var hosts:[MockHost]=[];var backends:[S.Backend?]=[]
    let a=NYCSessionAuthority(world:world,now:{t},factory:{_,backend in let h=MockHost();hosts.append(h);backends.append(backend);return h})
    func frame(_ n:UInt64,rev:UInt64=1)->S.Frame{
       .init(viewportRevision:rev,width:844,height:390,backend:.webgl2,quality:.original,submitted:n,completed:n,completion:.gpuCompleted,visual:.verified,sampleID:"sample-\(n)")
    }
    func startWarm(){
      a.preflightSucceeded(hostID:a.hostID!,scope:a.scope,backend:.webgl2)
      a.resourcesReady(hostID:a.hostID!,scope:a.scope)
      a.viewportChanged(hostID:a.hostID!,scope:a.scope,revision:1,width:844,height:390)
    }
    a.launch();startWarm()
    check(a.state == .warming && !a.acceptsInput && hosts.count==1,"REC01 host starts with input locked")
    let first=a.issueProbe()!
    check(a.issueProbe()==nil,"REC02 one outstanding token")
    a.acceptFrame(request:first,frame:frame(1))
    check(a.state == .proving && !a.acceptsInput,"IN01 first frame does not unlock")
    for n in 2...4 { t+=4;let r=a.issueProbe()!;a.acceptFrame(request:r,frame:frame(UInt64(n))) }
    check(a.state == .proving && !a.acceptsInput,"REC03 cannot unlock without native checkpoint")
    let r=a.issueProbe()!
    let entity=NYCPlayerCheckpoint.Entity(x:1,y:2,z:3,heading:4)
    let entities=Dictionary(uniqueKeysWithValues:["person","car","cyclist","helicopter"].map{($0,entity)})
    let snapshot=NYCCheckpointV2Store.Snapshot(sessionID:a.scope.sessionID,snapshotTick:5,capturedFrameID:5,wallTime:1,activeMode:"car",entities:entities,cameraPreset:nil,timeOfDay:nil,simulationSeed:nil,simulationClock:nil)
    // Synthetic receipt fixture tests the consumer; A03 separately tests
    // real file persistence. This is NOT a real save or device proof.
    let record=NYCCheckpointV2Store.Record(schemaVersion:2,world:world,nativeSequence:1,snapshot:snapshot,migrationSource:nil)
    t+=4;a.acceptFrame(request:r,frame:frame(5),receipt:.init(request:first,record:record))
    check(a.state == .proving && !a.acceptsInput,"REC02 stale checkpoint receipt cannot authorize input")
    let freshReceiptProbe=a.issueProbe()!
    t+=4;a.acceptFrame(request:freshReceiptProbe,frame:frame(6),receipt:.init(request:freshReceiptProbe,record:record))
    check(a.state == .proving && !a.acceptsInput,"REC03 mismatched completed frame checkpoint rejected")
    let finalProbe=a.issueProbe()!
    let freshSnapshot=NYCCheckpointV2Store.Snapshot(sessionID:a.scope.sessionID,snapshotTick:7,capturedFrameID:7,wallTime:1,activeMode:"car",entities:entities,cameraPreset:nil,timeOfDay:nil,simulationSeed:nil,simulationClock:nil)
    let freshRecord=NYCCheckpointV2Store.Record(schemaVersion:2,world:world,nativeSequence:2,snapshot:freshSnapshot,migrationSource:nil)
    t+=4;a.acceptFrame(request:finalProbe,frame:frame(7),receipt:.init(request:finalProbe,record:freshRecord))
    check(a.state == .running && a.acceptsInput && hosts[0].enabled,"IN01 input enabled only after correlated proof")
    let late=a.issueProbe()!,oldID=a.hostID!,oldScope=a.scope
    a.fault(hostID:oldID,scope:oldScope,reason:"js-hang")
    check(a.state == .failed && !a.acceptsInput && a.hostID==nil && hosts[0].detached==1,"REC01 fault retires old host without waiting")
    check(hosts[0].releases>0 && hosts[0].stops>0 && !hosts[0].enabled,"IN01 fault clears input and stops submission")
    a.fault(hostID:oldID,scope:oldScope,reason:"repeat")
    check(a.recoveryRequests==1 && a.supervisor.firstFault=="js-hang","REC04 duplicate fault coalesced")
    check(hosts[0].detached==1 && a.detachCount==1,"REC02 retired host cannot be detached twice by duplicate fault")
    check(a.userRetry() && hosts.count==2 && a.hostID != oldID && backends[1] == .webgl2,"REC03 explicit same-backend fresh host")
    a.acceptFrame(request:late,frame:frame(999))
    check(a.state == .preflight && !a.acceptsInput,"REC02 old callback discarded")
    startWarm();let activeID=a.hostID!
    a.fault(hostID:activeID,scope:a.scope,reason:"again")
    check(!a.userRetry(),"REC04 retry cooldown")
    t+=5;check(a.userRetry() && hosts.count==3,"REC04 second bounded retry")
    a.fault(hostID:a.hostID!,scope:a.scope,reason:"third")
    t+=5;check(!a.userRetry() && a.state == .failed && hosts.count==3,"REC04 retry budget exhausted")
    // Lifecycle retirement is different from fault recovery. Duplicate
    // inactive/active events cannot create extra WebViews or consume retry budget.
    var lifecycleHosts:[MockHost]=[]
    let lifecycle=NYCSessionAuthority(world:world,now:{t},factory:{_,_ in let h=MockHost();lifecycleHosts.append(h);return h})
    lifecycle.launch()
    let priorID=lifecycle.hostID!,priorScope=lifecycle.scope
    lifecycle.preflightSucceeded(hostID:priorID,scope:priorScope,backend:.webgl2)
    lifecycle.inactive();lifecycle.inactive()
    check(lifecycle.state == .suspended && lifecycle.hostID==nil && lifecycleHosts[0].detached==1,"LC08 suspend retires booting host immediately")
    lifecycle.preflightSucceeded(hostID:priorID,scope:priorScope,backend:.webgl2)
    check(lifecycle.state == .suspended,"LC09 old boot callbacks rejected")
    lifecycle.activeRebuild();lifecycle.activeRebuild()
    check(lifecycle.state == .preflight && lifecycleHosts.count==2 && lifecycle.faultCount==0 && lifecycle.recoveryRequests==0,"LC10 native foreground creates exactly one fresh host without false fault")
    check(lifecycle.scope.generation==priorScope.generation+1 && lifecycle.hostID != priorID,"LC11 fresh generation replaces retired host")
    a.exit();check(a.state == .terminated && a.detachCount==3,"IN01 terminal exit")
    a.exit();check(a.state == .terminated && a.detachCount==3 && hosts.allSatisfy{$0.detached==1},"IN01 duplicate exit has no host side effects")
 }
}
