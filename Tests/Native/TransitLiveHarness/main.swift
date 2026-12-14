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
precondition(geometry.locate(directedBus(position:.zero,speed:0,dwell:50,door:1,origin:2,destination:1,lane:2)) == .rejected(.wrongDirection))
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
