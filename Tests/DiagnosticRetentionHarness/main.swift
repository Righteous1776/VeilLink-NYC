import Foundation
func check(_ value:Bool,_ label:String){precondition(value,label);print("PASS",label)}
@main struct Harness {
 @MainActor static func main()throws {
  let fm=FileManager.default,root=fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer{try? fm.removeItem(at:root)}
  let session=UUID(),active=root.appendingPathComponent(session.uuidString),folder=active.appendingPathComponent("pixels")
  try fm.createDirectory(at:folder,withIntermediateDirectories:true)
  let saved=root.appendingPathComponent("checkpoints-keep")
  try fm.createDirectory(at:saved,withIntermediateDirectories:true)
  for _ in 0..<8{try fm.createDirectory(at:root.appendingPathComponent(UUID().uuidString),withIntermediateDirectories:true)}
  try NYCDiagnosticRetention.pruneSessions(root:root,preserving:session)
  check(try fm.contentsOfDirectory(atPath:root.path).filter{UUID(uuidString:$0) != nil}.count==5,"RET01 five session cap")
  check(fm.fileExists(atPath:saved.path)&&fm.fileExists(atPath:active.path),"RET02 active and private checkpoint directories retained")
  let journal=NYCJournalV2(folder:active,sessionID:session,normalLimit:4,criticalLimit:2)
  let scope=NYCRuntimeSupervisor.Scope(sessionID:session,generation:1,epoch:0)
  for n in 1...100{
   let id=UUID();var e=NYCJournalV2.Evidence();e.visualSampleID=id
   try Data(repeating:UInt8(n),count:64).write(to:folder.appendingPathComponent(id.uuidString+".rgba"))
   _=journal.append(scope:scope,mono:UInt64(n),active:UInt64(n),state:.running,code:.visual,severity:.info,evidence:e)
   try NYCDiagnosticRetention.prunePixels(folder:folder,keeping:journal.referencedPixelIDs())
  }
  check(try fm.contentsOfDirectory(atPath:folder.path).count==4,"RET03 100 actual file writes bounded to retained samples")
  let raw=try journal.exportData()
  let data=try NYCDiagnosticRetention.export(journal:raw,folder:folder,ids:journal.referencedPixelIDs())
  let back=try JSONDecoder().decode(NYCDiagnosticRetention.Export.self,from:data)
  check(back.journal==raw && back.pixels.count==4 && back.missingPixels.isEmpty,"RET04 complete shareable archive")
  let missing=UUID()
  let degraded=try JSONDecoder().decode(NYCDiagnosticRetention.Export.self,from:NYCDiagnosticRetention.export(journal:raw,folder:folder,ids:journal.referencedPixelIDs().union([missing])))
  check(degraded.missingPixels==[missing.uuidString+".rgba"],"RET05 missing sample is explicit")
  check(!String(decoding:data,as:UTF8.self).contains("checkpoints-keep"),"RET06 private save directory excluded")
 }
}
