import Foundation

/// Diagnostic ownership ledger. One serial owner must implement the issued
/// load/release operations. A reservation is not a GPU allocation receipt.
enum V15RoadResourceKind:Int,Hashable{case contact,near,far}
struct V15RoadResourceKey:Hashable{
    let cell:V8CellID
    let kind:V15RoadResourceKind
}
struct V15RoadResourceSpec:Equatable{
    let finalLimit:Int
    let staging:Int
}
struct V15RoadStreamDemand{
    let required:Set<V15RoadResourceKey>
    let optional:[V15RoadResourceKey]
    let missing:Set<V8CellID>
    let valid:Bool
}
struct V15RoadStreamPlanner{
    let region=V15PilotRegion(minCell:-4,maxCell:4,minMovement:-192,maxMovement:256)!
    let catalog:[V15RoadResourceKey:V15RoadResourceSpec]
    private var policies=[V8CellID:V15RoadLODPolicy]()
    private func distance(_ id:V8CellID,_ x:Double,_ z:Double)->Double{
        let lx=Double(id.x)*64,lz=Double(id.z)*64
        return hypot(max(0,max(lx-x,x-(lx+64))),max(0,max(lz-z,z-(lz+64))))
    }
    init(catalog:[V15RoadResourceKey:V15RoadResourceSpec]){self.catalog=catalog}
    mutating func demand(x:Double,z:Double,visualRadius:Double=240)->V15RoadStreamDemand{
        guard x.isFinite,z.isFinite,visualRadius.isFinite,(64...512).contains(visualRadius),
              x>=region.minMovement,x<region.maxMovement,z>=region.minMovement,z<region.maxMovement else{
            return .init(required:[],optional:[],missing:[],valid:false)
        }
        let halo=region.demand(x:x,z:z),critical=Set(halo)
        var required=Set<V15RoadResourceKey>(),missing=Set<V8CellID>()
        for id in halo{
            for kind in [V15RoadResourceKind.contact,.near]{
                let key=V15RoadResourceKey(cell:id,kind:kind)
                required.insert(key)
                if catalog[key]==nil{missing.insert(id)}
            }
        }
        var candidates=[(V15RoadResourceKey,Double)]()
        for j in -4...4{for i in -4...4{
            let id=V8CellID(x:Int32(i),z:Int32(j)),d=distance(id,x,z)
            var policy=policies[id] ?? V15RoadLODPolicy()!
            let far=V15RoadResourceKey(cell:id,kind:.far)
            let level=policy.update(distance:d,farReady:catalog[far] != nil,physicsCritical:critical.contains(id))
            policies[id]=policy
            guard !critical.contains(id),d<=visualRadius else{continue}
            let key=V15RoadResourceKey(cell:id,kind:level == .far ? .far:.near)
            if catalog[key] != nil{candidates.append((key,d))}
        }}
        candidates.sort{
            if $0.1 != $1.1{return $0.1<$1.1}
            if $0.0.cell.x != $1.0.cell.x{return $0.0.cell.x<$1.0.cell.x}
            return $0.0.cell.z<$1.0.cell.z
        }
        return .init(required:required,optional:candidates.map(\.0),missing:missing,valid:halo.count==9)
    }
}

