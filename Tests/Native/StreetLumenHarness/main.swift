import Foundation
func check(_ value:@autoclosure ()->Bool,_ label:String){precondition(value(),label)}
let landmarks=[V13Landmark(id:"alpha",x:0,z:0),V13Landmark(id:"beta",x:200,z:0),
               V13Landmark(id:"near",x:1,z:1),V13Landmark(id:"bad",x:.nan,z:0)]
let catalog=V15StreetLumenCatalog(landmarks:landmarks)
check(catalog.sites.count==2,"site separation")
check(catalog.sites==V15StreetLumenCatalog(landmarks:Array(landmarks.reversed())).sites,"deterministic")
let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
defer{try? FileManager.default.removeItem(at:root)}
let url=root.appendingPathComponent("street.json")
let runtime=try V15StreetLumenRuntime(catalog:catalog,store:.init(url:url))
func sample(_ frame:UInt64,x:Double=0,mode:String="walk",speed:Double=0,epoch:UInt64=1)->V13VisitSample{
    .init(epoch:epoch,frame:frame,x:x,z:0,speed:speed,mode:mode,indoors:false)
}
runtime.observe(sample(1,mode:"sedan"),now:1,eligible:true)
check(!runtime.begin(now:1),"vehicle blocked")
runtime.observe(sample(2,speed:2),now:2,eligible:true)
check(!runtime.begin(now:2),"moving blocked")
runtime.observe(sample(3),now:3,eligible:true)
check(!runtime.begin(now:5),"expired")
runtime.observe(sample(4),now:5,eligible:true)
check(runtime.begin(now:5),"qualified")
try runtime.apply(.begin,now:5)
try runtime.apply(.hint,now:5)
check(runtime.round?.energy==1,"hint")
let site=runtime.round!.site
for glyph in site.pattern.dropFirst(){try runtime.apply(.glyph(glyph),now:5)}
try runtime.apply(.submit,now:5)
check(runtime.round?.phase == .result,"result")
check(runtime.profile.records.first?.best==site.pattern.count*10,"score")
let resumed=try V15StreetLumenRuntime(catalog:catalog,store:.init(url:url))
check(resumed.profile==runtime.profile,"save")
runtime.close()
check(!runtime.begin(now:5),"fresh visit required")
runtime.observe(sample(5),now:6,eligible:true)
check(runtime.begin(now:6),"reenter")
runtime.observe(sample(6,x:100),now:7,eligible:true)
check(runtime.round==nil,"leave radius")
runtime.observe(sample(7),now:8,eligible:true)
check(runtime.begin(now:8),"new attempt")
runtime.observe(sample(1,epoch:2),now:9,eligible:true)
check(runtime.round==nil,"epoch change")
print("V15 street Lumen regression passed")
