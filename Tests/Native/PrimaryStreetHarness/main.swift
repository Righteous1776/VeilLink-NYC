import Foundation
let root=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
let tmp=FileManager.default.temporaryDirectory.appendingPathComponent("primary-street-"+UUID().uuidString)
try FileManager.default.createDirectory(at:tmp,withIntermediateDirectories:true)
defer{try? FileManager.default.removeItem(at:tmp)}
func verify(_ data:Data,_ expected:String)->Bool{
    do{
        let file=tmp.appendingPathComponent("digest")
        try data.write(to:file)
        let p=Process(),pipe=Pipe()
        p.executableURL=URL(fileURLWithPath:"/usr/bin/sha256sum")
        p.arguments=[file.path];p.standardOutput=pipe
        try p.run();let result=pipe.fileHandleForReading.readDataToEndOfFile();p.waitUntilExit()
        return p.terminationStatus==0 && String(decoding:result,as:UTF8.self).split(separator:" ").first.map(String.init)==expected
    }catch{return false}
}
let pack=try V15StreetPilotPack(finalRoot:root,verify:verify)
var props=[UInt32:UInt32](),solids=[UInt32:V15UrbanAirBox]()
var triangles=0,instanceMemberships=0,solidMemberships=0,central=0,centralSolids=0,peak=0
var chosen:V15StreetPilotCell?
for x in -4...4{for z in -4...4{
    let id=V8CellID(x:Int32(x),z:Int32(z))
    let cell=try pack.load(id),request=try pack.requestCharge(id)
    precondition(cell.id==id && cell.chargedBytes<=request)
    triangles+=cell.triangles;instanceMemberships+=cell.instances.count;solidMemberships+=cell.solids.count
    peak=max(peak,request)
    for r in cell.instances{
        precondition(props[r.id]==nil || props[r.id]==r.kind)
        props[r.id]=r.kind
    }
    for s in cell.solids{
        precondition(solids[s.box.id]==nil || solids[s.box.id]==s)
        solids[s.box.id]=s
    }
    if abs(x)<=1 && abs(z)<=1{central+=cell.triangles;centralSolids+=cell.solids.count}
    if chosen==nil && cell.triangles>0{chosen=cell}
}}
precondition(triangles==88548 && props.count==476 && solids.count==254)
precondition(instanceMemberships==484 && solidMemberships==262 && central>0 && centralSolids>0)
precondition(solids.keys.allSatisfy{props[$0]==1 || props[$0]==2})
precondition(pack.triangleCount==triangles && pack.propCount==props.count)
let c=chosen!
let again=try pack.load(c.id)
precondition(again.visual==c.visual && again.instances==c.instances && again.solids==c.solids)
let bad=tmp.appendingPathComponent("bad")
try FileManager.default.createDirectory(at:bad.appendingPathComponent("Street"),withIntermediateDirectories:true)
try FileManager.default.copyItem(at:root.appendingPathComponent("street-mesh.json"),to:bad.appendingPathComponent("street-mesh.json"))
let name="Street/\(c.id.x)_\(c.id.z).str"
let original=try Data(contentsOf:root.appendingPathComponent(name))
var corrupt=original;corrupt[32] ^= 1
try corrupt.write(to:bad.appendingPathComponent(name))
let invalid=try V15StreetPilotPack(finalRoot:bad,verify:verify)
do{_=try invalid.load(c.id);fatalError("corrupt fixture accepted")}catch V15StreetPilotPack.Invalid.digest{}
try original.write(to:bad.appendingPathComponent(name))
let recovered=try invalid.load(c.id)
precondition(recovered.visual==c.visual)
print("V15 final street native PASS cells=81 props=\(props.count) triangles=\(triangles) solids=\(solids.count) centralTriangles=\(central) centralSolidMemberships=\(centralSolids) peakRequest=\(peak)")
