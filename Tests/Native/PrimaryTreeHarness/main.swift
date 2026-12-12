import Foundation
let root=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
let tmp=FileManager.default.temporaryDirectory.appendingPathComponent("primary-tree-"+UUID().uuidString)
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
let pack=try V15TreePack(finalRoot:root,verify:verify)
let shared=pack.takeShared()!
precondition(shared.mesh.count+shared.atlas.count==8674292 && pack.takeShared()==nil)
precondition(shared.types.count==15 && shared.mips.count==11 && pack.count==49)
var sites=Set<UInt32>(),solids=Set<UInt32>(),central=0,faces=[0,0,0]
for x in -4...4{for z in -4...4{
    let id=V8CellID(x:Int32(x),z:Int32(z))
    let cell=try pack.load(id)
    for site in cell.sites{precondition(sites.insert(site.id).inserted)}
    for solid in cell.solids{solids.insert(solid.box.id)}
    if abs(x)<=1 && abs(z)<=1{central+=cell.sites.count}
    for lod in 0...2{
        let batch=cell.batch(lod:lod)
        precondition(batch.instances.count==cell.sites.count)
        var cursor=0
        for g in batch.groups{
            precondition(g.first==cursor && shared.types.indices.contains(g.type) && g.count>0)
            cursor+=g.count
            faces[lod]+=shared.types[g.type].vertices/3*g.count
        }
        precondition(cursor==cell.sites.count)
    }
}}
precondition(sites.count==49 && sites==solids && faces==[139144,34212,5124])
precondition(central>0)
let bad=tmp.appendingPathComponent("bad")
try FileManager.default.createDirectory(at:bad,withIntermediateDirectories:true)
for name in ["trees.json","admission.json","trees-mesh.bin","trees-atlas.bin"]{
    try FileManager.default.copyItem(at:root.appendingPathComponent(name),to:bad.appendingPathComponent(name))
}
let atlas=bad.appendingPathComponent("trees-atlas.bin")
var corrupted=try Data(contentsOf:atlas)
corrupted[0] ^= 1
try corrupted.write(to:atlas)
do{_=try V15TreePack(finalRoot:bad,verify:verify);fatalError("corrupt atlas accepted")}catch V15TreePack.Invalid.digest{}
print("V15 final trees native PASS cells=81 sites=\(sites.count) solids=\(solids.count) central=\(central) lodTriangles=\(faces) sharedBytes=\(shared.mesh.count+shared.atlas.count)")
