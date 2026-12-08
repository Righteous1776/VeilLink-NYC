import Foundation

let root=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
let street=try V15StreetPilotSource(root:root,verify:{_,_ in true})
let urban=try V15GroundPilotSource(root:root,urban:true,verify:{_,_ in true})
var t=0,b=0,p=0,s=0,peak=0
var ledger=V15PilotResidency()
let start=V8CellID(x:0,z:0)
let demand=Set(street.region.demand(x:31,z:31))
for x in -2...2{for z in -2...2{
    let id=V8CellID(x:Int32(x),z:Int32(z))
    let c=try street.load(id),a=try urban.load(id)
    precondition(c.id==id && c.street != nil)
    precondition(c.visual==a.visual && c.contact==a.contact)
    precondition(c.buildingTriangles==a.buildingTriangles && c.padTriangles==a.padTriangles)
    precondition(c.boxes.count==(a.urban?.boxes.count ?? 0)+c.streetSolids)
    precondition(c.air.count==(a.urban?.air.count ?? 0)+c.streetSolids)
    precondition(c.chargedBytes<=20*1024*1024)
    if demand.contains(id){
        precondition(ledger.request(id))
        precondition(ledger.complete(id,bytes:c.chargedBytes))
    }
    t+=c.visual.count/3+c.streetTriangles
    b+=c.buildingTriangles;p+=c.padTriangles;s+=c.streetTriangles
    peak=max(peak,c.chargedBytes)
}}
precondition(t==street.triangleCount && b==654 && p==5635 && s==28514)
precondition(ledger.ready(demand) && ledger.resident<=ledger.budget)
let c=try street.load(start)
precondition(c.spawn==SIMD2(31,31))
print("V15 paired street/urban composition cells=25 visual=\(t) street=\(s) peakCharged=\(peak) haloCharged=\(ledger.resident) PASS")