struct V15RoadStreamLedger{
    struct Load:Equatable{
        let token:UInt64
        let key:V15RoadResourceKey
        let finalLimit,staging:Int
        var reservation:Int{finalLimit+staging}
    }
    struct Allocation:Equatable{
        let token:UInt64
        let key:V15RoadResourceKey
        let bytes:Int
        var lastFrame:UInt64
    }
    let budget:Int
    let catalog:[V15RoadResourceKey:V15RoadResourceSpec]
    private(set) var pending:Load?
    private(set) var active=[V15RoadResourceKey:Allocation]()
    private(set) var retired=[UInt64:Allocation]()
    private(set) var completedFrame:UInt64=0
    private(set) var submittedFrame:UInt64=0
    private(set) var demand=V15RoadStreamDemand(required:[],optional:[],missing:[],valid:false)
    private var nextToken:UInt64=1
    private var failed=Set<V15RoadResourceKey>()
    var resident:Int{active.values.reduce(0){$0+$1.bytes}}
    var retiring:Int{retired.values.reduce(0){$0+$1.bytes}}
    var charged:Int{resident+retiring+(pending?.reservation ?? 0)}
    var ready:Bool{
        demand.valid && demand.missing.isEmpty && !demand.required.isEmpty  &&
        demand.required.isSubset(of:Set(active.keys))
    }
    init?(budget:Int=128*1024*1024,catalog:[V15RoadResourceKey:V15RoadResourceSpec]){
        guard budget>0,budget<=1024*1024*1024,catalog.count<=243,
              catalog.allSatisfy({k,v in (-4...4).contains(k.cell.x)&&(-4...4).contains(k.cell.z) &&
                  v.finalLimit>0&&v.finalLimit<=budget&&v.staging>=0&&v.staging<=budget-v.finalLimit}) else{return nil}
        self.budget=budget;self.catalog=catalog
    }
    private func wanted(_ key:V15RoadResourceKey)->Bool{
        demand.required.contains(key)||demand.optional.contains(key)
    }
    private mutating func retire(_ key:V15RoadResourceKey){
        if let a=active.removeValue(forKey:key){retired[a.token]=a}
    }
    mutating func reconcile(_ next:V15RoadStreamDemand){
        // Reject malformed input, rather than allowing optional native
        // contact or duplicate near/far requests to change the contract.
        let valid=next.valid && next.required.allSatisfy{$0.kind != .far}  &&
            next.optional.allSatisfy{$0.kind != .contact && !next.required.contains($0)}  &&
            Set(next.optional).count==next.optional.count  &&
            Set(next.optional.map(\.cell)).count==next.optional.count  &&
            Set(next.optional.map(\.cell)).isDisjoint(with:Set(next.required.map(\.cell)))
        let old=demand
        demand=valid ? next:.init(required:[],optional:[],missing:[],valid:false)
        if old.required != demand.required || old.optional != demand.optional || old.valid != demand.valid{failed.removeAll()}
        // Keep an old visual variant as a fallback while its replacement
        // is loading. It remains charged and cannot satisfy a near
        // physics-critical requirement.
        let visualCells=Set((Array(demand.required)+demand.optional).filter{$0.kind != .contact}.map(\.cell))
        for key in Array(active.keys) where !wanted(key){
            if key.kind != .contact && visualCells.contains(key.cell){continue}
            retire(key)
        }
        // Never cancel accounting for an in-flight stale request.
        // Its completion must still be acknowledged by the resource owner.
    }
    private func order(_ a:V15RoadResourceKey,_ b:V15RoadResourceKey)->Bool{
        if a.kind != b.kind{return a.kind.rawValue<b.kind.rawValue}
        if a.cell.x != b.cell.x{return a.cell.x<b.cell.x}
        return a.cell.z<b.cell.z
    }
    mutating func begin()->Load?{
        guard pending==nil,demand.valid,nextToken<UInt64.max else{return nil}
        let critical=demand.required.sorted(by:order)
        let list=critical+demand.optional
        for key in list{
            guard active[key]==nil,!failed.contains(key),let spec=catalog[key] else{continue}
            // Avoid two versions of a cell that are both waiting on GPU
            // retirement. The owner must acknowledge actual release first.
            if retired.values.contains(where:{$0.key==key}){continue}
            let bytes=spec.finalLimit+spec.staging
            if charged>budget-bytes{
                // Prefer the complete high precision halo. Optional
                // rendering can be dropped without changing physics.
                if demand.required.contains(key){
                    let evict=active.keys.filter{!demand.required.contains($0)}.sorted(by:order)
                    for k in evict{retire(k)}
                    return nil
                }
                continue
            }
            let load=Load(token:nextToken,key:key,finalLimit:spec.finalLimit,staging:spec.staging)
            nextToken+=1;pending=load
            return load
        }
        return nil
    }
    /// Owner contract: all temporary allocations are released before this
    /// call, and actual final bytes do not exceed the issued hard limit.
    /// If allocation fails/exceeds limit, release it first and call fail.
    @discardableResult mutating func complete(_ load:Load,actualBytes:Int)->Bool{
        guard pending==load,actualBytes>0,actualBytes<=load.finalLimit else{return false}
        pending=nil
        let a=Allocation(token:load.token,key:load.key,bytes:actualBytes,lastFrame:0)
        if !wanted(load.key) || !demand.valid{
            retired[a.token]=a
            return false
        }
        active[load.key]=a
        if load.key.kind != .contact{
            let other=V15RoadResourceKey(cell:load.key.cell,kind:load.key.kind == .near ? .far:.near)
            retire(other)
        }
        return true
    }
    @discardableResult mutating func fail(_ load:Load)->Bool{
        guard pending==load else{return false}
        pending=nil
        if wanted(load.key){failed.insert(load.key)}
        return true
    }
    /// Return at most one visible version per cell. Use the desired level
    /// if ready, otherwise the still-owned old visual variant.
    var drawables:[Allocation]{
        let desired=(Array(demand.required)+demand.optional).filter{$0.kind != .contact}.sorted(by:order)
        return desired.compactMap{key in
            active[key] ?? active[V15RoadResourceKey(cell:key.cell,kind:key.kind == .near ? .far:.near)]
        }
    }
    /// Only serial command-queue fences are supported. Completion of
    /// frame N must imply every earlier frame is finished.
    @discardableResult mutating func submit(frame:UInt64,tokens:Set<UInt64>)->Bool{
        guard frame>submittedFrame,frame>completedFrame else{return false}
        let valid=Set(drawables.map(\.token))
        guard tokens.isSubset(of:valid) else{return false}
        for k in Array(active.keys){
            guard var a=active[k],tokens.contains(a.token) else{continue}
            a.lastFrame=frame;active[k]=a
        }
        submittedFrame=frame;return true
    }
    @discardableResult mutating func finish(frame:UInt64)->Bool{
        guard frame>=completedFrame,frame<=submittedFrame else{return false}
        completedFrame=frame;return true
    }
    var releasable:[Allocation]{
        retired.values.filter{$0.lastFrame<=completedFrame}.sorted{$0.token<$1.token}
    }
    /// The owner acknowledges only after dropping the actual GPU/native
    /// object. Returning a release candidate does not free its charge.
    @discardableResult mutating func acknowledgeRelease(_ token:UInt64)->Bool{
        guard let a=retired[token],a.lastFrame<=completedFrame else{return false}
        retired.removeValue(forKey:token);return true
    }
}
