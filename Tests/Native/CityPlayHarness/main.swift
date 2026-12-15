import Foundation

func check(_ value: @autoclosure () -> Bool, _ message: String) {
    precondition(value(), message)
}
func expect(_ expected: V15PlayError, _ body: () throws -> Void) {
    do {
        try body()
        fatalError("expected failure: \(expected)")
    } catch {
        check((error as? V15PlayError) == expected, "unexpected error: \(error)")
    }
}
let landmarks = [
    V13Landmark(id: "alpha", x: 0, z: 0),
    V13Landmark(id: "beta", x: 250, z: 0),
    V13Landmark(id: "gamma", x: 500, z: 0),
    V13Landmark(id: "delta", x: 800, z: 0)
]
let catalog = try V15PlayCatalog(landmarks: landmarks)
let reordered = try V15PlayCatalog(landmarks: landmarks.reversed())
check(catalog.tours == reordered.tours, "deterministic tour ordering")
check(catalog.signature == reordered.signature, "deterministic signature")
check(catalog.tours.count > 4, "multistop routes")

do {
    let first = catalog.tours[0]
    let completed: Set<String> = [first.id]
    func browse(_ filter: V15TourFilter = .all, _ order: V15TourOrder = .catalog,
                _ search: String = "") -> [V15PlayTour] {
        V15TourBrowse(filter: filter, order: order, search: search)
            .results(in: catalog, completed: completed)
    }
    check(browse() == catalog.tours, "default retains catalog order")
    check(browse(.completed) == [first], "completed activity filter")
    check(browse(.available).count == catalog.tours.count - 1, "available activity filter")
    check(!browse(.available).contains(first), "completed excluded")
    check(browse(.multiStop).allSatisfy { $0.landmarks.count > 1 }, "multi-stop filter")
    let query = first.landmarks[0].sourceID
    check(browse(.all, .catalog, "  " + query.uppercased() + "  ").contains(first),
          "case-insensitive trimmed landmark search")
    check(browse(.completed, .catalog, query) == [first], "combined search and filter")
    check(browse(.all, .catalog, "nonexistent-place-99").isEmpty, "empty search result")
    check(browse(.all, .catalog, String(repeating: "x", count: 10000)).isEmpty,
          "bounded pasted query")
    let shortest = browse(.all, .shortest)
    check(zip(shortest, shortest.dropFirst()).allSatisfy {
        $0.0.distance < $0.1.distance || ($0.0.distance == $0.1.distance && $0.0.id < $0.1.id)
    }, "distance ordering and deterministic ties")
    let most = browse(.all, .mostStops)
    check(zip(most, most.dropFirst()).allSatisfy {
        $0.0.landmarks.count >= $0.1.landmarks.count
    }, "stop-count ordering")
    let rewards = browse(.all, .reward)
    check(zip(rewards, rewards.dropFirst()).allSatisfy { $0.0.reward >= $0.1.reward },
          "reward ordering")
    check(Set(rewards.map(\.id)) == Set(catalog.tours.map(\.id)), "sorting preserves identity")
    check(V15TourBrowse(filter: .all, order: .reward, search: "")
        .results(in: reordered, completed: completed) == rewards,
          "deterministic browsing across source ordering")
    check(catalog.signature == reordered.signature, "browse does not change save signature")
}

expect(.invalidCatalog) { _ = try V15PlayCatalog(landmarks: [landmarks[0], landmarks[0]]) }
expect(.invalidCatalog) {
    _ = try V15PlayCatalog(landmarks: [.init(id:"bad",x:.infinity,z:0)])
}

do {
    var gate = V15TourPadGate()
    check(gate.poll([.confirm], neutral:false, eligible:true)==nil,"held open button rejected")
    check(gate.poll([], neutral:false, eligible:true)==nil,"non-neutral analog not armed")
    check(gate.poll([.confirm], neutral:false, eligible:true)==nil,"still disarmed")
    check(gate.poll([], neutral:true, eligible:true)==nil,"neutral rearm")
    check(gate.poll([.confirm], neutral:false, eligible:true) == .confirm,"single confirm")
    check(gate.poll([.confirm], neutral:false, eligible:true)==nil,"held button not repeated")
    check(gate.poll([.confirm,.back], neutral:false, eligible:true)==nil,"ambiguous chord rejected")
    check(gate.poll([], neutral:true, eligible:true)==nil,"release chord")
    check(gate.poll([.details], neutral:false, eligible:true) == .details,"single detail edge")
    check(gate.poll([.details], neutral:false, eligible:false)==nil,"inactive modal reset")
    check(gate.poll([.details], neutral:false, eligible:true)==nil,"return while held rejected")
    _ = gate.poll([], neutral:true, eligible:true)
    check(gate.poll([.walk], neutral:false, eligible:true) == .walk,"walk action after release")
    gate.reset()
    check(gate.poll([.rail], neutral:false, eligible:true)==nil,"disconnect rearm")
    var focus=V15TourPadFocus()
    focus.reconcile(catalog.tours)
    check(focus.id==catalog.tours.first?.id,"initial stable focus")
    focus.move(-1,rows:catalog.tours)
    check(focus.id==catalog.tours.last?.id,"wrap up")
    focus.move(1,rows:catalog.tours)
    check(focus.id==catalog.tours.first?.id,"wrap down")
    let saved=focus.id
    focus.reconcile(Array(catalog.tours.reversed()))
    check(focus.id==saved,"sort preserves focused identity")
    let subset=catalog.tours.filter{$0.id != saved}
    focus.reconcile(subset)
    check(focus.id==subset.first?.id,"filter removes old focus")
    check(focus.selected(subset)==subset.first,"selected catalog row")
    focus.reconcile([])
    check(focus.id==nil && focus.selected([])==nil,"empty results")
    focus.move(1,rows:[])
    check(focus.id==nil,"empty move no-op")
}

let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
defer { try? FileManager.default.removeItem(at: root) }
let url = root.appendingPathComponent("play.json")
let runtime = try V15PlayRuntime(catalog: catalog, store: .init(url: url))
let single = catalog.tours.first { $0.landmarks.count == 1 }!
let multi = catalog.tours.first { $0.landmarks.count == 3 }!
check(runtime.profile.balance == 0, "fresh credits")
check(runtime.profile.valid, "fresh profile")
check(runtime.snapshot.stops.isEmpty, "no markers without a tour")
_ = try runtime.beginTour(single.id)
check(runtime.snapshot.nextLandmark == single.landmarks[0], "active target")
check(runtime.snapshot.stops == [V15PlayStop(number: 1, landmark: single.landmarks[0], state: .current)],
      "one current marker for a single-stop exploration")
