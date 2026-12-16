import Foundation
import CryptoKit

/// Owns an isolated native world built from the existing, authenticated
/// regional CPU visual/contact pair. It does not publish physics into the
/// gameplay world, authorize actors, or qualify platform precedence.
/// Both the input bytes and the native capacity are accounted for.
/// The caller transfers ownership of this object to its exclusive worker.
final class V15RegionalNativeStage {
    typealias Catalog=V15RegionalCandidateCatalog
    typealias Key=Catalog.Key
    enum Invalid:Error,Equatable{
        case identity,budget,allocation,extent,nativeRejected,consumed
    }
    struct CellReceipt:Equatable{
        let key:Key
        let sourceSHA256:String
        let terrainTriangles,roadTriangles,groundObstacles,airObstacles:Int
        let nativeBytes:UInt64
        let padTriangles:Int
        let semanticRevision:String?
        var triangles:Int{terrainTriangles+roadTriangles+padTriangles}
        var layered:Bool{semanticRevision != nil}
    }
    private let world:OpaquePointer
    private(set) var resident:[Key:CellReceipt]
    let originalReceipts:[CellReceipt]
    let peakAccountedBytes:UInt64
    let inputReservation:UInt64
    let nativeBudget:UInt64
    // Even exact terrain and road support is not a qualified pad policy.
    let canActivateDefaultWorld=false
    private init(world:OpaquePointer,receipts:[CellReceipt],peak:UInt64,
                 inputReservation:UInt64,nativeBudget:UInt64){
        self.world=world;originalReceipts=receipts
        resident=Dictionary(uniqueKeysWithValues:receipts.map{($0.key,$0)})
        peakAccountedBytes=peak;self.inputReservation=inputReservation;self.nativeBudget=nativeBudget
    }
    deinit{nyc_world_destroy(world)}
    private static func bytes(_ r:NYCPhysicsMemoryReceipt)throws->UInt64{
        guard r.present != 0 else{throw Invalid.nativeRejected}
        var total:UInt64=0
        for part in [r.groundBytes,r.binBytes,r.obstacleBytes,r.airBytes,r.cellBytes]{
            let sum=total.addingReportingOverflow(part)
            guard !sum.overflow else{throw Invalid.budget}
            total=sum.partialValue
        }
        return total
    }
    private static func add(_ value:UInt64,to total:inout UInt64,limit:UInt64)throws{
        guard total<=limit,value<=limit-total else{throw Invalid.budget}
        total+=value
    }
    // Conservative pre-admission envelope: native vector growth, worst
    // allowed bin memberships, node/bin metadata plus transient Swift rows.
    // Native receipts subsequently charge actual vector capacities.
    private static func envelope(_ c:Catalog.ContactCell)throws->UInt64{
        let n=c.terrain.triangles+c.road.contactTriangles+(c.platform?.padTriangles ?? 0)
        guard (1...131072).contains(n),c.obstacles.ground.count<=8000,
              c.obstacles.air.count<=8000 else{throw Invalid.extent}
        let rows=UInt64(n)*UInt64(MemoryLayout<NYCGroundTriangle>.stride)
        let g=UInt64(c.obstacles.ground.count)*UInt64(MemoryLayout<NYCObstacle>.stride)
        let a=UInt64(c.obstacles.air.count)*UInt64(MemoryLayout<NYCAirObstacle>.stride)
        return (rows+g+a)*3 + 8*1024*1024 + 65536
    }
    /// Canonical byte identity excludes the storage transport generation.
    /// All binary fields are length framed and little endian; no Float32
    /// normalization, JSON number conversion or string interpolation.
    private static func digest(_ c:Catalog.ContactCell)->String{
        var sha=SHA256()
        func word(_ value:UInt32){
            var little=value.littleEndian
            withUnsafeBytes(of:&little){sha.update(data:Data($0))}
        }
        func data(_ value:Data){word(UInt32(value.count));sha.update(data:value)}
        func str(_ value:String){data(Data(value.utf8))}
        func box(_ b:V15RegionalFoundationVisual.ObstacleBox){
            for v in [b.id,b.x.bitPattern,b.z.bitPattern,b.halfX.bitPattern,b.halfZ.bitPattern,b.yaw.bitPattern]{word(v)}
        }
        str(c.platform==nil ? "NYC-regional-contact-binding-v1":"NYC-regional-contact-binding-v2-layered")
        word(UInt32(bitPattern:Int32(c.key.x)));word(UInt32(bitPattern:Int32(c.key.z)))
        str(c.terrain.sourceTileSHA256);str(c.road.receipt.terrainSHA256)
        str(c.road.receipt.worldGeometrySHA256);str(c.obstacles.receipt.terrainSHA256)
        word(UInt32(c.terrain.triangles));word(UInt32(c.road.contactTriangles))
        data(c.terrain.contact);data(c.road.contact)
        word(UInt32(c.obstacles.groups.count))
        for group in c.obstacles.groups{word(UInt32(group))}
        word(UInt32(c.obstacles.ground.count))
        for b in c.obstacles.ground{box(b)}
        word(UInt32(c.obstacles.air.count))
        for a in c.obstacles.air{box(a.box);word(a.minY.bitPattern);word(a.maxY.bitPattern)}
        if let platform=c.platform{
            str(platform.sourceSemanticSHA256)
            word(UInt32(platform.padTriangles));data(platform.positions)
            word(UInt32(platform.padGroups.count))
            for group in platform.padGroups{word(UInt32(group))}
        }
        return sha.finalize().map{String(format:"%02x",$0)}.joined()
    }
    private static func decode(_ bytes:Data,count:Int,into rows:inout [NYCGroundTriangle])throws{
        guard count>=0,count<=131072,bytes.count==count*36,
              rows.count<=131072-count else{throw Invalid.extent}
        try bytes.withUnsafeBytes{raw in
            func f(_ offset:Int)->Float{
                Float(bitPattern:UInt32(littleEndian:raw.loadUnaligned(fromByteOffset:offset,as:UInt32.self)))
            }
            for i in 0..<count{
                let o=i*36
                let a=f(o),b=f(o+4),c=f(o+8),d=f(o+12),e=f(o+16),g=f(o+20),h=f(o+24),j=f(o+28),k=f(o+32)
                guard a.isFinite,b.isFinite,c.isFinite,d.isFinite,e.isFinite,g.isFinite,h.isFinite,j.isFinite,k.isFinite else{throw Invalid.extent}
                rows.append(.init(ax:a,ay:b,az:c,bx:d,by:e,bz:g,cx:h,cy:j,cz:k))
            }
        }
    }
    static func prepare(catalog:Catalog,visual:Catalog.ConnectedBatch,
        contact:Catalog.ContactBatch,budget:UInt64,existingNativeBytes:UInt64=0)throws->V15RegionalNativeStage{
        guard catalog.matchesContact(contact,to:visual),!contact.cells.isEmpty,contact.cells.count<=9 else{throw Invalid.identity}
        // The semantic catalog was verified by the original source reader.
        // A layered batch is all-or-nothing: even a cell with zero pads
        // retains its semantic revision and original layer partition.
        for cell in contact.cells{
            if let revision=contact.semanticRevision{
                guard let platform=cell.platform,platform.sourceSemanticSHA256==revision,
                      platform.receipt==cell.obstacles.receipt,
                      platform.positions.count==platform.padTriangles*36 else{throw Invalid.identity}
            }else if cell.platform != nil{throw Invalid.identity}
        }
        guard budget>0,budget<=128*1024*1024,contact.reservedBytes>=0 else{throw Invalid.budget}
        var accounted=UInt64(contact.reservedBytes)
        guard accounted<=budget else{throw Invalid.budget}
        try add(existingNativeBytes,to:&accounted,limit:budget)
        let initial=accounted
        var peak=accounted
        guard let world=nyc_world_create() else{throw Invalid.allocation}
        var transferred=false
        defer{if !transferred{nyc_world_destroy(world)}}
        var receipts=[CellReceipt]()
        for cell in contact.cells{
            let reserve=try envelope(cell)
            var provisional=accounted
            try add(reserve,to:&provisional,limit:budget)
            peak=max(peak,provisional)
            let pads=cell.platform?.padTriangles ?? 0
            let count=cell.terrain.triangles+cell.road.contactTriangles+pads
            var rows=[NYCGroundTriangle]();rows.reserveCapacity(count)
            try decode(cell.terrain.contact,count:cell.terrain.triangles,into:&rows)
            try decode(cell.road.contact,count:cell.road.contactTriangles,into:&rows)
            if let platform=cell.platform{try decode(platform.positions,count:pads,into:&rows)}
            let boxes=cell.obstacles.ground.map{NYCObstacle(x:$0.x,z:$0.z,halfX:$0.halfX,halfZ:$0.halfZ,yaw:$0.yaw)}
            let air=cell.obstacles.air.map{a in
                NYCAirObstacle(x:a.box.x,z:a.box.z,halfX:a.box.halfX,halfZ:a.box.halfZ,yaw:a.box.yaw,minY:a.minY,maxY:a.maxY)
            }
            let x=Int32(cell.key.x),z=Int32(cell.key.z)
            let ok=rows.withUnsafeBufferPointer{r in
                boxes.withUnsafeBufferPointer{b in
                    air.withUnsafeBufferPointer{a in
                        if contact.semanticRevision != nil{
                            return nyc_world_set_layered_physics_cell(world,x,z,b.baseAddress,UInt32(b.count),
                                r.baseAddress,UInt32(r.count),UInt32(cell.terrain.triangles),
                                UInt32(cell.road.contactTriangles),UInt32(pads),a.baseAddress,UInt32(a.count)) != 0
                        }
                        return nyc_world_set_complete_physics_cell(world,x,z,b.baseAddress,UInt32(b.count),
                            r.baseAddress,UInt32(r.count),a.baseAddress,UInt32(a.count),1) != 0
                    }
                }
            }
            guard ok else{throw Invalid.nativeRejected}
            let actual=nyc_world_physics_memory(world,x,z)
            let native=try bytes(actual)
            guard actual.groundCount==UInt32(count),native<=reserve else{throw Invalid.nativeRejected}
            try add(native,to:&accounted,limit:budget)
            peak=max(peak,accounted)
            receipts.append(.init(key:cell.key,sourceSHA256:digest(cell),terrainTriangles:cell.terrain.triangles,
                roadTriangles:cell.road.contactTriangles,groundObstacles:boxes.count,airObstacles:air.count,nativeBytes:native,
                padTriangles:pads,semanticRevision:contact.semanticRevision))
        }
        let result=V15RegionalNativeStage(world:world,receipts:receipts,peak:peak,
            inputReservation:initial,nativeBudget:budget)
        transferred=true
        return result
    }
    /// Resolve an initial support receipt before the native transaction.
    /// The staged cell is transferred as an unchanged node, including
    /// the exact triangle ordinal; no post-commit fallible seeding.
    func seedSupport(x:Double,z:Double,reference:Double,allowed:UInt32,preferred:UInt32)->NYCSupportChoice?{
        var choice=NYCSupportChoice()
        guard nyc_world_resolve_support(world,x,z,reference,1e-6,1e-6,allowed,preferred,&choice) != 0
        else{return nil}
        return choice
    }
    /// Exact staging capacity before a caller requests a transfer.
    func validates(_ keys:Set<Key>)->Bool{
        guard !keys.isEmpty,keys.isSubset(of:Set(resident.keys)) else{return false}
        return keys.allSatisfy{key in
            guard let row=resident[key] else{return false}
            let actual=nyc_world_physics_memory(world,Int32(key.x),Int32(key.z))
            return actual.groundCount==UInt32(row.triangles) && (try? Self.bytes(actual))==row.nativeBytes
        }
    }
    /// Transfer the exact staged identities through the existing Swift
    /// physics owner. Shared unchanged cells may remain in the destination;
    /// their duplicate staging nodes are released with this stage.
    /// The caller must separately fence render publication.
    @discardableResult func commitDiagnosticResidency(to target:OpaquePointer,
        bridge:V8PhysicsBridge,epoch:UInt64,baseRevision:UInt64,
        incoming:Set<Key>,retiring:Set<Key>,protected:Set<Key>,
        occupied:Set<Key>,budget:UInt64)->Bool{
        guard incoming.count<=9,retiring.count<=9,
              incoming.isEmpty || validates(incoming),
              incoming.allSatisfy({$0.valid}),retiring.allSatisfy({$0.valid}),
              protected.allSatisfy({$0.valid}),occupied.allSatisfy({$0.valid}) else{return false}
        func id(_ key:Key)->V8CellID{.init(x:Int32(key.x),z:Int32(key.z))}
        let rows=incoming.sorted{($0.x,$0.z)<($1.x,$1.z)}.compactMap{key -> V8PhysicsBridge.SurveyedCellIdentity? in
            guard let value=resident[key] else{return nil}
            return .init(id:id(key),sourceSHA256:value.sourceSHA256,triangles:UInt32(value.triangles))
        }
        guard rows.count==incoming.count else{return false}
        let delta=V8PhysicsBridge.SurveyedDelta(epoch:epoch,baseRevision:baseRevision,
            incoming:rows,retiring:Set(retiring.map(id)))
        guard bridge.transitionSurveyed(world:target,staging:world,delta:delta,currentEpoch:epoch,
            protected:Set(protected.map(id)),occupied:Set(occupied.map(id)),nativeBudget:budget) else{return false}
        for key in incoming{resident.removeValue(forKey:key)}
        return true
    }
    /// Only the standalone diagnostic may exercise a complete native
    /// replacement. Production still needs the verified joint render/contact
    /// publication owner and platform precedence.
    #if V15_NATIVE_STAGE_HARNESS
    @discardableResult func diagnosticTransfer(to target:OpaquePointer,
        incoming:Set<Key>,retiring:Set<Key>)->Bool{
        guard incoming.count<=9,retiring.count<=9,
              incoming.isEmpty || validates(incoming) else{return false}
        let a=incoming.sorted{($0.x,$0.z)<($1.x,$1.z)}.flatMap{[Int32($0.x),Int32($0.z)]}
        let r=retiring.sorted{($0.x,$0.z)<($1.x,$1.z)}.flatMap{[Int32($0.x),Int32($0.z)]}
        let ok=a.withUnsafeBufferPointer{ap in
            r.withUnsafeBufferPointer{rp in
                nyc_world_transition_surveyed_cells(target,world,ap.baseAddress,UInt32(incoming.count),
                    rp.baseAddress,UInt32(retiring.count)) != 0
            }
        }
        guard ok else{return false}
        for key in incoming{resident.removeValue(forKey:key)}
        return true
    }
    #endif
}
