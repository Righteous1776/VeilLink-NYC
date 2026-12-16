import Foundation
func check(_ b:@autoclosure ()->Bool,_ msg:String){if !b(){fatalError(msg)}}
var f=V10FramePolicy()
for _ in 0..<119 {f.observe(cpu:9,gpu:11,thermal:0,pressure:0,canPromote:true)}
check(f.fps==30,"promotion hysteresis")
f.observe(cpu:9,gpu:11,thermal:0,pressure:0,canPromote:true)
check(f.fps==60,"promote to 60")
for _ in 0..<11 {f.observe(cpu:18,gpu:20,thermal:0,pressure:0,canPromote:true)}
check(f.fps==60,"transient load")
f.observe(cpu:18,gpu:20,thermal:0,pressure:0,canPromote:true)
check(f.fps==30,"sustained load")
for _ in 0..<120 {f.observe(cpu:8,gpu:10,thermal:0,pressure:0,canPromote:true)}
f.observe(cpu:8,gpu:10,thermal:2,pressure:0,canPromote:true)
check(f.fps==30,"thermal fallback")
let g=V10FrameGovernor();g.submit();g.skip();g.complete(cpu:4,gpu:6,thermal:0,pressure:0,canPromote:true)
check(g.snapshot().submitted==1 && g.snapshot().completed==1 && g.snapshot().backpressure==1,"actual counters")
var m=V10MemoryPolicy()
let mib:UInt64=1048576
check(!m.update(now:0,headroom:1000*mib,physical:6144*mib,pressure:0,allowExpansion:true),"initial standard")
check(m.update(now:5,headroom:1000*mib,physical:6144*mib,pressure:0,allowExpansion:true),"expansion")
check(m.update(now:6,headroom:500*mib,physical:6144*mib,pressure:0,allowExpansion:true),"hysteresis")
check(!m.update(now:7,headroom:300*mib,physical:6144*mib,pressure:0,allowExpansion:true),"low memory")
check(!m.update(now:20,headroom:1000*mib,physical:4096*mib,pressure:0,allowExpansion:true),"smaller device")
check(!m.update(now:21,headroom:0,physical:6144*mib,pressure:0,allowExpansion:true),"unknown headroom")
print("V10 A15 governor harness PASS")

var missing=V10FramePolicy()
for _ in 0..<119 {missing.observe(cpu:8,gpu:10,thermal:0,pressure:0,canPromote:true)}
missing.observe(cpu:8,gpu:-1,thermal:0,pressure:0,canPromote:true)
missing.observe(cpu:8,gpu:10,thermal:0,pressure:0,canPromote:true)
check(missing.fps==30,"invalid GPU sample breaks continuous promotion streak")
for _ in 0..<119 {missing.observe(cpu:8,gpu:10,thermal:0,pressure:0,canPromote:true)}
check(missing.fps==60,"fresh timing window qualifies")
print("V13 A15 timing evidence regression PASS")

