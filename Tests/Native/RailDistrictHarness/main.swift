import Foundation
func check(_ condition:@autoclosure()->Bool,_ label:String) {
    precondition(condition(),label)
}
let district=try V15RailDistrict.original()
check(district.platforms.count==3,"three fictional platforms")
check(district.spans.count<512 && district.route.length>650,"bounded scene")
check(Set(district.spans.map{$0.start.layer})==Set([.surface,.elevated,.tunnel]),"layer coverage")
let bytes=try JSONEncoder().encode(district.source)
let decoded=try V15RailDistrict(data:bytes)
check(decoded.source==district.source,"offline pack round trip")
let ready=Set(district.sections)
var game=try V15RailGame(district:district)
let start=game.frame!
check(start.action == .board && start.camera == .platform,"platform start")
for _ in 0..<1000 { game.advance(1.0/60,visibleSections:ready) }
check(game.frame!.rail.tick==0,"wait for player boarding")
game.destination(1)
check(game.frame!.passenger.destination==1,"choose intermediate station")
check(game.interact(),"board")
check(game.frame!.camera == .cabin && game.frame!.passenger.phase == .aboard,"board changes view")
check(!game.interact(),"duplicate interaction rejected")
game.setPaused(true)
let paused=game.save
game.advance(1,visibleSections:ready)
check(game.save==paused,"pause freezes")
game.setPaused(false)
var reached=false
for _ in 0..<24000 {
    game.advance(1.0/60,visibleSections:ready)
    if game.frame!.action == .exit { reached=true;break }
}
check(reached,"destination reached")
check(game.frame!.rail.speed==0 && game.frame!.rail.doorsOpen,"exit requires stopped open doors")
let arrival=game.save
for _ in 0..<1000 { game.advance(1.0/60,visibleSections:ready) }
check(game.save==arrival,"destination waits")
check(game.interact(),"exit")
check(game.frame!.passenger.phase == .complete && game.frame!.camera == .platform,"completed")
let save=game.save
let envelope=try V15RailGameStore.encode(save)
let unpacked=try V15RailGameStore.decode(envelope)
check(unpacked==save,"save round trip")
var resumed=try V15RailGame(district:district)
try resumed.restore(unpacked,visibleSections:ready)
check(resumed.save==save,"atomic continuation")
let before=resumed.save
do {
    try resumed.restore(unpacked,visibleSections:[])
    fatalError("missing scene restored")
} catch V15RailFault.notResident {}
check(resumed.save==before,"failed restore untouched")
for mode in V15RailCameraMode.allCases {
    resumed.selectCamera(mode)
    let view=V15RailCameraMath.frame(resumed.frame!,district:district)!
    check(view.position.valid && view.target.valid && view.position.distance(view.target)>1,"camera finite")
}
let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
defer { try? FileManager.default.removeItem(at:folder) }
let store=V15RailGameStore(url:folder.appendingPathComponent("rail.json"))
try store.write(save)
let loaded=try store.load()
check(loaded==save,"disk round trip")
try Data("invalid".utf8).write(to:store.url)
do {
    try store.write(save)
    fatalError("protected file replaced")
} catch V15RailSaveFault.protected {}
try store.clear()
check(!FileManager.default.fileExists(atPath:store.url.path),"explicit reset")
print("V15 fictional rail district: authored layers, board/exit, destination hold, pause, camera, save protection PASS")


// Continue from a completed intermediate platform without resetting the
// fictional service or awarding a ride for a destination selection.
check(game.frame!.trip.verifiedRides==1 && game.frame!.trip.totalRides==1,"actual first receipt")
check(game.frame!.trip.recentRides[0].origin==0 && game.frame!.trip.recentRides[0].destination==1,"exact first leg")
check(game.frame!.trip.nextDestinations==[2],"next platform selection")
check(game.frame!.trip.passengerProgress==1,"completed passenger progress")
check(game.frame!.trip.distanceTravelled==district.route.stops[1].offset-district.route.stops[0].offset,"measured ride distance")
check(!game.prepareNextRide(1),"same station rejected")
check(!game.prepareNextRide(0),"backward station rejected")
check(!game.prepareNextRide(3),"out of range station rejected")
check(game.prepareNextRide(2),"prepare second ride")
check(game.frame!.passenger.phase == .platform && game.frame!.action == .board,"next explicit board")
check(game.frame!.trip.totalRides==1 && game.frame!.trip.passengerProgress==nil,"selection grants no completion")
let waitingSave=game.save
var waitingResume=try V15RailGame(district:district)
try waitingResume.restore(waitingSave,visibleSections:ready)
check(waitingResume.save==waitingSave && waitingResume.frame!.action == .board,"next boarding save")
check(game.interact(),"board next leg")
check(game.frame!.trip.passengerProgress==0,"second leg starts at zero")
check(game.selectCar(1),"select original second car")
check(game.frame!.trip.currentCar==1,"car selection reflected")
let secondCabin=V15RailCameraMath.frame(game.frame!,district:district)!
check(secondCabin.position.distance(game.frame!.rail.cars[1].center.position)<5,"camera uses selected car")
check(!game.selectCar(-1) && !game.selectCar(2),"invalid car rejection")
let secondBoard=game.save
let secondBytes=try V15RailGameStore.encode(secondBoard)
var secondResume=try V15RailGame(district:district)
try secondResume.restore(V15RailGameStore.decode(secondBytes),visibleSections:ready)
check(secondResume.save==secondBoard,"aboard second-leg restore")
var lastProgress=0.0
var secondReached=false
for i in 0..<40000{
    game.advance(1.0/60,visibleSections:ready)
    secondResume.advance(1.0/60,visibleSections:ready)
    if i%60==0{
        check(game.save==secondResume.save,"same saved trip continuation")
        let trip=game.frame!.trip
        if let progress=trip.passengerProgress{
            check(progress>=lastProgress-1e-9 && progress<=1,"passenger progress monotonic")
            lastProgress=progress
        }
        check(trip.sections.contains(where:{$0.occupied}),"consist section census")
        check(trip.stations.count==3,"platform report")
    }
    if game.frame!.action == .exit{secondReached=true;break}
}
check(secondReached,"second destination reached")
check(game.interact() && secondResume.interact(),"exact second exit")
check(game.save==secondResume.save,"matching receipts")
check(game.frame!.trip.totalRides==2 && game.frame!.trip.verifiedRides==2,"two completed rides")
check(game.frame!.trip.recentRides.map(\.id)==[1,2],"stable record sequence")
check(game.frame!.trip.recentRides.map(\.origin)==[0,1],"connected journeys")
check(game.frame!.trip.recentRides.map(\.destination)==[1,2],"exact destination sequence")
check(game.frame!.trip.nextDestinations.isEmpty,"no destination past terminal")
check(abs(game.frame!.trip.measuredMeters-(district.route.stops[2].offset-district.route.stops[0].offset))<1e-8,"connected distance")
check(!game.interact() && !game.prepareNextRide(2),"no duplicate completion")
let terminalSave=game.save
var finalResume=try V15RailGame(district:district)
try finalResume.restore(terminalSave,visibleSections:ready)
check(finalResume.save==terminalSave,"terminal ledger round trip")

