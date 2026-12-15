import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// Exercise the actual app terrain reader over the original/packed pair.
/// Every vertex and index is compared, including Float32 sign bits.
/// No fixture or transport receipt can authorize physics or live scenery.
typealias Terrain=V15RegionalTerrainPack
typealias Key=Terrain.Key
struct Manifest:Decodable{
    struct Row:Decodable{
        let x,z:Int
        let offset:UInt64
        let bytes,vertices,triangles:Int
        let sha256,sourceTileSHA256,status:String
        var key:Key{.init(x:x,z:z)}
    }
    struct Held:Decodable{let x,z:Int}
    let rows:[Row]
    let held:[Held]
    let absent:[[Int]]
    let geometryCells,inheritedCells:Int
    let summary:[String:Int]
}
struct FixturePins:Decodable{
    let manifest,verification:String
    let logicalBytes,storedBytes:Int
}
enum HarnessError:Error{case arguments,digest,extent,missing,comparison}
func check(_ value:@autoclosure ()->Bool,_ label:String){
    precondition(value(),label)
}
func reject(_ label:String,_ body:()throws->Void){
    do{try body();fatalError("accepted "+label)}catch{}
}
func verifySHA(_ data:Data,_ expected:String)->Bool{
    #if canImport(CryptoKit)
    return SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()==expected
    #else
    let p=Process(),input=Pipe(),output=Pipe()
    p.executableURL=URL(fileURLWithPath:"/usr/bin/sha256sum")
    p.standardInput=input;p.standardOutput=output
    do{
        try p.run()
        try input.fileHandleForWriting.write(contentsOf:data)
        try input.fileHandleForWriting.close()
        let d=output.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus==0 &&
            String(data:d,encoding:.utf8)?.split(separator:" ").first.map(String.init)==expected
    }catch{
        try? input.fileHandleForWriting.close()
        if p.isRunning{p.terminate();p.waitUntilExit()}
        return false
    }
    #endif
}
func same(_ a:Terrain.Cell,_ b:Terrain.Cell)->Bool{
    guard a.key==b.key,a.inherited==b.inherited,
          a.sourceTileSHA256==b.sourceTileSHA256,
          a.vertices.count==b.vertices.count,a.indices==b.indices else{return false}
    for (p,q) in zip(a.vertices,b.vertices){
        if p.x.bitPattern != q.x.bitPattern || p.y.bitPattern != q.y.bitPattern ||
            p.z.bitPattern != q.z.bitPattern{return false}
    }
    return true
}
let args=CommandLine.arguments
guard args.count==2 || args.count==3 else{throw HarnessError.arguments}
let original:URL
let candidate:URL
let manifestPin,proofPin:String
let fixture:FixturePins?
if args.count==2{
    let root=URL(fileURLWithPath:args[1],isDirectory:true)
    let p=try JSONDecoder().decode(FixturePins.self,from:Data(contentsOf:root.appendingPathComponent("pins.json")))
    fixture=p
    original=root.appendingPathComponent("raw",isDirectory:true)
    candidate=root.appendingPathComponent("candidate",isDirectory:true)
    manifestPin=p.manifest;proofPin=p.verification
}else{
    fixture=nil
    original=URL(fileURLWithPath:args[1],isDirectory:true)
    candidate=URL(fileURLWithPath:args[2],isDirectory:true)
    manifestPin="b57adcaf4f0280e29428e6ae911870b04a5cfd17df6d23ef6fe4439265cfb93d"
    proofPin="9f6f1ff343c2cae5cb1c4a7ae10b3ec54433c43c9d21d003bbe05c4611fd9199"
}
let md=try Data(contentsOf:original.appendingPathComponent("regional-mesh.json"))
let m=try JSONDecoder().decode(Manifest.self,from:md)
check(verifySHA(md,manifestPin),"external manifest pin")
let compactMD=try Data(contentsOf:candidate.appendingPathComponent("regional-mesh.json"))
check(md==compactMD,"unchanged manifest")
let budget=24*1024*1024
let a=try Terrain(root:original,expectedRevision:manifestPin,expectedVerification:proofPin,
                  budget:budget,verify:verifySHA)
let b=try Terrain(root:candidate,expectedRevision:manifestPin,expectedVerification:proofPin,
                  budget:budget,verify:verifySHA)
check(a.revision==b.revision && a.sourceRevision==b.sourceRevision,"original terrain lineage")
check(a.geometryCount==b.geometryCount && a.geometryCount==m.rows.count,"geometry census")
check(a.inheritedCount==b.inheritedCount && a.inheritedCount==110,"predecessor census")
check(a.heldCount==b.heldCount && a.heldCount==m.held.count,"held census")
check(a.absentCount==b.absentCount && a.absentCount==m.absent.count,"absent census")
check(a.logicalPayloadBytes==b.logicalPayloadBytes &&
      a.storedPayloadBytes==a.logicalPayloadBytes &&
      b.storedPayloadBytes<b.logicalPayloadBytes,"actual compact payload")
