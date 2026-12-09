import Foundation

guard CommandLine.arguments.count==2 else{fatalError("complete pack path required")}
let root=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
let fm=FileManager.default
func verify(_ d:Data,_ expected:String)->Bool{
    let path=fm.temporaryDirectory.appendingPathComponent("v15-digest-"+UUID().uuidString)
    defer{try? fm.removeItem(at:path)}
    do{
        try d.write(to:path)
        let p=Process(),pipe=Pipe()
        p.executableURL=URL(fileURLWithPath:"/usr/bin/sha256sum")
        p.arguments=[path.path];p.standardOutput=pipe
        try p.run()
        let result=pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus==0 && String(decoding:result,as:UTF8.self).split(separator:" ").first.map(String.init)==expected
    }catch{return false}
}
let pack=try V15CompleteUrbanPack(root:root,verify:verify)
var road=0,contact=0,context=0,foundation=0,boxes=0,air=0,ready=0,review=0
for z in Int32(-4)...4{for x in Int32(-4)...4{
    let id=V8CellID(x:x,z:z)
    guard let c=try pack.load(id) else{review+=1;continue}
    precondition(c.id==id && c.context.count==c.contextTriangles*48 && c.foundation.count==c.foundationTriangles*48)
    precondition(c.road.contact.count==c.contactTriangles*36)
    precondition(c.buildingTriangles+c.padTriangles==c.foundationTriangles)
    precondition(c.requestModelBytes>=c.residentModelBytes)
    road+=c.road.triangles;contact+=c.contactTriangles;context+=c.contextTriangles
    foundation+=c.foundationTriangles;boxes+=c.boxes.count;air+=c.air.count
}}
for z in Int32(-3)...3{for x in Int32(-3)...3{
    let id=V8CellID(x:x,z:z)
    if pack.modeledHaloReady(id){ready+=1}
    else{let denied=try pack.loadModeledHalo(id);precondition(denied==nil)}
}}
precondition(ready==pack.modeledReadyHalos && review+pack.admittedIDs.count==81)
let tmp=fm.temporaryDirectory.appendingPathComponent("v15-complete-negative-"+UUID().uuidString,isDirectory:true)
defer{try? fm.removeItem(at:tmp)}
try fm.createDirectory(at:tmp,withIntermediateDirectories:true)
for folder in ["Roads","Contact","Context","Foundation"]{
    try fm.createSymbolicLink(at:tmp.appendingPathComponent(folder),withDestinationURL:root.appendingPathComponent(folder))
}
let raw=try Data(contentsOf:root.appendingPathComponent("complete.json"))
var manifest=try JSONSerialization.jsonObject(with:raw) as! [String:Any]
func reject(_ change:(inout [String:Any])->Void)throws{
    var copy=manifest;change(&copy)
    try JSONSerialization.data(withJSONObject:copy).write(to:tmp.appendingPathComponent("complete.json"))
    do{_=try V15CompleteUrbanPack(root:tmp,verify:verify);fatalError("corrupt manifest accepted")}
    catch is V15CompleteUrbanPack.Invalid{}
}
try reject{$0["status"]="production"}
try reject{$0["roadIndexSHA256"]=String(repeating:"0",count:64)}
try reject{$0["residentBudgetBytes"]=Int.max}
try reject{
    var rows=$0["cells"] as! [[String:Any]]
    rows[1]=rows[0];$0["cells"]=rows
}
try reject{
    var rows=$0["cells"] as! [[String:Any]]
    let i=rows.firstIndex{$0["status"] as? String=="admitted"}!
    rows[i]["requestModelBytes"]=0;$0["cells"]=rows
}
try reject{
    var halos=$0["halos"] as! [[String:Any]]
    halos[0]["status"]="invalid";$0["halos"]=halos
}
print("V15 complete Swift cells=\(pack.admittedIDs.count) review=\(review) road=\(road) contact=\(contact) context=\(context) foundation=\(foundation) boxes=\(boxes) air=\(air) modeledReadyHalos=\(ready) negativeManifestChecks=6 PASS")