// Legacy saves preserve known count without pretending that historical
// distance or elapsed-time evidence existed in schema 1.
let legacy=V15RailGameSave(schema:1,route:save.route,passenger:save.passenger,
                           camera:save.camera,automatic:save.automatic)
var migrated=try V15RailGame(district:district)
try migrated.restore(legacy,visibleSections:ready)
check(migrated.frame!.trip.totalRides==1 && migrated.frame!.trip.legacyRides==1,"legacy count preserved")
check(migrated.frame!.trip.verifiedRides==0 && migrated.frame!.trip.measuredMeters==0,"no fabricated history")
check(migrated.prepareNextRide(2) && migrated.interact(),"legacy continuation")
let activeLegacy=V15RailGameSave(schema:1,route:secondBoard.route,passenger:secondBoard.passenger,
                                 camera:secondBoard.camera,automatic:secondBoard.automatic)
var oldAboard=try V15RailGame(district:district)
try oldAboard.restore(activeLegacy,visibleSections:ready)
check(oldAboard.frame!.trip.legacyRides==1 && oldAboard.ledger.active?.origin==1,"legacy onboard identity")
let wrongLedger=V15RailTravelLedger(route:district.route)
let invalid=V15RailGameSave(schema:1,route:terminalSave.route,passenger:terminalSave.passenger,
                            camera:terminalSave.camera,automatic:terminalSave.automatic,
                            travelLedger:wrongLedger)
let preserved=finalResume.save
do{
    try finalResume.restore(invalid,visibleSections:ready)
    fatalError("accepted mismatched trip ledger")
}catch V15RailDistrictFault.incompatible{}
check(finalResume.save==preserved,"invalid ledger restore atomic")
print("V15 rail connected passenger legs, selected cabin, route projection, committed receipts, old save migration and exact restore PASS")


// Scene residency gates the player action itself, not just train movement.
var visibilityGame=try V15RailGame(district:district)
visibilityGame.updateVisibility([])
check(!visibilityGame.frame!.ready && visibilityGame.frame!.action == .none,"missing scene suppresses action")
check(!visibilityGame.interact() && visibilityGame.ledger.active==nil,"no boarding without scene")
check(visibilityGame.frame!.trip.feedback == .unavailableScene,"explicit unavailable feedback")
visibilityGame.advance(1.0/60,visibleSections:[])
check(visibilityGame.frame!.rail.phase == .held,"boarding wait does not mask unavailable scene")
let heldSave=visibilityGame.save
var heldResume=try V15RailGame(district:district)
try heldResume.restore(heldSave,visibleSections:ready)
check(heldResume.save==heldSave,"held platform save restored with coverage")
heldResume.advance(1.0/60,visibleSections:ready)
check(heldResume.frame!.action == .board,"available platform returns")
check(heldResume.interact(),"scene recovery allows board")
heldResume.updateVisibility([])
check(!heldResume.selectCar(1),"missing scene prevents cabin change")
heldResume.updateVisibility(ready)
check(heldResume.selectCar(1),"valid scene cabin change")

// File protection detects revision conflicts, rollback and symlink paths.
let stableFolder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
defer{try? FileManager.default.removeItem(at:stableFolder)}
let stableStore=V15RailGameStore(url:stableFolder.appendingPathComponent("stable.json"))
try stableStore.write(save)
try stableStore.write(terminalSave)
check((try? stableStore.load())==terminalSave,"write and independent readback")
do{
    try stableStore.write(save)
    fatalError("older tick overwrote later journey")
}catch V15RailSaveFault.protected{}
check((try? stableStore.load())==terminalSave,"older save rejection atomic")
let conflictRoute=V15RailCheckpoint(schema:1,route:terminalSave.route.route,revision:"incompatible",
                                    profile:terminalSave.route.profile,offset:terminalSave.route.offset,
                                    speed:0,nextStop:terminalSave.route.nextStop,dwell:terminalSave.route.dwell,
                                    tick:terminalSave.route.tick,phase:terminalSave.route.phase)
let conflictSave=V15RailGameSave(schema:1,route:conflictRoute,passenger:terminalSave.passenger,
                                 camera:terminalSave.camera,automatic:terminalSave.automatic)
do{
    try stableStore.write(conflictSave)
    fatalError("different revision overwrote protected save")
}catch V15RailSaveFault.protected{}
check((try? stableStore.load())==terminalSave,"revision conflict preserves bytes")
let alias=stableFolder.appendingPathComponent("alias.json")
try FileManager.default.createSymbolicLink(at:alias,withDestinationURL:stableStore.url)
let aliasStore=V15RailGameStore(url:alias)
do{
    try aliasStore.write(terminalSave)
    fatalError("symbolic-link save accepted")
}catch V15RailSaveFault.protected{}
check((try? stableStore.load())==terminalSave,"linked target untouched")
let dangling=stableFolder.appendingPathComponent("dangling.json")
try FileManager.default.createSymbolicLink(at:dangling,withDestinationURL:stableFolder.appendingPathComponent("missing"))
do{
    try V15RailGameStore(url:dangling).write(terminalSave)
    fatalError("dangling symlink accepted")
}catch V15RailSaveFault.protected{}
check(!FileManager.default.fileExists(atPath:stableFolder.appendingPathComponent("missing").path),"no unintended file")
print("V15 rail scene-gated interaction, held checkpoint recovery, protected save revision and readback PASS")


