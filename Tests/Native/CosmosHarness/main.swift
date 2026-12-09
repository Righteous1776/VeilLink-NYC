import Foundation
func check(_ value:@autoclosure ()->Bool,_ label:String) { precondition(value(),label) }
func expect(_ fault:V15CosmosFault,_ operation:() throws->Void) {
    do { try operation(); fatalError("missing error \(fault)") }
    catch { check(error as? V15CosmosFault == fault,"unexpected error \(error)") }
}
let catalog = try V15CosmosCatalog.standard()
check(catalog.nodes.count == 12,"chart nodes")
check(catalog.exhibits.count == 8,"exhibits")
check(catalog.links.count == 17,"links")
for a in catalog.nodes {
    for b in catalog.nodes {
        let route = catalog.route(from:a.id,to:b.id)!
        check(route.nodes.first == a.id && route.nodes.last == b.id,"route endpoints")
        var cost = 0
        for pair in zip(route.nodes,route.nodes.dropFirst()) {
            cost += catalog.neighbors(pair.0).first { $0.node.id == pair.1 }!.cost
        }
        check(route.cost == cost,"route accounting")
        check(Set(route.nodes).count == route.nodes.count,"no loops")
    }
}
check(catalog.route(from:"campus",to:"gallery",avoiding:["gallery"]) == nil,"avoid destination")
expect(.catalog) {
    _ = try V15CosmosCatalog(nodes:catalog.nodes,links:[],start:catalog.start,revision:"broken")
}
let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
defer { try? FileManager.default.removeItem(at:root) }
let url = root.appendingPathComponent("cosmos.json")
let runtime = try V15CosmosRuntime(catalog:catalog,store:.init(url:url))
check(runtime.profile.compatible(catalog),"fresh")
check(runtime.profile.tools == [.lantern],"starter")
expect(.unavailable) { _ = try runtime.equip(.projector) }
expect(.noRoute) { _ = try runtime.move("library") }
_ = try runtime.select("gallery")
let moved = try runtime.followRoute()
check(moved == .arrived("gallery"),"route follow")
check(runtime.profile.energy == 96,"energy")
check(runtime.snapshot.route == nil,"route clear")
expect(.unavailable) { _ = try runtime.recharge() }
_ = try runtime.openExhibit()
expect(.busy) { _ = try runtime.move("campus") }
expect(.busy) { _ = try runtime.equip(.lantern) }
expect(.busy) { _ = try runtime.returnToCampus() }
expect(.unavailable) { _ = try runtime.place(.sun) }
_ = try runtime.beginArrangement()
let correction = try runtime.place(.diamond)
check(correction == .correction,"correction")
_ = try runtime.review()
_ = try runtime.beginArrangement()
for glyph in runtime.snapshot.current.exhibit!.glyphs { _ = try runtime.place(glyph) }
check(runtime.profile.collectionScore == 5,"first discovery")
check(runtime.profile.tools.contains(.prism),"tool unlock")
let restored = try V15CosmosRuntime(catalog:catalog,store:.init(url:url))
check(restored.profile == runtime.profile,"resume completed")
expect(.unavailable) { _ = try restored.place(.sun) }
_ = try restored.closeExhibit()
_ = try restored.openExhibit()
_ = try restored.beginArrangement()
for glyph in restored.snapshot.current.exhibit!.glyphs { _ = try restored.place(glyph) }
check(restored.profile.collectionScore == 5,"no replay score")
check(restored.profile.discoveries.first?.completions == 2,"record replay")
_ = try restored.closeExhibit()
_ = try restored.move("prism")
expect(.wrongTool) { _ = try restored.openExhibit() }
_ = try restored.equip(.prism)
_ = try restored.openExhibit()
_ = try restored.beginArrangement()
for glyph in restored.snapshot.current.exhibit!.glyphs { _ = try restored.place(glyph) }
check(restored.profile.collectionScore == 12,"second exhibit")
check(restored.profile.tools.contains(.resonator),"second unlock")
_ = try restored.closeExhibit()
_ = try restored.returnToCampus()
check(restored.profile.location == "campus" && restored.profile.energy == 100,"return")
check(restored.profile.collectionScore == 12,"return no score change")
for _ in 0..<12 {
    if restored.profile.energy >= 8 {
        _ = try restored.move("gallery")
        _ = try restored.move("campus")
    }
}
check(restored.profile.energy == 4,"bounded energy")
_ = try restored.move("gallery")
expect(.insufficientEnergy) { _ = try restored.move("campus") }
_ = try restored.returnToCampus()
check(restored.profile.energy == 100,"no softlock")
for _ in 0..<40 {
    _ = try restored.move("gallery")
    _ = try restored.move("campus")
    _ = try restored.recharge()
}
check(restored.profile.journal.count == 32,"bounded journal")
check(restored.profile.compatible(catalog),"valid repeated activity")
var invalid = restored.profile
invalid.collectionScore += 1
check(!invalid.compatible(catalog),"score validation")
expect(.profile) { try V15CosmosStore(url:url).save(invalid,catalog:catalog) }
let saved = try V15CosmosStore(url:url).load(catalog:catalog)
check(saved == restored.profile,"valid file intact")
try Data("{\"schema\":99}".utf8).write(to:url)
let badStore = V15CosmosStore(url:url)
do { _ = try badStore.load(catalog:catalog); fatalError("corrupt save accepted") } catch {}
expect(.protectedSave) { try badStore.save(restored.profile,catalog:catalog) }
let impossible = root.appendingPathComponent("file")
try Data([1]).write(to:impossible)
let blocked = try V15CosmosRuntime(catalog:catalog,store:.init(url:impossible.appendingPathComponent("child")))
do { _ = try blocked.move("gallery"); fatalError("failed write published") } catch {}
check(blocked.profile.location == "campus" && blocked.profile.energy == 100,"atomic failure")
print("V15 fictional Cosmos chart regression passed")
