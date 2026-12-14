import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// Strict reader for the immutable second expanded-world candidate.
/// It has no production entry point and cannot issue parking/world leases.
/// The older frozen source remains separately pinned and unchanged.
final class V15ExpandedRuntimeSource{
    enum Fault:Error,Equatable{case digest,extent,identity,budget,held}
    static let worldRevision="c6cd4925fe751b1454635725384a1d0d4c364dd440b9ad3784cdc8805b1a479a"
    static let readerRevision="b48c4c8fa9d0fbcc878c54c86c2d175dd46b978f1c09c9c9ff718bd38eb39519"
    static let handoffRevision="dc226d52ff836999da81fff40bbdbef17b0ebf28c97518c2b259cbcb0e5b77e9"
    static let compactRevision="09230b2b080dd25e08a588d76f0c51d8b6cd4dfb356861608f93919d2e060f64"
    static let modelRevision="d174770ce64147bcaaab40d4794438d7f668f4854a05f4278a5f7a79a2a7ea36"
    static let nativeRevision="d901b314a16f7e2953a29b90e1de1e06f049a202a4e32d99bfc289877949a928"
    static let global=128*1024*1024
    static let request=20*1024*1024
    static let shared=12*1024*1024
    static let staging=1024*1024
    static let presentation=256*1024
    struct Receipt:Decodable{
        let schema,status,worldRevision,handoffSHA256,compactSHA256,modelSHA256:String
        let parentSHA256,faceSHA256,flatSHA256,obstaclesSHA256:String
        let cells,roadPages,flatLayers,obstacleBytes:Int
        let canQualifyParking:Bool
    }
    struct Cost:Decodable{
        let finalBytes,requestBytes,gpuBufferModel,nativeMeasured:Int
        let roadDecodePeak,legacyLayerPeak,nativeInstallPeak,flatDecodePeak:Int
        var valid:Bool{
            guard (1...V15ExpandedRuntimeSource.request).contains(requestBytes),
                  (1...requestBytes).contains(finalBytes),
                  (1...finalBytes).contains(gpuBufferModel),
                  nativeMeasured==finalBytes-gpuBufferModel,nativeMeasured>0 else{return false}
            return [roadDecodePeak,legacyLayerPeak,nativeInstallPeak,flatDecodePeak].allSatisfy{(1...requestBytes).contains($0)}
        }
    }
    private struct Model:Decodable{
        struct Scenario:Decodable{
            struct Cell:Decodable{
                let x,z:Int32
                let compact:Cost
                var id:V8CellID{.init(x:x,z:z)}
            }
            struct Summary:Decodable{
                let steadyCenters,eligibleSteadyCenters,modeledDirections,reachableCenters,maximumOverlap:Int
                let spawnWithinModel:Bool
            }
            let alignmentBytes,keyAllowanceBytes:Int
            let after:Summary
            let cells:[Cell]
        }
        let schema,status,sourceWorldRevision,sourceCompactSHA256,sourceNativeSHA256:String
        let globalBudget,requestBudget,sharedAllowance,stagingAllowance,presentationAllowance:Int
        let scenarios:[Scenario]
    }
    struct Prepared{
        let id:V8CellID
        let contact:Data
        let road:V15FaceRoadReceipt
        let context,foundation:V15FlatLayer
        let obstacles:V15CompactNativeObstaclePack.Cell
        let budget:Cost
    }
    let receipt:Receipt
    let handoff:V15ExpandedWorldHandoff
    let costs:[V8CellID:Cost]
    let ids:[V8CellID]
    let qualified:Set<V8CellID>
    let face:V15FaceRoadPack
    let flat:V15FlatLayerPack
    private let obstacles:V15CompactNativeObstaclePack
    private let catalog:[V8CellID:V15ExpandedWorldHandoff.Cell]
    private let lock=NSLock()

    private static func check(_ d:Data,_ digest:String)->Bool{
        #if canImport(CryptoKit)
        SHA256.hash(data:d).map{String(format:"%02x",$0)}.joined()==digest
        #else
        false
        #endif
    }
    private static func read(_ url:URL,limit:Int)throws->Data{
        let v=try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
        guard v.isRegularFile==true,v.isSymbolicLink != true,let n=v.fileSize,
              n>0,n<=limit else{throw Fault.extent}
        let d=try Data(contentsOf:url)
        guard d.count==n else{throw Fault.extent}
        return d
    }
    static func domain()->Set<V8CellID>{
        var ids=Set<V8CellID>()
        for x in -5...5{for z in -5...4{ids.insert(.init(x:Int32(x),z:Int32(z)))}}
        return ids
    }
    static func halo(_ center:V8CellID)->Set<V8CellID>{
        guard (-4...4).contains(center.x),(-4...3).contains(center.z) else{return []}
        var ids=Set<V8CellID>()
        for x in -1...1{for z in -1...1{ids.insert(.init(x:center.x+Int32(x),z:center.z+Int32(z)))}}
        return ids
    }
    static func order(_ a:V8CellID,_ b:V8CellID)->Bool{a.x==b.x ? a.z<b.z:a.x<b.x}