// Decode intentionally altered ledger fields through the real save schema.
// The in-memory restore transaction must reject every inconsistent receipt
// without changing the already accepted game session.
func alteredSave(_ source:V15RailGameSave,
                 mutate:(inout [String:Any])->Void)throws->V15RailGameSave{
    let bytes=try JSONEncoder().encode(source)
    guard var document=try JSONSerialization.jsonObject(with:bytes) as? [String:Any] else{
        fatalError("fixture encoding")
    }
    mutate(&document)
    return try JSONDecoder().decode(V15RailGameSave.self,
        from:JSONSerialization.data(withJSONObject:document))
}
func alterLedger(_ source:V15RailGameSave,
                 mutate:(inout [String:Any])->Void)throws->V15RailGameSave{
    try alteredSave(source){document in
        guard var ledger=document["travelLedger"] as? [String:Any] else{
            fatalError("fixture ledger")
        }
        mutate(&ledger)
        document["travelLedger"]=ledger
    }
}
func alterRecord(_ source:V15RailGameSave,index:Int,
                 mutate:(inout [String:Any])->Void)throws->V15RailGameSave{
    try alterLedger(source){ledger in
        guard var records=ledger["records"] as? [[String:Any]],records.indices.contains(index) else{
            fatalError("fixture ride")
        }
        mutate(&records[index])
        ledger["records"]=records
    }
}
func rejectRestore(_ invalid:V15RailGameSave,label:String)throws{
    let accepted=finalResume.save
    do{
        try finalResume.restore(invalid,visibleSections:ready)
        fatalError("accepted invalid receipt: "+label)
    }catch V15RailDistrictFault.incompatible{
    }catch V15RailDistrictFault.invalidPassenger{
    }catch V15RailFault.invalidCheckpoint{
    }
    check(finalResume.save==accepted,"atomic invalid receipt: "+label)
}
try rejectRestore(alterLedger(terminalSave){$0["schema"]=99},label:"unknown ledger version")
try rejectRestore(alterLedger(terminalSave){$0["route"]="other"},label:"wrong route")
try rejectRestore(alterLedger(terminalSave){$0["revision"]="other"},label:"wrong revision")
try rejectRestore(alterLedger(terminalSave){$0["legacyRides"] = -1},label:"negative legacy count")
try rejectRestore(alterLedger(terminalSave){$0["completed"]=1},label:"missing ride count")
try rejectRestore(alterLedger(terminalSave){$0["completed"]=10001},label:"ride count limit")
try rejectRestore(alterLedger(terminalSave){$0["measuredMeters"]=0},label:"missing measured distance")
try rejectRestore(alterLedger(terminalSave){$0["measuredMeters"]=999999},label:"exaggerated distance")
try rejectRestore(alterLedger(terminalSave){$0["records"]=[]},label:"missing receipt list")
try rejectRestore(alterRecord(terminalSave,index:0){$0["id"]=2},label:"duplicate sequence")
try rejectRestore(alterRecord(terminalSave,index:1){$0["origin"]=0},label:"disconnected journey")
try rejectRestore(alterRecord(terminalSave,index:1){$0["destination"]=3},label:"unknown stop")
try rejectRestore(alterRecord(terminalSave,index:0){$0["distance"]=1},label:"false route distance")
try rejectRestore(alterRecord(terminalSave,index:0){$0["boarded"]=terminalSave.route.tick+1},label:"reversed ride time")
try rejectRestore(alterRecord(terminalSave,index:1){$0["arrived"]=terminalSave.route.tick+1},label:"future arrival")
try rejectRestore(alterLedger(secondBoard){$0.removeValue(forKey:"active")},label:"missing active boarding")
try rejectRestore(alterLedger(secondBoard){ledger in
    var active=ledger["active"] as! [String:Any]
    active["offset"]=0
    ledger["active"]=active
},label:"unmatched boarding position")
try rejectRestore(alterLedger(secondBoard){ledger in
    var active=ledger["active"] as! [String:Any]
    active["destination"]=1
    ledger["active"]=active
},label:"unmatched destination")
try rejectRestore(alterLedger(secondBoard){ledger in
    var active=ledger["active"] as! [String:Any]
    active["tick"]=secondBoard.route.tick+1
    ledger["active"]=active
},label:"future boarding")

// A complete two-stop district has no nonexistent default destination.
let shortSource=V15RailDistrictSource(schema:1,
    route:.init(schema:1,id:"two-stop-fixture",revision:"r1",
                segments:district.source.route.segments,
                stops:Array(district.source.route.stops.prefix(2))),
    stations:Array(district.source.stations.prefix(2)),
    vehicle:district.source.vehicle,attribution:"NYC original fictional district")
let twoStop=try V15RailDistrict(source:shortSource)
var twoGame=try V15RailGame(district:twoStop)
check(twoGame.frame!.passenger.destination==1,"two-stop initial destination")
check(twoGame.frame!.action == .board && twoGame.interact(),"two-stop boarding")
check(twoGame.frame!.trip.stations.count==2,"two-stop report")
check(twoGame.frame!.trip.nextDestinations.isEmpty,"no premature continuation")
let twoSave=twoGame.save
var twoRestore=try V15RailGame(district:twoStop)
try twoRestore.restore(twoSave,visibleSections:Set(twoStop.sections))
check(twoRestore.save==twoSave,"two-stop save restore")
try rejectRestore(twoSave,label:"foreign district save")

