import Foundation
let args=CommandLine.arguments
guard args.count==2 else{fatalError("final street alignment root")}
let root=URL(fileURLWithPath:args[1],isDirectory:true)
let temp=FileManager.default.temporaryDirectory.appendingPathComponent("primary-paint-"+UUID().uuidString)
try FileManager.default.createDirectory(at:temp,withIntermediateDirectories:true)
defer{try? FileManager.default.removeItem(at:temp)}
let hashFile=temp.appendingPathComponent("hash")
func verify(_ data:Data,_ expected:String)->Bool{
    do{
        try data.write(to:hashFile)
        let p=Process(),pipe=Pipe()
        p.executableURL=URL(fileURLWithPath:"/usr/bin/sha256sum")
        p.arguments=[hashFile.path];p.standardOutput=pipe
        try p.run()
        let result=pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus==0 && String(decoding:result,as:UTF8.self).split(separator:" ").first.map(String.init)==expected
    }catch{return false}
}
let pack=try V15PaintOverlay(finalRoot:root,verify:verify)
var all=Set<UInt32>(),triangles=0,centralTriangles=0,centralBytes=0,peakRequest=0
var selected:V15PaintCell?
for x in -4...4{for z in -4...4{
    let id=V8CellID(x:Int32(x),z:Int32(z))
    let charge=try pack.requestCharge(id)
    let cell=try pack.load(id)
    precondition(cell.chargedBytes<=charge && cell.id==id)
    triangles+=cell.triangles
    peakRequest=max(peakRequest,charge)
    for mark in cell.fragments{precondition(all.insert(mark.id).inserted)}
    if abs(x)<=1 && abs(z)<=1{
        centralTriangles+=cell.triangles
        centralBytes+=cell.visual.count*MemoryLayout<SIMD4<Float>>.stride
    }
    if selected==nil && cell.triangles>0{selected=cell}
}}
precondition(triangles==99624 && all.count==3236 && pack.triangleCount==triangles)
precondition(pack.fragmentCount==all.count && centralTriangles>0)
let chosen=selected!
let again=try pack.load(chosen.id)
precondition(again.visual==chosen.visual && again.fragments==chosen.fragments)
do{
    _=try pack.load(.init(x:5,z:0));fatalError("outside region accepted")
}catch V15PaintOverlay.Invalid.manifest{}
let fm=FileManager.default
let bad=temp.appendingPathComponent("bad")
try fm.createDirectory(at:bad.appendingPathComponent("Paint"),withIntermediateDirectories:true)
for name in ["alignment.json","paint-admission.json"]{
    try fm.copyItem(at:root.appendingPathComponent(name),to:bad.appendingPathComponent(name))
}
let cellPath="Paint/\(chosen.id.x)_\(chosen.id.z).pnt"
let original=try Data(contentsOf:root.appendingPathComponent(cellPath))
let changed=bad.appendingPathComponent(cellPath)
var corrupted=original
corrupted[24] ^= 1
try corrupted.write(to:changed)
let invalid=try V15PaintOverlay(finalRoot:bad,verify:verify)
do{
    _=try invalid.load(chosen.id);fatalError("corrupt cell accepted")
}catch V15PaintOverlay.Invalid.digest{}
try original.write(to:changed)
let good=try invalid.load(chosen.id)
precondition(good.visual==chosen.visual)
// Mutate a source admission with unchanged valid geometry and reject it
// even if the structural-test verifier deliberately accepts its digest.
let receipt=bad.appendingPathComponent("paint-admission.json")
var rows=try JSONSerialization.jsonObject(with:Data(contentsOf:receipt)) as! [[String:Any]]
let first=chosen.fragments[0].id
let row=rows.firstIndex{($0["id"] as? NSNumber)?.uint32Value==first}!
let old=rows[row]["rgb"] as! NSNumber
rows[row]["rgb"]=old.uint32Value==0xe6e2d6 ? 0xe8ad22 : 0xe6e2d6
let newReceipt=try JSONSerialization.data(withJSONObject:rows)
try newReceipt.write(to:receipt)
let manifest=bad.appendingPathComponent("alignment.json")
var m=try JSONSerialization.jsonObject(with:Data(contentsOf:manifest)) as! [String:Any]
var r=m["paintReceipts"] as! [String:Any]
r["bytes"]=newReceipt.count;m["paintReceipts"]=r
try JSONSerialization.data(withJSONObject:m).write(to:manifest)
let wrongColor=try V15PaintOverlay(finalRoot:bad,verify:{_,_ in true})
do{
    _=try wrongColor.load(chosen.id);fatalError("mismatched source color accepted")
}catch V15PaintOverlay.Invalid.fragment{}
print("V15 final paint PASS cells=81 fragments=\(all.count) triangles=\(triangles) centralTriangles=\(centralTriangles) centralRawGPUBytes=\(centralBytes) maxRequest=\(peakRequest)")
