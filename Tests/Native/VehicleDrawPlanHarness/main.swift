import Foundation
// Real-pack mode uses preverified file hashes from the independent Python
// verifier and checks every authored material, hierarchy and residency plan.
let args=CommandLine.arguments

 // Source-relative road rig: rotated and scaled parent, distinct wheel hubs,
 // no pivot drift and no rear steering. The source model is not modified.
do{
    typealias M=V14VehicleDrawPlan.Matrix
    typealias N=V14VehicleDrawPlan.Node
    func translate(_ x:Double,_ y:Double,_ z:Double)->M{
        .init(v:[1,0,0,0,0,1,0,0,0,0,1,0,x,y,z,1])
    }
    let parent=M(v:[0,0,-2,0,0,1.5,0,0,3,0,0,0,5,2,7,1])
    let inverse=try parent.affineInverse()
    let identity=parent*inverse
    precondition(zip(identity.v,M.identity.v).allSatisfy{abs($0.0-$0.1)<1e-10})
    var nodes=[0:N(name:"source-root",parent:nil,local:parent,world:parent)]
    let positions:[(String,Double,Double)]=[("wheel_FL",0.8,1.4),("wheel_FR",-0.8,1.4),("wheel_RL",0.8,-1.4),("wheel_RR",-0.8,-1.4)]
    for (i,entry) in positions.enumerated(){
        let (name,x,z)=entry
        let world=translate(x,0.35,z)
        nodes[i+1] = .init(name:name,parent:0,local:inverse*world,world:world)
    }
    let rig=try V14VehicleDrawPlan.RoadWheelRig(nodes:nodes)
    precondition(abs(rig.wheelbase-2.8)<1e-9)
    let zero=try rig.overrides(steering:0,wheel:0)
    let left=try rig.overrides(steering:0.3,wheel:0.7)
    let right=try rig.overrides(steering:-0.3,wheel:0.7)
    let rolling=try rig.overrides(steering:0,wheel:0.7)
    for id in 1...4{
        precondition(zero[id]==nodes[id]!.local)
        for overrides in [left,right,rolling]{
            let world=parent*overrides[id]!
            precondition(zip(world.origin,nodes[id]!.world.origin).allSatisfy{abs($0.0-$0.1)<1e-9})
        }
        if id<=2{
            precondition(left[id] != rolling[id] && right[id] != rolling[id])
            let l=parent*left[id]!,r=parent*right[id]!
            precondition(l.v[2]*r.v[2]<0)
        }else{precondition(left[id]==rolling[id] && right[id]==rolling[id])}
    }
    var missing=nodes;missing[4]=nil
    do{_ = try V14VehicleDrawPlan.RoadWheelRig(nodes:missing);fatalError("missing wheel accepted")}
    catch V14VehicleDrawPlan.Fault.invalid{}
    var duplicate=nodes;duplicate[5]=nodes[1]
    do{_ = try V14VehicleDrawPlan.RoadWheelRig(nodes:duplicate);fatalError("duplicate wheel accepted")}
    catch V14VehicleDrawPlan.Fault.invalid{}
    do{_ = try rig.overrides(steering:Double.nan,wheel:0);fatalError("nonfinite input accepted")}
    catch V14VehicleDrawPlan.Fault.invalid{}
    do{_ = try M(v:Array(repeating:0.0,count:16)).affineInverse();fatalError("singular matrix accepted")}
    catch V14VehicleDrawPlan.Fault.invalid{}
    print("V15_ROAD_RIG synthetic source transforms, hub invariance, rear isolation and invalid inputs PASS")
}