    init(root:URL,verify:((Data,String)->Bool)?=nil)throws{
        let check=verify ?? Self.check
        func pinned(_ name:String,_ digest:String,_ limit:Int)throws->Data{
            let d=try Self.read(root.appendingPathComponent(name),limit:limit)
            guard check(d,digest) else{throw Fault.digest}
            return d
        }
        let decoder=JSONDecoder()
        let r=try decoder.decode(Receipt.self,from:pinned("reader.json",Self.readerRevision,65536))
        guard r.schema=="nyc-v15-expanded-runtime-reader.v1",r.status=="candidate-not-active",
              r.worldRevision==Self.worldRevision,r.handoffSHA256==Self.handoffRevision,
              r.compactSHA256==Self.compactRevision,r.modelSHA256==Self.modelRevision,
              r.cells==110,r.roadPages==376,r.flatLayers==220,r.obstacleBytes==46224,!r.canQualifyParking,
              [r.parentSHA256,r.faceSHA256,r.flatSHA256,r.obstaclesSHA256].allSatisfy(V15ExpandedWorldHandoff.digest)
        else{throw Fault.identity}
        let hand=try V15ExpandedWorldHandoff.decode(pinned("world-handoff.json",r.handoffSHA256,2<<20),
                                                   expectedRevision:Self.worldRevision)
        let cells=Dictionary(uniqueKeysWithValues:hand.cells.map{($0.id,$0)})
        guard Set(cells.keys)==Self.domain(),hand.geometryCandidateCount==110,hand.heldMassingCellCount==10
        else{throw Fault.identity}
        let model=try decoder.decode(Model.self,from:pinned("residency.json",r.modelSHA256,8<<20))
        guard model.schema=="nyc-v15-expanded-compact-residency.v1",model.status=="diagnostic-only",
              model.sourceWorldRevision==Self.worldRevision,model.sourceCompactSHA256==Self.compactRevision,
              model.sourceNativeSHA256==Self.nativeRevision,model.globalBudget==Self.global,
              model.requestBudget==Self.request,model.sharedAllowance==Self.shared,
              model.stagingAllowance==Self.staging,model.presentationAllowance==Self.presentation,
              model.scenarios.count==9 else{throw Fault.identity}
        var seen=Set<String>(),selected=[V8CellID:Cost]()
        for scenario in model.scenarios{
            guard [4096,16384,65536].contains(scenario.alignmentBytes),
                  [64,96,128].contains(scenario.keyAllowanceBytes),
                  seen.insert("\(scenario.alignmentBytes):\(scenario.keyAllowanceBytes)").inserted,
                  scenario.cells.count==110 else{throw Fault.identity}
            var c=[V8CellID:Cost]()
            for row in scenario.cells{
                guard cells[row.id] != nil,row.compact.valid,c.updateValue(row.compact,forKey:row.id)==nil
                else{throw Fault.budget}
            }
            if scenario.alignmentBytes==65536 && scenario.keyAllowanceBytes==128{
                guard scenario.after.steadyCenters==72,scenario.after.eligibleSteadyCenters==64,
                      scenario.after.modeledDirections==224,scenario.after.reachableCenters==64,
                      scenario.after.maximumOverlap==127278952,scenario.after.spawnWithinModel
                else{throw Fault.budget}
                selected=c
            }
        }
        guard selected.count==110 else{throw Fault.budget}
        let world=root.appendingPathComponent("World")
        let complete=world.appendingPathComponent("complete.json")
        let road=try V15FaceRoadPack(root:root.appendingPathComponent("FaceRoads"),complete:world,
            expectedComplete:r.parentSHA256,expectedCompact:r.faceSHA256,verify:verify,expandedWorld:Self.worldRevision)
        let layers=try V15FlatLayerPack(root:root.appendingPathComponent("FlatLayers"),completeManifest:complete,
            expectedRevision:r.flatSHA256,verify:verify,expandedWorld:Self.worldRevision,expandedParent:r.parentSHA256)
        let native=try V15CompactNativeObstaclePack(root:root.appendingPathComponent("Obstacles"),completeManifest:complete,
            expectedRevision:r.obstaclesSHA256,verify:verify,expandedWorld:Self.worldRevision,expandedParent:r.parentSHA256)
        guard road.cellCount==110,road.triangleCount==5249947,Set(layers.ids)==Self.domain(),
              Set(native.ids)==Self.domain(),native.groundMemberships==582,native.airMemberships==898
        else{throw Fault.identity}
        self.receipt=r;handoff=hand;catalog=cells;costs=selected
        qualified=Set(hand.cells.filter{$0.unresolvedMassingIDs.isEmpty}.map(\.id))
        ids=cells.keys.sorted(by:Self.order);face=road;flat=layers;obstacles=native
    }
    struct InitialPlan{
        let center:V8CellID
        let load:[V8CellID]
        let peak,resident:Int
    }
    private var fixedAllowance:Int{Self.shared+Self.staging+Self.presentation}
    private var planCosts:[V8CellID:V15PrimaryHaloPlan.Cost]{
        costs.mapValues{.init(resident:$0.finalBytes,request:$0.requestBytes)}
    }
    /// Budget admission is a diagnostic plan, never a live world lease.
    /// Keep fixed allowances in every prefix and forbid incomplete halos.
    func initialPlan(_ center:V8CellID)throws->InitialPlan{
        let need=Self.halo(center)
        guard need.count==9 else{throw Fault.identity}
        guard need.isSubset(of:qualified) else{throw Fault.held}
        let load=need.sorted{a,b in
            let x=costs[a]!,y=costs[b]!
            let s=x.requestBytes-x.finalBytes,t=y.requestBytes-y.finalBytes
            return s==t ? Self.order(a,b):s>t
        }
        var resident=fixedAllowance,peak=resident
        for id in load{
            guard let c=costs[id],c.valid,c.requestBytes<=Self.global-resident else{throw Fault.budget}
            peak=max(peak,resident+c.requestBytes);resident+=c.finalBytes
        }
        return .init(center:center,load:load,peak:peak,resident:resident)
    }
    /// A staging caller must supply its observed charge, including fixed
    /// allowances. A smaller measured number cannot waive the model floor.
    func transition(from source:V8CellID,to target:V8CellID,active:Set<V8CellID>,
                    observedBytes:Int)throws->V15PrimaryHaloPlan{
        guard abs(Int(source.x)-Int(target.x))+abs(Int(source.z)-Int(target.z))==1,
              active==Self.halo(source),active.count==9 else{throw Fault.identity}
        let from=try initialPlan(source)
        _=try initialPlan(target)
        guard (0...Self.global).contains(observedBytes) else{throw Fault.budget}
        return try V15PrimaryHaloPlan(source:source,target:target,active:active,qualified:qualified,
            costs:planCosts,currentBytes:max(observedBytes,from.resident),
            presentationAllowance:0,limit:Self.global,domain:Self.domain())
    }
    struct StreamedNative{
        let road:V15FaceRoadReceipt
        let contact:Data
        let obstacles:V15CompactNativeObstaclePack.Cell
        let budget:Cost
    }
    /// Scope CPU visual layers to one upload at a time. The caller owns
    /// staged buffers until the final hash and native sidecar succeed.
    func stream(_ id:V8CellID,roadPage:(V15FaceRoadPage)throws->Void,
                flatLayer:(V15FlatLayer)throws->Void,
                verifySurface:((V15FaceRoadReceipt,Data,V8CellID,V15FlatLayer,V15CompactNativeObstaclePack.Cell)throws->Void)?=nil)throws->StreamedNative{
        lock.lock();defer{lock.unlock()}
        guard let row=catalog[id],let cost=costs[id] else{throw Fault.identity}
        guard qualified.contains(id) else{throw Fault.held}
        guard let road=try face.deriveContact(id,receive:roadPage),
              road.receipt.sourceRoadRevision==row.roadGeometrySHA256,
              road.receipt.sourceContactRevision==row.contactSHA256,
              road.bytes.count==road.receipt.contactTriangles*36 else{throw Fault.identity}
        let contextID:V8CellID
        do{
            let context=try flat.load(id,.context)
            contextID=context.id
            try flatLayer(context)
        }
        let native:V15CompactNativeObstaclePack.Cell
        do{
            let layer=try flat.load(id,.foundation)
            native=try obstacles.load(id,foundation:layer)
            try verifySurface?(road.receipt,road.bytes,contextID,layer,native)
            try flatLayer(layer)
        }
        guard native.terrainRevision==row.terrainSHA256 else{throw Fault.identity}
        return .init(road:road.receipt,contact:road.bytes,obstacles:native,budget:cost)
    }
    /// A geometry verification call may inspect held cells but the
    /// transition plan must only admit complete ownership-qualified halos.
    /// The callback receives staged pages; caller must discard them if any
    /// later validation fails. No native world or Metal buffers published.
    func prepare(_ id:V8CellID,requireOwnership:Bool=true,
                 receive:(V15FaceRoadPage)throws->Void={_ in})throws->Prepared{
        lock.lock();defer{lock.unlock()}
        guard let row=catalog[id],let cost=costs[id] else{throw Fault.identity}
        guard !requireOwnership || qualified.contains(id) else{throw Fault.held}
        guard let road=try face.deriveContact(id,receive:receive),
              road.receipt.sourceRoadRevision==row.roadGeometrySHA256,
              road.receipt.sourceContactRevision==row.contactSHA256,
              road.bytes.count==road.receipt.contactTriangles*36 else{throw Fault.identity}
        let ground=try flat.load(id,.context),foundation=try flat.load(id,.foundation)
        let native=try obstacles.load(id,foundation:foundation)
        guard native.terrainRevision==row.terrainSHA256 else{throw Fault.identity}
        return .init(id:id,contact:road.bytes,road:road.receipt,context:ground,foundation:foundation,
                     obstacles:native,budget:cost)
    }
}
