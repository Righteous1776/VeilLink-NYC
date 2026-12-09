import Foundation
func check(_ value:@autoclosure ()->Bool,_ name:String){precondition(value(),name)}
func expect(_ fault:V15ArchiveFault,_ operation:()throws->Void){
    do{try operation();fatalError("expected error")}catch{check(error as? V15ArchiveFault == fault,"wrong error")}
}
let catalogue=try V15ArchiveCatalog.standard()
check(catalogue.entries.count==12,"entries")
check(catalogue.available(0).count==3,"initial")
check(catalogue.available(8).count==12,"unlocked")
check(catalogue.entries(family:.alien).count==5,"family")
expect(.catalog){_ = try V15ArchiveCatalog(entries:[catalogue.entries[0],catalogue.entries[0]])}
for form in V15ArchiveForm.allCases{
    let art=V15ArchiveGeometry.build(form)
    check(art.valid,"geometry")
    check(art==V15ArchiveGeometry.build(form),"deterministic geometry")
}
for finish in V15ArchiveFinish.allCases{
    for palette in V15ArchiveColor.allCases{
        let color=finish.transform(palette.rgb)
        check([color.x,color.y,color.z].allSatisfy{(0...1).contains($0)},"color bounds")
    }
}
let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
defer{try? FileManager.default.removeItem(at:root)}
let url=root.appendingPathComponent("archive.json")
let runtime=try V15ArchiveRuntime(catalog:catalogue,store:.init(url:url))
check(runtime.profile.valid(catalog:catalogue),"initial profile")
expect(.locked){try runtime.claim("void-art")}
try runtime.claim("plasma-art")
let revision=runtime.profile.revision
try runtime.claim("plasma-art")
check(runtime.profile.revision==revision,"idempotent claim")
try runtime.favorite("void-art")
check(runtime.profile.favorites==["void-art"],"bookmark")
try runtime.compare("plasma-art")
try runtime.compare("void-art")
try runtime.compare("arc-art")
check(runtime.profile.comparison==["void-art","arc-art"],"bounded selection")
try runtime.acknowledge(4)
try runtime.acknowledge(1)
check(runtime.profile.discoveredThreshold==4,"monotonic unlock")
try runtime.claim("void-art")
try runtime.display("void-art",value:.init(finish:.dusk,backdrop:.gradient,ornament:false,labels:false))
check(runtime.profile.display("void-art").finish == .dusk,"finish saved")
expect(.locked){try runtime.display("arc-art",value:.init())}
try runtime.select("void-art")
try runtime.sort(.unlock)
let result=V15ArchiveQuery(family:.alien,filter:.collected,text:"").results(catalog:catalogue,profile:runtime.profile)
check(result.map{$0.id}==["plasma-art","void-art"],"filtered collection")
let found=V15ArchiveQuery(family:nil,filter:.all,text:"星际").results(catalog:catalogue,profile:runtime.profile)
check(found.map{$0.id}==["cosmic-crystal"],"localized search")
let resumed=try V15ArchiveRuntime(catalog:catalogue,store:.init(url:url))
check(resumed.profile==runtime.profile,"roundtrip")
check(resumed.summary.owned==2 && resumed.summary.byFamily[.alien]==2,"summary")
try resumed.clearComparison()
check(resumed.profile.comparison.isEmpty,"clear comparison")
var invalid=resumed.profile
invalid.collected.append("cosmic-crystal")
check(!invalid.valid(catalog:catalogue),"locked save rejected")
expect(.invalidProfile){try V15ArchiveStore(url:url).save(invalid,catalog:catalogue)}
let saved=try V15ArchiveStore(url:url).load(catalog:catalogue)
check(saved==resumed.profile,"save retained")
try Data([0,1,2]).write(to:url)
let bad=V15ArchiveStore(url:url)
do{_ = try bad.load(catalog:catalogue);fatalError("corrupt accepted")}catch{}
expect(.protectedSave){try bad.save(resumed.profile,catalog:catalogue)}
let impossible=root.appendingPathComponent("file")
try Data([1]).write(to:impossible)
let blocked=try V15ArchiveRuntime(catalog:catalogue,store:.init(url:impossible.appendingPathComponent("child")))
do{try blocked.claim("plasma-art");fatalError("write failure accepted")}catch{}
check(blocked.profile.collected.isEmpty,"failed write not published")
let freshPlan=V15ArchiveCuration.build(catalog:catalogue,profile:.init())
check(freshPlan.suggested.count==3,"initial family suggestions")
check(freshPlan.nextThreshold==1,"next threshold")
var allOwned=V15ArchiveProfile()
allOwned.acknowledge(8)
for item in catalogue.entries{try allOwned.claim(item)}
let fullPlan=V15ArchiveCuration.build(catalog:catalogue,profile:allOwned)
check(fullPlan.series.allSatisfy{$0.complete},"full series")
check(fullPlan.suggested.isEmpty && fullPlan.nextThreshold==nil,"no unfinished")
print("V15 concept art archive regression passed")
