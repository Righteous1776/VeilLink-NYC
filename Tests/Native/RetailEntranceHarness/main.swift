import Foundation

func check(_ value:@autoclosure ()->Bool,_ name:String){precondition(value(),name)}
let cell=V15RetailPortalCell(x:0,z:0)
let center=SIMD4<Float>(20,5,20,1),dimensions=SIMD4<Float>(12,10,10,0)
let info=SIMD4<Float>(10,0.5,0,0)
let record=V15RetailMassingRecord(center,dimensions,info)!
check(record.base==0,"source base")
for face in V15RetailFacade.allCases{
    let portal=record.portal(face,cell:cell)!
    check(portal.valid,"portal")
    check(portal.near(x:portal.approachX,z:portal.approachZ,ground:0),"front admission")
    check(!portal.near(x:portal.wallX-portal.normalX,z:portal.wallZ-portal.normalZ,ground:0),"rear rejection")
    check(!portal.near(x:portal.approachX,z:portal.approachZ,ground:2),"level mismatch")
}
let rot=V15RetailMassingRecord(center,.init(12,10,10,Float.pi/2),info)!
let rotated=rot.portal(.west,cell:cell)!
check(abs(rotated.normalZ-1)<0.001,"same shader yaw transform")
let blocked=V15RetailMassingRecord(center,dimensions,.init(10,0.5,585,0))!
check(blocked.portal(.west,cell:cell)==nil,"non-shop wall")
var index=V15RetailPortalIndex()
index.reconcile([.init(cell:cell,revision:"source-a",vertices:[center,dimensions,info])],installed:[cell])
check(index.count==4,"four source faces")
let portal=record.portal(.west,cell:cell)!
check(index.candidates(x:portal.approachX,z:portal.approachZ,ground:0,installed:[cell]).first?.id==portal.id,"nearby source portal")
check(index.candidates(x:portal.approachX,z:portal.approachZ,ground:0,installed:[]).isEmpty,"resident gate")
index.reconcile([.init(cell:cell,revision:"source-b",vertices:[center,dimensions,.init(10,0.5,585,0)])],installed:[cell])
check(index.count==0,"revision replaces old fronts")
let evidence=V15RetailEntranceEvidence(portal:portal,epoch:1,frame:3,observedAt:10)
check(evidence.fresh(now:11,epoch:1),"fresh receipt")
check(!evidence.fresh(now:12,epoch:1),"old receipt")
check(!evidence.fresh(now:11,epoch:2),"epoch isolation")
print("V15 game-assigned storefront entrance source and admission checks passed")

do{
    let cell=V15RetailPortalCell(x:0,z:0)
    let center=SIMD4<Float>(20,5,20,1),dimensions=SIMD4<Float>(12,10,10,0)
    let info=SIMD4<Float>(10,0.5,0,0)
    var index=V15RetailPortalIndex()
    index.reconcile([.init(cell:cell,revision:"discovery",vertices:[center,dimensions,info])],installed:[cell])
    let hits=index.nearby(x:20,z:20,installed:[cell],radius:20)
    precondition(hits.count==4)
    precondition(index.nearby(x:20,z:20,installed:[cell],radius:20,limit:1).count==1)
    precondition(index.nearby(x:20,z:20,installed:[],radius:20).isEmpty)
    precondition(index.nearby(x:20,z:20,installed:[cell],radius:1).isEmpty)
    precondition(index.nearby(x:.infinity,z:20,installed:[cell]).isEmpty)
    let evidence=V15RetailDiscoveryEvidence(portals:hits,epoch:2,frame:5,observedAt:10)
    precondition(evidence.valid && evidence.fresh(now:11,epoch:2))
    precondition(!evidence.fresh(now:12,epoch:2) && !evidence.fresh(now:11,epoch:3))
    let portal=hits.first{$0.facade == .north}!
    let north=V15RetailBearing(portal:portal,x:portal.approachX,z:portal.approachZ+10,heading:0)!
    precondition(abs(north.radians)<0.001 && abs(north.meters-10)<0.001)
    let east=V15RetailBearing(portal:portal,x:portal.approachX-10,z:portal.approachZ,heading:0)!
    precondition(abs(east.radians-Double.pi/2)<0.001)
    index.reconcile([],installed:[])
    precondition(index.nearby(x:20,z:20,installed:[cell]).isEmpty)
}
print("V15 nearby market discovery and bearing passed")