expect(.unavailable) { _ = try runtime.beginTour(multi.id) }
func sample(_ frame: UInt64, point: V15PlayLandmark, epoch: UInt64 = 1,
            speed: Double = 0, mode: String = "walk", indoors: Bool = false,
            offset: Double = 0) -> V13VisitSample {
    .init(epoch: epoch, frame: frame, x: point.x + offset, z: point.z,
          speed: speed, mode: mode, indoors: indoors)
}
let point = single.landmarks[0]
let revision = runtime.profile.revision
let paused = try runtime.observe(sample(1, point:point),paused:true,blocked:false)
check(paused == nil, "paused rejection")
let blocked = try runtime.observe(sample(2, point:point),paused:false,blocked:true)
check(blocked == nil, "modal rejection")
let moving = try runtime.observe(sample(3, point:point,speed:2),paused:false,blocked:false)
check(moving == nil, "moving rejection")
let car = try runtime.observe(sample(4, point:point,mode:"sedan"),paused:false,blocked:false)
check(car == nil, "vehicle rejection")
let indoors = try runtime.observe(sample(5, point:point,indoors:true),paused:false,blocked:false)
check(indoors == nil, "domain rejection")
let distant = try runtime.observe(sample(6, point:point,offset:36),paused:false,blocked:false)
check(distant == nil, "radius rejection")
let replay = try runtime.observe(sample(6, point:point),paused:false,blocked:false)
check(replay == nil, "stale frame")
check(runtime.profile.revision == revision, "no writes on ignored frames")
let done = try runtime.observe(sample(7, point:point),paused:false,blocked:false)
check(done == .tourCompleted(20), "qualified outdoor receipt")
check(runtime.profile.balance == 20, "earned")
check(runtime.profile.lifetimeEarned == 20, "ledger earned")
check(runtime.profile.visits == 1, "one site")
check(runtime.snapshot.stops.isEmpty, "completion clears markers")
expect(.unavailable) { _ = try runtime.beginTour(single.id) }
_ = try runtime.beginTour(multi.id)
check(runtime.snapshot.stops.map(\.number) == [1, 2, 3], "stable itinerary numbers")
check(runtime.snapshot.stops.map(\.id) == multi.landmarks.map(\.sourceID), "same atlas landmarks in tour order")
check(runtime.snapshot.stops.map(\.state) == [.current, .upcoming, .upcoming], "initial tour markers")
let a = try runtime.observe(sample(8,point:multi.landmarks[0]),paused:false,blocked:false)
check(a == .stopReached(1), "multistop stage one")
let wrong = try runtime.observe(sample(9,point:multi.landmarks[2]),paused:false,blocked:false)
check(wrong == nil, "no skip")
check(runtime.snapshot.stops.map(\.state) == [.visited, .current, .upcoming], "next marker only advances after a qualified stop")
let b = try runtime.observe(sample(10,point:multi.landmarks[1]),paused:false,blocked:false)
check(b == .stopReached(2), "multistop stage two")
let restored = try V15PlayRuntime(catalog: catalog, store: .init(url:url))
check(restored.profile == runtime.profile, "resume ordered progress")
check(restored.snapshot.nextLandmark == multi.landmarks[2], "resume target")
check(restored.snapshot.stops.map(\.state) == [.visited, .visited, .current], "resume map progress from disk")
restored.invalidateScene(epoch:1)
let old = try restored.observe(sample(11,point:multi.landmarks[2]),paused:false,blocked:false)
check(old == nil, "retired epoch")
let c = try restored.observe(sample(1,point:multi.landmarks[2],epoch:2),paused:false,blocked:false)
check(c == .tourCompleted(80), "new qualified epoch")
check(restored.profile.balance == 100, "tour credits")
check(restored.profile.visits == 4, "site count")
check(restored.snapshot.stops.isEmpty, "final stop clears itinerary")
let cancelled = try V15PlayRuntime(catalog: catalog, store: .init(url: root.appendingPathComponent("cancelled.json")))
_ = try cancelled.beginTour(multi.id)
_ = try cancelled.cancelTour()
check(cancelled.snapshot.stops.isEmpty, "cancel clears itinerary")
// Removed feature keys in legacy JSON must not break real exploration records.
let legacy = try JSONEncoder().encode(restored.profile)
var legacyObject = try JSONSerialization.jsonObject(with:legacy) as! [String:Any]
legacyObject["items"]=["postcard-skyline"]
legacyObject["patterns"]=[["id":"pattern-01","completions":1]]
legacyObject["puzzle"]=["levelID":"pattern-01"]
legacyObject["equippedTheme"]="theme-ocean"
let legacyBytes=try JSONSerialization.data(withJSONObject:legacyObject)
let migrated=try JSONDecoder().decode(V15PlayProfile.self,from:legacyBytes)
check(migrated==restored.profile,"legacy fields ignored without losing tours")
let saved = try Data(contentsOf:url)
var corrupt = restored.profile
corrupt.lifetimeSpent += 1
check(!corrupt.valid, "ledger tamper rejected")
expect(.invalidProfile) { try V15PlayStore(url:url).save(corrupt,catalog:catalog) }
check(try! Data(contentsOf:url) == saved, "invalid write preserves prior save")
try Data("{\"schema\":99}".utf8).write(to:url)
let damaged = V15PlayStore(url:url)
do {
    _ = try damaged.load(catalog:catalog)
    fatalError("corrupt save accepted")
} catch {}
check(damaged.isProtected, "corrupt save protected")
expect(.protectedSave) { try damaged.save(restored.profile,catalog:catalog) }
let impossible = root.appendingPathComponent("parent")
try Data([1]).write(to:impossible)
let cannotWrite = try V15PlayRuntime(catalog:catalog,
                                     store:.init(url:impossible.appendingPathComponent("profile")))
do {
    _ = try cannotWrite.beginTour(single.id)
    fatalError("write failure published")
} catch {}
check(cannotWrite.profile.activity.active == nil, "atomic publication on I/O failure")
let alternateURL = root.appendingPathComponent("alternate.json")
let original = try V15PlayRuntime(catalog:catalog,store:.init(url:alternateURL))
_ = try original.beginTour(single.id)
let changed = try V15PlayCatalog(landmarks:[.init(id:"alpha",x:100,z:0),
                                           landmarks[1],landmarks[2],landmarks[3]])
expect(.incompatibleActivity) {
    _ = try V15PlayRuntime(catalog:changed,store:.init(url:alternateURL))
}
print("V15 city play checks passed")

