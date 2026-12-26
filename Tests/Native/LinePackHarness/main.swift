import Foundation
let root = URL(fileURLWithPath: CommandLine.arguments[1],isDirectory:true)
let pack = try V8LinePack(directory:root)
let raw = try JSONSerialization.jsonObject(with:Data(contentsOf:root.appendingPathComponent("world-lines.index.json"))) as! [String:Any]
let chunks = raw["chunks"] as! [[String:Any]]
precondition(!chunks.isEmpty)
precondition(pack.indexedCells.count==chunks.count)
let first = chunks.first!
let id = V8CellID(x:Int32(first["x"] as! Int),z:Int32(first["z"] as! Int))
let chunk = try pack.read(id)
precondition(chunk.vertices.count == (first["count"] as! Int)*2)
precondition(chunk.vertices.allSatisfy{$0.x>=0 && $0.x<=64 && $0.y>=0 && $0.y<=64})
precondition(chunk.vertices.allSatisfy{$0.w>=0 && $0.w.rounded()==$0.w && $0.w<Float(raw["sourceCount"] as! Int)})
let empty = try pack.read(V8CellID(x:15625,z:15625)); precondition(empty.vertices.isEmpty)
let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at:tmp,withIntermediateDirectories:true)
defer { try? FileManager.default.removeItem(at:tmp) }
for name in ["world-lines.bin","world-lines.index.json"] {
    try FileManager.default.copyItem(at:root.appendingPathComponent(name),to:tmp.appendingPathComponent(name))
}
let fh = try FileHandle(forUpdating:tmp.appendingPathComponent("world-lines.bin"))
let original = try fh.read(upToCount:1)!.first!
try fh.seek(toOffset:0)
try fh.write(contentsOf:Data([original ^ 0xff]))
try fh.close()
let corrupt = try V8LinePack(directory:tmp)
do { _ = try corrupt.read(id); fatalError("corrupt chunk accepted") }
catch let e as V8PackError { print("Expected rejection: \(e.localizedDescription)") }
let store = V8LineStore(directory:root)
let demand = V8LineStore.Demand(id:id,priority:1)
var result = store.reconcile([demand],trim:false)
for _ in 0..<200 where result.chunks.isEmpty {
    Thread.sleep(forTimeInterval:0.01); result = store.reconcile([demand],trim:false)
}
precondition(result.error == nil && result.chunks.count == 1 && result.pending == 0)
result = store.reconcile([],trim:false)
precondition(result.resident == 0 && result.bytes == 0 && result.chunks.isEmpty)
print("V8 \(CommandLine.arguments.contains("--fixture") ? "checksum fixture" : "real line pack"): indexed read, checksum rejection, async residency and eviction PASS")

// A demand larger than the decoded-byte budget must be rejected before I/O.
let small = V8LineStore(directory:root,budget:1)
var bounded = small.reconcile([demand],trim:false)
for _ in 0..<200 where bounded.error == nil {
    Thread.sleep(forTimeInterval:0.01); bounded = small.reconcile([demand],trim:false)
}
precondition(bounded.error != nil && bounded.bytes == 0 && bounded.pending == 0)
print("V8 reservation: oversized active cell rejected before disk admission PASS")

// Candidate-only warm cache stays within budget, does not enter the visible
// set, expires at the deadline, and immediately purges on memory trim.
let generous=64*1024*1024
let warmStore=V8LineStore(directory:root,budget:generous,reserve:{_ in V8StreamPermit(finished:{},released:{})})
let absent=V8LineStore.Demand(id:V8CellID(x:15625,z:15625),priority:1)
var warm=warmStore.reconcile([demand],trim:false)
for _ in 0..<200 where warm.chunks.isEmpty || warm.pending>0{
    Thread.sleep(forTimeInterval:0.01);warm=warmStore.reconcile([demand],trim:false)
}
precondition(warm.activeReady && warm.bytes>0)
let instant=ProcessInfo.processInfo.systemUptime
let held=warmStore.reconcile([absent],trim:false,now:instant)
precondition(held.warmBytes==warm.bytes && held.chunks.allSatisfy{$0.id != id})
let hit=warmStore.reconcile([demand],trim:false,now:instant+0.1)
precondition(hit.activeReady && hit.pending==0 && hit.warmHits==1 && hit.warmBytes==0)
let heldAgain=warmStore.reconcile([absent],trim:false,now:instant+0.2)
precondition(heldAgain.warmBytes>0)
let expired=warmStore.reconcile([absent],trim:false,now:instant+2.3)
precondition(expired.warmBytes==0 && expired.bytes==0)
let reloaded=warmStore.reconcile([demand],trim:false)
precondition(reloaded.pending>0 || reloaded.activeReady)
var attempts=0
let delayed=V8LineStore(directory:root,reserve:{_ in
    attempts+=1
    return attempts==1 ? nil:V8StreamPermit(finished:{},released:{})
})
var recovered=delayed.reconcile([demand],trim:false)
precondition(recovered.openFailure==nil && recovered.admissionDeferrals==1)
for _ in 0..<300 where !recovered.activeReady{
    Thread.sleep(forTimeInterval:0.01);recovered=delayed.reconcile([demand],trim:false)
}
precondition(recovered.activeReady && recovered.openFailure==nil)
print("V13 PERF10 candidate warm cache: nonvisible reuse, expiry and recoverable open denial PASS")

