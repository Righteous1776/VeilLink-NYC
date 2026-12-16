import Foundation

typealias Guide=V15TransitGuide
let guide=try Guide(legs:[[1,2],[2,1]],stations:[
    .init(lane:1,position:SIMD2(0,0)),
    .init(lane:2,position:SIMD2(1000,0))
]){
    $0.first==1 ? [SIMD2(0,0),SIMD2(1000,0)]:[SIMD2(1000,0),SIMD2(0,0)]
}
let network=V15JourneyNetwork(guide)
let leg=network.legs[0],reverse=network.legs[1]
func bus(id:UInt32=12,origin:Int=1,destination:Int=2,lane:Int=1,cursor:Int=0,
         dwell:UInt32=50,door:Double=1,speed:Double=0,position:SIMD2<Double> = .zero)->V15TransitVehicle{
    .init(id:id,position:position,heading:0,speed:speed,originLane:origin,destinationLane:destination,
          currentLane:lane,routeCursor:cursor,routeCount:2,dwell:dwell,door:door)
}
let open=bus(),moving=bus(id:24,dwell:0,door:0,speed:5)
let wrong=bus(id:36,origin:2,destination:1,lane:2)
let arriving=bus(id:48,lane:2,cursor:1)
precondition(open.valid && open.readyAtOrigin && !open.readyAtDestination)
precondition(arriving.readyAtDestination && !arriving.readyAtOrigin)
precondition(!moving.readyAtOrigin)
precondition(!bus(door:.nan).valid)
precondition(!bus(dwell:81).valid)
precondition(!bus(speed:-1).valid)
precondition(!bus(lane:2).valid)
precondition(!bus(origin:2,destination:2).valid)
precondition(!bus(id:0).valid)
let sample=V15TransitObservation(epoch:1,frame:10,vehicles:[open,moving,wrong,arriving])
precondition(sample.valid)
precondition(sample.vehicles(for:leg).map(\.id)==[12,24,48])
precondition(sample.vehicles(for:reverse).map(\.id)==[36])
precondition(sample.status(for:leg) == .openDoors(1))
precondition(sample.boardingCandidate(for:leg,player:open.doorPosition)?.id==12)
precondition(sample.boardingCandidate(for:leg,player:SIMD2(1000,0))==nil)
precondition(sample.boardingCandidate(for:leg,player:open.doorPosition,maximumDistance:.nan)==nil)
let closed=V15TransitObservation(epoch:1,frame:11,vehicles:[bus(dwell:75,door:0.5)])
precondition(closed.status(for:leg) == .atStop(1))
precondition(closed.boardingCandidate(for:leg,player:open.doorPosition)==nil)
let route=V15TransitObservation(epoch:1,frame:12,vehicles:[moving])
precondition(route.status(for:leg) == .localService(1))
precondition(route.status(for:reverse) == .noVisibleService)
precondition(!V15TransitObservation(epoch:1,frame:0,vehicles:[]).valid)
precondition(!V15TransitObservation(epoch:1,frame:11,vehicles:[open,open]).valid)
var state=V15TransitLiveState()
precondition(state.accept(sample,at:100))
precondition(!state.accept(sample,at:101))
precondition(state.current(at:101)==sample)
precondition(state.current(at:99)==nil)
precondition(state.current(at:103)==nil)
precondition(state.current(at:101,timeout:0)==nil)
precondition(!state.accept(.init(epoch:0,frame:99,vehicles:[]),at:103))
precondition(!state.accept(.init(epoch:2,frame:1,vehicles:[]),at:99))
precondition(state.accept(.init(epoch:2,frame:1,vehicles:[]),at:103))
state.invalidate()
precondition(state.current(at:103)==nil)
precondition(!state.accept(.init(epoch:1,frame:999,vehicles:[]),at:104))
// Expiry is a publication transition, not only a getter filter.
do {
    var live=V15TransitLiveState()
    precondition(live.accept(sample,at:200))
    precondition(!live.expire(at:202))
    precondition(live.current(at:202)==sample)
    precondition(live.expire(at:202.001))
    precondition(live.observation==nil && live.receivedAt==nil && live.history.samples.isEmpty)
    precondition(!live.expire(at:203))
    precondition(!live.accept(sample,at:203),"expired receipt must not resurrect")
    precondition(!live.accept(.init(epoch:1,frame:9,vehicles:[]),at:203))
    precondition(live.accept(closed,at:203))
    precondition(live.expire(at:.nan),"invalid clock retires publication")
    precondition(!live.accept(closed,at:204))
    precondition(live.accept(.init(epoch:2,frame:1,vehicles:[]),at:204))
    precondition(live.expire(at:203),"regressed clock cannot extend TTL")
    precondition(live.accept(.init(epoch:2,frame:2,vehicles:[]),at:205))
    live.invalidate()
    precondition(!live.accept(.init(epoch:2,frame:2,vehicles:[]),at:206))
    precondition(live.accept(.init(epoch:2,frame:3,vehicles:[]),at:206))
}
print("V15_TRANSIT_EXPIRY PASS publication retirement, exact TTL boundary, history and high-water marks")
do {
    var live=V15TransitLiveState()
    let captured=V15TransitObservation(epoch:3,frame:1,vehicles:[open],observedAt:300)
    precondition(live.accept(captured,at:301.5))
    precondition(live.receivedAt==300 && live.history.samples.last?.receivedAt==300)
    precondition(live.current(at:302)==captured)
    precondition(live.expire(at:302.001),"source timestamp owns TTL, not callback arrival")
    let delayed=V15TransitObservation(epoch:3,frame:2,vehicles:[moving],observedAt:301)
    precondition(!live.accept(delayed,at:304),"delayed callback cannot resurrect marker")
    let future=V15TransitObservation(epoch:3,frame:3,vehicles:[moving],observedAt:306)
    precondition(!live.accept(future,at:305))
    let badClock=V15TransitObservation(epoch:3,frame:4,vehicles:[moving],observedAt:.nan)
    precondition(!live.accept(badClock,at:305))
    let first=V15TransitObservation(epoch:4,frame:1,vehicles:[moving],observedAt:305)
    precondition(live.accept(first,at:305.8))
    let second=V15TransitObservation(epoch:4,frame:2,vehicles:[moving],observedAt:305.5)
    precondition(live.accept(second,at:306.7))
    precondition(live.history.samples.map(\.receivedAt)==[305,305.5],"motion interval uses captured frame times")
    let regressed=V15TransitObservation(epoch:4,frame:3,vehicles:[],observedAt:305.4)
    precondition(!live.accept(regressed,at:306.8))
    live.invalidate()
    precondition(live.observation==nil && live.history.samples.isEmpty)
    precondition(!live.accept(second,at:306.9))
}
print("V15_TRANSIT_SOURCE_FRESHNESS PASS delayedFutureRegressedRejected=true capturedClock=true")
print("V15 live transit: exact service direction, door admission, invalid data, stale epoch rejection PASS")


