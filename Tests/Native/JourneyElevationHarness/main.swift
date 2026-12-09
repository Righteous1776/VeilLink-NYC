import Foundation

func near(_ a: Double, _ b: Double) {
    precondition(abs(a-b) < 0.00001, "\(a) != \(b)")
}

let uphill = [SIMD2<Double>(0,0), SIMD2<Double>(20,0)]
let profile = try V15JourneyElevationProfile.build(points: uphill) { $0.x * 0.125 + 20 }
precondition(profile.samples.count == 6 && profile.metrics.complete)
near(profile.metrics.horizontal, 20)
near(profile.metrics.ascent, 2.5)
near(profile.metrics.descent, 0)
near(profile.metrics.surfaceEstimate, hypot(20,2.5))
near(profile.metrics.steepestAbsoluteGrade!, 0.125)

let reverse = try V15JourneyElevationProfile.build(points: Array(uphill.reversed())) { $0.x * 0.125 + 20 }
near(reverse.metrics.descent, 2.5)
near(reverse.metrics.ascent, 0)
near(reverse.metrics.surfaceEstimate, profile.metrics.surfaceEstimate)
let missing = try V15JourneyElevationProfile.build(points: uphill) { $0.x == 8 ? nil : $0.x }
precondition(!missing.metrics.complete && missing.metrics.gaps == 2)
near(missing.metrics.covered, 12)
near(missing.metrics.ascent, 12)
let noData = try V15JourneyElevationProfile.build(points: uphill) { _ in nil }
precondition(noData.metrics.coverage == 0 && noData.metrics.steepestAbsoluteGrade == nil)
let flat = try V15JourneyElevationProfile.build(points: uphill) { _ in 0 }
precondition(flat.metrics.complete)
near(flat.metrics.surfaceEstimate, 20)
let duplicates = try V15JourneyElevationProfile.build(points: [uphill[0],uphill[0],uphill[1]]) { _ in -4 }
precondition(duplicates.samples.count == 6)
near(duplicates.samples.first!.height!, -4)

do {
    _ = try V15JourneyElevationProfile.build(points: uphill, maximumSamples: 2) { _ in 10 }
    fatalError("sample budget ignored")
} catch V15JourneyElevationProfile.Fault.sampleBudget {}
do {
    _ = try V15JourneyElevationProfile.build(points: uphill) { _ in Double.nan }
    fatalError("invalid height accepted")
} catch V15JourneyElevationProfile.Fault.invalidHeight {}
let token=V15WalkCancellation()
token.cancel()
do {
    _ = try V15JourneyElevationProfile.build(points: uphill,cancellation:token) { _ in 10 }
    fatalError("cancellation ignored")
} catch V15WalkFault.cancelled {}

let center=SIMD2<Double>(10,20)
let contact=V15TransitGround.sample(position:center,heading:0){20+$0.x*0.1-$0.y*0.2}!
near(contact.center,17)
near(contact.forwardGrade!,0.2)
near(contact.crossGrade!,0.1)
let missingContact=V15TransitGround.sample(position:center,heading:0){ $0.y==18 ? nil : 20 }
precondition(missingContact?.forwardGrade==nil && missingContact?.crossGrade==0)
precondition(V15TransitGround.sample(position:center,heading:0){ _ in nil }==nil)
precondition(V15TransitGround.sample(position:center,heading:Double.nan){ _ in 0 }==nil)
let turned=V15TransitGround.sample(position:center,heading:Double.pi/2){20+$0.x*0.1-$0.y*0.2}!
near(turned.forwardGrade!,0.1)
near(turned.crossGrade!,-0.2)

typealias Guide=V15TransitGuide
let stations:[Guide.Station]=[
    .init(lane:1,position:SIMD2(10,0)),
    .init(lane:2,position:SIMD2(90,0))
]
let guide=try Guide(legs:[[1,2],[2,1]],stations:stations){
    $0[0]==1 ? [SIMD2(10,0),SIMD2(90,0)] : [SIMD2(90,0),SIMD2(10,0)]
}
let leg=V15JourneyNetwork(guide).legs.first!
let plan=V15JourneyPlan(from:SIMD2(0,0),to:SIMD2(100,0),legs:[leg],access:10,transfers:[],exit:10)
let graph=try V15WalkGraph(rows:[[0,0,100,0,1,1],[100,0,0,0,1,0]],schema:1)
let itinerary=try V15WalkItinerary.build(journey:plan,graph:graph,avoidCrossings:false)
let result=try V15JourneyElevationReport.build(itinerary:itinerary,sourceSpacing:1){20+$0.x*0.125}
precondition(result.datum=="NAVD88" && result.rows.count==3 && result.completeProfiles==3)
precondition(result.rows.map(\.segment)==[.walk(0),.ride(0),.walk(1)])
let limited=try V15JourneyElevationReport.build(itinerary:itinerary,sourceSpacing:1,maximumSamples:4){_ in 5}
precondition(limited.totalSamples<=4 && limited.completeProfiles<3)
let gaps=try V15JourneyElevationReport.build(itinerary:itinerary,sourceSpacing:1){$0.x>40 && $0.x<60 ? nil:20}
precondition(gaps.completeProfiles==2)
print("V15 surveyed navigation elevation: uphill/downhill, holes, budget, source spacing and native contact slope PASS")
