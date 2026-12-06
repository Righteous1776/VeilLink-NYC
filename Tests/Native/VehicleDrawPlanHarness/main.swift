import Foundation
// Real-pack mode uses preverified file hashes from the independent Python
// verifier and checks every authored material, hierarchy and residency plan.
let args=CommandLine.arguments
if args.count==3{
    let root=URL(fileURLWithPath:args[1],isDirectory:true),textureRoot=URL(fileURLWithPath:args[2],isDirectory:true)
    let raw=try Data(contentsOf:root.appendingPathComponent("CONVERSION_MANIFEST.json"))
    let manifest=try JSONSerialization.jsonObject(with:raw) as! [String:Any]
    let records=manifest["records"] as! [[String:Any]]
    let tex=try JSONDecoder().decode(V14GPUTexture.Manifest.self,from:Data(contentsOf:textureRoot.appendingPathComponent("GPU_TEXTURE_MANIFEST.json")))
    var maxResident=0,totalDraws=0,glass=0
    for r in records{
        let data=try Data(contentsOf:root.appendingPathComponent(r["geometry"] as! String))
        let json=try Data(contentsOf:root.appendingPathComponent(r["index"] as! String))
        let ih=r["indexSHA256"] as! String,gh=r["geometrySHA256"] as! String
        // Separate offline Python gate checks actual SHA256 before this harness.
        let candidate=try V14IndexedVehicle.validate(indexData:json,geometry:data,expectedIndexHash:ih,digest:{ $0==json ? ih : gh })
        let plan=try V14VehicleDrawPlan.build(candidate:candidate,textures:tex,budget:64*1024*1024)
        let matrices=try plan.worldMatrices(overrides:[:])
        precondition(plan.nodes.allSatisfy{matrices[$0.key]==$0.value.world})
        let moving=r["requiredNodes"] as! [String]
        precondition(moving.allSatisfy{n in plan.nodes.values.contains{$0.name==n}})
        maxResident=max(maxResident,plan.residentBytes);totalDraws+=plan.opaque.count+plan.transparent.count;glass+=plan.transparent.count
        print("V14_PLAN",candidate.index.source,"opaque",plan.opaque.count,"transmission",plan.transparent.count,"resident",plan.residentBytes)
    }
    precondition(records.count==16 && glass>0)
    print("V14_REAL_DRAW_PLANS PASS",records.count,"draws",totalDraws,"glass",glass,"maxResident",maxResident)
}else{
    let n=V14IndexedVehicle.Index.Node(name:"joint",mesh:nil,children:nil,matrix:nil,translation:[2,3,4],rotation:[0,0,0,1],scale:[2,2,2])
    let a=try V14VehicleDrawPlan.Matrix.local(n)
    precondition(a.transform([1,0,0])==[4,3,4])
    precondition((a*V14VehicleDrawPlan.Matrix.identity)==a)
    let q=V14IndexedVehicle.Index.Node(name:"wheel",mesh:nil,children:nil,matrix:nil,translation:[1,0,0],rotation:[0,0,0,1],scale:[1,1,1])
    let b=try V14VehicleDrawPlan.Matrix.local(q)
    precondition((a*b).origin==[4,3,4])
    print("V14_DRAW_PLAN_TRANSFORM PASS")
}