// Directed polyline reference is independent of the native boarding gate.
let geometry=V15TransitRouteGeometry(leg)!
precondition(geometry.total==1000)
precondition(geometry.point(at:0)==SIMD2(0,0))
precondition(geometry.point(at:250)==SIMD2(250,0))
precondition(geometry.point(at:1000)==SIMD2(1000,0))
precondition(geometry.point(at:-1)==nil && geometry.point(at:.nan)==nil)
func directedBus(id:UInt32=12,position:SIMD2<Double>,heading:Double=Double.pi/2,
                 speed:Double=5,dwell:UInt32=0,door:Double=0,lane:Int=1,cursor:Int=0,
                 origin:Int=1,destination:Int=2)->V15TransitVehicle{
    .init(id:id,position:position,heading:heading,speed:speed,
          originLane:origin,destinationLane:destination,currentLane:lane,
          routeCursor:cursor,routeCount:2,dwell:dwell,door:door)
}
func located(_ match:V15TransitRouteGeometry.Match)->V15TransitRouteGeometry.Projection{
    if case .located(let value)=match { return value }
    fatalError("Expected located route observation: \(match)")
}
let quarter=directedBus(position:SIMD2(250,3))
let quarterProjection=located(geometry.locate(quarter))
precondition(quarterProjection.meters==250 && quarterProjection.offset==3 &&
             quarterProjection.point==SIMD2(250,0))
