import Foundation
let root=URL(fileURLWithPath:CommandLine.arguments[1])
let catalogue=try JSONDecoder().decode(V15WalkerCatalogue.self,from:Data(contentsOf:root.appendingPathComponent("WALKER.json")))
precondition(catalogue.valid)
let record=catalogue.records.first{$0.lod==2}!
for clip in record.clips{
    precondition(Int(clip.sample(phase:0).x)==clip.start)
    precondition(Int(clip.sample(phase:1).x)==clip.start+clip.count-1)
    for i in 0...100{
        let f=clip.sample(phase:Double(i)/100)
        precondition(f.x>=Float(clip.start) && f.y<Float(clip.start+clip.count))
    }
}
var motion=V15WalkerMotion()
var seen=Set<V15WalkerClip>()
for i in 0..<3000{
    let moving=(100..<400).contains(i)
    let pair=motion.sample(record:record,id:2,speed:moving ? 1.2:0,distance:Double(min(max(0,i-100),300))*0.02,dt:1.0/30)
    precondition(pair.0.w>=0 && pair.0.w<=1)
    precondition(pair.1.x>=0 && pair.1.y<Float(record.frames))
    seen.insert(motion.current)
}
precondition(seen==Set(V15WalkerClip.allCases))
let candidates=(0..<25).map{(id:UInt32($0),distance:Double($0))}
precondition(V15WalkerSelection.choose(candidates,previous:[]).count==8)
precondition(V15WalkerSelection.choose([(1,24)],previous:[]).isEmpty)
precondition(V15WalkerSelection.choose([(1,24)],previous:[1])==[1])
print("V15_WALKER_NATIVE PASS",record.jointCount,record.frames,record.triangles)

for row in catalogue.records{
    precondition(row.floorSamples?.count==359)
    precondition(row.surfaceTexture != nil || row.normalTexture != nil || row.lod==2)
    var state=V15WalkerMotion()
    for i in 0..<100{
        let pair=state.sample(record:row,id:17,speed:1.2,distance:Double(i)*0.02,dt:1.0/30)
        precondition(abs(row.floor(pair)-row.min[1])<=0.081)
    }
}
let requests=(0..<20).map{V15WalkerLODPolicy.Request(id:UInt32($0),distance:Double($0)*0.2)}
let plan=V15WalkerLODPolicy.build(requests,previous:[:],available:[0,1,2])
precondition(plan.valid && plan.assignments.count==8)
precondition(plan.assignments.filter{$0.lod==0}.count==1)
precondition(plan.assignments.filter{$0.lod==1}.count==2)
precondition(plan.triangles==54990)
let low=V15WalkerLODPolicy.build(requests,previous:plan.byID,available:[2])
precondition(low.valid && low.assignments.count==8 && low.triangles==14392)
precondition(V15WalkerLODPolicy.build(requests,previous:[:],available:[0,1]).assignments.isEmpty)
precondition(V15WalkerLODPolicy.desired(distance:6,previous:0)==0)
precondition(V15WalkerLODPolicy.desired(distance:6,previous:1)==1)
precondition(V15WalkerLODPolicy.desired(distance:13,previous:1)==1)
precondition(V15WalkerLODPolicy.desired(distance:13,previous:2)==2)
for step in 0..<200{
    let values=(0..<32).map{V15WalkerLODPolicy.Request(id:UInt32($0),distance:Double(($0*11+step)%300)/10)}
    let test=V15WalkerLODPolicy.build(values,previous:plan.byID,available:[0,1,2])
    precondition(test.valid && test.triangles<=60000)
}
print("V15_WALKER_LOD PASS",plan.triangles,low.triangles)

let rigManifest=try JSONDecoder().decode(V15RigManifest.self,from:Data(contentsOf:root.appendingPathComponent("RIG.json")))
let contract=V15WalkerRigCompatibility(catalogue:catalogue,manifest:rigManifest)
let roles=try contract.validate()
precondition(Set(roles.bound.map(\.role))==[.idle,.walk,.look,.wave])
precondition(roles.missing.contains(.run) && roles.missing.contains(.entry) && roles.missing.contains(.seat))
precondition(!roles.complete)
var comparisons=0,interpolations=0,maxError=0.0
for row in catalogue.records{
    let rig=rigManifest.record(lod:row.lod)!
    let bank=try V15RigPoseBank(definition:rig,data:Data(contentsOf:root.appendingPathComponent(rig.localSamples.path)))
    let palette=try Data(contentsOf:root.appendingPathComponent(row.palette.path))
    let result=try V15RigPaletteAudit.audit(bank:bank,palette:palette)
    precondition(result.matrixComparisons==row.frames*row.jointCount)
    comparisons+=result.matrixComparisons
    maxError=max(maxError,result.maxAbsoluteError)
    interpolations+=try V15RigPaletteAudit.verifyInterpolation(bank:bank)
    let paths=try contract.jointPaths(lod:row.lod)
    precondition(paths.count==55 && Set(paths).count==55)
    print("V15_WALKER_RIG_PALETTE",row.lod,result.matrixComparisons,result.maxAbsoluteError,result.maxRelativeError)
}
precondition(comparisons==3*359*55 && interpolations==3*4*33)
print("V15_WALKER_RIG_TOPOLOGY",try contract.sameJointPaths(0,1),try contract.sameJointPaths(1,2))
print("V15_WALKER_RIG_COMPATIBILITY PASS matrices=\(comparisons) interpolation=\(interpolations) maxError=\(maxError) missing=\(roles.missing.map(\.rawValue))")

// The actual source motion path must stay bounded under interrupted blends,
// repeated LOD changes, distance resets and inactive render ticks.
var interrupted=V15WalkerMotion()
var priorDistance=0.0
for i in 0..<3600{
    let row=catalogue.records[i%3]
    let speed=(i/4)%2==0 ? 1.4:0.0
    priorDistance+=speed/60
    if i%300==0{priorDistance=0}
    let dt=i%13==0 ? 0:1.0/60
    let pair=interrupted.sample(record:row,id:7,speed:speed,distance:priorDistance,dt:dt)
    let values=[pair.0.x,pair.0.y,pair.0.z,pair.0.w,pair.1.x,pair.1.y,pair.1.z]
    precondition(values.allSatisfy(\.isFinite))
    precondition(pair.0.x>=0 && pair.0.y<Float(row.frames))
    precondition(pair.1.x>=0 && pair.1.y<Float(row.frames))
    precondition((0...1).contains(pair.0.w))
}
print("V15_WALKER_INTERRUPTED_TRANSITIONS PASS")
