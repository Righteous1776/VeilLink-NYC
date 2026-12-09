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
check(catalog.items.count == 10, "complete local catalog")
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
expect(.insufficientCredits) { _ = try runtime.purchase("postcard-skyline") }
expect(.unavailable) { _ = try runtime.equip("theme-ocean") }
expect(.unavailable) { _ = try runtime.startPattern("pattern-03") }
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
_ = try runtime.purchase("postcard-skyline")
check(runtime.profile.balance == 0, "redeemed")
check(runtime.profile.lifetimeSpent == 20, "ledger spent")
expect(.alreadyOwned) { _ = try runtime.purchase("postcard-skyline") }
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
check(restored.profile.balance == 80, "tour credits")
check(restored.profile.visits == 4, "site count")
_ = try restored.purchase("theme-ocean")
_ = try restored.equip("theme-ocean")
check(restored.profile.equippedTheme == "theme-ocean", "theme equipped")
_ = try restored.equip("theme-ocean")
check(restored.profile.equippedTheme == nil, "theme toggled")
expect(.unavailable) { _ = try restored.purchase("badge-puzzle") }
_ = try restored.startPattern("pattern-01")
expect(.unavailable) { _ = try restored.answerPattern(.circle) }
_ = try restored.beginPatternAnswer()
let level = V15PatternLevel.levels[0]
let wrongSymbol = level.palette.first { $0 != level.pattern[0] }!
let incorrect = try restored.answerPattern(wrongSymbol)
check(incorrect == .puzzleIncorrect, "wrong answer")
check(restored.profile.puzzle?.mistakes == 1, "mistake count")
_ = try restored.reviewPattern()
check(restored.profile.puzzle?.phase == .preview, "review")
_ = try restored.beginPatternAnswer()
for symbol in level.pattern {
    _ = try restored.answerPattern(symbol)
}
check(restored.profile.puzzle?.phase == .complete, "pattern completed")
check(restored.profile.balance == 55, "one puzzle reward")
check(restored.profile.patterns.first?.bestMistakes == 1, "record")
expect(.unavailable) { _ = try restored.answerPattern(.circle) }
let afterPuzzle = try V15PlayRuntime(catalog:catalog,store:.init(url:url))
check(afterPuzzle.profile == restored.profile, "completion persists")
_ = try afterPuzzle.closePattern()
_ = try afterPuzzle.startPattern("pattern-01")
_ = try afterPuzzle.beginPatternAnswer()
for symbol in level.pattern { _ = try afterPuzzle.answerPattern(symbol) }
check(afterPuzzle.profile.balance == 55, "replay no reward")
check(afterPuzzle.profile.patterns.first?.bestMistakes == 0, "best score")
check(afterPuzzle.profile.patterns.first?.completions == 2, "replay count")
_ = try afterPuzzle.closePattern()
_ = try afterPuzzle.startPattern("pattern-02")
_ = try afterPuzzle.beginPatternAnswer()
for symbol in V15PatternLevel.levels[1].pattern { _ = try afterPuzzle.answerPattern(symbol) }
check(afterPuzzle.profile.balance == 75, "second level reward")
_ = try afterPuzzle.closePattern()
_ = try afterPuzzle.purchase("badge-puzzle")
_ = try afterPuzzle.equip("badge-puzzle")
check(afterPuzzle.profile.balance == 15, "badge cost")
check(afterPuzzle.profile.equippedBadge == "badge-puzzle", "badge equipped")
check(afterPuzzle.profile.valid, "accounting invariant")
for level in V15PatternLevel.levels {
    check(level.pattern.count == level.length, "pattern length")
    check(level.pattern.allSatisfy { level.palette.contains($0) }, "palette")
    check(zip(level.pattern,level.pattern.dropFirst()).allSatisfy { $0.0 != $0.1 }, "no adjacent repeat")
    var puzzle = V15PatternSession(levelID:level.id)
    check(puzzle.valid, "valid initial state")
    check(puzzle.start(), "begin answering")
    for (index,symbol) in level.pattern.enumerated() {
        let result = puzzle.answer(symbol)
        check(result == (index == level.length-1 ? .finished : .correct), "pattern step")
        check(puzzle.valid, "valid intermediate state")
    }
    check(puzzle.progress == 1, "full progress")
}
let saved = try Data(contentsOf:url)
var corrupt = afterPuzzle.profile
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
expect(.protectedSave) { try damaged.save(afterPuzzle.profile,catalog:catalog) }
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