precondition(abs(quarterProjection.fraction-0.25)<1e-9)
precondition(geometry.locate(directedBus(position:SIMD2(250,13))) == .rejected(.offRoute))
precondition(geometry.locate(directedBus(position:SIMD2(250,0),heading:-Double.pi/2)) == .rejected(.opposedHeading))
precondition(geometry.locate(directedBus(position:.zero,speed:0,dwell:50,door:1,lane:2,origin:2,destination:1)) == .rejected(.wrongDirection))
precondition(geometry.locate(directedBus(position:SIMD2(400,0),speed:0,dwell:50,door:1)) == .rejected(.invalidTerminal))
precondition(located(geometry.locate(open)).meters==0)
let terminal=directedBus(position:SIMD2(1000,1),speed:0,dwell:50,door:1,lane:2,cursor:1)
precondition(located(geometry.locate(terminal)).meters==1000)
let reversedGeometry=V15TransitRouteGeometry(reverse)!
let inbound=directedBus(position:SIMD2(750,0),heading:-Double.pi/2,lane:2,origin:2,destination:1)
precondition(located(reversedGeometry.locate(inbound)).meters==250)
for i in 0...1000{
    let p=Double(i)
    let row=directedBus(position:SIMD2(p,0))
    let observed=located(geometry.locate(row))
    precondition(abs(observed.meters-p)<1e-8)
    precondition(observed.valid)
}

// A bent line has a different linear distance from a Euclidean chord.
func makeGeometry(_ points:[SIMD2<Double>])->V15TransitRouteGeometry?{
    let a=Guide.Station(lane:1,position:points.first!)
    let b=Guide.Station(lane:2,position:points.last!)
    let service=Guide.Service(outbound:.init(origin:a,destination:b,points:points),
                              inbound:.init(origin:b,destination:a,points:Array(points.reversed())))
    return V15TransitRouteGeometry(.init(service:service,number:1,reversed:false))
}
let bent=makeGeometry([.zero,SIMD2(100,0),SIMD2(100,0),SIMD2(100,100)])!
precondition(bent.segments.count==2 && bent.total==200)
precondition(bent.point(at:150)==SIMD2(100,50))
let bendBus=directedBus(position:SIMD2(100,50),heading:Double.pi)
precondition(located(bent.locate(bendBus)).meters==150)
let corner=directedBus(position:SIMD2(100,0),speed:0)
precondition(located(bent.locate(corner)).meters==100)
precondition(makeGeometry([.zero,.zero])==nil)
precondition(makeGeometry([.zero,SIMD2(.nan,0)])==nil)
precondition(makeGeometry([.zero,SIMD2(10_001,0)])==nil)
let oversized=Array(repeating:SIMD2<Double>.zero,count:6646)
precondition(makeGeometry(oversized)==nil)

// Repeated same-direction segments at different linear positions must
// not pretend that the bus has travelled a unique distance.
let loop=makeGeometry([.zero,SIMD2(100,0),SIMD2(100,100),SIMD2(0,100),
                       .zero,SIMD2(100,0),SIMD2(200,0)])!
precondition(loop.locate(directedBus(position:SIMD2(50,0))) == .rejected(.ambiguous))
let opposing=makeGeometry([.zero,SIMD2(100,0),.zero,SIMD2(0,100)])!
precondition(located(opposing.locate(directedBus(position:SIMD2(50,0)))).meters==50)
precondition(located(opposing.locate(directedBus(position:SIMD2(50,0),heading:-Double.pi/2))).meters==150)
precondition(opposing.locate(directedBus(position:SIMD2(50,0),speed:0)) == .rejected(.ambiguous))