do {
    // Real runtime, one atomic CityPlay file. Exercise purchase, refund,
    // reopening, insufficient credits and blocked write without a fake store.
    let retail = try V15RetailCatalog.standard()
    let shop = V15RetailStockContext(outlet:"market-50-1",period:3)
    let other = V15RetailStockContext(outlet:"market-55-1",period:3)
    let retailRoot = root.appendingPathComponent("retail-live")
    let path = retailRoot.appendingPathComponent("CityPlay-v1.json")
    var seeded = V15PlayProfile(catalog:catalog)
    seeded.activity.credits = 100
    seeded.lifetimeEarned = 100
    check(seeded.activity.wellbeing.applyStatus(25),"game state fixture")
    try V15PlayStore(url:path).save(seeded,catalog:catalog)
    let player = try V15PlayRuntime(catalog:catalog,store:.init(url:path))
    var basket = V15RetailCart()
    try basket.add(retail.product("water")!,account:player.retailAccount(catalog:retail),context:shop,catalog:retail)
    try basket.add(retail.product("bread")!,account:player.retailAccount(catalog:retail),context:shop,catalog:retail)
    let quote = try basket.quote(catalog:retail,account:player.retailAccount(catalog:retail),context:shop)
    let before = player.profile
    let bytesBefore = try Data(contentsOf:path)
    let purchase = try player.checkoutRetail(quote,catalog:retail)
    check(purchase.total == 7 && player.profile.balance == 93,"actual shared wallet debit")
    check(player.profile.lifetimeSpent == 7 && player.profile.revision == before.revision+1,"one atomic revision")
    check(player.retailAccount(catalog:retail).available("water",context:shop,catalog:retail)==29,"physical outlet depletion")
    check(player.retailAccount(catalog:retail).available("water",context:other,catalog:retail)==30,"other outlet isolated")
    check(try! Data(contentsOf:path) != bytesBefore,"purchase persisted")
    let reload = try V15PlayRuntime(catalog:catalog,store:.init(url:path))
    check(reload.profile == player.profile,"purchase persisted across reload")
    let afterPurchase = reload.profile
    let purchaseBytes = try Data(contentsOf:path)
    do {
        _ = try reload.checkoutRetail(quote,catalog:retail)
        fatalError("replayed checkout")
    } catch V15RetailError.stale {}
    do {
        _ = try reload.refundRetail(purchase.id,context:other,catalog:retail)
        fatalError("wrong outlet refund")
    } catch V15RetailError.stale {}
    check(reload.profile == afterPurchase && (try! Data(contentsOf:path)) == purchaseBytes,"rejected operations do not write")
    let refund = try reload.refundRetail(purchase.id,context:shop,catalog:retail)
    check(refund.returned && reload.profile.balance==100 && reload.profile.lifetimeSpent==0,"shared wallet refund")
    check(reload.retailAccount(catalog:retail).ownedUnits==0,"refund removes purchased units")
    check(reload.retailAccount(catalog:retail).available("water",context:shop,catalog:retail)==30,"refund restores stock")
    let quote2 = try basket.quote(catalog:retail,account:reload.retailAccount(catalog:retail),context:shop)
    let purchase2 = try reload.checkoutRetail(quote2,catalog:retail)
    try reload.useRetail("water",catalog:retail)
    check(reload.profile.activity.wellbeing.hp==85,"purchased supply applies game state")
    check(reload.retailAccount(catalog:retail).owned("water")==0,"consumed unit removed")
    check(reload.retailAccount(catalog:retail).refundable(context:shop,catalog:retail)==nil,"used purchase not refundable")
    check(purchase2.id>purchase.id && reload.profile.valid,"ledger invariant")
    let lastGood = reload.profile
    let lastBytes = try Data(contentsOf:path)
    // Replace the containing directory with a file to force an actual write
    // failure. The runtime must retain its old published profile.
    try FileManager.default.removeItem(at:retailRoot)
    try Data([0x01]).write(to:retailRoot)
    let pending = try basket.quote(catalog:retail,account:reload.retailAccount(catalog:retail),context:shop)
    do {
        _ = try reload.checkoutRetail(pending,catalog:retail)
        fatalError("failed write published debit")
    } catch {}
    check(reload.profile==lastGood,"failed checkout preserves full profile")
    try FileManager.default.removeItem(at:retailRoot)
    try FileManager.default.createDirectory(at:retailRoot,withIntermediateDirectories:true)
    try lastBytes.write(to:path,options:.atomic)
    let recovered = try V15PlayRuntime(catalog:catalog,store:.init(url:path))
    check(recovered.profile==lastGood,"last good profile restorable")
}
print("V15 integrated city credits and retail persistence passed")

do {
    let routeURL=root.appendingPathComponent("expanded-route.json")
    let old=try V15PlayRuntime(catalog:catalog,store:.init(url:routeURL))
    _=try old.beginTour(multi.id)
    let progress=try old.observe(sample(1,point:multi.landmarks[0]),paused:false,blocked:false)
    check(progress == .stopReached(1),"migration fixture progress")
    check(old.profile.activeDefinition==multi.definition,"exact witness persisted")
    let expanded=try V15PlayCatalog(landmarks:landmarks+[.init(id:"zzz-new",x:12000,z:12000)])
    check(expanded.signature != catalog.signature,"additive catalog signature changed")
    check(expanded.tour(multi.id)?.definition==multi.definition,"unchanged active definition")
    let migrated=try V15PlayRuntime(catalog:expanded,store:.init(url:routeURL))
    check(migrated.profile.catalogSignature==expanded.signature,"updated catalog signature")
    check(migrated.profile.activity==old.profile.activity && migrated.profile.visits==old.profile.visits,
          "preserved progress and credits")
    check(migrated.profile.revision==old.profile.revision+1,"one migration revision")
    let bytes=try Data(contentsOf:routeURL)
    let reopened=try V15PlayRuntime(catalog:expanded,store:.init(url:routeURL))
    check(reopened.profile==migrated.profile && (try! Data(contentsOf:routeURL))==bytes,"idempotent migration")
    _=try reopened.cancelTour()
    check(reopened.profile.activeDefinition==nil,"cancel clears witness")
    // A legacy active route without evidence remains protected across
    // an unknown catalog; loading against its exact original catalog
    // first can bind the definition safely.
    let legacyURL=root.appendingPathComponent("legacy-active-route.json")
    var legacyProfile=old.profile
    legacyProfile.activeDefinition=nil
    let legacyData=try JSONEncoder().encode(legacyProfile)
    try legacyData.write(to:legacyURL)
    let protected=V15PlayStore(url:legacyURL)
    expect(.incompatibleActivity){_=try protected.load(catalog:expanded)}
    check(protected.isProtected && (try! Data(contentsOf:legacyURL))==legacyData,"unknown legacy preserved")
    let bound=try V15PlayStore(url:legacyURL).load(catalog:catalog)
    check(bound.activeDefinition==multi.definition,"legacy binds only exact catalog")
    let rebound=try V15PlayStore(url:legacyURL).load(catalog:expanded)
    check(rebound.activity==old.profile.activity,"bound legacy preserves route")
    var bad=old.profile
    let definition=multi.definition
    bad.activeDefinition = .init(id:definition.id,kind:definition.kind,points:definition.points,reward:definition.reward+1)
    let badURL=root.appendingPathComponent("changed-reward.json")
    let badBytes=try JSONEncoder().encode(bad)
    try badBytes.write(to:badURL)
    expect(.incompatibleActivity){_=try V15PlayStore(url:badURL).load(catalog:catalog)}
    check((try! Data(contentsOf:badURL))==badBytes,"changed definition protected")
}
print("V15_CITY_PLAY_CATALOG_MIGRATION PASS")

