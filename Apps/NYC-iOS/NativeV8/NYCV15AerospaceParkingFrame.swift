import Foundation

/// Render-budget selection for original static models. Admission does not
/// alter world state, ownership, LOD or the catalog. Deferred models have
/// no submitted-frame evidence. Ordering is independent of dictionary order.
struct V15ParkingDrawSelection {
    let selected:[V15ParkingDisplay]
    let deferred:[String]
    let triangles:Int

    static func choose(display:[V15ParkingDisplay],assets:[V15ParkingAssetEnvelope.Asset],
                       originX:Double,originZ:Double,budget:Int)throws->Self {
        guard display.count<=64,Set(display.map(\.id)).count==display.count,
              display.allSatisfy({$0.slot.valid && $0.generation>0}),
              assets.count<=4,Set(assets.map(\.id)).count==assets.count,
              assets.allSatisfy(\.valid),originX.isFinite,originZ.isFinite,
              abs(originX)<=1e6,abs(originZ)<=1e6,
              (0...2_000_000).contains(budget) else{throw V15ParkingFramePlan.Fault.identity}
        let ordered=display.sorted{a,b in
            let da=hypot(a.slot.model.x-originX,a.slot.model.z-originZ)
            let db=hypot(b.slot.model.x-originX,b.slot.model.z-originZ)
            return da==db ? a.id<b.id:da<db
        }
        var selected=[V15ParkingDisplay](),deferred=[String](),count=0
        for item in ordered{
            guard case .parked=item.availability else{continue}
            guard let asset=assets.first(where:{$0.family==item.slot.family}),
                  asset.triangles<=budget-count else{
                deferred.append(item.id);continue
            }
            selected.append(item);count+=asset.triangles
        }
        return .init(selected:selected,deferred:deferred,triangles:count)
    }
}

/// Immutable per-frame plan for static, world-owned fictional game models.
/// The primary renderer supplies its real resident/visible cells and world
/// receipt; an asset inventory alone cannot yield a drawable slot.
struct V15ParkingFramePlan {
    enum Fault:Error {case identity,budget}
    struct Item {
        let display:V15ParkingDisplay
        let asset:V15ParkingAssetEnvelope.Asset
        let relativeX,y,relativeZ,heading:Double
    }
    let revision:String
    let epoch,frame:UInt64
    let items:[Item]
    let triangles:Int

    static func prepare(current:V15ParkingWorldEvidence,frame:UInt64,
                        display:[V15ParkingDisplay],
                        assets:[V15ParkingAssetEnvelope.Asset],
                        residentCells:Set<V15ParkingCell>,
                        visibleSlots:Set<String>,originX:Double,originZ:Double,
                        triangleBudget:Int)throws->Self {
        guard current.valid,frame>0,originX.isFinite,originZ.isFinite,
              abs(originX)<=1e6,abs(originZ)<=1e6,
              display.count<=64,Set(display.map(\.id)).count==display.count,
              assets.count<=4,Set(assets.map(\.id)).count==assets.count,
              assets.allSatisfy(\.valid),
              triangleBudget>0,triangleBudget<=2_000_000,
              visibleSlots.isSubset(of:Set(display.map(\.id))) else{throw Fault.identity}
        var items=[Item](),triangles=0
        for instance in display.sorted(by:{$0.id<$1.id}) {
            guard visibleSlots.contains(instance.id),case .parked=instance.availability else{continue}
            let slot=instance.slot
            guard current.admittedSlots.contains(slot.id),current.expandedCells.contains(slot.cell),
                  slot.valid,instance.generation>0 else{throw Fault.identity}
            guard residentCells.contains(slot.cell) else{continue}
            guard let asset=assets.first(where:{$0.family==slot.family}) else{throw Fault.identity}
            guard asset.triangles<=triangleBudget-triangles else{throw Fault.budget}
            let x=slot.model.x-originX,z=slot.model.z-originZ
            guard abs(x)<=10000,abs(z)<=10000 else{throw Fault.identity}
            triangles+=asset.triangles
            items.append(.init(display:instance,asset:asset,relativeX:x,y:slot.model.y,
                               relativeZ:z,heading:slot.heading))
        }
        return .init(revision:current.revision,epoch:current.epoch,frame:frame,
                     items:items,triangles:triangles)
    }
}

