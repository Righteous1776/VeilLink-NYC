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
expect(.invalidCatalog) { _ = try V15PlayCatalog(landmarks: [landmarks[0], landmarks[0]]) }
expect(.invalidCatalog) {
    _ = try V15PlayCatalog(landmarks: [.init(id:"bad",x:.infinity,z:0)])
}
let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
defer { try? FileManager.default.removeItem(at: root) }
let url = root.appendingPathComponent("play.json")
let runtime = try V15PlayRuntime(catalog: catalog, store: .init(url: url))
let single = catalog.tours.first { $0.landmarks.count == 1 }!
let multi = catalog.tours.first { $0.landmarks.count == 3 }!
check(runtime.profile.balance == 0, "fresh credits")
check(runtime.profile.valid, "fresh profile")
_ = try runtime.beginTour(single.id)
check(runtime.snapshot.nextLandmark == single.landmarks[0], "active target")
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
expect(.unavailable) { _ = try runtime.beginTour(single.id) }
_ = try runtime.beginTour(multi.id)
let a = try runtime.observe(sample(8,point:multi.landmarks[0]),paused:false,blocked:false)
check(a == .stopReached(1), "multistop stage one")
let wrong = try runtime.observe(sample(9,point:multi.landmarks[2]),paused:false,blocked:false)
check(wrong == nil, "no skip")
let b = try runtime.observe(sample(10,point:multi.landmarks[1]),paused:false,blocked:false)
check(b == .stopReached(2), "multistop stage two")
let restored = try V15PlayRuntime(catalog: catalog, store: .init(url:url))
check(restored.profile == runtime.profile, "resume ordered progress")
check(restored.snapshot.nextLandmark == multi.landmarks[2], "resume target")
restored.invalidateScene(epoch:1)
let old = try restored.observe(sample(11,point:multi.landmarks[2]),paused:false,blocked:false)
check(old == nil, "retired epoch")
let c = try restored.observe(sample(1,point:multi.landmarks[2],epoch:2),paused:false,blocked:false)
check(c == .tourCompleted(80), "new qualified epoch")
check(restored.profile.balance == 100, "tour credits")
check(restored.profile.visits == 4, "site count")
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