do {
    // Seed a valid old profile with nonempty history and an incompatible
    // in-progress route. The only approved loss is its active itinerary.
    let oldURL=root.appendingPathComponent("recovery-live.json")
    var old=V15PlayProfile(catalog:catalog)
    old.activity.completed=[single.id]
    old.activity.active = .init(id:multi.id,next:1)
    old.activeDefinition=multi.definition
    old.activity.credits=73
    old.lifetimeEarned=100
    old.lifetimeSpent=27
    old.visits=2
    check(old.activity.wellbeing.applyStatus(19),"recovery game status fixture")
    old.lodgingRestClaims=[UUID().uuidString.lowercased()]
    let retail=try V15RetailCatalog.standard()
    old.retail = .fresh(catalog:retail)
    try V15PlayStore(url:oldURL).save(old,catalog:catalog)
    let bytes=try Data(contentsOf:oldURL)
    let reduced=try V15PlayCatalog(landmarks:[landmarks[0]])
    check(reduced.tour(multi.id)==nil,"old active route removed")
    let store=V15PlayStore(url:oldURL)
    expect(.incompatibleActivity){_=try store.load(catalog:reduced)}
    let proposal=try store.prepareRecovery(catalog:reduced)
    check(proposal.routeID==multi.id && proposal.visitedStops==1 &&
          proposal.balance==73 && proposal.completedTours==1 && proposal.hp==81 &&
          proposal.visits==2,"read-only recovery summary")
    check((try! Data(contentsOf:oldURL))==bytes,"preview leaves original intact")
    let result=try store.recover(proposal,catalog:reduced)
    check(store.recoveryStage=="committed","recovery bytes verified before publication")
    check(!store.isProtected && (try! Data(contentsOf:result.backup))==bytes,
          "backup is exact original")
    check(result.profile.activity.active==nil && result.profile.activeDefinition==nil,
          "only active route cleared")
    check(result.profile.activity.completed==old.activity.completed &&
          result.profile.activity.wellbeing==old.activity.wellbeing &&
          result.profile.balance==old.balance && result.profile.lifetimeEarned==old.lifetimeEarned &&
          result.profile.lifetimeSpent==old.lifetimeSpent && result.profile.visits==old.visits &&
          result.profile.retail==old.retail && result.profile.lodgingRestClaims==old.lodgingRestClaims,
          "all other state retained")
    check(result.profile.revision==old.revision+1 &&
          result.profile.catalogSignature==reduced.signature,"one recovery revision")
    let recoveredBytes=try Data(contentsOf:oldURL)
    check(recoveredBytes.count != bytes.count,"fixture exercises different metadata size")
    let sameOwner=try store.load(catalog:reduced)
    check(sameOwner==result.profile,"same store reopens replacement after metadata change")
    let persisted=try V15PlayRuntime(catalog:reduced,store:.init(url:oldURL))
    check(persisted.profile==result.profile,"reopen recovered save")
    expect(.unavailable){_=try store.recover(proposal,catalog:reduced)}
    // Stale approval cannot replace a changed original.
    let staleURL=root.appendingPathComponent("stale-recovery.json")
    try bytes.write(to:staleURL)
    let staleStore=V15PlayStore(url:staleURL)
    expect(.incompatibleActivity){_=try staleStore.load(catalog:reduced)}
    let stale=try staleStore.prepareRecovery(catalog:reduced)
    var newer=old
    newer.revision+=1
    let newerBytes=try JSONEncoder().encode(newer)
    try newerBytes.write(to:staleURL,options:.atomic)
    expect(.incompatibleActivity){_=try staleStore.recover(stale,catalog:reduced)}
    check(staleStore.isProtected && (try! Data(contentsOf:staleURL))==newerBytes,
          "stale approval preserves changed file")
    let corruptURL=root.appendingPathComponent("corrupt-recovery.json")
    var corrupt=old
    corrupt.lifetimeSpent+=1
    let corruptBytes=try JSONEncoder().encode(corrupt)
    try corruptBytes.write(to:corruptURL)
    expect(.invalidProfile){_=try V15PlayStore(url:corruptURL).prepareRecovery(catalog:reduced)}
    check((try! Data(contentsOf:corruptURL))==corruptBytes,"corrupt ledger never recoverable")
    let compatibleURL=root.appendingPathComponent("compatible-recovery.json")
    try bytes.write(to:compatibleURL)
    expect(.unavailable){_=try V15PlayStore(url:compatibleURL).prepareRecovery(catalog:catalog)}
}
print("V15_CITY_PLAY_PROTECTED_RECOVERY PASS")

do {
    let path=root.appendingPathComponent("suspended-tour.json")
    let runtime=try V15PlayRuntime(catalog:catalog,store:.init(url:path))
    expect(.unavailable){_=try runtime.setTourSuspended(true)}
    _=try runtime.beginTour(multi.id)
    let reached=try runtime.observe(sample(1,point:multi.landmarks[0]),paused:false,blocked:false)
    check(reached == .stopReached(1),"first stop")
    let progress=runtime.profile.activity
    let revision=runtime.profile.revision
    let paused=try runtime.setTourSuspended(true)
    check(paused == .tourSuspended && runtime.profile.revision==revision+1,"one atomic suspension revision")
    check(runtime.snapshot.isSuspended && runtime.snapshot.mapStops.isEmpty &&
          runtime.snapshot.stops.count==3,"map hidden, itinerary retained")
    let ignored=try runtime.observe(sample(2,point:multi.landmarks[1]),paused:false,blocked:false)
    check(ignored==nil && runtime.profile.activity==progress,"suspended visit ignored")
    expect(.unavailable){_=try runtime.setTourSuspended(true)}
    expect(.unavailable){_=try runtime.beginTour(single.id)}
    let saved=try V15PlayRuntime(catalog:catalog,store:.init(url:path))
    check(saved.profile==runtime.profile && saved.snapshot.isSuspended,"suspension survives restart")
    _=try runtime.setTourSuspended(false)
    let replay=try runtime.observe(sample(2,point:multi.landmarks[1]),paused:false,blocked:false)
    check(replay==nil,"suspended sample cannot replay")
    let blocked=try runtime.observe(sample(3,point:multi.landmarks[1]),paused:true,blocked:false)
    let old=try runtime.observe(sample(3,point:multi.landmarks[1]),paused:false,blocked:false)
    check(blocked==nil && old==nil,"paused sample cannot replay")
    let next=try runtime.observe(sample(4,point:multi.landmarks[1]),paused:false,blocked:false)
    check(next == .stopReached(2) && runtime.snapshot.mapStops.count==3,"resume advances on new frame")
    let done=try runtime.observe(sample(5,point:multi.landmarks[2]),paused:false,blocked:false)
    check(done == .tourCompleted(80) && runtime.profile.tourSuspended==nil,"completion clears suspension")
    let cancelURL=root.appendingPathComponent("suspended-cancel.json")
    let cancelled=try V15PlayRuntime(catalog:catalog,store:.init(url:cancelURL))
    _=try cancelled.beginTour(multi.id)
    _=try cancelled.setTourSuspended(true)
    _=try cancelled.cancelTour()
    check(cancelled.profile.tourSuspended==nil && cancelled.profile.activity.active==nil,"cancel clears suspension")
    var invalid=cancelled.profile
    invalid.tourSuspended=true
    check(!invalid.valid,"orphan suspended flag rejected")
    let migrationURL=root.appendingPathComponent("suspended-migration.json")
    let original=try V15PlayRuntime(catalog:catalog,store:.init(url:migrationURL))
    _=try original.beginTour(multi.id)
    _=try original.setTourSuspended(true)
    let expanded=try V15PlayCatalog(landmarks:landmarks+[.init(id:"zzz-new",x:12000,z:12000)])
    let migrated=try V15PlayRuntime(catalog:expanded,store:.init(url:migrationURL))
    check(migrated.snapshot.isSuspended && migrated.profile.activity==original.profile.activity,"compatible migration preserves suspension")
    let reduced=try V15PlayCatalog(landmarks:[landmarks[0]])
    let store=V15PlayStore(url:migrationURL)
    expect(.incompatibleActivity){_=try store.load(catalog:reduced)}
    let proposal=try store.prepareRecovery(catalog:reduced)
    let recovery=try store.recover(proposal,catalog:reduced)
    check(recovery.profile.tourSuspended==nil && recovery.profile.activity.active==nil,"explicit recovery clears suspension")
}
print("V15_CITY_PLAY_SUSPEND_RESUME PASS")

