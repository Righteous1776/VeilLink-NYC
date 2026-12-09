import Foundation

let args=CommandLine.arguments
guard args.count==3 else{fatalError("compact resource tree and expected install receipt")}
let root=URL(fileURLWithPath:args[1],isDirectory:true)
let fm=FileManager.default
let temp=fm.temporaryDirectory.appendingPathComponent("compact-install-"+UUID().uuidString,isDirectory:true)
try fm.createDirectory(at:temp,withIntermediateDirectories:true)
defer{try? fm.removeItem(at:temp)}
let hashFile=temp.appendingPathComponent("digest")
func verify(_ bytes:Data,_ expected:String)->Bool{
    do{
        try bytes.write(to:hashFile)
        let p=Process(),pipe=Pipe()
        p.executableURL=URL(fileURLWithPath:"/usr/bin/sha256sum")
        p.arguments=[hashFile.path];p.standardOutput=pipe
        try p.run()
        let out=pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus==0 && String(decoding:out,as:UTF8.self).split(separator:" ").first.map(String.init)==expected
    }catch{return false}
}
struct Install:Decodable{
    struct File:Decodable{
        let path,sha256,category:String
        let bytes:Int
    }
    let schema,status,sourceCompleteSHA256,sourceFaceSHA256,sourceFlatSHA256,sourceBudgetSHA256:String
    let sourceContactStorageSHA256,sourceObstacleSHA256:String
    let contactStorageMode:String?
    let baselineDiagnosticPayloadBytes,candidatePayloadBytes,sourceVisualPayloadOmittedBytes,rawContactPayloadOmittedBytes:Int
    let categoryBytes:[String:Int]
    let files:[File]
}
let raw=try Data(contentsOf:root.appendingPathComponent("compact-install.json"))
precondition(verify(raw,args[2]))
let install=try JSONDecoder().decode(Install.self,from:raw)
precondition(install.schema=="nyc-v15-compact-install-candidate.v1" && install.status=="candidate-not-active")
precondition(install.sourceCompleteSHA256==V15CombinedVisualBudget.completeRevision)
precondition(install.sourceFaceSHA256==V15CombinedVisualBudget.faceRevision)
precondition(install.sourceFlatSHA256==V15CombinedVisualBudget.flatRevision)
precondition(install.sourceContactStorageSHA256=="42f1d0b7483ea0e728875fbdbde7325607e018091b8aa9f99878f2f8051397dc")
precondition(install.sourceBudgetSHA256=="548a3fbc58758c6c752d49b1e5b808f81fdd430e1634357169190a6f7e6eb828")
let complete=root.appendingPathComponent("V15CompleteUrban",isDirectory:true)
let compact=root.appendingPathComponent("V15CompactUrban",isDirectory:true)
let allowedSource:Set<String>=["V15CompleteUrban/complete.json","V15CompleteUrban/Roads/curve-roads.json",
    "V15CompleteUrban/Roads/indexed.json","V15CompleteUrban/Roads/materials.json"]
var files=Set<String>(),categories=[String:Int](),size=0
for entry in install.files{
    let parts=entry.path.split(separator:"/")
    precondition(!entry.path.hasPrefix("/") && !parts.contains("..") && !parts.contains("."))
    precondition(files.insert(entry.path).inserted && entry.bytes>0)
    if entry.path.hasPrefix("V15CompleteUrban/"){precondition(allowedSource.contains(entry.path))}
    else{precondition(entry.path.hasPrefix("V15CompactUrban/"))}
    let url=root.appendingPathComponent(entry.path)
    let v=try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
    precondition(v.isRegularFile==true && v.isSymbolicLink==false && v.fileSize==entry.bytes)
    let data=try Data(contentsOf:url)
    precondition(data.count==entry.bytes && verify(data,entry.sha256))
    categories[entry.category,default:0]+=entry.bytes;size+=entry.bytes
}
let walker=fm.enumerator(at:root,includingPropertiesForKeys:[.isRegularFileKey,.isSymbolicLinkKey])!
var actual=Set<String>()
for case let url as URL in walker{
    let v=try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey])
    precondition(v.isSymbolicLink != true)
    if v.isRegularFile==true{actual.insert(String(url.path.dropFirst(root.path.count+1)))}
}
precondition(actual==files.union(["compact-install.json"]))
precondition(files.intersection(allowedSource)==allowedSource)
precondition(size==install.candidatePayloadBytes && categories==install.categoryBytes)
precondition(size<install.baselineDiagnosticPayloadBytes)
let parent=complete.appendingPathComponent("complete.json")
let face=try V15FaceRoadPack(root:compact.appendingPathComponent("FaceRoads"),complete:complete,
    expectedComplete:install.sourceCompleteSHA256,expectedCompact:install.sourceFaceSHA256,verify:verify)
let flat=try V15FlatLayerPack(root:compact.appendingPathComponent("FlatLayers"),
    completeManifest:parent,expectedRevision:install.sourceFlatSHA256,verify:verify)
let contact:V15ContactStoragePack?
if install.contactStorageMode=="derived-from-road"{
    precondition(!fm.fileExists(atPath:compact.appendingPathComponent("Contacts").path))
    contact=nil
}else{
    precondition(install.contactStorageMode==nil || install.contactStorageMode=="stored")
    contact=try V15ContactStoragePack(root:compact.appendingPathComponent("Contacts"),
        completeManifest:parent,expectedRevision:install.sourceContactStorageSHA256,verify:verify)
}
let obstacles=try V15CompactNativeObstaclePack(root:compact.appendingPathComponent("Native"),
    completeManifest:parent,expectedRevision:install.sourceObstacleSHA256,verify:verify)