let reportSample=V15TransitObservation(epoch:8,frame:99,vehicles:[
    open,quarter,terminal,wrong
].enumerated().map{ index,row in
    // Distinct actor IDs, same native service fields.
    .init(id:UInt32(index+1)*12,position:row.position,heading:row.heading,
          speed:row.speed,originLane:row.originLane,destinationLane:row.destinationLane,
          currentLane:row.currentLane,routeCursor:row.routeCursor,routeCount:row.routeCount,
          dwell:row.dwell,door:row.door)
})
let report=V15TransitLineReport.report(leg:leg,observation:reportSample,player:open.doorPosition)
precondition(report.observed && report.epoch==8 && report.frame==99)
precondition(report.totalVehicles==3 && report.openAtDeparture==1 && report.openAtArrival==1)
precondition(report.travelling==1 && report.unlocated==0)
precondition(report.boardingApproach?.id==12)
let movingReport=report.vehicles.first{$0.id==24}!
precondition(movingReport.stage == .travelling)
precondition(movingReport.distanceAlong==250 && movingReport.distanceRemaining==750)
precondition(movingReport.progress==0.25 && movingReport.playerToDoor==nil)
let elsewhere=V15TransitLineReport.report(leg:leg,observation:reportSample,player:SIMD2(999,0))
precondition(elsewhere.boardingApproach==nil)
let missing=V15TransitLineReport.report(leg:leg,observation:nil,player:.zero)
precondition(!missing.observed && missing.vehicles.isEmpty && missing.frame==nil)
let noBuses=V15TransitLineReport.report(leg:leg,observation:.init(epoch:9,frame:1,vehicles:[]),player:.zero)
precondition(noBuses.observed && noBuses.totalVehicles==0 && noBuses.vehicles.isEmpty)
let brokenObservation=V15TransitObservation(epoch:9,frame:2,vehicles:[open,open])
precondition(!V15TransitLineReport.report(leg:leg,observation:brokenObservation,player:.zero).observed)
precondition(!V15TransitLineReport.report(leg:leg,observation:reportSample,player:SIMD2(.nan,0)).observed)
precondition(!V15TransitLineReport.report(leg:leg,observation:reportSample,player:.zero,limit:0).observed)
precondition(!V15TransitLineReport.report(leg:leg,observation:reportSample,player:.zero,limit:9).observed)

let off=directedBus(id:84,position:SIMD2(500,40))
let offReport=V15TransitLineReport.report(leg:leg,observation:.init(epoch:9,frame:3,vehicles:[off]),player:.zero)
precondition(offReport.observed && offReport.unlocated==1 && offReport.vehicles.first?.rejection == .offRoute)
precondition(offReport.vehicles.first?.progress==nil)
let busy=(1...48).map { index in
    directedBus(id:UInt32(index),position:SIMD2(Double(index*10),0))
}
let busyReport=V15TransitLineReport.report(leg:leg,observation:.init(epoch:9,frame:4,vehicles:Array(busy.reversed())),player:.zero)
precondition(busyReport.totalVehicles==48 && busyReport.vehicles.count==8 && busyReport.omitted==40)
precondition(busyReport.vehicles.map(\.id)==Array(UInt32(1)...UInt32(8)))
let busyForward=V15TransitLineReport.report(leg:leg,observation:.init(epoch:9,frame:4,vehicles:busy),player:.zero)
precondition(busyReport==busyForward)

// Exercise all sampled path positions in both directions; no time or
// prediction is inferred from current speed or a single receipt.
let poly=(0...100).map{SIMD2(Double($0)*10,sin(Double($0)*0.05)*5)}
let polyGeometry=makeGeometry(poly)!
var lastDistance=0.0
for i in 1..<poly.count-1{
    let delta=poly[i+1]-poly[i]
    let heading=atan2(delta.x,-delta.y)
    let row=directedBus(position:poly[i],heading:heading)
    let projected=located(polyGeometry.locate(row))
    precondition(projected.meters>=lastDistance && projected.offset<1e-8)
    lastDistance=projected.meters
    let roundTrip=polyGeometry.point(at:projected.meters)!
    precondition(V15TransitGuide.distance(roundTrip,poly[i])<1e-6)
}
print("V15 transit directed projection, ambiguous route rejection, exact terminal, bounded local report and observation identity PASS")


// Bounded real-observation history: never infer an ETA or connect samples
// across absence, route changes, time gaps or world retirement.
func transitSample(_ frame: UInt64, _ rows: [V15TransitVehicle], epoch: UInt64=20) -> V15TransitObservation {
    .init(epoch:epoch,frame:frame,vehicles:rows)
}
func movingAt(_ x: Double, id: UInt32=12) -> V15TransitVehicle {
    directedBus(id:id,position:SIMD2(x,0))
}
func appendTransit(_ history: inout V15TransitHistory, _ frame: UInt64,
                   _ time: Double, _ rows: [V15TransitVehicle], epoch: UInt64=20) {
    precondition(history.accept(transitSample(frame,rows,epoch:epoch),at:time))
}
func movement(_ history: V15TransitHistory, at now: Double,
              player: SIMD2<Double> = .zero, limit: Int=8) -> V15TransitMovementReport? {
    let last=history.samples.last?.observation
    return V15TransitMovementReport.make(leg:leg,observation:last,
        history:history.current(at:now,matching:last),player:player,limit:limit)
}

