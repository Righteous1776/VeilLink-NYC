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