do{
    let path=root.appendingPathComponent("history.json")
    let runtime=try V15PlayRuntime(catalog:catalog,store:.init(url:path))
    _=try runtime.beginTour(single.id)
    _=try runtime.observe(sample(1,point:single.landmarks[0]),paused:false,blocked:false)
    check(runtime.profile.recordedTours.count==1,"actual completion recorded")
    let first=runtime.profile.recordedTours[0]
    check(first.id==single.id && first.stopCount==1 && first.awarded==20 &&
          first.revision==runtime.profile.revision,"committed award and revision")
    _=try runtime.beginTour(multi.id)
    _=try runtime.observe(sample(2,point:multi.landmarks[0]),paused:false,blocked:false)
    check(runtime.profile.recordedTours.count==1,"partial progress not a completion")
    _=try runtime.observe(sample(3,point:multi.landmarks[1]),paused:false,blocked:false)
    _=try runtime.observe(sample(4,point:multi.landmarks[2]),paused:false,blocked:false)
    check(runtime.profile.recordedTours.map(\.id)==[multi.id,single.id],"most recent first")
    check(runtime.profile.recordedTourCredits==100 && runtime.profile.unrecordedCompletedCount==0,"exact ledger")
    let expanded=try V15PlayCatalog(landmarks:landmarks+[.init(id:"zzz-new",x:12000,z:12000)])
    let reopened=try V15PlayRuntime(catalog:expanded,store:.init(url:path))
    check(reopened.profile.recordedTours==runtime.profile.recordedTours,"history survives catalog change")
    var legacy=runtime.profile
    legacy.tourHistory=nil
    check(legacy.valid && legacy.unrecordedCompletedCount==2 && legacy.recordedTourCredits==0,"legacy no fabricated detail")
    var bad=runtime.profile
    bad.tourHistory=[first,first]
    check(!bad.valid,"duplicate receipt")
    bad=runtime.profile
    bad.tourHistory=[.init(id:"nonexistent",title:"fixture",revision:1,stopCount:1,awarded:1)]
    check(!bad.valid,"uncompleted receipt")
    bad=runtime.profile
    bad.tourHistory=[.init(id:single.id,title:"fixture",revision:first.revision,stopCount:1,awarded:500)]
    check(!bad.valid,"history cannot exceed lifetime award")
    let cappedURL=root.appendingPathComponent("history-capped.json")
    var capped=V15PlayProfile(catalog:catalog)
    capped.activity.credits=V15ActivityRules.maxCredits-5
    capped.lifetimeEarned=capped.activity.credits
    try V15PlayStore(url:cappedURL).save(capped,catalog:catalog)
    let cap=try V15PlayRuntime(catalog:catalog,store:.init(url:cappedURL))
    _=try cap.beginTour(single.id)
    let event=try cap.observe(sample(1,point:single.landmarks[0]),paused:false,blocked:false)
    check(event == .tourCompleted(5) && cap.profile.recordedTours.first?.awarded==5,"actual capped award not advertised reward")
    let title=V15TourCompletion.boundedTitle(String(repeating:"纽约",count:256))
    check(title.utf8.count<=192 && !title.isEmpty,"bounded Unicode title")
}
print("V15_CITY_PLAY_COMPLETION_HISTORY PASS")

do{
    let path=root.appendingPathComponent("replay-tour.json")
    let runtime=try V15PlayRuntime(catalog:catalog,store:.init(url:path))
    expect(.unavailable){_=try runtime.beginReplay(multi.id)}
    _=try runtime.beginTour(multi.id)
    for (i,landmark) in multi.landmarks.enumerated(){
        _=try runtime.observe(sample(UInt64(i+1),point:landmark),paused:false,blocked:false)
    }
    let original=runtime.profile
    let start=try runtime.beginReplay(multi.id)
    check(start == .replayStarted && runtime.snapshot.isReplay,"repeat route started")
    check(runtime.profile.activity==original.activity,"first completion state intact")
    expect(.unavailable){_=try runtime.beginTour(single.id)}
    expect(.unavailable){_=try runtime.beginReplay(multi.id)}
    let stage=try runtime.observe(sample(4,point:multi.landmarks[0]),paused:false,blocked:false)
    check(stage == .stopReached(1),"repeat first stop")
    _=try runtime.setTourSuspended(true)
    let ignored=try runtime.observe(sample(5,point:multi.landmarks[1]),paused:false,blocked:false)
    check(ignored==nil && runtime.snapshot.mapStops.isEmpty,"repeat suspension")
    let expanded=try V15PlayCatalog(landmarks:landmarks+[.init(id:"zzz-new",x:12000,z:12000)])
    let restored=try V15PlayRuntime(catalog:expanded,store:.init(url:path))
    check(restored.snapshot.isReplay && restored.snapshot.isSuspended &&
          restored.profile.replayTour?.next==1,"repeat route survives additive migration")
    _=try runtime.setTourSuspended(false)
    let stale=try runtime.observe(sample(5,point:multi.landmarks[1]),paused:false,blocked:false)
    check(stale==nil,"repeat stale frame rejected")
    _=try runtime.observe(sample(6,point:multi.landmarks[1]),paused:false,blocked:false)
    let done=try runtime.observe(sample(7,point:multi.landmarks[2]),paused:false,blocked:false)
    check(done == .replayCompleted && runtime.profile.currentTour==nil,"repeat completion")
    check(runtime.profile.activity==original.activity &&
          runtime.profile.tourHistory==original.tourHistory &&
          runtime.profile.balance==original.balance &&
          runtime.profile.visits==original.visits &&
          runtime.profile.lifetimeEarned==original.lifetimeEarned,"no duplicate first-visit accounting")
    _=try runtime.beginReplay(multi.id)
    _=try runtime.setTourSuspended(true)
    _=try runtime.cancelTour()
    check(runtime.profile.currentTour==nil && runtime.profile.replayDefinition==nil &&
          !runtime.profile.isTourSuspended,"cancel clears repeat state")
    var invalid=runtime.profile
    invalid.replayTour = .init(id:single.id,next:0)
    invalid.replayDefinition=single.definition
    check(!invalid.valid,"uncompleted repeat rejected")
    _=try runtime.beginReplay(multi.id)
    let reduced=try V15PlayCatalog(landmarks:[landmarks[0]])
    let store=V15PlayStore(url:path)
    expect(.incompatibleActivity){_=try store.load(catalog:reduced)}
    let proposal=try store.prepareRecovery(catalog:reduced)
    let recovered=try store.recover(proposal,catalog:reduced)
    check(recovered.profile.currentTour==nil && recovered.profile.replayDefinition==nil &&
          recovered.profile.tourHistory==original.tourHistory &&
          recovered.profile.activity==original.activity,"repeat recovery retains original history")
}
print("V15_CITY_PLAY_REPEAT_TOUR PASS")

