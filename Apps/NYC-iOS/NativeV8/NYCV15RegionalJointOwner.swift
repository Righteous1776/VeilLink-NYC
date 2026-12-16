#if canImport(Metal)
import Foundation
import Metal
import CryptoKit

/// Joint regional candidate residency. No default-world activation is
/// permitted here: platform precedence and primary/outer transitions
/// remain unqualified. All state is owned by one serial caller; only
/// immutable buffer references cross a render lease.
final class V15RegionalJointOwner {
    typealias Catalog=V15RegionalCandidateCatalog
    typealias Key=Catalog.Key
    typealias Visual=Catalog.ConnectedBatch
    typealias Receipt=V15RegionalNativeStage.CellReceipt
    enum Failure:Error,Equatable {
        case scope,stale,identity,budget,allocation,occupied,busy,native,notReady
    }
    static let maximumBudget:UInt64=128*1024*1024
    static let maximumCells=9
    static let maximumFrames=3

    struct BufferReceipt:Equatable {
        let bytes:Int
        let allocated:UInt64
        let sha256:String
    }
    struct Buffer {
        let object:MTLBuffer
        let receipt:BufferReceipt
        /// Read-only diagnostic verification of shared storage; not
        /// invoked by normal render submission.
        func verifies() -> Bool {
            guard object.length==receipt.bytes,
                  UInt64(object.allocatedSize)==receipt.allocated else{return false}
            let value=Data(bytes:object.contents(),count:object.length)
            return SHA256.hash(data:value).map{String(format:"%02x",$0)}.joined()==receipt.sha256
        }
    }
    struct RoadPage {
        let vertices,indices,faces,materials:Buffer
        let triangles:Int
        var buffers:[Buffer]{[vertices,indices,faces,materials]}
    }
    struct GPUCell {
        let key:Key
        let contact:Receipt
        let terrainVertices,terrainIndices:Buffer
        let terrainTriangles:Int
        let road:[RoadPage]
        let foundationVertices:Buffer
        let foundationIndices:Buffer?
        let foundationMode:V15FlatLayer.Mode
        let foundationTriangles:Int
        let visualSHA256:String
        var buffers:[Buffer]{
            [terrainVertices,terrainIndices]+road.flatMap(\.buffers)+[foundationVertices]+(foundationIndices.map{[$0]} ?? [])
        }
        var bytes:UInt64{buffers.reduce(0){$0+$1.receipt.allocated}}
        var triangles:Int{terrainTriangles+road.reduce(0){$0+$1.triangles}+foundationTriangles}
        func verifies()->Bool{buffers.allSatisfy{$0.verifies()}}
    }
    // Public snapshots contain only immutable receipts. Retaining a
    // historical snapshot cannot retain native or GPU payload allocations.
    struct CellSummary:Equatable {
        let key:Key
        let contact:Receipt
        let visualSHA256:String
        let triangles:Int
        let bytes:UInt64
    }
    struct Snapshot {
        let epoch,generation:UInt64
        let cells:[CellSummary]
        let cpuBytes,nativeBytes,gpuBytes:UInt64
        let reusedGPUBytes:UInt64
        let peakBytes:UInt64
        let sourceIdentity:String
        var keys:Set<Key>{Set(cells.map(\.key))}
        var triangles:Int{cells.reduce(0){$0+$1.triangles}}
        var totalResidentBytes:UInt64{cpuBytes+nativeBytes+gpuBytes}
        let defaultWorldActive=false
    }
    struct FrameLease {
        fileprivate let owner:UUID
        fileprivate let token:UInt64
        let snapshot:Snapshot
    }
    struct Request:Equatable {
        fileprivate let owner:UUID
        let epoch,baseGeneration,sequence:UInt64
        let keys:[Key]
    }
    struct Demand {
        let request:Request
    }
    fileprivate struct Payload {
        let visual:Visual
        let native:V15RegionalNativeStage
        let cells:[GPUCell]
        let cpuBytes,gpuBytes,peakBytes,reusedGPUBytes:UInt64
        let identity:String
    }
    /// Metadata may outlive a request, but the owner revokes its payload
    /// on supersession, suspension, successful commit or teardown.
    final class Prepared {
        fileprivate let request:Request
        fileprivate var payload:Payload?
        let keys:Set<Key>
        let visualTriangles,nativeTriangles:Int
        let combinedPeak:UInt64
        let visualIdentity:String
        fileprivate init(request:Request,payload:Payload){
            self.request=request;self.payload=payload
            keys=Set(payload.cells.map(\.key))
            visualTriangles=payload.cells.reduce(0){$0+$1.triangles}
            nativeTriangles=payload.native.originalReceipts.reduce(0){$0+$1.triangles}
            combinedPeak=payload.peakBytes;visualIdentity=payload.identity
        }
        var hasPayload:Bool{payload != nil}
        func verifiesGPU()->Bool{payload?.cells.allSatisfy{$0.verifies()} ?? false}
        fileprivate func discard(){payload=nil}
    }
    private let identity=UUID()
    private let world:OpaquePointer
    // Opt-in isolated observer. Never restore or move the application's
    // live player through this candidate world.
    struct ObserverSeed {
        let x,z:Double
        var supportReference:Double?=nil
        var preferredLayer:UInt32=0
    }
    typealias Semantics=V15RegionalFoundationVisual.SemanticCatalog
    struct Support:Equatable{
        let height:Double
        let layer,ordinal:UInt32
    }
    struct Observer:Equatable {
        let x,z,vx,vz,groundY,distance:Double
        let tick:UInt64
        let ready:Bool
        let blocked:UInt32
    }
    private let observerEnabled:Bool
    private let observerSeed:ObserverSeed?
    private let semantics:Semantics?
    private let allowedSupport:UInt32
    private var supportChoice:NYCSupportChoice?
    var observerSupport:Support?{
        supportChoice.map{.init(height:$0.height,layer:$0.layer,ordinal:$0.ordinal)}
    }
    private let bridge=V8PhysicsBridge()
    private let catalog:Catalog
    private let device:MTLDevice
    private let budget:UInt64
    private var previous:Visual?
    private var liveCells=[GPUCell]()
    private var prepared:Prepared?
    // One worker flight includes its completion mailbox. Supersession
    // invalidates admission but does not pretend the old allocation ended.
    private final class WorkFlight {
        let request:Request
        private let lock=NSLock()
        private var result:Result<Prepared,Error>?
        init(_ request:Request){self.request=request}
        func finish(_ value:Result<Prepared,Error>){
            lock.lock();defer{lock.unlock()}
            precondition(result==nil);result=value
        }
        func take()->Result<Prepared,Error>?{
            lock.lock();defer{lock.unlock()}
            let value=result;result=nil;return value
        }
    }
    enum PreparationPoll{
        case idle,working,discarded,ready(Prepared),failed(Error)
    }
    private let workQueue=DispatchQueue(label:"nyc.v15.regional.joint.prepare",qos:.userInitiated)
    private var work:WorkFlight?
    var preparationInFlight:Bool{work != nil}
    private(set) var snapshot:Snapshot?
    private(set) var epoch:UInt64
    private(set) var generation:UInt64=0
    private var sequence:UInt64=0
    private var frameSequence:UInt64=0
    private struct Flight {
        let generation:UInt64
        var command:MTLCommandBuffer?
    }
    private var frames=[UInt64:Flight]()
    private var pending:Request?
    private(set) var suspended=false
    private(set) var stopped=false
    private(set) var commits:UInt64=0
    private(set) var rejections:UInt64=0
    var outstandingFrames:Int{frames.count}
    var pendingRequest:Request?{pending}