if let fixture{
    check(b.logicalPayloadBytes==fixture.logicalBytes &&
          b.storedPayloadBytes==fixture.storedBytes,"fixture stored census")
}else{
    check(a.geometryCount==2259 && a.heldCount==1 && a.absentCount==44,
          "retained actual census")
}
var seen=Set<Key>()
var vertices=0,triangles=0,inherited=0
var maxRawRequest=0,maxPackedRequest=0
var peakA=0,peakB=0
let began=ProcessInfo.processInfo.systemUptime
for row in m.rows{
    let key=row.key
    check(seen.insert(key).inserted,"no duplicate cell")
    check(a.meshDigest(key)==row.sha256 && b.meshDigest(key)==row.sha256,"cell digest pin")
    guard let rawCharge=a.requestCharge(key),let packedCharge=b.requestCharge(key),
          packedCharge==rawCharge+V15RegionalPageStorage.workspace(row.bytes),
          packedCharge<=budget else{throw HarnessError.extent}
    maxRawRequest=max(maxRawRequest,rawCharge)
    maxPackedRequest=max(maxPackedRequest,packedCharge)
    guard let left=try a.load(key) else{throw HarnessError.missing}
    #if canImport(Compression)
    guard let right=try b.load(key),same(left,right) else{throw HarnessError.comparison}
    check(right.vertices.count==row.vertices && right.triangleCount==row.triangles,"exact decoded counts")
    check(right.inherited==(row.status=="inherited"),"original predecessor flag")
    peakB=max(peakB,b.residentBytes)
    check(b.residentBytes<=budget,"compact reader bounded cache")
    #endif
    vertices+=left.vertices.count;triangles+=left.triangleCount
    if left.inherited{inherited+=1}
    peakA=max(peakA,a.residentBytes)
    check(a.residentBytes<=budget,"raw reader bounded cache")
}
check(seen.count==m.geometryCells && vertices==m.summary["vertices"] &&
      triangles==m.summary["triangles"] && inherited==110,"whole logical census")
for item in m.held{
    let key=Key(x:item.x,z:item.z)
    check(!a.contains(key) && !b.contains(key),"held cells remain unavailable")
    let left=try a.load(key),right=try b.load(key)
    check(left==nil && right==nil,"held payload cannot escape")
}
for item in m.absent{
    check(item.count==2,"absent key")
    let key=Key(x:item[0],z:item[1])
    check(!a.contains(key) && !b.contains(key),"no synthetic terrain")
    let left=try a.load(key),right=try b.load(key)
    check(left==nil && right==nil,"absent payload cannot escape")
}
a.trim();b.trim()
check(a.residentBytes==0 && b.residentBytes==0,"explicit trim")
let order=m.rows.reversed()
var replay=0
#if canImport(Compression)
for row in order{
    guard let left=try a.load(row.key),let right=try b.load(row.key),
          same(left,right) else{throw HarnessError.comparison}
    replay+=1
}
check(replay==m.rows.count,"reverse order exact replay")
a.trim();b.trim()
check(a.residentCells==0 && b.residentCells==0,"replay trim")
#else
// Linux must not mislabel Apple decoder support as qualified.
if let first=m.rows.first{
    reject("unavailable Apple compressed decoder"){
        _=try b.load(first.key)
    }
}
#endif
if let first=m.rows.max(by:{$0.bytes<$1.bytes}),
   let charge=b.requestCharge(first.key){
    let restricted=try Terrain(root:candidate,expectedRevision:manifestPin,
                              expectedVerification:proofPin,budget:charge-1,verify:verifySHA)
    reject("pre-decode budget denial"){_=try restricted.load(first.key)}
    check(restricted.residentCells==0,"denial retains no partial cell")
}
let elapsed=ProcessInfo.processInfo.systemUptime-began
#if canImport(Compression)
print("V15_TERRAIN_STORAGE_APPLE PASS cells=\(seen.count) vertices=\(vertices) triangles=\(triangles) inherited=\(inherited) reverse=\(replay) rawRequest=\(maxRawRequest) packedRequest=\(maxPackedRequest) rawCache=\(peakA) packedCache=\(peakB) seconds=\(elapsed)")
#else
print("V15_TERRAIN_STORAGE_LINUX_SCOPE PASS cells=\(seen.count) triangles=\(triangles) rawRequest=\(maxRawRequest) packedRequest=\(maxPackedRequest) rawCache=\(peakA); Apple compressed decode not certified")
#endif
