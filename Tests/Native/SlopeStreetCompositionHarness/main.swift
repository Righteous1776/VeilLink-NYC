import Foundation

private struct UrbanIndex:Decodable{
    let districtGroups,districtComponents,visualTriangles,contactTriangles:Int
    struct Delta:Decodable{
        struct Row:Decodable{let x,z:Int32;let sha256:String}
        let newDistrictGroups,newDistrictComponents:Int
        let rebuilt,reused:[Row]
    }
    let incrementalGrade:Delta
}
private struct StreetIndex:Decodable{
    let admittedProps,triangles,solidMemberships:Int
}
func read<T:Decodable>(_ type:T.Type,_ path:URL)throws->T{
    try JSONDecoder().decode(type,from:Data(contentsOf:path))
}
let root=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
let prior=URL(fileURLWithPath:CommandLine.arguments[2],isDirectory:true)
let index=try read(UrbanIndex.self,root.appendingPathComponent("Urban/urban.json"))
let streetIndex=try read(StreetIndex.self,root.appendingPathComponent("Street/street.json"))
let source=try V15StreetPilotSource(root:root,verify:{_,_ in true})
let old=try V15GroundPilotSource(root:prior,urban:true,verify:{_,_ in true})
let delta=index.incrementalGrade
let reused=Set(delta.reused.map{V8CellID(x:$0.x,z:$0.z)})
let rebuilt=Set(delta.rebuilt.map{V8CellID(x:$0.x,z:$0.z)})
precondition(reused.isDisjoint(with:rebuilt) && reused.count+rebuilt.count==25)
precondition(delta.newDistrictGroups==6 && index.districtGroups==17 && delta.newDistrictComponents>0)
var baseTriangles=0,streetTriangles=0,contact=0,building=0,pads=0,solids=0,peak=0
var groups=Set<Int>(),ids=Set<UInt32>(),props=Set<UInt32>()
var spawn:SIMD2<Double>?
for x in -2...2{for z in -2...2{
    let id=V8CellID(x:Int32(x),z:Int32(z))
    let c=try source.load(id)
    guard let u=c.base.urban,let s=c.street else{fatalError("missing combined layer")}
    precondition(c.chargedBytes<=20*1024*1024 && c.id==id)
    if reused.contains(id){
        let p=try old.load(id)
        precondition(c.visual==p.visual && c.contact==p.contact)
        precondition(u.boxes==p.urban!.boxes && u.air==p.urban!.air)
    }
    baseTriangles+=c.visual.count/3
    streetTriangles+=c.streetTriangles
    contact+=c.contact.count/3
    building+=c.buildingTriangles
    pads+=c.padTriangles
    solids+=c.streetSolids
    peak=max(peak,c.chargedBytes)
    groups.formUnion(u.groupIDs)
    ids.formUnion(u.air.map{$0.box.id})
    props.formUnion(s.instances.map(\.id))
    if let p=c.spawn{spawn=p}
}}
precondition(baseTriangles==index.visualTriangles && contact==index.contactTriangles)
precondition(groups.count==index.districtGroups && ids.count==index.districtComponents)
precondition(streetTriangles==streetIndex.triangles && solids==streetIndex.solidMemberships && props.count==streetIndex.admittedProps)
precondition(building>654 && pads>5635 && streetTriangles>0)
guard let p=spawn else{fatalError("missing spawn")}
var ledger=V15PilotResidency()
let halo=Set(source.region.demand(x:p.x,z:p.y))
for id in halo{
    precondition(ledger.request(id))
    let c=try source.load(id)
    precondition(ledger.complete(id,bytes:c.chargedBytes))
}
precondition(ledger.ready(halo) && ledger.charged<=ledger.budget)
print("V15 incremental combined slope/street cells=25 reused=\(reused.count) rebuilt=\(rebuilt.count) groups=\(groups.count) components=\(ids.count) props=\(props.count) baseTriangles=\(baseTriangles) streetTriangles=\(streetTriangles) peak=\(peak) halo=\(ledger.charged) PASS")
