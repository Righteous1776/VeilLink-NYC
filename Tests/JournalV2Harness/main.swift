import Foundation
func check(_ ok:Bool,_ label:String){precondition(ok,label);print("PASS",label)}
@main struct Harness{
 @MainActor static func main()throws{
   let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
   defer{try? FileManager.default.removeItem(at:folder)}
   let id=UUID(),s=NYCRuntimeSupervisor.Scope(sessionID:id,generation:1,epoch:1)
   let j=NYCJournalV2(folder:folder,sessionID:id,normalLimit:8,criticalLimit:3)
   let fault=UUID()
   check(j.append(scope:s,mono:1,active:1,state:.running,code:.fault,severity:.info,faultID:fault,cause:.gpuLost),"BB01 root classified and critical")
   for i in 2...100{_=j.append(scope:s,mono:UInt64(i),active:UInt64(i),state:.running,code:.heartbeat,severity:.info)}
   for i in 101...110{_=j.append(scope:s,mono:UInt64(i),active:UInt64(i),state:.recovering,code:.cleanup,severity:.critical)}
   let data=try j.exportData(),lines=data.split(separator:10)
   check(lines.count<=13 && j.droppedNormal==91 && j.droppedCritical==8,"BB02 separate bounded rings and drops")
   let objects=try lines.map{try JSONSerialization.jsonObject(with:Data($0)) as! [String:Any]}
   check(objects.contains{($0["faultID"] as? String)==fault.uuidString},"BB01 root retained after critical saturation")
   let saved=try Data(contentsOf:folder.appendingPathComponent("v7-"+id.uuidString+".jsonl"))
   check(saved==data,"BB01 disk journal equals native export")
   let bad=NYCRuntimeSupervisor.Scope(sessionID:UUID(),generation:1,epoch:1)
   check(!j.append(scope:bad,mono:111,active:111,state:.running,code:.heartbeat,severity:.info),"BB03 foreign session rejected")
   var e=NYCJournalV2.Evidence();e.artifactSHA256="secret-text"
   check(!j.append(scope:s,mono:111,active:111,state:.running,code:.visual,severity:.info,evidence:e),"BB03 untyped hash rejected")
   e.artifactSHA256=nil;e.gpuProcessBytes=1234
   check(!j.append(scope:s,mono:111,active:111,state:.running,code:.heartbeat,severity:.info,evidence:e),"BB03 unavailable GPU process metric rejected")
   var diag=NYCJournalV2.Evidence()
   diag.failureStage="ios26-visible-pipeline-precompile";diag.diagnosticEvent="gpu-framebuffer-allocation-failure"
   diag.failureReason="WebGL framebuffer allocation failed";diag.contextLost=true;diag.glError=37442
   check(j.append(scope:s,mono:112,active:112,state:.booting,code:.diagnostic,severity:.critical,evidence:diag),"BB04 GPU fault evidence persisted")
   let diagnostics=try j.exportData()
   check(String(decoding:diagnostics,as:UTF8.self).contains("gpu-framebuffer-allocation-failure"),"BB04 diagnostic event survives export")
   diag.failureReason=String(repeating:"x",count:513)
   check(!j.append(scope:s,mono:113,active:113,state:.booting,code:.diagnostic,severity:.critical,evidence:diag),"BB04 oversize diagnostic refused")
   let batched=NYCJournalV2(folder:folder.appendingPathComponent("batch"),sessionID:id)
   for i in 1...7 {
     check(batched.append(scope:s,mono:UInt64(i),active:UInt64(i),state:.booting,code:.diagnostic,severity:.info),"OMEGA buffered diagnostic")
   }
   check(batched.successfulWrites==0,"OMEGA ordinary rows do not rewrite whole journal individually")
   check(batched.append(scope:s,mono:8,active:8,state:.booting,code:.stage,severity:.info),"OMEGA threshold flush")
   check(batched.successfulWrites==1,"OMEGA batch threshold persists")
   _=batched.append(scope:s,mono:9,active:9,state:.booting,code:.diagnostic,severity:.info)
   _=batched.append(scope:s,mono:10,active:10,state:.failed,code:.fault,severity:.critical,faultID:fault,cause:.gpuLost)
   let batchDisk=try Data(contentsOf:folder.appendingPathComponent("batch").appendingPathComponent("v7-"+id.uuidString+".jsonl"))
   let batchExport=try batched.exportData()
   check(batched.successfulWrites==2 && batchDisk==batchExport,"OMEGA fault flush preserves every preceding row")
   let invalidFolder=folder.appendingPathComponent("not-a-directory")
   try Data("x".utf8).write(to:invalidFolder)
   let degraded=NYCJournalV2(folder:invalidFolder,sessionID:id)
   _=degraded.append(scope:s,mono:1,active:1,state:.failed,code:.fault,severity:.critical,faultID:fault,cause:.jsUnresponsive)
   let fallback=try degraded.exportData()
   check(degraded.storageError && String(decoding:fallback,as:UTF8.self).contains(fault.uuidString),"BB02 storage error still exports memory cause")
 }
}
