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
