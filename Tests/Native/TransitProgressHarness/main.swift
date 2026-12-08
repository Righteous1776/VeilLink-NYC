import Foundation

typealias Guide=V15TransitGuide
let stations:[Guide.Station]=[
    .init(lane:1,position:SIMD2(0,0)),.init(lane:2,position:SIMD2(1000,0)),
    .init(lane:3,position:SIMD2(1050,0)),.init(lane:4,position:SIMD2(2000,0))
]
let points=Dictionary(uniqueKeysWithValues:stations.map{($0.lane,$0.position)})
let guide=try Guide(legs:[[1,2],[2,1],[3,4],[4,3]],stations:stations){
    guard let a=$0.first,let b=$0.last,let p=points[a],let q=points[b] else{return nil}
    return [p,q]
}
let network=V15JourneyNetwork(guide)
let origin=SIMD2<Double>(0,0),destination=SIMD2<Double>(2000,0)
let plan=network.plan(from:origin,to:destination).first!
precondition(plan.legs.count==2)
var progress=V15JourneyProgress(plan:plan)
precondition(progress.phase == .access)
precondition(progress.target==origin)
precondition(!progress.observe(epoch:1,frame:1,position:origin,mode:"helicopter",indoors:false,speed:0))
precondition(!progress.observe(epoch:1,frame:2,position:origin,mode:"walk",indoors:true,speed:0))
precondition(!progress.observe(epoch:1,frame:3,position:origin,mode:"walk",indoors:false,speed:5))
precondition(progress.observe(epoch:1,frame:4,position:origin,mode:"walk",indoors:false,speed:0))
precondition(progress.phase == .waiting)
precondition(!progress.confirmArrival(epoch:1,frame:4,position:origin))
let arrival=plan.legs[0].destination.position
precondition(!progress.observe(epoch:1,frame:5,position:arrival,mode:"walk",indoors:true,speed:0))
precondition(!progress.confirmArrival(epoch:1,frame:5,position:arrival))
precondition(!progress.observe(epoch:1,frame:6,position:arrival,mode:"walk",indoors:false,speed:0))
precondition(!progress.confirmArrival(epoch:1,frame:5,position:arrival))
precondition(progress.confirmArrival(epoch:1,frame:6,position:arrival))
precondition(progress.phase == .transfer && progress.index==1)
precondition(!progress.observe(epoch:1,frame:5,position:plan.legs[1].origin.position,mode:"walk",indoors:false,speed:0))
precondition(progress.observe(epoch:1,frame:7,position:plan.legs[1].origin.position,mode:"walk",indoors:false,speed:0))
let second=plan.legs[1].destination.position
precondition(!progress.observe(epoch:1,frame:8,position:second,mode:"walk",indoors:false,speed:0))
precondition(progress.confirmArrival(epoch:1,frame:8,position:second))
precondition(progress.phase == .exit)
precondition(progress.observe(epoch:1,frame:9,position:destination,mode:"walk",indoors:false,speed:0))
precondition(progress.phase == .completed && progress.target==nil)
precondition(!progress.restore(index:0,phase:.completed))
precondition(!progress.restore(index:0,phase:.transfer))
let saved=V15JourneySaved(progress)
precondition(saved.valid && saved.resolve(network)?.phase == .completed)
let other=try Guide(legs:[[1,2],[2,1],[3,4],[4,3]],stations:stations){
    guard let a=$0.first,let b=$0.last,let p=points[a],let q=points[b] else{return nil}
    return [p,(p+q)/2+SIMD2(0,10),q]
}
precondition(saved.resolve(V15JourneyNetwork(other))==nil)
let temp=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
defer{try? FileManager.default.removeItem(at:temp)}
let url=temp.appendingPathComponent("guide.json")
let store=V15JourneyStore(url:url)
let absent=try store.load()
precondition(absent==nil)
try store.save(progress)
let loaded=try store.load()
precondition(loaded==saved)
try Data("invalid".utf8).write(to:url)
do{_=try store.load();fatalError("Accepted invalid save")}catch{}
precondition(store.protected)
do{try store.save(progress);fatalError("Overwrote protected save")}catch{}
let original=try Data(contentsOf:url)
precondition(original==Data("invalid".utf8))
try store.reset()
precondition(!store.protected)
try store.save(progress)
let restored=try store.load()
precondition(restored==saved)
try Data(repeating:1,count:V15JourneyStore.maximumBytes+1).write(to:url)
do{_=try store.load();fatalError("Accepted oversized save")}catch{}
precondition(store.protected)
try store.reset()
print("V15 station guide: qualified arrival, explicit confirmation, transfer stages, incompatible route, protected save PASS")