/// Explicit completed submission, including an empty frame. Omitted
/// instances have no current presentation proof, regardless of why
/// they were deferred. This is not an independent world authority.
struct V15ParkingCompletedFrame {
    let revision:String
    let epoch,frame:UInt64
    let rendered:[V15ParkingRendered]
    var valid:Bool{
        V15ParkingCatalog.validDigest(revision) && epoch>0 && frame>0 &&
        rendered.count<=64 && Set(rendered.map(\.slotID)).count==rendered.count &&
        rendered.allSatisfy{
            $0.originalModel && $0.epoch==epoch && $0.worldRevision==revision &&
            $0.frame==frame && $0.generation>0 && V15ParkingCatalog.validID($0.slotID)
        }
    }
}

/// A frame may contain both opaque and transparent passes. No receipt is
/// published unless both passes account for the complete original mesh and
/// the actual GPU completion owner also confirms visibility and identity.
struct V15ParkingFrameAccounting {
    private let plan:V15ParkingFramePlan
    private var opaque=[String:Int](),transparent=[String:Int]()
    private var failed=false

    init(plan:V15ParkingFramePlan){self.plan=plan}

    mutating func record(id:String,triangles:Int,transparentPass:Bool) {
        guard !failed,let item=plan.items.first(where:{$0.display.id==id}),
              (0...item.asset.triangles).contains(triangles) else{failed=true;return}
        if transparentPass {
            guard transparent[id]==nil else{failed=true;return}
            transparent[id]=triangles
        }else{
            guard opaque[id]==nil else{failed=true;return}
            opaque[id]=triangles
        }
    }

    func completed(current:V15ParkingWorldEvidence,actualFrame:UInt64,
                   gpuCompleted:Bool,visibleSlots:Set<String>,
                   currentDisplay:[V15ParkingDisplay])->[V15ParkingRendered] {
        completedFrame(current:current,actualFrame:actualFrame,gpuCompleted:gpuCompleted,
                       visibleSlots:visibleSlots,currentDisplay:currentDisplay)?.rendered ?? []
    }

    func completedFrame(current:V15ParkingWorldEvidence,actualFrame:UInt64,
                        gpuCompleted:Bool,visibleSlots:Set<String>,
                        currentDisplay:[V15ParkingDisplay])->V15ParkingCompletedFrame? {
        guard !failed,gpuCompleted,current.valid,current.epoch==plan.epoch,
              current.revision==plan.revision,actualFrame==plan.frame,
              Set(currentDisplay.map(\.id)).count==currentDisplay.count,
              plan.items.allSatisfy({item in
                  guard let a=opaque[item.display.id],let b=transparent[item.display.id] else{return false}
                  return a+b==item.asset.triangles
              }) else{return nil}
        let rendered:[V15ParkingRendered]=plan.items.compactMap{item in
            guard visibleSlots.contains(item.display.id),
                  let latest=currentDisplay.first(where:{$0.id==item.display.id}),
                  latest==item.display else{return nil}
            let witness=V15ParkingPresentationWitness(worldRevision:plan.revision,
                epoch:plan.epoch,frame:plan.frame,generation:item.display.generation,
                slotID:item.display.id,assetID:item.asset.id,sourceSHA256:item.asset.sourceSHA256,
                indexSHA256:item.asset.indexSHA256,geometrySHA256:item.asset.geometrySHA256,
                submittedOriginal:true,completedGPU:true,visible:true)
            return witness.rendered(slot:latest,asset:item.asset,current:current)
        }
        let result=V15ParkingCompletedFrame(revision:plan.revision,epoch:plan.epoch,frame:plan.frame,rendered:rendered)
        return result.valid ? result:nil
    }
}
