import Foundation

let root=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
let parent=URL(fileURLWithPath:CommandLine.arguments[2],isDirectory:true)
let source=try V15StreetPilotSource(root:root,paint:true,roof:true,verify:{_,_ in true})
let old=try V15StreetPilotSource(root:parent,paint:true,verify:{_,_ in true})
let roof=try V15RoofRenderPack(root:root,region:source.region,verify:{_,_ in true})
precondition(source.region.cellCount==81 && source.region==old.region)
var poses=Set<UInt32>(),assemblies=[UInt32:V15UrbanAirBox]()
var triangles=0,memberships=0,air=0,peak=0
var charges=[V8CellID:Int]()
var fixture:V15RoofRenderCell?
for x in -4...4{for z in -4...4{
    let id=V8CellID(x:Int32(x),z:Int32(z))
    let c=try source.load(id),p=try old.load(id)
    guard let r=c.roof,let paint=c.paint,let previousPaint=p.paint else{fatalError("missing detailed layer")}
    let decoded=try roof.load(id)
    precondition(decoded.visual==r.visual && decoded.spans==r.spans && decoded.air==r.air)
    precondition(c.visual==p.visual && c.contact==p.contact && c.boxes==p.boxes)
    precondition(c.street!.visual==p.street!.visual && c.street!.solids==p.street!.solids)
    precondition(paint.visual==previousPaint.visual && paint.fragments==previousPaint.fragments)
    precondition(c.air==p.air+r.air && p.roof==nil)
    precondition(c.chargedBytes==p.chargedBytes+r.chargedBytes && c.chargedBytes<=20*1024*1024)
    for s in r.spans{poses.insert(s.sourceID)}
    for a in r.air{
        precondition(assemblies[a.box.id].map{$0==a} != false)
        assemblies[a.box.id]=a
    }
    triangles+=r.triangles;memberships+=r.spans.count;air+=r.air.count
    charges[id]=c.chargedBytes
    if fixture==nil && r.triangles>0 && !r.air.isEmpty{fixture=r}
}}
precondition(poses.count==roof.poseCount && assemblies.count==roof.assemblyCount && triangles==roof.triangleCount)
precondition(poses.count==476 && assemblies.count==378 && triangles==20356 && air==609 && memberships==724)
precondition(source.triangleCount==old.triangleCount+triangles)
var ledger=V15PilotResidency()
for z in -3...3{for i in -3...3{
    let x=(z+3)%2==0 ? i:-i
    let halo=Set(source.region.demand(x:Double(x*64+32),z:Double(z*64+32)))
    _=ledger.retain(halo)
    for id in halo where ledger.entries[id]==nil{
        precondition(ledger.request(id))
        peak=max(peak,ledger.charged)
        precondition(ledger.complete(id,bytes:charges[id]!))
    }
    precondition(ledger.ready(halo) && ledger.entries.count==9)
}}
precondition(peak<=ledger.budget)
guard let selected=fixture else{fatalError("roof negative fixture")}
let fm=FileManager.default
let tmp=fm.temporaryDirectory.appendingPathComponent("roof-negative-"+UUID().uuidString,isDirectory:true)
defer{try? fm.removeItem(at:tmp)}
for dir in ["Roof","RoofSource","Urban","Street","Paint"]{
    try fm.createDirectory(at:tmp.appendingPathComponent(dir),withIntermediateDirectories:true)
}
for path in ["Roof/roof-render.json","RoofSource/roof.json","Urban/urban.json","Street/street.json","Paint/paint.json"]{
    try fm.copyItem(at:root.appendingPathComponent(path),to:tmp.appendingPathComponent(path))
}
let path="Roof/\(selected.id.x)_\(selected.id.z).rof"
let raw=try Data(contentsOf:root.appendingPathComponent(path))
let dest=tmp.appendingPathComponent(path)
func word(_ data:inout Data,_ at:Int,_ value:UInt32){
    for i in 0..<4{data[at+i]=UInt8(truncatingIfNeeded:value>>UInt32(i*8))}
}
func reject(_ expected:V15RoofRenderPack.Invalid,_ mutation:(inout Data)->Void)throws{
    var d=raw;mutation(&d);try d.write(to:dest)
    let p=try V15RoofRenderPack(root:tmp,region:source.region,verify:{_,_ in true})
    do{_=try p.load(selected.id);fatalError("malformed roof admitted")}
    catch let e as V15RoofRenderPack.Invalid{precondition(e==expected)}
}
try reject(.digest,{$0[0]=0})
try reject(.digest,{_=$0.popLast()})
try reject(.manifest,{word(&$0,8,100)})
try reject(.vertex,{word(&$0,28,Float(65).bitPattern)})
try reject(.vertex,{word(&$0,32,Float.nan.bitPattern)})
try reject(.vertex,{word(&$0,40,Float(1).bitPattern)})
let spanStart=28+selected.triangles*48
try reject(.span,{word(&$0,spanStart,UInt32.max)})
try reject(.span,{word(&$0,spanStart+4,1)})
try reject(.span,{word(&$0,spanStart+8,0)})
let airStart=spanStart+selected.spans.count*12
try reject(.air,{word(&$0,airStart,UInt32.max)})
try reject(.air,{word(&$0,airStart+12,Float(-1).bitPattern)})
try reject(.air,{word(&$0,airStart+20,Float(1).bitPattern)})
try raw.write(to:dest)
let invalid=try V15RoofRenderPack(root:tmp,region:source.region,verify:{d,_ in !d.starts(with:Data("NYCROF01".utf8))})
do{_=try invalid.load(selected.id);fatalError("failed roof hash admitted")}
catch V15RoofRenderPack.Invalid.digest{}
let restored=try V15RoofRenderPack(root:tmp,region:source.region,verify:{_,_ in true}).load(selected.id)
precondition(restored.visual==selected.visual && restored.spans==selected.spans && restored.air==selected.air)
print("V15 detailed Swift 81 cells poses=\(poses.count) roofTriangles=\(triangles) airAssemblies=\(assemblies.count) peakHaloReservation=\(peak) unchanged ground and malformed data PASS")
