import Foundation

/// A08 proof ingress candidate. The WKWebView adapter must call with the request
/// captured before evaluation. No packet can choose a native sample UUID, frame
/// identity, receipt, time or state transition independently of that request.
@MainActor final class NYCProofIngress {
    typealias S=NYCRuntimeSupervisor
    struct Packet: Decodable {
        let schemaVersion:Int
        let sessionID:UUID
        let generation:UInt64
        let lifecycleEpoch:UInt64
        let requestToken:UInt64
        let viewportRevision:UInt64
        let width:Int
        let height:Int
        let backend:String
        let quality:String
        let submittedFrames:UInt64
        let completedFrames:UInt64
        let completionKind:String
        let visualEvidence:String
        let simulationTick:UInt64
        let rgba:[UInt8]
        let checkpoint:NYCCheckpointV2Store.Snapshot
    }
    enum IngressError:Error {case invalid, stale, storage, concurrent}
    private let authority:NYCSessionAuthority
    private let store:NYCCheckpointV2Store
    private let journal:NYCJournalV2
    private let folder:URL
    private let digest:@Sendable (Data)throws->String
    private let time:@MainActor ()->(mono:UInt64,active:UInt64)
    private var busy=false
    private var lastFrames:[UInt64:UInt64]=[:]
    init(authority:NYCSessionAuthority,store:NYCCheckpointV2Store,journal:NYCJournalV2,
         folder:URL,digest:@escaping @Sendable(Data)throws->String,time:@escaping @MainActor ()->(UInt64,UInt64)){
        self.authority=authority;self.store=store;self.journal=journal;self.folder=folder;self.digest=digest;self.time=time
    }
    func receive(_ bytes:Data,request:NYCSessionAuthority.Request) async throws {
        guard !busy else{throw IngressError.concurrent}
        busy=true;defer{busy=false}
        guard bytes.count<=131072,let p=try? JSONDecoder().decode(Packet.self,from:bytes),
              p.schemaVersion==2,p.sessionID==request.scope.sessionID,
              p.generation==request.scope.generation,p.lifecycleEpoch==request.scope.epoch,p.requestToken==request.token,
              p.width>64,p.height>64,p.width<=16384,p.height<=16384,
              p.completedFrames>0,p.completedFrames<=p.submittedFrames,p.simulationTick>0,
              p.completedFrames>(lastFrames[p.generation] ?? 0),
              p.completionKind=="gpu-completed",p.visualEvidence=="verified",p.quality=="original",
              let backend=S.Backend(rawValue:p.backend),p.rgba.count==64,
              p.checkpoint.valid,p.checkpoint.sessionID==p.sessionID,
              p.checkpoint.capturedFrameID==p.completedFrames,p.checkpoint.snapshotTick==p.simulationTick else{throw IngressError.invalid}
        let pixels=Data(p.rgba)
        var levels:[Double]=[]
        for i in stride(from:0,to:64,by:4) {
            let red=54*Int(p.rgba[i]);let green=183*Int(p.rgba[i+1]);let blue=19*Int(p.rgba[i+2])
            levels.append(Double(red+green+blue)/256.0)
        }
        guard let lo=levels.min(),let hi=levels.max(),hi-lo>=3,hi>=4 else{throw IngressError.invalid}
        let sample=UUID()
        let f=S.Frame(viewportRevision:p.viewportRevision,width:p.width,height:p.height,backend:backend,
                      quality:.original,submitted:p.submittedFrames,completed:p.completedFrames,
                      completion:.gpuCompleted,visual:.verified,sampleID:sample.uuidString)
        guard authority.accepts(request,frame:f),[.warming,.proving,.running,.resuming].contains(authority.state) else{throw IngressError.stale}
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let url=folder.appendingPathComponent(sample.uuidString+".rgba")
        try pixels.write(to:url,options:.atomic)
        let hash=try digest(pixels)
        guard try digest(Data(contentsOf:url))==hash else{throw IngressError.storage}
        // A single writer. A08 activation must await pending persistence before
        // handing off the host; a stale asynchronous receipt never unlocks it.
        let record=try await store.save(p.checkpoint)
        guard authority.accepts(request,frame:f) else {
            try? FileManager.default.removeItem(at:url)
            throw IngressError.stale
        }
        let t=time()
        var e=NYCJournalV2.Evidence()
        e.viewportRevision=p.viewportRevision;e.width=p.width;e.height=p.height;e.submittedFrames=p.submittedFrames
        e.completedFrames=p.completedFrames;e.simulationTick=p.simulationTick;e.visualSampleID=sample
        e.artifactSHA256=hash;e.completionKind="gpu-completed";e.visualEvidence="verified";e.requestToken=request.token
        let state=authority.state
        guard journal.append(scope:request.scope,mono:t.mono,active:t.active,state:state,code:.visual,severity:.info,backend:backend,quality:.original,evidence:e) else{throw IngressError.storage}
        e.checkpointSequence=record.nativeSequence
        guard journal.append(scope:request.scope,mono:t.mono,active:t.active,state:state,code:.checkpoint,severity:.info,backend:backend,quality:.original,evidence:e) else{throw IngressError.storage}
        if state == .proving || state == .running {
            guard journal.append(scope:request.scope,mono:t.mono,active:t.active,state:state,code:.heartbeat,severity:.info,backend:backend,quality:.original,evidence:e) else{throw IngressError.storage}
        }
        guard !journal.storageError else{throw IngressError.storage}
        try NYCDiagnosticRetention.prunePixels(folder:folder,keeping:journal.referencedPixelIDs())
        lastFrames[p.generation]=p.completedFrames
        authority.acceptFrame(request:request,frame:f,receipt:.init(request:request,record:record))
    }
}
