import Foundation

// Test digest uses actual system SHA-256 on Linux. Production iOS initializer
// uses CryptoKit; no external process or network is used in the app.
let sha: @Sendable (Data) throws -> String = { d in
    let p=Process();p.executableURL=URL(fileURLWithPath:"/usr/bin/sha256sum")
    let i=Pipe(),o=Pipe();p.standardInput=i;p.standardOutput=o
    try p.run();i.fileHandleForWriting.write(d);try i.fileHandleForWriting.close()
    let out=o.fileHandleForReading.readDataToEndOfFile();p.waitUntilExit()
    precondition(p.terminationStatus==0)
    return String(decoding:out,as:UTF8.self).split(separator:" ").first.map(String.init)!
}
func check(_ ok:Bool,_ label:String){precondition(ok,label);print("PASS",label)}
@main struct Harness {
 static func main() async throws {
    typealias S=NYCCheckpointV2Store
    let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer{try? FileManager.default.removeItem(at:folder)}
    let world=S.World(worldSchema:"nyc-v1",worldAssetHash:String(repeating:"a",count:64),engineVersion:"r187")
    let id=UUID(),entity=NYCPlayerCheckpoint.Entity(x:1,y:2,z:3,heading:4)
    let entities=Dictionary(uniqueKeysWithValues:["car","person","cyclist","helicopter"].map{($0,entity)})
    func snapshot(_ tick:UInt64,_ time:Double,_ es:[String:NYCPlayerCheckpoint.Entity]?=nil)->S.Snapshot{
      .init(sessionID:id,snapshotTick:tick,capturedFrameID:tick,wallTime:time,activeMode:"car",
       entities:es ?? entities,cameraPreset:"chase",timeOfDay:"midnight",simulationSeed:42,simulationClock:12.5)
    }
    let s=S(folder:folder,world:world,digest:sha)
    let v1=NYCPlayerCheckpoint(version:1,savedAt:100,activeMode:"person",entities:entities)
    let migrated=try await s.migrateV1(native:JSONEncoder().encode(v1),legacy:nil,sessionID:id)
    check(migrated?.nativeSequence==1 && migrated?.migrationSource=="native-v1" && migrated?.snapshot.capturedFrameID==0,"CP01 validated v1 migration")
    let a=try await s.save(snapshot(7,90))
    check(a.nativeSequence==2 && a.snapshot.cameraPreset=="chase" && a.snapshot.timeOfDay=="midnight" && a.snapshot.simulationSeed==42 && a.snapshot.simulationClock==12.5,"CP01 v2 field roundtrip")
    let b=try await s.save(snapshot(8,20))
    check(b.nativeSequence==3 && b.snapshot.wallTime==20,"CP02 backward wall clock accepted using native sequence")
    let restart=S(folder:folder,world:world,digest:sha)
    check(await restart.load()?.nativeSequence==3,"CP02 restart sequence ordering")
    try Data("truncated".utf8).write(to:folder.appendingPathComponent("A.json"))
    check(await restart.load()?.nativeSequence==2,"CP03 corrupt newest falls back")
    let c=try await restart.save(snapshot(9,10))
    check(c.nativeSequence==4,"CP04 durable watermark prevents sequence reuse")
    check(FileManager.default.fileExists(atPath:folder.appendingPathComponent("quarantine-A.json").path),"CP03 original corrupt bytes quarantined")
    let future=folder.appendingPathComponent("B.json")
    try Data("{\"schemaVersion\":999}".utf8).write(to:future)
    do{_=try await restart.save(snapshot(10,9));fatalError("future slot overwrite")}catch{}
    check(await restart.load()?.nativeSequence==4,"CP03 future protected, last good retained")
    let other=S(folder:folder,world:.init(worldSchema:"nyc-v1",worldAssetHash:String(repeating:"b",count:64),engineVersion:"r187"),digest:sha)
    check(await other.load()==nil,"CP05 wrong world hash rejected")
    var invalid=entities;invalid["car"] = .init(x:1e9,y:0,z:0,heading:0)
    do{_=try await restart.save(snapshot(11,8,invalid));fatalError("accepted coordinate")}catch{}
    invalid["car"] = .init(x:.infinity,y:0,z:0,heading:0)
    do{_=try await restart.save(snapshot(11,8,invalid));fatalError("accepted nonfinite")}catch{}
    check(await restart.load()?.nativeSequence==4,"CP05 invalid coordinates preserve last good")
    let oversize=Data(repeating:0,count:70_000);try oversize.write(to:future)
    check(await restart.load()?.nativeSequence==4,"CP03 oversized slot rejected")
    try Data("broken".utf8).write(to:folder.appendingPathComponent("sequence.json"))
    do{_=try await restart.save(snapshot(12,7));fatalError("corrupt counter")}catch{}
    check(await restart.load()?.nativeSequence==4,"CP04 invalid watermark refuses write")
    try FileManager.default.removeItem(at:folder.appendingPathComponent("sequence.json"))
    do{_=try await restart.save(snapshot(13,6));fatalError("missing counter")}catch{}
    check(await restart.load()?.nativeSequence==4,"CP04 missing watermark refuses reuse despite surviving valid record")
    check(try sha(Data("abc".utf8))=="ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad","SHA256 known vector")
 }
}
