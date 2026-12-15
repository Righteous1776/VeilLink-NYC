import Foundation
let landmarks=[
    V13Landmark(id:"a",x:0,z:0),
    V13Landmark(id:"b",x:200,z:0),
    V13Landmark(id:"c",x:400,z:0)
]
func sample(_ x:Double,_ mode:String="sedan",speed:Double=0,indoors:Bool=false)->V13VisitSample{
    .init(epoch:1,frame:1,x:x,z:0,speed:speed,mode:mode,indoors:indoors)
}
var profile=V13PlayerProfile()
precondition(profile.valid)
precondition(profile.begin(.taxi,stops:["a","b"]))
precondition(!profile.begin(.tour,stops:["a","b","c"]))
precondition(!profile.observe(sample(0,"orbit"),landmarks:landmarks))
precondition(!profile.observe(sample(0,"helicopter"),landmarks:landmarks))
precondition(!profile.observe(sample(0,indoors:true),landmarks:landmarks))
precondition(profile.observe(sample(0,speed:5),landmarks:landmarks))
precondition(profile.mission?.stage==0 && profile.visited==["a"])
precondition(!profile.observe(sample(0,"walk"),landmarks:landmarks))
precondition(profile.observe(sample(0),landmarks:landmarks))
precondition(profile.mission?.stage==1 && profile.credits==0)
precondition(profile.observe(sample(200),landmarks:landmarks))
precondition(profile.mission==nil && profile.taxiCompleted==1 && profile.credits==80)
precondition(!profile.observe(sample(200),landmarks:landmarks))
precondition(!profile.begin(.tour,stops:["a","a","c"]))
precondition(profile.begin(.tour,stops:["a","b","c"]))
for x in [0.0,200,400]{precondition(profile.observe(sample(x,"walk"),landmarks:landmarks))}
precondition(profile.tourCompleted==1 && profile.credits==200 && profile.visited.count==3)
profile.recordPavilion(3);profile.recordPavilion(28);profile.recordPavilion(64)
precondition(profile.pavilionActivities==31)
profile.recordPhoto()
precondition(profile.achievements.contains("First photograph") && profile.achievements.contains("Pavilion curator"))
profile.waypoint = .init(x:42,z:56)
let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
defer{try? FileManager.default.removeItem(at:root)}
let url=root.appendingPathComponent("profile.json")
let store=V13ProfileStore(url:url)
let empty=try store.load()
precondition(empty==V13PlayerProfile())
try store.save(profile)
let loaded=try V13ProfileStore(url:url).load()
precondition(loaded==profile)
let previousPartialProfile=Data(#"{"schema":1,"visited":[],"taxiCompleted":0,"tourCompleted":0,"photos":0,"credits":0,"pavilionActivities":5}"#.utf8)
try previousPartialProfile.write(to:url,options:.atomic)
var resumed=try store.load()
precondition(resumed.pavilionActivities==5)
resumed.recordPavilion(5)
precondition(resumed.pavilionActivities==5)
resumed.recordPavilion(26)
try store.save(resumed)
let finishedTour=try V13ProfileStore(url:url).load()
precondition(finishedTour.pavilionActivities==31 && finishedTour.achievements.contains("Pavilion curator"))
var invalid=profile;invalid.credits = -1
do{try store.save(invalid);fatalError("Invalid profile accepted")}catch{}
var future=profile;future.schema=99
let protectedBytes=try JSONEncoder().encode(future)
try protectedBytes.write(to:url,options:.atomic)
let protectedStore=V13ProfileStore(url:url)
do{_ = try protectedStore.load();fatalError("Unknown schema accepted")}catch{}
do{try protectedStore.save(profile);fatalError("Protected profile overwritten")}catch{}
let unchanged=try Data(contentsOf:url)
precondition(unchanged==protectedBytes)
print("V13 gameplay: ground-proof admission, taxi pickup/drop-off, tours, repeat protection, achievements and atomic profile PASS")


// Old profile optional field, authenticated fictional site identity and
// idempotent progression. The profile does not store world coordinates.
var discoveries=V13PlayerProfile()
precondition(discoveries.indoorDiscoveries==nil)
var inside=sample(0,"walk",indoors:true)
inside.indoorDiscovery=V15IndoorDiscovery.observed(layout:15,directMarket:true,portal:"market-12-3",authored:true)
inside.pavilionUsed=31
precondition(discoveries.observeInterior(inside))
precondition(discoveries.pavilionActivities==0 && discoveries.indoorDiscoveries?.marketCount==1)
precondition(!discoveries.observeInterior(inside))
precondition(discoveries.achievements.contains("Market explorer"))
for invalid in ["market-01-0","market-1-4","market-16777216-1","market--1-0","market-1-0-extra","real-address","market-+1-0","market-1-00"]{
    precondition(V15IndoorDiscovery.market(invalid)==nil)
}
precondition(V15IndoorDiscovery.observed(layout:15,directMarket:true,portal:nil,authored:true)==nil)
precondition(V15IndoorDiscovery.observed(layout:14,directMarket:false,portal:nil,authored:true)==nil)
precondition(V15IndoorDiscovery.observed(layout:15,directMarket:false,portal:nil,authored:false)==nil)
precondition(V15IndoorDiscovery.observed(layout:15,directMarket:false,portal:"market-12-3",authored:true)==nil)
inside.indoorDiscovery = .pavilion
inside.pavilionUsed=5
precondition(discoveries.observeInterior(inside))
precondition(discoveries.indoorDiscoveries?.pavilionVisited==true && discoveries.pavilionActivities==5)
for n in 1...4{
    inside.indoorDiscovery=V15IndoorDiscovery.market("market-\(n)-0")
    precondition(discoveries.observeInterior(inside))
}
precondition(discoveries.achievements.contains("Neighborhood explorer"))
// Keep V13VisitSample immutable: these are separate malformed observations,
// not mutations of a previously qualified frame.
func invalidInterior(frame:UInt64=1,x:Double=0,mode:String="walk",indoors:Bool=true)->V13VisitSample{
    .init(epoch:inside.epoch,frame:frame,x:x,z:inside.z,speed:inside.speed,
          mode:mode,indoors:indoors,pavilionUsed:inside.pavilionUsed,
          indoorDiscovery:V15IndoorDiscovery.market("market-44-0"))
}
for wrong in [invalidInterior(indoors:false),invalidInterior(x:.nan),
              invalidInterior(mode:"sedan"),invalidInterior(frame:0)]{
    precondition(!discoveries.observeInterior(wrong))
}
let indoorURL=root.appendingPathComponent("indoor.json")
let indoorStore=V13ProfileStore(url:indoorURL)
try indoorStore.save(discoveries)
let retained=try V13ProfileStore(url:indoorURL).load()
precondition(retained==discoveries && retained.valid)
try previousPartialProfile.write(to:indoorURL,options:.atomic)
let legacy=try V13ProfileStore(url:indoorURL).load()
precondition(legacy.indoorDiscoveries==nil && legacy.pavilionActivities==5 && legacy.valid)
var bounded=V15IndoorDiscoveryBook()
for i in 0..<V15IndoorDiscoveryBook.capacity{
    precondition(bounded.record(V15IndoorDiscovery.market("market-\(i)-0")!))
}
precondition(bounded.valid && !bounded.record(.pavilion) && bounded.marketCount==256)
let invalidBook=Data(#"{"sites":[{"kind":"market","id":"market-1-0"},{"kind":"market","id":"market-1-0"}]}"#.utf8)
let duplicate=try JSONDecoder().decode(V15IndoorDiscoveryBook.self,from:invalidBook)
precondition(!duplicate.valid)
var corrupt=discoveries;corrupt.indoorDiscoveries=duplicate
do{try indoorStore.save(corrupt);fatalError("duplicate discovery accepted")}catch{}
print("V15_INDOOR_DISCOVERY PASS: fictional identity, authored evidence, unique discoveries, 256 cap, legacy save and atomic roundtrip")