do {
    var history=V15TransitHistory()
    appendTransit(&history,1,100,[movingAt(100)])
    precondition(movement(history,at:100)==nil)
    appendTransit(&history,2,101,[movingAt(110)])
    appendTransit(&history,3,102,[movingAt(125)])
    let result=movement(history,at:102.5)!
    let row=result.row(for:12)!
    precondition(result.epoch==20 && result.frame==3)
    precondition(row.valid && row.sampleCount==3 && row.firstFrame==1 && row.lastFrame==3)
    precondition(row.windowSeconds==2 && row.advanceMeters==25 && row.trend == .advancing)
    precondition(history.current(at:99,matching:history.samples.last?.observation).isEmpty)
    precondition(history.current(at:105,matching:history.samples.last?.observation).isEmpty)
    precondition(history.current(at:102,matching:history.samples.first?.observation).isEmpty)
    precondition(movement(history,at:102,player:SIMD2(.nan,0))==nil)
    precondition(movement(history,at:102,limit:9)==nil)
    precondition(!history.accept(transitSample(3,[movingAt(125)]),at:103))
    precondition(!history.accept(transitSample(4,[movingAt(125)]),at:101))
    precondition(!history.accept(transitSample(4,[movingAt(125)],epoch:19),at:103))
    appendTransit(&history,4,103,[])
    precondition(movement(history,at:103)?.rows.isEmpty==true)
    appendTransit(&history,5,104,[movingAt(130)])
    precondition(movement(history,at:104)?.rows.isEmpty==true)
    appendTransit(&history,6,105,[movingAt(135)])
    precondition(movement(history,at:105)?.row(for:12)?.sampleCount==2)
    appendTransit(&history,7,108,[movingAt(140)])
    precondition(history.samples.count==1 && movement(history,at:108)==nil)
    appendTransit(&history,8,109,[movingAt(140)])
    precondition(movement(history,at:109)?.row(for:12)?.trend == .littleChange)
    history.invalidate()
    precondition(history.samples.isEmpty)
    precondition(!history.accept(transitSample(8,[movingAt(140)]),at:110))
    precondition(!history.accept(transitSample(9,[movingAt(140)]),at:108))
    appendTransit(&history,1,110,[movingAt(20)],epoch:21)
    precondition(history.samples.count==1)
    appendTransit(&history,2,111,[movingAt(22)],epoch:21)
    precondition(movement(history,at:111)?.row(for:12)?.advanceMeters==2)
}

do {
    var history=V15TransitHistory()
    appendTransit(&history,1,10,[movingAt(100)])
    appendTransit(&history,2,11,[movingAt(900)])
    precondition(movement(history,at:11)?.rows.isEmpty==true,"large discontinuity")
    appendTransit(&history,3,12,[movingAt(899)])
    let small=movement(history,at:12)?.row(for:12)
    precondition(small?.sampleCount==2 && small?.advanceMeters==0 && small?.trend == .littleChange)
    appendTransit(&history,4,13,[movingAt(880)])
    precondition(movement(history,at:13)?.rows.isEmpty==true,"reverse projection")
    let otherDirection=directedBus(position:SIMD2(870,0),heading:-Double.pi/2,
        lane:2,origin:2,destination:1)
    appendTransit(&history,5,14,[otherDirection])
    appendTransit(&history,6,15,[movingAt(875)])
    precondition(movement(history,at:15)?.rows.isEmpty==true,"different trip")
    appendTransit(&history,7,16,[directedBus(position:SIMD2(880,50))])
    appendTransit(&history,8,17,[movingAt(880)])
    precondition(movement(history,at:17)?.rows.isEmpty==true,"unlocated sample")
    appendTransit(&history,9,18,[movingAt(885)])
    precondition(movement(history,at:18)?.row(for:12)?.advanceMeters==5)
    appendTransit(&history,10,18,[movingAt(886)])
    precondition(history.samples.count==1,"coincident reception resets chain")
    appendTransit(&history,11,19,[movingAt(895)])
    precondition(movement(history,at:19)?.row(for:12)?.advanceMeters==9)
}

