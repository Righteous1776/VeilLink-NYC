import Foundation

/// Render-only selection under the existing owner's explicit byte headroom.
/// A missing family is deferred intact; no mesh or texture reduction.
struct V15ParkingResidencyPlan {
    struct Cost:Equatable {
        let family:V15ParkingFamily
        let bytes:Int
    }
    let selected:[V15ParkingFamily]
    let deferred:[V15ParkingFamily]
    let residentBytes:Int
    enum Fault:Error {case invalid}
    static func choose(costs:[Cost],requested:[V15ParkingFamily],headroom:Int)throws->Self {
        guard (0...V15ParkingMetalPack.packBudget).contains(headroom),
              costs.count<=4,requested.count<=4,
              Set(costs.map(\.family)).count==costs.count,
              Set(requested).count==requested.count,
              costs.allSatisfy({$0.bytes>0 && $0.bytes<=V15ParkingMetalPack.modelBudget+12})
        else{throw Fault.invalid}
        var selected=[V15ParkingFamily](),deferred=[V15ParkingFamily](),bytes=0
        for family in requested {
            guard let cost=costs.first(where:{$0.family==family}) else{throw Fault.invalid}
            if cost.bytes<=headroom-bytes {
                selected.append(family);bytes+=cost.bytes
            }else{deferred.append(family)}
        }
        return .init(selected:selected,deferred:deferred,residentBytes:bytes)
    }
}

#if canImport(Metal) && canImport(CryptoKit)
import Metal
import simd

/// Immutable completed-command evidence. The primary simulation owner must
/// recheck the currently admitted slots and visibility before publication.
struct V15ParkingMetalCompletion {
    fileprivate let accounting:V15ParkingFrameAccounting
    let frame:UInt64
    let succeeded:Bool

    func completedFrame(current:V15ParkingWorldEvidence,
                        visibleSlots:Set<String>,
                        currentDisplay:[V15ParkingDisplay])->V15ParkingCompletedFrame? {
        accounting.completedFrame(current:current,actualFrame:frame,
                             gpuCompleted:succeeded,visibleSlots:visibleSlots,
                             currentDisplay:currentDisplay)
    }
}

/// Render-owner-lane adapter; neither a scene nor a controller. The caller
/// must use the same real command buffer and existing environment bindings
/// for both passes. Shadow draws cannot be counted as presentation.
final class V15ParkingMetalFrameEncoder {
    enum Fault:Error {case identity,order,failed}
    private struct Draw {
        let item:V15ParkingFramePlan.Item
        let renderer:V14VehicleCandidateRenderer
        let pose:simd_float4x4
    }
    private enum Phase {case ready,opaque,transparent,sealed,failed}
    private let frame:UInt64
    let triangles:Int
    private let command:MTLCommandBuffer
    private let draws:[Draw]
    private var accounting:V15ParkingFrameAccounting
    private var phase=Phase.ready

    init(plan:V15ParkingFramePlan,loaded:[V15ParkingFamily:V15ParkingMetalRenderer.Loaded],
         command:MTLCommandBuffer)throws {
        guard command.status == .notEnqueued else{throw Fault.order}
        var records=[Draw]()
        for item in plan.items {
            guard let family=item.asset.family,let entry=loaded[family],
                  entry.asset.id==item.asset.id,
                  entry.asset.sourceSHA256==item.asset.sourceSHA256,
                  entry.asset.indexSHA256==item.asset.indexSHA256,
                  entry.asset.geometrySHA256==item.asset.geometrySHA256,
                  [item.relativeX,item.y,item.relativeZ,item.heading].allSatisfy(\.isFinite)
            else{throw Fault.identity}
            // Root fit already maps the source +Z to the authored game
            // display frame. Apply the slot's local yaw once, then rebase.
            let c=Float(cos(item.heading)),s=Float(sin(item.heading))
            let pose=simd_float4x4(columns:(
                SIMD4<Float>(c,0,-s,0),SIMD4<Float>(0,1,0,0),
                SIMD4<Float>(s,0,c,0),
                SIMD4<Float>(Float(item.relativeX),Float(item.y),Float(item.relativeZ),1)))
            records.append(.init(item:item,renderer:entry.renderer,pose:pose))
        }
        self.command=command
        frame=plan.frame
        triangles=plan.triangles
        draws=records
        accounting=V15ParkingFrameAccounting(plan:plan)
    }