let constrained=V10FrameGovernor()
constrained.setDeviceCapabilities(V15DeviceCapabilities(displayMaximumFPS:60,physicalMemory:6*1024*1024*1024,maximumBufferBytes:256*1024*1024,apple6OrLater:true,apple7OrLater:true))
let normal=constrained.applyConstraints(canPromote:true,thermal:0,pressure:0,lowPower:false)
for _ in 0..<120{constrained.complete(cpu:8,gpu:10,thermal:0,pressure:0,canPromote:true,generation:normal.generation)}
check(constrained.snapshot().targetFPS==30 && constrained.snapshot().adaptiveFPS==60,"effective request changes only on render application")
check(constrained.applyConstraints(canPromote:true,thermal:0,pressure:0,lowPower:false).fps==60,"normal promotion")
let low=constrained.applyConstraints(canPromote:true,thermal:0,pressure:0,lowPower:true)
check(low.fps==30 && low.generation != normal.generation,"immediate low power cap")
for _ in 0..<130{constrained.complete(cpu:8,gpu:10,thermal:0,pressure:0,canPromote:true,generation:normal.generation)}
check(constrained.snapshot().adaptiveFPS==30,"stale completion cannot promote")
let resumed=constrained.applyConstraints(canPromote:true,thermal:0,pressure:0,lowPower:false)
for _ in 0..<119{constrained.complete(cpu:8,gpu:10,thermal:0,pressure:0,canPromote:true,generation:resumed.generation)}
check(constrained.applyConstraints(canPromote:true,thermal:0,pressure:0,lowPower:false).fps==30,"fresh recovery hysteresis")
constrained.complete(cpu:8,gpu:10,thermal:0,pressure:0,canPromote:true,generation:resumed.generation)
check(constrained.applyConstraints(canPromote:true,thermal:0,pressure:0,lowPower:false).fps==60,"recovery promotion")
check(constrained.applyConstraints(canPromote:true,thermal:2,pressure:0,lowPower:false).fps==30,"immediate serious thermal cap")
check(constrained.applyConstraints(canPromote:true,thermal:0,pressure:1,lowPower:false).fps==30,"pressure cap")
constrained.resetCadence()
check(constrained.snapshot().targetFPS==30,"lifecycle reset")
print("V13 PERF10 10C01 effective cadence, power/thermal caps and generation hysteresis PASS")

var profilePolicy=V13LoadPolicy()
var config=V13PerformanceSettings()
let ample:UInt64=900*1048576
check(profilePolicy.decide(now:0,thermal:0,pressure:0,headroom:ample,lowPower:false,settings:config).ceiling==60,"auto")
check(profilePolicy.decide(now:1,thermal:1,pressure:0,headroom:ample,lowPower:false,settings:config).ceiling==60,"brief fair")
check(profilePolicy.decide(now:16,thermal:1,pressure:0,headroom:ample,lowPower:false,settings:config).ceiling==30,"sustained fair")
check(profilePolicy.decide(now:17,thermal:2,pressure:0,headroom:ample,lowPower:false,settings:config).admissions==2,"serious admission cap")
check(profilePolicy.decide(now:31,thermal:0,pressure:0,headroom:ample,lowPower:false,settings:config).ceiling==30,"thermal hold")
check(profilePolicy.decide(now:32,thermal:0,pressure:0,headroom:ample,lowPower:false,settings:config).ceiling==60,"thermal recovery")
check(!profilePolicy.decide(now:33,thermal:0,pressure:0,headroom:200*1048576,lowPower:false,settings:config).expansion,"memory safety")
config.profile = .endurance
check(profilePolicy.decide(now:34,thermal:0,pressure:0,headroom:ample,lowPower:false,settings:config).ceiling==30,"endurance")
config.profile = .custom;config.customFPS=60;config.customAdmissions=3;config.customExpansion=true
check(profilePolicy.decide(now:35,thermal:0,pressure:0,headroom:ample,lowPower:false,settings:config).admissions==3,"custom slots")
check(profilePolicy.decide(now:36,thermal:3,pressure:0,headroom:ample,lowPower:false,settings:config).ceiling==30,"custom cannot override safety")
let data=try JSONEncoder().encode(config)
check(V13PerformanceSettings.decode(data)==config,"settings round trip")
config.customAdmissions=99
let invalid=try JSONEncoder().encode(config)
check(V13PerformanceSettings.decode(invalid)==V13PerformanceSettings(),"invalid settings fallback")
print("V13 PERF10 C-G profile, thermal hold, admission limits and settings validation PASS")

