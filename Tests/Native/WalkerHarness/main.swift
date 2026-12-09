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
