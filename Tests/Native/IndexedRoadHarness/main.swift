import Foundation

let root=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
let original=URL(fileURLWithPath:CommandLine.arguments[2],isDirectory:true)
let manifest=original.appendingPathComponent("curve-roads.json")
let pack=try V15IndexedRoadPack(directory:root,parentManifest:manifest,verify:{_,_ in true})
let source=try JSONSerialization.jsonObject(with:Data(contentsOf:manifest)) as! [String:Any]
let rows=source["cells"] as! [[String:Any]]
let fm=FileManager.default
var cells=0,triangles=0,vertices=0,contact=0,compact=0,old=0
var charges=[V8CellID:Int]()
var fixture:(V8CellID,String)?
var avoidedContactBytes=0,avoidedWorldBytes=0
for row in rows{
    let id=V8CellID(x:Int32(row["x"] as! Int),z:Int32(row["z"] as! Int))
    let c=try pack.load(id),render=try pack.loadRenderOnly(id)
    if row["status"] as! String=="review"{precondition(c==nil && render==nil);continue}
    guard let c,let render else{fatalError("missing admitted cell")}
    precondition(render.contact.isEmpty && render.contactTriangles==c.contactTriangles && render.revision==c.revision && render.triangles==c.triangles && render.pages.count==c.pages.count)
    avoidedContactBytes+=c.contact.count
    avoidedWorldBytes+=c.triangles*36-(c.pages.map{$0.triangles*36}.max() ?? 0)
    for (a,b) in zip(c.pages,render.pages){
        precondition(a.positions==b.positions && a.attributes==b.attributes && a.indices==b.indices && a.materials==b.materials)
    }
    let pages=row["pages"] as! [[String:Any]]
    precondition(c.pages.count==pages.count && c.triangles==row["triangles"] as! Int)
    var world=Data(),expectedContact=Data(),first=0
    let all=try Data(contentsOf:original.appendingPathComponent("\(id.x)_\(id.z).tri"))
    for (i,p) in c.pages.enumerated(){
        let stem=pages[i]["stem"] as! String
        let expanded=p.expand()
        let g=try Data(contentsOf:original.appendingPathComponent(stem+".metal"))
        let a=try Data(contentsOf:original.appendingPathComponent(stem+".uvn"))
        let m=try Data(contentsOf:original.appendingPathComponent(stem+".mat"))
        precondition(expanded.positions==g && expanded.attributes==a && p.materials==m)
        for t in 0..<p.triangles{
            let material=Int(UInt16(m[t*2])|UInt16(m[t*2+1])<<8)
            if pack.materialTable[material].family != "curb"{
                let at=(first+t)*36
                expectedContact.append(all[at..<at+36])
            }
        }
        first+=p.triangles
        vertices+=p.vertices;compact+=p.bytes;old+=g.count+a.count+m.count
        if fixture==nil{fixture=(id,stem+".idx")}
    }
    precondition(first==c.triangles && c.contact==expectedContact)
    cells+=1;triangles+=c.triangles;contact+=c.contactTriangles;charges[id]=c.charge
}
precondition(cells==pack.cellCount && triangles==pack.triangleCount && compact<old)
let region=V15PilotRegion(minCell:-4,maxCell:4,minMovement:-192,maxMovement:256)!
var admittedHalos=0,heldHalos=0,peak=0
for x in -3...3{for z in -3...3{
    let ids=region.demand(x:Double(x*64+32),z:Double(z*64+32))
    var ledger=V15PilotResidency()
    var ok=ids.count==9
    for id in ids{
        guard let bytes=charges[id],ledger.request(id) else{ok=false;break}
        peak=max(peak,ledger.charged)
        guard ledger.complete(id,bytes:bytes) else{ok=false;break}
    }
    if ok && ledger.ready(Set(ids)){admittedHalos+=1}else{heldHalos+=1}
}}
guard let (id,file)=fixture else{fatalError("missing negative fixture")}
let tmp=fm.temporaryDirectory.appendingPathComponent("indexed-negative-"+UUID().uuidString,isDirectory:true)
defer{try? fm.removeItem(at:tmp)}
try fm.createDirectory(at:tmp,withIntermediateDirectories:true)
for name in ["indexed.json","materials.json",file]{
    try fm.copyItem(at:root.appendingPathComponent(name),to:tmp.appendingPathComponent(name))
}
let raw=try Data(contentsOf:root.appendingPathComponent(file))
let target=tmp.appendingPathComponent(file)
func reject(_ expected:V15IndexedRoadPack.Invalid,_ mutate:(inout Data)->Void)throws{
    var d=raw;mutate(&d);try d.write(to:target)
    let p=try V15IndexedRoadPack(directory:tmp,parentManifest:manifest,verify:{_,_ in true})
    do{_=try p.load(id);fatalError("bad page admitted")}
    catch let e as V15IndexedRoadPack.Invalid{precondition(e==expected)}
}
try reject(.digest,{$0[0]=0})
try reject(.digest,{_=$0.popLast()})
try reject(.vertex,{
    let n=Float.nan.bitPattern
    for j in 0..<4{$0[32+j]=UInt8(truncatingIfNeeded:n>>UInt32(j*8))}
})
let count=Int(UInt32(raw[24])|UInt32(raw[25])<<8|UInt32(raw[26])<<16|UInt32(raw[27])<<24)
try reject(.index,{$0[32+count*28]=255;$0[33+count*28]=255})
print("V15 split render read avoidedContactBytes=\(avoidedContactBytes) aggregateAppleWorldBufferReduction=\(avoidedWorldBytes) exact page parity PASS")
print("V15 indexed Swift cells=\(cells) triangles=\(triangles) vertices=\(vertices) contacts=\(contact) rawRenderBytes=\(old) indexedBytes=\(compact) completeBudgetHalos=\(admittedHalos) heldHalos=\(heldHalos) peakReservation=\(peak) exact roundtrip PASS")