var visual=V13PerformanceSettings()
visual.profile = .custom;visual.customRenderScale=85;visual.customShadowSize=1024
check(visual.valid && visual.renderScale==85 && visual.shadowSize==1024,"explicit custom quality")
visual.profile = .auto
check(visual.renderScale==100 && visual.shadowSize==2048,"default fidelity unaffected")
visual.profile = .performance
check(visual.promotionFrames==90 && visual.renderScale==100,"performance profile")
visual.profile = .balanced
check(visual.promotionFrames==180 && visual.shadowSize==2048,"balanced profile")
let deferred=V10FrameGovernor()
deferred.setDeviceCapabilities(V15DeviceCapabilities(displayMaximumFPS:60,physicalMemory:6*1024*1024*1024,maximumBufferBytes:256*1024*1024,apple6OrLater:true,apple7OrLater:true))
let old=deferred.applyConstraints(canPromote:true,thermal:0,pressure:0,lowPower:false)
deferred.deferFrame();deferred.skipRetryTick()
for _ in 0..<130{deferred.complete(cpu:1,gpu:1,thermal:0,pressure:0,canPromote:true,generation:old.generation)}
check(deferred.snapshot().adaptiveFPS==30 && deferred.snapshot().deferredFrames==1 && deferred.snapshot().retrySkippedTicks==1,"deferred frame invalidates evidence")
print("V13 PERF10 quality opt-in, profile differentiation and render deferral PASS")

var skipped=V10FramePolicy()
for _ in 0..<119{skipped.observe(cpu:8,gpu:10,thermal:0,pressure:0,canPromote:true)}
skipped.noteBackpressure()
skipped.observe(cpu:8,gpu:10,thermal:0,pressure:0,canPromote:true)
check(skipped.fps==30,"skipped submission breaks promotion streak")
for _ in 0..<119{skipped.observe(cpu:8,gpu:10,thermal:0,pressure:0,canPromote:true)}
check(skipped.fps==60,"fresh uninterrupted promotion")
for _ in 0..<3{skipped.noteBackpressure()}
check(skipped.fps==60,"transient backpressure tolerated")
skipped.noteBackpressure()
check(skipped.fps==30,"repeated submission skips demote")
print("V15 backpressure cadence regression PASS")

var alternating=V10FramePolicy()
for _ in 0..<120{alternating.observe(cpu:8,gpu:10,thermal:0,pressure:0,canPromote:true)}
for _ in 0..<20{
    alternating.noteBackpressure()
    for _ in 0..<5{alternating.observe(cpu:8,gpu:10,thermal:0,pressure:0,canPromote:true)}
}
check(alternating.fps==60,"isolated skips with recovery do not oscillate")
for _ in 0..<6{
    alternating.noteBackpressure()
    alternating.observe(cpu:8,gpu:10,thermal:0,pressure:0,canPromote:true)
}
check(alternating.fps==30,"alternating sustained backpressure demotes")
print("V15 intermittent backpressure debt PASS")


// Capability matrix: device facts constrain cadence without changing fidelity.
func caps(_ hz:Int,_ ram:UInt64=6144*mib,_ buffer:UInt64=256*mib,
          _ a6:Bool=true,_ a7:Bool=true)->V15DeviceCapabilities{
    .init(displayMaximumFPS:hz,physicalMemory:ram,maximumBufferBytes:buffer,
          apple6OrLater:a6,apple7OrLater:a7)
}
let hardware=V10FrameGovernor()
let baseline=hardware.settings()
let modern=caps(120)
check(modern.valid && modern.displaySupports120 && modern.qualifiedCadenceCeiling==60,
      "high-refresh capability does not imply qualified 120 Hz")
hardware.setDeviceCapabilities(modern)
let first=hardware.applyConstraints(canPromote:true,thermal:0,pressure:0,lowPower:false)
for _ in 0..<120{
    hardware.complete(cpu:8,gpu:10,thermal:0,pressure:0,canPromote:true,generation:first.generation)
}
check(hardware.applyConstraints(canPromote:true,thermal:0,pressure:0,lowPower:false).fps==60,
      "supported high-refresh display qualifies existing 60 Hz policy")
hardware.setDeviceCapabilities(modern)
check(hardware.applyConstraints(canPromote:true,thermal:0,pressure:0,lowPower:false).generation==first.generation,
      "identical facts must not reset cadence on every view update")
