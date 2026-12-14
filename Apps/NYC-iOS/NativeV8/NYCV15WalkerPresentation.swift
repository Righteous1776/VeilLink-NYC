import Foundation

/// Single immutable presentation plan; simulation remains the owner of pose,
/// heading and support height. This ABI is shared by production Metal and
/// independent diagnostics so tests cannot silently use a different model.
struct V15WalkerPresentationInput:Equatable{
    let id:UInt32
    let x,z,heading,speed,distance,elevation,groundOffset:Double
    let inTransit:Bool
    var valid:Bool{
        [x,z,heading,speed,distance,elevation,groundOffset].allSatisfy(\.isFinite) &&
        abs(x)<=100000 && abs(z)<=100000 &&
        abs(heading)<=10000 && (0...100).contains(speed) &&
        (0...1e12).contains(distance) && abs(groundOffset)<=10000 && abs(elevation)<=100
    }
    var eligible:Bool{valid && !inTransit && abs(elevation)<0.001 && speed<2.4}
}
struct V15WalkerPresentationInstance:Equatable{
    let id:UInt32
    let lod:Int
    let origin:SIMD4<Float>
    let sample:V15WalkerSkinSample
    let floor:Float
    func valid(record:V15WalkerRecord)->Bool{
        lod==record.lod &&
        (0..<4).allSatisfy{origin[$0].isFinite} &&
        abs(origin.x)<=100000 && abs(origin.z)<=100000 && abs(origin.y)<=10101 &&
        floor.isFinite && abs(floor)<=0.5 &&
        sample.valid(frames:record.frames)
    }
    var shaderVectors:[SIMD4<Float>]{
        [origin,sample.a,SIMD4(sample.b.x,sample.b.y,sample.b.z,floor)]
    }
    static func prepare(input:V15WalkerPresentationInput,record:V15WalkerRecord,sample:V15WalkerSkinSample)throws->Self{
        guard input.eligible,record.valid,sample.valid(frames:record.frames)
        else{throw V15WalkerSkinFault.sample}
        let origin=SIMD4(Float(input.x),Float(0.16+input.groundOffset+input.elevation),
            Float(input.z),Float.pi-Float(input.heading))
        let value=Self(id:input.id,lod:record.lod,origin:origin,sample:sample,floor:record.floor((sample.a,sample.b)))
        guard value.valid(record:record) else{throw V15WalkerSkinFault.support}
        return value
    }
    /// Local skin position to the same observer-relative frame as the
    /// production vertex shader. Source floor is presentation-only.
    func worldPosition(local:SIMD3<Float>,observerX:Float,observerZ:Float)throws->SIMD3<Float>{
        guard [local.x,local.y,local.z,observerX,observerZ].allSatisfy(\.isFinite)
        else{throw V15WalkerSkinFault.vertex}
        let c=cos(origin.w),s=sin(origin.w)
        return SIMD3(local.x*c+local.z*s+origin.x-observerX,
            local.y-floor+origin.y,-local.x*s+local.z*c+origin.z-observerZ)
    }
}
struct V15WalkerPresentationBatch{
    let lod:Int
    let instances:[V15WalkerPresentationInstance]
    var shaderVectors:[SIMD4<Float>]{instances.flatMap(\.shaderVectors)}
    var ids:Set<UInt32>{Set(instances.map(\.id))}
    var triangles:Int{V15WalkerLODPolicy.triangles[lod]*instances.count}
}
struct V15WalkerPresentationFrame{
    let batches:[V15WalkerPresentationBatch]
    var ids:Set<UInt32>{Set(batches.flatMap{Array($0.ids)})}
    var triangles:Int{batches.reduce(0){$0+$1.triangles}}
    var count:Int{batches.reduce(0){$0+$1.instances.count}}
    func valid(records:[Int:V15WalkerRecord])->Bool{
        guard count<=V15WalkerLODPolicy.maximumActors,
              ids.count==count,Set(batches.map(\.lod)).count==batches.count,
              batches.allSatisfy({(0...2).contains($0.lod) && !$0.instances.isEmpty})
        else{return false}
        guard triangles<=V15WalkerLODPolicy.triangleBudget else{return false}
        for batch in batches{
            guard let row=records[batch.lod],batch.instances.allSatisfy({$0.valid(record:row)}),
                  batch.shaderVectors.count*16<=4096 else{return false}
        }
        return true
    }
}

/// Stable identities, bounded memory, and one advance per selected actor.
/// A failed actor is omitted from replacement, allowing the existing
/// renderer to draw its original fallback rather than hiding it.
struct V15WalkerPresentationOwner{
    private var motion=[UInt32:V15WalkerMotion]()
    private var previousLOD=[UInt32:Int]()
    var residentActors:Int{motion.count}
    mutating func reset(){motion.removeAll(keepingCapacity:true);previousLOD.removeAll(keepingCapacity:true)}
    mutating func prepare(inputs:[V15WalkerPresentationInput],records:[Int:V15WalkerRecord],
                          observerX:Double,observerZ:Double,dt:Double)->V15WalkerPresentationFrame{
        let empty=V15WalkerPresentationFrame(batches:[])
        guard observerX.isFinite,observerZ.isFinite,abs(observerX)<=100000,abs(observerZ)<=100000,
              dt.isFinite,dt>=0,records.keys.allSatisfy({(0...2).contains($0)}),
              records.allSatisfy({$0.key==$0.value.lod && $0.value.valid})
        else{reset();return empty}
        var unique=[UInt32:V15WalkerPresentationInput]()
        var duplicates=Set<UInt32>()
        for input in inputs where input.eligible{
            if unique[input.id] != nil{duplicates.insert(input.id)}
            unique[input.id]=input
        }
        for id in duplicates{unique.removeValue(forKey:id)}
        let requests=unique.values.map{
            V15WalkerLODPolicy.Request(id:$0.id,distance:hypot($0.x-observerX,$0.z-observerZ))
        }
        let plan=V15WalkerLODPolicy.build(requests,previous:previousLOD,available:Set(records.keys))
        let chosen=plan.ids
        motion=motion.filter{chosen.contains($0.key)}
        var instances=[Int:[V15WalkerPresentationInstance]]()
        var installed=[UInt32:Int]()
        for assignment in plan.assignments{
            guard let input=unique[assignment.id],let row=records[assignment.lod] else{continue}
            var state=motion[input.id] ?? V15WalkerMotion()
            let pair=state.sample(record:row,id:input.id,speed:input.speed,distance:input.distance,dt:dt)
            let sample=V15WalkerSkinSample(a:pair.0,b:pair.1)
            guard let instance=try? V15WalkerPresentationInstance.prepare(input:input,record:row,sample:sample) else{
                motion.removeValue(forKey:input.id);continue
            }
            motion[input.id]=state
            instances[assignment.lod,default:[]].append(instance)
            installed[input.id]=assignment.lod
        }
        let result=V15WalkerPresentationFrame(batches:instances.keys.sorted().map{
            .init(lod:$0,instances:instances[$0] ?? [])
        })
        guard result.valid(records:records) else{reset();return empty}
        previousLOD=installed
        return result
    }
}