    init(catalog:Catalog,device:MTLDevice,epoch:UInt64,budget:UInt64,
        observer:ObserverSeed?=nil,semantics:Semantics?=nil,allowedSupport:UInt32=3)throws{
        guard epoch>0,budget>0,budget<=Self.maximumBudget else{throw Failure.budget}
        let semanticBytes=semantics?.residentReservation ?? 0
        guard semanticBytes>=0,UInt64(semanticBytes)<budget,
              allowedSupport>0,(allowedSupport & ~UInt32(7))==0 else{throw Failure.budget}
        if let observer{
            if semantics != nil{
                guard let reference=observer.supportReference,reference.isFinite,abs(reference)<=10000,
                      [UInt32(0),1,2,4].contains(observer.preferredLayer),
                      observer.preferredLayer==0 || allowedSupport&observer.preferredLayer != 0
                else{throw Failure.identity}
            }else if observer.supportReference != nil{throw Failure.identity}
            guard let cells=Self.observerFootprint(x:observer.x,z:observer.z),
                  cells.isDisjoint(with:catalog.primaryKeys) else{throw Failure.identity}
        }
        guard let world=nyc_world_create() else{throw Failure.allocation}
        if let observer,nyc_world_restore_observer(world,observer.x,observer.z)==0{
            nyc_world_destroy(world);throw Failure.native
        }
        observerEnabled=observer != nil;observerSeed=observer
        self.semantics=semantics;self.allowedSupport=allowedSupport
        self.world=world;self.catalog=catalog;self.device=device
        self.epoch=epoch;self.budget=budget
    }
    deinit{nyc_world_destroy(world)}
    private static func charge(_ bytes:UInt64,to total:inout UInt64,limit:UInt64)throws{
        guard total<=limit,bytes<=limit-total else{throw Failure.budget}
        total+=bytes
    }
    // Match the existing native walking footprint (0.30 m).
    static func observerFootprint(x:Double,z:Double)->Set<Key>?{
        let r=0.30
        guard x.isFinite,z.isFinite,x-r>=(-1536),x+r<1536,
              z-r>=(-1536),z+r<1536 else{return nil}
        var keys=Set<Key>()
        for cx in Int(floor((x-r)/64))...Int(floor((x+r)/64)){
            for cz in Int(floor((z-r)/64))...Int(floor((z+r)/64)){
                keys.insert(.init(x:cx,z:cz))
            }
        }
        return keys
    }
    private static func sha(_ data:Data)->String{
        SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()
    }
    /// Request only a connected bounded source set. A later request
    /// supersedes the previous one without altering committed residency.
    func request(_ keys:[Key])->Demand?{
        guard !stopped,!suspended,sequence<UInt64.max,
              !keys.isEmpty,keys.count<=Self.maximumCells,
              Set(keys).count==keys.count,keys.allSatisfy({$0.valid}),
              Set(keys).isDisjoint(with:catalog.primaryKeys) else{
            rejections+=1;return nil
        }
        // Only one outstanding staged payload. Supersession immediately
        // releases it even if an external diagnostic retains its metadata.
        prepared?.discard();prepared=nil
        sequence+=1
        let value=Request(owner:identity,epoch:epoch,baseGeneration:generation,sequence:sequence,keys:keys)
        pending=value
        return .init(request:value)
    }
    /// The worker consumes a captured demand, not mutable owner state.
    /// The old CPU payload is charged by existing catalog preparation;
    /// old native allocations and old GPU residency remain charged.
    private static func prepare(_ request:Request,previous:Visual?,oldNative:UInt64,oldGPU:UInt64,
        oldCells:[GPUCell],catalog:Catalog,device:MTLDevice,budget:UInt64,
        semantics:Semantics?)throws->Prepared{
        guard budget>0,budget<=maximumBudget else{throw Failure.budget}
        var oldCharge=oldNative
        try charge(oldGPU,to:&oldCharge,limit:budget)
        // Reserve old GPU/native allocations before any new CPU decode.
        // The catalog separately charges the old immutable CPU generation.
        let cpuLimit=Int(budget-oldCharge)
        let semanticBytes=semantics?.residentReservation ?? 0
        guard semanticBytes>=0,cpuLimit>semanticBytes else{throw Failure.budget}
        let visual=try catalog.prepareConnected(keys:request.keys,previous:previous,budget:cpuLimit-semanticBytes)
        let contact=try catalog.prepareContactCandidates(visual,semantics:semantics,budget:cpuLimit)
        let native=try V15RegionalNativeStage.prepare(catalog:catalog,visual:visual,contact:contact,
            budget:budget,existingNativeBytes:oldCharge)
        let nativeReceipts=Dictionary(uniqueKeysWithValues:native.originalReceipts.map{($0.key,$0)})
        // Conservatively retain the complete native-stage peak while GPU
        // allocation proceeds, rather than assuming transient release.
        var accounted=native.peakAccountedBytes
        var peak=accounted
        var gpuBytes:UInt64=0
        var reusedGPUBytes:UInt64=0
        let prior=Dictionary(uniqueKeysWithValues:oldCells.map{($0.key,$0)})
        func upload(_ data:Data,reuse:Buffer?=nil)throws->Buffer{
            guard !data.isEmpty else{throw Failure.identity}
            let raw=UInt64(data.count)
            var hashWorkspace=accounted
            try charge(raw,to:&hashWorkspace,limit:budget)
            peak=max(peak,hashWorkspace)
            let digest=sha(data)
            // The old allocation is already charged in oldGPU. Reuse only
            // the identical byte stream in the same source cell/role.
            if let reuse,reuse.receipt.sha256==digest,reuse.receipt.bytes==data.count,
               reuse.object.length==data.count,UInt64(reuse.object.allocatedSize)==reuse.receipt.allocated{
                try charge(reuse.receipt.allocated,to:&gpuBytes,limit:budget)
                try charge(reuse.receipt.allocated,to:&reusedGPUBytes,limit:budget)
                return reuse
            }
            let allowance=raw+65536
            var reserved=accounted
            try charge(allowance,to:&reserved,limit:budget)
            // Charge the possible Data copy and native buffer alignment
            // before upload; report the larger provisional peak.
            try charge(raw,to:&reserved,limit:budget)
            peak=max(peak,reserved)
            guard let object=data.withUnsafeBytes({p -> MTLBuffer? in
                guard let base=p.baseAddress else{return nil}
                return device.makeBuffer(bytes:base,length:p.count,options:.storageModeShared)
            }),object.length==data.count else{throw Failure.allocation}
            let actual=UInt64(object.allocatedSize)
            guard actual>=raw,actual<=allowance else{throw Failure.budget}
            try charge(actual,to:&accounted,limit:budget)
            try charge(actual,to:&gpuBytes,limit:budget)
            return .init(object:object,receipt:.init(bytes:data.count,allocated:actual,sha256:digest))
        }
        var cells=[GPUCell]()
        for cell in visual.visual.cells{
            guard let binding=nativeReceipts[cell.key],
                  cell.terrain.triangleCount==binding.terrainTriangles,
                  cell.roadReceipt.contactCandidates==binding.roadTriangles else{throw Failure.identity}
            let old=prior[cell.key].flatMap{$0.contact==binding ? $0:nil}
            let tv=try cell.terrain.vertices.withUnsafeBufferPointer{try upload(Data(buffer:$0),reuse:old?.terrainVertices)}
            let ti=try cell.terrain.indices.withUnsafeBufferPointer{try upload(Data(buffer:$0),reuse:old?.terrainIndices)}
            var road=[RoadPage]()
            for (index,page) in cell.road.enumerated(){
                let previous=old.flatMap{index<$0.road.count && $0.road[index].triangles==page.triangles ? $0.road[index]:nil}
                let row=try RoadPage(vertices:upload(page.vertices,reuse:previous?.vertices),
                    indices:upload(page.indices,reuse:previous?.indices),
                    faces:upload(page.faces,reuse:previous?.faces),
                    materials:upload(page.materials,reuse:previous?.materials),triangles:page.triangles)
                road.append(row)
            }
            let fv=try upload(cell.foundation.vertices,reuse:old?.foundationVertices)
            let fi=cell.foundation.indices.isEmpty ? nil:try upload(cell.foundation.indices,
                reuse:old?.foundationMode==cell.foundation.mode ? old?.foundationIndices:nil)
            guard road.count==cell.roadReceipt.pageCount,
                  road.reduce(0,{$0+$1.triangles})==cell.roadReceipt.triangles,
                  (fi==nil)==(cell.foundation.mode == .raw) else{throw Failure.identity}
            // Bind every uploaded buffer, in its exact role order, to
            // the native source identity and source cell.
            let buffers=[tv,ti]+road.flatMap(\.buffers)+[fv]+(fi.map{[$0]} ?? [])
            let bytes=Data((["regional-joint-visual-v1",binding.sourceSHA256,
                String(cell.key.x),String(cell.key.z),String(cell.foundation.mode.rawValue)]
                + buffers.map{$0.receipt.sha256}).joined(separator:"\n").utf8)
            let row=GPUCell(key:cell.key,contact:binding,terrainVertices:tv,terrainIndices:ti,
                terrainTriangles:cell.terrain.triangleCount,road:road,foundationVertices:fv,
                foundationIndices:fi,foundationMode:cell.foundation.mode,
                foundationTriangles:cell.foundation.triangles,visualSHA256:sha(bytes))
            guard row.triangles==cell.triangleCount else{throw Failure.identity}
            cells.append(row)
        }
        guard cells.map(\.key)==visual.keys,
              cells.reduce(UInt64(0),{$0+$1.bytes})==gpuBytes else{throw Failure.identity}
        let combined=sha(Data(cells.map(\.visualSHA256).joined(separator:"\n").utf8))
        return Prepared(request:request,payload:.init(visual:visual,native:native,cells:cells,
            cpuBytes:UInt64(visual.visual.retainedBytes+contact.semanticResidentBytes),gpuBytes:gpuBytes,
            peakBytes:peak,reusedGPUBytes:reusedGPUBytes,identity:combined))
    }
    // Synchronous exclusive-owner candidate entry; production worker
    // admission must preserve this single-staging contract.
    func prepare(_ demand:Demand)throws->Prepared{
        guard !stopped,!suspended,pending==demand.request else{throw Failure.stale}
        guard prepared==nil,work==nil else{throw Failure.busy}
        let value=try Self.prepare(demand.request,previous:previous,
            oldNative:snapshot?.nativeBytes ?? 0,oldGPU:snapshot?.gpuBytes ?? 0,
            oldCells:liveCells,catalog:catalog,device:device,budget:budget,semantics:semantics)
        prepared=value
        return value
    }
    /// Begin decoding on a single serial worker, using only immutable
    /// snapshots of the current generation. No live native-world access.
    /// Must be called by the same serial owner as request/commit.
    @discardableResult func beginPreparation(_ demand:Demand)->Bool{
        guard !stopped,!suspended,pending==demand.request,prepared==nil,work==nil else{return false}
        let flight=WorkFlight(demand.request)
        let request=demand.request,prior=previous,oldCells=liveCells
        let oldNative=snapshot?.nativeBytes ?? 0,oldGPU=snapshot?.gpuBytes ?? 0
        let catalog=self.catalog,device=self.device,budget=self.budget,semantics=self.semantics
        work=flight
        workQueue.async{
            let result=Result{
                try Self.prepare(request,previous:prior,oldNative:oldNative,oldGPU:oldGPU,
                    oldCells:oldCells,catalog:catalog,device:device,budget:budget,semantics:semantics)
            }
            flight.finish(result)
        }
        return true
    }
    /// Poll never waits on the worker. The single-flight reservation is
    /// released only when its real result has been taken and discarded
    /// or installed as the one outstanding prepared payload.
    func pollPreparation()->PreparationPoll{
        guard let flight=work else{return .idle}
        guard let result=flight.take() else{return .working}
        work=nil
        guard !stopped,!suspended,pending==flight.request,
              flight.request.epoch==epoch,flight.request.baseGeneration==generation else{
            if case .success(let value)=result{value.discard()}
            return .discarded
        }
        switch result{
        case .success(let value):
            guard prepared==nil else{value.discard();return .discarded}
            prepared=value;return .ready(value)
        case .failure(let error):
            pending=nil;return .failed(error)
        }
    }
    /// Cancel only future admission. Already-running worker data must
    /// still finish and be drained before another preparation starts.
    func cancelDemand(){
        prepared?.discard();prepared=nil;pending=nil
    }
    /// Keep the old render snapshot until all old-frame leases complete.
    /// No GPU wait is performed here. The caller can retry once drained.
    /// Changed occupied cells may never retire or be replaced.
    @discardableResult func commit(_ value:Prepared,occupied:Set<Key>)throws->Snapshot{
        guard !stopped,!suspended else{throw Failure.scope}
        guard prepared===value,let payload=value.payload,
              pending==value.request,value.request.owner==identity,
              value.request.epoch==epoch,value.request.baseGeneration==generation,
              generation<UInt64.max else{throw Failure.stale}
        guard frames.isEmpty else{throw Failure.busy}
        guard value.keys==Set(value.request.keys),payload.peakBytes<=budget,
              value.keys.isDisjoint(with:catalog.primaryKeys),
              occupied.allSatisfy({$0.valid}) else{throw Failure.identity}
        let prior=Dictionary(uniqueKeysWithValues:(snapshot?.cells ?? []).map{($0.key,$0)})
        let proposed=Dictionary(uniqueKeysWithValues:payload.cells.map{($0.key,$0)})
        let oldKeys=Set(prior.keys),newKeys=Set(proposed.keys)
        let shared=oldKeys.intersection(newKeys)
        // Reuse exact unchanged collision nodes, including occupied
        // shared cells. A different contact identity needs replacement.
        let replacements=Set(shared.filter{prior[$0]?.contact != proposed[$0]?.contact})
        let incoming=newKeys.subtracting(oldKeys).union(replacements)
        let retiring=oldKeys.subtracting(newKeys).union(replacements)
        var protectedOccupancy=occupied
        var seededSupport=supportChoice
        if observerEnabled{
            let position=nyc_world_stats(world)
            guard let footprint=Self.observerFootprint(x:position.x,z:position.z),
                  footprint.isSubset(of:newKeys) else{throw Failure.occupied}
            // A seed needs initial coverage, not an already-resident
            // lease. Once published, it is protected by actual position.
            if !oldKeys.isEmpty{
                guard footprint.isSubset(of:oldKeys) else{throw Failure.native}
                protectedOccupancy.formUnion(footprint)
            }else if semantics != nil{
                guard let seed=observerSeed,let reference=seed.supportReference,
                      let support=payload.native.seedSupport(x:position.x,z:position.z,
                          reference:reference,allowed:allowedSupport,preferred:seed.preferredLayer)
                else{throw Failure.native}
                seededSupport=support
            }
            if semantics != nil,seededSupport==nil{throw Failure.native}
        }
        guard incoming.union(retiring).isDisjoint(with:protectedOccupancy) else{throw Failure.occupied}
        guard incoming.isEmpty || payload.native.validates(incoming) else{throw Failure.native}
        // Verify that existing source and capacity match the Swift bridge
        // before allowing a same-key cell to retain native ownership.
        let installed=bridge.surveyedResidents
        guard installed.count==prior.count else{throw Failure.native}
        for (key,cell) in prior{
            let id=V8CellID(x:Int32(key.x),z:Int32(key.z))
            let native=nyc_world_physics_memory(world,id.x,id.z)
            guard let resident=installed[id],native.present != 0,
                  native.groundCount==UInt32(cell.contact.triangles),
                  resident.identity.sourceSHA256==cell.contact.sourceSHA256,
                  resident.nativeBytes==cell.contact.nativeBytes else{throw Failure.native}
        }
        let nativeBytes=payload.cells.reduce(UInt64(0)){$0+$1.contact.nativeBytes}
        var residentBytes=payload.cpuBytes
        try Self.charge(payload.gpuBytes,to:&residentBytes,limit:budget)
        try Self.charge(nativeBytes,to:&residentBytes,limit:budget)
        let summaries=payload.cells.map{CellSummary(key:$0.key,contact:$0.contact,
            visualSHA256:$0.visualSHA256,triangles:$0.triangles,bytes:$0.bytes)}
        let next=Snapshot(epoch:epoch,generation:generation+1,cells:summaries,
            cpuBytes:payload.cpuBytes,nativeBytes:nativeBytes,gpuBytes:payload.gpuBytes,
            reusedGPUBytes:payload.reusedGPUBytes,peakBytes:payload.peakBytes,sourceIdentity:payload.identity)
        if !incoming.isEmpty || !retiring.isEmpty{
            guard payload.native.commitDiagnosticResidency(to:world,bridge:bridge,epoch:epoch,
                baseRevision:bridge.surveyedRevision,incoming:incoming,retiring:retiring,
                protected:catalog.primaryKeys,occupied:protectedOccupancy,budget:budget)
            else{throw Failure.native}
        }
        // No fallible operations after native commit. No world step
        // occurs between the native transaction and the visual swap.
        liveCells=payload.cells;supportChoice=seededSupport
        snapshot=next;previous=payload.visual;generation=next.generation
        value.discard();prepared=nil
        pending=nil;commits+=1
        return next
    }
    func acquireFrame()->FrameLease?{
        guard !stopped,!suspended,let snapshot,snapshot.epoch==epoch,
              frames.count<Self.maximumFrames,frameSequence<UInt64.max else{return nil}
        frameSequence+=1;frames[frameSequence] = .init(generation:snapshot.generation,command:nil)
        return .init(owner:identity,token:frameSequence,snapshot:snapshot)
    }
    /// Borrow live buffers only under a current lease. The closure must
    /// not retain buffer objects outside encoding; the command buffer
    /// retains GPU resources until the matching completion is delivered.
    @discardableResult func withFrameCells(_ lease:FrameLease,_ encode:([GPUCell])->Void)->Bool{
        guard !stopped,!suspended,lease.owner==identity,
              let flight=frames[lease.token],flight.generation==generation,flight.command==nil,
              lease.snapshot.generation==generation,lease.snapshot.epoch==epoch else{return false}
        encode(liveCells);return true
    }
    func verifiesCurrentGPU()->Bool{
        guard !stopped,!suspended,let snapshot,snapshot.epoch==epoch,!liveCells.isEmpty else{return false}
        return liveCells.allSatisfy{$0.verifies()}
    }
    /// Bind the lease to the actual command buffer before submitting.
    /// The owner retains the command until its terminal state, so a
    /// caller cannot retire geometry merely by reporting a token.
    @discardableResult func submitFrame(_ lease:FrameLease,command:MTLCommandBuffer)->Bool{
        guard !stopped,!suspended,lease.owner==identity,
              var flight=frames[lease.token],flight.generation==generation,
              flight.command==nil,lease.snapshot.epoch==epoch,
              command.status == .notEnqueued,
              command.commandQueue.device.registryID==device.registryID else{return false}
        flight.command=command;frames[lease.token]=flight
        command.commit()
        return true
    }
    @discardableResult func completeFrame(_ lease:FrameLease)->Bool{
        guard lease.owner==identity,let flight=frames[lease.token],
              flight.generation==lease.snapshot.generation else{return false}
        if let command=flight.command{
            guard command.status == .completed || command.status == .error else{return false}
        }
        frames.removeValue(forKey:lease.token);return true
    }
    /// An encoding failure can release a reservation only before the
    /// command is submitted. Submitted commands require real retirement.
    @discardableResult func abandonFrame(_ lease:FrameLease)->Bool{
        guard lease.owner==identity,let flight=frames[lease.token],
              flight.generation==lease.snapshot.generation,flight.command==nil else{return false}
        frames.removeValue(forKey:lease.token);return true
    }
    /// Lifecycle changes discard prepared requests, not committed native
    /// ownership or in-flight buffer references. On resume only a new
    /// epoch-matching joint snapshot may authorize another render lease.
    @discardableResult func suspend(nextEpoch:UInt64)->Bool{
        guard !stopped,nextEpoch>epoch else{return false}
        prepared?.discard();prepared=nil
        suspended=true;pending=nil;epoch=nextEpoch
        return true
    }
    @discardableResult func resume(epoch value:UInt64)->Bool{
        guard !stopped,suspended,value==epoch,frames.isEmpty else{return false}
        suspended=false;return true
    }
    /// Query for the isolated candidate regression only. No player,
    /// vehicle, map or actor admission can derive from this result.
    func diagnosticGround(x:Double,z:Double)->Double?{
        guard !stopped,!suspended,snapshot?.epoch==epoch,
              x.isFinite,z.isFinite else{return nil}
        var y=0.0
        return nyc_world_actor_ground(world,x,z,&y)==UInt32(NYC_ACTOR_GROUND_SURVEYED) ? y:nil
    }
    /// Native collision/ground query used for the isolated walk candidate.
    /// No arbitrary coordinate changes are accepted after initialization.
    func probeWalk(x:Double,z:Double)->Double?{
        guard !stopped,!suspended,let snapshot,snapshot.epoch==epoch,
              let cells=Self.observerFootprint(x:x,z:z),cells.isSubset(of:snapshot.keys) else{return nil}
        let result=nyc_world_probe_walk(world,x,z)
        return result.ready != 0 && result.groundY.isFinite ? result.groundY:nil
    }
    /// Read-only exact layered census for the currently published cells.
    func supportLayers(x:Double,z:Double)->NYCSupportLayers?{
        guard semantics != nil,!stopped,!suspended,snapshot?.epoch==epoch else{return nil}
        var result=NYCSupportLayers()
        return nyc_world_support_layers(world,x,z,&result) != 0 ? result:nil
    }
    var observer:Observer?{
        guard observerEnabled,!stopped else{return nil}
        let position=nyc_world_stats(world),walk=nyc_world_walk_stats(world)
        return .init(x:position.x,z:position.z,vx:position.vx,vz:position.vz,
            groundY:supportChoice?.height ?? walk.groundY,distance:walk.distance,tick:position.tick,
            ready:walk.ready != 0,blocked:walk.blocked)
    }
    /// Real fixed-step native walking. A missing current footprint
    /// produces a hold, not a relocation or synthetic movement.
    @discardableResult func walk(x:Double,z:Double,seconds:Double)->Observer?{
        guard observerEnabled,!stopped,!suspended,let snapshot,snapshot.epoch==epoch,
              x.isFinite,z.isFinite,abs(x)<=1,abs(z)<=1,seconds.isFinite,
              seconds>0,seconds<=0.1,let before=observer,
              let footprint=Self.observerFootprint(x:before.x,z:before.z),
              footprint.isSubset(of:snapshot.keys) else{return nil}
        if semantics != nil{
            guard var support=supportChoice,
                  nyc_world_walk_step_layered(world,x,z,seconds,allowedSupport,&support) != 0 else{return nil}
            supportChoice=support
        }else{nyc_world_walk_step(world,x,z,seconds)}
        guard let after=observer,
              let final=Self.observerFootprint(x:after.x,z:after.z),
              final.isSubset(of:snapshot.keys) else{
            // Native walking must never exit its installed footprint.
            // Do not conceal an invariant failure by teleporting back.
            preconditionFailure("Native walking escaped committed coverage")
        }
        return after
    }
    /// Full teardown is explicit and requires GPU retirement; no new
    /// frames or requests are accepted afterwards.
    @discardableResult func stop()->Bool{
        guard !stopped,frames.isEmpty,work==nil else{return false}
        // Destroy native collision state before releasing its visual owner.
        guard nyc_world_restore_observer(world,0,0) != 0 else{return false}
        stopped=true;suspended=true;pending=nil
        prepared?.discard();prepared=nil
        bridge.resetAfterWorldRestore()
        snapshot=nil;previous=nil;supportChoice=nil;liveCells.removeAll()
        return true
    }
}
#endif
