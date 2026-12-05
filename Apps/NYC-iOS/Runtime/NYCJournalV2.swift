import Foundation

/// App-sandbox typed diagnostic ring. No raw JS detail, coordinates or secrets.
/// Candidate independent of legacy NYCBlackBox; activation is A08 only.
@MainActor final class NYCJournalV2 {
    enum Code:String,Codable {
        case launch, transition, frame, visual, checkpoint, heartbeat, fault, recovery, cleanup, pressure, storageError, stage, diagnostic
    }
    enum Severity:String,Codable {case info, warning, critical}
    enum Fault:String,Codable {
        case jsUnresponsive, gpuLost, frameStall, maintenanceDeadline, checkpointInvalid, resourcePressure, unknown
    }
    struct Evidence:Codable {
        var viewportRevision:UInt64?=nil
        var width:Int?=nil
        var height:Int?=nil
        var submittedFrames:UInt64?=nil
        var completedFrames:UInt64?=nil
        var simulationTick:UInt64?=nil
        var checkpointSequence:UInt64?=nil
        var visualSampleID:UUID?=nil
        var artifactSHA256:String?=nil
        var completionKind:String?=nil
        var visualEvidence:String?=nil
        var requestToken:UInt64?=nil
        var knownResourceBytes:UInt64?=nil
        var appResidentBytes:UInt64?=nil
        var gpuProcessBytes:UInt64?=nil
        var targetFPS:Int?=nil
        var measuredFPS:Double?=nil
        var thermalState:Int?=nil
        var lowPowerMode:Bool?=nil
        var liveResources:UInt64?=nil
        var unknownResources:UInt64?=nil
        var disposedResources:UInt64?=nil
        var failureStage:String?=nil
        var failureReason:String?=nil
        var diagnosticEvent:String?=nil
        var renderObject:String?=nil
        var contextLost:Bool?=nil
        var glError:UInt64?=nil
        var elapsedMs:UInt64?=nil
        var completedUnits:UInt64?=nil
        var geometryCount:UInt64?=nil
        var geometryObjects:UInt64?=nil
        var geometryBuffers:UInt64?=nil
        var geometrySourceBytes:UInt64?=nil
        var geometryAttributeBytes:UInt64?=nil
        var instances:UInt64?=nil
        var unknownAttributes:UInt64?=nil
        var shadowEstimateBytes:UInt64?=nil
        var shadowMSAAEstimateBytes:UInt64?=nil
        var mrtEstimateBytes:UInt64?=nil
        var mrtMSAAEstimateBytes:UInt64?=nil
        var unknownAttachments:UInt64?=nil
        var rendererGeometries:UInt64?=nil
        var rendererTextures:UInt64?=nil
        var renderedFrames:UInt64?=nil
        var interactiveCompleted:UInt64?=nil
        var frameElapsedMs:UInt64?=nil
        var maxFrameElapsedMs:UInt64?=nil
        var phaseDurationMs:UInt64?=nil
        var frameP95Ms:UInt64?=nil
        var simulationDroppedMs:UInt64?=nil
        var shaderStage:String?=nil
        var shaderSourceLength:UInt64?=nil
        var shaderProgramCount:UInt64?=nil
        var renderMaterial:String?=nil
        var renderPhase:String?=nil
        var valid:Bool {
            (artifactSHA256.map{$0.count==64 && $0.allSatisfy{"0123456789abcdef".contains($0)}} ?? true) &&
            (completionKind.map{["gpu-completed","submitted-only"].contains($0)} ?? true) &&
            (visualEvidence.map{["verified","unverified","suspect","failed"].contains($0)} ?? true) &&
            (width.map{$0>0 && $0<=16384} ?? true) &&
            (height.map{$0>0 && $0<=16384} ?? true) &&
            (measuredFPS.map{$0.isFinite && $0>=0 && $0<=10000} ?? true) &&
            (targetFPS.map{$0>=0 && $0<=240} ?? true) &&
            (thermalState.map{(0...3).contains($0)} ?? true) &&
            (failureStage.map{!$0.isEmpty && $0.utf8.count<=96 && $0.utf8.allSatisfy{(48...57).contains($0)||(65...90).contains($0)||(97...122).contains($0)||$0==45||$0==95}} ?? true) &&
            (failureReason.map{$0.utf8.count<=512} ?? true) &&
            (diagnosticEvent.map{$0.utf8.count<=96} ?? true) &&
            (renderObject.map{$0.utf8.count<=160} ?? true) &&
            (renderMaterial.map{$0.utf8.count<=160} ?? true) &&
            (shaderStage.map{$0.utf8.count<=32} ?? true) &&
            (renderPhase.map{$0.utf8.count<=96} ?? true) &&
            gpuProcessBytes==nil // unavailable to this adapter
        }
    }
    struct Row:Codable {
        let schema:Int
        let sessionID:UUID
        let generation:UInt64
        let lifecycleEpoch:UInt64
        let seq:UInt64
        let monotonicElapsedMs:UInt64
        let activeElapsedMs:UInt64
        let state:String
        let source:String
        let code:Code
        let severity:Severity
        let backend:String?
        let quality:String?
        let faultID:UUID?
        let cause:Fault?
        let evidence:Evidence
    }
    struct Header:Codable {
        let schema:Int
        let sessionID:UUID
        let droppedNormal:UInt64
        let droppedCritical:UInt64
        let rejected:UInt64
        let storageError:Bool
        let scope:String
    }
    private let folder:URL
    let sessionID:UUID
    private let normalLimit:Int
    private let criticalLimit:Int
    private var normal:[Row]=[]
    private var critical:[Row]=[]
    private var sequence:UInt64=0
    private var lastTime:UInt64=0
    private var lastActive:UInt64=0
    private(set) var droppedNormal:UInt64=0
    private(set) var droppedCritical:UInt64=0
    private(set) var rejected:UInt64=0
    private(set) var storageError=false
    private var firstFault:Row?
    private let encoder=JSONEncoder()
    private var pendingWrites=0
    private var flushScheduled=false
    private(set) var successfulWrites=0
    init(folder:URL,sessionID:UUID=UUID(),normalLimit:Int=1024,criticalLimit:Int=128){
        self.folder=folder;self.sessionID=sessionID
        self.normalLimit=max(1,min(normalLimit,1024));self.criticalLimit=max(1,min(criticalLimit,128))
        encoder.outputFormatting=[.sortedKeys]
    }
    private var journalURL:URL {folder.appendingPathComponent("v7-"+sessionID.uuidString+".jsonl")}
    @discardableResult func append(scope:NYCRuntimeSupervisor.Scope,mono:UInt64,active:UInt64,
        state:NYCRuntimeSupervisor.State,code:Code,severity:Severity,
        backend:NYCRuntimeSupervisor.Backend?=nil,quality:NYCRuntimeSupervisor.Quality?=nil,
        faultID:UUID?=nil,cause:Fault?=nil,evidence:Evidence=Evidence())->Bool {
        guard scope.sessionID==sessionID, mono>=lastTime,active>=lastActive,active<=mono,
              evidence.valid,sequence<UInt64.max,
              code != .fault || (faultID != nil && cause != nil) else {rejected+=1;return false}
        sequence+=1;lastTime=mono;lastActive=active
        // Critical fault/cleanup/storage rows cannot be downgraded by caller.
        let priority:Severity = [.fault,.cleanup,.storageError].contains(code) ? .critical : severity
        let r=Row(schema:2,sessionID:sessionID,generation:scope.generation,lifecycleEpoch:scope.epoch,
          seq:sequence,monotonicElapsedMs:mono,activeElapsedMs:active,state:state.rawValue,source:"native",
          code:code,severity:priority,backend:backend?.rawValue,quality:quality?.rawValue,
          faultID:faultID,cause:cause,evidence:evidence)
        if code == .fault && firstFault==nil{firstFault=r}
        if priority == .critical {
            critical.append(r)
            if critical.count>criticalLimit{critical.removeFirst();droppedCritical+=1}
        }else{
            normal.append(r)
            if normal.count>normalLimit{normal.removeFirst();droppedNormal+=1}
        }
        pendingWrites+=1
        // Only ordinary observations can be batched. Frame proof, transition,
        // checkpoint and all critical rows remain immediately durable.
        let batchable=(code == .diagnostic || code == .stage || code == .pressure) && priority == .info
        if !batchable || pendingWrites>=8{flushPending()}
        else if !flushScheduled{
            flushScheduled=true
            Task{ @MainActor [weak self] in
                try? await Task.sleep(nanoseconds:250_000_000)
                guard let self=self else{return}
                self.flushScheduled=false
                self.flushPending()
            }
        }
        return true
    }
    @discardableResult func flushPending()->Bool{
        guard pendingWrites>0 else{return !storageError}
        do{
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            try exportData().write(to:journalURL,options:.atomic)
            pendingWrites=0;successfulWrites+=1
            return !storageError
        }catch{storageError=true;return false}
    }
    func referencedPixelIDs()->Set<UUID> {
        Set((normal+critical+(firstFault.map{[$0]} ?? [])).compactMap{$0.evidence.visualSampleID})
    }
    func exportData()throws->Data {
        let header=Header(schema:2,sessionID:sessionID,droppedNormal:droppedNormal,droppedCritical:droppedCritical,
                          rejected:rejected,storageError:storageError,scope:"app-sandbox; no system GPU crash logs")
        var rows=normal+critical
        if let root=firstFault,!rows.contains(where:{$0.seq==root.seq}){rows.append(root)}
        rows.sort{$0.seq<$1.seq}
        var result=try encoder.encode(header);result.append(10)
        for row in rows{result.append(try encoder.encode(row));result.append(10)}
        // Fixed typed schema + row-count limits; hard byte budget as backup.
        guard result.count<=2*1024*1024 else{throw CocoaError(.fileWriteOutOfSpace)}
        return result
    }
}
