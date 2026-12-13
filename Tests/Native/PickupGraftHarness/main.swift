import Foundation
let args=CommandLine.arguments
precondition(args.count==3)
let root=URL(fileURLWithPath:args[1])
let report=try JSONSerialization.jsonObject(with:Data(contentsOf:root.appendingPathComponent("PICKUP_WHEEL_GRAFT.json"))) as! [String:Any]
let raw=try Data(contentsOf:root.appendingPathComponent("lod0.json"))
let geometry=try Data(contentsOf:root.appendingPathComponent("lod0.meshbin"))
func hash(_ url:URL)throws->String{
    let p=Process(),pipe=Pipe()
    p.executableURL=URL(fileURLWithPath:"/usr/bin/sha256sum")
    p.arguments=[url.path];p.standardOutput=pipe
    try p.run()
    let data=pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    precondition(p.terminationStatus==0)
    return String(String(decoding:data,as:UTF8.self).split(separator:" ")[0])
}
let ih=try hash(root.appendingPathComponent("lod0.json"))
let gh=try hash(root.appendingPathComponent("lod0.meshbin"))
precondition(ih==report["indexSHA256"] as? String && gh==report["geometrySHA256"] as? String)
let candidate=try V14IndexedVehicle.validate(indexData:raw,geometry:geometry,expectedIndexHash:ih,digest:{$0==raw ? ih:$0==geometry ? gh:""})
let manifest=try JSONDecoder().decode(V14GPUTexture.Manifest.self,from:Data(contentsOf:URL(fileURLWithPath:args[2])))
let plan=try V14VehicleDrawPlan.build(candidate:candidate,textures:manifest,budget:96*1024*1024)
let rig=try V14VehicleDrawPlan.RoadWheelRig(nodes:plan.nodes)
precondition(abs(rig.wheelbase-3.46)<1e-6)
for steering in [-0.48,0,0.48]{
    let joints=try rig.overrides(steering:steering,wheel:0.9)
    let worlds=try plan.worldMatrices(overrides:joints)
    for wheel in rig.wheels{
        precondition(zip(worlds[wheel.id]!.origin,wheel.world.origin).allSatisfy{abs($0.0-$0.1)<1e-6})
    }
}
precondition(report["runtimeAdmitted"] as? Bool == false)
print("V15_PICKUP_GRAFT_INDEXED_RIG PASS",candidate.index.triangles,"triangles",plan.residentBytes,"GPU candidate bytes; review only")