var trimLoaded=warmStore.reconcile([demand],trim:false)
for _ in 0..<200 where !trimLoaded.activeReady{
    Thread.sleep(forTimeInterval:0.01);trimLoaded=warmStore.reconcile([demand],trim:false)
}
precondition(trimLoaded.activeReady)
let trimNow=ProcessInfo.processInfo.systemUptime
precondition(warmStore.reconcile([absent],trim:false,now:trimNow).warmBytes>0)
let trimmedWarm=warmStore.reconcile([absent],trim:true,now:trimNow+0.01)
precondition(trimmedWarm.warmBytes==0 && trimmedWarm.bytes==0 && trimmedWarm.activeReady)

var reads=0
let retryStore=V8LineStore(directory:root,reserve:{bytes in
    if bytes>0{reads+=1;if reads==1{return nil}}
    return V8StreamPermit(finished:{},released:{})
})
var retryNow=ProcessInfo.processInfo.systemUptime
var retry=retryStore.reconcile([demand],trim:false,now:retryNow)
for _ in 0..<200 where retry.admissionDeferrals==0{
    Thread.sleep(forTimeInterval:0.001);retryNow=ProcessInfo.processInfo.systemUptime
    retry=retryStore.reconcile([demand],trim:false,now:retryNow)
}
precondition(retry.admissionDeferrals==1 && reads==1 && !retry.activeReady)
for _ in 0..<20{_=retryStore.reconcile([demand],trim:false,now:retryNow)}
precondition(reads==1)
retry=retryStore.reconcile([demand],trim:false,now:retryNow+0.010)
precondition(reads==1)
retry=retryStore.reconcile([demand],trim:false,now:retryNow+0.017)
precondition(reads==2)
for _ in 0..<200 where !retry.activeReady{
    Thread.sleep(forTimeInterval:0.01);retry=retryStore.reconcile([demand],trim:false,now:retryNow+0.2)
}
precondition(retry.activeReady && reads==2 && retry.openFailure==nil)
print("V13 PERF10 pressure trim and bounded read admission retry PASS")

// Expiry still applies if the next reconcile both observes expiry and
// promotes the same cell directly to active demand (no intermediate poll).
var direct=warmStore.reconcile([demand],trim:false)
for _ in 0..<200 where !direct.activeReady{
    Thread.sleep(forTimeInterval:0.01);direct=warmStore.reconcile([demand],trim:false)
}
precondition(direct.activeReady && direct.bytes>0)
let directNow=ProcessInfo.processInfo.systemUptime
let directWarm=warmStore.reconcile([absent],trim:false,now:directNow)
precondition(directWarm.warmBytes>0)
let directExpired=warmStore.reconcile([demand],trim:false,now:directNow+2.1)
precondition(!directExpired.activeReady && directExpired.pending==1 && directExpired.warmBytes==0)
precondition(directExpired.warmHits==directWarm.warmHits && directExpired.evictions>=directWarm.evictions+1)
print("V13 PERF10 direct reactivation after warm TTL: no expired reuse PASS")


