import Foundation
let args=CommandLine.arguments
guard args.count==5 else{fatalError("source tree, column tree, manifest digest, expanded tree")}
let source=URL(fileURLWithPath:args[1],isDirectory:true)
let root=URL(fileURLWithPath:args[2],isDirectory:true)
let expanded=URL(fileURLWithPath:args[4],isDirectory:true)
let fm=FileManager.default
let temp=fm.temporaryDirectory.appendingPathComponent("column-"+UUID().uuidString,isDirectory:true)
try fm.createDirectory(at:temp,withIntermediateDirectories:true)
defer{try? fm.removeItem(at:temp)}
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
let pack=try V15ColumnInstallPack(root:root,expectedRevision:args[3],verify:verify)
precondition(pack.files.count==612 && pack.storedBytes<pack.sourceBytes)
precondition(!fm.fileExists(atPath:expanded.path))
try fm.createDirectory(at:expanded,withIntermediateDirectories:true)
try pack.sourceManifest.write(to:expanded.appendingPathComponent("compact-install.json"))
var actual=Set<String>(),total=0,packedCount=0
for entry in pack.files{
    let decoded=try pack.read(entry.path)
    let original=try Data(contentsOf:source.appendingPathComponent(entry.path))
    precondition(decoded==original)
    let target=expanded.appendingPathComponent(entry.path)
    try fm.createDirectory(at:target.deletingLastPathComponent(),withIntermediateDirectories:true)
    try decoded.write(to:target)
    actual.insert(entry.storage);total+=entry.bytes
    if entry.mode=="column"{packedCount+=1}
}
let walker=fm.enumerator(at:root,includingPropertiesForKeys:[.isRegularFileKey,.isSymbolicLinkKey])!
var seen=Set<String>()
for case let url as URL in walker{
    let v=try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey])
    precondition(v.isSymbolicLink != true)
    if v.isRegularFile==true{seen.insert(String(url.path.dropFirst(root.path.count+1)))}
}
precondition(seen==actual.union(["column-install.json","compact-install.json"]))
precondition(total==pack.storedBytes && packedCount>0)
func rejects(_ body:()throws->Void){
    do{try body();fatalError("invalid storage admitted")}
    catch{}
}
rejects{_=try V15ColumnInstallPack(root:root,expectedRevision:String(repeating:"0",count:64),verify:verify)}
for name in ["","../compact-install.json","/tmp/secret","V15CompactUrban/../x","V15CompactUrban//x","V15CompactUrban/.","V15CompactUrban/nonexistent.fcr"]{
    rejects{_=try pack.read(name)}
}
let first=pack.files.first(where:{$0.mode=="column"})!
let payload=try Data(contentsOf:root.appendingPathComponent(first.storage))
let original=try Data(contentsOf:source.appendingPathComponent(first.path))
let decoded=try V15ColumnStorageCodec.decode(payload)
precondition(decoded==original)
rejects{_=try V15ColumnStorageCodec.decode(payload.dropLast())}
rejects{_=try V15ColumnStorageCodec.decode(payload+Data([0]))}
for offset in [8,12,16,20,24,28,32,36,72,76,80,84]{
    var corrupted=payload
    corrupted.replaceSubrange(offset..<offset+4,with:[255,255,255,255])
    rejects{_=try V15ColumnStorageCodec.decode(corrupted)}
}
let fixture=temp.appendingPathComponent("pack",isDirectory:true)
try fm.createDirectory(at:fixture,withIntermediateDirectories:true)
for name in ["column-install.json","compact-install.json"]{
    try fm.copyItem(at:root.appendingPathComponent(name),to:fixture.appendingPathComponent(name))
}
let dst=fixture.appendingPathComponent(first.storage)
try fm.createDirectory(at:dst.deletingLastPathComponent(),withIntermediateDirectories:true)
var corrupt=payload;corrupt[corrupt.count-1]^=1
try corrupt.write(to:dst)
let bad=try V15ColumnInstallPack(root:fixture,expectedRevision:args[3],verify:verify)
rejects{_=try bad.read(first.path)}
try payload.write(to:dst)
let recovered=try bad.read(first.path)
precondition(recovered==original)
print("V15 column storage Swift exact all files=612 columnFiles=\(packedCount) sourceBytes=\(pack.sourceBytes) storedBytes=\(pack.storedBytes) sourceDeflateBytes=\(pack.sourceDeflateBytes) storedDeflateBytes=\(pack.storedDeflateBytes) maximumDecodedFileBytes=\(pack.maximumDecodedFileBytes) corruption and recovery PASS")
