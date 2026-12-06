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