do {
    var history=V15TransitHistory()
    for i in 1...40 {
        appendTransit(&history,UInt64(i),Double(i)*0.25,[movingAt(Double(i))])
    }
    precondition(history.samples.count==12)
    let row=movement(history,at:10)?.row(for:12)
    precondition(row?.sampleCount==12 && row?.firstFrame==29 && row?.lastFrame==40)
    precondition(row?.advanceMeters==11)
    let candidates=(1...48).map { movingAt(Double($0),id:UInt32($0)) }
    var crowded=V15TransitHistory()
    appendTransit(&crowded,1,100,candidates)
    appendTransit(&crowded,2,101,Array(candidates.reversed()))
    precondition(movement(crowded,at:101,limit:3)?.rows.map(\.id)==[1,2,3])
    precondition(movement(crowded,at:101,limit:8)?.rows.count==8)
    let samples=crowded.samples
    let latest=samples.last!.observation
    precondition(V15TransitMovementReport.make(leg:leg,observation:latest,
        history:Array(samples.reversed()),player:.zero)==nil)
    precondition(V15TransitMovementReport.make(leg:leg,observation:latest,
        history:[samples[0],samples[0],samples[1]],player:.zero)==nil)
}

do {
    var live=V15TransitLiveState()
    precondition(!transitSample(1,[],epoch:0).valid)
    precondition(live.accept(transitSample(1,[movingAt(1)]),at:200))
    precondition(live.accept(transitSample(2,[movingAt(2)]),at:201))
    precondition(live.history.samples.count==2)
    live.invalidate()
    precondition(live.history.samples.isEmpty && live.current(at:201)==nil)
    precondition(!live.accept(transitSample(3,[movingAt(3)]),at:199))
    precondition(!live.accept(transitSample(2,[movingAt(2)]),at:202))
    precondition(live.accept(transitSample(3,[movingAt(3)]),at:202))
    precondition(live.history.samples.count==1)
}
print("V15_TRANSIT_HISTORY PASS bounded observation history, exact actor/route continuity, gaps, scope, stale receipts and local movement report")


// Spatial index must preserve the exact exhaustive projection result,
// including ambiguity, signed cell edges, off-route and global fallback.
do {
    var comparisons=0
    let lines=[
        geometry,bent,loop,opposing,polyGeometry,
        makeGeometry([SIMD2(-400,-100),SIMD2(-64,-64),SIMD2(-12,0),
                      SIMD2(64,64),SIMD2(200,0)])!,
        makeGeometry([SIMD2(-4000,-4000),SIMD2(2500,2500),
                      SIMD2(3000,2500)])!
    ]
    for line in lines {
        for i in 0...80 {
            let point=line.point(at:line.total*Double(i)/80)!
            for offset in [-13.0,-12,-0.01,0,0.01,12,13] {
                for heading in [0.0,Double.pi/2,Double.pi,-Double.pi/2] {
                    let vehicle=directedBus(position:point+SIMD2(offset,offset*0.25),
                                            heading:heading,speed:5)
                    precondition(line.locate(vehicle)==line.locate(vehicle,indexed:false),
                                 "indexed/exhaustive exact equivalence")
                    comparisons+=1
                }
            }
        }
    }
    for i in -8...8 {
        let edge=Double(i)*64
        for delta in [-1e-6,0,1e-6] {
            let vehicle=directedBus(position:SIMD2(edge+delta,12),heading:Double.pi/2)
            precondition(geometry.locate(vehicle)==geometry.locate(vehicle,indexed:false))
            comparisons+=1
        }
    }
    // Repeated source geometry can exhaust the reference budget. The
    // global fallback must still preserve ambiguity, not silently omit.
    let zigzag=(0...500).map { i in
        SIMD2(i%2==0 ? -1000.0:1000.0,Double(i)*2)
    }
    let dense=makeGeometry(zigzag)!
    for i in 0...50 {
        let point=dense.point(at:dense.total*Double(i)/50)!
        let vehicle=directedBus(position:point,heading:0,speed:0)
        precondition(dense.locate(vehicle)==dense.locate(vehicle,indexed:false))
        comparisons+=1
    }
    print("V15_TRANSIT_PROJECTION_INDEX PASS comparisons=\(comparisons)")
}