hardware.setDeviceCapabilities(caps(30))
let slow=hardware.applyConstraints(canPromote:true,thermal:0,pressure:0,lowPower:false)
check(slow.fps==30 && slow.generation != first.generation,"display changes invalidate old evidence")
for _ in 0..<180{
    hardware.complete(cpu:1,gpu:1,thermal:0,pressure:0,canPromote:true,generation:first.generation)
    hardware.complete(cpu:1,gpu:1,thermal:0,pressure:0,canPromote:true,generation:slow.generation)
}
check(hardware.snapshot().adaptiveFPS==30 && hardware.snapshot().limitReason=="displayCapability",
      "30 Hz display cannot promote using stale or new samples")
hardware.setDeviceCapabilities(caps(60))
let again=hardware.applyConstraints(canPromote:true,thermal:0,pressure:0,lowPower:false)
for _ in 0..<119{
    hardware.complete(cpu:8,gpu:10,thermal:0,pressure:0,canPromote:true,generation:again.generation)
}
check(hardware.applyConstraints(canPromote:true,thermal:0,pressure:0,lowPower:false).fps==30,
      "new display requires fresh hysteresis")
hardware.complete(cpu:8,gpu:10,thermal:0,pressure:0,canPromote:true,generation:again.generation)
check(hardware.applyConstraints(canPromote:true,thermal:0,pressure:0,lowPower:false).fps==60,"new display qualifies")
hardware.deferFrame()
check(hardware.snapshot().targetFPS==30,"deferred frame resets effective request evidence")
hardware.setDeviceCapabilities(caps(0))
check(!hardware.capabilities()!.valid && hardware.applyConstraints(canPromote:true,thermal:0,pressure:0,lowPower:false).fps==30,
      "invalid display facts fail closed")
check(!caps(60,4096*mib).permitsExpandedCache && caps(60,6144*mib).permitsExpandedCache,
      "physical memory only permits cache expansion; runtime headroom still required")
check(!caps(60,6144*mib,0).valid && !caps(60,6144*mib,256*mib,false,true).valid,
      "contradictory hardware facts rejected")
check(hardware.settings()==baseline && baseline.renderScale==100 && baseline.shadowSize==2048,
      "all hardware transitions preserve user quality")
let snapshotData=try JSONEncoder().encode(hardware.snapshot())
let snapshotRoundTrip=try JSONDecoder().decode(V10FrameGovernor.Snapshot.self,from:snapshotData)
check(snapshotRoundTrip.deviceCapabilities==hardware.capabilities(),"hardware facts export")
var legacyJSON=try JSONSerialization.jsonObject(with:snapshotData) as! [String:Any]
legacyJSON.removeValue(forKey:"deviceCapabilities")
let legacyData=try JSONSerialization.data(withJSONObject:legacyJSON)
let legacySnapshot=try JSONDecoder().decode(V10FrameGovernor.Snapshot.self,from:legacyData)
check(legacySnapshot.deviceCapabilities==nil,"older trace schema remains decodable")
print("V15_DEVICE_CAPABILITY PASS display bounds, generation, cache eligibility, visual parity and trace migration")

var safety=V13LoadPolicy()
let defaults=V13PerformanceSettings()
let unknown=safety.decide(now:0,thermal:0,pressure:0,headroom:0,lowPower:false,settings:defaults)
check(unknown.ceiling==30 && unknown.admissions==2 && !unknown.expansion && unknown.reason=="unknownHeadroom",
      "unknown headroom does not grant expansion")
_ = safety.decide(now:10,thermal:2,pressure:0,headroom:ample,lowPower:false,settings:defaults)
for badTime in [Double.nan,Double.infinity,-1,9]{
    let invalid=safety.decide(now:badTime,thermal:0,pressure:0,headroom:ample,lowPower:false,settings:defaults)
    check(invalid.ceiling==30 && !invalid.expansion && invalid.reason=="invalidSample",
          "clock error cannot clear safety hold")
}
check(safety.decide(now:24,thermal:0,pressure:0,headroom:ample,lowPower:false,settings:defaults).ceiling==30,
      "original thermal hold preserved")