// Deterministic policy: active requests bypass an optional cooldown,
// but repeated active denial is rate limited and capped at 100 ms.
do{
    var policy=V15StreamRetryPolicy()
    policy.denied(now:10,critical:false)
    precondition(!policy.allows(now:10.01,critical:false))
    precondition(policy.allows(now:10.01,critical:true))
    var now=10.01
    for interval in [1.0/60,2.0/60,4.0/60,0.1,0.1]{
        policy.denied(now:now,critical:true)
        precondition(abs(policy.deadline-now-interval)<1e-10)
        precondition(!policy.allows(now:now+interval/2,critical:true))
        precondition(!policy.allows(now:now+interval/2,critical:false))
        now=policy.deadline
        precondition(policy.allows(now:now,critical:true))
    }
    policy.reset()
    precondition(policy.deadline==0 && policy.urgentFailures==0)
}

// Compare exact ordered results (not sets) at cell and pressure boundaries,
// varying input order and priority. Four memo entries are independent.
do{
    var cache=V15VisualCoverageCache()
    let near=[V8LineStore.Demand(id:.init(x:-1,z:0),priority:1),
              .init(id:.init(x:0,z:0),priority:3,rank:7)]
    let layers:[V15VisualCoverageCache.Layer]=[.mass,.ground,.street,.skyline]
    for layer in layers{
        let expected=layer == .skyline ? V9VisualCoverage.skyline(x:-1,z:1,pressure:0):
            V9VisualCoverage.demands(near:near,x:-1,z:1,radius:9,pressure:0)
        precondition(cache.demands(layer:layer,near:near,x:-1,z:1,radius:9,pressure:0)==expected)
        for _ in 0..<120{
            precondition(cache.demands(layer:layer,near:near,x:-2,z:2,radius:9,pressure:0)==expected)
        }
    }
    precondition(cache.hits==480 && cache.rebuilds==4)
    for pressure in [UInt32(0),1,2,3]{
        for radius in [4,6,9,12]{
            for x in [-256.01,-256,-64.01,-64,-0.01,0,63.99,64,255.99,256]{
                for layer in layers{
                    let input=pressure==1 ? Array(near.reversed()):near
                    let actual=cache.demands(layer:layer,near:input,x:x,z:-x,radius:radius,pressure:pressure)
                    let expected=layer == .skyline ? V9VisualCoverage.skyline(x:x,z:-x,pressure:pressure):
                        V9VisualCoverage.demands(near:input,x:x,z:-x,radius:radius,pressure:pressure)
                    precondition(actual==expected)
                }
            }
        }
    }
    precondition(cache.demands(layer:.mass,near:near,x:.nan,z:0,radius:9,pressure:0)==near)
    precondition(cache.demands(layer:.skyline,near:near,x:.infinity,z:0,radius:0,pressure:0).isEmpty)
}
print("V15 STREAM fast retry and exact visual coverage memoization PASS")


// Read ordering is independent of geometry membership, never promotes a
// predicted tile into native active/resident or invents a read demand.
do{
    let active=V8LineStore.Demand(id:.init(x:0,z:0),priority:1)
    let resident=V8LineStore.Demand(id:.init(x:-2,z:0),priority:2)
    let visual=V8LineStore.Demand(id:.init(x:-4,z:0),priority:2)
    let forward=V8LineStore.Demand(id:.init(x:3,z:0),priority:3)
    let forwardVisual=V8LineStore.Demand(id:.init(x:2,z:0),priority:2)
    let cached=V8LineStore.Demand(id:.init(x:4,z:0),priority:4)
    let baseline=[active,visual,forwardVisual,resident,forward,cached]
    let hints=V15StreamReadHints(resident:[resident.id],
        corridor:[forward.id:2,forwardVisual.id:1,cached.id:0])
    precondition(hints.ordered(baseline)==[active,resident,forwardVisual,forward,visual,cached])
    precondition(V15StreamReadHints().ordered(baseline)==baseline)
    precondition(hints.ordered([active])==[active])
    var planner=V15StreamReadPlanner()
    let east=planner.hints(x:32,z:32,vx:64,vz:0,native:[resident],pressure:0)
    precondition(east.resident==[resident.id])
    precondition(east.corridor[.init(x:3,z:0)] != nil)
    precondition(east.corridor[.init(x:-3,z:0)]==nil)
    precondition(east.corridor.count<=81)
    let same=planner.hints(x:33,z:33,vx:65,vz:0,native:[resident],pressure:0)
    precondition(same==east && planner.hits==1 && planner.rebuilds==1)
    let west=planner.hints(x:32,z:32,vx:-64,vz:0,native:[resident],pressure:0)
    precondition(west.corridor[.init(x:-3,z:0)] != nil)
    precondition(west.corridor[.init(x:3,z:0)]==nil)
    let stop=planner.hints(x:32,z:32,vx:0,vz:0,native:[resident],pressure:0)
    precondition(stop.resident==[resident.id] && stop.corridor.isEmpty)
    let diagonal=planner.hints(x:-0.01,z:-0.01,vx:-48,vz:-48,native:[],pressure:0)
    precondition(diagonal.corridor[.init(x:-3,z:-3)] != nil)
    let coarse=planner.hints(x:32,z:32,vx:64,vz:0,native:[resident],pressure:0,coarse:true)
    precondition(coarse.resident.isEmpty && coarse.corridor.count<=81)
    precondition(planner.hints(x:32,z:32,vx:64,vz:0,native:[resident],pressure:1) == .init())
    precondition(planner.hints(x:.nan,z:0,vx:0,vz:0,native:[],pressure:0) == .init())
    precondition(planner.hints(x:0,z:0,vx:.infinity,vz:0,native:[],pressure:0) == .init())
    for x in [-999999.0,-64,-0.01,0,63.99,999999]{
        for vx in [-1000.0,-64,0,64,1000]{
            let next=planner.hints(x:x,z:-x,vx:vx,vz:vx,native:[],pressure:0)
            precondition(next.corridor.count<=81)
            let order=next.ordered(baseline)
            precondition(order.count==baseline.count && order.first==active)
            precondition(Set(order.map(\.id))==Set(baseline.map(\.id)))
        }
    }
}
print("V15 STREAM native-resident precedence, directional IO hints, reversal, pressure and bounded prediction PASS")