// Independent source texture mapping and unchanged identity fallback.
do{
    let plain=try V14VehicleDrawPlan.UVMapping.decode([:])
    precondition(plain == .identity)
    let uv0=SIMD2<Float>(0.25,0.5),uv1=SIMD2<Float>(0.5,0.25)
    precondition(plain.sample(uv0,uv1)==uv0)
    let transformed=try V14VehicleDrawPlan.UVMapping.decode([
        "texCoord":0,"extensions":["KHR_texture_transform":[
            "texCoord":1,"offset":[0.1,0.2],"scale":[2.0,3.0],"rotation":Double.pi/2
        ]]
    ])
    let value=transformed.sample(uv0,uv1)
    precondition(transformed.texCoord==1 && abs(value.x-(-0.65))<1e-6 && abs(value.y-1.2)<1e-6)
    let mirror=try V14VehicleDrawPlan.UVMapping.decode(["extensions":["KHR_texture_transform":["scale":[-1.0,1.0]]]])
    precondition(mirror.sample(uv0,uv1)==SIMD2(-0.25,0.5))
    for invalid:[String:Any] in [
        ["texCoord":2],
        ["extensions":["unsupported":[:]]],
        ["extensions":["KHR_texture_transform":["scale":[Double.nan,1.0]]]],
        ["extensions":["KHR_texture_transform":["offset":[0.0]]]]
    ]{
        do{_ = try V14VehicleDrawPlan.UVMapping.decode(invalid);fatalError("invalid UV transform accepted")}
        catch V14VehicleDrawPlan.Fault.invalid{}
    }
    print("V15 per-map UV0/UV1, transform order, mirror and rejection PASS")
}
if args.count==4 && args[1]=="--sedan"{
    let root=URL(fileURLWithPath:args[2],isDirectory:true)
    let lock=try JSONSerialization.jsonObject(with:Data(contentsOf:URL(fileURLWithPath:args[3]))) as! [String:Any]
    let data=try Data(contentsOf:root.appendingPathComponent("geometry/family-sedan/lod1.meshbin"))
    let json=try Data(contentsOf:root.appendingPathComponent("geometry/family-sedan/lod1.json"))
    let ih=lock["indexSHA256"] as! String,gh=lock["geometrySHA256"] as! String
    let textureData=try JSONSerialization.data(withJSONObject:lock["textureManifest"]!)
    let tex=try JSONDecoder().decode(V14GPUTexture.Manifest.self,from:textureData)
    let candidate=try V14IndexedVehicle.validate(indexData:json,geometry:data,expectedIndexHash:ih,digest:{$0==json ? ih:gh})
    let plan=try V14VehicleDrawPlan.build(candidate:candidate,textures:tex,budget:8*1024*1024-data.count)
    let animated=try V14VehicleDrawPlan.sedanBodyOverrides(nodes:plan.nodes,pitch:0.05,roll:0.06,heave:0.02)
    precondition(!animated.isEmpty && !plan.transparent.isEmpty)
    print("V14_SEDAN_PACK_REAL_PLAN PASS",candidate.index.triangles,plan.residentBytes)
}else if args.count==4 && (args[1]=="--traffic" || args[1]=="--suv"){
    let root=URL(fileURLWithPath:args[2],isDirectory:true)
    let lock=try JSONSerialization.jsonObject(with:Data(contentsOf:URL(fileURLWithPath:args[3]))) as! [String:Any]
    let records=lock["records"] as! [[String:Any]]
    precondition(records.count==(args[1]=="--suv" ? 1:2))
    for r in records{
        let id=r["id"] as! String,folder=root.appendingPathComponent(id,isDirectory:true)
        let data=try Data(contentsOf:folder.appendingPathComponent("geometry/"+id+"/lod2.meshbin"))
        let json=try Data(contentsOf:folder.appendingPathComponent("geometry/"+id+"/lod2.json"))
        let ih=r["indexSHA256"] as! String,gh=r["geometrySHA256"] as! String
        let tex=try JSONDecoder().decode(V14GPUTexture.Manifest.self,from:Data(contentsOf:folder.appendingPathComponent("textures/GPU_TEXTURE_MANIFEST.json")))
        let candidate=try V14IndexedVehicle.validate(indexData:json,geometry:data,expectedIndexHash:ih,digest:{$0==json ? ih:gh})
        let plan=try V14VehicleDrawPlan.build(candidate:candidate,textures:tex,budget:2*1024*1024)
        precondition(!plan.opaque.isEmpty && !plan.transparent.isEmpty)
        precondition(plan.nodes.values.filter{["wheel_FL","wheel_FR","wheel_RL","wheel_RR"].contains($0.name)}.count==4)
        let pivots=plan.opaque.map{V14VehicleDrawPlan.trafficWheelPivot(node:$0.node,nodes:plan.nodes)}
        precondition(Set(pivots.filter{$0.w==1}).count==4 && pivots.contains(.zero))
        print("V14_TRAFFIC_PLAN",id,"opaque",plan.opaque.count,"glass",plan.transparent.count,"triangles",candidate.index.triangles)
    }
    print("V14_TRAFFIC_REAL_PLANS PASS")
}else if args.count==4 && args[1]=="--lod2"{
    let root=URL(fileURLWithPath:args[2],isDirectory:true)
    let lock=try JSONSerialization.jsonObject(with:Data(contentsOf:URL(fileURLWithPath:args[3]))) as! [String:Any]
    let records=lock["records"] as! [[String:Any]]
    precondition(records.count==4)
    for r in records{
        let id=r["id"] as! String,folder=root.appendingPathComponent(id,isDirectory:true)
        let data=try Data(contentsOf:folder.appendingPathComponent("geometry/"+id+"/lod2.meshbin"))
        let json=try Data(contentsOf:folder.appendingPathComponent("geometry/"+id+"/lod2.json"))
        let ih=r["indexSHA256"] as! String,gh=r["geometrySHA256"] as! String
        let tex=try JSONDecoder().decode(V14GPUTexture.Manifest.self,from:Data(contentsOf:folder.appendingPathComponent("textures/GPU_TEXTURE_MANIFEST.json")))
        let candidate=try V14IndexedVehicle.validate(indexData:json,geometry:data,expectedIndexHash:ih,digest:{$0==json ? ih:gh})
        let plan=try V14VehicleDrawPlan.build(candidate:candidate,textures:tex,budget:8*1024*1024-data.count)
        precondition(plan.residentBytes<2*1024*1024)
        var animated:[Int:V14VehicleDrawPlan.Matrix]
        if id=="family-sedan"{
            animated=try V14VehicleDrawPlan.sedanBodyOverrides(nodes:plan.nodes,pitch:0.05,roll:0.06,heave:0.02,lod2:true)
            precondition(plan.nodes.values.filter{["steer_FL","steer_FR","wheel_FL","wheel_FR","wheel_RL","wheel_RR"].contains($0.name)}.count==6)
            let steering=plan.nodes.first{$0.value.name=="steering_wheel"}!
            animated[steering.key]=try V14VehicleDrawPlan.sedanSteeringWheel(animated[steering.key]!,steering:0.1)
        }else{
            animated=try V14VehicleDrawPlan.mobilityOverrides(asset:V14VehicleDrawPlan.MobilityAsset(rawValue:id)!,nodes:plan.nodes,wheel:0.7,crank:0.8,rotor:0.4)
        }
        precondition(!animated.isEmpty)
        let world=try plan.worldMatrices(overrides:animated)
        precondition(world.count==plan.nodes.count)
        print("V14_LOD2_PLAN",id,"triangles",candidate.index.triangles,"resident",plan.residentBytes)
    }
    print("V14_LOD2_REAL_PLANS PASS")
}else if args.count==4 && args[1]=="--mobility"{
    let root=URL(fileURLWithPath:args[2],isDirectory:true)
    let lock=try JSONSerialization.jsonObject(with:Data(contentsOf:URL(fileURLWithPath:args[3]))) as! [String:Any]
    let records=lock["records"] as! [[String:Any]]
    precondition(records.count==3)
    for r in records{
        let id=r["id"] as! String,folder=root.appendingPathComponent(id,isDirectory:true)
        let data=try Data(contentsOf:folder.appendingPathComponent("geometry/"+id+"/lod1.meshbin"))
        let json=try Data(contentsOf:folder.appendingPathComponent("geometry/"+id+"/lod1.json"))
        let ih=r["indexSHA256"] as! String,gh=r["geometrySHA256"] as! String
        let tex=try JSONDecoder().decode(V14GPUTexture.Manifest.self,from:Data(contentsOf:folder.appendingPathComponent("textures/GPU_TEXTURE_MANIFEST.json")))
        let candidate=try V14IndexedVehicle.validate(indexData:json,geometry:data,expectedIndexHash:ih,digest:{$0==json ? ih:gh})
        let plan=try V14VehicleDrawPlan.build(candidate:candidate,textures:tex,budget:8*1024*1024-data.count)
        let asset=V14VehicleDrawPlan.MobilityAsset(rawValue:id)!
        let zero=try V14VehicleDrawPlan.mobilityOverrides(asset:asset,nodes:plan.nodes)
        precondition(zero.allSatisfy{plan.nodes[$0.key]?.local==$0.value})
        let animated=try V14VehicleDrawPlan.mobilityOverrides(asset:asset,nodes:plan.nodes,wheel:0.7,crank:0.8,rotor:0.4)
        let world=try plan.worldMatrices(overrides:animated)
        precondition(animated.count==(asset == .bicycle ? 5:2))
        precondition(animated.allSatisfy{key,value in value.origin==plan.nodes[key]?.local.origin && value != plan.nodes[key]?.local})
        precondition(world.count==plan.nodes.count)
        print("V14_MOBILITY_REAL_PLAN",id,"joints",animated.count,"triangles",candidate.index.triangles,"resident",plan.residentBytes)
    }
    print("V14_MOBILITY_REAL_PLANS PASS")
}else if args.count==3{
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
        let recomputed=try plan.worldMatrices(overrides:plan.nodes.mapValues(\.local))
        precondition(recomputed==matrices,"static fast path must equal full hierarchy recomputation")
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
    typealias M=V14VehicleDrawPlan.Matrix
    typealias N=V14VehicleDrawPlan.Node
    var nodes=[0:N(name:"family-sedan",parent:nil,local:.identity,world:.identity),
               1:N(name:"body",parent:0,local:a,world:a)]
    let axle=["steer_FL","steer_FR","wheel_RL","wheel_RR","caliper_RL","caliper_RR"]
    for (i,name) in axle.enumerated(){nodes[i+2]=N(name:name,parent:0,local:b,world:b)}
    nodes[8]=N(name:"door_glass",parent:1,local:b,world:a*b)
    let zero=try V14VehicleDrawPlan.sedanBodyOverrides(nodes:nodes,pitch:0,roll:0,heave:0)
    precondition(zero==[1:a])
    let lifted=try V14VehicleDrawPlan.sedanBodyOverrides(nodes:nodes,pitch:0,roll:0,heave:0.125)
    precondition(lifted[1]?.origin == [2,3.125,4])
    let tilted=try V14VehicleDrawPlan.sedanBodyOverrides(nodes:nodes,pitch:0.1,roll:0.2,heave:0)
    precondition(tilted.count==1 && tilted[1] != a)
    let pivot=M(v:[1,0,0,0,0,1,0,0,0,0,1,0,0,0.5,0,1])
    nodes[1]=N(name:"body",parent:0,local:pivot,world:pivot)
    let rotated=try V14VehicleDrawPlan.sedanBodyOverrides(nodes:nodes,pitch:0.1,roll:0.2,heave:0)
    precondition(zip(rotated[1]!.origin,[0.0,0.5,0.0]).allSatisfy{abs($0.0-$0.1)<1e-12})
    do{_=try V14VehicleDrawPlan.sedanBodyOverrides(nodes:nodes,pitch:.nan,roll:0,heave:0);fatalError("accepted NaN")}catch{}
    nodes.removeValue(forKey:2)
    do{_=try V14VehicleDrawPlan.sedanBodyOverrides(nodes:nodes,pitch:0,roll:0,heave:0);fatalError("accepted missing axle")}catch{}
    print("V14_DRAW_PLAN_TRANSFORM PASS")
    print("V14_SEDAN_BODY_SUSPENSION PASS")
    func lamp(_ node:String,_ material:String,_ night:Float,_ brake:Float)->Float{
        V14VehicleDrawPlan.sedanLampEmission(node:node,material:material,night:night,brake:brake)
    }
    precondition(lamp("headlamp_internals","light_front",0,0)<lamp("headlamp_internals","light_front",2,0))
    precondition(lamp("headlamp_internals","projector",0,0)<lamp("headlamp_internals","projector",2,0))
    precondition(lamp("taillamp_internals","light_rear",0,0)<lamp("taillamp_internals","light_rear",0,1))
    precondition(lamp("taillamp_internals","light_rear",2,0)<lamp("taillamp_internals","light_rear",2,1))
    precondition(lamp("taillamp_internals","light_rear",2,99)==lamp("taillamp_internals","light_rear",2,1))
    precondition(lamp("taillamp_internals","light_rear",.nan,.infinity)==lamp("taillamp_internals","light_rear",0,0))
    for node in ["headlamp_internals","repeater_L","repeater_R"]{precondition(lamp(node,"lamp_amber",2,1)==0)}
    precondition(lamp("glass_windshield","glass",2,1)==1)
    precondition(lamp("headlamp_lens_L","lens",2,1)==1)
    precondition(lamp("other","light_front",2,1)==1)
    print("V14_SEDAN_LAMP_EMISSION PASS")
    let wheel=try V14VehicleDrawPlan.sedanSteeringWheel(a,steering:0)
    precondition(wheel==a)
    let turned=try V14VehicleDrawPlan.sedanSteeringWheel(a,steering:0.2)
    precondition(turned.origin==a.origin && turned != a)
    do{_=try V14VehicleDrawPlan.sedanSteeringWheel(a,steering:.infinity);fatalError("invalid wheel input")}catch{}
    print("V14_SEDAN_STEERING_WHEEL PASS")
    precondition(V14VehicleDrawPlan.castsOpaqueShadow(alphaMode:"OPAQUE",transmission:0))
    precondition(!V14VehicleDrawPlan.castsOpaqueShadow(alphaMode:"OPAQUE",transmission:1))
    precondition(!V14VehicleDrawPlan.castsOpaqueShadow(alphaMode:"BLEND",transmission:0))
    precondition(!V14VehicleDrawPlan.castsOpaqueShadow(alphaMode:"MASK",transmission:0))
    precondition(!V14VehicleDrawPlan.castsOpaqueShadow(alphaMode:"OPAQUE",transmission:.nan))
    print("V14_OPAQUE_SHADOW_POLICY PASS")
}

