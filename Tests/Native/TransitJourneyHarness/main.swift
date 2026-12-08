import Foundation

typealias Guide=V15TransitGuide
let stations:[Guide.Station]=[
    .init(lane:1,position:SIMD2(0,0)),
    .init(lane:2,position:SIMD2(1000,0)),
    .init(lane:3,position:SIMD2(1050,0)),
    .init(lane:4,position:SIMD2(2000,0)),
    .init(lane:5,position:SIMD2(2050,0)),
    .init(lane:6,position:SIMD2(3000,0)),
    .init(lane:7,position:SIMD2(0,200)),
    .init(lane:8,position:SIMD2(3000,200))
]
let points=Dictionary(uniqueKeysWithValues:stations.map{($0.lane,$0.position)})
let guide=try Guide(legs:[[1,2],[2,1],[3,4],[4,3],[5,6],[6,5],[7,8],[8,7]],stations:stations){
    guard let a=$0.first,let b=$0.last,let start=points[a],let end=points[b] else{return nil}
    return [start,end]
}
let network=V15JourneyNetwork(guide)
let start=SIMD2<Double>(0,0),end=SIMD2<Double>(3000,0)
let choices=network.plan(from:start,to:end)
precondition(!choices.isEmpty)
let best=choices[0]
precondition(best.valid && best.legs.count==3)
precondition(best.accessMeters==100 && best.roadMeters==2900)
precondition(best.transfers==[50,50])
precondition(best.id.map(\.service)==[1,3,5])
let reverse=network.plan(from:end,to:start).first!
precondition(reverse.id.map(\.service)==[5,3,1])
precondition(reverse.id.allSatisfy(\.reversed))
let fewer=network.plan(from:start,to:end,order:.fewestTransfers).first!
precondition(fewer.legs.count==1 && fewer.id[0].service==7)
precondition(fewer.accessMeters==400)
var limits=V15JourneyLimits()
limits.rides=1
precondition(network.plan(from:start,to:end,limits:limits).allSatisfy{$0.legs.count==1})
limits.rides=3
limits.transfer=49
precondition(network.plan(from:start,to:end,limits:limits).allSatisfy{$0.transfers.allSatisfy{$0<=49}})
limits.alternatives=1
precondition(network.plan(from:start,to:end,limits:limits).count==1)
limits.alternatives=0
precondition(network.plan(from:start,to:end,limits:limits).isEmpty)
precondition(network.plan(from:start,to:start).isEmpty)
precondition(network.plan(from:SIMD2(.nan,0),to:end).isEmpty)
precondition(network.plan(from:SIMD2(-10_000,0),to:end).isEmpty)
for order in V15JourneyOrder.allCases{
    let result=network.plan(from:start,to:end,order:order)
    precondition(Set(result.map(\.id)).count==result.count)
    for pair in zip(result,result.dropFirst()){precondition(order.precedes(pair.0,pair.1))}
    precondition(result.allSatisfy(\.valid))
}
let bounds=V15JourneyBounds(best)!
precondition(bounds.center==SIMD2(1500,0))
precondition(bounds.width==3000 && bounds.height==1)
precondition(abs(bounds.scale(viewWidth:720,viewHeight:480)!-0.2)<0.000001)
precondition(bounds.scale(viewWidth:100,viewHeight:100)==nil)
precondition(bounds.scale(viewWidth:.infinity,viewHeight:100)==nil)
let legacy=try Guide(legs:nil,stations:[]){_ in nil}
precondition(V15JourneyNetwork(legacy).plan(from:start,to:end).isEmpty)
print("V15 journey planner: multi-leg, reverse direction, transfer bounds, ordering, map fit and invalid data PASS")