// Exact layer/cell/revision identity, stable physical-first batches and
// bounded bytes. Large valid chunks retain a dedicated full reservation
// rather than losing geometry or falling into an unserviceable queue.
do{
    func item(_ layer:V15MeshUploadLayer,_ x:Int32,_ revision:String="v1",_ count:Int=3)->V15MeshUploadItem{
        .init(layer:layer,chunk:.init(id:.init(x:x,z:0),
            vertices:Array(repeating:SIMD4<Float>(0,0,0,0),count:count),revision:revision))
    }
    let g=item(.ground,1),s=item(.scenery,1),road=item(.street,1),old=item(.ground,1,"old")
    let keys=Set([g.key,s.key,road.key])
    precondition(keys.count==3)
    precondition(V15MeshUploadBatch.accepts(g.key,epoch:8,currentEpoch:8,wanted:keys))
    precondition(!V15MeshUploadBatch.accepts(old.key,epoch:8,currentEpoch:8,wanted:keys))
    precondition(!V15MeshUploadBatch.accepts(g.key,epoch:7,currentEpoch:8,wanted:keys))
    precondition(!V15MeshUploadBatch.accepts(g.key,epoch:8,currentEpoch:8,wanted:[s.key]))
    let ordered=V15MeshUploadBatch.select([s,road,g],physical:[g.chunk.id])
    precondition(ordered.map(\.key)==[g.key,s.key,road.key])
    let many=(0..<20).map{item(.ground,Int32($0))}
    precondition(V15MeshUploadBatch.select(many,physical:[]).count==8)
    let large=item(.ground,0,"large",600_000)
    let dedicated=V15MeshUploadBatch.select([large,s],physical:[])
    precondition(dedicated.count==1 && dedicated.first?.key==large.key)
    let half=item(.scenery,2,"half",300_000)
    let bounded=V15MeshUploadBatch.select([half,half,s],physical:[])
    precondition(bounded.count==1 && bounded.reduce(0){$0+$1.bytes}<=V15MeshUploadBatch.softBytes)
    precondition(V15MeshUploadBatch.select([],physical:[]).isEmpty)
}
print("V15 MESH exact layer/revision admission and bounded physical-first upload batches PASS")


