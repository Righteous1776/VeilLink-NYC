#if (DEBUG || NYC_V7_PREVIEW) && canImport(WebKit) && canImport(UIKit)
import SwiftUI
import UIKit
import WebKit
import CryptoKit
import Darwin

/// Explicit DEBUG-only entry; the legacy screen and its writer are never
/// instantiated for this run. Store is isolated from real player saves.
@MainActor final class NYCV7DebugController: NSObject, ObservableObject, WKNavigationDelegate, WKScriptMessageHandler, WKScriptMessageHandlerWithReply {
    typealias S=NYCRuntimeSupervisor
    @Published private(set) var state:S.State = .cold
    @Published private(set) var detail="V7 · original WebGL2"
    @Published private(set) var inputEnabled=false
    @Published private(set) var saving=false
    private weak var container:UIView?
    private weak var current:NYCWebSessionHost?
    private var authority:NYCSessionAuthority?
    private var ingress:NYCProofIngress?
    private var store:NYCCheckpointV2Store?
    private var journal:NYCJournalV2?
    private var city:URL?
    private var clock=NYCActiveClock()
    private let started=ProcessInfo.processInfo.systemUptime
    private var bootAt:TimeInterval=0
    private var lastProof:TimeInterval=0
    private var nextProbe:TimeInterval=0
    private var activeProbe:NYCSessionAuthority.Request?
    private var probeAt:TimeInterval=0
    private var checkingViewport=false
    private var adapterReady=false
    private var viewportStarted:TimeInterval=0
    private var maintenance=NYCMaintenanceBudget()
    private var maintenanceBase:UInt64?
    private var maintenanceReading=false
    private var timerStarted=false
    private var active=true
    private var evidenceRoot:URL?
    private var firstError:String?
    private var firstCause:NYCJournalV2.Fault?
    private var startupDiagnosticCount=0
    private var censusDiagnosticCount=0
    private var lastRuntimeDiagnosticAt:TimeInterval = -100
    private var firstGPUCompleted=false
    private var lastStage="cold"
    private var resourceReading=false
    private var nextResourceSample:TimeInterval=0
    private let sha256Digest:@Sendable(Data)throws->String = { SHA256.hash(data:$0).map{String(format:"%02x",$0)}.joined() }