do{
    var gate=V15PlayFeedbackGate()
    func sample(_ event:V15PlayEvent,_ epoch:UInt64,_ frame:UInt64,_ revision:UInt64,_ time:Double)->V15PlayFeedback{
        .init(event:event,epoch:epoch,frame:frame,revision:revision,observedAt:time)
    }
    let stop=sample(.stopReached(1),1,10,2,10)
    check(stop.valid && stop.duration==1.8,"stop timing")
    check(stop.opacity(now:10)==0 && stop.opacity(now:10.14)>0.99,"smooth entry")
    check(stop.opacity(now:11.7)<0.5 && stop.opacity(now:11.9)==0,"automatic expiry")
    check(gate.offer(stop,scope:1,now:10),"qualified visual receipt")
    check(gate.visible(now:10.2,scope:1,eligible:true)==stop,"visible feedback")
    check(gate.visible(now:10.2,scope:1,eligible:false)==nil,"modal hidden")
    check(gate.visible(now:10.2,scope:2,eligible:true)==nil,"old scope hidden")
    check(!gate.offer(stop,scope:1,now:10.1),"duplicate rejected")
    let done=sample(.tourCompleted(80),1,11,3,10.2)
    check(gate.offer(done,scope:1,now:10.2),"new completion replaces stop")
    check(gate.visible(now:10.5,scope:1,eligible:true)==done,"completion visible")
    check(!gate.offer(sample(.replayCompleted,1,12,3,10.3),scope:1,now:10.3),"duplicate revision")
    gate.clear()
    check(gate.current==nil && !gate.offer(done,scope:1,now:10.3),"clear retains replay fence")
    check(!gate.offer(sample(.tourCompleted(501),1,12,4,10.4),scope:1,now:10.4),"invalid award")
    check(!gate.offer(sample(.tourStarted,1,12,4,10.4),scope:1,now:10.4),"not a completion")
    check(!gate.offer(sample(.replayCompleted,2,1,4,10.4),scope:2,now:11),"late")
    check(gate.offer(sample(.replayCompleted,2,1,4,11),scope:2,now:11),"new scope")
    check(gate.visible(now:14,scope:2,eligible:true)==nil,"expired completion")
}
print("V15_CITY_PLAY_FEEDBACK PASS")

do{
    let directory=root.appendingPathComponent("activity-restart")
    let url=directory.appendingPathComponent("profile.json")
    let seed=try V15PlayRuntime(catalog:catalog,store:.init(url:url))
    _=try seed.beginTour(single.id)
    _=try seed.observe(sample(1,point:single.landmarks[0]),paused:false,blocked:false)
    _=try seed.beginTour(multi.id)
    _=try seed.observe(sample(2,point:multi.landmarks[0]),paused:false,blocked:false)
    _=try seed.setTourSuspended(true)
    var exhausted=seed.profile
    check(exhausted.activity.wellbeing.applyStatus(100),"abstract HP fixture")
    try V15PlayStore(url:url).save(exhausted,catalog:catalog)
    let player=try V15PlayRuntime(catalog:catalog,store:.init(url:url))
    let original=player.profile
    let originalBytes=try Data(contentsOf:url)
    let proposal=player.snapshot.restartProposal!
    check(proposal.visitedStops==1 && proposal.currentTourID==multi.id,"restart identifies unfinished route")
    check(proposal.completedTours==1 && proposal.balance==20,"retained ledger preview")
    check(player.snapshot.requiresRestart && player.snapshot.mapStops.isEmpty &&
        player.snapshot.nextLandmark==nil,"restart required hides active navigation")
    check(player.snapshot.stops.count==3,"retain itinerary for confirmation")
    expect(.unavailable){_=try player.setTourSuspended(false)}
    expect(.unavailable){_=try player.beginTour(single.id)}
    let ignored=try player.observe(sample(1,point:multi.landmarks[1]),paused:false,blocked:false)
    check(ignored==nil && player.profile==original,"zero HP cannot progress")
    check(try! Data(contentsOf:url)==originalBytes,"preview never writes")
    let event=try player.restartActivity(proposal)
    check(event == .activityRestarted,"committed restart")
    check(player.profile.activity.wellbeing.hp==100 && player.profile.currentTour==nil,
        "HP and current route reset")
    check(player.profile.tourSuspended==nil && player.profile.activeDefinition==nil,
        "route flags cleared")
    check(player.profile.balance==original.balance && player.profile.visits==original.visits &&
        player.profile.tourHistory==original.tourHistory && player.profile.activity.completed==original.activity.completed &&
        player.profile.lifetimeEarned==original.lifetimeEarned && player.profile.lifetimeSpent==original.lifetimeSpent,
        "no economy or history reset")
    check(player.profile.revision==original.revision+1,"exactly one commit")
    expect(.unavailable){_=try player.restartActivity(proposal)}
    let reopened=try V15PlayRuntime(catalog:catalog,store:.init(url:url))
    check(reopened.profile==player.profile && reopened.snapshot.restartProposal==nil,"restart survives process reopen")
    _=try reopened.beginReplay(single.id)
    var replay=reopened.profile
    check(replay.activity.wellbeing.applyStatus(100),"repeat route fixture")
    try V15PlayStore(url:url).save(replay,catalog:catalog)
    let repeatPlayer=try V15PlayRuntime(catalog:catalog,store:.init(url:url))
    let repeatProposal=repeatPlayer.snapshot.restartProposal!
    check(repeatProposal.isReplay,"replay identity")
    let stale=repeatProposal
    let claim=UUID().uuidString.lowercased()
    _=try repeatPlayer.claimLodgingRest(.init(stayID:claim,epoch:1,frame:1,
        observedAt:1),now:1,currentEpoch:1)
    check(repeatPlayer.profile.revision==stale.revision+1,"new revision before confirmation")
    expect(.unavailable){_=try repeatPlayer.restartActivity(stale)}
    check(repeatPlayer.profile.isReplay,"stale approval cannot clear route")
    let fresh=repeatPlayer.snapshot.restartProposal!
    _=try repeatPlayer.restartActivity(fresh)
    check(repeatPlayer.profile.replayTour==nil && repeatPlayer.profile.replayDefinition==nil,
        "repeat route cleared")
    check(repeatPlayer.profile.lodgingRestClaims?.contains(claim)==true &&
        repeatPlayer.profile.tourHistory==original.tourHistory,"other saved domains preserved")
    var failure=repeatPlayer.profile
    check(failure.activity.wellbeing.applyStatus(100),"I/O failure fixture")
    try V15PlayStore(url:url).save(failure,catalog:catalog)
    let blocked=try V15PlayRuntime(catalog:catalog,store:.init(url:url))
    let before=blocked.profile
    let approval=blocked.snapshot.restartProposal!
    try FileManager.default.removeItem(at:directory)
    try Data([1]).write(to:directory)
    do{_=try blocked.restartActivity(approval);fatalError("failed write published")}
    catch{}
    check(blocked.profile==before && blocked.snapshot.requiresRestart,"atomic restart failure")
}
print("V15_CITY_PLAY_HP_RESTART PASS")

