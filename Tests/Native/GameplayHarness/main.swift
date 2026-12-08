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