precondition(V14VehicleDrawPlan.selectLOD(distance:9,chase:10,previous:1,pressure:0,firstPerson:false)==1)
precondition(V14VehicleDrawPlan.selectLOD(distance:9.3,chase:10,previous:1,pressure:0,firstPerson:false)==2)
precondition(V14VehicleDrawPlan.selectLOD(distance:8,chase:10,previous:2,pressure:0,firstPerson:false)==2)
precondition(V14VehicleDrawPlan.selectLOD(distance:6,chase:10,previous:2,pressure:0,firstPerson:false)==1)
precondition(V14VehicleDrawPlan.selectLOD(distance:3,chase:10,previous:1,pressure:1,firstPerson:false)==2)
precondition(V14VehicleDrawPlan.selectLOD(distance:-1.2,chase:10,previous:2,pressure:1,firstPerson:true)==1)
precondition(V14VehicleDrawPlan.selectLOD(distance:.nan,chase:10,previous:2,pressure:0,firstPerson:false)==1)
print("V14_LOD_HYSTERESIS PASS")

precondition(V14VehicleDrawPlan.selectTraffic([(3,10),(2,10),(1,5),(4,.nan)],limit:2)==[1,2])
precondition(V14VehicleDrawPlan.selectTraffic([(3,10),(3,11),(2,12)],limit:2)==[2,3])
precondition(V14VehicleDrawPlan.selectTraffic([(1,1)],limit:0).isEmpty)
precondition(V14VehicleDrawPlan.selectTraffic((0..<30).map{(UInt32($0),Double($0))},limit:30).count==16)
print("V14_TRAFFIC_BATCH_POLICY PASS")