do {
    let directory=FileManager.default.temporaryDirectory
        .appendingPathComponent("v15-care-commit-"+UUID().uuidString,isDirectory:true)
    let url=directory.appendingPathComponent("CityPlay.json")
    defer{try? FileManager.default.removeItem(at:directory)}
    let store=V15PlayStore(url:url)
    var initial=V15PlayProfile(catalog:catalog)
    check(initial.activity.wellbeing.applyStatus(60),"care fixture")
    try store.save(initial,catalog:catalog)
    let player=try V15PlayRuntime(catalog:catalog,store:store)
    func receipt(_ epoch:UInt64,_ frame:UInt64,_ time:Double=10)->V15CareObservation{
        .init(epoch:epoch,frame:frame,room:0,layout:15,
              x:V15CareAccess.approachX,z:V15CareAccess.approachZ,observedAt:time)
    }
    let saved=try Data(contentsOf:url)
    let sample=receipt(1,1)
    check(sample.valid,"qualified care fixture")
    let expired=try player.recoverCare(sample,now:12,epoch:1)
    check(expired==nil && player.profile==initial,"expired care receipt")
    let foreign=try player.recoverCare(sample,now:10,epoch:2)
    check(foreign==nil && player.profile==initial,"foreign care receipt")
    try FileManager.default.removeItem(at:directory)
    try Data([1]).write(to:directory)
    do{
        _=try player.recoverCare(sample,now:10,epoch:1)
        fatalError("failed care write published")
    }catch{}
    check(player.profile==initial,"failed atomic write preserves profile")
    try FileManager.default.removeItem(at:directory)
    try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
    try saved.write(to:url)
    let retried=try player.recoverCare(sample,now:10.5,epoch:1)
    check(retried == .careRecovered(25),"fresh recovery receipt retry")
    check(player.profile.activity.wellbeing.hp==65,"one recovery applied")
    check(player.profile.revision==initial.revision+1,"exactly one committed recovery")
    let committed=player.profile
    let replay=try player.recoverCare(sample,now:10.5,epoch:1)
    check(replay==nil && player.profile==committed,"successful receipt consumed")
    player.invalidateScene(epoch:1)
    let retired=try player.recoverCare(receipt(1,2),now:10,epoch:1)
    check(retired==nil && player.profile==committed,"retired scene rejected")
    let fresh=try player.recoverCare(receipt(2,1),now:10,epoch:2)
    check(fresh == .careRecovered(25),"fresh scene may recover")
    check(player.profile.activity.wellbeing.hp==90,"recovery remains bounded")
    let final=try player.recoverCare(receipt(2,2),now:10,epoch:2)
    check(final == .careRecovered(10),"clamped final recovery")
    let full=player.profile
    let noOp=try player.recoverCare(receipt(2,3),now:10,epoch:2)
    check(noOp==nil && player.profile==full,"full HP no-op")
    let reopened=try V15PlayRuntime(catalog:catalog,store:.init(url:url))
    check(reopened.profile==full,"committed recovery survives reopen")
    check(reopened.profile.balance==initial.balance && reopened.profile.visits==initial.visits &&
          reopened.profile.tourHistory==initial.tourHistory,"recovery preserves unrelated state")
}
print("V15_CITY_PLAY_CARE_ATOMIC_RECEIPT PASS")

do {
    let directory=FileManager.default.temporaryDirectory
        .appendingPathComponent("v15-lodging-receipt-"+UUID().uuidString,isDirectory:true)
    let url=directory.appendingPathComponent("CityPlay.json")
    defer{try? FileManager.default.removeItem(at:directory)}
    let store=V15PlayStore(url:url)
    var initial=V15PlayProfile(catalog:catalog)
    check(initial.activity.wellbeing.applyStatus(60),"lodging fixture")
    try store.save(initial,catalog:catalog)
    let player=try V15PlayRuntime(catalog:catalog,store:store)
    let first=UUID().uuidString.lowercased()
    let second=UUID().uuidString.lowercased()
    let third=UUID().uuidString.lowercased()
    func receipt(_ id:String,_ epoch:UInt64,_ frame:UInt64,_ time:Double=10)->V15LodgingRestReceipt{
        .init(stayID:id,epoch:epoch,frame:frame,observedAt:time)
    }
    let originalBytes=try Data(contentsOf:url)
    let rejected:[(V15LodgingRestReceipt,Double,UInt64)]=[
        (receipt(first,0,1),10,0),
        (receipt(first,1,0),10,1),
        (receipt(first,1,1),10,2),
        (receipt(first,2,1),10,1),
        (receipt(first,1,1),9.99,1),
        (receipt(first,1,1),11.251,1),
        (receipt(first,1,1),Double.nan,1),
        (receipt(first,1,1),Double.infinity,1),
        (receipt(first,1,1,Double.nan),10,1),
        (receipt(first,1,1,-1),10,1),
        (receipt("invalid",1,1),10,1),
        (receipt("12345678-AAAA-BBBB-CCCC-123456789ABC",1,1),10,1)
    ]
    for (sample,now,scope) in rejected{
        let event=try player.claimLodgingRest(sample,now:now,currentEpoch:scope)
        check(event==nil,"reject malformed or expired lodging receipt")
        check(player.profile==initial,"rejected receipt leaves profile unchanged")
        let bytes=try Data(contentsOf:url)
        check(bytes==originalBytes,"rejected receipt never writes")
    }
    let valid=receipt(first,1,3)
    let firstEvent=try player.claimLodgingRest(valid,now:11.25,currentEpoch:1)
    check(firstEvent == .lodgingRested,"inclusive freshness boundary")
    check(player.profile.activity.wellbeing.hp==65,"rest recovery amount")
    check(player.profile.revision==initial.revision+1,"one durable commit")
    check(player.profile.lodgingRestClaims==[first],"durable identity")
    let committed=player.profile
    let committedBytes=try Data(contentsOf:url)
    for replay in [valid,receipt(second,1,2),receipt(second,1,3),receipt(first,1,4)]{
        let event=try player.claimLodgingRest(replay,now:10,currentEpoch:1)
        check(event==nil && player.profile==committed,"replayed frame or stay is rejected")
    }
    let afterReplay=try Data(contentsOf:url)
    check(afterReplay==committedBytes,"replay writes nothing")
    player.invalidateScene(epoch:1)
    let retired=try player.claimLodgingRest(receipt(second,1,10),now:10,currentEpoch:1)
    check(retired==nil && player.profile==committed,"retired scope rejected")
    let next=try player.claimLodgingRest(receipt(second,2,1),now:10,currentEpoch:2)
    check(next == .lodgingRested,"new scope can restart presentation frame")
    check(player.profile.activity.wellbeing.hp==90,"second distinct stay")
    let reopen=try V15PlayRuntime(catalog:catalog,store:.init(url:url))
    check(reopen.profile==player.profile,"rest survives reopening")
    let duplicate=try reopen.claimLodgingRest(receipt(second,3,1),now:10,currentEpoch:3)
    check(duplicate==nil && reopen.profile==player.profile,"durable replay rejection after reopen")
    let beforeFailure=reopen.profile
    let saved=try Data(contentsOf:url)
    try FileManager.default.removeItem(at:directory)
    try Data([1]).write(to:directory)
    do{
        _=try reopen.claimLodgingRest(receipt(third,3,2),now:10,currentEpoch:3)
        fatalError("failed rest write published")
    }catch{}
    check(reopen.profile==beforeFailure,"failed atomic write preserves published profile")
    try FileManager.default.removeItem(at:directory)
    try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
    try saved.write(to:url)
    let retry=try reopen.claimLodgingRest(receipt(third,3,2),now:10.5,currentEpoch:3)
    check(retry == .lodgingRested,"failed atomic write does not consume receipt")
    check(reopen.profile.activity.wellbeing.hp==100,"HP remains bounded")
    check(reopen.profile.lodgingRestClaims==[first,second,third],"exact committed stay IDs")
    check(reopen.profile.balance==initial.balance && reopen.profile.visits==initial.visits &&
          reopen.profile.tourHistory==initial.tourHistory,"rest cannot mutate exploration or economy")
}
print("V15_CITY_PLAY_LODGING_RECEIPT_FENCE PASS")

