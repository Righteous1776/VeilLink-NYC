import Foundation

let root=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
let source=try V15StreetPilotSource(root:root,paint:true,roof:true,trees:true,verify:{_,_ in true})
let parent=try V15StreetPilotSource(root:root,paint:true,roof:true,verify:{_,_ in true})
let pack=try V15TreePack(root:root,region:source.region,verify:{_,_ in true})
guard let shared=source.takeTreeShared(),let original=pack.takeShared() else{fatalError("missing vegetation assets")}
precondition(source.takeTreeShared()==nil && pack.takeShared()==nil)
precondition(shared.mesh==original.mesh && shared.atlas==original.atlas)
precondition(shared.mesh.count==3081888 && shared.atlas.count==5592404)
precondition(MemoryLayout<V15TreeInstance>.stride==80)
precondition(shared.types.count==15 && shared.mips.count==11)
precondition(source.region.cellCount==81)
var ids=Set<UInt32>(),solids=[UInt32:V15UrbanAirBox]()
var charges=[V8CellID:Int]()
var lodTriangles=[0,0,0]
var membership=0
for x in -4...4{for z in -4...4{
    let id=V8CellID(x:Int32(x),z:Int32(z))
    let a=try source.load(id),b=try parent.load(id),direct=try pack.load(id)
    guard let trees=a.trees else{fatalError("missing tree cell")}
    precondition(trees.sites==direct.sites && trees.solids==direct.solids)
    precondition(a.visual==b.visual && a.contact==b.contact)
    precondition(a.street!.visual==b.street!.visual && a.paint!.visual==b.paint!.visual && a.roof!.visual==b.roof!.visual)
    precondition(a.boxes==b.boxes+trees.solids.map(\.box))
    precondition(a.air==b.air+trees.solids)
    precondition(a.chargedBytes==b.chargedBytes+trees.chargedBytes && a.chargedBytes<=20*1024*1024)
    for t in trees.sites{precondition(ids.insert(t.id).inserted)}
    for s in trees.solids{
        precondition(solids[s.box.id].map{$0==s} != false)
        solids[s.box.id]=s
    }
    membership+=trees.solids.count
    for lod in 0...2{
        let batch=trees.batch(lod:lod)
        precondition(batch.instances.count==trees.sites.count)
        var first=0
        for g in batch.groups{
            precondition(first==g.first && g.count>0)
            let expected=trees.sites.filter{$0.types[lod]==g.type}.map(\.instance)
            precondition(Array(batch.instances[first..<first+g.count])==expected)
            first+=g.count
            lodTriangles[lod]+=g.count*shared.types[g.type].vertices/3
        }
        precondition(first==trees.sites.count)
    }
    charges[id]=a.chargedBytes
}}
precondition(ids.count==51 && ids==Set(solids.keys) && membership==51 && ids.count==pack.count)
precondition(lodTriangles[0]>lodTriangles[1] && lodTriangles[1]>lodTriangles[2])
var ledger=V15PilotResidency(budget:128*1024*1024-shared.chargedBytes)
var peak=0
for z in -3...3{for i in -3...3{
    let x=(z+3)%2==0 ? i:-i
    let halo=Set(source.region.demand(x:Double(x*64+32),z:Double(z*64+32)))
    _=ledger.retain(halo)
    for id in halo where ledger.entries[id]==nil{
        precondition(ledger.request(id))
        peak=max(peak,ledger.charged+shared.chargedBytes)
        precondition(ledger.complete(id,bytes:charges[id]!))
    }
    precondition(ledger.ready(halo) && ledger.entries.count==9)
}}
precondition(peak<=128*1024*1024)
// Corruption regression: mutate the manifest only in a temporary fixture;
// source assets and previous city bytes are never modified.
let fm=FileManager.default
let tmp=fm.temporaryDirectory.appendingPathComponent("tree-negative-"+UUID().uuidString,isDirectory:true)
defer{try? fm.removeItem(at:tmp)}
for folder in ["Trees","Urban","Street"]{
    try fm.createDirectory(at:tmp.appendingPathComponent(folder),withIntermediateDirectories:true)
}
for path in ["Trees/trees-mesh.bin","Trees/trees-atlas.bin","Trees/admission.json","Urban/urban.json","Street/street.json"]{
    try fm.copyItem(at:root.appendingPathComponent(path),to:tmp.appendingPathComponent(path))
}
let manifest=try Data(contentsOf:root.appendingPathComponent("Trees/trees.json"))
let url=tmp.appendingPathComponent("Trees/trees.json")
func reject(_ expected:V15TreePack.Invalid,_ mutate:(inout [String:Any])->Void)throws{
    var m=try JSONSerialization.jsonObject(with:manifest) as! [String:Any]
    mutate(&m)
    try JSONSerialization.data(withJSONObject:m).write(to:url)
    do{_=try V15TreePack(root:tmp,region:source.region,verify:{_,_ in true});fatalError("accepted invalid manifest")}
    catch let error as V15TreePack.Invalid{precondition(error==expected)}
}
try reject(.manifest,{$0["status"]="production"})
try reject(.manifest,{$0["admitted"]=0})
try reject(.extent,{
    var t=$0["types"] as! [[String:Any]]
    t[0]["offset"]=1;$0["types"]=t
})
try reject(.extent,{
    var m=$0["mips"] as! [[String:Any]]
    m[0]["width"]=512;$0["mips"]=m
})
try reject(.membership,{
    var cells=$0["cells"] as! [[String:Any]]
    let n=cells.firstIndex{!(($0["poses"] as! [Int]).isEmpty)}!
    var poses=cells[n]["poses"] as! [Int]
    poses.append(poses[0]);cells[n]["poses"]=poses;$0["cells"]=cells
})
try reject(.membership,{
    var cells=$0["cells"] as! [[String:Any]]
    let n=cells.firstIndex{!(($0["solids"] as! [Int]).isEmpty)}!
    cells[n]["solids"]=[];$0["cells"]=cells
})
try manifest.write(to:url)
do{
    _=try V15TreePack(root:tmp,region:source.region,verify:{data,_ in data.count != shared.atlas.count})
    fatalError("accepted failed atlas digest")
}catch V15TreePack.Invalid.digest{}
print("V15 vegetation composition cells=81 trees=\(ids.count) sharedCharge=\(shared.chargedBytes) LODTriangles=\(lodTriangles) rootMemberships=\(membership) peakHaloReservation=\(peak) parent parity and malformed manifests PASS")