// Route-report distance follows the exact authored service endpoints,
// rather than treating the entry and exit track margins as passenger trips.
let startTrip=try V15RailGame(district:district).frame!.trip
check(startTrip.routeProgress==0 && startTrip.passengerProgress==nil,"service begins at first station")
check(startTrip.sections.first?.occupied==true,"initial consist occupation")
check(startTrip.sections.last?.progress==0,"later section untouched")
check(finalResume.frame!.trip.routeProgress==1,"service ends at last station")
check(finalResume.frame!.trip.sections.allSatisfy{(0...1).contains($0.progress)},"section progress domain")
check(finalResume.frame!.trip.stations.last?.stage == .current,"terminal remains current until departure completes")
print("V15 rail malformed ledger matrix, exact service endpoints and two-stop district migration PASS")


// Synthetic game-local registration only. These coordinates do not name
// an actual production placement or prove the expanded world is installed.
do {
    let revision=String(repeating:"a",count:64)
    let registration=V15RailWorldRegistration(worldRevision:revision,
        routeID:district.route.id,routeRevision:district.route.revision,
        origin:.init(x:-64,y:25,z:64),yaw:Double.pi/2)
    check(registration.valid && registration.matches(district.route),"exact registration identity")
    let local=V15RailPoint(x:10,y:-8,z:-20)
    let world=registration.world(local)!
    check(abs(world.x - (-44))<1e-8 && abs(world.z-74)<1e-8 && world.y==17,"rigid 3D registration")
    check(registration.local(world)!.distance(local)<1e-8,"inverse registration")
    let originalSample=district.route.sample(30)!
    let mapped=registration.world(originalSample)!
    check(abs(mapped.heading-Double.pi/2)<1e-8 && mapped.pitch==originalSample.pitch,"heading convention")
    check(mapped.layer==originalSample.layer && mapped.offset==originalSample.offset,"retain source chainage")
    let bad=V15RailWorldRegistration(worldRevision:"candidate",routeID:district.route.id,
        routeRevision:district.route.revision,origin:.init(x:0,y:0,z:0),yaw:0)
    check(!bad.valid && bad.world(local)==nil,"invalid digest never maps")
    let wrongRoute=V15RailWorldRegistration(worldRevision:revision,routeID:"other-route",
        routeRevision:district.route.revision,origin:.init(x:0,y:0,z:0),yaw:0)
    do {
        _ = try V15RailWorldInventory(district:district,registration:wrongRoute)
        fatalError("wrong route registered")
    } catch V15RailDistrictFault.incompatible {}

    let inventory=try V15RailWorldInventory(district:district,registration:registration)
    check(inventory.spans.count==district.spans.count && inventory.stations.count==3,"preserve exact inventory")
    check(!inventory.memberships.isEmpty && inventory.memberships.count<=2048,"bounded membership")
    check(Set(inventory.memberships.map(\.layer))==Set([.surface,.elevated,.tunnel]),"separate track layers")
    check(inventory.required(from:0,to:district.route.length)==inventory.memberships,"entire source coverage")
    check(inventory.required(from:district.route.length,to:0)==inventory.memberships,"reversed range")
    check(inventory.required(from:-1,to:2)==nil && inventory.required(from:.nan,to:2)==nil,"invalid interval")
    check(inventory.station(-1)==nil && inventory.station(3)==nil,"unknown platform")
    for station in inventory.stations {
        check(station.id==district.platforms[station.index].info.id,"stable station identity")
        check(station.memberships.allSatisfy{$0.layer==station.layer},"independent layer")
        check(station.platformCenter==registration.world(district.platforms[station.index].center.position),"exact center")
        check(station.memberships.isSubset(of:inventory.memberships),"station dependency subset")
    }
    let a=V15RailPoint(x:-0.1,y:0,z:-64.1)
    check(V15RailWorldCell(a)==V15RailWorldCell(x:-1,z:-2),"negative signed grid")
    let edge=V15RailWorldCell.enclosing(.init(x:63,y:0,z:63),.init(x:65,y:0,z:65),margin:3)!
    check(edge.count==4 && edge.contains(.init(x:0,z:0)) && edge.contains(.init(x:1,z:1)),"boundary dependencies")
    check(V15RailWorldCell.enclosing(.init(x:0,y:0,z:0),.init(x:100,y:0,z:0),margin:3)==nil,"bounded source span")

    var samples=0
    for span in district.spans {
        for i in 0...8 {
            let t=Double(i)/8
            let source=V15RailRoute.Sample(position:span.start.position.mix(span.end.position,t),
                heading:span.start.heading,pitch:span.start.pitch,layer:span.start.layer,
                segment:span.start.segment,offset:span.start.offset+(span.end.offset-span.start.offset)*t)
            let exact=inventory.required(sample:source)!
            check(!exact.isEmpty && exact.isSubset(of:inventory.memberships),"exact source sample covered")
            let mapped=registration.world(source)!
            check(exact.contains(.init(cell:V15RailWorldCell(mapped.position)!,segment:source.segment,layer:source.layer)),"sample cell included")
            let altered=V15RailRoute.Sample(position:.init(x:source.position.x+1,y:source.position.y,z:source.position.z),
                heading:source.heading,pitch:source.pitch,layer:source.layer,segment:source.segment,offset:source.offset)
            check(inventory.required(sample:altered)==nil,"wrong geometry rejected")
            samples+=1
        }
    }
    let seam=inventory.required(from:120,to:120)!
    check(Set(seam.map(\.segment))==Set(["garden","rise"]),"both sides of exact layer seam")

    func receipt(visual:Set<V15RailWorldMembership>,contact:Set<V15RailWorldMembership>,
                 epoch:UInt64=3,frame:UInt64=9,world:String=revision)->V15RailWorldCoverage {
        .init(worldRevision:world,routeID:district.route.id,routeRevision:district.route.revision,
            epoch:epoch,frame:frame,visual:visual,contact:contact)
    }
    func residency(_ coverage:V15RailWorldCoverage,epoch:UInt64=3,frame:UInt64=9)->V15RailWorldResidency {
        .init(inventory:inventory,coverage:coverage,epoch:epoch,frame:frame)
    }
    let all=inventory.memberships
    let complete=residency(receipt(visual:all,contact:all))
    check(complete.valid && complete.covers(from:0,to:district.route.length),"full synthetic evidence")
    check(complete.stationReady(0) && complete.stationReady(1) && complete.stationReady(2),"station track dependencies")
    check(!complete.stationReady(99),"unknown station denied")
    check(!residency(receipt(visual:all,contact:all),epoch:4).valid,"stale world epoch")
    check(!residency(receipt(visual:all,contact:all),frame:10).valid,"stale frame")
    check(!residency(receipt(visual:all,contact:all,world:String(repeating:"b",count:64))).valid,"wrong world revision")
    let unknown=V15RailWorldMembership(cell:.init(x:999,z:999),segment:"other",layer:.surface)
    check(!residency(receipt(visual:all.union([unknown]),contact:all)).valid,"unregistered membership")
    let surface=Set(all.filter{$0.layer == .surface})
    let partial=residency(receipt(visual:all,contact:surface))
    check(partial.valid && partial.stationReady(0),"available surface subset")
    check(!partial.stationReady(1) && !partial.stationReady(2),"no fake elevated/tunnel contacts")
    check(!partial.covers(from:120,to:120),"seam needs both layers")
    let noContact=residency(receipt(visual:all,contact:[]))
    check(noContact.valid && !noContact.stationReady(0),"visual alone cannot admit track")
    let noVisual=residency(receipt(visual:[],contact:all))
    check(noVisual.valid && !noVisual.stationReady(0),"contact alone cannot admit track")

    var train=try V15RailRuntime(route:district.route,profile:district.source.vehicle)
    let initialOffset=train.offset
    noContact.advance(&train,seconds:0.1,input:.init())
    check(train.phase == .held && train.offset==initialOffset,"missing world contact holds existing train")
    complete.advance(&train,seconds:0.1,input:.init())
    check(train.phase == .dwelling && train.offset==initialOffset,"exact current receipt resumes")
    for _ in 0..<20000 {
        partial.advance(&train,seconds:0.1,input:.init())
        if train.phase == .held { break }
    }
    check(train.phase == .held && train.offset<=120,"does not move into unqualified layer")
    let held=train.offset
    let stale=residency(receipt(visual:all,contact:all),frame:10)
    stale.advance(&train,seconds:0.1,input:.init())
    check(train.offset==held && train.phase == .held,"stale receipt cannot resume")
    for _ in 0..<20000 {
        complete.advance(&train,seconds:0.1,input:.init())
        if train.phase == .dwelling && train.nextStop==1 { break }
    }
    check(train.phase == .dwelling && train.nextStop==1,"qualified layer resumes to next fictional station")
    print("V15_RAIL_WORLD_REGISTRATION PASS spans=\(inventory.spans.count) memberships=\(inventory.memberships.count) samples=\(samples) syntheticOnly=true")
}


