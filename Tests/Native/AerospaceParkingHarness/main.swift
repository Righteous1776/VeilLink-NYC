import Foundation

func check(_ condition:@autoclosure ()->Bool,_ label:String){
    precondition(condition(),label)
}
func expect(_ error:V15ParkingFault,_ action:()throws->Void){
    do {try action();preconditionFailure("expected "+String(describing:error))}
    catch let actual as V15ParkingFault {check(actual==error,"unexpected error")}
    catch {preconditionFailure(String(describing:error))}
}
let revision=String(repeating:"a",count:64)
let cell=V15ParkingCell(x:12,z:12)
let secondCell=V15ParkingCell(x:13,z:12)
let a=V15ParkingSlot(id:"fictional-pad-a",parcel:"fixture-public-parcel",family:.passenger,
                      cell:cell,model:.init(x:780,y:8,z:780),access:.init(x:790,y:8,z:780),
                      refreshSeconds:30,heading:0)
let b=V15ParkingSlot(id:"fictional-pad-b",parcel:"fixture-public-parcel",family:.freighter,
                      cell:secondCell,model:.init(x:840,y:9,z:780),access:.init(x:850,y:9,z:780),
                      refreshSeconds:45,heading:0)
let catalog=V15ParkingCatalog(schema:1,worldRevision:revision,slots:[a,b])
check(catalog.valid,"valid fixture")
let decoded=try V15ParkingCatalog.decode(JSONEncoder().encode(catalog))
check(decoded==catalog,"round trip")
check(!V15ParkingCatalog(schema:1,worldRevision:revision,slots:[a,a]).valid,"duplicate slot")
check(!V15ParkingCatalog(schema:2,worldRevision:revision,slots:[a]).valid,"schema")
check(V15ParkingCell.containing(x:-0.1,z:-64.1) == .init(x:-1,z:-2),"negative cells")
check(V15ParkingCell.containing(x:.infinity,z:0)==nil,"finite coordinates")
var registry=try V15ParkingRegistry(catalog:catalog)
check(registry.display.isEmpty,"no unqualified world slots")
func world(_ epoch:UInt64,slots:Set<String>=[a.id,b.id],cells:Set<V15ParkingCell>=[cell,secondCell])->V15ParkingWorldEvidence {
    .init(revision:revision,epoch:epoch,expandedCells:cells,admittedSlots:slots)
}
expect(.unqualifiedWorld){try registry.qualify(world(1,cells:[cell]))}
try registry.qualify(world(1))
check(registry.display.count==2,"two fixed slots")
func visitor(_ frame:UInt64,_ time:Double,position:V15ParkingPoint=a.access,
             onFoot:Bool=true,outdoors:Bool=true,epoch:UInt64=1)->V15ParkingVisitor {
    .init(epoch:epoch,frame:frame,position:position,onFoot:onFoot,outdoors:outdoors,gameSeconds:time)
}
func rendered(_ id:String,_ frame:UInt64,_ generation:UInt64=1,
              epoch:UInt64=1,original:Bool=true)->V15ParkingRendered {
    .init(slotID:id,epoch:epoch,frame:frame,worldRevision:revision,originalModel:original,generation:generation)
}
check(registry.nearby(visitor(10,0)).isEmpty,"no presentation proof")
expect(.staleObservation){try registry.acceptRendered(rendered(a.id,10,original:false))}
try registry.acceptRendered(rendered(a.id,10))
check(registry.nearby(visitor(10,0)).map(\.id)==[a.id],"near one slot")
check(registry.nearby(visitor(10,0,onFoot:false)).isEmpty,"must be on foot")
check(registry.nearby(visitor(10,0,outdoors:false)).isEmpty,"must be outdoors")
check(registry.nearby(visitor(131,0)).isEmpty,"old frame")
check(registry.nearby(visitor(10,0,position:.init(x:790,y:20,z:780))).isEmpty,"separate elevation")
check(registry.nearby(visitor(10,0,position:b.access)).isEmpty,"distant slot")
let lease=try registry.claim(slotID:a.id,visitor:visitor(10,1))
check(registry.activeLease==lease,"exclusive ownership")
expect(.busy){_ = try registry.claim(slotID:b.id,visitor:visitor(11,1,position:b.access))}
try registry.rollback(lease)
check(registry.activeLease==nil && registry.display[0].generation==2,"rollback generation")
expect(.staleObservation){try registry.acceptRendered(rendered(a.id,12))}
try registry.acceptRendered(rendered(a.id,12,2))
let second=try registry.claim(slotID:a.id,visitor:visitor(13,2))
expect(.wrongOwner){try registry.returnRide(lease,gameSeconds:3)}
try registry.returnRide(second,gameSeconds:3)
check(registry.display[0].availability == .waiting(until:33),"refresh delay")
try registry.advance(gameSeconds:32.99)
check(registry.display[0].availability == .waiting(until:33),"no early refresh")
try registry.advance(gameSeconds:33)
check(registry.display[0].availability == .parked && registry.display[0].generation==3,"one fixed respawn")
try registry.advance(gameSeconds:100)
check(registry.display[0].generation==3,"no duplicate respawn")
check(registry.nearby(visitor(20,100)).isEmpty,"new instance needs render proof")
try registry.acceptRendered(rendered(a.id,21,3))
check(registry.nearby(visitor(21,100)).count==1,"new proof")
expect(.staleObservation){try registry.advance(gameSeconds:99)}
registry.invalidateWorld()
check(registry.display.isEmpty && registry.activeLease==nil,"world unload")
expect(.unqualifiedWorld){try registry.qualify(world(1))}
try registry.qualify(world(2,slots:[b.id]))
check(registry.display.map(\.id)==[b.id],"partial qualified world")
expect(.staleObservation){try registry.acceptRendered(rendered(b.id,22))}
try registry.acceptRendered(rendered(b.id,22,epoch:2))
check(registry.nearby(visitor(22,0,position:b.access,epoch:2)).count==1,"current epoch")
print("V15_AEROSPACE_PARKING PASS")
