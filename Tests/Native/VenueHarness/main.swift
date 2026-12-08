import Foundation
func venue(_ id:String,_ x:Double=0,_ domain:String="fictional-race")->V15Venue{
    V15Venue(id:id,kind:.motorsport,domain:domain,bounds:.init(minX:x,minZ:0,maxX:x+100,maxZ:100),entranceX:x+1,entranceZ:1,assets:["track","garage"],budgetBytes:100)
}
let a=venue("race")
let r=try V15VenueRegistry([a,venue("museum",100)])
precondition(r.candidate(id:"race")==a)
precondition(r.eligible(id:"race",verifiedAssets:["track":60,"garage":40],terrainReady:true,entranceReady:true))
precondition(!r.eligible(id:"race",verifiedAssets:["track":60,"garage":41],terrainReady:true,entranceReady:true))
precondition(!r.eligible(id:"race",verifiedAssets:["track":60],terrainReady:true,entranceReady:true))
precondition(!r.eligible(id:"race",verifiedAssets:["track":60,"garage":40],terrainReady:false,entranceReady:true))
for items in [[a,a],[a,venue("overlap",50)],[venue("invalid",0,"real-world")]]{
    do{_ = try V15VenueRegistry(items);fatalError("invalid venue accepted")}catch V15VenueRegistry.Invalid.manifest{}
}
let encoded=try JSONEncoder().encode(a)
let decoded=try JSONDecoder().decode(V15Venue.self,from:encoded)
precondition(decoded==a)
print("V15 fictional venue registry, overlap, budgets and admission PASS")