// Independent service clock and continuous pose transfer. Synthetic
// geometry and receipts; no claim of a live main-world station.
do {
    let revision=String(repeating:"c",count:64)
    let reg=V15RailWorldRegistration(worldRevision:revision,routeID:district.route.id,
        routeRevision:district.route.revision,origin:.init(x:128,y:8,z:-64),yaw:0.71)
    let inventory=try V15RailWorldInventory(district:district,registration:reg)
    let all=inventory.memberships
    var service=try V15RailWorldService(identity:"fictional-service-01",district:district,inventory:inventory)
    func proof(_ frame:UInt64,visual:Set<V15RailWorldMembership>?=nil,
               contact:Set<V15RailWorldMembership>?=nil,epoch:UInt64=7)->V15RailWorldCoverage {
        .init(worldRevision:revision,routeID:district.route.id,routeRevision:district.route.revision,
              epoch:epoch,frame:frame,visual:visual ?? all,contact:contact ?? all)
    }
    check(service.presentation()==nil,"unstarted service has no qualified presentation")
    check(service.advance(epoch:7,frame:1,seconds:0.1,coverage:proof(1),paused:false),"owner service frame")
    let initial=service.presentation()!
    check(initial.identity=="fictional-service-01" && initial.doorsOpen && initial.tick==6,"independent service frame")
    check(!service.advance(epoch:7,frame:1,seconds:0.1,coverage:proof(1),paused:false),"duplicate frame rejected")
    check(service.presentation()==initial,"duplicate has no side effect")
    check(!service.advance(epoch:8,frame:2,seconds:0.1,coverage:proof(2,epoch:8),paused:false),"world epoch mismatch")
    check(service.presentation()==initial,"epoch mismatch atomic")
    let car=initial.car(0)!
    let portal=V15RailCabinPortal(id:"original-door-0",car:0,side:1,plane:1.2,
                                  longitudinal:0,halfWidth:0.5,floor:0.7,headroom:2)
    check(portal.valid,"authored fictional aperture")
    func access(_ frame:V15RailWorldServiceFrame,visual:Bool=true,platform:Bool=true,
                cabin:Bool=true,door:Bool=true,clear:Bool=true,serial:UInt64?=nil,
                id:String="fictional-service-01")->V15RailCabinAccessEvidence {
        .init(worldRevision:revision,service:id,portal:portal.id,epoch:frame.epoch,
              frame:serial ?? frame.frame,station:frame.station,car:0,visualReady:visual,
              platformContact:platform,cabinContact:cabin,doorOpen:door,passageClear:clear)
    }
    let outside=V15RailPoint(x:1.5,y:0.7,z:0)
    let inside=V15RailPoint(x:0.95,y:0.7,z:0.1)
    let before=car.world(outside)!,after=car.world(inside)!
    check(car.local(before)!.distance(outside)<1e-8,"world cabin inverse")
    let evidence=access(initial)
    let boarding=V15RailWalkThrough.board(from:before,to:after,service:initial,portal:portal,evidence:evidence)!
    check(boarding.before == .world(before) && boarding.worldAfter==after,"ordinary movement endpoint preserved")
    check(boarding.after.world(in:initial)!.distance(after)<1e-8,"no seat snap")
    check(abs(car.local(boarding.threshold)!.x-portal.plane)<1e-8,"exact doorway crossing")
    check(boarding.worldBefore.distance(boarding.worldAfter)<0.75,"bounded movement")
    for invalid in [access(initial,visual:false),access(initial,platform:false),
                    access(initial,cabin:false),access(initial,door:false),
                    access(initial,clear:false),access(initial,serial:2),
                    access(initial,id:"another-service")] {
        check(V15RailWalkThrough.board(from:before,to:after,service:initial,portal:portal,evidence:invalid)==nil,
              "reject missing or mismatched evidence")
    }
    let wallOutside=car.world(.init(x:1.5,y:0.7,z:2))!
    let wallInside=car.world(.init(x:0.95,y:0.7,z:2))!
    check(V15RailWalkThrough.board(from:wallOutside,to:wallInside,service:initial,portal:portal,evidence:evidence)==nil,
          "wall is not doorway")
    check(V15RailWalkThrough.board(from:after,to:before,service:initial,portal:portal,evidence:evidence)==nil,
          "wrong movement direction")
    check(V15RailWalkThrough.board(from:before,to:before,service:initial,portal:portal,evidence:evidence)==nil,
          "standing nearby never boards")
    let distant=car.world(.init(x:3,y:0.7,z:0))!
    check(V15RailWalkThrough.board(from:distant,to:after,service:initial,portal:portal,evidence:evidence)==nil,
          "no teleport displacement")
    let highOutside=car.world(.init(x:1.5,y:2,z:0))!
    let highInside=car.world(.init(x:0.95,y:2,z:0))!
    check(V15RailWalkThrough.board(from:highOutside,to:highInside,service:initial,portal:portal,evidence:evidence)==nil,
          "no wrong floor")
    check(service.advance(epoch:7,frame:2,seconds:0,coverage:nil,paused:false),"missing frame consumed")
    check(service.presentation()==nil,"no stale presentation on missing coverage")
    check(service.advance(epoch:7,frame:3,seconds:0.1,coverage:proof(3),paused:true),"paused frame")
    check(service.presentation()!.tick==initial.tick && !service.presentation()!.doorsOpen,"pause closes access without movement")
    var frame:UInt64=4
    var observedMovement=false
    var observedElevated=false
    var comparisons=0
    while frame<20000 {
        check(service.advance(epoch:7,frame:frame,seconds:0.1,coverage:proof(frame),paused:false),"independent simulation")
        let current=service.presentation()!
        check(current.identity==initial.identity && current.epoch==initial.epoch,"stable service identity")
        let pose=boarding.after.world(in:current)!
        let currentCar=current.car(0)!
        check(currentCar.local(pose)!.distance(inside)<1e-8,"local passenger coordinate retained")
        if current.speed>0 {
            observedMovement=true
            check(!current.doorsOpen,"moving service cannot authorize doorway")
            check(V15RailWalkThrough.exit(from:boarding.after,to:outside,service:current,
                 portal:portal,evidence:access(current))==nil,"no exit during travel")
        }
        if abs(currentCar.pitch)>0.01 { observedElevated=true }
        for point in [inside,outside,V15RailPoint(x:-0.25,y:1.25,z:-4)] {
            check(currentCar.local(currentCar.world(point)!)!.distance(point)<1e-8,"pitch and yaw inverse")
            comparisons+=1
        }
        if current.station==1 && current.doorsOpen { break }
        frame+=1
    }
    check(observedMovement && observedElevated,"train moves without passenger control and changes elevation")
    let arrival=service.presentation()!
    check(arrival.station==1 && arrival.doorsOpen,"independent service arrives")
    check(boarding.after.world(in:arrival)!.distance(after)>100,"same passenger travels with train")
    let exit=V15RailWalkThrough.exit(from:boarding.after,to:outside,service:arrival,
                                   portal:portal,evidence:access(arrival))!
    check(exit.before==boarding.after && exit.worldAfter==arrival.car(0)!.world(outside)!,
          "continuous exit onto current platform")
    check(exit.after == .world(exit.worldAfter) && exit.worldBefore.distance(exit.worldAfter)<0.75,
          "no remote exit spawn")
    check(V15RailWalkThrough.exit(from:.cabin(service:"other",car:0,local:inside),to:outside,
          service:arrival,portal:portal,evidence:access(arrival))==nil,"wrong passenger owner")
    check(V15RailWalkThrough.exit(from:boarding.after,to:outside,service:arrival,
          portal:portal,evidence:evidence)==nil,"old boarding evidence cannot authorize exit")
    print("V15_RAIL_WORLD_PASSENGER PASS poseComparisons=\(comparisons) independentService=true syntheticOnly=true")
}


