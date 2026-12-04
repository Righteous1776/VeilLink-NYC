import Foundation
typealias S = NYCRuntimeSupervisor
func check(_ value: @autoclosure () -> Bool, _ label: String) {
    precondition(value(), label); print("PASS", label)
}
func frame(_ n: UInt64 = 1, rev: UInt64 = 1, quality: S.Quality = .original,
           visual: S.Visual = .verified, completion: S.Completion = .gpuCompleted,
           backend: S.Backend = .webgl2) -> S.Frame {
    .init(viewportRevision: rev,width:844,height:390,backend:backend,quality:quality,
          submitted:n,completed:completion == .gpuCompleted ? n : nil,completion:completion,
          visual:visual,sampleID:visual == .verified ? "sample-\(n)" : nil)
}
func send(_ s: inout S, _ e: S.Event) -> [S.Command] { s.reduce(e,scope:s.scope) }
func warm() -> S {
    var s=S(); _=send(&s,.launch); _=send(&s,.preflightOK); _=send(&s,.resourcesReady); return s
}
func proof(_ token: UInt64,_ n: UInt64,_ ms: UInt64,rev: UInt64=1,save: Bool=false,
           visual:S.Visual = .verified,quality:S.Quality = .original,backend:S.Backend = .webgl2) -> S.Event {
    .proofSample(.init(requestToken:token,frame:frame(n,rev:rev,quality:quality,visual:visual,backend:backend),
                        activeMilliseconds:ms,checkpointSequence:save ? 1 : nil,checkpointFrame:save ? n : nil))
}
func proven() -> S {
    var s=warm(); _=send(&s,.firstFrameVerified(frame()))
    _=send(&s,proof(1,2,0));_=send(&s,proof(2,3,4000));_=send(&s,proof(3,4,8000,save:true))
    return s
}
var s=S()
check(s.state == .cold && !s.inputEnabled,"SM01 initial state")
check(send(&s,.resourcesReady).isEmpty && s.state == .cold,"SM01 disallowed cold transition")
check(send(&s,.launch).map(\.effect) == [.input(false),.preflight],"SM01 launch effect")
check(send(&s,.preflightOK).map(\.effect) == [.boot] && s.state == .booting,"SM01 preflight")
check(send(&s,.resourcesReady).map(\.effect) == [.warm] && s.state == .warming,"SM01 warming")
check(send(&s,.firstFrameVerified(frame(visual:.unverified))).isEmpty,"SM03 reject unverified visual")
check(send(&s,.firstFrameVerified(frame(completion:.submittedOnly))).isEmpty,"SM03 reject submitted-only")
check(send(&s,.firstFrameVerified(frame(quality:.compatibilityDirect))).isEmpty,"SM03 reject compatibility as original")
let old=s.scope
check(s.reduce(.firstFrameVerified(frame()),scope:old,origin:.observation).isEmpty,"SM02 JS cannot authorize readiness")
check(send(&s,.firstFrameVerified(frame())).map(\.effect) == [.input(false),.prove,.monitor] && !s.inputEnabled && s.state == .proving,"SM03 first frame remains proving")
check(send(&s,.firstFrameVerified(frame())).isEmpty,"SM02 duplicate first frame")
_=send(&s,proof(1,2,1000))
_=send(&s,proof(1,99,2000,save:true));check(s.proofCount==1,"SM02 duplicate token")
_=send(&s,proof(2,3,4000,rev:2));check(s.proofCount==1,"SM02 stale viewport")
_=send(&s,proof(2,3,4000,backend:.webgpu));check(s.proofCount==1,"SM03 wrong backend")
_=send(&s,proof(2,3,4000,visual:.suspect));check(s.proofCount==1,"SM03 suspect visual")
_=send(&s,proof(2,2,4000));check(s.proofCount==1,"SM03 nonadvancing frame")
_=send(&s,proof(2,3,4000));_=send(&s,proof(3,4,9000));check(!s.inputEnabled && s.proofCount==3,"SM03 no checkpoint cannot unlock")
check(send(&s,proof(4,5,10000,save:true)).map(\.effect)==[.input(true),.monitor] && s.state == .running && s.inputEnabled,"SM04 sustained proof unlocks once")
check(send(&s,proof(5,6,11000,save:true)).isEmpty,"SM04 running duplicate proof ignored")
check(send(&s,.maintenanceBegin).map(\.effect)==[.input(false),.releaseInputs,.invalidateProbes] && !s.inputEnabled,"SM01 maintenance locks")
check(send(&s,.maintenanceComplete).map(\.effect)==[.prove,.monitor] && s.state == .proving,"SM01 maintenance requires proof")
let beforeSuspend=s.scope
_=send(&s,.nativeInactive)
check(s.state == .suspended && !s.inputEnabled && s.scope.epoch==beforeSuspend.epoch+1,"SM02 suspend invalidates epoch")
check(s.reduce(.nativeActive,scope:beforeSuspend).isEmpty,"SM02 stale lifecycle ignored")
_=send(&s,.nativeActive);check(s.state == .resuming && s.scope.epoch==beforeSuspend.epoch+2,"SM01 resume")
_=send(&s,.resourcesRevalidated(frame(10,rev:2)));check(s.state == .proving && !s.inputEnabled,"SM01 resume re-proves")
check(s.reduce(.classifiedFault("stale"),scope:old).isEmpty,"SM02 old epoch fault ignored")
let faultScope=s.scope
let fault=send(&s,.classifiedFault("device-lost"))
check(s.state == .recovering && s.scope.generation==faultScope.generation+1 && !s.inputEnabled && fault.contains(where:{$0.effect == .detachHost}),"SM04 failure invalidates old generation")
check(fault.allSatisfy{$0.scope==s.scope},"SM02 effect scope")
check(s.reduce(.classifiedFault("old duplicate"),scope:faultScope).isEmpty && s.firstFault=="device-lost","SM02 preserve original fault")
check(send(&s,.classifiedFault("duplicate")).isEmpty,"SM04 coalesce repeated fault")
_=send(&s,.budgetExhausted);check(s.state == .failed && !s.inputEnabled,"SM04 budget exhaustion")
let failedScope=s.scope;_=send(&s,.authorizedRetry);check(s.state == .recovering && s.scope.generation==failedScope.generation+1,"SM01 explicit retry")
_=send(&s,.newGenerationCreated);check(s.state == .preflight && !s.inputEnabled,"SM01 rebuilt preflight")
_=send(&s,.exitRequested);check(s.state == .terminating && !s.inputEnabled,"SM04 exit freezes")
_=send(&s,.cleanupDeadlineOrComplete);check(s.state == .terminated && send(&s,.launch).isEmpty,"SM04 terminated cannot relaunch")
var interrupted=warm();_=send(&interrupted,.nativeInactive);_=send(&interrupted,.nativeActive)
check(send(&interrupted,.resourcesRevalidated(frame())).isEmpty && interrupted.state == .resuming,"SM01 incomplete startup cannot bypass warming")
_=send(&interrupted,.rebuildRequired);check(interrupted.state == .recovering,"SM01 interrupted startup rebuild")
var fast=warm();_=send(&fast,.firstFrameVerified(frame()))
_=send(&fast,proof(1,2,100));_=send(&fast,proof(2,3,200));_=send(&fast,proof(3,4,300,save:true));check(!fast.inputEnabled,"SM03 three rapid heartbeats not enough")
var exit=proven();let out=send(&exit,.exitRequested);check(!exit.inputEnabled && out.contains(where:{$0.effect == .releaseInputs}),"SM04 running exit releases input")
var foreign=proven();let wrong=S.Scope(sessionID:UUID(),generation:foreign.scope.generation,epoch:foreign.scope.epoch)
check(foreign.reduce(.exitRequested,scope:wrong).isEmpty && foreign.state == .running,"SM02 foreign session ignored")
