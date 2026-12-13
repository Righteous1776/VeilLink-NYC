import Foundation

func check(_ value:@autoclosure ()->Bool,_ message:String){
    precondition(value(),message)
}
// Portable verifier. Apple's live loader uses CryptoKit directly.
func digest(_ data:Data)->String{
    let url=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer{try? FileManager.default.removeItem(at:url)}
    do {
        try data.write(to:url)
        let task=Process(),pipe=Pipe()
        task.executableURL=URL(fileURLWithPath:"/usr/bin/sha256sum")
        task.arguments=[url.path]
        task.standardOutput=pipe
        try task.run()
        let bytes=pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        guard task.terminationStatus==0 else{return ""}
        return String(decoding:bytes,as:UTF8.self).split(separator:" ").first.map(String.init) ?? ""
    }catch{return ""}
}
guard CommandLine.arguments.count==2 else{fatalError("pack path")}
let root=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
let models=try V15ParkingMetalPack.open(root:root,digest:digest)
check(models.count==4,"four source assets")
var triangles=0,bytes=0
for model in models{
    let plan=model.plan
    let count=(plan.opaque+plan.transparent).reduce(0){$0+$1.primitive.triangles}
    check(count==model.asset.triangles,"all original triangles in draw plan")
    check(model.fit.v.allSatisfy(\.isFinite),"finite root fit")
    triangles+=count;bytes+=plan.residentBytes+12
    print("V15_PARKING_METAL_MODEL",model.asset.id,count,
          "opaqueDraws=\(plan.opaque.count)","transparentDraws=\(plan.transparent.count)",
          "resident=\(plan.residentBytes+12)")
}
check(triangles==197470,"source triangle census")
check(bytes<=V15ParkingMetalPack.packBudget,"budget")
do{_=try V15ParkingMetalPack.read(root,path:"../asset-envelopes.json",cap:1024);fatalError("path accepted")}
catch V15ParkingMetalPack.Fault.invalid {}
do{_=try V15ParkingMetalPack.open(root:root,digest:{_ in String(repeating:"0",count:64)});fatalError("forged digest accepted")}
catch V15ParkingMetalPack.Fault.invalid {}
print("V15_PARKING_METAL_PLAN PASS models=\(models.count) triangles=\(triangles) resident=\(bytes)")
