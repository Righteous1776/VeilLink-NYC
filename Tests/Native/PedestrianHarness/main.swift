import Foundation
func check(_ c:@autoclosure()->Bool,_ m:String){if !c(){fatalError(m)}}
let routes:[[Double]]=[[-100,0,100,0,1,1],[100,0,-100,0,1,0]]
let a=try V12PedestrianSimulation(rows:routes)
let b=try V12PedestrianSimulation(rows:routes)
for _ in 0..<500 {a.advance(x:0,z:0,dt:0.1,target:12);b.advance(x:0,z:0,dt:0.1,target:12)}
check(a.poses.count>0 && a.poses.count<=12,"population cap")
check(a.poses.map{$0.id}==b.poses.map{$0.id} && a.poses.map{$0.x}==b.poses.map{$0.x},"deterministic")
check(a.poses.allSatisfy{$0.z==0 && abs($0.x)<=100},"stay on route")
let count=a.spawned
for _ in 0..<30{a.advance(x:0,z:0,dt:0.1,target:0)}
check(a.spawned==count,"admission budget")
a.advance(x:1000,z:1000,dt:0.1,target:0)
check(a.poses.isEmpty && a.retired>0,"retire distant")
do{_ = try V12PedestrianSimulation(rows:[[0,0,10,0,1,1],[20,0,0,0,1,0]]);fatalError("disconnected route accepted")}catch{}
print("V12 sidewalk simulation PASS")

let far=try V12PedestrianSimulation(rows:[[-300,129,300,129,1,1],[300,129,-300,129,1,0]])
// Existing fixtures validate determinism; verify candidate cache and work bounds.
let cached=try V12PedestrianSimulation(rows:routes)
for _ in 0..<100{cached.advance(x:0,z:0,dt:0.1,target:96)}
check(cached.candidateRebuilds==1,"stable observer cell caches route candidates")
check(cached.candidateChecks<=100*UInt64(V12PedestrianSimulation.admissionScanLimit),"bounded admission")
check(cached.nearUpdates>0,"near actor work measured")
cached.advance(x:65,z:0,dt:0.1,target:96)
check(cached.candidateRebuilds==2,"cell change rebuilds candidates")
// Admit at 55 m, then move the observer far enough to exercise staggered updates.
let lod=try V12PedestrianSimulation(rows:routes)
lod.advance(x:0,z:0,dt:0.1,target:2)
check(lod.poses.count==2,"LOD fixture admission")
for _ in 0..<4{lod.advance(x:0,z:145,dt:0.1,target:0)}
check(lod.farUpdates==4 && lod.nearUpdates==0,"far actors staggered 5 Hz")
check(lod.poses.count==2,"far LOD keeps identities")
_ = far
print("V12 pedestrian budgets: cached route index, bounded admission, measured near/far work PASS")

let original=try V12PedestrianSimulation(rows:routes)
for _ in 0..<100{original.advance(x:0,z:0,dt:0.1,target:8)}
let state=original.capture()
let recreated=try V12PedestrianSimulation(rows:routes)
check(recreated.restore(state),"restore checkpoint")
check(recreated.capture()==state,"exact pedestrian state round trip")
let bad=V12PedestrianCheckpoint(people:[.init(id:1,route:999,s:0,speed:0,distance:0,visits:0,deferred:0)],nextID:2,tick:1)
check(!recreated.restore(bad) && recreated.capture()==state,"atomic invalid route rejection")
for _ in 0..<100{original.advance(x:0,z:0,dt:0.1,target:0);recreated.advance(x:0,z:0,dt:0.1,target:0)}
check(original.capture()==recreated.capture(),"continued actor identity and motion without new admissions")
print("V12 pedestrian checkpoint round trip and continuation PASS")

 // A restored pedestrian reaches a crossing, waits on denied lease, then
 // acquires it and restores the active reservation from the route ID.
 let crossingRoutes:[[Double]]=[[-10,0,0,0,1,2],[0,0,-10,0,1,0],[0,0,10,0,2,3],[10,0,0,0,2,1]]
 let crossing=try V12PedestrianSimulation(rows:crossingRoutes)
 let atCurb=V12PedestrianCheckpoint(people:[.init(id:1,route:0,s:9.99,speed:0,distance:0,visits:0,deferred:0)],nextID:2,tick:1)
 check(crossing.restore(atCurb),"curb fixture")
 crossing.advance(x:0,z:0,dt:0.1,target:0,reserveCrossing:{_ in false})
 check(crossing.crossingCount==0 && crossing.crossingWaits==1 && crossing.poses[0].x==0,"denied crossing waits at curb")
 crossing.advance(x:0,z:0,dt:0.1,target:0,reserveCrossing:{_ in true})
 check(crossing.crossingCount==1 && crossing.crossingEntries==1,"lease permits crossing")
 let onRoad=crossing.capture()
 let resumed=try V12PedestrianSimulation(rows:crossingRoutes)
 check(resumed.restore(onRoad),"restore crossing actor")
 var leases=0
 check(resumed.reserveActiveCrossings{_ in leases+=1;return true} && leases==1,"rebuild crossing lease")
 check(!resumed.reserveActiveCrossings{_ in false},"conflicting restore fails closed")
 print("V13 crossing admission, waiting and restored reservation PASS")
 // Far stale lease is retired by the existing 176 m policy before it can
 // block either population. A nearby lease must retain its actor and ID.
 check(resumed.retireOutsideObserver(x:0,z:0)==0 && resumed.crossingCount==1,"near crossing retained")
 check(resumed.retireOutsideObserver(x:1000,z:1000)==1,"stale crossing retired before lease")
 check(resumed.poses.isEmpty && resumed.crossingCount==0 && resumed.retired==1,"retirement updates visible state")
 var staleRequests=0
 check(resumed.reserveActiveCrossings{_ in staleRequests+=1;return false} && staleRequests==0,"retired crossing cannot block renewal")
 check(resumed.retireOutsideObserver(x:1000,z:1000)==0,"retirement idempotent")
 print("V15 pre-lease streaming retirement PASS")

