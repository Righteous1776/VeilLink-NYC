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
