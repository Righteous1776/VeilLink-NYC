import Foundation

let root=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
let source=try V15GroundPilotSource(root:root,urban:true,verify:{_,_ in true})
var visual=0,contact=0,building=0,pads=0,peak=0
var groups=Set<Int>(),ids=Set<UInt32>(),baseIDs=Set<UInt32>()
var checked=[V8CellID:V15UrbanPilotCell]()
for x in -2...2{for z in -2...2{
    let id=V8CellID(x:Int32(x),z:Int32(z))
    let c=try source.load(id)
    guard let u=c.urban else{fatalError("urban payload absent")}
    precondition(c.background==nil && u.id==id)
    precondition(c.chargedBytes<=20*1024*1024)
    precondition(c.visual.count%3==0 && c.contact.count%3==0)
    precondition(c.contact.count<=c.visual.count)
    precondition((u.spawn != nil)==(id==V8CellID(x:0,z:0)))
    groups.formUnion(u.groupIDs)
    ids.formUnion(u.air.map{$0.box.id})
    baseIDs.formUnion(u.boxes.map{$0.id})
    visual+=u.visualTriangles;contact+=u.contact.count/3
    building+=u.buildingTriangles;pads+=u.padTriangles
    peak=max(peak,c.chargedBytes)
    // Keep only two cells for reload parity, not the entire district.
    if x==0 && (z==0 || z==1){checked[id]=u}
}}
precondition(visual==source.triangleCount && contact>0 && building>0 && pads>0)
precondition(groups.count==11 && ids.count>0 && baseIDs.isSubset(of:ids))
for (id,old) in checked{
    let next=try source.load(id).urban!
    precondition(next.visual==old.visual && next.contact==old.contact && next.boxes==old.boxes && next.air==old.air)
}
let legacy=try V15GroundPilotSource(root:root,verify:{_,_ in true})
let previous=try legacy.load(.init(x:0,z:0))
precondition(previous.urban==nil && previous.background?.triangleCount==8192)
do{
    _=try source.load(.init(x:3,z:0));fatalError("out of region accepted")
}catch V15GroundPilotSource.Invalid.cell{}
print("V15 urban Swift reader 25 cells groups=\(groups.count) components=\(ids.count) visual=\(visual) contact=\(contact) building=\(building) pad=\(pads) peakCharged=\(peak) PASS")
