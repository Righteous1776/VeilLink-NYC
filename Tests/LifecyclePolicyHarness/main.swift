import Foundation
func check(_ v:Bool,_ name:String){precondition(v,name);print("PASS",name)}
var clock=NYCActiveClock()
check(clock.update(now:0,active:true),"LC01 initial active clock")
_=clock.update(now:20,active:false)
_=clock.update(now:500,active:false)
check(clock.elapsed==20,"LC01 inactive boot interval excluded")
_=clock.update(now:600,active:true)
_=clock.update(now:610,active:true)
check(clock.elapsed==30,"LC01 resume active budget")
check(!clock.update(now:609,active:true)&&clock.elapsed==30,"LC01 regression rejected")
let scope=NYCRuntimeSupervisor.Scope(sessionID:UUID(),generation:1,epoch:0)
var b=NYCMaintenanceBudget()
let t=b.begin(scope:scope,activeNow:0)!
check(b.begin(scope:scope,activeNow:1)==nil,"LC04 overlapping maintenance refused")
for (i,now) in [20.0,40,60,80,100].enumerated(){check(b.advance(t,completedUnits:UInt64(i+1),activeNow:now),"LC06 progress \(i)")}
check(!b.advance(t,completedUnits:5,activeNow:110),"LC06 duplicate unit cannot renew")
check(b.failure(at:120)=="gpu-maintenance-deadline","LC06 hard deadline persists across phases")
check(!b.complete(t,activeNow:120),"LC06 late completion rejected")
b.cancel()
let t2=b.begin(scope:scope,activeNow:200)!
check(!b.advance(t,completedUnits:99,activeNow:201),"LC04 obsolete maintenance rejected")
check(!b.complete(t2,activeNow:201),"LC04 no work no completion")
check(b.failure(at:245)=="gpu-maintenance-stalled","LC06 stall deadline")
b.cancel()
let t3=b.begin(scope:scope,activeNow:300)!
check(b.advance(t3,completedUnits:1,activeNow:301)&&b.complete(t3,activeNow:302),"LC04 valid completed maintenance")
