import Foundation

typealias S=NYCRuntimeSupervisor
typealias Store=NYCCheckpointV2Store
let sha: @Sendable (Data)throws->String = { data in
    let p=Process();p.executableURL=URL(fileURLWithPath:"/usr/bin/sha256sum")
    let i=Pipe(),o=Pipe();p.standardInput=i;p.standardOutput=o
    try p.run();i.fileHandleForWriting.write(data);try i.fileHandleForWriting.close()
    let output=o.fileHandleForReading.readDataToEndOfFile();p.waitUntilExit()
    guard p.terminationStatus==0,let hash=String(decoding:output,as:UTF8.self).split(separator:" ").first else {throw CocoaError(.fileReadUnknown)}
    return String(hash)
}
@MainActor final class Host:NYCSessionHost {
    var enabled=false
    func setInput(_ enabled:Bool){self.enabled=enabled}
    func releaseInputs(){}
    func stopGPU(){}
    func detach(){}
}
func check(_ value:Bool,_ label:String){precondition(value,label);print("PASS",label)}
@main struct Harness {
    @MainActor static func main() async throws {
        let root=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        let world=Store.World(worldSchema:"fixture-world",worldAssetHash:String(repeating:"a",count:64),engineVersion:"r187")
        let host=Host()
        var t:Double=0
        let a=NYCSessionAuthority(world:world,now:{t},factory:{_,_ in host})
        a.launch()
        let s=a.scope, id=a.hostID!
        a.preflightSucceeded(hostID:id,scope:s,backend:.webgl2)
        a.resourcesReady(hostID:id,scope:s)
        a.viewportChanged(hostID:id,scope:s,revision:1,width:844,height:390)
        let journal=NYCJournalV2(folder:root,sessionID:s.sessionID)
        let store=Store(folder:root.appendingPathComponent("private-checkpoints"),world:world,digest:sha)
        let ingress=NYCProofIngress(authority:a,store:store,journal:journal,folder:root.appendingPathComponent("pixels"),digest:sha,time:{
            (UInt64(t*1000),UInt64(t*1000))
        })
        let entity=NYCPlayerCheckpoint.Entity(x:1,y:2,z:3,heading:4)
        let entities=Dictionary(uniqueKeysWithValues:["person","car","cyclist","helicopter"].map{($0,entity)})
        func packet(_ r:NYCSessionAuthority.Request,_ frame:UInt64,black:Bool=false,wrongToken:Bool=false,wrongTick:Bool=false)throws->Data{
            let snap=Store.Snapshot(sessionID:s.sessionID,snapshotTick:frame*2,capturedFrameID:frame,wallTime:100,
                activeMode:"car",entities:entities,cameraPreset:"chase",timeOfDay:"midnight",simulationSeed:42,simulationClock:1)
            let pixels=black ? [UInt8](repeating:0,count:64) : Array(repeating:[UInt8(10),30,50,255,100,120,150,255],count:8).flatMap{$0}
            return try JSONSerialization.data(withJSONObject:[
                "schemaVersion":2,"sessionID":s.sessionID.uuidString,"generation":s.generation,"lifecycleEpoch":s.epoch,
                "requestToken":r.token+(wrongToken ? 1:0),"viewportRevision":1,"width":844,"height":390,
                "backend":"webgl2","quality":"original","submittedFrames":frame,"completedFrames":frame,"completionKind":"gpu-completed",
                "visualEvidence":"verified","simulationTick":frame*2+(wrongTick ? 1:0),"rgba":pixels,
                "checkpoint":try JSONSerialization.jsonObject(with:JSONEncoder().encode(snap))])
        }
        let r=a.issueProbe()!
        for bad in [try packet(r,1,black:true),try packet(r,1,wrongToken:true),try packet(r,1,wrongTick:true)]{
            do{try await ingress.receive(bad,request:r);fatalError("invalid proof accepted")}catch{}
        }
        check(await store.load()==nil && a.state == .warming && !host.enabled,"INT fixture invalid pixel/token/tick has no save or input effect")
        try await ingress.receive(packet(r,1),request:r)
        let firstSaved=await store.load()
        check(a.state == .proving && !host.enabled && firstSaved?.nativeSequence==1,"INT first frame persists but stays proving")
        for frame in 2...4 {
            t=Double(frame-1)*4
            let probe=a.issueProbe()!
            try await ingress.receive(packet(probe,UInt64(frame)),request:probe)
            if frame<4{check(!host.enabled,"INT proof remains locked before duration")}
        }
        check(a.state == .running && host.enabled,"INT correlated proof unlocks once")
        check((await store.load())?.nativeSequence==4,"INT actual durable sequence four")
        let reopened=Store(folder:root.appendingPathComponent("private-checkpoints"),world:world,digest:sha)
        check((await reopened.load())?.snapshot.capturedFrameID==4,"INT actual reopen restores frame-bound checkpoint")
        do{try await ingress.receive(packet(r,99),request:r);fatalError("stale replay accepted")}catch{}
        check((await reopened.load())?.nativeSequence==4,"INT stale packet cannot write")
        let log=root.appendingPathComponent("v7-"+s.sessionID.uuidString+".jsonl")
        let data=try Data(contentsOf:log)
        let export=try journal.exportData()
        check(data==export,"INT actual journal/export equality")
        check(!String(decoding:data,as:UTF8.self).contains("\"entities\""),"INT journal excludes checkpoint coordinates")
        let manifest:[String:Any]=["session":s.sessionID.uuidString,"generation":s.generation,"epoch":s.epoch,"viewport":1,
                                  "width":844,"height":390,"backend":"webgl2","journal":log.path,"pixels":root.appendingPathComponent("pixels").path,
                                  "evidenceClass":"synthetic-fixture-with-real-native-io","release_ready":false]
        try JSONSerialization.data(withJSONObject:manifest,options:[.prettyPrinted,.sortedKeys]).write(to:root.appendingPathComponent("fixture.json"))
    }
}