// Independent in-car movement and camera continuity under the same
// service identity, including stale receipt and swept contact failures.
do {
    let revision=String(repeating:"d",count:64)
    let reg=V15RailWorldRegistration(worldRevision:revision,routeID:district.route.id,
        routeRevision:district.route.revision,origin:.init(x:-40,y:8,z:32),yaw:-0.4)
    let inventory=try V15RailWorldInventory(district:district,registration:reg)
    var service=try V15RailWorldService(identity:"fictional-walk-service",district:district,inventory:inventory)
    let all=inventory.memberships
    func proof(_ frame:UInt64)->V15RailWorldCoverage {
        .init(worldRevision:revision,routeID:district.route.id,routeRevision:district.route.revision,
              epoch:4,frame:frame,visual:all,contact:all)
    }
    for frame in 1...120 {
        check(service.advance(epoch:4,frame:UInt64(frame),seconds:0.1,
                              coverage:proof(UInt64(frame)),paused:false),"service advances without passenger")
    }
    let current=service.presentation()!
    check(current.speed>0 && !current.doorsOpen,"in-car movement during travel")
    let start=V15RailPoint(x:0,y:0.7,z:0)
    let end=V15RailPoint(x:0,y:0.7,z:0.5)
    let passenger=V15RailPassengerCoordinate.cabin(service:current.identity,car:0,local:start)
    let bounds=V15RailCabinWalkEnvelope(car:0,minimum:.init(x:-1,y:0.7,z:-5),
        maximum:.init(x:1,y:0.7,z:5),floorTolerance:0.04)
    check(bounds.valid && bounds.contains(start) && bounds.contains(end),"authored cabin envelope")
    let receipt=V15RailCabinWalkReceipt(worldRevision:revision,service:current.identity,
        epoch:current.epoch,frame:current.frame,car:0,visualReady:true,contactReady:true)
    var probes=0
    let proposal=V15RailCabinWalking.step(from:passenger,to:end,in:current,envelope:bounds,receipt:receipt) { _ in
        probes+=1
        return true
    }!
    check(probes==11,"all bounded segment witnesses")
    check(proposal.before==passenger && proposal.after.world(in:current)!.distance(proposal.nextWorld)<1e-8,
          "ordinary cabin step remains local")
    check(abs(proposal.previousWorld.distance(proposal.nextWorld)-0.5)<1e-8,"exact world displacement")
    check(V15RailCabinWalking.step(from:passenger,to:end,in:current,envelope:bounds,receipt:receipt) {
        abs($0.z-0.25)>0.025
    }==nil,"intermediate obstruction rejects endpoint")
    check(V15RailCabinWalking.step(from:passenger,to:.init(x:0,y:0.7,z:2),
          in:current,envelope:bounds,receipt:receipt){_ in true}==nil,"no local teleport")
    check(V15RailCabinWalking.step(from:passenger,to:.init(x:0,y:1,z:0),
          in:current,envelope:bounds,receipt:receipt){_ in true}==nil,"floor envelope")
    let stale=V15RailCabinWalkReceipt(worldRevision:revision,service:current.identity,
        epoch:current.epoch,frame:current.frame-1,car:0,visualReady:true,contactReady:true)
    check(V15RailCabinWalking.step(from:passenger,to:end,in:current,envelope:bounds,receipt:stale){_ in true}==nil,
          "stale cabin receipt denied")
    let noContact=V15RailCabinWalkReceipt(worldRevision:revision,service:current.identity,
        epoch:current.epoch,frame:current.frame,car:0,visualReady:true,contactReady:false)
    check(V15RailCabinWalking.step(from:passenger,to:end,in:current,envelope:bounds,receipt:noContact){_ in true}==nil,
          "no inferred cabin contact")
    let view=V15RailCabinView(eye:.init(x:0,y:2,z:0.5),target:.init(x:0,y:2,z:-2))
    let mapped=view.mapped(by:current.car(0)!)!
    let roundTrip=mapped.unmapped(by:current.car(0)!)!
    check(roundTrip.eye.distance(view.eye)<1e-8 && roundTrip.target.distance(view.target)<1e-8,"view inverse")
    for frame in 121...180 {
        check(service.advance(epoch:4,frame:UInt64(frame),seconds:0.1,
                              coverage:proof(UInt64(frame)),paused:false),"continued main service")
        let next=service.presentation()!
        let camera=view.mapped(by:next.car(0)!)!
        let position=proposal.after.world(in:next)!
        check(abs(camera.eye.distance(position)-1.3)<1e-8,"same player camera relative offset")
        check(abs(camera.eye.distance(camera.target)-2.5)<1e-8,"view direction length invariant")
    }
    print("V15_RAIL_CABIN_WALK PASS sweptProbes=\(probes) cameraFrames=60 syntheticOnly=true")
}


