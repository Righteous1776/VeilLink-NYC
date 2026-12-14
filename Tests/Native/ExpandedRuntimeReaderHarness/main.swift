import Foundation
let args=CommandLine.arguments
guard args.count==2 else{fatalError("expanded runtime root")}
let root=URL(fileURLWithPath:args[1],isDirectory:true)
#if canImport(CryptoKit)
let verify:((Data,String)->Bool)?=nil
#else
let tmp=FileManager.default.temporaryDirectory.appendingPathComponent("v15-expanded-"+UUID().uuidString)
defer{try? FileManager.default.removeItem(at:tmp)}
let verify:((Data,String)->Bool)?={data,digest in
    do{
        try data.write(to:tmp)
        let p=Process(),pipe=Pipe()
        p.executableURL=URL(fileURLWithPath:"/usr/bin/sha256sum")
        p.arguments=[tmp.path];p.standardOutput=pipe
        try p.run()
        let raw=pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus==0 && String(decoding:raw,as:UTF8.self).split(separator:" ").first.map(String.init)==digest
    }catch{return false}
}
#endif
let source=try V15ExpandedRuntimeSource(root:root,verify:verify)
var pages=0,road=0,contact=0,context=0,foundation=0,ground=0,air=0
var held=0
for id in source.ids{
    if !source.qualified.contains(id){
        do{_ = try source.prepare(id);fatalError("held cell delivered")}
        catch V15ExpandedRuntimeSource.Fault.held{held+=1}
    }
    var local=0
    let cell=try source.prepare(id,requireOwnership:false){page in local+=1;precondition(page.bytes>0)}
    precondition(cell.road.pageCount==local && cell.id==id)
    pages+=local;road+=cell.road.triangles;contact+=cell.road.contactTriangles
    context+=cell.context.triangles;foundation+=cell.foundation.triangles
    ground+=cell.obstacles.ground.count;air+=cell.obstacles.air.count
}
precondition(source.ids.count==110 && held==10 && pages==376 && road==5249947 && contact==3336335)
precondition(context==1360465 && foundation==111844 && ground==582 && air==898)
let world=root.appendingPathComponent("World")
do{
    _=try V15FaceRoadPack(root:root.appendingPathComponent("FaceRoads"),complete:world,
        expectedComplete:source.receipt.parentSHA256,expectedCompact:source.receipt.faceSHA256,verify:verify)
    fatalError("legacy reader accepted expanded schema")
}catch V15FaceRoadPack.Invalid.manifest{}
do{
    _=try V15FlatLayerPack(root:root.appendingPathComponent("FlatLayers"),completeManifest:world.appendingPathComponent("complete.json"),
        expectedRevision:source.receipt.flatSHA256,verify:verify,expandedWorld:String(repeating:"a",count:64),expandedParent:source.receipt.parentSHA256)
    fatalError("wrong world revision accepted")
}catch V15FlatLayerPack.Invalid.manifest{}
print("EXPANDED SWIFT READER PASS cells=110 pages=\(pages) road=\(road) contact=\(contact) context=\(context) foundation=\(foundation) ground=\(ground) air=\(air) held=\(held)")
