import Foundation

/// Immutable data exported by the existing simulation owner. This is NOT
/// a decoder for candidate-world files; only live authority can supply it.
struct V15ParkingSceneSnapshot {
    let world:V15ParkingWorldEvidence
    let display:[V15ParkingDisplay]
    let candidateDrawSlots:Set<String>
    let sharedHeadroom:Int
    var valid:Bool {
        world.valid && (0...V15ParkingMetalPack.packBudget).contains(sharedHeadroom) &&
        display.count<=64 && Set(display.map(\.id)).count==display.count &&
        display.allSatisfy{ item in
            item.slot.valid && item.generation>0 &&
            world.admittedSlots.contains(item.id) &&
            world.expandedCells.contains(item.slot.cell)
        } &&
        candidateDrawSlots.isSubset(of:Set(display.map(\.id)))
    }

    /// Only already-admitted, parked instances are candidates for a draw.
    /// Actual visibility and completed frame evidence remain separate gates.
    func wanted(resident:Set<V15ParkingCell>,originX:Double,originZ:Double)->[V15ParkingDisplay] {
        guard valid,originX.isFinite,originZ.isFinite else{return []}
        return display.filter { item in
            guard case .parked=item.availability else{return false}
            return candidateDrawSlots.contains(item.id) && resident.contains(item.slot.cell) &&
                hypot(item.slot.model.x-originX,item.slot.model.z-originZ)<=175
        }.sorted { a,b in
            let da=hypot(a.slot.model.x-originX,a.slot.model.z-originZ)
            let db=hypot(b.slot.model.x-originX,b.slot.model.z-originZ)
            return da==db ? a.id<b.id:da<db
        }
    }
}

/// Bounded cross-lane queue. A late GPU result cannot displace a newer
/// scope or frame, and invalidation does not permit an old scope to reopen.
final class V15ParkingCompletionInbox<Value> {
    private let lock=NSLock()
    private var activeScope:UInt64?
    private var highestScope:UInt64=0
    private var highestFrame:UInt64=0
    private var pending:(UInt64,Value)?

    func open(scope:UInt64)->Bool{
        lock.lock();defer{lock.unlock()}
        if activeScope==scope{return true}
        guard scope>highestScope else{return false}
        activeScope=scope;highestScope=scope;highestFrame=0;pending=nil
        return true
    }
    func close(){
        lock.lock();defer{lock.unlock()}
        activeScope=nil;pending=nil
    }
    func discardThrough(scope:UInt64,frame:UInt64){
        lock.lock();defer{lock.unlock()}
        guard activeScope==scope else{return}
        highestFrame=max(highestFrame,frame)
        if let pending,pending.0<=frame{self.pending=nil}
    }
    func offer(scope:UInt64,frame:UInt64,value:Value)->Bool{
        lock.lock();defer{lock.unlock()}
        guard activeScope==scope,frame>highestFrame else{return false}
        highestFrame=frame;pending=(frame,value);return true
    }
    func take(scope:UInt64)->Value?{
        lock.lock();defer{lock.unlock()}
        guard activeScope==scope,let value=pending?.1 else{return nil}
        pending=nil;return value
    }
}

#if canImport(Metal) && canImport(CryptoKit)
import Metal
import CryptoKit
import simd

/// Primary render-lane resource owner. A candidate world inventory can
/// never construct a request. It is intentionally empty in legacy sessions.
final class V15ParkingWorldRenderLane {
    private let slot=V14DynamicAssetSlot<[V15ParkingFamily:V15ParkingMetalRenderer.Loaded]>()
    private var loaded=[V15ParkingFamily:V15ParkingMetalRenderer.Loaded]()
    private var wantedKey:String?
    private var retiredKeys=Set<ObjectIdentifier>()
    private var root:URL?
    private var library:MTLLibrary?
    private var depth:MTLPixelFormat = .invalid
    private var cooldown=0.0
    private var lastEncodedTick:UInt64=0
    private var lastScope:UInt64?
    let completions:V15ParkingCompletionInbox<V15ParkingMetalCompletion>
    init(completions:V15ParkingCompletionInbox<V15ParkingMetalCompletion>){self.completions=completions}
    private static let costs:[V15ParkingResidencyPlan.Cost]=[
        .init(family:.service,bytes:13034476),.init(family:.passenger,bytes:11702924),
        .init(family:.freighter,bytes:22429028),.init(family:.shuttle,bytes:17705444)
    ]

    func configure(root:URL,library:MTLLibrary,depth:MTLPixelFormat){
        self.root=root;self.library=library;self.depth=depth
    }
    var cpuBytes:Int{loaded.values.reduce(0){$0+$1.renderer.cpuBytes}}
    var residentBytes:Int{loaded.values.reduce(0){$0+$1.renderer.residentBytes}}
    var trackedResources:[V12ResourceAuthority.TrackedGPUResource]{
        loaded.values.flatMap{$0.renderer.trackedResources}
    }