// Offscreen scheduling is the same fictional game service, never a
// duplicate spawned on approach. Only independently admitted, explicitly
// offscreen track membership may advance without the local visual receipt.
do {
    let revision=String(repeating:"e",count:64)
    let reg=V15RailWorldRegistration(worldRevision:revision,routeID:district.route.id,
        routeRevision:district.route.revision,origin:.init(x:64,y:7,z:-128),yaw:0.25)
    let inventory=try V15RailWorldInventory(district:district,registration:reg)
    let all=inventory.memberships
    let identity="fictional-offscreen-service"
    var service=try V15RailWorldService(identity:identity,district:district,inventory:inventory)
    var reference=try V15RailWorldService(identity:identity,district:district,inventory:inventory)
    func local(_ frame:UInt64,keys:Set<V15RailWorldMembership>)->V15RailWorldCoverage {
        .init(worldRevision:revision,routeID:district.route.id,routeRevision:district.route.revision,
              epoch:9,frame:frame,visual:keys,contact:keys)
    }
    func remote(_ frame:UInt64,keys:Set<V15RailWorldMembership>,
                admitted:Set<V15RailWorldMembership>?=nil,
                interest:Set<V15RailWorldMembership> = [],
                serviceID:String=identity)->V15RailRemoteCoverage {
        .init(worldRevision:revision,routeID:district.route.id,routeRevision:district.route.revision,
              service:serviceID,epoch:9,frame:frame,admitted:admitted ?? all,
              offscreen:keys,localInterest:interest)
    }
    let start=service.runtime.checkpoint
    check(service.advance(epoch:9,frame:1,seconds:0.1,coverage:nil,paused:false,
          remote:remote(1,keys:all),playerAttached:true),"attached frame accepted")
    check(service.runtime.offset==start.offset && service.residency == .held &&
          service.presentation()==nil,"attached passenger cannot use abstract service")
    // Start a fresh pair with identical initial state to compare trajectories.
    service=try V15RailWorldService(identity:identity,district:district,inventory:inventory)
    var observedMoving=false
    for i in 1...180 {
        let frame=UInt64(i)
        check(service.advance(epoch:9,frame:frame,seconds:0.1,coverage:nil,paused:false,
              remote:remote(frame,keys:all),playerAttached:false),"offscreen simulation advances")
        check(reference.advance(epoch:9,frame:frame,seconds:0.1,coverage:local(frame,keys:all),
              paused:false),"local reference advances")
        check(service.runtime.checkpoint==reference.runtime.checkpoint,"exact same service trajectory")
        check(service.residency == .remote && service.presentation()==nil,"no false local visibility")
        if service.runtime.speed>0 { observedMoving=true }
    }
    check(observedMoving && service.runtime.offset>start.offset,"autonomous distant movement")
    let prior=service.runtime.checkpoint
    check(service.advance(epoch:9,frame:181,seconds:0,coverage:local(181,keys:all),
          paused:false,playerAttached:false),"stream in current service")
    check(service.runtime.checkpoint==prior && service.residency == .local,"no teleport or restart")
    check(service.presentation()!.identity==identity,"same instance exposed")
    check(service.presentation()!.tick==prior.tick && service.presentation()!.speed==prior.speed,
          "same simulation state published")
    let occupied=inventory.required(from:service.runtime.offset-service.runtime.profile.span,
                                    to:service.runtime.offset)!
    let first=occupied.first!
    let denied=remote(182,keys:all,interest:[first])
    check(!denied.valid(for:inventory,identity:identity,epoch:9,frame:182),"overlapping local interest")
    check(!remote(182,keys:all,admitted:[]).valid(for:inventory,identity:identity,epoch:9,frame:182),
          "candidate keys not admission")
    check(!remote(182,keys:all,serviceID:"other").valid(for:inventory,identity:identity,epoch:9,frame:182),
          "wrong train")
    check(!remote(181,keys:all).valid(for:inventory,identity:identity,epoch:9,frame:182),"stale remote proof")
    let unrelated=V15RailWorldMembership(cell:.init(x:900,z:900),segment:"unknown",layer:.surface)
    check(!remote(182,keys:all.union([unrelated]),admitted:all.union([unrelated])).valid(
          for:inventory,identity:identity,epoch:9,frame:182),"unregistered track")
    let localKeys:Set<V15RailWorldMembership>=[first]
    let remoteKeys=all.subtracting(localKeys)
    let mixed=V15RailServiceCoverage(inventory:inventory,identity:identity,epoch:9,frame:182,
        local:local(182,keys:localKeys),remote:remote(182,keys:remoteKeys,interest:localKeys),
        playerAttached:false)
    check(mixed.covers(occupied),"exact mixed handoff")
    check(mixed.classify(from:prior.offset-district.source.vehicle.span,to:prior.offset) ==
          (occupied.count>1 ? .transition:.local),"mixed coverage classification")
    let missingLocal=V15RailServiceCoverage(inventory:inventory,identity:identity,epoch:9,frame:182,
        local:nil,remote:remote(182,keys:remoteKeys,interest:localKeys),playerAttached:false)
    check(!missingLocal.covers(occupied),"abstract membership cannot fill local gap")
    check(service.advance(epoch:9,frame:182,seconds:0.1,coverage:nil,paused:false,
          remote:remote(182,keys:remoteKeys,interest:localKeys),playerAttached:false),"gap frame consumed")
    check(service.runtime.offset==prior.offset && service.runtime.phase == .held &&
          service.presentation()==nil,"hold when approaching unqualified local interest")
    let held=service.runtime.checkpoint
    check(service.advance(epoch:9,frame:183,seconds:0.1,coverage:nil,paused:true,
          remote:remote(183,keys:all),playerAttached:false),"pause remote service")
    check(service.runtime.checkpoint==held,"paused remote clock freezes")
    check(service.advance(epoch:9,frame:184,seconds:0.1,coverage:local(184,keys:all),
          paused:false,playerAttached:false),"qualified local resume")
    check(service.presentation() != nil && service.runtime.offset>=held.offset,"resume same held instance")
    let retained=service.runtime.checkpoint
    let oldFrame=service.presentation()!
    let nextEpoch:UInt64=10
    let fresh=V15RailWorldCoverage(worldRevision:revision,routeID:district.route.id,
        routeRevision:district.route.revision,epoch:nextEpoch,frame:1,visual:all,contact:all)
    check(!service.rebindEpoch(from:9,to:10,frame:1,coverage:nil,remote:nil,playerAttached:false),
          "epoch rotation cannot invent authority")
    check(service.presentation()==oldFrame && service.runtime.checkpoint==retained,
          "failed epoch rotation unchanged")
    check(!service.rebindEpoch(from:9,to:10,frame:1,coverage:local(1,keys:all),remote:nil,playerAttached:false),
          "stale local epoch denied")
    check(!service.rebindEpoch(from:9,to:10,frame:1,coverage:fresh,remote:nil,playerAttached:true),
          "attached lease requires joint epoch transaction")
    check(service.presentation()==oldFrame && service.runtime.checkpoint==retained,
          "rejected attached rebind retains state")
    check(service.rebindEpoch(from:9,to:10,frame:1,coverage:fresh,remote:nil,playerAttached:false),
          "fresh owner epoch retained")
    let rebound=service.presentation()!
    check(rebound.identity==oldFrame.identity && rebound.cars==oldFrame.cars &&
          rebound.epoch==10 && rebound.paused && !rebound.doorsOpen,
          "same car poses with closed lifecycle barrier")
    check(service.runtime.checkpoint==retained,"no epoch reset or catch-up")
    check(!service.advance(epoch:9,frame:185,seconds:0.1,coverage:local(185,keys:all),
          paused:false),"retired epoch cannot resume")
    check(!service.rebindEpoch(from:9,to:11,frame:1,coverage:fresh,remote:nil,playerAttached:false),
          "stale rebind rejected")
    let current=V15RailWorldCoverage(worldRevision:revision,routeID:district.route.id,
        routeRevision:district.route.revision,epoch:10,frame:2,visual:all,contact:all)
    check(service.advance(epoch:10,frame:2,seconds:0.1,coverage:current,paused:false),
          "normal current frame resumes")
    check(service.presentation()!.identity==identity && service.runtime.tick>retained.tick,
          "same instance progresses after epoch rotation")
    print("V15_RAIL_REMOTE_CONTINUITY PASS equivalentFrames=180 noRemotePresentation=true syntheticOnly=true")
}
