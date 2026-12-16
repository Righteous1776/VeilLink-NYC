import Foundation

typealias Catalog=V15RegionalCandidateCatalog
typealias Key=Catalog.Key
enum AuditError:Error{case args,missing,identity}
let args=CommandLine.arguments
guard args.count==7 else{throw AuditError.args}
let root=URL(fileURLWithPath:args[1],isDirectory:true)
let catalog=try Catalog(root:root)
let semantics=try catalog.foundations.loadSemanticCatalog(
    sidecar:URL(fileURLWithPath:args[2]),proof:URL(fileURLWithPath:args[3]),
    expectedSidecar:args[4],expectedProof:args[5])
let budget=V15RegionalVisualStage.maximumBudget
let ordered=catalog.coverage().statuses.filter{$0.availability == .ready}.map(\.key)
    .sorted{($0.x,$0.z)<($1.x,$1.z)}
// Choose real source cells by deterministic spatial sampling, not by
// whether the combined native engine happens to accept their pads.
let indices=(0..<min(8,ordered.count)).map{$0*ordered.count/min(8,ordered.count)}
var reports=[V15RegionalSupportAudit.CellReport]()
var maximum=0
for i in indices{
    let key=ordered[i]
    let visual=try catalog.prepareConnected(keys:[key],budget:budget)
    let contact=try catalog.prepareContactCandidates(visual,semantics:semantics,budget:budget)
    let result=try V15RegionalSupportAudit.run(catalog:catalog,visual:visual,contact:contact,budget:budget)
    precondition(result.cells.count==1 && result.peakReservation<=budget && !result.padPrecedenceQualified)
    precondition(result.semanticRevision==args[4])
    maximum=max(maximum,result.peakReservation)
    reports+=result.cells
}
precondition(!reports.isEmpty && reports.allSatisfy{$0.maximumNativeDelta<=1e-6 && !$0.padPrecedenceQualified})
let report=V15RegionalSupportAudit.Report(cells:reports,peakReservation:maximum,semanticRevision:semantics.revision)
let encoder=JSONEncoder();encoder.outputFormatting=[.prettyPrinted,.sortedKeys]
try encoder.encode(report).write(to:URL(fileURLWithPath:args[6]),options:.atomic)
print("V15_REGIONAL_SUPPORT_CENSUS PASS cells=\(reports.count) probes=\(report.probes) padTriangles=\(report.padTriangles) combinedNativeAccepted=\(report.nativeAccepted) peakReservation=\(report.peakReservation) padPrecedence=false defaultActivation=false")
