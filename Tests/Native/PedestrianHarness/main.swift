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
 check(resumed.activeCrossingRoutes.count==1,"one active corridor")
 let corridor=resumed.activeCrossingRoutes[0]
 check(corridor.crossing && corridor.ax==0 && corridor.bx==10,"original source corridor endpoints")
 var leases=0
 check(resumed.reserveActiveCrossings{_ in leases+=1;return true} && leases==1,"rebuild crossing lease")
 check(!resumed.reserveActiveCrossings{_ in false},"conflicting restore fails closed")
 print("V13 crossing admission, waiting and restored reservation PASS")
 // Far stale lease is retired by the existing 176 m policy before it can
 // block either population. A nearby lease must retain its actor and ID.
 check(resumed.retireOutsideObserver(x:0,z:0)==0 && resumed.crossingCount==1,"near crossing retained")
 check(resumed.retireOutsideObserver(x:1000,z:1000)==1,"stale crossing retired before lease")
 check(resumed.poses.isEmpty && resumed.crossingCount==0 && resumed.retired==1,"retirement updates visible state")
 check(resumed.activeCrossingRoutes.isEmpty,"retired route excluded from native transaction")
 var staleRequests=0
 check(resumed.reserveActiveCrossings{_ in staleRequests+=1;return false} && staleRequests==0,"retired crossing cannot block renewal")
 check(resumed.retireOutsideObserver(x:1000,z:1000)==0,"retirement idempotent")
 print("V15 pre-lease streaming retirement PASS")

// Exact authored sidewalk exit recovery: preserve identity, distance,
// passengers, scheduler and valid routes. No move or state publication
// occurs when any blocked actor has not completed the crossing.
do{
    let recoveryRoutes:[[Double]]=[
        [-10,0,0,0,1,1],[0,0,10,0,2,2],
        [10,0,20,0,1,3],[20,0,-10,0,1,0],
        [40,0,50,0,2,5],[50,0,60,0,1,6],
        [60,0,40,0,1,4]
    ]
    let sim=try V12PedestrianSimulation(rows:recoveryRoutes)
    let atExit=V12PedestrianCheckpoint.Person(id:1,route:1,s:10,speed:0,distance:27,visits:4,deferred:0)
    let other=V12PedestrianCheckpoint.Person(id:2,route:4,s:3,speed:0,distance:9,visits:2,deferred:0)
    let initial=V12PedestrianCheckpoint(people:[atExit,other],nextID:3,tick:7)
    check(sim.restore(initial),"completed crossing recovery setup")
    let oldPos=sim.poses
    var calls=0
    let available:(V12PedestrianRoute)->Bool={$0.ax==40}
    check(sim.recoverCompletedCrossings(available:available,curbClear:{_,_ in false},renew:{_ in calls+=1;return true})==0,"occupied curb denied")
    check(sim.capture()==initial && calls==0,"occupied curb is unchanged")
    check(sim.recoverCompletedCrossings(available:available,curbClear:{_,_ in true},renew:{rows in calls+=1;return false})==0,"native renewal rejection")
    check(sim.capture()==initial && calls==1,"failed renewal rolls back proposed Swift state")
    check(sim.recoverCompletedCrossings(available:available,curbClear:{x,z in x==10 && z==0},renew:{rows in
        calls+=1;return rows.count==1 && rows[0].ax==40
    })==1,"only completed conflicting actor corrected")
    let result=sim.capture()
    check(result.people[0].id==1 && result.people[0].route==2 && result.people[0].s==0,"same actor owns original sidewalk")
    check(result.people[0].distance==27 && result.people[0].visits==5 && result.people[1]==other,"other actor and accumulated distance retained")
    check(result.tick==7 && result.nextID==3 && sim.crossingCount==1,"no extra simulation tick or new identity")
    check(zip(sim.poses,oldPos).allSatisfy{$0.0.id==$0.1.id && $0.0.x==$0.1.x && $0.0.z==$0.1.z},"no positional relocation")
    check(sim.recoverCompletedCrossings(available:{_ in true},curbClear:{_,_ in true},renew:{_ in fatalError("unexpected renewal")})==0,"idempotent after correction")
    for position in [0.0,5.0,9.999999]{
        let mid=V12PedestrianCheckpoint.Person(id:1,route:1,s:position,speed:0,distance:27,visits:4,deferred:0)
        let state=V12PedestrianCheckpoint(people:[mid,other],nextID:3,tick:7)
        check(sim.restore(state),"midpoint restore")
        check(sim.recoverCompletedCrossings(available:available,curbClear:{_,_ in true},renew:{_ in fatalError("midpoint renewal")})==0 && sim.capture()==state,"incomplete crossing remains fail-closed")
    }
    // The live owner additionally permits exact entry rollback. Old
    // completed-only callers keep their prior semantics.
    let entry=V12PedestrianCheckpoint.Person(id:1,route:1,s:0,speed:0,distance:27,visits:4,deferred:0)
    let entryState=V12PedestrianCheckpoint(people:[entry,other],nextID:3,tick:7)
    check(sim.restore(entryState),"entry rollback setup")
    let entryPose=sim.poses[0]
    check(sim.recoverCompletedCrossings(available:available,curbClear:{_,_ in false},
        renew:{_ in fatalError("occupied entry renewal")},allowEntryRollback:true)==0,"occupied entry rejected")
    check(sim.capture()==entryState,"occupied entry unchanged")
    check(sim.recoverCompletedCrossings(available:available,curbClear:{_,_ in true},
        renew:{_ in false},allowEntryRollback:true)==0 && sim.capture()==entryState,"entry native rejection atomic")
    check(sim.recoverCompletedCrossings(available:available,curbClear:{x,z in x==0 && z==0},
        renew:{rows in rows.count==1 && rows[0].ax==40},allowEntryRollback:true)==1,"exact entry returns to authored incoming sidewalk")
    let rollback=sim.capture()
    check(rollback.people[0].route==0 && rollback.people[0].s==10 && rollback.people[0].id==entry.id,"incoming route endpoint retained")
    check(rollback.people[0].distance==entry.distance && rollback.people[0].visits==entry.visits && rollback.people[1]==other,"entry rollback preserves identity and distance")
    check(sim.poses[0].x==entryPose.x && sim.poses[0].z==entryPose.z && rollback.tick==entryState.tick,"entry rollback has zero displacement and no extra tick")
    for position in [0.000001,5.0,9.999999]{
        let mid=V12PedestrianCheckpoint.Person(id:1,route:1,s:position,speed:0,distance:27,visits:4,deferred:0)
        let state=V12PedestrianCheckpoint(people:[mid,other],nextID:3,tick:7)
        check(sim.restore(state),"partial crossing setup")
        check(sim.recoverCompletedCrossings(available:available,curbClear:{_,_ in true},
            renew:{_ in fatalError("partial crossing renewal")},allowEntryRollback:true)==0 && sim.capture()==state,"partial crossing never relocated")
    }
    let unlinked=try V12PedestrianSimulation(rows:[[0,0,10,0,2,1],[10,0,0,0,1,2],[0,0,-10,0,1,3],[-10,0,0,0,0,0]])
    let unlinkedState=V12PedestrianCheckpoint(people:[.init(id:1,route:0,s:0,speed:0,distance:0,visits:0,deferred:0)],nextID:2,tick:1)
    check(unlinked.restore(unlinkedState),"no incoming spawnable source route")
    check(unlinked.recoverCompletedCrossings(available:{_ in false},curbClear:{_,_ in true},
        renew:{_ in fatalError("unlinked recovery")},allowEntryRollback:true)==0 && unlinked.capture()==unlinkedState,"no source-linked sidewalk rejects")
    print("V15_ENTRY_CROSSING_ROLLBACK PASS zeroDisplacement=true nativeAtomic=true midCrossingRejected=true")
    // Receding lease retains the rearmost actor plus margin; a new
    // entrant restores the full corridor, and end-of-route stays valid.
    let front=V12PedestrianCheckpoint.Person(id:1,route:1,s:8,speed:0,distance:27,visits:4,deferred:0)
    let rear=V12PedestrianCheckpoint.Person(id:2,route:1,s:3,speed:0,distance:9,visits:2,deferred:0)
    let third=V12PedestrianCheckpoint.Person(id:3,route:4,s:4,speed:0,distance:12,visits:1,deferred:0)
    let moving=V12PedestrianCheckpoint(people:[front,rear,third],nextID:4,tick:8)
    check(sim.restore(moving),"receding lease setup")
    let trimmed=sim.remainingCrossingSegments
    check(trimmed.count==2 && abs(trimmed[0].ax-2.5)<1e-9 && trimmed[0].bx==10 &&
          abs(trimmed[1].ax-43.5)<1e-9 && trimmed[1].bx==50,"rearmost actor governs every route")
    check(sim.capture()==moving,"lease computation never moves actors or advances clock")
     let newEntry=V12PedestrianCheckpoint.Person(id:2,route:1,s:0,speed:0,distance:0,visits:0,deferred:0)
    let entering=V12PedestrianCheckpoint(people:[front,newEntry,third],nextID:4,tick:8)
    check(sim.restore(entering),"new entrant fixture")
    check(sim.remainingCrossingSegments[0].ax==0,"entry restores exact full route")
    let endOnly=V12PedestrianCheckpoint(people:[atExit,third],nextID:4,tick:8)
    check(sim.restore(endOnly),"exit lease fixture")
    check(sim.remainingCrossingSegments[0].ax==9.5 && sim.remainingCrossingSegments[0].bx==10,
          "endpoint retains nondegenerate protected corridor")
    print("V15_RECEDING_CROSSING_LEASE PASS rearActor=true entryFull=true immutableState=true")
    check(sim.restore(initial),"multiple conflict restore")
    check(sim.recoverCompletedCrossings(available:{_ in false},curbClear:{_,_ in true},renew:{_ in fatalError("partial renewal")})==0 && sim.capture()==initial,"second unresolved route prevents partial commit")
    // Neither strict endpoint correction nor isolated full-corridor
    // renewal resolves both conflicts. The combined proposal must be
    // accepted as one transaction before publishing any actor changes.
    check(sim.restore(initial),"mixed recovery setup")
    var proposals=[[V12PedestrianSimulation.CrossingSegment]]()
    let mixed=sim.recoverMixedCrossings(available:{_ in false},
        curbClear:{x,z in x==10 && z==0},renew:{segments in
            proposals.append(segments)
            return segments.count==1 && segments[0].ax==42.5 && segments[0].bx==50
        })
    let combined=sim.capture()
    check(mixed.accepted && mixed.corrected==1 && mixed.shortened,"mixed endpoint and suffix accepted")
    check(proposals.count==2 && proposals[0].count==1 && proposals[0][0].ax==40,"full corridor tried before suffix")
    check(combined.people[0].route==2 && combined.people[0].s==0 &&
          combined.people[1]==other && combined.tick==initial.tick && combined.nextID==initial.nextID,
          "mixed correction keeps other actor and clock unchanged")
    check(zip(sim.poses,oldPos).allSatisfy{$0.0.id==$0.1.id && $0.0.x==$0.1.x && $0.0.z==$0.1.z},
          "mixed recovery never relocates actors")
    check(sim.restore(initial),"mixed failure setup")
    proposals.removeAll()
    let rejected=sim.recoverMixedCrossings(available:{_ in false},
        curbClear:{x,_ in x==10},renew:{segments in proposals.append(segments);return false})
    check(!rejected.accepted && rejected.corrected==0 && !rejected.shortened &&
          sim.capture()==initial && proposals.count==3,"all rejected transactions preserve initial state")
    check(sim.restore(initial),"pure suffix fallback setup")
    let suffixOnly=sim.recoverMixedCrossings(available:{_ in false},
        curbClear:{x,_ in x==10},renew:{segments in
            segments.count==2 && segments[0].ax==9.5 && segments[1].ax==42.5
        })
    check(suffixOnly.accepted && suffixOnly.corrected==0 && suffixOnly.shortened &&
          sim.capture()==initial,"pure suffix alternative keeps actors unchanged")
    check(sim.restore(initial),"occupied endpoint setup")
    let occupied=sim.recoverMixedCrossings(available:{_ in false},curbClear:{_,_ in false},
        renew:{segments in segments.count==2 && segments[0].ax==9.5 && segments[1].ax==42.5})
    check(occupied.accepted && occupied.corrected==0 && sim.capture()==initial,
          "occupied curb is not transferred even when suffix recovery succeeds")
    check(sim.restore(entryState),"new entrant mixed setup")
    let entryProtected=sim.recoverMixedCrossings(available:{_ in false},curbClear:{_,_ in false},
        renew:{segments in segments.count==2 && segments[0].ax==0 && segments[1].ax==42.5})
    check(entryProtected.accepted && entryProtected.corrected==0 && entryProtected.shortened &&
          sim.capture()==entryState,"new entrant retains full corridor during mixed recovery")
    print("V15_MIXED_CROSSING_RECOVERY PASS atomic=true exactPosition=true occupiedCurb=true entryFull=true")

}
print("V15_COMPLETED_CROSSING_RECOVERY PASS exact_exit=true same_identity=true rollback=true valid_lease_retained=true")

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
let expectedShortDwell=V15CivilianIntent.make(id:1,visits:0,phase:0,rain:0)!.purpose.dwellTicks-1
check(shortGoal.capture().people[0].itinerary?.dwell==expectedShortDwell,"phase change preserves active dwell")
print("V13 schedule continuation and short destination boundary PASS")