do {
    // Exercise the actual runtime/profile commit, not a duplicate HP store.
    let directory=FileManager.default.temporaryDirectory
        .appendingPathComponent("v15-game-status-"+UUID().uuidString,isDirectory:true)
    let url=directory.appendingPathComponent("CityPlay.json")
    defer{try? FileManager.default.removeItem(at:directory)}
    let store=V15PlayStore(url:url)
    var initial=V15PlayProfile(catalog:catalog)
    check(initial.activity.wellbeing.applyStatus(88),"status fixture")
    try store.save(initial,catalog:catalog)
    let player=try V15PlayRuntime(catalog:catalog,store:store)
    var frame:UInt64=0
    func sample(_ contact:V15GameStatusObservation.Contact?,_ time:Double,
                epoch:UInt64=1,mode:String="sedan",indoors:Bool=false)->V13VisitSample{
        frame+=1
        return .init(epoch:epoch,frame:frame,x:10,z:10,speed:0,
            mode:mode,indoors:indoors,gameStatus:contact.map{
                .init(contact:$0,gameSeconds:time)
            })
    }
    func deliver(_ contact:V15GameStatusObservation.Contact?,_ time:Double,
                 epoch:UInt64=1,mode:String="sedan",
                 indoors:Bool=false,paused:Bool=false,blocked:Bool=false)throws->V15PlayEvent?{
        try player.observe(sample(contact,time,epoch:epoch,mode:mode,indoors:indoors),
            paused:paused,blocked:blocked)
    }
    let initialBytes=try Data(contentsOf:url)
    let missing=try deliver(.blocked,0)
    check(missing==nil,"initial blocked sample is not an episode")
    _=try deliver(.clear,0.1)
    let short=try deliver(.blocked,0.4)
    check(short==nil,"clear interval must qualify")
    _=try deliver(.clear,0.5)
    _=try deliver(.clear,1.0)
    let hidden=try deliver(.blocked,1.1,paused:true)
    check(hidden==nil,"paused receipt cannot trigger")
    let resumed=try deliver(.blocked,1.2)
    check(resumed==nil,"resume does not replay blocked event")
    _=try deliver(.clear,1.3)
    _=try deliver(.clear,1.8)
    let unknown=try deliver(nil,1.9)
    check(unknown==nil,"missing world contact disarms")
    let stale=try deliver(.blocked,2.0)
    check(stale==nil,"missing evidence cannot be bridged")
    let before=try Data(contentsOf:url)
    check(before==initialBytes && player.profile==initial,"ineligible receipts write nothing")
    _=try deliver(.clear,2.1)
    _=try deliver(.clear,2.7)
    let firstSample=sample(.blocked,2.8)
    let first=try player.observe(firstSample,paused:false,blocked:false)
    check(first == .gameStatusChanged(5),"one game-only status event")
    check(player.profile.activity.wellbeing.hp==7,"one durable deduction")
    check(player.profile.revision==initial.revision+1,"one profile revision")
    let once=player.profile
    let repeatReceipt=try player.observe(firstSample,paused:false,blocked:false)
    let repeatContact=try deliver(.blocked,2.9)
    check(repeatReceipt==nil && repeatContact==nil && player.profile==once,"no repeated event")
    _=try deliver(.clear,3.0)
    _=try deliver(.clear,3.6)
    let cooldown=try deliver(.blocked,3.7)
    check(cooldown==nil && player.profile==once,"episode spacing")
    _=try deliver(.clear,4.0)
    _=try deliver(.clear,4.6)
    let indoor=try deliver(.blocked,4.9,indoors:true)
    check(indoor==nil && player.profile==once,"no indoor contact event")
    _=try deliver(.clear,5.0)
    _=try deliver(.clear,5.6)
    let passenger=try deliver(.blocked,5.7,mode:"busPassenger")
    check(passenger==nil && player.profile==once,"no passenger event")
    _=try deliver(.clear,6.0)
    _=try deliver(.clear,6.6)
    let gap=try deliver(.blocked,9.0)
    check(gap==nil && player.profile==once,"discontinuous world time")
    _=try deliver(.clear,9.1)
    _=try deliver(.clear,9.7)
    let retired=try deliver(.blocked,9.8,epoch:2)
    check(retired==nil && player.profile==once,"new scene starts disarmed")
    _=try deliver(.clear,10,epoch:2)
    _=try deliver(.clear,10.6,epoch:2)
    let second=try deliver(.blocked,10.7,epoch:2)
    check(second == .gameStatusChanged(5),"new qualified scene")
    check(player.profile.activity.wellbeing.hp==2,"second durable deduction")
    let preFailure=player.profile
    let preFailureBytes=try Data(contentsOf:url)
    _=try deliver(.clear,11.2,epoch:2)
    _=try deliver(.clear,11.8,epoch:2)
    _=try deliver(.clear,12.4,epoch:2)
    try FileManager.default.removeItem(at:directory)
    try Data([1]).write(to:directory)
    do{
        _=try deliver(.blocked,12.8,epoch:2)
        fatalError("failed status write published")
    }catch{}
    check(player.profile==preFailure,"failed write preserves HP and revision")
    try FileManager.default.removeItem(at:directory)
    try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
    try preFailureBytes.write(to:url)
    let retry=try deliver(.blocked,12.9,epoch:2)
    check(retry == .gameStatusChanged(2),"later fresh evidence retries failed transaction")
    check(player.profile.activity.wellbeing.hp==0,"normalized HP reaches zero")
    check(player.snapshot.requiresRestart,"normal activity restart becomes available")
    let exhausted=player.profile
    let more=try deliver(.blocked,13,epoch:2)
    check(more==nil && player.profile==exhausted,"zero HP is stable")
    let reopen=try V15PlayRuntime(catalog:catalog,store:.init(url:url))
    check(reopen.profile==exhausted && reopen.snapshot.requiresRestart,"status survives reopen")
    let proposal=reopen.snapshot.restartProposal!
    let restarted=try reopen.restartActivity(proposal)
    check(restarted == .activityRestarted,"existing explicit restart")
    check(reopen.profile.activity.wellbeing.hp==100,"existing bounded recovery")
    check(reopen.profile.balance==initial.balance &&
        reopen.profile.visits==initial.visits &&
        reopen.profile.lifetimeSpent==initial.lifetimeSpent &&
        reopen.profile.tourHistory==initial.tourHistory,"status preserves unrelated profile")
    let reset=try reopen.observe(sample(.blocked,13.1,epoch:2),paused:false,blocked:false)
    check(reset==nil,"restart cannot replay existing contact")
    let feedback=V15PlayFeedback(event:.gameStatusChanged(5),epoch:2,frame:1,
        revision:1,observedAt:1)
    check(feedback.valid,"committed game status has transient feedback")
    check(feedback.opacity(now:1.25)>0,"status notice displays")
    check(feedback.opacity(now:3)==0,"status notice expires")
    check(!V15PlayFeedback(event:.gameStatusChanged(0),epoch:2,frame:1,
        revision:1,observedAt:1).valid,"invalid status amount excluded")
}
print("V15_CITY_PLAY_QUALIFIED_GAME_STATUS PASS")