    func drawShadow(encoder:MTLRenderCommandEncoder)throws {
        guard phase == .ready,command.status == .notEnqueued else{throw Fault.order}
        do {
            for draw in draws {
                try draw.renderer.drawShadow(encoder:encoder,pose:draw.pose,overrides:[:])
            }
        }catch{phase = .failed;throw error}
    }

    func drawOpaque(encoder:MTLRenderCommandEncoder,params:SIMD4<Float>,
                    mode:SIMD4<Float>,camera:SIMD3<Float>)throws {
        guard phase == .ready else{throw Fault.order}
        try encode(encoder:encoder,params:params,mode:mode,camera:camera,transparent:false)
        phase = .opaque
    }

    func drawTransparent(encoder:MTLRenderCommandEncoder,params:SIMD4<Float>,
                         mode:SIMD4<Float>,camera:SIMD3<Float>)throws {
        guard phase == .opaque else{throw Fault.order}
        try encode(encoder:encoder,params:params,mode:mode,camera:camera,transparent:true)
        phase = .transparent
    }

    private func encode(encoder:MTLRenderCommandEncoder,params:SIMD4<Float>,
                        mode:SIMD4<Float>,camera:SIMD3<Float>,transparent:Bool)throws {
        guard command.status == .notEnqueued,
              [params.x,params.y,params.z,params.w,mode.x,mode.y,mode.z,mode.w,
               camera.x,camera.y,camera.z].allSatisfy(\.isFinite) else{
            phase = .failed;throw Fault.failed
        }
        // The existing renderer sorts transparent primitives within each
        // asset. Sort instances back-to-front for the transparent pass.
        let ordered=transparent ? draws.sorted{a,b in
            let da=SIMD3<Float>(a.pose.columns.3.x,a.pose.columns.3.y,a.pose.columns.3.z)-camera
            let db=SIMD3<Float>(b.pose.columns.3.x,b.pose.columns.3.y,b.pose.columns.3.z)-camera
            let aa=simd_length_squared(da),bb=simd_length_squared(db)
            return aa==bb ? a.item.display.id<b.item.display.id:aa>bb
        }:draws
        do {
            for draw in ordered {
                let triangles=try draw.renderer.draw(encoder:encoder,pose:draw.pose,
                    params:params,mode:mode,camera:camera,overrides:[:],transparent:transparent)
                accounting.record(id:draw.item.display.id,triangles:triangles,transparentPass:transparent)
            }
        }catch{phase = .failed;throw error}
    }

    /// Seal the immutable submission for the primary owner's existing
    /// command completion handler. That handler must first qualify the
    /// world journal frame; this closure never grants a lease.
    func sealForOwner()throws->(MTLCommandBuffer)->V15ParkingMetalCompletion? {
        guard phase == .transparent,command.status == .notEnqueued else{throw Fault.order}
        phase = .sealed
        let finalAccounting=accounting,finalFrame=frame
        let commandID=ObjectIdentifier(command as AnyObject)
        return {buffer in
            guard ObjectIdentifier(buffer as AnyObject)==commandID,buffer.status == .completed,buffer.error==nil else{return nil}
            return .init(accounting:finalAccounting,frame:finalFrame,succeeded:true)
        }
    }

    /// Install exactly once before the actual owner's command commit.
    /// Callback is on Metal's completion lane; do not mutate simulation
    /// state here. The caller enqueues the value for owner-lane revalidation.
    func seal(deliver:@escaping (V15ParkingMetalCompletion)->Void)throws {
        guard phase == .transparent,command.status == .notEnqueued else{throw Fault.order}
        phase = .sealed
        let finalAccounting=accounting,finalFrame=frame
        command.addCompletedHandler{buffer in
            deliver(.init(accounting:finalAccounting,frame:finalFrame,
                          succeeded:buffer.status == .completed && buffer.error==nil))
        }
    }
}
#endif