// An opened pack shares one table identity across cells, while distinct
// pack generations and layers never reuse a stale GPU descriptor table.
do{
    let descriptor=V11MaterialDescriptor(family:"standard",baseRGB:0,legacyRGB:0,emissiveRGB:0,
        roughness:0.5,metalness:0,opacity:1,alphaTest:0,emissiveIntensity:0,side:0,
        transparent:false,nodeColor:false,nodeEmission:false,textureReferenced:false,parameters:[:])
    func make(_ id:Int32,_ layer:V15MeshUploadLayer,_ revision:String)->V15MeshUploadItem{
        .init(layer:layer,chunk:.init(id:.init(x:id,z:0),
            vertices:Array(repeating:SIMD4<Float>.zero,count:3),materialIDs:[0],
            materialTable:[descriptor],attributes:Data(repeating:0,count:36),revision:"cell-\(id)",materialRevision:revision))
    }
    let a=make(1,.ground,"pack-A"),b=make(2,.ground,"pack-A")
    let other=make(3,.scenery,"pack-A"),changed=make(4,.ground,"pack-B")
    precondition(a.needsMaterial && a.materialIDBytes==2 && a.materialTableBytes==128)
    let base=[a,b].reduce(0){$0+$1.chunk.residentBytes+$1.bytes}
    precondition(V15MeshUploadBatch.reservation([a,b],residentTables:[])==base+256)
    precondition(V15MeshUploadBatch.reservation([a,b],residentTables:[.init(layer:.ground,revision:"pack-A")])==base)
    let all=[a,b,other,changed]
    let raw=all.reduce(0){$0+$1.chunk.residentBytes+$1.bytes}
    precondition(V15MeshUploadBatch.reservation(all,residentTables:[])==raw+3*256)
    let street=make(1,.street,"pack-A")
    precondition(!street.needsMaterial && street.materialTableBytes==0 && street.materialIDBytes==0)
}
print("V15 MESH shared descriptor table generation and exact reservation PASS")


// Coarse demand memoization is identical to the old square-ring enumeration,
// including negative boundaries and trim; invalid coordinates fail closed.
do{
    var cache=V15CoarseDemandCache()
    func old(_ x:Double,_ z:Double,_ pressure:UInt32)->[V8LineStore.Demand]{
        let cx=Int32(floor(x/256)),cz=Int32(floor(z/256))
        let radius=pressure>=2 ? 1:pressure==1 ? 3:4
        var result=[V8LineStore.Demand]()
        for dx in -radius...radius{for dz in -radius...radius{
            let d=max(abs(dx),abs(dz))
            result.append(.init(id:.init(x:cx+Int32(dx),z:cz+Int32(dz)),priority:d<=1 ? 1:d<=3 ? 2:3))
        }}
        return result
    }
    for x in [-512.01,-256,-0.01,0,255.99,256,999999]{
        for p in [UInt32(0),1,2,3]{
            precondition(cache.demands(x:x,z:-x,pressure:p)==old(x,-x,p))
        }
    }
    let first=cache.demands(x:10,z:10,pressure:0)
    let hits=cache.hits
    for i in 0..<120{precondition(cache.demands(x:10+Double(i),z:10,pressure:0)==first)}
    precondition(cache.hits==hits+120)
    precondition(cache.demands(x:.nan,z:0,pressure:0).isEmpty)
}
do{
    func record(_ id:UInt32,_ tag:Float)->[SIMD4<Float>]{
        [SIMD4(tag,0,0,0),SIMD4(1,2,3,0),SIMD4(Float(id),0,0,0),.zero]
    }
    let a=V8LineChunk(id:.init(x:0,z:0),vertices:record(1,10)+record(2,20),revision:"a")
    let b=V8LineChunk(id:.init(x:1,z:0),vertices:record(2,99)+record(3,30),revision:"b")
    let changed=V8LineChunk(id:a.id,vertices:a.vertices,revision:"new")
    precondition(V15BoroughSourceAssembly.build([a,b])==record(1,10)+record(2,20)+record(3,30))
    precondition(V15BoroughSourceAssembly.build([b,a])==record(2,99)+record(3,30)+record(1,10))
    precondition(V15BoroughSourceAssembly.build([]).isEmpty)
    precondition(V15BoroughSourceKey([a,b]) != V15BoroughSourceKey([b,a]))
    precondition(V15BoroughSourceKey([a,b]) != V15BoroughSourceKey([changed,b]))
    precondition(V15BoroughSourceKey([a,b]) == V15BoroughSourceKey([a,b]))
}
print("V15 COARSE exact coverage memoization, ordered borough source identity and dedup PASS")