let transit=try V12PedestrianSimulation(rows:routes)
let passengerFixture=V12PedestrianCheckpoint(people:[.init(id:3,route:0,s:100,speed:0,distance:4,visits:0,deferred:0)],nextID:4,tick:1)
check(transit.restore(passengerFixture),"transit fixture")
let stopA=V13TransitService(bus:12,token:88,doorX:0,doorZ:1)
transit.exchangeTransit([stopA],liveBuses:[12],trafficTick:18)
check(transit.passengerCount==1 && transit.poses.isEmpty && transit.boarded==1,"boarding transfers same identity")
let onboard=transit.capture()
let restoredTransit=try V12PedestrianSimulation(rows:routes)
check(restoredTransit.restore(onboard) && restoredTransit.capture()==onboard,"onboard identity checkpoint")
restoredTransit.exchangeTransit([stopA],liveBuses:[12],trafficTick:128)
check(restoredTransit.passengerCount==1,"cannot alight at same stop")
let farStop=V13TransitService(bus:12,token:208,doorX:20,doorZ:20)
restoredTransit.exchangeTransit([farStop],liveBuses:[12],trafficTick:138)
check(restoredTransit.passengerCount==1,"no sidewalk no transfer")
let stopB=V13TransitService(bus:12,token:208,doorX:20,doorZ:1)
restoredTransit.exchangeTransit([stopB],liveBuses:[12],trafficTick:148)
check(restoredTransit.passengerCount==0 && restoredTransit.poses.first?.id==3 && restoredTransit.alighted==1,"alight on valid sidewalk")
print("V13 transit identity, onboard restore and sidewalk-gated transfer PASS")

let animated=V13TransitMotion.compose(street:[],motions:transit.transitMotions,tick:18,fraction:0)
check(animated.count==1 && animated[0].id==3 && animated[0].z==0,"boarding begins at original sidewalk pose")
let middle=V13TransitMotion.compose(street:[],motions:transit.transitMotions,tick:22,fraction:0)
check(middle.count==1 && abs(middle[0].z-0.5)<0.001,"continuous boarding interpolation")
check(V13TransitMotion.compose(street:[],motions:transit.transitMotions,tick:26,fraction:0).isEmpty,"boarding visual retires")
let out=V13TransitMotion.compose(street:restoredTransit.poses,motions:restoredTransit.transitMotions,tick:148,fraction:0)
check(out.count==1 && out[0].id==3 && out[0].z==1 && out[0].elevation==0.62,"alighting starts at elevated door without duplicate actor")
check(out[0].supportBusID != nil && out[0].supportBlend==1,"alighting carries full cabin support at the start")
let finished=V13TransitMotion.compose(street:restoredTransit.poses,motions:restoredTransit.transitMotions,tick:156,fraction:0)
check(finished.count==1 && finished[0].z==0 && finished[0].elevation==0,"alighting finishes on sidewalk")
print("V13 transit render-only motion and duplicate suppression PASS")