let parkingWalk=try V12PedestrianSimulation(rows:[[0,0,100,0,1,1],[100,0,0,0,1,0]])
check(parkingWalk.restore(.init(people:[.init(id:1,route:0,s:10,speed:0,distance:0,visits:0,deferred:0)],nextID:2,tick:0)),"parked obstacle fixture")
let parkedCircle=V13PedestrianObstacle(x:15,z:0,radius:1.2)
for _ in 0..<120{parkingWalk.advance(x:0,z:0,dt:0.1,target:0,parkedObstacles:[parkedCircle])}
check(parkingWalk.poses[0].x<=13.25 && parkingWalk.poses[0].x>12,"pedestrian holds before parked footprint")
for _ in 0..<100{parkingWalk.advance(x:0,z:0,dt:0.1,target:0)}
check(parkingWalk.poses[0].x>15,"pedestrian continues after parked entity removed")
print("V13 parked obstacle pedestrian approach and release PASS")


// V15 civilian destination planning: the live simulation uses the same
// bounded weighted directed search tested here.
func route(_ ax:Double,_ az:Double,_ bx:Double,_ bz:Double,
           _ links:[Int],crossing:Bool=false,spawnable:Bool=true)->V12PedestrianRoute{
    .init(ax:ax,az:az,bx:bx,bz:bz,length:hypot(bx-ax,bz-az),
          spawnable:spawnable,crossing:crossing,links:links)
}
let fork:[V12PedestrianRoute]=[
    route(0,0,10,0,[1,2]),
    route(10,0,40,0,[3],crossing:true,spawnable:false),
    route(10,0,10,40,[4]),
    route(40,0,75,0,[5]),
    route(10,40,40,40,[6]),
    route(75,0,0,0,[0]),
    route(40,40,0,0,[0])
]
let fixed=V15CivilianIntent(purpose:.recreation,heading:0,desiredDistance:60,
                           crossingPenalty:18,maxWalkingDistance:260,phase:1)
let query=V15CivilianRoutePlanner.Query(actor:1,route:0,offset:0,origin:.zero,intent:fixed,rain:0)
let firstPlan=V15CivilianRoutePlanner.plan(query,routes:fork,occupiedGoals:[:],
                                          landUse:{_,_ in nil},density:{_,_ in 0.7})
