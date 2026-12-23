import Foundation
import simd

/// Called exclusively by the world mutation owner. A cell is physics-ready only
/// after both verified resource packs have delivered its data (including
/// explicitly empty cells). Retains no raw pointers into Swift arrays.
final class V8PhysicsBridge {
    private(set) var installed = Set<V8CellID>()
    private(set) var versions=[V8CellID:V15CellRevision]()
    // Bounded per-demand evidence; this is NOT classification of a bridge.
    private(set) var elevationExcludedTriangles=0
    private(set) var elevationExcludedCells=[V8CellID]()
    // Surveyed residency is separate from legacy massing/contact readiness.
    // Until render/contact integration is qualified, no normal demand calls
    // this transaction and surveyed cells cannot impersonate legacy proof.
    struct SurveyedCellIdentity:Equatable {
        let id:V8CellID
        let sourceSHA256:String
        let triangles:UInt32
        var valid:Bool{
            sourceSHA256.utf8.count==64 &&
            sourceSHA256.utf8.allSatisfy{(48...57).contains($0)||(97...102).contains($0)} &&
            triangles>0 && triangles<=131072
        }
    }
    struct SurveyedResident:Equatable {
        let identity:SurveyedCellIdentity
        let nativeBytes:UInt64
    }
    struct SurveyedDelta {
        let epoch,baseRevision:UInt64
        let incoming:[SurveyedCellIdentity]
        let retiring:Set<V8CellID>
    }
    private(set) var surveyedResidents=[V8CellID:SurveyedResident]()
    private(set) var surveyedRevision:UInt64=0
    private static let maximumSurveyedNativeBudget:UInt64=128*1024*1024
    private static func nativeBytes(_ receipt:NYCPhysicsMemoryReceipt)->UInt64?{
        guard receipt.present != 0 else{return nil}
        var total:UInt64=0
        for bytes in [receipt.groundBytes,receipt.binBytes,receipt.obstacleBytes,receipt.airBytes,receipt.cellBytes]{
            let sum=total.addingReportingOverflow(bytes)
            guard !sum.overflow else{return nil}
            total=sum.partialValue
        }
        return total
    }
    /// Exclusive simulation owner entry. Staging remains caller-owned.
    /// Source/render and pad precedence must be qualified by the caller;
    /// this only commits native residency, never a render or actor lease.
    /// Charge old and incoming capacities simultaneously before commit.
    @discardableResult func transitionSurveyed(world:OpaquePointer,staging:OpaquePointer,
        delta:SurveyedDelta,currentEpoch:UInt64,protected:Set<V8CellID>,
        occupied:Set<V8CellID>,nativeBudget:UInt64)->Bool{
        guard world != staging,delta.epoch==currentEpoch,delta.baseRevision==surveyedRevision,
              surveyedRevision<UInt64.max,landmarkError==nil,
              nativeBudget>0,nativeBudget<=Self.maximumSurveyedNativeBudget,
              delta.incoming.count<=9,delta.retiring.count<=9,
              !delta.incoming.isEmpty || !delta.retiring.isEmpty,
              delta.incoming.allSatisfy(\.valid) else{return false}
        let incoming=Set(delta.incoming.map(\.id))
        let changed=incoming.union(delta.retiring)
        guard incoming.count==delta.incoming.count,
              changed.isDisjoint(with:protected),changed.isDisjoint(with:occupied),
              changed.isDisjoint(with:installed),
              delta.retiring.isSubset(of:Set(surveyedResidents.keys)),
              incoming.intersection(Set(surveyedResidents.keys)).isSubset(of:delta.retiring)
        else{return false}
        var charged:UInt64=0
        func charge(_ bytes:UInt64)->Bool{
            guard bytes<=nativeBudget-charged else{return false}
            charged+=bytes;return true
        }
        // Validate resident ledger against actual native allocations before
        // accepting any new ownership. Failure does not mutate either world.
        for (id,resident) in surveyedResidents{
            let actual=nyc_world_physics_memory(world,id.x,id.z)
            guard actual.groundCount==resident.identity.triangles,
                  Self.nativeBytes(actual)==resident.nativeBytes,
                  charge(resident.nativeBytes) else{return false}
        }
        var next=surveyedResidents
        for id in delta.retiring{next.removeValue(forKey:id)}
        for cell in delta.incoming{
            let r=nyc_world_physics_memory(staging,cell.id.x,cell.id.z)
            guard r.groundCount==cell.triangles,let bytes=Self.nativeBytes(r),
                  charge(bytes) else{return false}
            next[cell.id] = .init(identity:cell,nativeBytes:bytes)
        }
        let adds=delta.incoming.map(\.id).sorted{($0.x,$0.z)<($1.x,$1.z)}
        let removes=delta.retiring.sorted{($0.x,$0.z)<($1.x,$1.z)}
        let a=adds.flatMap{[$0.x,$0.z]},r=removes.flatMap{[$0.x,$0.z]}
        let success=a.withUnsafeBufferPointer{ap in
            r.withUnsafeBufferPointer{rp in
                nyc_world_transition_surveyed_cells(world,staging,ap.baseAddress,
                    UInt32(adds.count),rp.baseAddress,UInt32(removes.count)) != 0
            }
        }
        guard success else{return false}
        surveyedResidents=next;surveyedRevision+=1
        return true
    }
    // Native observer restore destroys all installed physical cells.
    func resetAfterWorldRestore(){
        installed.removeAll(keepingCapacity:true);versions.removeAll(keepingCapacity:true)
        surveyedResidents.removeAll(keepingCapacity:true)
        // Invalidate any pre-restore delta, even if its lifecycle epoch
        // did not change. Revision overflow permanently stops admission.
        if surveyedRevision<UInt64.max{surveyedRevision+=1}
    }
    private var landmarkCells:[V8CellID:[V14LandmarkBox]]=[:]
    private var landmarkError:String?
    // Pure preparation: does not mutate the live world or the bridge.
    // The result is transferred through the startup publication barrier.
    struct PreparedLandmarks {
        fileprivate let cells:[V8CellID:[V14LandmarkBox]]
        fileprivate let error:String?
        let status:String
    }
    static func prepareLandmarks(directory:URL)->PreparedLandmarks{
        struct Pack:Decodable{let schema:String;let rows:[V14LandmarkBox]}
        struct SourceIndex:Decodable{
            struct Collision:Decodable{let file,sha256:String;let bytes,rows:Int}
            let landmarkCollision:Collision?
            let streetFixtureCollision:Collision?
            let wallFixtureCollision:Collision?
        }
        var next=[V8CellID:[V14LandmarkBox]](),memberships=0,parts=0
        do{
            for scope in ["manhattan","outer"]{
                let name="landmark-collision-"+scope+".json"
                let indexName=scope=="manhattan" ? "world-static.index.json":"world-terrain.index.json"
                guard let index=try JSONDecoder().decode(SourceIndex.self,from:V14BlockFile.indexData(url:directory.appendingPathComponent(indexName),maximum:64*1024*1024)).landmarkCollision else{throw V8PackError.invalid("missing landmark collision descriptor")}
                guard index.file==name,index.rows>0,index.rows<=40000 else{throw V8PackError.invalid("landmark collision manifest")}
                let data=try V14BlockFile.verifiedData(url:directory.appendingPathComponent(name),expected:index.bytes,maximum:8*1024*1024,sha256:index.sha256)
                let pack=try JSONDecoder().decode(Pack.self,from:data)
                guard pack.rows.count==index.rows else{throw V8PackError.invalid("landmark collision row count")}
                guard pack.schema=="nyc-landmark-collision.v1",!pack.rows.isEmpty,pack.rows.count<=40000,pack.rows.allSatisfy(\.valid) else{throw V8PackError.invalid("landmark collision records")}
                for box in pack.rows{
                    parts+=1
                    for cell in box.cells{
                        let key=V8CellID(x:cell.x,z:cell.y)
                        next[key,default:[]].append(box);memberships+=1
                        guard memberships<=250000,next[key]!.count<=8000 else{throw V8PackError.invalid("landmark collision cell budget")}
                    }
                }
            }
            // The supplemental standing props use the same verified
            // placement records as their render fallback. Old world packs
            // have neither descriptor nor file and retain compatibility.
            let streetURL=directory.appendingPathComponent("world-street.index.json")
            let collisionURL=directory.appendingPathComponent("street-fixture-collision.json")
            if FileManager.default.fileExists(atPath:streetURL.path){
                let street=try JSONDecoder().decode(SourceIndex.self,from:V14BlockFile.indexData(url:streetURL,maximum:64*1024*1024))
                if let index=street.streetFixtureCollision{
                    guard index.file=="street-fixture-collision.json",index.rows>0,index.rows<=40000 else{throw V8PackError.invalid("street collision descriptor")}
                    let bytes=try V14BlockFile.verifiedData(url:collisionURL,expected:index.bytes,maximum:8*1024*1024,sha256:index.sha256)
                    let pack=try JSONDecoder().decode(Pack.self,from:bytes)
                    guard pack.schema=="nyc-street-fixture-collision.v1",pack.rows.count==index.rows,pack.rows.allSatisfy({$0.valid && $0.blocksGround}) else{throw V8PackError.invalid("street collision rows")}
                    for box in pack.rows{
                        parts+=1
                        for cell in box.cells{
                            let key=V8CellID(x:cell.x,z:cell.y)
                            next[key,default:[]].append(box);memberships+=1
                            guard memberships<=250000,next[key]!.count<=8000 else{throw V8PackError.invalid("street collision cell budget")}
                        }
                    }
                }else if FileManager.default.fileExists(atPath:collisionURL.path){throw V8PackError.invalid("orphan street collision file")}
                let wallURL=directory.appendingPathComponent("wall-fixture-collision.json")
                if let index=street.wallFixtureCollision{
                    guard index.file=="wall-fixture-collision.json",index.rows>0,index.rows<=10000 else{throw V8PackError.invalid("wall collision descriptor")}
                    let bytes=try V14BlockFile.verifiedData(url:wallURL,expected:index.bytes,maximum:8*1024*1024,sha256:index.sha256)
                    let pack=try JSONDecoder().decode(Pack.self,from:bytes)
                    guard pack.schema=="nyc-wall-fixture-collision.v1",pack.rows.count==index.rows,pack.rows.allSatisfy({$0.valid && !$0.blocksGround && $0.minY>4}) else{throw V8PackError.invalid("wall collision rows")}
                    for box in pack.rows{
                        parts+=1
                        for cell in box.cells{
                            let key=V8CellID(x:cell.x,z:cell.y)
                            next[key,default:[]].append(box);memberships+=1
                            guard memberships<=250000,next[key]!.count<=8000 else{throw V8PackError.invalid("wall collision cell budget")}
                        }
                    }
                }else if FileManager.default.fileExists(atPath:wallURL.path){throw V8PackError.invalid("orphan wall collision file")}
            }else if FileManager.default.fileExists(atPath:collisionURL.path) || FileManager.default.fileExists(atPath:directory.appendingPathComponent("wall-fixture-collision.json").path){throw V8PackError.invalid("orphan street collision index")}
            return .init(cells:next,error:nil,status:"landmarkCollision parts=\(parts) cells=\(next.count)")
        }catch{
            let failure="Landmark collision pack missing or invalid: "+String(describing:error)
            return .init(cells:[:],error:failure,status:failure)
        }
    }
    @discardableResult
    func installLandmarks(_ prepared:PreparedLandmarks)->String{
        landmarkCells=prepared.cells;landmarkError=prepared.error
        // Force reconciliation even when a new prepared collision index
        // arrives with unchanged visual cell revisions.
        versions.removeAll(keepingCapacity:true)
        return prepared.status
    }
    func configureLandmarks(directory:URL)->String?{
        installLandmarks(Self.prepareLandmarks(directory:directory))
    }
    /// Explicit adapter for the surveyed ground domain. Not called by the legacy
    /// reconcile path: activation requires aligned render/obstacle/structure packs.
    /// Construct on the worker before publication to the world mutation owner.
    static func surveyedTriangles(_ mesh:V15GroundMesh)->[NYCGroundTriangle]{
        let vertices=mesh.worldTriangleVertices()
        var result=[NYCGroundTriangle]();result.reserveCapacity(vertices.count/3)
        for i in stride(from:0,to:vertices.count,by:3){
            let a=vertices[i],b=vertices[i+1],c=vertices[i+2]
            result.append(NYCGroundTriangle(ax:a.x,ay:a.y,az:a.z,bx:b.x,by:b.y,bz:b.z,cx:c.x,cy:c.y,cz:c.z))
        }
        return result
    }
    /// Worker-side conversion of already screened candidate contact vertices.
    /// Deliberately does not install into the live world.
    static func preparedContact(_ cell:V15PreparedGround)->[NYCGroundTriangle]{
        let v=cell.contactVertices
        var rows=[NYCGroundTriangle]();rows.reserveCapacity(v.count/3)
        for i in stride(from:0,to:v.count,by:3){
            let a=v[i],b=v[i+1],c=v[i+2]
            rows.append(.init(ax:a.x,ay:a.y,az:a.z,bx:b.x,by:b.y,bz:b.z,cx:c.x,cy:c.y,cz:c.z))
        }
        return rows
    }
    /// Candidate-only explicit foundation obstacles. Unlike legacy massing
    /// filters, ground blocking is independent of absolute elevation.
    static func surveyedFoundationObstacles(_ rows:[V15FoundationBox])->(ground:[NYCObstacle],air:[NYCAirObstacle])?{
        guard rows.count<=8000,Set(rows.map(\.id)).count==rows.count,rows.allSatisfy(\.valid) else{return nil}
        return (rows.map{b in NYCObstacle(x:b.x,z:b.z,halfX:b.halfX,halfZ:b.halfZ,yaw:b.yaw)},
                rows.map{b in NYCAirObstacle(x:b.x,z:b.z,halfX:b.halfX,halfZ:b.halfZ,yaw:b.yaw,minY:b.minimumY,maxY:b.maximumY)})
    }
    // Shared owner-side publication primitive. New surveyed cells still need
    // explicitly classified contact geometry and complete aligned obstacles.
    static func installComplete(world:OpaquePointer,id:V8CellID,boxes:[NYCObstacle],triangles:[NYCGroundTriangle],air:[NYCAirObstacle],surveyed:Bool)->Bool{
        guard boxes.count<=22000,air.count<=22000,triangles.count<=(surveyed ? 131072:22000) else{return false}
        return boxes.withUnsafeBufferPointer{b in
            triangles.withUnsafeBufferPointer{t in
                air.withUnsafeBufferPointer{a in
                    nyc_world_set_complete_physics_cell(world,id.x,id.z,b.baseAddress,UInt32(b.count),t.baseAddress,UInt32(t.count),a.baseAddress,UInt32(a.count),surveyed ? 1:0) != 0
                }
            }
        }
    }
    func reconcile(world:OpaquePointer,massing:[V8LineChunk],ground:[V8LineChunk]) -> String? {
        elevationExcludedTriangles=0;elevationExcludedCells.removeAll(keepingCapacity:true)
        // Reject a city with missing required collision data.
        if let landmarkError{
            for id in installed{nyc_world_remove_physics_cell(world,id.x,id.z)}
            for id in surveyedResidents.keys{nyc_world_remove_physics_cell(world,id.x,id.z)}
            resetAfterWorldRestore();return landmarkError
        }
        guard Set(massing.map(\.id)).count==massing.count,Set(ground.map(\.id)).count==ground.count,massing.allSatisfy({$0.vertices.count%3==0}),ground.allSatisfy({$0.vertices.count%3==0}) else{return "Invalid physics demand"}
        let m=Dictionary(uniqueKeysWithValues:massing.map{($0.id,$0)})
        let g=Dictionary(uniqueKeysWithValues:ground.map{($0.id,$0)})
        let ready=Set(m.keys).intersection(g.keys)
        // A legacy demand cannot silently replace a surveyed owner.
        guard ready.isDisjoint(with:Set(surveyedResidents.keys)) else{return "Conflicting surveyed physics ownership"}
        for id in installed.subtracting(ready) {
            nyc_world_remove_physics_cell(world,id.x,id.z)
            installed.remove(id);versions.removeValue(forKey:id)
        }
        var error:String?=landmarkError
        for id in ready.sorted(by:{ $0.x == $1.x ? $0.z < $1.z : $0.x < $1.x }) {
            guard let masses=m[id],let surface=g[id] else { continue }
            let version=V15CellRevision(massing:masses.revision,ground:surface.revision)
            if installed.contains(id),versions[id]==version{continue}
            var boxes=[NYCObstacle]()
            var air=[NYCAirObstacle]()
            for i in stride(from:0,to:masses.vertices.count,by:3) {
                let p=masses.vertices[i],d=masses.vertices[i+1]
                if p.w<6 {air.append(NYCAirObstacle(x:p.x,z:p.z,halfX:d.x*0.5,halfZ:d.z*0.5,yaw:d.w,minY:p.y-d.y*0.5,maxY:p.y+d.y*0.5))}
                // Only original massing that intersects the vehicle height.
                if p.w<6 && p.y-d.y*0.5<2 && p.y+d.y*0.5>0.35 {
                    boxes.append(NYCObstacle(x:p.x,z:p.z,halfX:d.x*0.5,halfZ:d.z*0.5,yaw:d.w))
                }
            }
            for b in landmarkCells[id] ?? []{
                let x=(b.minX+b.maxX)*0.5,z=(b.minZ+b.maxZ)*0.5,hx=(b.maxX-b.minX)*0.5,hz=(b.maxZ-b.minZ)*0.5
                air.append(NYCAirObstacle(x:x,z:z,halfX:hx,halfZ:hz,yaw:0,minY:b.minY,maxY:b.maxY))
                if b.blocksGround{boxes.append(NYCObstacle(x:x,z:z,halfX:hx,halfZ:hz,yaw:0))}
            }
            var tris=[NYCGroundTriangle]()
            var elevationExcluded=0
            let ox=Float(id.x)*64,oz=Float(id.z)*64
            for i in stride(from:0,to:surface.vertices.count,by:3) {
                let a=surface.vertices[i],b=surface.vertices[i+1],c=surface.vertices[i+2]
                // Ground-level approximation; do not classify elevated
                // landmarks or bridge decks as driveable surfaces.
                guard [a.y,b.y,c.y].allSatisfy({$0 >= -0.1 && $0 <= 0.5}) else {
                    if a.y>0.5 || b.y>0.5 || c.y>0.5{elevationExcluded+=1}
                    continue
                }
                let u=SIMD3(b.x-a.x,b.y-a.y,b.z-a.z),w=SIMD3(c.x-a.x,c.y-a.y,c.z-a.z)
                let n=simd_cross(u,w)
                guard abs(n.y)>0.0001,abs(n.y)>=simd_length(n)*0.85 else { continue }
                tris.append(NYCGroundTriangle(ax:a.x+ox,ay:a.y,az:a.z+oz,bx:b.x+ox,by:b.y,bz:b.z+oz,cx:c.x+ox,cy:c.y,cz:c.z+oz))
            }
            if elevationExcluded>0{
                elevationExcludedTriangles+=elevationExcluded
                if elevationExcludedCells.count<8{elevationExcludedCells.append(id)}
            }
            let ok=Self.installComplete(world:world,id:id,boxes:boxes,triangles:tris,air:air,surveyed:false)
            if ok { installed.insert(id);versions[id]=version } else {
                // A stale cell must not authorize movement against new visual geometry.
                nyc_world_remove_physics_cell(world,id.x,id.z);installed.remove(id);versions.removeValue(forKey:id)
                error="Physics cell rejected: \(id.x),\(id.z)"
            }
        }
        return error
    }
}