// Complete visible terrain requires matching per-cell revision and the
// sidecar receipt, but authenticated empty chunks allocate nothing.
do{
    let id=V8CellID(x:3,z:-4)
    let empty=V8LineChunk(id:.init(x:4,z:-4),vertices:[])
    let mesh=V8LineChunk(id:id,vertices:Array(repeating:SIMD4<Float>.zero,count:3),revision:"v1")
    let descriptor=V11MaterialDescriptor(family:"standard",baseRGB:0,legacyRGB:0,emissiveRGB:0,
        roughness:0.5,metalness:0,opacity:1,alphaTest:0,emissiveIntensity:0,side:0,
        transparent:false,nodeColor:false,nodeEmission:false,textureReferenced:false,parameters:[:])
    let shaded=V8LineChunk(id:id,vertices:mesh.vertices,materialIDs:[0],materialTable:[descriptor],
        attributes:Data(repeating:0,count:36),revision:"v2",materialRevision:"table")
    precondition(V15TerrainUploadGate.ready([empty],installed:[:],materialReady:[]))
    precondition(!V15TerrainUploadGate.ready([mesh,empty],installed:[:],materialReady:[]))
    precondition(V15TerrainUploadGate.ready([mesh,empty],installed:[id:"v1"],materialReady:[]))
    precondition(!V15TerrainUploadGate.ready([shaded],installed:[id:"v1"],materialReady:[id]))
    precondition(!V15TerrainUploadGate.ready([shaded],installed:[id:"v2"],materialReady:[]))
    precondition(V15TerrainUploadGate.ready([shaded,empty],installed:[id:"v2"],materialReady:[id]))
}
print("V15 TERRAIN exact geometry and material receipt gate PASS")


// Candidate borough residency is independent of the camera. Duplicate
// membership must carry the exact same four-vector original record.
do{
    func record(_ id:UInt32,_ tag:Float)->[SIMD4<Float>]{
        [SIMD4(tag,0,0,0),SIMD4(1,2,3,0),SIMD4(Float(id),0,0,0),.zero]
    }
    let a=V8LineChunk(id:.init(x:0,z:0),vertices:record(1,10)+record(2,20),revision:"a")
    let b=V8LineChunk(id:.init(x:1,z:0),vertices:record(2,20)+record(3,30),revision:"b")
    let empty=V8LineChunk(id:.init(x:2,z:0),vertices:[])
    let bad=V8LineChunk(id:b.id,vertices:record(2,99)+record(3,30),revision:"bad")
    let selected=V15BoroughResidentSource.select([a,empty,b])
    precondition(V15BoroughSourceKey(selected)==V15BoroughSourceKey([a,b]))
    precondition(V15BoroughResidentSource.assemble(selected)==record(1,10)+record(2,20)+record(3,30))
    precondition(V15BoroughResidentSource.assemble([b,a])==record(2,20)+record(3,30)+record(1,10))
    precondition(V15BoroughResidentSource.assemble([a,bad])==nil)
    precondition(V15BoroughResidentSource.assemble([])==[])
    let malformed=V8LineChunk(id:a.id,vertices:[.zero],revision:"malformed")
    precondition(V15BoroughResidentSource.assemble([malformed])==nil)
    let key=V15BoroughSourceKey(selected)
    for i in 0..<360{
        // Camera motion and changed demand rank must not restart an
        // identical source assembly; exact data and revisions still matter.
        let incoming=i%2==0 ? [a,empty,b]:[b,empty,a]
        let canonical=V15BoroughResidentSource.select(incoming)
        precondition(V15BoroughSourceKey(canonical)==key)
        precondition(V15BoroughResidentSource.assemble(canonical)==record(1,10)+record(2,20)+record(3,30))
    }
    precondition(V15BoroughSourceKey(V15BoroughResidentSource.select([bad,a])) != key)
    precondition(V15BoroughResidentSource.assemble(V15BoroughResidentSource.select([bad,a]))==nil)
    precondition(V15BoroughSourceKey(V15BoroughResidentSource.select([b])) != key)
}
print("V15 BOROUGH camera-independent residency, original record equality and invalidation PASS")


