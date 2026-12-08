import Foundation

let root=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
let pack=try V15StreetPilotPack(root:root,verify:{_,_ in true})
var triangles=0,instances=0,solidMemberships=0,peak=0
var props=[UInt32:UInt32](),solids=[UInt32:V15UrbanAirBox]()
var saved:V15StreetPilotCell?
for x in -2...2{for z in -2...2{
    let id=V8CellID(x:Int32(x),z:Int32(z))
    let c=try pack.load(id)
    precondition(c.id==id && c.chargedBytes<=8*1024*1024)
    triangles+=c.triangles;instances+=c.instances.count;solidMemberships+=c.solids.count
    peak=max(peak,c.chargedBytes)
    var cursor=0
    for r in c.instances{
        precondition(r.firstTriangle==cursor && r.triangles>0)
        cursor+=r.triangles
        precondition(props[r.id].map{$0==r.kind} != false)
        props[r.id]=r.kind
    }
    precondition(cursor==c.triangles)
    for a in c.solids{
        precondition(solids[a.box.id].map{$0==a} != false)
        solids[a.box.id]=a
    }
    if x==0 && z==0{saved=c}
}}
precondition(triangles==pack.triangleCount && props.count==pack.propCount)
precondition(solids.keys.allSatisfy{props[$0]==1 || props[$0]==2})
precondition(triangles==28514 && props.count==148 && solids.count==82 && solidMemberships==87)
let copy=try pack.load(.init(x:0,z:0))
precondition(copy.visual==saved!.visual && copy.solids==saved!.solids && copy.instances==saved!.instances)
do{
    _=try pack.load(.init(x:3,z:0));fatalError("accepted missing street tile")
}catch V15StreetPilotPack.Invalid.manifest{}
print("V15 street Swift reader triangles=\(triangles) props=\(props.count) solidMemberships=\(solidMemberships) peak=\(peak) PASS")
