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
print("V10 A15 governor harness PASS")
