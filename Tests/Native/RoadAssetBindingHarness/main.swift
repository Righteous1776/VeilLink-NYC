import Foundation
typealias Binding=V15RoadAssetBinding
struct Manifest:Decodable {
    struct Record:Decodable {
        let id,sourceSHA256,index,geometry,indexSHA256,geometrySHA256:String
        let lod,triangles:Int
    }
    let records:[Record]
}
struct Result:Codable{
    let id:String
    let lod,triangles:Int
    let sourceSHA256:String
    let measurement:Binding.Measurement
    let fit:Binding.Fit
    let materialPlan:String
    let fittedWheels:[Binding.Point]
    let readyForProduction:Bool
}
func digest(_ url:URL)throws->String {
    let proc=Process()
    proc.executableURL=URL(fileURLWithPath:"/usr/bin/sha256sum")
    proc.arguments=[url.path]
    let pipe=Pipe()
    proc.standardOutput=pipe
    try proc.run()
    let output=pipe.fileHandleForReading.readDataToEndOfFile()
    proc.waitUntilExit()
    guard proc.terminationStatus==0,
          let hash=String(data:output,encoding:.utf8)?.split(separator:" ").first else{
        throw Binding.Fault.invalid("sha256sum")
    }
    return String(hash)
}
let args=CommandLine.arguments
let root=URL(fileURLWithPath:args[1],isDirectory:true)
let profiles=try JSONDecoder().decode([Binding.Profile].self,from:Data(contentsOf:URL(fileURLWithPath:args[2])))
precondition(profiles.count==6 && profiles.allSatisfy(\.valid))
let manifest=try JSONDecoder().decode(Manifest.self,from:Data(contentsOf:root.appendingPathComponent("CONVERSION_MANIFEST.json")))
let textures=try JSONDecoder().decode(V14GPUTexture.Manifest.self,from:Data(contentsOf:root.appendingPathComponent("GPU/GPU_TEXTURE_MANIFEST.json")))
try V14GPUTexture.validate(textures)
var results=[Result]()
var verifiedRuntimeRigs=Set<String>()
let runtimeRigIDs:Set<String>=["electric-gt","muscle-car","supercar","formula-car"]
for row in manifest.records{
    guard let profile=profiles.first(where:{$0.asset==row.id}),profile.id != 0 else{continue}
    let iu=root.appendingPathComponent(row.index),gu=root.appendingPathComponent(row.geometry)
    let index=try Data(contentsOf:iu),geometry=try Data(contentsOf:gu)
    let ih=try digest(iu),gh=try digest(gu)
    precondition(ih==row.indexSHA256 && gh==row.geometrySHA256)
    let candidate=try V14IndexedVehicle.validate(indexData:index,geometry:geometry,expectedIndexHash:ih,digest:{
        $0==index ? ih:$0==geometry ? gh:""
    })
    precondition(candidate.index.sourceSHA256==row.sourceSHA256 && candidate.index.triangles==row.triangles)
    let measurement=try Binding.measure(candidate)
    let fit=try Binding.fit(measurement,profile:profile)
    precondition(fit.width.isFinite && fit.length.isFinite && fit.scale>0)
    precondition(fit.width<=2*profile.halfX+1e-6 && fit.length<=2*profile.halfZ+1e-6)
    let wheels=measurement.wheels.map{Binding.fittedPivot($0,fit:fit)}
    precondition(wheels.allSatisfy(\.valid))
    if row.id=="futuristic-electric-pickup"{
        precondition(measurement.wheels.isEmpty && !fit.animationCandidate)
    }else{
        precondition(measurement.wheels.count==4)
    }
    let material:String
    do{
        let plan=try V14VehicleDrawPlan.build(candidate:candidate,textures:textures,budget:96*1024*1024)
        if row.id=="supercar"{
            precondition(plan.materials.contains{$0.sheenColor.contains{$0>0}} || plan.materials.contains{$0.sheenRoughness>0}, "source sheen retained")
        }
        if row.id != "futuristic-electric-pickup" && fit.animationCandidate{
            let rig=try V14VehicleDrawPlan.RoadWheelRig(nodes:plan.nodes)
            let rest=try rig.overrides(steering:0,wheel:0.7)
            for angle in [-0.4,0.4]{
                let animated=try rig.overrides(steering:angle,wheel:0.7)
                let worlds=try plan.worldMatrices(overrides:animated)
                precondition(animated.count==4)
                for wheel in rig.wheels{
                    precondition(zip(worlds[wheel.id]!.origin,wheel.world.origin).allSatisfy{abs($0.0-$0.1)<1e-6})
                    precondition(wheel.front ? animated[wheel.id] != rest[wheel.id]:animated[wheel.id]==rest[wheel.id])
                }
            }
            if row.lod==2 && runtimeRigIDs.contains(row.id){verifiedRuntimeRigs.insert(row.id)}
            print("V15_ROAD_RIG_SOURCE",row.id,row.lod,"PASS")
        }
        material="existing native draw plan accepted \(plan.residentBytes) bytes"
    }catch{
        material="review required: "+String(describing:error)
    }
    results.append(.init(id:row.id,lod:row.lod,triangles:row.triangles,sourceSHA256:row.sourceSHA256,
                         measurement:measurement,fit:fit,materialPlan:material,fittedWheels:wheels,
                         readyForProduction:false))
    if let front=fit.frontTrack,let rear=fit.rearTrack,let base=fit.wheelbase{
        print("V15_ROAD_AXLES",row.id,row.lod,"front",front,"rear",rear,"base",base,
              "longError",fit.longitudinalError ?? -1,"latError",fit.lateralError ?? -1)
    }
    if let raw=try JSONSerialization.jsonObject(with:index) as? [String:Any],
       let mats=raw["materials"] as? [[String:Any]]{
        var seen=Set<String>()
        for mat in mats{
            guard let ext=mat["extensions"] as? [String:Any] else{continue}
            for key in ext.keys.sorted(){
                if seen.insert(key).inserted{
                    let fields=(ext[key] as? [String:Any] ?? [:]).keys.sorted()
                    print("V15_ROAD_MATERIAL_EXTENSION",row.id,row.lod,key,fields)
                }
            }
        }
    }
    print("V15_ROAD_SOURCE_BINDING",row.id,row.lod,
          "bounds",measurement.bounds.width,measurement.bounds.height,measurement.bounds.length,
          "fit",fit.scale,"issues",fit.issues,"material",material)
}
precondition(results.count==13 && Set(results.map(\.id)).count==5)
precondition(verifiedRuntimeRigs==runtimeRigIDs,"all admitted road LOD2 rigs must pass source qualification")
for profile in profiles where profile.asset=="muscle-car"{
    let source=results.filter{$0.id==profile.asset}.sorted{$0.lod<$1.lod}.map(\.measurement)
    do{
        let proposal=try Binding.consensus(source,profile:profile)
        print("V15_MUSCLE_CALIBRATION",proposal.halfTrack,proposal.halfWheelbase)
        let calibration=JSONEncoder()
        calibration.outputFormatting=[.prettyPrinted,.sortedKeys]
        let destination=URL(fileURLWithPath:args[3]).deletingLastPathComponent().appendingPathComponent("V15MuscleCalibration.json")
        try calibration.encode(proposal).write(to:destination,options:.atomic)
    }catch{
        print("V15_MUSCLE_CALIBRATION HELD",error)
    }
}
let encoder=JSONEncoder()
encoder.outputFormatting=[.prettyPrinted,.sortedKeys]
try encoder.encode(results).write(to:URL(fileURLWithPath:args[3]),options:.atomic)
print("V15_ROAD_SOURCE_BINDING PASS 13 variants, no production activation")
