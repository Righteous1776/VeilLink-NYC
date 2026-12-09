import Foundation
func check(_ value:@autoclosure ()->Bool,_ label:String){precondition(value(),label)}
func expect(_ fault:V15LumenFault,_ body:()throws->Void){
    do{try body();fatalError("missing fault")}catch{check(error as? V15LumenFault==fault,"unexpected fault")}
}
let catalog=try V15LumenCatalog.standard()
check(catalog.challenges.count==5,"catalogue")
let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
defer{try? FileManager.default.removeItem(at:root)}
let url=root.appendingPathComponent("lumen.json")
let runtime=try V15LumenRuntime(catalog:catalog,store:.init(url:url))
expect(.locked){try runtime.start("stellar-grid")}
expect(.locked){try runtime.equip(.nebula)}
try runtime.start("first-light")
expect(.phase){try runtime.equip(.aurora)}
expect(.phase){try runtime.apply(.glyph(.sun))}
try runtime.apply(.begin)
try runtime.apply(.hint)
check(runtime.snapshot.profile.session?.energy==2,"hint energy")
try runtime.apply(.undo)
try runtime.apply(.review)
try runtime.apply(.begin)
let challenge=catalog.challenges[0]
for i in challenge.rounds.indices{
    if i>0{try runtime.apply(.begin)}
    for glyph in challenge.rounds[i].pattern{try runtime.apply(.glyph(glyph))}
    try runtime.apply(.reveal)
    if i<challenge.rounds.count-1{try runtime.apply(.next)}
}
check(runtime.snapshot.profile.session?.phase == .complete,"complete")
check(runtime.profile.records.first?.score==challenge.maximum,"score")
check(runtime.profile.records.first?.completions==1,"record once")
let report=V15LumenReport.build(session:runtime.profile.session!,challenge:challenge)!
check(report.fraction==1 && report.perfectRounds==challenge.rounds.count,"perfect review")
check(report.glyphs.reduce(0){$0+$1.appearances}==report.total,"symbol accounting")
check(report.hintsUsed==1 && report.reviews==1,"review counts")
check(report.playerScore==challenge.maximum && report.partnerScore==challenge.partnerTotal,"score comparison")
expect(.phase){try runtime.apply(.reveal)}
let resumed=try V15LumenRuntime(catalog:catalog,store:.init(url:url))
check(resumed.profile==runtime.profile,"resume")
try resumed.close()
check(resumed.profile.tools.contains(.harmony),"unlock")
try resumed.start("color-field")
try resumed.apply(.begin)
try resumed.apply(.glyph(.sun))
check(V15LumenControls.commands(snapshot:resumed.snapshot).contains(.undo),"controller command")
try resumed.close()
var gate=V15LumenControllerGate()
check(gate.poll([.confirm],eligible:true)==nil,"held")
check(gate.poll([],eligible:true)==nil,"arm")
check(gate.poll([.confirm],eligible:true) == .confirm,"edge")
check(gate.poll([.confirm],eligible:true)==nil,"repeat")
var cursor=V15LumenCursor()
cursor.move(-1,count:6)
check(cursor.index==5,"wrap")
cursor.move(1,count:6)
check(cursor.index==0,"wrap forward")
var bad=resumed.profile
bad.records[0].score=9999
check(!bad.valid(catalog:catalog),"invalid score")
expect(.profile){try V15LumenStore(url:url).save(bad,catalog:catalog)}
try Data([1,2,3]).write(to:url)
let protected=V15LumenStore(url:url)
do{_ = try protected.load(catalog:catalog);fatalError("corrupt accepted")}catch{}
expect(.protectedSave){try protected.save(resumed.profile,catalog:catalog)}
print("V15 Lumen abstract contest regression passed")
