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


// Duplicate cross-cell source identities must agree in actual geometry.
do{
    let other=V15RetailPortalCell(x:1,z:0)
    var i=V15RetailPortalIndex()
    let a=V15RetailPortalSource(cell:cell,revision:"grade-a",vertices:[center,dimensions,info])
    let b=V15RetailPortalSource(cell:other,revision:"grade-b",vertices:[center,dimensions,info])
    check(i.reconcile([a,b],installed:[cell,other]),"initial generation changed")
    check(!i.reconcile([a,b],installed:[cell,other]),"same generation remains cached")
    check(i.nearby(x:20,z:20,installed:[cell,other]).count==4,"identical duplicates deduplicated")
    let shifted=V15RetailPortalSource(cell:other,revision:"grade-c",vertices:[.init(20,6,20,1),dimensions,info])
    check(i.reconcile([a,shifted],installed:[cell,other]),"changed source invalidates discovery")
    check(i.nearby(x:20,z:20,installed:[cell,other]).isEmpty,"conflicting height held")
    check(i.candidates(x:portal.approachX,z:portal.approachZ,ground:0,installed:[cell,other]).isEmpty,
          "cannot select only the matching height")
    check(i.reconcile([a],installed:[cell]),"retire conflicting source")
    check(i.nearby(x:20,z:20,installed:[cell]).count==4,"remaining source restored")
    check(i.reconcile([a,a],installed:[cell]),"duplicate cell invalidates")
    check(i.count==0,"invalid input cannot leave stale portals")
}

// Test native-owner access algorithms with deterministic sample providers.
// Test values are synthetic gameplay fixtures, not measured NYC elevations.
do{
    let p=record.portal(.west,cell:cell)!
    let a=SIMD2(p.approachX,p.approachZ)
    let normal=SIMD2(p.normalX,p.normalZ)
    let actor=a+normal*0.45
    func good(_ q:SIMD2<Double>)->V15RetailGroundSample?{
        .init(height:0.15*(q.x-a.x),datum:.surveyed,walkable:true)
    }
    let ground=good(actor)!.height
    let proof=V15RetailAccess.entry(portal:p,actor:actor,ground:ground,sample:good)
    check(proof?.datum == .surveyed && proof!.samples>10 && proof!.maximumStep<=0.18,"survey grade")
    check(V15RetailAccess.entry(portal:p,actor:actor,ground:ground+0.1,sample:good)==nil,"stale actor height")
    check(V15RetailAccess.entry(portal:p,actor:.init(p.wallX,p.wallZ),ground:0,sample:good)==nil,"wall approach")
    check(V15RetailAccess.frontage(portal:p,sample:{q in
        .init(height:0,datum:.legacy,walkable:true)
    })?.datum == .legacy,"legacy is not surveyed")
    check(V15RetailAccess.frontage(portal:p,sample:{_ in
        .init(height:1,datum:.surveyed,walkable:true)
    })==nil,"floating door")
    check(V15RetailAccess.frontage(portal:p,sample:{_ in
        .init(height:0.01,datum:.legacy,walkable:true)
    })==nil,"invalid legacy elevation")
    check(V15RetailAccess.frontage(portal:p,sample:{q in
        let d=hypot(q.x-a.x,q.y-a.y)
        return d>0.35 ? nil:good(q)
    })==nil,"no data along path")
    check(V15RetailAccess.frontage(portal:p,sample:{q in
        .init(height:0,datum:hypot(q.x-a.x,q.y-a.y)>0.35 ? .legacy:.surveyed,walkable:true)
    })==nil,"mixed grade domains")
    check(V15RetailAccess.frontage(portal:p,sample:{q in
        let d=hypot(q.x-a.x,q.y-a.y)
        return .init(height:d>0.35 ? 0.4:0,datum:.surveyed,walkable:true)
    })==nil,"step discontinuity")
    check(V15RetailAccess.frontage(portal:p,sample:{q in
        .init(height:0,datum:.surveyed,walkable:abs(q.y-a.y)<0.2)
    })==nil,"blocked side frontage")
    check(V15RetailAccess.entry(portal:p,actor:actor,ground:ground,sample:{q in
        if abs(q.x-actor.x)<0.01 && abs(q.y-actor.y)<0.01{return nil}
        return good(q)
    })==nil,"missing actor contact")
}
var accessCases=0
for yaw in stride(from:0.0,to:360.0,by:5.0){
    let rec=V15RetailMassingRecord(center,.init(12,10,10,Float(yaw * .pi/180).truncatingRemainder(dividingBy:2 * Float.pi)),info)!
    for face in V15RetailFacade.allCases{
        let p=rec.portal(face,cell:cell)!
        let a=SIMD2(p.approachX,p.approachZ),normal=SIMD2(p.normalX,p.normalZ)
        for offset in [0.0,0.2,0.4,0.6]{
            let actor=a+normal*offset
            let sampled:(SIMD2<Double>)->V15RetailGroundSample?={q in
                .init(height:0.12*(q.x-a.x)+0.08*(q.y-a.y),datum:.surveyed,walkable:true)
            }
            check(V15RetailAccess.entry(portal:p,actor:actor,ground:sampled(actor)!.height,sample:sampled) != nil,"rotated grade access")
            accessCases+=1
        }
    }
}
check(accessCases==1152,"full angle coverage")
print("V15 frontage access PASS: 1152 rotated approaches, source overlap, no-data, datum, collision and step rejection")