check(firstPlan.found && firstPlan.valid,"weighted plan")
check(firstPlan.path.first==0 && firstPlan.path.last==firstPlan.goal,"exact route chain")
for (one,two) in zip(firstPlan.path,firstPlan.path.dropFirst()){
    check(fork[one].links.contains(two),"no invented link")
}
check(fork[firstPlan.goal!].spawnable && !fork[firstPlan.goal!].crossing,"only sidewalk goal")
let reordered=fork.map{route($0.ax,$0.az,$0.bx,$0.bz,Array($0.links.reversed()),
                             crossing:$0.crossing,spawnable:$0.spawnable)}
let reorderedPlan=V15CivilianRoutePlanner.plan(query,routes:reordered,occupiedGoals:[:],
                                               landUse:{_,_ in nil},density:{_,_ in 0.7})
check(firstPlan==reorderedPlan,"stable link order")
let congested=V15CivilianRoutePlanner.plan(query,routes:fork,
    occupiedGoals:[firstPlan.goal!:12],landUse:{_,_ in nil},density:{_,_ in 0.7})
check(congested.found && congested.goal != firstPlan.goal,"congested goal preference")
let invalidQuery=V15CivilianRoutePlanner.Query(actor:1,route:0,offset:11,origin:.zero,intent:fixed,rain:0)
check(!V15CivilianRoutePlanner.plan(invalidQuery,routes:fork,occupiedGoals:[:],
                                  landUse:{_,_ in nil},density:{_,_ in 1}).found,"offset bound")
let crossingQuery=V15CivilianRoutePlanner.Query(actor:1,route:1,offset:0,origin:SIMD2(10,0),intent:fixed,rain:0)
check(!V15CivilianRoutePlanner.plan(crossingQuery,routes:fork,occupiedGoals:[:],
                                  landUse:{_,_ in nil},density:{_,_ in 1}).found,"no midcrossing replan")

var phasePurposes=[Set<V15CivilianPurpose>]()
for phase in 0...3{
    var purposes=Set<V15CivilianPurpose>()
    for id in UInt32(1)...UInt32(512){
        let dry=V15CivilianIntent.make(id:id,visits:4,phase:phase,rain:0)!
        let wet=V15CivilianIntent.make(id:id,visits:4,phase:phase,rain:1)!
        check(dry.valid && wet.valid,"intent domain")
        check(dry==V15CivilianIntent.make(id:id,visits:4,phase:phase,rain:0),"stable identity")
        check(dry.purpose==wet.purpose && dry.heading==wet.heading,"weather changes preference, not identity")
        check(wet.desiredDistance<dry.desiredDistance &&
              wet.maxWalkingDistance<dry.maxWalkingDistance &&
              wet.crossingPenalty>dry.crossingPenalty,"rain preference")
        purposes.insert(dry.purpose)
    }
    check(purposes.count>=3,"phase archetype diversity")
    phasePurposes.append(purposes)
}
check(phasePurposes[0].contains(.commute) && !phasePurposes[3].contains(.commute),"commute phase")
check(phasePurposes[1].contains(.recreation) && phasePurposes[3].contains(.eveningWalk),"day night diversity")
check(V15CivilianIntent.make(id:0,visits:0,phase:0,rain:0)==nil,"invalid actor")
check(V15CivilianIntent.make(id:1,visits:0,phase:4,rain:0)==nil,"invalid phase")
check(V15CivilianIntent.make(id:1,visits:0,phase:0,rain:.nan)==nil,"invalid weather")

// Stress a large local fan-out without generating independent NPCs.
var fan=[route(0,0,10,0,Array(1...400))]
for index in 1...400{
    let angle=Double(index)*Double.pi/200
    fan.append(route(10,0,10+80*cos(angle),80*sin(angle),[0]))
}
let limited=V15CivilianRoutePlanner.plan(query,routes:fan,occupiedGoals:[:],
                                       landUse:{_,_ in nil},density:{_,_ in 1})
check(limited.valid && limited.expanded<=128 && limited.discovered<=256,"planner budget")
check(limited.discovered==256,"frontier bounded under fanout")

let liveWet=try V12PedestrianSimulation(rows:network)
let replayWet=try V12PedestrianSimulation(rows:network)
for i in 0..<900{
    let hour=i<300 ? 8.0:i<600 ? 13.0:19.0
    let rain=i<450 ? 0.0:0.9
    liveWet.advance(x:0,z:0,dt:0.1,target:18,hour:hour,rain:rain)
    replayWet.advance(x:0,z:0,dt:0.1,target:18,hour:hour,rain:rain)
    if i%30==0{
        check(liveWet.capture()==replayWet.capture(),"weather/phase deterministic simulation")
        check(liveWet.civilianActivities==replayWet.civilianActivities,"activity identity parity")
        check(liveWet.poses.count+liveWet.passengerCount<=18,"no additional actors")
    }
}
check(liveWet.itineraryExpanded<=900*128 && liveWet.itineraryDiscovered<=900*256,"runtime planner work")
let wetState=liveWet.capture()
let wetRestore=try V12PedestrianSimulation(rows:network)
check(wetRestore.restore(wetState),"weather schedule restore")
check(wetRestore.civilianActivities==liveWet.civilianActivities,"restore active activity IDs")
for _ in 0..<120{
    liveWet.advance(x:0,z:0,dt:0.1,target:18,hour:19,rain:0.9)
    wetRestore.advance(x:0,z:0,dt:0.1,target:18,hour:19,rain:0.9)
}
check(liveWet.capture()==wetRestore.capture(),"weather itinerary save continuation")

// Exact activity lifetime is derived from committed dwell state, never
// spawned merely by previewing a destination or by standing on a crossing.
let eventRoute=[route(0,0,20,0,[1]),route(20,0,0,0,[0])]
let eventState=V12PedestrianCheckpoint(people:[
    .init(id:1,route:0,s:10,speed:0,distance:10,visits:2,deferred:0,
          itinerary:.init(phase:1,path:[0],dwell:3,retry:0))
],nextID:2,tick:5)
let events=V15CivilianActivity.snapshot(eventState,routes:eventRoute)
check(events.count==1 && events[0].remainingTicks==3 && events[0].position==SIMD2(10,0),"actual dwell event")
let eventSim=try V12PedestrianSimulation(rows:[[0,0,20,0,1,1],[20,0,0,0,1,0]])
check(eventSim.restore(eventState),"event checkpoint")
for remaining in [2,1]{
    eventSim.advance(x:0,z:0,dt:0.1,target:0,hour:13,rain:1)
    check(eventSim.civilianActivities.first?.id==events[0].id,"stable event ID")
    check(eventSim.civilianActivities.first?.remainingTicks==remaining,"event counts committed ticks")
}
eventSim.advance(x:0,z:0,dt:0.1,target:0,hour:13,rain:1)
check(eventSim.civilianActivities.isEmpty,"event expires on dwell completion")
print("V15 civilian weighted directed itinerary, weather diversity, bounded search, activity lifecycle and checkpoint PASS")


// The event journal tracks the exact owner transitions rather than treating
// actor retirement, boarding or restore as successful activity completion.
check(eventSim.civilianEvents.active.isEmpty,"completed restored activity removed")
check(eventSim.civilianEvents.totals.completed==1 &&
      eventSim.civilianEvents.totals.began==0,"restore never replays start")
check(eventSim.civilianEvents.recent.last?.reason == .completed,"committed completion receipt")

let retiredEvent=try V12PedestrianSimulation(rows:[[0,0,20,0,1,1],[20,0,0,0,1,0]])
check(retiredEvent.restore(eventState),"retirement activity restore")
check(retiredEvent.civilianEvents.consistent(with:retiredEvent.civilianActivities),"restored active journal")
check(retiredEvent.retireOutsideObserver(x:1000,z:1000)==1,"activity owner retired")
check(retiredEvent.civilianEvents.totals.streamedOut==1 &&
      retiredEvent.civilianEvents.totals.completed==0,"retirement is not completion")