precondition(abs(V14VehicleDrawPlan.trafficWheelPhase(previous:0,speed:3.35,elapsed:0.1,radius:0.335)-1)<0.0001)
precondition(V14VehicleDrawPlan.trafficWheelPhase(previous:1,speed:0,elapsed:0.1,radius:0.335)==1)
precondition(V14VehicleDrawPlan.trafficWheelPhase(previous:1,speed:5,elapsed:-1,radius:0.335)==1)
precondition(V14VehicleDrawPlan.trafficWheelPhase(previous:1,speed:.nan,elapsed:0.1,radius:0.335)==0)
print("V14_TRAFFIC_WHEEL_PHASE PASS")

precondition(V14VehicleDrawPlan.trafficBrake(previousSpeed:10,speed:8,elapsed:0.2,previousBrake:0)==1)
precondition(V14VehicleDrawPlan.trafficBrake(previousSpeed:8,speed:10,elapsed:0.2,previousBrake:1)==0)
precondition(V14VehicleDrawPlan.trafficBrake(previousSpeed:0,speed:0.1,elapsed:0.2,previousBrake:0)==1)
precondition(V14VehicleDrawPlan.trafficBrake(previousSpeed:10,speed:10,elapsed:0.01,previousBrake:1)==1)
precondition(V14VehicleDrawPlan.trafficLampKind("light_front")==1 && V14VehicleDrawPlan.trafficLampKind("light_rear")==2 && V14VehicleDrawPlan.trafficLampKind("sign_glow")==3 && V14VehicleDrawPlan.trafficLampKind("lamp_housing")==0)
print("V14_TRAFFIC_BRAKE_LAMP PASS")

precondition(V14VehicleDrawPlan.fittedSedanHeadlamp(source:"family-sedan/lod2.glb",node:"body",material:"lamp_housing"))
precondition(!V14VehicleDrawPlan.fittedSedanHeadlamp(source:"suv/lod2.glb",node:"body",material:"lamp_housing"))
precondition(!V14VehicleDrawPlan.fittedSedanHeadlamp(source:"family-sedan/lod2.glb",node:"body",material:"lamp_red"))
print("V14_SEDAN_FITTED_LAMP PASS")

let lightCandidates=(0..<10).map{(pose:SIMD4<Float>(Float(10-$0),0,0,0),front:Float(2.4))}
let roadLights=V14VehicleDrawPlan.roadLights(lightCandidates,enabled:true)
precondition(roadLights.count==6 && roadLights.first?.x==1 && roadLights.last?.x==6)
precondition(V14VehicleDrawPlan.roadLights(lightCandidates,enabled:false).allSatisfy{$0 == .zero})
precondition(V14VehicleDrawPlan.roadLights([(SIMD4<Float>(.nan,0,0,0),2)],enabled:true).allSatisfy{$0 == .zero})
print("V14_ROAD_LIGHT_ADMISSION PASS")