let modelData=try Data(contentsOf:compact.appendingPathComponent("Budget/receipt.json"))
let budget=try V15CombinedVisualBudget(data:modelData,expectedRevision:install.sourceBudgetSHA256,verify:verify)
precondition(Set(flat.ids)==Set(obstacles.ids))
if let contact{precondition(Set(flat.ids)==Set(contact.ids))}
precondition(Set(flat.ids)==Set(budget.cells.keys))
let original=try JSONSerialization.jsonObject(with:Data(contentsOf:parent)) as! [String:Any]
let records=original["cells"] as! [[String:Any]]
let source=Dictionary(uniqueKeysWithValues:records.map{row in
    (V8CellID(x:Int32(row["x"] as! Int),z:Int32(row["z"] as! Int)),row)
})
func append(_ word:UInt32,to bytes:inout Data){
    var value=word.littleEndian
    withUnsafeBytes(of:&value){bytes.append(contentsOf:$0)}
}
var roadCount=0,contactCount=0,flatCount=0,ground=0,air=0
for id in flat.ids{
    var pages=0
    guard let derived=try face.deriveContact(id,receive:{page in
        precondition(page.triangles>0);pages+=1
    }) else{fatalError("compact road missing")}
    let road=derived.receipt
    let old=source[id]!
    precondition(road.id==id && road.pageCount==pages)
    precondition(derived.bytes.count==road.contactTriangles*36)
    precondition(verify(derived.bytes,old["contactSHA256"] as! String))
    precondition(road.sourceRoadRevision==old["roadGeometrySHA256"] as! String)
    if let contact{
        let stored=try contact.load(id)
        precondition(stored.id==id && stored.bytes==derived.bytes)
        precondition(stored.roadRevision==road.sourceRoadRevision && stored.contactRevision==road.sourceContactRevision)
    }
    let background=try flat.load(id,.context)
    let foundation=try flat.load(id,.foundation)
    let native=try obstacles.load(id,foundation:foundation)
    precondition(native.terrainRevision==old["terrainSHA256"] as! String)
    var context=Data("NYCCTX01".utf8)
    append(UInt32(bitPattern:id.x),to:&context)
    append(UInt32(bitPattern:id.z),to:&context)
    append(UInt32(background.triangles),to:&context)
    context.append(background.expand())
    precondition(verify(context,old["contextSHA256"] as! String))
    roadCount+=road.triangles;contactCount+=road.contactTriangles
    flatCount+=background.triangles+foundation.triangles
    ground+=native.ground.count;air+=native.air.count
}
precondition(roadCount==5146427 && contactCount==3250896 && flatCount==1389370)
precondition(ground==obstacles.groundMemberships && air==obstacles.airMemberships)
precondition(!fm.fileExists(atPath:complete.appendingPathComponent("Contact").path))
precondition(!fm.fileExists(atPath:complete.appendingPathComponent("Context").path))
precondition(!fm.fileExists(atPath:complete.appendingPathComponent("Foundation").path))
let first=flat.ids[0]
let foundation=try flat.load(first,.foundation)
let other=try flat.load(flat.ids[1],.foundation)
func rejects(_ body:()throws->Void){
    do{try body();fatalError("invalid compact native source admitted")}
    catch{}
}
rejects{_=try obstacles.load(first,foundation:other)}
let nativeFixture=temp.appendingPathComponent("native",isDirectory:true)
try fm.createDirectory(at:nativeFixture,withIntermediateDirectories:true)
let nativeRoot=compact.appendingPathComponent("Native")
try fm.copyItem(at:nativeRoot.appendingPathComponent("obstacles.json"),to:nativeFixture.appendingPathComponent("obstacles.json"))
let name="\(first.x)_\(first.z).obs"
let originalObstacle=try Data(contentsOf:nativeRoot.appendingPathComponent(name))
var tampered=originalObstacle;tampered[tampered.count-1]^=1
try tampered.write(to:nativeFixture.appendingPathComponent(name))
let negative=try V15CompactNativeObstaclePack(root:nativeFixture,completeManifest:parent,
    expectedRevision:install.sourceObstacleSHA256,verify:verify)
rejects{_=try negative.load(first,foundation:foundation)}
try originalObstacle.write(to:nativeFixture.appendingPathComponent(name))
let repaired=try negative.load(first,foundation:foundation)
let expected=try obstacles.load(first,foundation:foundation)
precondition(repaired.originalPayload==expected.originalPayload && repaired.ground==expected.ground && repaired.air==expected.air)
enum PageCancellation:Error{case deliberate}
var visited=0
rejects{_=try face.deriveContact(first,receive:{_ in visited+=1;throw PageCancellation.deliberate})}
precondition(visited==1)
let retry=try face.deriveContact(first)
precondition(retry != nil && verify(retry!.bytes,source[first]!["contactSHA256"] as! String))
print("V15 contact derivation exact all 81 cells; mode=\(install.contactStorageMode ?? "stored"), cancellation/retry PASS")
print("V15 standalone compact install Swift verification cells=81 files=\(files.count) road=\(roadCount) contact=\(contactCount) flat=\(flatCount) groundMemberships=\(ground) airMemberships=\(air) sourceDiagnosticBytes=\(install.baselineDiagnosticPayloadBytes) candidateBytes=\(size) raw visual and contact files absent; source SHA256 reconstruction and tamper PASS")
