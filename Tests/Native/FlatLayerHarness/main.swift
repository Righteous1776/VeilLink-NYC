import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif
let args=CommandLine.arguments
guard args.count==4 else{fatalError("complete root, flat root, expected flat digest")}
let complete=URL(fileURLWithPath:args[1],isDirectory:true)
let root=URL(fileURLWithPath:args[2],isDirectory:true)
let expected=args[3]
let fm=FileManager.default
let scratch=fm.temporaryDirectory.appendingPathComponent("flat-\(UUID().uuidString)",isDirectory:true)
try fm.createDirectory(at:scratch,withIntermediateDirectories:true)
defer{try? fm.removeItem(at:scratch)}
#if canImport(CryptoKit)
let verify:((Data,String)->Bool)?=nil
#else
let digestInput=scratch.appendingPathComponent("hash")
let verify:((Data,String)->Bool)?={data,digest in
    do{
        try data.write(to:digestInput)
        let p=Process(),pipe=Pipe()
        p.executableURL=URL(fileURLWithPath:"/usr/bin/sha256sum")
        p.arguments=[digestInput.path]
        p.standardOutput=pipe
        try p.run()
        let out=pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus==0 && String(data:out,encoding:.utf8)?.split(separator:" ").first.map(String.init)==digest
    }catch{return false}
}
#endif
let parent=complete.appendingPathComponent("complete.json")
let pack=try V15FlatLayerPack(root:root,completeManifest:parent,expectedRevision:expected,verify:verify)
var context=0,foundation=0,bytes=0,rawCount=0,index16=0,index32=0
for id in pack.ids{
    for kind in [V15FlatLayer.Kind.context,.foundation]{
        let l=try pack.load(id,kind)
        let stem="\(id.x)_\(id.z)"
        let file=kind == .context ? "Context/"+stem+".ctx":"Foundation/"+stem+".fnd"
        let original=try Data(contentsOf:complete.appendingPathComponent(file))
        let offset=kind == .context ? 20:36
        precondition(l.expand()==original.subdata(in:offset..<offset+l.triangles*48))
        precondition(l.id==id && l.kind==kind)
        bytes+=l.renderBytes
        if kind == .context{context+=l.triangles}else{foundation+=l.triangles}
        switch l.mode{
        case .raw:rawCount+=1
        case .index16:index16+=1
        case .index32:index32+=1
        }
    }
}
precondition(pack.ids.count==81 && context==1301631 && foundation==87739)
precondition(bytes==pack.renderBytes && bytes<pack.originalBytes)
precondition(rawCount+index16+index32==162)
print("V15 flat all 162 original layers decoded; entering negative fixtures")
func reject(_ error:V15FlatLayerPack.Invalid,_ body:()throws->Void){
    do{try body();fatalError("tampered layer admitted")}
    catch let e as V15FlatLayerPack.Invalid{precondition(e==error,"unexpected \(e)")}
    catch{fatalError("unexpected \(error)")}
}
reject(.digest){_=try V15FlatLayerPack(root:root,completeManifest:parent,expectedRevision:String(repeating:"0",count:64),verify:verify)}
let fixture=scratch.appendingPathComponent("pack",isDirectory:true)
try fm.createDirectory(at:fixture,withIntermediateDirectories:true)
// Use regular files for the tamper fixture. Foundation fileSizeKey on
// Linux reports symlink metadata rather than the target's payload extent.
try fm.copyItem(at:root.appendingPathComponent("flat-layers.json"),to:fixture.appendingPathComponent("flat-layers.json"))
let first=pack.ids[0],name="\(first.x)_\(first.z)_context.flt"
let dst=fixture.appendingPathComponent(name)
var data=try Data(contentsOf:root.appendingPathComponent(name))
data[data.count-1]^=1
try data.write(to:dst)
let bad=try V15FlatLayerPack(root:fixture,completeManifest:parent,expectedRevision:expected,verify:verify)
reject(.digest){_=try bad.load(first,.context)}
try fm.removeItem(at:dst)
try fm.copyItem(at:root.appendingPathComponent(name),to:dst)
let recovered=try bad.load(first,.context),original=try pack.load(first,.context)
precondition(recovered.expand()==original.expand())
print("V15 flat layers actual Swift exact expansion cells=81 layers=162 context=\(context) foundation=\(foundation) originalBytes=\(pack.originalBytes) compactBytes=\(bytes) raw=\(rawCount) index16=\(index16) index32=\(index32) revision and tamper PASS")