    private func time()->(UInt64,UInt64){
        let now=ProcessInfo.processInfo.systemUptime
        _=clock.update(now:now,active:active)
        return (UInt64(max(0,now-started)*1000),UInt64(max(0,clock.elapsed)*1000))
    }
    private func record(_ code:NYCJournalV2.Code,severity:NYCJournalV2.Severity = .info,cause:NYCJournalV2.Fault?=nil){
        guard let a=authority,let j=journal else{return}
        let t=time()
        var e=NYCJournalV2.Evidence()
        if code == .fault{e.failureStage=lastStage;e.failureReason=firstError}
        _=j.append(scope:a.scope,mono:t.0,active:t.1,state:a.state,code:code,severity:severity,
          backend:.webgl2,quality:.original,faultID:code == .fault ? UUID():nil,cause:cause,evidence:e)
    }
    func attach(_ view:UIView){
        guard container==nil else{return}
        container=view
        do {
            guard let url=Bundle.main.url(forResource:"index",withExtension:"html",subdirectory:"City"),
                  NYCEnvironmentPack.available else{throw CocoaError(.fileReadNoSuchFile)}
            let raw=try Data(contentsOf:url)
            let manifest=try JSONSerialization.jsonObject(with:Data(contentsOf:url.deletingLastPathComponent().appendingPathComponent("manifest.json"))) as? [String:Any]
            let digest=try sha256Digest(raw)
            guard manifest?["cityBundleSHA256"] as? String==digest else{throw CocoaError(.fileReadCorruptFile)}
            city=url
            let world=NYCCheckpointV2Store.World(worldSchema:"nyc-v7-debug",worldAssetHash:digest,engineVersion:"r187")
            let root=try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true).appendingPathComponent("NYCV7Debug")
            let store=NYCCheckpointV2Store(folder:root.appendingPathComponent("checkpoints-"+digest),world:world)
            self.store=store
            active=UIApplication.shared.applicationState == .active
            _=time()
            let a=NYCSessionAuthority(world:world,now:{[weak self] in
                guard let self=self else{return 0};_=self.time();return self.clock.elapsed
            },factory:{[weak self] scope,_ in
                guard let self=self else{throw CocoaError(.fileReadUnknown)}
                return try self.newHost(scope)
            },notify:{[weak self] command in self?.observe(command)})
            authority=a
            let evidence=root.appendingPathComponent(a.scope.sessionID.uuidString)
            evidenceRoot=evidence
            try NYCDiagnosticRetention.pruneSessions(root:root,preserving:a.scope.sessionID)
            let j=NYCJournalV2(folder:evidence,sessionID:a.scope.sessionID)
            journal=j
            ingress=NYCProofIngress(authority:a,store:store,journal:j,folder:evidence.appendingPathComponent("pixels"),digest:sha256Digest,time:{[weak self] in self?.time() ?? (0,0)})
            record(.launch)
            if active{a.launch()};refresh()
            if !timerStarted {timerStarted=true;scheduleTick()}
        }catch{state = .failed;detail="Offline preflight failed: "+error.localizedDescription}
    }
    private func refresh(){
        if let a=authority{state=a.state;inputEnabled=a.acceptsInput}
    }
    private func observe(_ command:S.Command){
        refresh()
        switch command.effect {
        case .recordFault(let reason):
            if firstError==nil{firstError=bounded(reason,bytes:480)}
            record(.fault,severity:.critical,cause:firstCause ?? .unknown)
        case .suspend:
            record(.transition)
        case .preflight:
            record(.transition)
        case .detachHost:
            current=nil;activeProbe=nil;checkingViewport=false;adapterReady=false;maintenance.cancel();maintenanceReading=false;resourceReading=false
            record(.cleanup,severity:.critical)
        case .showFailure:
            detail=firstError ?? authority?.supervisor.firstFault ?? "V7 runtime failed"
        default:break
        }
    }
    private func newHost(_ scope:S.Scope)throws->NYCWebSessionHost{
        guard let container=container,let city=city else{throw CocoaError(.fileReadNoSuchFile)}
        let c=WKWebViewConfiguration()
        c.allowsInlineMediaPlayback=true
        c.defaultWebpagePreferences.allowsContentJavaScript=true
        c.userContentController.add(self,name:"veillinkGame")
        c.userContentController.addScriptMessageHandler(self,contentWorld:.page,name:"nycEnvironment")
        c.userContentController.addScriptMessageHandler(self,contentWorld:.page,name:"nycCheckpoint")
        var profile=NYCPlatformProfile.current();profile["environmentPack"]=NYCEnvironmentPack.available
        let scopeJSON:[String:Any]=["sessionID":scope.sessionID.uuidString,"generation":scope.generation,"epoch":scope.epoch]
        func json(_ x:[String:Any])throws->String{
            guard let s=String(data:try JSONSerialization.data(withJSONObject:x),encoding:.utf8) else{throw CocoaError(.fileReadCorruptFile)}
            return s
        }
        let source="window.__NYC_PLATFORM__=Object.freeze(\(try json(profile)));window.__NYC_V7_SCOPE__=Object.freeze(\(try json(scopeJSON)));window.__NYC_IOS_MAJOR__=\(ProcessInfo.processInfo.operatingSystemVersion.majorVersion);window.__NYC_FORCE_WEBGL2__=true;window.__NYC_NATIVE_GAME_UI__=false;"
        c.userContentController.addUserScript(WKUserScript(source:source,injectionTime:.atDocumentStart,forMainFrameOnly:true))
        let diagnostics = """
        window.__NYC_DIAGNOSTIC__ = (event,d) => {
          if(!/^(gpu-(postpass|program|framebuffer|runtime-telemetry|intent-overflow)|startup-(probe|viewport|compile)|offline-hdr-ready|engine-failure|webgl-context-lost|first-frame-render-error|gpu-resource-census)/.test(event))return;
          const p={protocol:1,type:'nyc.diagnostic',event};
          for(const k of ['width','height','elapsedMs','glError','contextLost','done','phase','message','reason','sourceLength','programs','renderPhase','measuredFPS','geometryCount','geometryObjects','geometryBuffers','geometrySourceBytes','geometryAttributeBytes','instances','unknownAttributes','shadowEstimateBytes','shadowMSAAEstimateBytes','mrtEstimateBytes','mrtMSAAEstimateBytes','unknownAttachments','rendererGeometries','rendererTextures','renderedFrames','interactiveCompleted','frameElapsedMs','maxFrameElapsedMs','phaseDurationMs','frameP95Ms','simulationDroppedMs'])if(['string','number','boolean'].includes(typeof d?.[k]))p[k]=typeof d[k]==='string'?d[k].slice(0,160):d[k];
          const o=d?.object?.name||d?.name||d?.lastGPUObject?.name;
          if(typeof o==='string')p.renderObject=o.slice(0,96);
          const mat=d?.object?.material||d?.lastGPUObject?.material||d?.material;
          if(typeof mat==='string')p.renderMaterial=mat.slice(0,96);
          if(event.startsWith('gpu-program')&&typeof d?.stage==='string')p.shaderStage=d.stage.slice(0,32);
          if((event==='engine-failure'||event==='webgl-context-lost')&&typeof d?.stage==='string')p.renderPhase=d.stage.slice(0,96);
          try{window.webkit.messageHandlers.veillinkGame.postMessage(p)}catch{}
        };
        """
        c.userContentController.addUserScript(WKUserScript(source:diagnostics,injectionTime:.atDocumentStart,forMainFrameOnly:true))
        let host=NYCWebSessionHost(configuration:c,container:container,inputSink:{[weak self] x in self?.inputEnabled=x})
        current=host
        host.webView?.navigationDelegate=self
        DispatchQueue.main.async {[weak self,weak host] in
            guard let self=self,let host=host,let a=self.authority,a.scope==scope,self.current===host,let id=a.hostID else{return}
            guard self.active,a.state == .preflight else{return}
            self.bootAt=self.clock.elapsed;self.lastProof=self.clock.elapsed;self.nextProbe=0;self.adapterReady=false
            self.firstGPUCompleted=false;self.startupDiagnosticCount=0;self.censusDiagnosticCount=0;self.lastRuntimeDiagnosticAt = -100;self.firstError=nil;self.firstCause=nil;self.lastStage="preflight"
            a.preflightSucceeded(hostID:id,scope:scope,backend:.webgl2);self.refresh()
            host.webView?.loadFileURL(city,allowingReadAccessTo:city.deletingLastPathComponent())
        }
        return host
    }
    private func isLocal(_ message:WKScriptMessage)->Bool{
        active && authority?.hostID != nil && authority?.state != .suspended && authority?.state != .resuming &&
        message.frameInfo.isMainFrame && message.webView === current?.webView &&
        message.frameInfo.request.url?.standardizedFileURL==city?.standardizedFileURL
    }
    func userContentController(_ userContentController:WKUserContentController,didReceive message:WKScriptMessage){
        guard isLocal(message),message.name=="veillinkGame",let packet=message.body as? [String:Any],
              packet["protocol"] as? Int==1,let type=packet["type"] as? String,let a=authority else{return}
        if type=="nyc.diagnostic"{recordDiagnostic(packet);return}
        if type=="nyc.failure" {
            if let stage=packet["stage"] as? String,!stage.isEmpty,stage.utf8.count<=96,
               stage.utf8.allSatisfy({(48...57).contains($0)||(65...90).contains($0)||(97...122).contains($0)||$0==45||$0==95}){lastStage=stage}
            fail(bounded(packet["detail"] as? String ?? "engine failure",bytes:480));return
        }
        guard type=="nyc.stage",let stage=packet["stage"] as? String,stage.count<=96 else{return}
        if stage.utf8.allSatisfy({(48...57).contains($0)||(65...90).contains($0)||(97...122).contains($0)||$0==45||$0==95}) && !stage.isEmpty{lastStage=stage}
        detail=stage
        if a.state != .running {
            var e=NYCJournalV2.Evidence();e.failureStage=lastStage
            let t=time()
            _=journal?.append(scope:a.scope,mono:t.0,active:t.1,state:a.state,code:.stage,severity:.info,backend:.webgl2,quality:.original,evidence:e)
        }
        if stage=="scene-ready",a.state == .running,a.acceptsInput{record(.transition)}
        if stage=="v7-adapter-ready",a.state == .booting {adapterReady=true}
        if stage=="v7-first-gpu-completed",a.state == .booting,adapterReady {
            firstGPUCompleted=true;publishRuntimeState();validateViewport(ready:true)
        }
        if stage=="v7-maintenance-begin",a.state == .running{
            guard let units=packet["units"] as? UInt64 else{fail("missing maintenance baseline");return}
            _=time();a.maintenanceBegin();activeProbe=nil;maintenanceBase=units;maintenanceReading=false
            guard maintenance.begin(scope:a.scope,activeNow:clock.elapsed) != nil else{fail("overlapping maintenance");return}
            refresh()
        }
        if stage=="v7-maintenance-complete",a.state == .maintenance{
            _=time()
            if let reason=maintenance.failure(at:clock.elapsed){fail(reason);return}
            guard let ticket=maintenance.ticket,let base=maintenanceBase,let units=packet["units"] as? UInt64,units>base else{fail("maintenance missing completed work");return}
            _=maintenance.advance(ticket,completedUnits:units-base,activeNow:clock.elapsed)
            guard maintenance.complete(ticket,activeNow:clock.elapsed) else{fail("maintenance completion rejected");return}
            // New native proof is still required after maintenance.
            a.maintenanceComplete();lastProof=clock.elapsed;nextProbe=0;refresh()
        }
    }
    func userContentController(_ userContentController:WKUserContentController,didReceive message:WKScriptMessage,replyHandler:@escaping(Any?,String?)->Void){
        guard isLocal(message),let body=message.body as? [String:Any] else{replyHandler(nil,"stale local request");return}
        if message.name=="nycEnvironment",let preset=body["preset"] as? String,let lod=body["lod"] as? Int,let face=body["face"] as? Int {
            do{replyHandler(try NYCEnvironmentPack.read(preset:preset,lod:lod,face:face),nil)}
            catch{replyHandler(nil,"HDR integrity failure")}
            return
        }
        if message.name=="nycCheckpoint",body["kind"] as? String=="read-v2",let store=store,let a=authority{
            let scope=a.scope
            Task{ @MainActor [weak self] in
                let record=await store.load()
                guard let self=self,self.authority?.scope==scope,self.isLocal(message) else{replyHandler(nil,"stale checkpoint request");return}
                do{
                    if let record=record{
                        let data=try JSONEncoder().encode(record.snapshot)
                        replyHandler(String(data:data,encoding:.utf8) ?? "",nil)
                    }else{replyHandler("",nil)}
                }catch{replyHandler(nil,"checkpoint decode failed")}
            }
            return
        }
        replyHandler(nil,"invalid request")
    }
    private func validateViewport(ready:Bool=false){
        guard !checkingViewport,let a=authority,let id=a.hostID,let view=current?.webView else{return}
        let scope=a.scope;checkingViewport=true;viewportStarted=clock.elapsed
        view.evaluateJavaScript("JSON.stringify(window.__NYC_V7_VIEWPORT__?.())"){[weak self,weak view] result,error in
            guard let self=self,let view=view,self.current?.webView===view,let a=self.authority,a.scope==scope,a.hostID==id else{return}
            self.checkingViewport=false
            guard self.active,error==nil,let str=result as? String,
                  let p=(try? JSONSerialization.jsonObject(with:Data(str.utf8))) as? [String:Any],
                  let rev=p["revision"] as? UInt64,let w=p["width"] as? Int,let h=p["height"] as? Int,
                  p["backend"] as? String=="webgl2",w>64,h>64,
                  abs(Double(w)-Double(view.bounds.width))<=2,abs(Double(h)-Double(view.bounds.height))<=2 else{return}
            if let old=a.expectedViewport,old.revision==rev{
                guard old.width==w,old.height==h else{self.fail("drawable changed without revision");return}
            }else{a.viewportChanged(hostID:id,scope:scope,revision:rev,width:w,height:h)}
            if ready && a.state == .booting{a.resourcesReady(hostID:id,scope:scope)}
            self.refresh()
            if [.warming,.proving,.running].contains(a.state){self.probe()}
        }
    }
    private func probe(){
        guard activeProbe==nil,!saving,let a=authority,let r=a.issueProbe(),let view=current?.webView else{return}
        activeProbe=r;probeAt=clock.elapsed;nextProbe=clock.elapsed+5
        let packet:[String:Any]=["sessionID":r.scope.sessionID.uuidString,"generation":r.scope.generation,
           "lifecycleEpoch":r.scope.epoch,"requestToken":r.token]
        view.callAsyncJavaScript("return JSON.stringify(await window.__NYC_V7_PROBE__(request));",arguments:["request":packet],in:nil,in:.page){[weak self,weak view] result in
            guard let self=self,let view=view,self.current?.webView===view,let a=self.authority,a.isOutstanding(r) else{return}
            guard case .success(let value)=result,let text=value as? String,text != "null",let ingress=self.ingress else{
                a.cancelProbe(r);self.activeProbe=nil;return
            }
            self.saving=true
            Task{ @MainActor [weak self] in
                guard let self=self else{return}
                defer{self.saving=false;if self.activeProbe==r{self.activeProbe=nil};self.refresh()}
                do{try await ingress.receive(Data(text.utf8),request:r);self.lastProof=self.clock.elapsed}
                catch{if a.isOutstanding(r){a.cancelProbe(r);self.detail="Proof rejected: \(error)";self.recordDiagnostic(["event":"proof-rejected","message":String(describing:error)])}}
            }
        }
    }
    private func scheduleTick(){
        DispatchQueue.main.asyncAfter(deadline:.now()+1){[weak self] in
            guard let self=self,let a=self.authority,a.state != .terminated else{return}
            _=self.time()
            if self.active{
                if [.preflight,.booting,.warming].contains(a.state),self.clock.elapsed-self.bootAt>=300{self.fail("V7 startup deadline")}
                else if [.proving,.running].contains(a.state),self.clock.elapsed-self.lastProof>=30{self.fail("V7 frame proof stalled")}
                else if self.activeProbe != nil,self.clock.elapsed-self.probeAt>=15{self.fail("V7 native probe deadline")}
                else if self.checkingViewport,self.clock.elapsed-self.viewportStarted>=15{self.fail("V7 viewport probe deadline")}
                else if a.state == .booting,self.adapterReady,self.firstGPUCompleted{self.validateViewport(ready:true)}
                else if a.state == .maintenance{
                    if let reason=self.maintenance.failure(at:self.clock.elapsed){self.fail(reason)}
                    else{self.readMaintenance()}
                }else if [.warming,.proving,.running].contains(a.state),self.clock.elapsed>=self.nextProbe,self.activeProbe==nil,!self.saving{self.validateViewport()}
            }
            if self.active,a.state == .running,self.clock.elapsed>=self.nextResourceSample{self.readResources()}
            self.refresh();self.scheduleTick()
        }
    }
    private func readResources(){
        guard !resourceReading,let view=current?.webView,let scope=authority?.scope else{return}
        resourceReading=true;nextResourceSample=clock.elapsed+15
        view.evaluateJavaScript("JSON.stringify(window.__NYC_V7_RESOURCES__?.())"){[weak self,weak view] value,_ in
            guard let self=self,let view=view,self.current?.webView===view,self.authority?.scope==scope else{return}
            self.resourceReading=false
            guard let a=self.authority,a.state == .running,let s=value as? String,s.utf8.count<=32768,
                  let r=(try? JSONSerialization.jsonObject(with:Data(s.utf8))) as? [String:Any] else{return}
            var e=NYCJournalV2.Evidence()
            e.knownResourceBytes=r["knownBytes"] as? UInt64;e.liveResources=r["live"] as? UInt64
            e.unknownResources=r["unknownBytes"] as? UInt64;e.disposedResources=r["disposed"] as? UInt64
            e.targetFPS=r["targetFPS"] as? Int
            self.applyOMEGAEvidence(r,to:&e)
            e.thermalState=ProcessInfo.processInfo.thermalState.rawValue;e.lowPowerMode=ProcessInfo.processInfo.isLowPowerModeEnabled
            var info=mach_task_basic_info()
            var count=mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<integer_t>.size)
            let status=withUnsafeMutablePointer(to:&info){$0.withMemoryRebound(to:integer_t.self,capacity:Int(count)){task_info(mach_task_self_,task_flavor_t(MACH_TASK_BASIC_INFO),$0,&count)}}
            if status==KERN_SUCCESS{e.appResidentBytes=UInt64(info.resident_size)}
            let t=self.time()
            _=self.journal?.append(scope:scope,mono:t.0,active:t.1,state:a.state,code:.pressure,severity:.info,backend:.webgl2,quality:.original,evidence:e)
        }
    }
    private func readMaintenance(){
        guard !maintenanceReading,let ticket=maintenance.ticket,let view=current?.webView else{return}
        maintenanceReading=true
        view.evaluateJavaScript("window.__NYC_V7_MAINTENANCE_UNITS__?.()"){[weak self] result,_ in
            guard let self=self else{return}
            guard self.authority?.scope==ticket.scope,self.maintenance.ticket==ticket else{return}
            self.maintenanceReading=false
            guard let n=result as? UInt64 else{return}
            if self.maintenanceBase==nil {self.maintenanceBase=n}
            if let base=self.maintenanceBase,n>base{_=self.maintenance.advance(ticket,completedUnits:n-base,activeNow:self.clock.elapsed)}
        }
    }
    private func bounded(_ value:String,bytes:Int)->String {
        let cleaned=value.unicodeScalars.filter{!CharacterSet.controlCharacters.contains($0)}
        return String(decoding:String(String.UnicodeScalarView(cleaned)).utf8.prefix(bytes),as:UTF8.self)
    }
    private func applyOMEGAEvidence(_ packet:[String:Any],to e:inout NYCJournalV2.Evidence){
        e.geometryCount=packet["geometryCount"] as? UInt64
        e.geometryObjects=packet["geometryObjects"] as? UInt64
        e.geometryBuffers=packet["geometryBuffers"] as? UInt64
        e.geometrySourceBytes=packet["geometrySourceBytes"] as? UInt64
        e.geometryAttributeBytes=packet["geometryAttributeBytes"] as? UInt64
        e.instances=packet["instances"] as? UInt64
        e.unknownAttributes=packet["unknownAttributes"] as? UInt64
        e.shadowEstimateBytes=packet["shadowEstimateBytes"] as? UInt64
        e.shadowMSAAEstimateBytes=packet["shadowMSAAEstimateBytes"] as? UInt64
        e.mrtEstimateBytes=packet["mrtEstimateBytes"] as? UInt64
        e.mrtMSAAEstimateBytes=packet["mrtMSAAEstimateBytes"] as? UInt64
        e.unknownAttachments=packet["unknownAttachments"] as? UInt64
        e.rendererGeometries=packet["rendererGeometries"] as? UInt64
        e.rendererTextures=packet["rendererTextures"] as? UInt64
        e.renderedFrames=packet["renderedFrames"] as? UInt64
        e.interactiveCompleted=packet["interactiveCompleted"] as? UInt64
        e.frameElapsedMs=packet["frameElapsedMs"] as? UInt64
        e.maxFrameElapsedMs=packet["maxFrameElapsedMs"] as? UInt64
        e.phaseDurationMs=packet["phaseDurationMs"] as? UInt64
        e.frameP95Ms=packet["frameP95Ms"] as? UInt64
        e.simulationDroppedMs=packet["simulationDroppedMs"] as? UInt64
        if let fps=packet["measuredFPS"] as? Double,fps.isFinite,(0...10000).contains(fps){e.measuredFPS=fps}
        if let v=packet["shaderStage"] as? String{e.shaderStage=bounded(v,bytes:32)}
        if let v=packet["renderMaterial"] as? String{e.renderMaterial=bounded(v,bytes:150)}
        if let v=packet["renderPhase"] as? String{e.renderPhase=bounded(v,bytes:96)}
        e.shaderSourceLength=packet["sourceLength"] as? UInt64
        e.shaderProgramCount=packet["programs"] as? UInt64
    }
    private func recordDiagnostic(_ packet:[String:Any]){
        guard let a=authority,let event=packet["event"] as? String,event.utf8.count<=96 else{return}
        let critical=event.contains("failure") || event.contains("lost") || event=="proof-rejected"
        // Limit ordinary startup rows so that detailed instrumentation does not
        // exhaust the proof journal; retain all bounded critical observations.
        if !critical {
            if event=="gpu-runtime-telemetry",a.state == .running{
                _=time()
                guard clock.elapsed-lastRuntimeDiagnosticAt>=4 else{return}
                lastRuntimeDiagnosticAt=clock.elapsed
            }else if event=="gpu-resource-census",a.state != .running{
                guard censusDiagnosticCount<32 else{return}
                censusDiagnosticCount+=1
            }else{
                guard a.state != .running,startupDiagnosticCount<180 else{return}
                startupDiagnosticCount+=1
            }
        }
        var e=NYCJournalV2.Evidence()
        applyOMEGAEvidence(packet,to:&e)
        e.failureStage=lastStage;e.diagnosticEvent=event
        if let v=packet["message"] as? String ?? packet["reason"] as? String{e.failureReason=bounded(v,bytes:480)}
        if let v=packet["renderObject"] as? String{e.renderObject=bounded(v,bytes:150)}
        e.contextLost=packet["contextLost"] as? Bool;e.glError=packet["glError"] as? UInt64
        e.elapsedMs=packet["elapsedMs"] as? UInt64;e.completedUnits=packet["done"] as? UInt64
        if let w=packet["width"] as? Int,(1...16384).contains(w){e.width=w}
        if let h=packet["height"] as? Int,(1...16384).contains(h){e.height=h}
        let t=time()
        _=journal?.append(scope:a.scope,mono:t.0,active:t.1,state:a.state,code:.diagnostic,severity:critical ? .critical:.info,backend:.webgl2,quality:.original,evidence:e)
    }
    private func fail(_ reason:String){
        guard active,let a=authority,let id=a.hostID,a.state != .suspended else{return}
        if firstError==nil{
            firstError=bounded(reason,bytes:480)
            let lower=reason.lowercased()
            firstCause=lower.contains("gpu")||lower.contains("context lost")||lower.contains("contextlost\":true")||lower.contains("framebuffer allocation") ? .gpuLost : lower.contains("maintenance") ? .maintenanceDeadline : lower.contains("frame proof") ? .frameStall : lower.contains("probe deadline")||lower.contains("webkit") ? .jsUnresponsive : .unknown
        }
        a.fault(hostID:id,scope:a.scope,reason:reason);refresh()
    }
    func inactive(){
        guard active else{return}
        _=time();active=false;_=time();authority?.inactive();activeProbe=nil;checkingViewport=false;maintenance.cancel();refresh()
    }
    func foreground(){
        guard !active else{return}
        _=time();active=true;_=time()
        if authority?.state == .cold{authority?.launch()}else{authority?.activeRebuild()}
        refresh();publishRuntimeState()
    }
    func retry(){
        guard !saving,active else{return}
        _=authority?.userRetry();refresh()
    }
    func exit(){authority?.exit();refresh()}
    func webViewWebContentProcessDidTerminate(_ webView:WKWebView){if webView===current?.webView{fail("WebKit content process terminated")}}
    func webView(_ webView:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error){if webView===current?.webView{fail("offline navigation failed")}}
    func webView(_ webView:WKWebView,didFail navigation:WKNavigation!,withError error:Error){if webView===current?.webView{fail("offline page failed")}}
    func webView(_ webView:WKWebView,decidePolicyFor navigationAction:WKNavigationAction,decisionHandler:@escaping(WKNavigationActionPolicy)->Void){
        decisionHandler(webView===current?.webView && navigationAction.request.url?.standardizedFileURL==city?.standardizedFileURL ? .allow:.cancel)
    }
    func publishRuntimeState(){
        guard let view=current?.webView else{return}
        let p=ProcessInfo.processInfo
        let payload:[String:Any]=["active":active,"thermal":p.thermalState.rawValue,"lowPower":p.isLowPowerModeEnabled]
        guard let data=try? JSONSerialization.data(withJSONObject:payload),let json=String(data:data,encoding:.utf8) else{return}
        view.evaluateJavaScript("window.dispatchEvent(new CustomEvent('nyc-native-runtime-state',{detail:\(json)}))",completionHandler:nil)
    }
    func memoryWarning(){
        record(.pressure,severity:.warning)
        current?.webView?.evaluateJavaScript("window.dispatchEvent(new Event('nyc-native-memory-warning'))",completionHandler:nil)
    }
    func export()->URL?{
        guard let journal=journal,let root=evidenceRoot else{return nil}
        journal.flushPending()
        guard let bytes=try? journal.exportData() else{return nil}
        let url=root.appendingPathComponent("V7-native-export.json")
        do{
            let archive=try NYCDiagnosticRetention.export(journal:bytes,folder:root.appendingPathComponent("pixels"),ids:journal.referencedPixelIDs())
            try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
            try archive.write(to:url,options:.atomic);return url
        }catch{
            detail="Diagnostic file write failed; journal remains in memory"
            // Export from the native memory ring to a temporary file.
            let fallback=FileManager.default.temporaryDirectory.appendingPathComponent("V7-"+journal.sessionID.uuidString+".jsonl")
            do{try bytes.write(to:fallback,options:.atomic);return fallback}catch{return nil}
        }
    }
}
@MainActor struct NYCV7DebugScreen:View{
    @StateObject private var controller=NYCV7DebugController()
    @State private var exportURL:URL?
    var body:some View{
        ZStack{
            NYCV7Container(controller:controller).ignoresSafeArea()
            if !controller.inputEnabled{
                VStack(spacing:8){
                    Text("V7 RC · "+controller.state.rawValue).font(.headline)
                    Text(controller.detail).font(.caption).multilineTextAlignment(.center)
                    if controller.state == .failed{Button("重建原画质会话"){controller.retry()}.disabled(controller.saving)}
                    Button("导出原生诊断"){exportURL=controller.export()}
                }.padding(14).background(.regularMaterial).cornerRadius(10)
            }else{
                VStack{HStack{Spacer();Button("诊断"){exportURL=controller.export()}.font(.caption).padding(6).background(.regularMaterial)};Spacer()}.padding(10)
            }
        }
        .preferredColorScheme(.dark)
        .statusBarHidden(true)
        .onReceive(NotificationCenter.default.publisher(for:UIApplication.willResignActiveNotification)){_ in controller.inactive()}
        .onReceive(NotificationCenter.default.publisher(for:UIApplication.didBecomeActiveNotification)){_ in controller.foreground()}
        .onReceive(NotificationCenter.default.publisher(for:ProcessInfo.thermalStateDidChangeNotification)){_ in controller.publishRuntimeState()}
        .onReceive(NotificationCenter.default.publisher(for:.NSProcessInfoPowerStateDidChange)){_ in controller.publishRuntimeState()}
        .onReceive(NotificationCenter.default.publisher(for:UIApplication.didReceiveMemoryWarningNotification)){_ in controller.memoryWarning()}
        .onDisappear{controller.exit()}
        .sheet(isPresented:Binding(get:{exportURL != nil},set:{if !$0{exportURL=nil}})){
            if let url=exportURL{NYCV7Share(url:url)}
        }
    }
}
private struct NYCV7Container:UIViewRepresentable{
    let controller:NYCV7DebugController
    func makeUIView(context:Context)->UIView{
        let view=UIView();view.backgroundColor = .black
        DispatchQueue.main.async{controller.attach(view)}
        return view
    }
    func updateUIView(_ uiView:UIView,context:Context){}
}
private struct NYCV7Share:UIViewControllerRepresentable{
    let url:URL
    func makeUIViewController(context:Context)->UIActivityViewController{UIActivityViewController(activityItems:[url],applicationActivities:nil)}
    func updateUIViewController(_ uiViewController:UIActivityViewController,context:Context){}
}
#endif
