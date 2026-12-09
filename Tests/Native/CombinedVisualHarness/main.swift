import Foundation
let args=CommandLine.arguments
guard args.count==3 else{fatalError("combined model and expected SHA256")}
let url=URL(fileURLWithPath:args[1])
let data=try Data(contentsOf:url)
let fm=FileManager.default
let folder=fm.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
try fm.createDirectory(at:folder,withIntermediateDirectories:true)
defer{try? fm.removeItem(at:folder)}
let path=folder.appendingPathComponent("input")
func verify(_ bytes:Data,_ expected:String)->Bool{
    do{
        try bytes.write(to:path)
        let p=Process(),pipe=Pipe()
        p.executableURL=URL(fileURLWithPath:"/usr/bin/sha256sum")
        p.arguments=[path.path]
        p.standardOutput=pipe
        try p.run()
        let result=pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus==0 && String(decoding:result,as:UTF8.self).split(separator:" ").first.map(String.init)==expected
    }catch{return false}
}
let budget=try V15CombinedVisualBudget(data:data,expectedRevision:args[2],verify:verify)
precondition(budget.cells.count==81 && budget.halos.count==49 && budget.route.count==49)
precondition(budget.maximumRequest==20438352)
precondition(budget.maximumHaloAnyOrder<=128*1024*1024)
precondition(budget.maximumOverlapPeak<=128*1024*1024)
for (a,b) in zip(budget.route,budget.route.dropFirst()){
    precondition(abs(a.x-b.x)+abs(a.z-b.z)==1)
}
func rejects(_ body:()throws->Void){
    do{try body();fatalError("invalid budget admitted")}
    catch{}
}
rejects{_=try V15CombinedVisualBudget(data:data,expectedRevision:String(repeating:"0",count:64),verify:verify)}
// Structural checks are independently exercised with an injected digest
// verifier; the production bundle still requires SHA256 authentication.
let original=try JSONSerialization.jsonObject(with:data) as! [String:Any]
func changed(_ update:(inout [String:Any])->Void)throws->Data{
    var value=original
    update(&value)
    return try JSONSerialization.data(withJSONObject:value)
}
func structural(_ data:Data){
    rejects{_=try V15CombinedVisualBudget(data:data,expectedRevision:args[2],verify:{_,_ in true})}
}
structural(try changed{$0["residentBudgetBytes"]=Int.max})
structural(try changed{$0["sourceFlatSHA256"]=String(repeating:"0",count:64)})
structural(try changed{root in
    var scenarios=root["scenarios"] as! [[String:Any]]
    var cells=scenarios[0]["cells"] as! [[String:Any]]
    cells[0]["requestBytes"]=1
    scenarios[0]["cells"]=cells;root["scenarios"]=scenarios
})
structural(try changed{root in
    var scenarios=root["scenarios"] as! [[String:Any]]
    var halos=scenarios[0]["halos"] as! [[String:Any]]
    halos[0]["scheduledPeakBytes"]=0
    scenarios[0]["halos"]=halos;root["scenarios"]=scenarios
})
structural(try changed{root in
    var scenarios=root["scenarios"] as! [[String:Any]]
    var edges=scenarios[0]["edges"] as! [[String:Any]]
    edges[0]["overlapWithinModel"]=false
    scenarios[0]["edges"]=edges;root["scenarios"]=scenarios
})
structural(try changed{root in
    var scenarios=root["scenarios"] as! [[String:Any]]
    var edges=scenarios[0]["edges"] as! [[String:Any]]
    edges[0]=edges[1]
    scenarios[0]["edges"]=edges;root["scenarios"]=scenarios
})
print("V15 combined Swift model replay 9 scenarios, 81 cells, 49 centers, 2808 directed transitions, route=49, maximumRequest=\(budget.maximumRequest), anyOrderPeak=\(budget.maximumHaloAnyOrder), maximumOverlapPeak=\(budget.maximumOverlapPeak), digest and structural negatives PASS")