check(retiredEvent.civilianEvents.active.isEmpty && retiredEvent.civilianEvents.consistent(with:[]),"retired event absent")

let boardedEvent=try V12PedestrianSimulation(rows:[[0,0,20,0,1,1],[20,0,0,0,1,0]])
let boardState=V12PedestrianCheckpoint(people:[
    .init(id:3,route:0,s:10,speed:0,distance:10,visits:2,deferred:0,
          itinerary:.init(phase:1,path:[0],dwell:3,retry:0))
],nextID:4,tick:5)
check(boardedEvent.restore(boardState),"board activity restore")
boardedEvent.exchangeTransit([.init(bus:12,token:5,doorX:10,doorZ:1)],
                             liveBuses:[12],trafficTick:18)
check(boardedEvent.passengerCount==1,"existing native transfer")
check(boardedEvent.civilianEvents.totals.boarded==1 &&
      boardedEvent.civilianEvents.totals.completed==0,"boarding closes activity without false completion")
check(boardedEvent.civilianEvents.consistent(with:boardedEvent.civilianActivities),"boarding reconciled")

var journal=V15CivilianEventJournal()
let event=events[0]
check(journal.restore([],tick:10),"empty scope")
check(!journal.begin(event,tick:9),"stale event tick")
check(journal.begin(event,tick:10),"start exact identity")
check(!journal.begin(event,tick:10),"duplicate start")
check(!journal.end(actor:2,reason:.completed,tick:10),"unknown actor cannot end")
check(!journal.end(actor:event.id.actor,reason:.began,tick:10),"invalid ending")
check(!journal.end(actor:event.id.actor,reason:.completed,tick:9),"stale end")
check(journal.end(actor:event.id.actor,reason:.completed,tick:11),"exact actor completion")
check(!journal.end(actor:event.id.actor,reason:.completed,tick:11),"duplicate completion")
for i in 0..<100{
    let activity=V15CivilianActivity(id:.init(actor:UInt32(i+10),visits:0,route:0,phase:0),
                                     purpose:.commute,position:.zero,remainingTicks:20)
    check(journal.begin(activity,tick:UInt64(i*2+12)),"bounded receipt start")
    check(journal.end(actor:activity.id.actor,reason:.completed,tick:UInt64(i*2+13)),"bounded receipt end")
}
check(journal.recent.count==64 && journal.active.isEmpty,"ring capacity")
check(journal.recent.last?.sequence==202 && journal.recent.first?.sequence==139,"monotonic receipt sequence")
check(journal.totals.began==101 && journal.totals.completed==101,"complete counters")
let previous=journal.recent
check(!journal.restore([event,event],tick:1000) && journal.recent==previous,"atomic duplicate restore rejection")
check(journal.restore([event],tick:1000) && journal.recent.isEmpty &&
      journal.totals==V15CivilianEventJournal.Totals(),"new scope never replays history")
check(journal.consistent(with:[event]),"seed active identity")
let changedPurpose=V15CivilianActivity(id:event.id,purpose:event.purpose == .commute ? .recreation:.commute,
                                      position:event.position,remainingTicks:event.remainingTicks)
check(!journal.consistent(with:[changedPurpose]),"wrong purpose rejected")
let journalSim=try V12PedestrianSimulation(rows:network)
for step in 0..<1000{
    journalSim.advance(x:0,z:0,dt:0.1,target:18,hour:step<500 ? 8:13,rain:step<500 ? 0:1)
    check(journalSim.civilianEvents.consistent(with:journalSim.civilianActivities),"runtime event/state consistency")
}
check(journalSim.civilianEvents.totals.began>0,"runtime activity events observed")
check(journalSim.civilianEvents.recent.count<=64,"bounded runtime journal")
print("V15 civilian committed event receipts: start, complete, stream, board, restore, ring and live state consistency PASS")


// Local area aggregation reflects only checkpointed sidewalk itineraries.
let areaRoutes=[route(0,0,20,0,[1]),route(20,0,40,0,[2]),
                route(40,0,0,0,[0])]
let areaState=V12PedestrianCheckpoint(people:[
    .init(id:1,route:0,s:5,speed:1,distance:5,visits:0,deferred:0,
          itinerary:.init(phase:0,path:[0,1],dwell:0,retry:0)),
    .init(id:2,route:1,s:10,speed:0,distance:30,visits:1,deferred:0,
          itinerary:.init(phase:1,path:[1],dwell:4,retry:0)),
    .init(id:3,route:2,s:4,speed:1,distance:4,visits:0,deferred:0,
          itinerary:.init(phase:3,path:[2,0],dwell:0,retry:0)),
    .init(id:4,route:0,s:0,speed:0,distance:0,visits:0,deferred:0)
],nextID:5,tick:10)
let areas=V15CivilianDestinationIndex.snapshot(state:areaState,routes:areaRoutes)
check(areas.count==2 && areas.map(\.route)==[0,1],"group by admitted goal")
check(areas[1].approaching==1 && areas[1].dwelling==1,"approaching and dwell split")
check(areas[1].position==SIMD2(30,0),"actual sidewalk midpoint")
check(areas.allSatisfy(\.valid),"area validity")
check(areas.reduce(0){$0+$1.population}==3,"unscheduled actor not counted")
var badAreaState=areaState
badAreaState=V12PedestrianCheckpoint(people:[
    .init(id:1,route:0,s:0,speed:0,distance:0,visits:0,deferred:0,
          itinerary:.init(phase:0,path:[0,2],dwell:0,retry:0))
],nextID:2,tick:10)
check(V15CivilianDestinationIndex.snapshot(state:badAreaState,routes:areaRoutes).isEmpty,"unlinked goal rejected")

let localSnapshot=V15CivilianLocalSnapshot(tick:10,destinations:areas,
    events:.init(),scheduled:3,population:4,onboard:0,plannedTrips:3,arrived:1)
check(localSnapshot.valid,"local snapshot")
let areaCell=V15CivilianAreaCell(SIMD2<Double>(30,0))!
check(localSnapshot.qualified(observer:.zero,ready:[]).isEmpty,"no unmatched resident area")
check(localSnapshot.qualified(observer:.zero,ready:[areaCell])==areas,"resident area match")
check(localSnapshot.qualified(observer:SIMD2(500,0),ready:[areaCell]).isEmpty,"observer range")
check(V15CivilianAreaCell(SIMD2(-0.1,-64.1))==V15CivilianAreaCell(x:-1,z:-2),"signed cell coordinates")
check(V15CivilianAreaCell(SIMD2(.nan,0))==nil,"invalid coordinate")