// Production item construction and exact GPU receipt checks use one tested
// portable contract. A revision alone cannot claim a missing buffer.
do{
    let id=V8CellID(x:10,z:11)
    let descriptor=V11MaterialDescriptor(family:"standard",baseRGB:0,legacyRGB:0,emissiveRGB:0,
        roughness:0.5,metalness:0,opacity:1,alphaTest:0,emissiveIntensity:0,side:0,
        transparent:false,nodeColor:false,nodeEmission:false,textureReferenced:false,parameters:[:])
    let chunk=V8LineChunk(id:id,vertices:Array(repeating:SIMD4<Float>.zero,count:3),
        materialIDs:[0],materialTable:[descriptor],attributes:Data(repeating:0,count:36),
        revision:"mesh",materialRevision:"table")
    let empty=V8LineChunk(id:.init(x:0,z:0),vertices:[])
    let items=V15MeshUploadBatch.items(ground:[chunk,empty],scenery:[chunk],street:[chunk])
    precondition(items.map(\.layer)==[.ground,.ground,.scenery,.street])
    precondition(items.map{$0.chunk.id}==[id,empty.id,id,id])
    precondition(V15MeshUploadBatch.items(ground:[],scenery:[],street:[]).isEmpty)
    let tables=V15MeshUploadBatch.tableKeys(items)
    precondition(tables==[.init(layer:.ground,revision:"table"),.init(layer:.scenery,revision:"table")])
    precondition(V15MeshUploadBatch.tableKeys([items[3]]).isEmpty)
    precondition(V15MeshUploadBatch.ready(items[0],revision:"mesh",geometry:true,attributes:true,material:true))
    precondition(!V15MeshUploadBatch.ready(items[0],revision:"stale",geometry:true,attributes:true,material:true))
    precondition(!V15MeshUploadBatch.ready(items[0],revision:"mesh",geometry:false,attributes:true,material:true))
    precondition(!V15MeshUploadBatch.ready(items[0],revision:"mesh",geometry:true,attributes:false,material:true))
    precondition(!V15MeshUploadBatch.ready(items[0],revision:"mesh",geometry:true,attributes:true,material:false))
    precondition(V15MeshUploadBatch.ready(items[1],revision:nil,geometry:false,attributes:false,material:false))
    precondition(V15MeshUploadBatch.ready(items[3],revision:"mesh",geometry:true,attributes:false,material:false))
}
print("V15 MESH production ordered construction, table capture and exact buffer readiness PASS")


// Exact production direct-write contract and capacity guards.
do{
    func record(_ id:UInt32,_ tag:Float)->[SIMD4<Float>]{
        [SIMD4(tag,0,0,0),SIMD4(1,2,3,0),SIMD4(Float(id),0,0,0),.zero]
    }
    let a=V8LineChunk(id:.init(x:0,z:0),vertices:record(1,10)+record(2,20),revision:"a")
    let b=V8LineChunk(id:.init(x:1,z:0),vertices:record(2,20)+record(3,30),revision:"b")
    let expected=record(1,10)+record(2,20)+record(3,30)
    let plan=V15BoroughResidentSource.plan([a,b])!
    precondition(plan.count==3 && plan.vectorCount==12 && plan.bytes==192)
    let sentinel=SIMD4<Float>(-9,-8,-7,-6)
    for size in [plan.vectorCount-1,plan.vectorCount+1]{
        var wrong=Array(repeating:sentinel,count:size)
        precondition(!wrong.withUnsafeMutableBufferPointer{plan.write(to:$0)})
        precondition(wrong.allSatisfy{$0==sentinel})
    }
    var output=Array(repeating:sentinel,count:plan.vectorCount)
    precondition(output.withUnsafeMutableBufferPointer{plan.write(to:$0)})
    precondition(output==expected)
    precondition(output.withUnsafeBytes{Data($0)}==expected.withUnsafeBytes{Data($0)})
    let reverse=V15BoroughResidentSource.plan([b,a])!
    precondition(output.withUnsafeMutableBufferPointer{reverse.write(to:$0)})
    precondition(output==record(2,20)+record(3,30)+record(1,10))
    let empty=V15BoroughResidentSource.plan([])!
    var zero=[SIMD4<Float>]()
    precondition(empty.count==0 && empty.bytes==0 && zero.withUnsafeMutableBufferPointer{empty.write(to:$0)})
    let conflict=V8LineChunk(id:b.id,vertices:record(2,99),revision:"conflict")
    precondition(V15BoroughResidentSource.plan([a,conflict])==nil)
    let invalid=V8LineChunk(id:b.id,vertices:[.zero,.zero,SIMD4(Float.nan,0,0,0),.zero],revision:"invalid")
    precondition(V15BoroughResidentSource.plan([invalid])==nil)
}
print("V15 BOROUGH direct shared-storage write, exact bytes and bounded destination PASS")
