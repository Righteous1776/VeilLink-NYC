import Foundation
var p=V15RoadLODPolicy()!
precondition(p.update(distance:119,farReady:true,physicsCritical:false) == .near)
precondition(p.update(distance:120,farReady:true,physicsCritical:false) == .far)
for d in [119.0,110,95,91]{
    precondition(p.update(distance:d,farReady:true,physicsCritical:false) == .far)
}
precondition(p.update(distance:90,farReady:true,physicsCritical:false) == .near)
precondition(p.update(distance:200,farReady:true,physicsCritical:false) == .far)
precondition(p.update(distance:200,farReady:true,physicsCritical:true) == .near)
precondition(p.update(distance:200,farReady:false,physicsCritical:false) == .near)
precondition(p.update(distance:.nan,farReady:true,physicsCritical:false) == .near)
precondition(V15RoadLODPolicy(enterFar:90,exitFar:120)==nil)
print("V15 render-only road LOD hysteresis, missing asset and critical-cell fallback PASS")