func areaObservation(epoch:UInt64=2,frame:UInt64=1,at:Double=100,
                     visible:[V15CivilianDestination]=areas)->V15CivilianAreaObservation{
    .init(epoch:epoch,frame:frame,observedAt:at,observer:.zero,worldHour:8,
          snapshot:localSnapshot,visible:visible)
}
let areaSample=areaObservation()
check(areaSample.valid && areaSample.fresh(now:101,scope:2),"fresh committed observation")
check(!areaSample.fresh(now:103,scope:2),"expired observation")
check(!areaSample.fresh(now:99,scope:2),"future observation")
check(!areaSample.fresh(now:101,scope:1),"wrong scope")
check(!areaSample.fresh(now:101,scope:2,maximumAge:100),"unbounded freshness denied")
check(!areaObservation(visible:[areas[0],areas[0]]).valid,"duplicate area")
check(areaSample.rows(observer:.zero,sort:.nearest).map(\.id)==[0,1],"nearest sort")
check(areaSample.rows(observer:.zero,sort:.active).map(\.id)==[1,0],"dwell sort")
check(areaSample.rows(observer:.zero,sort:.approaching,limit:1).count==1,"bounded report")
check(areaSample.rows(observer:SIMD2(1000,0),sort:.nearest).isEmpty,"out of range")
check(areaSample.purposes.values.reduce(0,+)==3,"visible purpose totals")
var mailbox=V15CivilianAreaMailbox()
check(mailbox.accept(areaSample),"first qualified receipt")
check(!mailbox.accept(areaSample),"duplicate receipt rejected")
check(mailbox.destination(route:1,observed:areaSample,player:.zero,now:101,scope:2)==SIMD2(30,0),"exact map target")
check(mailbox.destination(route:10,observed:areaSample,player:.zero,now:101,scope:2)==nil,"unknown map target")
check(mailbox.destination(route:1,observed:areaSample,player:SIMD2(500,0),now:101,scope:2)==nil,"out of range selection")
check(mailbox.destination(route:1,observed:areaSample,player:.zero,now:103,scope:2)==nil,"stale selection")
check(mailbox.invalidate(epoch:2,frame:2),"invalid presentation consumes frame")
check(mailbox.current(now:101,scope:2)==nil && !mailbox.accept(areaSample),"no resurrection")
let nextArea=areaObservation(epoch:3,frame:1,at:105)
check(mailbox.accept(nextArea),"new epoch")
check(!mailbox.invalidate(epoch:2,frame:999),"old epoch cannot erase")
check(mailbox.destination(route:1,observed:areaSample,player:.zero,now:105,scope:3)==nil,"no old selection")
check(mailbox.destination(route:1,observed:nextArea,player:.zero,now:105,scope:3)==SIMD2(30,0),"new exact target")
print("V15 local civilian areas: actual directed goals, aggregate purposes, matched residency, frame freshness and static map target PASS")


// Event history is derived from real committed journal receipts. A
// successful arrival, stream retirement and bus transfer stay distinct.
let eventGroups=V15CivilianEventGroup.snapshot(receipts:journal.recent,routes:eventRoute)
check(eventGroups.isEmpty,"restored journal has no replayed receipts")
let actualGroups=V15CivilianEventGroup.snapshot(receipts:retiredEvent.civilianEvents.recent,routes:eventRoute)
check(actualGroups.count==1 && actualGroups[0].id.reason == .streamedOut,"streamed out reason preserved")
let transferGroups=V15CivilianEventGroup.snapshot(receipts:boardedEvent.civilianEvents.recent,routes:eventRoute)
check(transferGroups.count==1 && transferGroups[0].id.reason == .boarded,"boarding reason preserved")
let completedGroups=V15CivilianEventGroup.snapshot(receipts:eventSim.civilianEvents.recent,routes:eventRoute)
check(completedGroups.count==1 && completedGroups[0].id.reason == .completed,"committed end reason")
let one=V15CivilianEventJournal.Receipt(id:.init(actor:1,visits:0,route:0,phase:1),
    purpose:.errands,reason:.began,tick:100,sequence:1)
let two=V15CivilianEventJournal.Receipt(id:.init(actor:2,visits:0,route:0,phase:1),
    purpose:.errands,reason:.began,tick:100,sequence:2)
let three=V15CivilianEventJournal.Receipt(id:.init(actor:1,visits:0,route:0,phase:1),
    purpose:.errands,reason:.completed,tick:103,sequence:3)
let grouped=V15CivilianEventGroup.snapshot(receipts:[one,two,three],routes:areaRoutes)
check(grouped.count==2 && grouped[0].id.reason == .completed && grouped[1].count==2,"aggregate same tick and purpose")
check(grouped[1].lastSequence==2 && grouped[0].lastSequence==3,"actual sequence order")
check(V15CivilianEventGroup.snapshot(receipts:[two,one],routes:areaRoutes).isEmpty,"reject out of order source")
check(V15CivilianEventGroup.snapshot(receipts:[one,one],routes:areaRoutes).isEmpty,"reject duplicate receipt")
let feedSnapshot=V15CivilianLocalSnapshot(tick:110,destinations:areas,events:.init(),
    scheduled:3,population:4,onboard:0,plannedTrips:3,arrived:1,eventFeed:grouped)
let feed=V15CivilianEventFeed(snapshot:feedSnapshot,observer:.zero,ready:[areaCell])
check(feed.valid && feed.groups==grouped,"qualified event feed")
check(feed.count(reason:.began)==2 && feed.count(reason:.completed)==1,"event count semantics")
check(feed.filtered(.completed).count==1 && feed.filtered(.boarded).isEmpty,"event filter")
check(abs(feed.elapsed(grouped[0])!-0.7)<1e-8,"simulated elapsed not wall time")
check(V15CivilianEventFeed(snapshot:feedSnapshot,observer:.zero,ready:[]).groups.isEmpty,"events require loaded area")
check(V15CivilianEventFeed(snapshot:feedSnapshot,observer:SIMD2(1000,0),ready:[areaCell]).groups.isEmpty,"events require local area")
let expiredSnapshot=V15CivilianLocalSnapshot(tick:500,destinations:areas,events:.init(),
    scheduled:3,population:4,onboard:0,plannedTrips:3,arrived:1,eventFeed:grouped)
check(V15CivilianEventFeed(snapshot:expiredSnapshot,observer:.zero,ready:[areaCell]).groups.isEmpty,"old events expire")
let qualifiedFeed=V15CivilianAreaObservation(epoch:4,frame:1,observedAt:100,observer:.zero,
    worldHour:8,snapshot:feedSnapshot,visible:areas,feed:feed)
check(qualifiedFeed.valid,"event observation exact source")
let staleFeed=V15CivilianAreaObservation(epoch:4,frame:2,observedAt:100,observer:.zero,
    worldHour:8,snapshot:expiredSnapshot,visible:areas,feed:feed)
check(!staleFeed.valid,"stale feed tick rejected")
var stableMailbox=V15CivilianAreaMailbox()
check(stableMailbox.accept(areaSample),"first observation")
let newerArea=areaObservation(frame:2,at:101)
check(stableMailbox.accept(newerArea),"new source frame")
check(stableMailbox.destination(route:1,observed:areaSample,player:.zero,now:101,scope:2)==SIMD2(30,0),"new receipt revalidates static target")
let removedArea=areaObservation(frame:3,at:101.5,visible:[areas[0]])
check(stableMailbox.accept(removedArea),"area no longer qualified")
check(stableMailbox.destination(route:1,observed:newerArea,player:.zero,now:101.5,scope:2)==nil,"retired target cannot navigate")
print("V15 civilian qualified event feed, committed reasons, local expiry and stable area revalidation PASS")


// A cached area snapshot is invalidated by an actual actor tick or by a
// transfer/stream retirement outside the ordinary walking update.
let keyed=try V12PedestrianSimulation(rows:routes)
check(keyed.restore(passengerFixture),"cache fixture")
let initialKey=keyed.civilianSnapshotKey
keyed.advance(x:0,z:0,dt:0.01,target:0)
check(keyed.civilianSnapshotKey==initialKey,"substep does not rebuild source snapshot")
keyed.exchangeTransit([stopA],liveBuses:[12],trafficTick:18)
let boardedKey=keyed.civilianSnapshotKey
check(boardedKey != initialKey && boardedKey.tick==initialKey.tick,"transfer invalidates even without pedestrian tick")
keyed.exchangeTransit([],liveBuses:[],trafficTick:19)
check(keyed.civilianSnapshotKey != boardedKey,"retired passenger invalidates")
let beforeTick=keyed.civilianSnapshotKey
keyed.advance(x:0,z:0,dt:0.1,target:0)
check(keyed.civilianSnapshotKey.tick>beforeTick.tick,"committed tick invalidates")
print("V15 civilian snapshot key follows committed simulation ticks and out-of-step transfers PASS")


