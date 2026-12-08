import Foundation

let root=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
let parent=URL(fileURLWithPath:CommandLine.arguments[2],isDirectory:true)
let source=try V15StreetPilotSource(root:root,paint:true,verify:{_,_ in true})
let old=try V15StreetPilotSource(root:parent,verify:{_,_ in true})
let pack=try V15PaintOverlay(root:root,region:source.region,verify:{_,_ in true})
precondition(source.region.cellCount==81 && old.region==source.region)
var triangles=0,fragments=Set<UInt32>(),peak=0
var charges=[V8CellID:Int]()
var chosen:V15PaintCell?
for x in -4...4{for z in -4...4{
    let id=V8CellID(x:Int32(x),z:Int32(z))
    let a=try source.load(id),b=try old.load(id)
    guard let paint=a.paint else{fatalError("missing requested paint layer")}
    let direct=try pack.load(id)
    precondition(paint.visual==direct.visual && paint.fragments==direct.fragments)
    // No altered contact, buildings, furniture, or obstacle transforms.
    precondition(a.visual==b.visual && a.contact==b.contact)
    precondition(a.boxes==b.boxes && a.air==b.air)
    precondition(a.street!.visual==b.street!.visual && a.street!.instances==b.street!.instances)
    precondition(a.street!.solids==b.street!.solids && b.paint==nil)
    precondition(a.chargedBytes==b.chargedBytes+paint.chargedBytes && a.chargedBytes<=20*1024*1024)
    triangles+=paint.triangles
    for r in paint.fragments{precondition(fragments.insert(r.id).inserted)}
    charges[id]=a.chargedBytes
    if chosen==nil && paint.triangles>0{chosen=paint}
}}
precondition(triangles==pack.triangleCount && fragments.count==pack.fragmentCount)
precondition(triangles==49106 && fragments.count==3236)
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
guard let selected=chosen else{fatalError("empty fixture")}
let fm=FileManager.default
let temp=fm.temporaryDirectory.appendingPathComponent("paint-negative-"+UUID().uuidString,isDirectory:true)
defer{try? fm.removeItem(at:temp)}
for dir in ["Paint","Urban","Street"]{
    try fm.createDirectory(at:temp.appendingPathComponent(dir),withIntermediateDirectories:true)
}
for name in ["Paint/paint.json","Urban/urban.json","Street/street.json"]{
    try fm.copyItem(at:root.appendingPathComponent(name),to:temp.appendingPathComponent(name))
}
let name="Paint/\(selected.id.x)_\(selected.id.z).pnt"
let original=try Data(contentsOf:root.appendingPathComponent(name))
let dest=temp.appendingPathComponent(name)
func word(_ d:inout Data,_ at:Int,_ v:UInt32){
    for i in 0..<4{d[at+i]=UInt8(truncatingIfNeeded:v>>UInt32(8*i))}
}
func reject(_ expected:V15PaintOverlay.Invalid,_ change:(inout Data)->Void)throws{
    var d=original;change(&d);try d.write(to:dest)
    let p=try V15PaintOverlay(root:temp,region:source.region,verify:{_,_ in true})
    do{_=try p.load(selected.id);fatalError("accepted malformed paint")}
    catch let e as V15PaintOverlay.Invalid{precondition(e==expected)}
}
try reject(.digest,{$0[0]=0})
try reject(.digest,{_=$0.popLast()})
try reject(.manifest,{word(&$0,8,100)})
try reject(.vertex,{word(&$0,24,Float(65).bitPattern)})
try reject(.vertex,{word(&$0,28,Float.nan.bitPattern)})
try reject(.vertex,{word(&$0,36,Float(0xffffff).bitPattern)})
let offset=24+selected.triangles*48
try reject(.fragment,{word(&$0,offset+4,1)})
try reject(.fragment,{word(&$0,offset+8,0)})
try original.write(to:dest)
let bad=try V15PaintOverlay(root:temp,region:source.region,verify:{data,_ in !data.starts(with:Data("NYCPNT01".utf8))})
do{_=try bad.load(selected.id);fatalError("accepted failed hash")}
catch V15PaintOverlay.Invalid.digest{}
let recovered=try V15PaintOverlay(root:temp,region:source.region,verify:{_,_ in true}).load(selected.id)
precondition(recovered.visual==selected.visual && recovered.fragments==selected.fragments)
print("V15 paint composition 81 cells fragments=\(fragments.count) triangles=\(triangles) peakHaloReservation=\(peak) geometry/physics parity and malformed-data rejection PASS")