    private func evict(){
        retiredKeys.formUnion(trackedResources.map(\.key));loaded.removeAll()
    }
    func close(){
        slot.close();evict();wantedKey=nil;root=nil;library=nil;completions.close()
    }
    func suspend(now:Double){
        slot.select(nil);wantedKey=nil;evict();cooldown=max(cooldown,now+3)
        if let lastScope{completions.discardThrough(scope:lastScope,frame:lastEncodedTick)}
    }
    func service(ledger:V12ResourceAuthority,notice:(String)->Void){
        guard let key=wantedKey,let result=slot.takeReady(key:key) else{return}
        install(result,ledger:ledger,notice:notice)
    }
    private func install(_ result:Result<[V15ParkingFamily:V15ParkingMetalRenderer.Loaded],Error>,
                         ledger:V12ResourceAuthority,notice:(String)->Void){
        switch result{
        case .success(let value):
            loaded=value
            // The existing renderer updates the COMPLETE tracked GPU
            // resident census before journal frame admission.
            notice("V15 parking loaded families=\(value.count) bytes=\(residentBytes)")
        case .failure(let error):notice("V15 parking candidate rejected: \(error)")
        }
        _=ledger
    }

    func prepare(snapshot:V15ParkingSceneSnapshot?,scope:UInt64,sceneTick:UInt64,now:Double,pressure:UInt32,
                 resident:Set<V15ParkingCell>,originX:Double,originZ:Double,
                 device:MTLDevice,command:MTLCommandBuffer,ledger:V12ResourceAuthority,
                 reserve:@escaping (Int)->(() -> Void)?,notice:(String)->Void)throws->V15ParkingMetalFrameEncoder?{
        guard completions.open(scope:scope) else{return nil}
        if lastScope != scope{
            evict();slot.select(nil);wantedKey=nil
            lastScope=scope;lastEncodedTick=0
        }
        guard let snapshot,snapshot.valid,let root,let library,pressure==0 else{
            if wantedKey != nil || !loaded.isEmpty{suspend(now:now)}
            completions.discardThrough(scope:scope,frame:sceneTick)
            return nil
        }
        let wanted=snapshot.wanted(resident:resident,originX:originX,originZ:originZ)
        var requested=[V15ParkingFamily]()
        for item in wanted where !requested.contains(item.slot.family){requested.append(item.slot.family)}
        let plan=try V15ParkingResidencyPlan.choose(costs:Self.costs,requested:requested,headroom:snapshot.sharedHeadroom)
        let key=plan.selected.isEmpty ? nil:snapshot.world.revision+":"+String(snapshot.world.epoch)+":"+plan.selected.map(\.rawValue).sorted().joined(separator:",")
        if key != wantedKey{
            completions.discardThrough(scope:scope,frame:lastEncodedTick)
            evict();slot.select(key);wantedKey=key
        }
        if !ledger.hasTrackedInFlight(retiredKeys){retiredKeys.removeAll()}
        let depth=self.depth,selected=plan.selected,headroom=snapshot.sharedHeadroom
        if let key,loaded.isEmpty {
            let result=slot.poll(key:key,now:now,mayStart:retiredKeys.isEmpty && now>=cooldown,
                admit:{reserve(V15ParkingMetalPack.packBudget*2)},load:{
                Result{
                    var transferred=[V15ParkingFamily:V15ParkingMetalRenderer.Loaded]()
                    // Outer worker ticket covers decoding and the reply.
                    _=try V15ParkingMetalRenderer.load(root:root,device:device,library:library,depth:depth,
                        requested:selected,headroom:headroom,reserve:{_ in {}},publish:{value in
                            transferred=value;return true
                        })
                    return transferred
                }
            })
            if let result{install(result,ledger:ledger,notice:notice)}
        }
        let selection=try V15ParkingDrawSelection.choose(display:wanted,assets:loaded.values.map(\.asset),
            originX:originX,originZ:originZ,budget:2_000_000)
        let drawable=selection.selected
        // An empty selection is still an explicit, completed GPU frame.
        // The simulation owner can revoke previously displayed instances.
        guard sceneTick>0,sceneTick>=lastEncodedTick else{return nil}
        lastEncodedTick=sceneTick
        let frame=try V15ParkingFramePlan.prepare(current:snapshot.world,frame:sceneTick,
            display:drawable,assets:loaded.values.map(\.asset),residentCells:resident,
            visibleSlots:Set(drawable.map(\.id)),originX:originX,originZ:originZ,triangleBudget:2_000_000)
        guard frame.triangles==selection.triangles else{throw V15ParkingFramePlan.Fault.identity}
        return try V15ParkingMetalFrameEncoder(plan:frame,loaded:loaded,command:command)
    }
}
#endif