// Two otherwise individually clear moves can conflict when committed
// during the same simulation tick. Preserve one reservation atomically.
do {
    typealias Reservations=V15PedestrianTickReservations
    typealias Movement=Reservations.Movement
    let a=Movement(actor:1,start:SIMD2(-0.54,0),end:SIMD2(-0.43,0))
    let b=Movement(actor:2,start:SIMD2(0,-0.54),end:SIMD2(0,-0.43))
    check(a.valid && b.valid,"bounded fixture")
    check(hypot(a.end.x-b.start.x,a.end.y-b.start.y)>0.65,"old snapshot alone clears A")
    check(hypot(b.end.x-a.start.x,b.end.y-a.start.y)>0.65,"old snapshot alone clears B")
    check(Reservations.minimumSeparation(a,b)!<0.65,"simultaneous endpoints conflict")
    var reservations=Reservations()
    check(reservations.reserve(a),"first movement reserved")
    check(!reservations.reserve(b),"second movement rejected")
    check(reservations.count==1 && reservations.accepted(1)==a,"accepted move unchanged")
    check(reservations.checks>0 && reservations.rejected==1,"diagnostic counters")
    let adjusted=Movement(actor:1,start:a.start,end:SIMD2(-0.40,0))
    check(reservations.reserve(adjusted),"replace same actor at same start")
    check(reservations.count==1 && reservations.accepted(1)==adjusted,"one reservation per actor")
    check(!reservations.reserve(.init(actor:1,start:SIMD2(-0.55,0),end:SIMD2(-0.40,0))),"cannot change original start")
    check(reservations.accepted(1)==adjusted,"failed replacement is atomic")
    check(!reservations.reserve(.init(actor:3,start:.zero,end:SIMD2(100,0))),"reject unbounded movement")
    check(!reservations.reserve(.init(actor:3,start:SIMD2(.nan,0),end:.zero)),"reject nonfinite movement")
    check(!reservations.reserve(.init(actor:0,start:.zero,end:.zero)),"reject invalid identity")

    let closeA=Movement(actor:3,start:SIMD2(-0.1,0),end:SIMD2(-0.3,0))
    let closeB=Movement(actor:4,start:SIMD2(0.1,0),end:SIMD2(0.3,0))
    var legacy=Reservations()
    check(legacy.reserve(closeA) && legacy.reserve(closeB),"existing overlap may separate")
    let converge=Movement(actor:4,start:closeB.start,end:SIMD2(-0.25,0))
    check(!legacy.reserve(converge),"existing overlap cannot worsen")
    check(legacy.accepted(4)==closeB,"legacy reservation preserved")

    // Closest distance can occur strictly between the two endpoints.
    let crossingA=Movement(actor:5,start:SIMD2(-0.3,-0.35),end:SIMD2(0.3,-0.35))
    let crossingB=Movement(actor:6,start:SIMD2(0.3,0.35),end:SIMD2(-0.3,0.35))
    check(abs(Reservations.minimumSeparation(crossingA,crossingB)!-0.7)<1e-9,"continuous minimum")
    let acrossCellA=Movement(actor:7,start:SIMD2(-0.38,0),end:SIMD2(-0.2,0))
    let acrossCellB=Movement(actor:8,start:SIMD2(0.38,0),end:SIMD2(0.2,0))
    var edge=Reservations()
    check(edge.reserve(acrossCellA),"signed cell first")
    check(!edge.reserve(acrossCellB),"neighbor cell conflict")

    var full=Reservations()
    for i in 1...96{
        let point=SIMD2(Double(i)*3,0)
        check(full.reserve(.init(actor:UInt32(i),start:point,end:point)),"bounded capacity")
    }
    check(full.count==96,"exact reservation capacity")
    check(!full.reserve(.init(actor:97,start:SIMD2(1000,0),end:SIMD2(1000,0))),"capacity cannot grow")
    check(full.reserve(.init(actor:1,start:SIMD2(3,0),end:SIMD2(3.1,0))),"existing owner can replace at capacity")
    print("V15_PEDESTRIAN_RESERVATION_VALUE PASS atomic movement, signed cells, overlap, continuous separation and capacity")
}

do {
    // Two perpendicular pedestrian-only tracks; no crossing lease
    // is introduced or bypassed by the local space reservation.
    let junction:[[Double]]=[
        [-10,0,10,0,1,1],[10,0,-10,0,1,0],
        [0,-10,0,10,1,3],[0,10,0,-10,1,2]
    ]
    let initial=V12PedestrianCheckpoint(people:[
        .init(id:1,route:0,s:9.46,speed:0,distance:0,visits:0,deferred:0),
        .init(id:2,route:2,s:9.46,speed:0,distance:0,visits:0,deferred:0)
    ],nextID:3,tick:0)
    let first=try V12PedestrianSimulation(rows:junction)
    let replay=try V12PedestrianSimulation(rows:junction)
    check(first.restore(initial) && replay.restore(initial),"same tick initial state")
    first.advance(x:0,z:0,dt:0.1,target:0)
    replay.advance(x:0,z:0,dt:0.1,target:0)
    check(first.capture()==replay.capture(),"deterministic competing claims")
    check(first.poses.count==2 && first.reservationConflicts>0,"conflict observed")
    let result=first.poses
    check(hypot(result[0].x-result[1].x,result[0].z-result[1].z)>=0.65-1e-8,"no new overlap")
    check(result.filter{$0.distance>0}.count==1,"one candidate moves")
    check(first.crossingEntries==0,"does not invent crossing authority")

    let checkpoint=first.capture()
    let recovered=try V12PedestrianSimulation(rows:junction)
    check(recovered.restore(checkpoint),"resume from committed tick")
    for _ in 0..<50 {
        first.advance(x:0,z:0,dt:0.1,target:0)
        recovered.advance(x:0,z:0,dt:0.1,target:0)
        check(first.capture()==recovered.capture(),"same rotating order after restore")
        let poses=first.poses
        check(poses.count==2,"preserve both actor IDs")
        check(hypot(poses[0].x-poses[1].x,poses[0].z-poses[1].z)>=0.65-1e-8,"preserve minimum spacing")
    }
    print("V15_PEDESTRIAN_RESERVATION_RUNTIME PASS simultaneous convergence, deterministic priority and checkpoint replay")
}

