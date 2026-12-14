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
check(game.frame!.trip.measuredMeters==district.route.stops[2].offset-district.route.stops[0].offset,"connected distance")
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