check(safety.decide(now:25,thermal:0,pressure:0,headroom:ample,lowPower:false,settings:defaults).ceiling==60,
      "valid monotonic recovery")
check(safety.decide(now:26,thermal:-1,pressure:0,headroom:ample,lowPower:false,settings:defaults).ceiling==30,
      "invalid thermal reading cannot promote")
var guardedMemory=V10MemoryPolicy()
check(!guardedMemory.update(now:1,headroom:ample,physical:6144*mib,pressure:0,allowExpansion:true),"start")
check(guardedMemory.update(now:6,headroom:ample,physical:6144*mib,pressure:0,allowExpansion:true),"qualified")
check(!guardedMemory.update(now:5,headroom:ample,physical:6144*mib,pressure:0,allowExpansion:true),"clock regression revokes expansion")
check(!guardedMemory.update(now:7,headroom:ample,physical:6144*mib,pressure:0,allowExpansion:true),"fresh memory window")
check(!guardedMemory.update(now:11,headroom:ample,physical:6144*mib,pressure:0,allowExpansion:true),"no early recovery")
check(guardedMemory.update(now:12,headroom:ample,physical:6144*mib,pressure:0,allowExpansion:true),"five-second recovery")
print("V15_RESOURCE_SAMPLE PASS unknown memory, invalid thermal and monotonic recovery")


// Unknown device information and missing draw opportunities cannot be
// evidence for promotion. Loss of capability rotates the generation.
do{
    let governor=V10FrameGovernor()
    let unknown=governor.applyConstraints(canPromote:true,thermal:0,pressure:0,lowPower:false)
    for _ in 0..<180{
        governor.complete(cpu:1,gpu:1,thermal:0,pressure:0,canPromote:true,generation:unknown.generation)
    }
    check(governor.applyConstraints(canPromote:true,thermal:0,pressure:0,lowPower:false).fps==30,"unknown device cannot promote")
    check(governor.snapshot().limitReason=="unknownDeviceCapability","unknown capability reason")
    governor.setDeviceCapabilities(caps(60))
    let fresh=governor.applyConstraints(canPromote:true,thermal:0,pressure:0,lowPower:false)
    for _ in 0..<119{
        governor.complete(cpu:8,gpu:10,thermal:0,pressure:0,canPromote:true,generation:fresh.generation)
    }
    governor.skipRetryTick()
    governor.complete(cpu:8,gpu:10,thermal:0,pressure:0,canPromote:true,generation:fresh.generation)
    check(governor.applyConstraints(canPromote:true,thermal:0,pressure:0,lowPower:false).fps==30,"retry wait breaks promotion streak")
    for _ in 0..<119{
        governor.complete(cpu:8,gpu:10,thermal:0,pressure:0,canPromote:true,generation:fresh.generation)
    }
    check(governor.applyConstraints(canPromote:true,thermal:0,pressure:0,lowPower:false).fps==60,"fresh complete window promotes")
    for _ in 0..<4{governor.skipRetryTick()}
    check(governor.applyConstraints(canPromote:true,thermal:0,pressure:0,lowPower:false).fps==30,"repeated resource waits demote")
    governor.setDeviceCapabilities(nil)
    let lost=governor.applyConstraints(canPromote:true,thermal:0,pressure:0,lowPower:false)
    check(lost.generation != fresh.generation && lost.fps==30,"lost device invalidates generation")
    for _ in 0..<180{
        governor.complete(cpu:1,gpu:1,thermal:0,pressure:0,canPromote:true,generation:fresh.generation)
    }
    check(governor.snapshot().adaptiveFPS==30,"stale device evidence ignored")
    check(governor.snapshot().retrySkippedTicks==5,"actual retry counter")
    check(governor.settings().renderScale==100 && governor.settings().shadowSize==2048,"fidelity unchanged")
}
print("V15 DEVICE unknown capability and resource-wait cadence regression PASS")