do {
    let sidewalk:[[Double]]=[[-10,0,10,0,1,1],[10,0,-10,0,1,0]]
    let headOn=V12PedestrianCheckpoint(people:[
        .init(id:1,route:0,s:9.65,speed:0,distance:0,visits:0,deferred:0),
        .init(id:2,route:1,s:9.65,speed:0,distance:0,visits:0,deferred:0)
    ],nextID:3,tick:0)
    let walk=try V12PedestrianSimulation(rows:sidewalk)
    check(walk.restore(headOn),"head-on exact sidewalk fixture")
    let initial=walk.poses
    walk.advance(x:0,z:4,dt:0.1,target:0)
    check(walk.headOnYields==1,"higher ID yields on exact authored reverse")
    let redirected=walk.capture()
    check(redirected.people.count==2 && redirected.people.allSatisfy{$0.route==0},"one shared forward direction")
    check(redirected.people.first?.id==1 && redirected.people.last?.id==2,"identity and order preserved")
    check(walk.poses[1].x>initial[1].x && walk.poses[1].distance>0,"retreat is real motion")
    check(walk.poses[1].x-initial[1].x<=0.15,"bounded single tick retreat")
    let replay=try V12PedestrianSimulation(rows:sidewalk)
    check(replay.restore(redirected),"redirected route checkpoint is valid")
    for _ in 0..<35{
        walk.advance(x:0,z:4,dt:0.1,target:0)
        replay.advance(x:0,z:4,dt:0.1,target:0)
        check(walk.capture()==replay.capture(),"deterministic recovery and checkpoint replay")
        check(walk.poses.count==2 && walk.poses[1].x-walk.poses[0].x>=0.65-1e-8,"safe separation")
    }
    check(walk.poses.allSatisfy{$0.distance>2},"both actors actually resume walking")
    check(walk.headOnYields==1 && walk.crossingEntries==0 && walk.retired==0 && walk.spawned==0,"no repeated reversal or replacement")

    let playerBlocked=try V12PedestrianSimulation(rows:sidewalk)
    check(playerBlocked.restore(headOn),"player blocked retreat fixture")
    playerBlocked.advance(x:1.2,z:0,dt:0.1,target:0,playerRadius:0.35)
    check(playerBlocked.headOnYields==0 && playerBlocked.capture().people.last?.route==1,"no retreat into player")
    let parkedBlocked=try V12PedestrianSimulation(rows:sidewalk)
    check(parkedBlocked.restore(headOn),"parked blocked retreat fixture")
    parkedBlocked.advance(x:0,z:4,dt:0.1,target:0,parkedObstacles:[.init(x:1,z:0,radius:0.3)])
    check(parkedBlocked.headOnYields==0 && parkedBlocked.capture().people.last?.route==1,"no retreat into parked obstacle")

    let street:[[Double]]=[[-10,0,10,0,2,1],[10,0,-10,0,2,0]]
    let crossing=try V12PedestrianSimulation(rows:street)
    check(crossing.restore(headOn),"active crossing fixture")
    var newLeases=0
    crossing.advance(x:0,z:4,dt:0.1,target:0,reserveCrossing:{_ in newLeases+=1;return true})
    check(crossing.headOnYields==0 && crossing.crossingCount==2 && newLeases==0,"crossing ownership cannot be reversed")

    // Previously overlapping legacy actors must separate gradually rather
    // than permanently being denied every sub-separation step.
    let overlap=V12PedestrianCheckpoint(people:[
        .init(id:1,route:0,s:10,speed:0,distance:0,visits:0,deferred:0),
        .init(id:2,route:0,s:10.3,speed:0,distance:0,visits:0,deferred:0)
    ],nextID:3,tick:0)
    let repair=try V12PedestrianSimulation(rows:sidewalk)
    check(repair.restore(overlap),"legacy overlap fixture")
    var gap=repair.poses[1].x-repair.poses[0].x
    for _ in 0..<8{
        repair.advance(x:0,z:4,dt:0.1,target:0)
        let next=repair.poses[1].x-repair.poses[0].x
        check(next>=min(gap,0.65)-1e-8,"legacy spacing never worsens below minimum")
        gap=next
    }
    check(gap>=0.65-1e-8 && repair.headOnYields==0,"same-direction overlap resolves without turnaround")
    print("V15_PEDESTRIAN_HEAD_ON PASS exact reverse, bounded retreat, replay, obstruction, crossing exclusion and overlap recovery")
}

do {
    // Two exact authored sidewalk endpoints meet at a shared corner.
    // The initial centers are clear, but both full forward steps conflict.
    // The higher identity must yield with actual bounded retreat, rather
    // than freeze both actors or invent a crossing/position.
    let corner:[[Double]]=[
        [-10,0,0,0,1,1],[0,0,-10,0,1,0],
        [0,-10,0,0,1,3],[0,0,0,-10,1,2]
    ]
    let state=V12PedestrianCheckpoint(people:[
        .init(id:1,route:0,s:9.54,speed:0,distance:0,visits:0,deferred:0),
        .init(id:2,route:2,s:9.54,speed:0,distance:0,visits:0,deferred:0)
    ],nextID:3,tick:0)
    let walk=try V12PedestrianSimulation(rows:corner)
    check(walk.restore(state),"corner fixture restore")
    var leases=0
    walk.advance(x:4,z:4,dt:0.1,target:0,reserveCrossing:{_ in leases+=1;return true})
    check(walk.junctionYields==1 && walk.headOnYields==0,"exact corner yield")
    let redirected=walk.capture()
    check(redirected.people[0].route==0 && redirected.people[1].route==3,"only higher ID acquires reverse track")
    check(walk.poses[1].z < -0.46 && walk.poses[1].distance>0 && walk.poses[1].distance<=0.15,"real corner retreat")
    let replay=try V12PedestrianSimulation(rows:corner)
    check(replay.restore(redirected),"corner checkpoint remains valid")
    for _ in 0..<35{
        walk.advance(x:4,z:4,dt:0.1,target:0)
        replay.advance(x:4,z:4,dt:0.1,target:0)
        check(walk.capture()==replay.capture(),"corner deterministic replay")
        check(walk.poses.count==2 && walk.poses.map{$0.id}==[1,2],"no identity replacement")
        check(hypot(walk.poses[0].x-walk.poses[1].x,walk.poses[0].z-walk.poses[1].z)>=0.65-1e-8,"corner minimum spacing")
    }
    check(walk.poses.allSatisfy{$0.distance>2} && walk.junctionYields==1,"both actors continue")
    check(leases==0 && walk.crossingCount==0 && walk.spawned==0 && walk.retired==0,"no unrelated side effects")
    let blockedByPlayer=try V12PedestrianSimulation(rows:corner)
    check(blockedByPlayer.restore(state),"player corner fixture")
    blockedByPlayer.advance(x:0,z:-1.2,dt:0.1,target:0,playerRadius:0.35)
    check(blockedByPlayer.junctionYields==0 && blockedByPlayer.capture().people[1].route==2,"no retreat toward player")
    let blockedByParked=try V12PedestrianSimulation(rows:corner)
    check(blockedByParked.restore(state),"parked corner fixture")
    blockedByParked.advance(x:4,z:4,dt:0.1,target:0,parkedObstacles:[.init(x:0,z:-1.2,radius:0.35)])
    check(blockedByParked.junctionYields==0 && blockedByParked.capture().people[1].route==2,"no retreat toward parked footprint")
    // A nearby but nonidentical authored corner must not grant this
    // exact-corner reversal. Normal link validation still accepts it.
    let separate:[[Double]]=[
        [-10,0,0,0,1,1],[0,0,-10,0,1,0],
        [0.02,-10,0.02,0,1,3],[0.02,0,0.02,-10,1,2]
    ]
    let unrelated=try V12PedestrianSimulation(rows:separate)
    check(unrelated.restore(state),"separate sidewalk fixture")
    unrelated.advance(x:4,z:4,dt:0.1,target:0)
    check(unrelated.junctionYields==0,"no invented shared topology")
    print("V15_PEDESTRIAN_CORNER_YIELD PASS exactCorner=true deterministic=true realRetreat=true blockedFootprint=true")
}

do{
    // Original route links permit at most 5 cm of authored endpoint
    // mismatch. That final short transfer must also obey player clearance.
    let rows:[[Double]]=[[-10,0,0,0,1,1],[0.04,0,-10,0,1,0]]
    let walk=try V12PedestrianSimulation(rows:rows)
    let initial=V12PedestrianCheckpoint(people:[
        .init(id:1,route:0,s:10,speed:0,distance:0,visits:0,deferred:0)
    ],nextID:2,tick:0)
    check(walk.restore(initial),"small transfer fixture")
    walk.advance(x:0.92,z:0,dt:0.1,target:0,playerRadius:0.35)
    check(walk.capture().people.first?.route==0 && walk.poses[0].x==0,"blocked endpoint mismatch does not enter player footprint")
    walk.advance(x:4,z:4,dt:0.1,target:0)
    check(walk.capture().people.first?.route==1,"cleared endpoint transfer resumes")
    print("V15_PEDESTRIAN_TRANSFER_GUARD PASS actualEndpoint=true playerClearance=true")
}