/// Immutable verified chunk demand, coalesced to one pending batch. The
/// candidate scheduler installs it before stepping the world. A new scope
/// rejects a previous surface/lifecycle's queued data, without evicting live cells.
struct V12PhysicsDemand {
    let epoch:UInt64
    let massing,ground:[V8LineChunk]
    static let limit=128
    var valid:Bool {
        massing.count<=Self.limit && ground.count<=Self.limit &&
        Set(massing.map(\.id)).count==massing.count && Set(ground.map(\.id)).count==ground.count &&
        massing.allSatisfy{$0.vertices.count%3==0} && ground.allSatisfy{$0.vertices.count%3==0}
    }
}
struct V12PhysicsInbox {
    private var pending:V12PhysicsDemand?
    private(set) var replaced:UInt64=0
    private(set) var rejected:UInt64=0
    @discardableResult mutating func offer(_ demand:V12PhysicsDemand)->Bool{
        guard demand.valid else{rejected &+= 1;return false}
        if pending != nil{replaced &+= 1}
        pending=demand;return true
    }
    mutating func take(epoch:UInt64)->V12PhysicsDemand?{
        let value=pending;pending=nil
        guard let value else{return nil}
        guard value.epoch==epoch else{rejected &+= 1;return nil}
        return value
    }
    mutating func reset(){pending=nil}
}
