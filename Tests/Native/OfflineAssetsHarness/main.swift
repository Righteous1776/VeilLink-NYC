import Foundation

func bytes(_ w:Int,_ h:Int,_ slices:Int,_ bpp:Int)->Int{
    var x=w,y=h,total=0
    while true{
        total+=x*y*bpp
        if x==1 && y==1{return total*slices}
        x=max(1,x/2);y=max(1,y/2)
    }
}
let sizes=["source-artwork.index.json":1024,"billboards.rgba":bytes(512,256,6,4),
    "plates.rgba":bytes(128,64,4,4),"stores.rgba":bytes(512,96,5,4),
    "water-wave.index.json":1024,"water-wave.rgba16f":bytes(256,256,1,8),
    "steam.index.json":1024,"steam.rgba":bytes(256,256,1,4),"steam-particles.bin":504*48]
precondition(Set(sizes.keys)==Set(V13OfflineAssets.rules.map{$0.name}))
precondition(V13OfflineAssets.issue{sizes[$0]}==nil)
for rule in V13OfflineAssets.rules{
    var bad=sizes;bad.removeValue(forKey:rule.name)
    precondition(V13OfflineAssets.issue{bad[$0]}?.hasSuffix(rule.name)==true)
    for n in [rule.minBytes-1,rule.maxBytes+1]{
        bad=sizes;bad[rule.name]=n
        precondition(V13OfflineAssets.issue{bad[$0]}?.hasSuffix(rule.name)==true)
    }
}
let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
defer{try? FileManager.default.removeItem(at:folder)}
for (name,n) in sizes{
    let url=folder.appendingPathComponent(name)
    precondition(FileManager.default.createFile(atPath:url.path,contents:nil))
    let h=try FileHandle(forWritingTo:url)
    try h.truncate(atOffset:UInt64(n));try h.close()
}
precondition(V13OfflineAssets.issue(directory:folder)==nil)
let file=folder.appendingPathComponent("steam.rgba")
try FileManager.default.removeItem(at:file)
try FileManager.default.createDirectory(at:file,withIntermediateDirectories:false)
precondition(V13OfflineAssets.issue(directory:folder)?.hasSuffix("steam.rgba")==true)
print("V13 offline assets: 9 files, 27 invalid size/missing cases and actual filesystem preflight PASS")


// Same cheap required-file gate used by the serial startup compiler.
// Survey mode retains the existing source-art requirements but does not
// require unrelated main-world payloads. No original assets are modified.
do{
    let required=V15StartupOfflineGate.worldFiles
    precondition(required.count==37 && Set(required).count==required.count)
    var full=sizes
    for name in required{full[name]=1}
    precondition(V15StartupOfflineGate.issue(surveyOnly:false,size:{full[$0]})==nil)
    precondition(V15StartupOfflineGate.issue(surveyOnly:true,size:{sizes[$0]})==nil)
    for name in required{
        var missing=full;missing.removeValue(forKey:name)
        precondition(V15StartupOfflineGate.issue(surveyOnly:false,size:{missing[$0]})?.hasSuffix(name)==true)
        missing[name]=0
        precondition(V15StartupOfflineGate.issue(surveyOnly:false,size:{missing[$0]})?.hasSuffix(name)==true)
        precondition(V15StartupOfflineGate.issue(surveyOnly:true,size:{missing[$0]})==nil)
    }
    let source=folder.appendingPathComponent("steam.rgba")
    try FileManager.default.removeItem(at:source)
    precondition(FileManager.default.createFile(atPath:source.path,contents:Data(repeating:0,count:sizes["steam.rgba"]!)))
    for name in required{
        precondition(FileManager.default.createFile(atPath:folder.appendingPathComponent(name).path,contents:Data([1])))
    }
    precondition(V15StartupOfflineGate.issue(directory:folder,surveyOnly:false)==nil)
    let absent=folder.appendingPathComponent(required[0])
    try FileManager.default.removeItem(at:absent)
    try FileManager.default.createDirectory(at:absent,withIntermediateDirectories:false)
    precondition(V15StartupOfflineGate.issue(directory:folder,surveyOnly:false)?.hasSuffix(required[0])==true)
    try FileManager.default.removeItem(at:absent)
    try FileManager.default.createSymbolicLink(at:absent,withDestinationURL:source)
    precondition(V15StartupOfflineGate.issue(directory:folder,surveyOnly:false)?.hasSuffix(required[0])==true)
    precondition(V15StartupOfflineGate.issue(directory:folder,surveyOnly:true)==nil)
    let alias=folder.appendingPathComponent("world-alias")
    try FileManager.default.createSymbolicLink(at:alias,withDestinationURL:folder)
    precondition(V15StartupOfflineGate.issue(directory:alias,surveyOnly:true)=="Offline asset root missing or invalid")
    precondition(V13OfflineAssets.issue(directory:alias)=="Offline asset root missing or invalid")
    let relocated=folder.appendingPathComponent("steam-original.rgba")
    try FileManager.default.moveItem(at:source,to:relocated)
    try FileManager.default.createSymbolicLink(at:source,withDestinationURL:relocated)
    precondition(V13OfflineAssets.issue(directory:folder)?.hasSuffix("steam.rgba")==true)
}
print("V15 startup offline preflight: 37 world files, 74 missing/empty cases, survey isolation and filesystem identity PASS")
