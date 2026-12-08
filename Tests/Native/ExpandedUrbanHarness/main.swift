import Foundation

struct UrbanManifest:Decodable{
    struct Row:Decodable{
        let x,z:Int32
        let sha256:String
    }
    struct Expansion:Decodable{
        let reused,rebuilt,fresh:[Row]
    }
    let districtGroups,districtComponents,visualTriangles,contactTriangles:Int
    let expansion:Expansion
}
struct StreetManifest:Decodable{
    let admittedProps,triangles,solidMemberships:Int
}
func read<T:Decodable>(_ type:T.Type,_ root:URL,_ path:String)throws->T{
    try JSONDecoder().decode(type,from:Data(contentsOf:root.appendingPathComponent(path)))
}
let root=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
let parent=URL(fileURLWithPath:CommandLine.arguments[2],isDirectory:true)
let urban=try read(UrbanManifest.self,root,"Urban/urban.json")
let street=try read(StreetManifest.self,root,"Street/street.json")
let source=try V15StreetPilotSource(root:root,verify:{_,_ in true})
let old=try V15StreetPilotSource(root:parent,verify:{_,_ in true})
let region=source.region
precondition(region.cellCount==81 && old.region.cellCount==25)
precondition(region.minMovement == -192 && region.maxMovement == 256)
let reused=Set(urban.expansion.reused.map{V8CellID(x:$0.x,z:$0.z)})
let rebuilt=Set(urban.expansion.rebuilt.map{V8CellID(x:$0.x,z:$0.z)})
let fresh=Set(urban.expansion.fresh.map{V8CellID(x:$0.x,z:$0.z)})
precondition(reused.isDisjoint(with:rebuilt) && reused.union(rebuilt).count==25)
precondition(reused.union(rebuilt).isDisjoint(with:fresh) && fresh.count==56)
var baseTriangles=0,contact=0,streetTriangles=0,solidMemberships=0
var groups=Set<Int>(),components=Set<UInt32>(),props=Set<UInt32>()
var charges=[V8CellID:Int]()
var spawn:SIMD2<Double>?
for x in -4...4{for z in -4...4{
    let id=V8CellID(x:Int32(x),z:Int32(z))
    let c=try source.load(id)
    guard let u=c.base.urban,let s=c.street else{fatalError("missing combined cell")}
    precondition(c.chargedBytes<=20*1024*1024 && c.id==id)
    if reused.contains(id){
        let previous=try old.load(id)
        precondition(c.visual==previous.visual && c.contact==previous.contact)
        precondition(u.boxes==previous.base.urban!.boxes && u.air==previous.base.urban!.air)
    }
    charges[id]=c.chargedBytes
    baseTriangles+=c.visual.count/3
    contact+=c.contact.count/3
    streetTriangles+=c.streetTriangles
    solidMemberships+=c.streetSolids
    groups.formUnion(u.groupIDs)
    components.formUnion(u.air.map{$0.box.id})
    props.formUnion(s.instances.map(\.id))
    if let start=c.spawn{spawn=start}
}}
precondition(baseTriangles==urban.visualTriangles && contact==urban.contactTriangles)
precondition(groups.count==urban.districtGroups && components.count==urban.districtComponents)
precondition(streetTriangles==street.triangles && props.count==street.admittedProps && solidMemberships==street.solidMemberships)
precondition(groups.count>=17 && components.count>=61 && props.count>=148)
precondition(charges.count==81)
var ledger=V15PilotResidency()
var peak=0,retired=0,loaded=0
// Every interior movement-cell halo, serpentine ordering. Actual decoded
// byte charges are used; no synthetic size estimates or all-world residency.
for z in -3...3{
    for i in -3...3{
        let x=(z+3)%2==0 ? i:-i
        let halo=Set(region.demand(x:Double(x*64+32),z:Double(z*64+32)))
        precondition(halo.count==9)
        retired+=ledger.retain(halo).count
        for id in halo where ledger.entries[id]==nil{
            precondition(ledger.request(id))
            peak=max(peak,ledger.charged)
            precondition(ledger.complete(id,bytes:charges[id]!))
            loaded+=1
        }
        precondition(ledger.ready(halo) && ledger.entries.count==9)
        peak=max(peak,ledger.charged)
    }
}
precondition(peak<=ledger.budget && retired>0 && loaded>=81)
precondition(spawn != nil)
do{
    _=try source.load(.init(x:5,z:0));fatalError("accepted outside expanded district")
}catch V15StreetPilotSource.Invalid.cell{}
print("V15 expanded Swift 81 cells groups=\(groups.count) components=\(components.count) props=\(props.count) base=\(baseTriangles) street=\(streetTriangles) peakCell=\(charges.values.max()!) peakHaloReservation=\(peak) loads=\(loaded) retired=\(retired) PASS")