do{
    let exterior=V15InteriorActionStamp(epoch:9,frame:12,observedAt:10,room:nil,
        contextPortalID:nil,outdoorPortalID:portal.id,prompt:"Enter city market")
    check(exterior.valid,"qualified exterior interaction stamp")
    let request=V15InteriorActionIntent(generation:7,stamp:exterior,requestedAt:10.2,
        scope:9,portalID:portal.id,lodgingToken:nil)!
    check(request.fresh(now:10.8,scope:9,generation:7,occupied:false),"fresh queued action")
    check(!request.fresh(now:11,scope:9,generation:7,occupied:false),"expired queue")
    check(!request.fresh(now:10.1,scope:9,generation:7,occupied:false),"clock regression")
    check(!request.fresh(now:10.5,scope:10,generation:7,occupied:false),"epoch changes")
    check(!request.fresh(now:10.5,scope:9,generation:8,occupied:false),"mobility changes")
    check(!request.fresh(now:10.5,scope:9,generation:7,occupied:true),"domain changes")
    check(!request.fresh(now:.nan,scope:9,generation:7,occupied:false),"invalid current clock")
    check(request.matches(room:nil,contextPortalID:nil,prompt:"Enter city market"),"displayed exterior action")
    check(!request.matches(room:nil,contextPortalID:nil,prompt:"Enter city pavilion"),"no silent pavilion fallback")
    check(V15InteriorActionIntent(generation:7,stamp:exterior,requestedAt:10.2,
        scope:9,portalID:nil,lodgingToken:nil)==nil,"market action cannot fall back")
    check(V15InteriorActionIntent(generation:7,stamp:exterior,requestedAt:10.2,
        scope:9,portalID:"market-50-0",lodgingToken:nil)==nil,"different market rejected")
    check(V15InteriorActionIntent(generation:7,stamp:exterior,requestedAt:10.2,
        scope:9,portalID:portal.id,lodgingToken:"rest")==nil,"ambiguous action rejected")
    let inside=V15InteriorActionStamp(epoch:9,frame:13,observedAt:20,room:2,
        contextPortalID:portal.id,outdoorPortalID:nil,prompt:"Exit market")
    let leave=V15InteriorActionIntent(generation:7,stamp:inside,requestedAt:20.5,
        scope:9,portalID:nil,lodgingToken:nil)!
    check(leave.fresh(now:21.25,scope:9,generation:7,occupied:true),"inclusive receipt and queue boundary")
    check(!leave.fresh(now:21.25001,scope:9,generation:7,occupied:true),"expired original render proof")
    check(leave.matches(room:2,contextPortalID:portal.id,prompt:"Exit market"),"exact room context")
    check(!leave.matches(room:2,contextPortalID:"market-50-0",prompt:"Exit market"),"different venue")
    check(!leave.matches(room:3,contextPortalID:portal.id,prompt:"Exit market"),"different room")
    check(!leave.matches(room:2,contextPortalID:portal.id,prompt:"Return to lobby"),"different interaction")
    let lobby=V15InteriorActionStamp(epoch:9,frame:14,observedAt:22,room:0,
        contextPortalID:nil,outdoorPortalID:nil,prompt:"Guest services")
    check(V15InteriorActionIntent(generation:7,stamp:lobby,requestedAt:22,
        scope:9,portalID:nil,lodgingToken:"rest") != nil,"scoped guest interaction")
    check(V15InteriorActionIntent(generation:7,stamp:lobby,requestedAt:22,
        scope:9,portalID:nil,lodgingToken:"bad token")==nil,"malformed action identity")
    let badStamps=[
        V15InteriorActionStamp(epoch:0,frame:1,observedAt:1,room:nil,contextPortalID:nil,outdoorPortalID:nil,prompt:"Pavilion"),
        .init(epoch:1,frame:0,observedAt:1,room:nil,contextPortalID:nil,outdoorPortalID:nil,prompt:"Pavilion"),
        .init(epoch:1,frame:1,observedAt:.nan,room:nil,contextPortalID:nil,outdoorPortalID:nil,prompt:"Pavilion"),
        .init(epoch:1,frame:1,observedAt:-1,room:nil,contextPortalID:nil,outdoorPortalID:nil,prompt:"Pavilion"),
        .init(epoch:1,frame:1,observedAt:1,room:5,contextPortalID:nil,outdoorPortalID:nil,prompt:"Invalid"),
        .init(epoch:1,frame:1,observedAt:1,room:2,contextPortalID:nil,outdoorPortalID:portal.id,prompt:"Ambiguous"),
        .init(epoch:1,frame:1,observedAt:1,room:nil,contextPortalID:portal.id,outdoorPortalID:nil,prompt:"Ambiguous"),
        .init(epoch:1,frame:1,observedAt:1,room:nil,contextPortalID:nil,outdoorPortalID:nil,prompt:"")
    ]
    for stamp in badStamps{
        check(!stamp.valid,"invalid domain stamp")
        check(V15InteriorActionIntent(generation:7,stamp:stamp,requestedAt:1,
            scope:1,portalID:nil,lodgingToken:nil)==nil,"invalid stamp never queues")
    }
}
print("V15_INTERIOR_ACTION_SCOPE_FENCE PASS")
