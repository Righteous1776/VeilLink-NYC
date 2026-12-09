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
