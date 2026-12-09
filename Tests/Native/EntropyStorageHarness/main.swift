import Foundation

let args=CommandLine.arguments
guard args.count==5 else{fatalError("source tree, entropy tree, entropy SHA256, column SHA256")}
precondition(V15EntropyInflate.available,"native zlib module was not linked")
let source=URL(fileURLWithPath:args[1],isDirectory:true)
let root=URL(fileURLWithPath:args[2],isDirectory:true)
let fm=FileManager.default
let temp=fm.temporaryDirectory.appendingPathComponent("entropy-"+UUID().uuidString,isDirectory:true)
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
let pack=try V15EntropyInstallPack(root:root,expectedRevision:args[3],expectedColumnRevision:args[4],verify:verify)
var expected=Set<String>(),modes=[String:Int](),size=0
for entry in pack.entries{
    let data=try pack.read(entry.path)
    let original=try Data(contentsOf:source.appendingPathComponent(entry.path))
    precondition(data==original && data.count==entry.sourceBytes)
    precondition(expected.insert(entry.storage).inserted)
    modes[entry.mode,default:0]+=1
    size+=entry.bytes
}
precondition(pack.entries.count==612 && size==pack.storedBytes && pack.storedBytes<pack.columnBytes)
let walker=fm.enumerator(at:root,includingPropertiesForKeys:[.isRegularFileKey,.isSymbolicLinkKey])!
var actual=Set<String>()
for case let url as URL in walker{
    let r=try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey])
    precondition(r.isSymbolicLink != true)
    if r.isRegularFile==true{actual.insert(String(url.path.dropFirst(root.path.count+1)))}
}
precondition(actual==expected.union(["entropy-install.json","compact-install.json"]))
func rejects(_ body:()throws->Void){
    do{try body();fatalError("invalid entropy stream admitted")}
    catch{}
}
rejects{_=try V15EntropyInstallPack(root:root,expectedRevision:String(repeating:"0",count:64),
    expectedColumnRevision:args[4],verify:verify)}
rejects{_=try V15EntropyInstallPack(root:root,expectedRevision:args[3],
    expectedColumnRevision:String(repeating:"0",count:64),verify:verify)}
for name in ["","../compact-install.json","/tmp/secret","V15CompactUrban/../x","V15CompactUrban/missing.fcr"]{
    rejects{_=try pack.read(name)}
}
guard let compressed=pack.entries.first(where:{$0.mode.hasPrefix("zlib-")}) else{fatalError("no zlib output")}
let bytes=try Data(contentsOf:root.appendingPathComponent(compressed.storage))
let intermediate=try V15EntropyInflate.decode(bytes,expected:compressed.intermediateBytes)
precondition(verify(intermediate,compressed.intermediateSHA256))
rejects{_=try V15EntropyInflate.decode(bytes.dropLast(),expected:compressed.intermediateBytes)}
rejects{_=try V15EntropyInflate.decode(bytes+Data([0]),expected:compressed.intermediateBytes)}
rejects{_=try V15EntropyInflate.decode(bytes+bytes,expected:compressed.intermediateBytes)}
rejects{_=try V15EntropyInflate.decode(bytes,expected:compressed.intermediateBytes-1)}
rejects{_=try V15EntropyInflate.decode(bytes,expected:compressed.intermediateBytes+1)}
rejects{_=try V15EntropyInflate.decode(bytes,expected:V15EntropyInflate.maximum+1)}
var altered=bytes;altered[altered.count-1]^=1
rejects{_=try V15EntropyInflate.decode(altered,expected:compressed.intermediateBytes)}
let fixture=temp.appendingPathComponent("fixture",isDirectory:true)
try fm.createDirectory(at:fixture,withIntermediateDirectories:true)
for name in ["entropy-install.json","compact-install.json"]{
    try fm.copyItem(at:root.appendingPathComponent(name),to:fixture.appendingPathComponent(name))
}
let dst=fixture.appendingPathComponent(compressed.storage)
try fm.createDirectory(at:dst.deletingLastPathComponent(),withIntermediateDirectories:true)
try altered.write(to:dst)
let bad=try V15EntropyInstallPack(root:fixture,expectedRevision:args[3],expectedColumnRevision:args[4],verify:verify)
rejects{_=try bad.read(compressed.path)}
try bytes.write(to:dst)
let recovered=try bad.read(compressed.path),original=try pack.read(compressed.path)
precondition(recovered==original)
print("V15 entropy storage exact Swift/system-zlib files=612 sourceBytes=\(pack.sourceBytes) columnBytes=\(pack.columnBytes) storedBytes=\(pack.storedBytes) modes=\(modes) maximumIntermediate=\(pack.maximumIntermediateBytes) maximumDecoded=\(pack.maximumDecodedBytes) strict zlib bounds and corruption recovery PASS")