let seated=transit.capture()
check(seated.passengers?.first?.seat==0,"stable cabin slot assigned")
let cabin=V13TransitMotion.onboard(seated.passengers![0],busX:100,busZ:200,heading:0)!
check(cabin.id==3 && abs(cabin.x-100.1)<0.001 && abs(cabin.z-204.55)<0.001 && cabin.speed==0,"cabin local pose rotates with bus")
let cabinTurn=V13TransitMotion.onboard(seated.passengers![0],busX:100,busZ:200,heading:Double.pi/2)!
check(abs(cabinTurn.x-95.45)<0.001 && abs(cabinTurn.z-200.1)<0.001,"cabin heading follows bus")
var duplicate=seated
var second=seated.passengers![0]
second = .init(id:2,bus:second.bus,boardedAt:second.boardedAt,stopToken:second.stopToken,distance:second.distance,visits:second.visits,seat:second.seat)
duplicate.passengers!.append(second)
check(!duplicate.valid,"duplicate cabin slots rejected")
print("V13 cabin slot persistence and local pose PASS")

// Player reservations share the authoritative NPC capacity. They must not
// enter the older NPC checkpoint schema or create a second passenger actor.
let reservation=try V12PedestrianSimulation(rows:routes)
check(reservation.restore(passengerFixture),"player seat fixture")
let npcCheckpoint=reservation.capture()
check(reservation.availablePlayerSeat(bus:12)==11,"front cabin slot preferred")
check(reservation.reservePlayerSeat(bus:12)==11,"single player seat acquired")
check(reservation.reservePlayerSeat(bus:24)==nil,"second player seat denied")
check(reservation.occupiedCabinSlots(bus:12)==[11],"reservation consumes capacity")
check(reservation.occupiedCabinSlots(bus:24).isEmpty,"reservation local to bus")
check(reservation.capture()==npcCheckpoint,"ephemeral reservation does not change checkpoint")
check(!reservation.restore(npcCheckpoint),"restore denied while player aboard")
check(!reservation.releasePlayerSeat(bus:24,seat:11),"wrong actor release denied")
check(!reservation.releasePlayerSeat(bus:12,seat:0),"wrong slot release denied")
reservation.exchangeTransit([stopA],liveBuses:[12],trafficTick:18)
check(reservation.occupiedCabinSlots(bus:12)==[0,11],"NPC avoids reserved slot")
check(reservation.releasePlayerSeat(bus:12,seat:11),"release exact ownership")
check(reservation.occupiedCabinSlots(bus:12)==[0],"NPC remains aboard")
check(reservation.reservePlayerSeat(bus:12)==11,"released slot reusable")
check(reservation.releasePlayerSeat(bus:12,seat:11),"release after reboarding")
let curbCandidates=reservation.passengerCurbCandidates(doorX:0,doorZ:1)
check(!curbCandidates.isEmpty&&curbCandidates.count<=12,"bounded actual curb candidates")
check(curbCandidates.allSatisfy{hypot($0.x,$0.y-1)<=2.5},"curb candidates near door")
check(curbCandidates.allSatisfy{abs($0.y)<0.0001},"uses source sidewalk, not road offset")
check(reservation.passengerCurbCandidates(doorX:10000,doorZ:10000).isEmpty,"no fabricated curb")
check(reservation.passengerCurbCandidates(doorX:.nan,doorZ:0).isEmpty,"invalid door rejected")
let crossingOnly=try V12PedestrianSimulation(rows:[[-10,0,10,0,2,1],[10,0,-10,0,2,0]])
check(crossingOnly.passengerCurbCandidates(doorX:0,doorZ:0).isEmpty,"crossing not an exit sidewalk")
print("V15 player reservation, shared cabin capacity, actual sidewalk exit candidates PASS")

let commute=V13PopulationPolicy(hour:8),night=V13PopulationPolicy(hour:23)
check(commute.phase==0 && night.phase==3 && night.target(cap:96,streetDensity:1)<commute.target(cap:96,streetDensity:1),"day/night schedule")
check(commute.target(cap:32,streetDensity:1)<=32 && commute.target(cap:96,streetDensity:0.4)<commute.target(cap:96,streetDensity:1),"pressure and spatial density")
let network:[[Double]]=[[-80,0,-20,0,1,1],[-20,0,40,0,1,2],[40,0,100,0,1,3],[100,0,40,0,1,4],[40,0,-20,0,1,5],[-20,0,-80,0,1,0]]
let scheduled=try V12PedestrianSimulation(rows:network)
check(scheduled.restore(.init(people:[.init(id:1,route:0,s:55,speed:0,distance:0,visits:0,deferred:0)],nextID:2,tick:0)),"schedule fixture")
for _ in 0..<1500{scheduled.advance(x:0,z:0,dt:0.1,target:0,hour:8)}
check(scheduled.plannedTrips>0 && scheduled.arrivals>0 && scheduled.poses.count==1,"directed schedule arrival")
let scheduleState=scheduled.capture()
let scheduledRestore=try V12PedestrianSimulation(rows:network)
check(scheduledRestore.restore(scheduleState) && scheduledRestore.capture()==scheduleState,"itinerary checkpoint")
let broken=V12PedestrianCheckpoint(people:[.init(id:1,route:0,s:1,speed:0,distance:0,visits:0,deferred:0,itinerary:.init(phase:0,path:[0,3],dwell:0,retry:5))],nextID:2,tick:0)
check(!scheduledRestore.restore(broken),"disconnected itinerary rejected")
print("V13 scheduled destinations, local density and checkpoint PASS")

