import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

let args=CommandLine.arguments
guard args.count==4 else{fatalError("complete root, contact storage root, expected revision")}
let root=URL(fileURLWithPath:args[1],isDirectory:true)
let packed=URL(fileURLWithPath:args[2],isDirectory:true)
let fm=FileManager.default
let temp=fm.temporaryDirectory.appendingPathComponent("contact-"+UUID().uuidString,isDirectory:true)
try fm.createDirectory(at:temp,withIntermediateDirectories:true)
defer{try? fm.removeItem(at:temp)}
#if canImport(CryptoKit)
let verify:((Data,String)->Bool)?=nil
#else
let hashFile=temp.appendingPathComponent("digest")
let verify:((Data,String)->Bool)?={data,digest in
    do{
        try data.write(to:hashFile)
        let p=Process(),pipe=Pipe()
        p.executableURL=URL(fileURLWithPath:"/usr/bin/sha256sum")
        p.arguments=[hashFile.path];p.standardOutput=pipe
        try p.run()
        let out=pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus==0 && String(decoding:out,as:UTF8.self).split(separator:" ").first.map(String.init)==digest
    }catch{return false}
}
#endif
let manifest=root.appendingPathComponent("complete.json")
let pack=try V15ContactStoragePack(root:packed,completeManifest:manifest,expectedRevision:args[3],verify:verify)
var triangles=0,originalBytes=0,encodedBytes=0,blocked=0
for id in pack.ids{
    let result=try pack.load(id)
    let source=try Data(contentsOf:root.appendingPathComponent("Contact/\(id.x)_\(id.z).tri"))
    precondition(result.id==id && result.bytes==source && result.triangles*36==source.count)
    triangles+=result.triangles;originalBytes+=source.count;encodedBytes+=result.encodedBytes
    if result.encodedBytes<source.count{blocked+=1}
}
precondition(pack.ids.count==81 && triangles==3250896)
precondition(originalBytes==pack.originalBytes && encodedBytes==pack.encodedBytes && encodedBytes<originalBytes)
print("V15 native contact all source cells decoded; entering negative fixtures")
func rejects(_ body:()throws->Void){
    do{try body();fatalError("invalid contact admitted")}
    catch{}
}
rejects{_=try V15ContactStoragePack(root:packed,completeManifest:manifest,expectedRevision:String(repeating:"0",count:64),verify:verify)}
let id=pack.ids.first!
let raw=try pack.load(id)
let source=raw.bytes
var invalid=source
invalid.replaceSubrange(0..<4,with:[0,0,192,127])
rejects{try V15ContactStorageCodec.validateRaw(invalid,id:id,triangles:raw.triangles)}
rejects{try V15ContactStorageCodec.validateRaw(source.dropLast(),id:id,triangles:raw.triangles)}
func append(_ value:UInt32,to data:inout Data){
    var x=value.littleEndian
    withUnsafeBytes(of:&x){data.append(contentsOf:$0)}
}
func rawFixture()->Data{
    var d=Data("NYCCTP01".utf8)
    for v in [UInt32(bitPattern:id.x),UInt32(bitPattern:id.z),1,1,4096,0,1,3,0,36,0,0]{
        append(v,to:&d)
    }
    d.append(source.prefix(36))
    return d
}
let fixture=rawFixture()
let decoded=try V15ContactStorageCodec.decode(fixture,id:id,expectedTriangles:1)
precondition(decoded.bytes==source.prefix(36) && decoded.stats.rawBlocks==1)
rejects{_=try V15ContactStorageCodec.decode(fixture.dropLast(),id:id,expectedTriangles:1)}
rejects{_=try V15ContactStorageCodec.decode(fixture+Data([0]),id:id,expectedTriangles:1)}
rejects{_=try V15ContactStorageCodec.decode(fixture,id:id,expectedTriangles:2)}
var malformed=fixture;malformed[52]=1
rejects{_=try V15ContactStorageCodec.decode(malformed,id:id,expectedTriangles:1)}
let fixtureDir=temp.appendingPathComponent("bad",isDirectory:true)
try fm.createDirectory(at:fixtureDir,withIntermediateDirectories:true)
try fm.copyItem(at:packed.appendingPathComponent("contacts.json"),to:fixtureDir.appendingPathComponent("contacts.json"))
let name="\(id.x)_\(id.z)"+(raw.encodedBytes<raw.bytes.count ? ".ctp":".tri")
let original=try Data(contentsOf:packed.appendingPathComponent(name))
var tampered=original;tampered[tampered.count-1]^=1
try tampered.write(to:fixtureDir.appendingPathComponent(name))
let bad=try V15ContactStoragePack(root:fixtureDir,completeManifest:manifest,expectedRevision:args[3],verify:verify)
rejects{_=try bad.load(id)}
try original.write(to:fixtureDir.appendingPathComponent(name))
let recovered=try bad.load(id)
precondition(recovered.bytes==raw.bytes)
print("V15 contact storage Swift exact roundtrip cells=81 triangles=\(triangles) originalBytes=\(originalBytes) encodedBytes=\(encodedBytes) blockedCells=\(blocked) rawDeflateBytes=\(pack.originalDeflateBytes) encodedDeflateBytes=\(pack.encodedDeflateBytes) corruption and recovery PASS")
