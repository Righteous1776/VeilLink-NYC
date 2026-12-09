import Foundation
let args=CommandLine.arguments
guard args.count==4 else{fatalError("frozen root, staging receipt, staging digest")}
let root=URL(fileURLWithPath:args[1],isDirectory:true)
let stage=try Data(contentsOf:URL(fileURLWithPath:args[2]))
let fm=FileManager.default
let temp=fm.temporaryDirectory.appendingPathComponent("frozen-"+UUID().uuidString,isDirectory:true)
try fm.createDirectory(at:temp,withIntermediateDirectories:true)
defer{try? fm.removeItem(at:temp)}
let hash=temp.appendingPathComponent("hash")
func verify(_ data:Data,_ expected:String)->Bool{
    do{
        try data.write(to:hash)
        let p=Process(),pipe=Pipe()
        p.executableURL=URL(fileURLWithPath:"/usr/bin/sha256sum")
        p.arguments=[hash.path];p.standardOutput=pipe
        try p.run()
        let result=pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus==0 && String(decoding:result,as:UTF8.self).split(separator:" ").first.map(String.init)==expected
    }catch{return false}
}
let source=try V15FrozenUrbanSource(root:root,stagingData:stage,stagingRevision:args[3],verify:verify)
precondition(source.rows.count==81 && source.maximumRequest==20438352 && source.maximumHalo==86669444)
precondition(source.entropy.storedBytes==47565984)
var roads=0,contacts=0,flat=0,ground=0,air=0
var pages=0
for id in source.budget.route.flatMap({V15CombinedVisualBudget.demand($0)}).reduce(into:[V8CellID](),{a,id in if !a.contains(id){a.append(id)}}){
    var rendered=0,localPages=0
    guard let derived=try source.face.deriveContact(id,receive:{p in
        rendered+=p.triangles;localPages+=1
    }) else{fatalError("missing derived road")}
    let context=try source.flat.load(id,.context)
    let foundation=try source.flat.load(id,.foundation)
    let native=try source.native(id:id,receipt:derived.receipt,contact:derived.bytes,foundation:foundation,
        contextTriangles:context.triangles)
    let row=source.rows[id]!
    precondition(rendered==row.roadTriangles && localPages==row.roadPages)
    precondition(native.contact.count==native.contactTriangles*36 && verify(native.contact,row.contactSHA256))
    precondition(native.terrainRevision==row.terrainSHA256 && native.boxes.count==row.groundBoxes && native.air.count==row.airBoxes)
    roads+=rendered;contacts+=native.contactTriangles;pages+=localPages
    flat+=native.contextTriangles+native.foundationTriangles
    ground+=native.boxes.count;air+=native.air.count
}
precondition(roads==5146427 && contacts==3250896 && flat==1389370 && pages==359 && ground==404 && air==641)
func rejects(_ body:()throws->Void){
    do{try body();fatalError("invalid frozen source admitted")}
    catch{}
}
rejects{_=try V15FrozenUrbanSource(root:root,stagingData:stage,
    stagingRevision:String(repeating:"0",count:64),verify:verify)}
let id=source.budget.route[0]
let derived=try source.face.deriveContact(id)!
let context=try source.flat.load(id,.context)
let wrong=try source.flat.load(source.budget.route[1],.foundation)
rejects{_=try source.native(id:id,receipt:derived.receipt,contact:derived.bytes,foundation:wrong,contextTriangles:context.triangles)}
let foundation=try source.flat.load(id,.foundation)
rejects{_=try source.native(id:id,receipt:derived.receipt,contact:derived.bytes.dropLast(),foundation:foundation,contextTriangles:context.triangles)}
precondition(!fm.fileExists(atPath:root.appendingPathComponent("V15CompactUrban/Contacts").path))
precondition(!fm.fileExists(atPath:root.appendingPathComponent("V15CompleteUrban/complete.json").path))
print("V15 frozen source direct reads PASS cells=81 road=\(roads) contacts=\(contacts) flat=\(flat) pages=\(pages) ground=\(ground) air=\(air), no expanded resource tree")