let industrial=V13PopulationLandUse.Sample(park:0,industry:1,suburb:0,marsh:0)
let park=V13PopulationLandUse.Sample(park:1,industry:0,suburb:0,marsh:0)
let residential=V13PopulationLandUse.Sample(park:0,industry:0,suburb:1,marsh:0)
check(industrial.activity(phase:0)>industrial.activity(phase:3),"industry commute/night")
check(park.activity(phase:1)>park.activity(phase:3),"park day/night")
check(residential.activity(phase:3)>industrial.activity(phase:3),"residential night relative demand")
var lu=Data(repeating:0,count:1024*1664*4)
lu[0]=255;lu[1]=128;lu[2]=64;lu[3]=32
let mask=V13PopulationLandUse(data:lu)!
let first=mask.sample(x:-14000,z:-24000)!
check(first.park==1 && abs(first.industry-128.0/255)<0.0001 && abs(first.suburb-64.0/255)<0.0001 && abs(first.marsh-32.0/255)<0.0001,"original RGBA order")
check(mask.sample(x:18000,z:0)==nil && mask.sample(x:0,z:28000)==nil && mask.sample(x:.nan,z:0)==nil,"land-use bounds")
check(V13PopulationLandUse(data:Data())==nil,"land-use byte span")
print("V13 source land-use channels and area demand PASS")

let liveSchedule=try V12PedestrianSimulation(rows:network)
for _ in 0..<200{liveSchedule.advance(x:0,z:0,dt:0.1,target:24,hour:8)}
let savedSchedule=liveSchedule.capture()
let continuedSchedule=try V12PedestrianSimulation(rows:network)
check(continuedSchedule.restore(savedSchedule) && continuedSchedule.capture()==savedSchedule,"scheduler cursor round trip")
for _ in 0..<300{
    liveSchedule.advance(x:0,z:0,dt:0.1,target:24,hour:8)
    continuedSchedule.advance(x:0,z:0,dt:0.1,target:24,hour:8)
}
check(liveSchedule.capture()==continuedSchedule.capture(),"identical schedule/admission continuation")
let shortGoal=try V12PedestrianSimulation(rows:[[0,0,0.1,0,1,1],[0.1,0,0,0,1,0]])
let shortPlan=V12PedestrianCheckpoint(people:[.init(id:1,route:0,s:0,speed:0,distance:0,visits:0,deferred:0,itinerary:.init(phase:0,path:[0],dwell:0,retry:0))],nextID:2,tick:0)
check(shortGoal.restore(shortPlan),"short goal fixture")
shortGoal.advance(x:0,z:0,dt:0.1,target:0,hour:8)
check(abs(shortGoal.poses[0].x-0.05)<0.000001,"short goal midpoint clamp")
shortGoal.advance(x:0,z:0,dt:0.1,target:0,hour:8)
check(shortGoal.arrivals==1 && shortGoal.poses[0].speed==0,"short goal dwell")
shortGoal.advance(x:0,z:0,dt:0.1,target:0,hour:23)
check(shortGoal.capture().people[0].itinerary?.dwell==19,"phase change preserves active dwell")
print("V13 schedule continuation and short destination boundary PASS")

let parkingWalk=try V12PedestrianSimulation(rows:[[0,0,100,0,1,1],[100,0,0,0,1,0]])
check(parkingWalk.restore(.init(people:[.init(id:1,route:0,s:10,speed:0,distance:0,visits:0,deferred:0)],nextID:2,tick:0)),"parked obstacle fixture")
let parkedCircle=V13PedestrianObstacle(x:15,z:0,radius:1.2)
for _ in 0..<120{parkingWalk.advance(x:0,z:0,dt:0.1,target:0,parkedObstacles:[parkedCircle])}
check(parkingWalk.poses[0].x<=13.25 && parkingWalk.poses[0].x>12,"pedestrian holds before parked footprint")
for _ in 0..<100{parkingWalk.advance(x:0,z:0,dt:0.1,target:0)}
check(parkingWalk.poses[0].x>15,"pedestrian continues after parked entity removed")
print("V13 parked obstacle pedestrian approach and release PASS")