do{
    // All six road-family slots and all three other parked ride slots
    // can coexist with a walking player. No valid slot may be ignored.
    check(V13PedestrianObstacle.parkedCapacity==9,"parked inventory contract")
    let initial=V12PedestrianCheckpoint(people:[
        .init(id:1,route:0,s:10,speed:0,distance:0,visits:0,deferred:0)
    ],nextID:2,tick:0)
    let rows:[[Double]]=[[0,0,100,0,1,1],[100,0,0,0,1,0]]
    let radii:[Double]=[2.35,2.44,2.55,2.35,2.75,3.0,0.8,1.2,6.5]
    for slot in radii.indices{
        let walker=try V12PedestrianSimulation(rows:rows)
        check(walker.restore(initial),"full parked inventory fixture")
        let obstacles=radii.enumerated().map{index,radius in
            V13PedestrianObstacle(x:index==slot ? 25:Double(100+index*20),z:index==slot ? 0:50,radius:radius)
        }
        let boundary=25-radii[slot]-0.55
        for _ in 0..<200{
            walker.advance(x:0,z:0,dt:0.1,target:0,parkedObstacles:obstacles)
            check(walker.poses[0].x<=boundary+1e-8,"every parked slot blocks movement")
        }
        check(walker.poses[0].x>boundary-0.12 && walker.poses[0].speed==0,"walk approaches and holds")
        var remaining=obstacles
        remaining.remove(at:slot)
        for _ in 0..<150{walker.advance(x:0,z:0,dt:0.1,target:0,parkedObstacles:remaining)}
        check(walker.poses[0].x>25 && walker.poses[0].id==1,"release preserves identity")
    }
    // Both ends lie outside the footprint, but the interior of the
    // 0.108 m displacement intersects it; endpoint tests alone fail.
    let graze=V13PedestrianObstacle(x:10.054,z:0.899,radius:0.35)
    check(!graze.contains(10,0) && !graze.contains(10.108,0),"clear endpoints fixture")
    check(graze.approaches(10.108,0,fromX:10,fromZ:0),"grazing chord detected")
    check(!graze.approaches(10.108,0.899-1.0,fromX:10,fromZ:0.899-1.0),"clear chord")
    let overlap=V13PedestrianObstacle(x:0,z:0,radius:0.35)
    check(overlap.approaches(0.1,0.5,fromX:-0.1,fromZ:0.5),"legacy overlap cannot deepen transiently")
    check(!overlap.approaches(-0.2,0.5,fromX:-0.1,fromZ:0.5),"legacy overlap may escape")
    for player in [false,true]{
        let walker=try V12PedestrianSimulation(rows:rows)
        check(walker.restore(initial),"sweep fixture")
        walker.advance(x:player ? graze.x:0,z:player ? graze.z:0,dt:0.1,target:0,
                       playerRadius:player ? graze.radius:0,parkedObstacles:player ? []:[graze])
        check(walker.poses[0].x==10 && walker.poses[0].speed==0,"live full chord guard")
        walker.advance(x:0,z:0,dt:0.1,target:0)
        check(walker.poses[0].x>10,"cleared chord resumes")
    }
    print("V15_PEDESTRIAN_PARKED_SWEEP PASS parkedSlots=9 playerAndParkedSweep=true legacyEscape=true")
}

do{
    // Same-route following is an ordinary bounded movement, never a
    // reversal or a newly invented connector. Use the unchanged authored
    // spacing and verify the partial step against an independent reference.
    let routes:[[Double]]=[[-40,0,40,0,1,1],[40,0,-40,0,1,0]]
    let initial=V12PedestrianCheckpoint(people:[
        .init(id:1,route:0,s:40.7,speed:0,distance:0,visits:0,deferred:0),
        .init(id:10,route:0,s:40,speed:0,distance:0,visits:0,deferred:0)
    ],nextID:11,tick:0)
    for order in [initial.people,Array(initial.people.reversed())]{
        let walk=try V12PedestrianSimulation(rows:routes)
        check(walk.restore(.init(people:order,nextID:11,tick:0)),"partial following fixture")
        walk.advance(x:0,z:4,dt:0.1,target:0)
        let result=walk.capture().people.sorted{$0.id<$1.id}
        check(abs(result[0].s-40.808)<1e-8,"leader keeps preferred speed")
        check(abs(result[1].s-40.05)<1e-8,"follower uses available partial spacing")
        check(abs(result[1].speed-0.5)<1e-8 && abs(result[1].distance-0.05)<1e-8,"actual partial displacement recorded")
        check(walk.followingLimited==1 && walk.followingHeld==0,"partial versus held telemetry")
        let saved=walk.capture()
        let replay=try V12PedestrianSimulation(rows:routes)
        check(replay.restore(saved),"partial following checkpoint")
        for _ in 0..<40{
            walk.advance(x:0,z:4,dt:0.1,target:0)
            replay.advance(x:0,z:4,dt:0.1,target:0)
            check(walk.capture()==replay.capture(),"partial following replay")
            let p=walk.capture().people.sorted{$0.id<$1.id}
            check(p[0].s-p[1].s>=0.65-1e-8,"ordinary queue keeps separation")
        }
        check(walk.poses.allSatisfy{$0.distance>3} && walk.headOnYields==0 && walk.junctionYields==0,
              "both continue without reversal")
    }

    // Three identical preferred speeds and identical positions reproduce
    // the old indefinite overlap. The elected leader must move first and
    // followers must recover separation using normal walking, not deletion.
    let coincident:[V12PedestrianCheckpoint.Person]=[UInt32(1),10,19].map{
        .init(id:$0,route:0,s:40,speed:0,distance:0,visits:0,deferred:0)
    }
    for order in [coincident,Array(coincident.reversed())]{
        for far in [false,true]{
            let walk=try V12PedestrianSimulation(rows:routes)
            check(walk.restore(.init(people:order,nextID:20,tick:0)),"coincident same-speed fixture")
            let observer=far ? -145.0:0
            var previous=[40.0,40.0,40.0]
            var leases=0
            let obstacle=V13PedestrianObstacle(x:1.2,z:0,radius:0.35)
            for _ in 0..<24{
                walk.advance(x:observer,z:4,dt:0.1,target:0,parkedObstacles:[obstacle],reserveCrossing:{_ in leases+=1;return true})
                let p=walk.capture().people.sorted{$0.id<$1.id}
                check(p.map{$0.id}==[1,10,19] && p.allSatisfy{$0.route==0},"all original actors retained")
                check(p[0].s>=previous[0] && p[0].s<=40.3+1e-8 && p[1].s==40 && p[2].s==40,
                      "leader stops at parked footprint; followers do not walk through it")
                previous=p.map(\.s)
            }
            check(previous[0]>40 && walk.followingHeld>0,"stable priority actual movement and hold")
            let saved=walk.capture()
            let replay=try V12PedestrianSimulation(rows:routes)
            check(replay.restore(saved),"coincident continuation")
            for _ in 0..<100{
                walk.advance(x:observer,z:4,dt:0.1,target:0)
                replay.advance(x:observer,z:4,dt:0.1,target:0)
                check(walk.capture()==replay.capture(),"same checkpoint replay at near/far cadence")
                let p=walk.capture().people.sorted{$0.id<$1.id}
                let now=p.map(\.s)
                for i in 0..<3{
                    check(now[i]>=previous[i]-1e-8 && now[i]-previous[i]<=0.216+1e-8,"bounded forward progress")
                    if i>0{
                        check(now[i-1]-now[i]>=min(0.65,previous[i-1]-previous[i])-1e-8,
                              "legacy overlap never deepens")
                    }
                }
                previous=now
            }
            check(previous[0]-previous[1]>=0.65-1e-8 && previous[1]-previous[2]>=0.65-1e-8 &&
                  previous[2]>40,"all three recover separation and continue")
            check(leases==0 && walk.crossingEntries==0 && walk.spawned==0 && walk.retired==0,"no new owner or actor substitution")
        }
    }
    print("V15_PEDESTRIAN_FOLLOWING PASS partial=true stableCoincidentOrder=true nearFar=true obstruction=true replay=true")
}
