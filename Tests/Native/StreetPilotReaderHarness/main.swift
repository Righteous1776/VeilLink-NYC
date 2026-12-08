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

// Malformed bundle regression: copy only the selected cell and its two
// manifests. No duplicated city resources, and no production files touched.
struct StreetTestIndex:Decodable{
    struct Row:Decodable{
        let x,z:Int32
        let file:String
        let triangles,instances,solids:Int
    }
    let cells:[Row]
}
let fm=FileManager.default
let manifestURL=root.appendingPathComponent("Street/street.json")
let manifest=try Data(contentsOf:manifestURL)
let index=try JSONDecoder().decode(StreetTestIndex.self,from:manifest)
guard let selected=index.cells.first(where:{$0.triangles>0 && $0.instances>0 && $0.solids>0}) else{
    fatalError("no complete street negative-test fixture")
}
let selectedID=V8CellID(x:selected.x,z:selected.z)
let original=try Data(contentsOf:root.appendingPathComponent("Street/"+selected.file))
let temp=fm.temporaryDirectory.appendingPathComponent("nyc-v15-street-negative-"+UUID().uuidString,isDirectory:true)
defer{try? fm.removeItem(at:temp)}
try fm.createDirectory(at:temp.appendingPathComponent("Street"),withIntermediateDirectories:true)
try fm.createDirectory(at:temp.appendingPathComponent("Urban"),withIntermediateDirectories:true)
try manifest.write(to:temp.appendingPathComponent("Street/street.json"))
try fm.copyItem(at:root.appendingPathComponent("Urban/urban.json"),to:temp.appendingPathComponent("Urban/urban.json"))
let target=temp.appendingPathComponent("Street/"+selected.file)
func setWord(_ data:inout Data,_ offset:Int,_ value:UInt32){
    precondition(offset>=0 && offset<=data.count-4)
    for i in 0..<4{data[offset+i]=UInt8(truncatingIfNeeded:value>>UInt32(i*8))}
}
func reject(_ label:String,_ mutate:(inout Data)->Void,_ expected:V15StreetPilotPack.Invalid)throws{
    var changed=original
    mutate(&changed)
    try changed.write(to:target)
    let reader=try V15StreetPilotPack(root:temp,verify:{_,_ in true})
    do{
        _=try reader.load(selectedID)
        fatalError("accepted "+label)
    }catch let error as V15StreetPilotPack.Invalid{
        precondition(error==expected,"wrong rejection "+label+": "+String(describing:error))
    }
}
try reject("wrong magic",{$0[0]=0},.digest)
try reject("truncated file",{_ = $0.popLast()},.digest)
try reject("wrong cell",{setWord(&$0,8,100)},.manifest)
try reject("reserved header",{setWord(&$0,28,1)},.manifest)
try reject("oversized vertex X",{setWord(&$0,32,Float(65).bitPattern)},.geometry)
try reject("nonfinite height",{setWord(&$0,36,Float.nan.bitPattern)},.geometry)
try reject("fractional color",{setWord(&$0,44,Float(0.5).bitPattern)},.geometry)
let instanceOffset=32+selected.triangles*48
try reject("unknown kind",{setWord(&$0,instanceOffset+4,99)},.instance)
try reject("zero triangle span",{setWord(&$0,instanceOffset+8,0)},.instance)
let solidOffset=instanceOffset+selected.instances*12
try reject("negative solid width",{setWord(&$0,solidOffset+12,Float(-1).bitPattern)},.solid)
try reject("invalid solid yaw",{setWord(&$0,solidOffset+20,Float(1).bitPattern)},.solid)
try original.write(to:target)
let valid=try V15StreetPilotPack(root:temp,verify:{data,_ in !data.starts(with:Data("NYCSTR01".utf8))})
do{
    _=try valid.load(selectedID)
    fatalError("accepted rejected checksum")
}catch V15StreetPilotPack.Invalid.digest{}
let restored=try V15StreetPilotPack(root:temp,verify:{_,_ in true}).load(selectedID)
let originalCell=try pack.load(selectedID)
precondition(restored.visual==originalCell.visual)
print("V15 street malformed bundle, geometry, instance, solid and checksum rejections PASS")
