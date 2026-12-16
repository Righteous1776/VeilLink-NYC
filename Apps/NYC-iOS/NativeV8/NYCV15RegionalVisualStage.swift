import Foundation

/// Read-only diagnostic staging of the three independently verified visual
/// sources. It is not a surface ownership or physics installation receipt.
/// Keep the live world on its existing path until its separate gates pass.
enum V15RegionalVisualStage {
    typealias Key=V15RegionalTerrainPack.Key
    enum Invalid:Error,Equatable{case identity,missing,budget,census}
    static let maximumBudget=128*1024*1024
    struct Plan:Equatable{
        let terrainRequest,roadRequest,roadBytes,foundationRequest,foundationBytes,indexWorkspace:Int
        let totalReservation:Int
        init(terrainRequest:Int,road:V15RegionalFacePack.Receipt,
             foundation:V15RegionalFoundationVisual.Receipt,budget:Int)throws{
            guard (1...V15RegionalTerrainPack.maximumRequest).contains(terrainRequest),
                  (1...V15RegionalFacePack.maximumPageRequest).contains(road.requestBytes),
                  (1...262144).contains(road.triangles),
                  (1...17).contains(road.pageCount),
                  (1...48000*17).contains(road.vertices),
                  road.payloadBytes>road.pageCount*32,
                  road.payloadBytes<=32*17+262144*76,
                  (1...131072).contains(foundation.triangles),
                  (1...V15RegionalFoundationVisual.maximumRequest).contains(foundation.requestBytes),
                  (1...V15RegionalFoundationVisual.maximumPayload).contains(foundation.payloadBytes),
                  (1...V15RegionalVisualStage.maximumBudget).contains(budget)
            else{throw Invalid.budget}
            self.terrainRequest=terrainRequest
            roadRequest=road.requestBytes;roadBytes=road.renderBytes
            foundationRequest=foundation.requestBytes;foundationBytes=foundation.visualBytes
            // Reserve the raw foundation and its possible indexed output.
            // Prefer exact indexing but permit a byte-identical raw fallback.
            let work=try V15RegionalFoundationIndex.Plan(triangles:foundation.triangles)
            let base=terrainRequest+roadRequest+roadBytes+foundationRequest+foundationBytes
            guard base<=budget else{throw Invalid.budget}
            indexWorkspace=min(work.maximumWorkspace,budget-base+foundationBytes)
            totalReservation=base+max(0,indexWorkspace-foundationBytes)
            guard totalReservation<=budget else{throw Invalid.budget}
        }
    }
    struct Result{
        let key:Key
        let terrain:V15RegionalTerrainPack.Cell
        let road:[V15FaceRoadPage]
        let foundation:V15FlatLayer
        let plan:Plan
        let roadReceipt:V15RegionalFacePack.Receipt
        let foundationReceipt:V15RegionalFoundationVisual.Receipt
        var triangleCount:Int{terrain.triangleCount+roadReceipt.triangles+foundation.triangles}
        var retainedBytes:Int{terrain.residentBytes+road.reduce(0){$0+$1.bytes}+foundation.renderBytes}
    }
    static func prepare(key:Key,terrain:V15RegionalTerrainPack,
                        road:V15RegionalFacePack,foundation:V15RegionalFoundationVisual,
                        budget:Int)throws->Result{
        guard key.valid,road.sector.contains(key),let groundHash=terrain.meshDigest(key),
              let tr=terrain.requestCharge(key),let rr=road.receipt(key),let fr=foundation.receipt(key)
        else{throw Invalid.missing}
        guard rr.key==key,fr.key==key,rr.terrainSHA256==groundHash,fr.terrainSHA256==groundHash
        else{throw Invalid.identity}
        let plan=try Plan(terrainRequest:tr,road:rr,foundation:fr,budget:budget)
        guard let t=try terrain.load(key),t.key==key,!t.inherited else{throw Invalid.identity}
        var pages=[V15FaceRoadPage](),roadBytes=0,triangles=0,vertices=0
        let receipt=try road.stream(key,budget:plan.roadRequest){p in
            guard p.bytes<=plan.roadBytes-roadBytes,p.triangles<=rr.triangles-triangles,
                  p.vertexCount<=rr.vertices-vertices,pages.count<rr.pageCount else{throw Invalid.census}
            roadBytes+=p.bytes;triangles+=p.triangles;vertices+=p.vertexCount;pages.append(p)
        }
        guard receipt==rr,roadBytes==rr.renderBytes,triangles==rr.triangles,
              vertices==rr.vertices,pages.count==rr.pageCount else{throw Invalid.census}
        guard let f=try foundation.load(key,budget:plan.foundationRequest),f.receipt==fr else{throw Invalid.identity}
        let compact=try V15RegionalFoundationIndex.convert(f,budget:plan.indexWorkspace)
        guard compact.layer.triangles==fr.triangles,compact.layer.renderBytes<=fr.visualBytes,
              compact.layer.id==V8CellID(x:Int32(key.x),z:Int32(key.z)),
              compact.layer.expand()==f.bytes else{throw Invalid.census}
        let out=Result(key:key,terrain:t,road:pages,foundation:compact.layer,plan:plan,
                       roadReceipt:rr,foundationReceipt:fr)
        guard out.retainedBytes<=plan.totalReservation else{throw Invalid.budget}
        return out
    }
    /// Deterministic diagnostic selection by resource availability and
    /// bounded request only. No venue, facility or real-world targeting.
    static func sample(terrain:V15RegionalTerrainPack,road:V15RegionalFacePack,
                       foundation:V15RegionalFoundationVisual,budget:Int)throws->Result{
        for k in road.keys{
            guard let tr=terrain.requestCharge(k),let r=road.receipt(k),let f=foundation.receipt(k),
                  f.buildingTriangles>0,f.padTriangles>0,
                  (try? Plan(terrainRequest:tr,road:r,foundation:f,budget:budget)) != nil else{continue}
            return try prepare(key:k,terrain:terrain,road:road,foundation:foundation,budget:budget)
        }
        throw Invalid.missing
    }

    /// A worker-local candidate batch, not a live scene or authority lease.
    /// A primary cell is never admitted through the regional path. Preserve
    /// the old visible batch until a complete replacement is prepared.
    struct BatchInput {
        let key:Key
        let terrainRequest:Int
        let road:V15RegionalFacePack.Receipt
        let foundation:V15RegionalFoundationVisual.Receipt

        func minimumPlan()throws->Plan {
            guard road.key==key,foundation.key==key,
                  road.terrainSHA256==foundation.terrainSHA256 else{throw Invalid.identity}
            // Validate request and census bounds before deriving a minimum.
            let checked=try Plan(terrainRequest:terrainRequest,road:road,
                                 foundation:foundation,budget:maximumBudget)
            let minimum=checked.terrainRequest + checked.roadRequest +
                checked.roadBytes + checked.foundationRequest + checked.foundationBytes
            return try Plan(terrainRequest:terrainRequest,road:road,
                            foundation:foundation,budget:minimum)
        }
    }
    struct BatchPlan {
        static let maximumCells=32
        struct Entry {
            let input:BatchInput
            let plan:Plan
        }
        let entries:[Entry]
        let existingRetainedBytes:Int
        let totalReservation:Int
        let budget:Int

        init(inputs:[BatchInput],primaryKeys:Set<Key>,
             existingRetainedBytes:Int,budget:Int)throws {
            guard (1...maximumBudget).contains(budget),
                  (0...budget).contains(existingRetainedBytes),
                  (1...Self.maximumCells).contains(inputs.count),
                  primaryKeys.count<=2304,
                  primaryKeys.allSatisfy({$0.valid}) else{throw Invalid.budget}
            var seen=Set<Key>()
            var minimums=[Plan]()
            var reserved=existingRetainedBytes
            for input in inputs {
                guard input.key.valid,!primaryKeys.contains(input.key),
                      seen.insert(input.key).inserted else{throw Invalid.identity}
                let minimum=try input.minimumPlan()
                guard minimum.totalReservation<=budget-reserved else{throw Invalid.budget}
                reserved+=minimum.totalReservation
                minimums.append(minimum)
            }
            // Protect every cell's minimum raw fallback before distributing
            // any surplus to lossless indexing. Do not starve later cells.
            var entries=[Entry]()
            var surplus=budget-reserved
            for (input,minimum) in zip(inputs,minimums) {
                let allowed=minimum.totalReservation+surplus
                let p=try Plan(terrainRequest:input.terrainRequest,road:input.road,
                               foundation:input.foundation,budget:allowed)
                let extra=p.totalReservation-minimum.totalReservation
                guard extra>=0,extra<=surplus else{throw Invalid.budget}
                surplus-=extra
                reserved+=extra
                entries.append(.init(input:input,plan:p))
            }
            self.entries=entries
            self.existingRetainedBytes=existingRetainedBytes
            self.totalReservation=reserved
            self.budget=budget
        }
    }
    struct BatchResult {
        let cells:[Result]
        let plan:BatchPlan
        let retainedBytes:Int
        var keys:[Key]{cells.map{$0.key}}
        var triangleCount:Int{cells.reduce(0){$0+$1.triangleCount}}
    }

    /// Resolve each key to exactly one sector reader; duplicate reader
    /// identities are rejected by the dictionary initializer at the caller.
    /// Missing or primary-owned cells fail rather than silently disappearing.
    static func preflight(key:Key,terrain:V15RegionalTerrainPack,
                          road:V15RegionalFacePack,
                          foundation:V15RegionalFoundationVisual)throws->BatchInput {
        guard key.valid,road.sector.contains(key),
              let groundHash=terrain.meshDigest(key),
              let tr=terrain.requestCharge(key),
              let rr=road.receipt(key),let fr=foundation.receipt(key)
        else{throw Invalid.missing}
        guard rr.key==key,fr.key==key,
              rr.terrainSHA256==groundHash,fr.terrainSHA256==groundHash
        else{throw Invalid.identity}
        return .init(key:key,terrainRequest:tr,road:rr,foundation:fr)
    }

    /// All-or-nothing CPU candidate preparation. The budget covers old
    /// retained visual bytes plus the sum of modeled request reservations;
    /// it is not a process RSS or GPU budget. Reader caches are separately
    /// bounded by their own existing contracts. No partial result escapes.
    /// Caller retains its previous candidate on any thrown error.
    static func prepareBatch(keys:[Key],primaryKeys:Set<Key>,
                             terrain:V15RegionalTerrainPack,
                             roads:[V15RegionalFacePack.Sector:V15RegionalFacePack],
                             foundation:V15RegionalFoundationVisual,
                             previous:BatchResult?,budget:Int)throws->BatchResult {
        guard (1...BatchPlan.maximumCells).contains(keys.count),
              roads.count<=4,roads.allSatisfy({$0.key==$0.value.sector})
        else{throw Invalid.identity}
        var inputs=[BatchInput]()
        for key in keys {
            guard key.valid,!primaryKeys.contains(key),
                  let sector=V15RegionalFacePack.Sector.allCases.first(where:{$0.contains(key)}),
                  let road=roads[sector] else{throw Invalid.missing}
            inputs.append(try preflight(key:key,terrain:terrain,road:road,foundation:foundation))
        }
        let plan=try BatchPlan(inputs:inputs,primaryKeys:primaryKeys,
                               existingRetainedBytes:previous?.retainedBytes ?? 0,budget:budget)
        var cells=[Result]()
        var retained=0
        for entry in plan.entries {
            let key=entry.input.key
            guard let sector=V15RegionalFacePack.Sector.allCases.first(where:{$0.contains(key)}),
                  let road=roads[sector] else{throw Invalid.missing}
            let cell=try prepare(key:key,terrain:terrain,road:road,foundation:foundation,
                                 budget:entry.plan.totalReservation)
            guard cell.key==key,cell.plan==entry.plan,
                  cell.roadReceipt==entry.input.road,
                  cell.foundationReceipt==entry.input.foundation,
                  cell.retainedBytes<=plan.totalReservation-plan.existingRetainedBytes-retained
            else{throw Invalid.census}
            retained+=cell.retainedBytes
            cells.append(cell)
        }
        guard cells.map({$0.key})==keys else{throw Invalid.census}
        return .init(cells:cells,plan:plan,retainedBytes:retained)
    }

    /// Candidate-only shared frame; no permission to install physics.
    struct FrameLayout {
        struct Placement:Equatable {
            let key:Key
            let offsetX,offsetZ:Int
        }
        struct Edge:Equatable {
            enum Axis:Equatable {case x,z}
            let lower,upper:Key
            let axis:Axis
        }
        let placements:[Placement]
        let edges:[Edge]
        let minimumX,minimumZ,widthMeters,depthMeters:Int
        init(keys:[Key],primaryKeys:Set<Key>)throws {
            guard (1...BatchPlan.maximumCells).contains(keys.count),
                  keys.allSatisfy({$0.valid}),primaryKeys.count<=2304,
                  primaryKeys.allSatisfy({$0.valid}),
                  Set(keys).count==keys.count,
                  Set(keys).isDisjoint(with:primaryKeys)
            else{throw Invalid.identity}
            let minX=keys.map{$0.x}.min()!,minZ=keys.map{$0.z}.min()!
            let maxX=keys.map{$0.x}.max()!,maxZ=keys.map{$0.z}.max()!
            let set=Set(keys)
            var reached:Set<Key>=[keys[0]]
            var pending=[keys[0]]
            var cursor=0
            while cursor<pending.count {
                let k=pending[cursor]
                cursor+=1
                for n in [Key(x:k.x-1,z:k.z),Key(x:k.x+1,z:k.z),
                          Key(x:k.x,z:k.z-1),Key(x:k.x,z:k.z+1)] {
                    if set.contains(n),reached.insert(n).inserted{pending.append(n)}
                }
            }
            guard reached==set else{throw Invalid.missing}
            var links=[Edge]()
            let sorted=keys.sorted{a,b in a.x==b.x ? a.z<b.z:a.x<b.x}
            for k in sorted {
                let east=Key(x:k.x+1,z:k.z),south=Key(x:k.x,z:k.z+1)
                if set.contains(east){links.append(.init(lower:k,upper:east,axis:.x))}
                if set.contains(south){links.append(.init(lower:k,upper:south,axis:.z))}
            }
            placements=sorted.map{.init(key:$0,offsetX:($0.x-minX)*64,offsetZ:($0.z-minZ)*64)}
            edges=links
            minimumX=minX;minimumZ=minZ
            widthMeters=(maxX-minX+1)*64;depthMeters=(maxZ-minZ+1)*64
        }
        func placement(_ key:Key)->Placement?{placements.first{$0.key==key}}
        func worldPoint(key:Key,local:SIMD3<Float>)throws->SIMD3<Double>{
            guard placement(key) != nil,local.x.isFinite,local.y.isFinite,local.z.isFinite,
                  (0...64).contains(local.x),(0...64).contains(local.z)
            else{throw Invalid.identity}
            return .init(Double(key.x*64)+Double(local.x),Double(local.y),
                         Double(key.z*64)+Double(local.z))
        }
    }
    /// Matching vertices alone do not establish collision continuity.
    struct SeamReport:Equatable {
        let lowerSamples,upperSamples,matchedSamples,unmatchedSamples:Int
        let unequalHeights:Int
        let maximumHeightDelta:Double
        var samplesAgree:Bool{
            matchedSamples>=2 && unmatchedSamples==0 && unequalHeights==0
        }
    }
    static func compareSeam(_ edge:FrameLayout.Edge,
                            lower:V15RegionalTerrainPack.Cell,
                            upper:V15RegionalTerrainPack.Cell)throws->SeamReport{
        guard lower.key==edge.lower,upper.key==edge.upper,
              lower.key.valid,upper.key.valid else{throw Invalid.identity}
        switch edge.axis{
        case .x:
            guard upper.key.x==lower.key.x+1,upper.key.z==lower.key.z else{throw Invalid.identity}
        case .z:
            guard upper.key.z==lower.key.z+1,upper.key.x==lower.key.x else{throw Invalid.identity}
        }
        func samples(_ cell:V15RegionalTerrainPack.Cell,_ boundary:Float)throws->[Float:Float]{
            guard (1...393216).contains(cell.vertices.count) else{throw Invalid.census}
            var out=[Float:Float]()
            for p in cell.vertices{
                guard p.x.isFinite,p.y.isFinite,p.z.isFinite,
                      (0...64).contains(p.x),(0...64).contains(p.z),abs(p.y)<=10000
                else{throw Invalid.identity}
                let normal=edge.axis == .x ? p.x:p.z
                let along=edge.axis == .x ? p.z:p.x
                guard normal==boundary else{continue}
                if let old=out[along],old != p.y{throw Invalid.identity}
                out[along]=p.y
            }
            return out
        }
        let a=try samples(lower,64),b=try samples(upper,0)
        let common=Set(a.keys).intersection(b.keys)
        var unequal=0
        var maxDelta=0.0
        for k in common{
            let delta=abs(Double(a[k]!)-Double(b[k]!))
            if delta != 0{unequal+=1}
            maxDelta=max(maxDelta,delta)
        }
        return .init(lowerSamples:a.count,upperSamples:b.count,
                     matchedSamples:common.count,unmatchedSamples:a.count+b.count-2*common.count,
                     unequalHeights:unequal,maximumHeightDelta:maxDelta)
    }
}


/// The compact candidate bundle contains the authenticated source manifests
/// but not the redundant original multi-gigabyte road visual pages.
/// Its layout is shared with the offline staging tool. This is intentionally
/// a preparation entry point, not a second live world or physics owner.
final class V15RegionalCandidateCatalog {
    typealias S=V15RegionalVisualStage
    typealias Key=S.Key
    typealias Sector=V15RegionalRoadPack.Sector
    enum Invalid:Error,Equatable{case layout,identity,coverage,budget,disconnected,seam}
    static let folder="V15RegionalCandidate"
    static let inheritedKeys:Set<Key>=Set((-5...5).flatMap{x in
        (-5...4).map{z in Key(x:x,z:z)}
    })
    let terrain:V15RegionalTerrainPack
    let roads:[Sector:V15RegionalFacePack]
    let foundations:V15RegionalFoundationVisual
    let primaryKeys:Set<Key>
    let compactBytes:Int
    let logicalBytes:Int
    private let queue=DispatchQueue(label:"nyc.v15.regional.candidate.catalog",qos:.userInitiated)

    static func directory(_ parent:URL,_ name:String)throws->URL{
        let url=parent.appendingPathComponent(name,isDirectory:true)
        let attrs=try FileManager.default.attributesOfItem(atPath:url.path)
        guard attrs[.type] as? FileAttributeType == .typeDirectory else{throw Invalid.layout}
        return url
    }
    static func file(_ parent:URL,_ name:String)throws->URL{
        let url=parent.appendingPathComponent(name)
        let attrs=try FileManager.default.attributesOfItem(atPath:url.path)
        guard attrs[.type] as? FileAttributeType == .typeRegular else{throw Invalid.layout}
        return url
    }
    /// Caller cannot remove any of the protected inherited primary cells.
    /// Additional actual primary ownership can only narrow candidate use.
    init(root:URL,additionalPrimary:Set<Key>=[])throws{
        guard additionalPrimary.count<=2304,
              additionalPrimary.allSatisfy({$0.valid}) else{throw Invalid.identity}
        let attr=try FileManager.default.attributesOfItem(atPath:root.path)
        guard attr[.type] as? FileAttributeType == .typeDirectory else{throw Invalid.layout}
        let terrainRoot=try Self.directory(root,"Terrain")
        let terrain=try V15RegionalTerrainPack(root:terrainRoot,
            expectedRevision:V15RegionalRoadPack.terrainPin,
            expectedVerification:V15RegionalRoadPack.terrainVerification)
        let roadRoot=try Self.directory(root,"RoadAncestry")
        let faceRoot=try Self.directory(root,"RoadVisual")
        let index=try Self.file(root,"world-static.index.json")
        var faces=[Sector:V15RegionalFacePack]()
        var stored=terrain.storedPayloadBytes,logical=terrain.logicalPayloadBytes
        for sector in Sector.allCases{
            let ancestry=try Self.directory(roadRoot,sector.rawValue)
            let names=try FileManager.default.contentsOfDirectory(atPath:ancestry.path)
            guard Set(names)==Set(["regional-roads.json"]) else{throw Invalid.layout}
            let source=try V15RegionalRoadPack(root:ancestry,sector:sector,
                originalIndex:index,terrain:terrain,ancestryOnly:true)
            let compact=try Self.directory(faceRoot,sector.rawValue)
            let pack=try V15RegionalFacePack(retained:compact,source:source)
            guard pack.storedPayloadBytes<=pack.totalPayloadBytes else{throw Invalid.identity}
            stored+=pack.storedPayloadBytes;logical+=pack.totalPayloadBytes
            faces[sector]=pack
        }
        let foundations=try V15RegionalFoundationVisual(root:Self.directory(root,"Foundations"),terrain:terrain)
        guard terrain.geometryCount==2259,terrain.inheritedCount==110,
              terrain.heldCount==1,terrain.absentCount==44,
              faces.count==4,faces.values.reduce(0,{$0+$1.cellCount})==2063,
              faces.values.reduce(0,{$0+$1.triangleCount})==78101170,
              foundations.cellCount==1771 else{throw Invalid.identity}
        self.terrain=terrain;roads=faces;self.foundations=foundations
        primaryKeys=Self.inheritedKeys.union(additionalPrimary)
        compactBytes=stored;logicalBytes=logical
    }
    enum Availability:Equatable{
        case outside,primary,noTerrain,noRoad,noFoundation,budget,ready
    }
    struct CellStatus:Equatable{
        let key:Key
        let availability:Availability
        let minimumBytes:Int?
    }
    private func sector(_ key:Key)->Sector?{
        Sector.allCases.first{$0.contains(key)}
    }
    func status(_ key:Key,budget:Int=S.maximumBudget)->CellStatus{
        func result(_ a:Availability,_ n:Int?=nil)->CellStatus{
            .init(key:key,availability:a,minimumBytes:n)
        }
        guard key.valid else{return result(.outside)}
        guard !primaryKeys.contains(key) else{return result(.primary)}
        guard terrain.contains(key) else{return result(.noTerrain)}
        guard let sector=sector(key),let road=roads[sector],road.receipt(key) != nil
        else{return result(.noRoad)}
        guard foundations.receipt(key) != nil else{return result(.noFoundation)}
        guard let input=try? S.preflight(key:key,terrain:terrain,road:road,foundation:foundations),
              let plan=try? input.minimumPlan() else{return result(.budget)}
        return result(plan.totalReservation<=budget ? .ready:.budget,plan.totalReservation)
    }
    struct Coverage {
        let statuses:[CellStatus]
        var ready:Int{statuses.filter{$0.availability == .ready}.count}
        var primary:Int{statuses.filter{$0.availability == .primary}.count}
        var unavailable:Int{statuses.count-ready-primary}
    }
    func coverage(budget:Int=S.maximumBudget)->Coverage{
        .init(statuses:(-24..<24).flatMap{x in
            (-24..<24).map{z in status(.init(x:x,z:z),budget:budget)}
        })
    }
    /// Pure preflight for a candidate residency change. Do not perform IO
    /// for a disconnected request. Preserve the old frame if new geometry
    /// cannot establish exact terrain continuity.
    struct TransitionLayout {
        typealias Edge=S.FrameLayout.Edge
        let shared:Set<Key>
        let departing:Set<Key>
        let arriving:Set<Key>
        let bridgeEdges:[Edge]

        init(old:[Key],next:[Key],primary:Set<Key>)throws{
            guard !old.isEmpty,!next.isEmpty,
                  old.count<=S.BatchPlan.maximumCells,next.count<=S.BatchPlan.maximumCells,
                  Set(old).count==old.count,Set(next).count==next.count,
                  old.allSatisfy({$0.valid}),next.allSatisfy({$0.valid}),
                  Set(old).isDisjoint(with:primary),Set(next).isDisjoint(with:primary)
            else{throw Invalid.identity}
            _=try S.FrameLayout(keys:old,primaryKeys:primary)
            _=try S.FrameLayout(keys:next,primaryKeys:primary)
            let a=Set(old),b=Set(next)
            shared=a.intersection(b);departing=a.subtracting(b);arriving=b.subtracting(a)
            var edges=[Edge]()
            if shared.isEmpty{
                for key in old.sorted(by:{($0.x,$0.z)<($1.x,$1.z)}){
                    for side in V15TerrainBoundaryTopology.Side.allCases{
                        let n=side.neighbor(of:key)
                        guard b.contains(n) else{continue}
                        let ascending=side == .east || side == .south
                        edges.append(.init(lower:ascending ? key:n,upper:ascending ? n:key,
                                           axis:side.xAxis ? .x:.z))
                    }
                }
                guard !edges.isEmpty else{throw Invalid.disconnected}
            }
            bridgeEdges=edges
        }
        /// The shared set has stable identities; bridge edges are uniquely
        /// oriented in world coordinates and do not duplicate triangles.
        var requiresBridge:Bool{shared.isEmpty}
    }
    struct Seam:Equatable{
        let edge:S.FrameLayout.Edge
        let comparison:V15TerrainBoundaryTopology.Comparison
    }
    struct ConnectedBatch {
        let visual:S.BatchResult
        let layout:S.FrameLayout
        let seams:[Seam]
        let transitionSeams:[Seam]
        fileprivate let catalog:ObjectIdentifier
        fileprivate let batchIdentity:UUID
        /// Prior visual payload remains resident until the transition commits.
        let transitionPriorRetainedBytes:Int
        var keys:[Key]{visual.keys}
        var totalVisualStagingBytes:Int{visual.retainedBytes+transitionPriorRetainedBytes}
        var completeTerrainEdges:Bool{
            seams.allSatisfy{$0.comparison.fullyConnected} &&
                transitionSeams.allSatisfy{$0.comparison.fullyConnected}
        }
        // Neither an exact terrain seam nor a complete visual frame is a
        // native contact lease, map admission or live-world activation.
        var canActivateDefaultWorld:Bool{false}
    }
    static func checkedSeams(layout:S.FrameLayout,
        cells:[Key:V15RegionalTerrainPack.Cell])throws->[Seam]{
        guard Set(layout.placements.map{$0.key})==Set(cells.keys),
              cells.allSatisfy({$0.key==$0.value.key}) else{throw Invalid.identity}
        var perimeters=[Key:V15TerrainBoundaryTopology.Perimeter]()
        for (k,c) in cells{perimeters[k]=try V15TerrainBoundaryTopology.perimeter(c)}
        return try layout.edges.map{edge in
            guard let a=perimeters[edge.lower],let b=perimeters[edge.upper]
            else{throw Invalid.coverage}
            let side:V15TerrainBoundaryTopology.Side=edge.axis == .x ? .east:.south
            let proof=try V15TerrainBoundaryTopology.compare(a,side:side,right:b)
            guard proof.fullyConnected else{throw Invalid.seam}
            return .init(edge:edge,comparison:proof)
        }
    }
    /// Reserve previous retained bytes before staging, then require every
    /// actual cardinal edge to be exact. Any failure leaves old result intact.
    /// The returned candidate remains immutable and worker-local.
    private func prepare(keys:[Key],previous:ConnectedBatch?,budget:Int)throws->ConnectedBatch{
        guard (1...S.maximumBudget).contains(budget) else{throw Invalid.budget}
        guard previous.map({$0.catalog==ObjectIdentifier(self)}) ?? true else{throw Invalid.identity}
        let layout=try S.FrameLayout(keys:keys,primaryKeys:primaryKeys)
        let transitionPlan=try previous.map{try TransitionLayout(old:$0.keys,next:keys,primary:primaryKeys)}
        guard keys.allSatisfy({status($0,budget:budget).availability == .ready})
        else{throw Invalid.coverage}
        let staged=try S.prepareBatch(keys:keys,primaryKeys:primaryKeys,terrain:terrain,
            roads:roads,foundation:foundations,previous:previous?.visual,budget:budget)
        let cells=Dictionary(uniqueKeysWithValues:staged.cells.map{($0.key,$0.terrain)})
        let seams=try Self.checkedSeams(layout:layout,cells:cells)
        var transition=[Seam]()
        if let previous,let transitionPlan{
            let old=Dictionary(uniqueKeysWithValues:previous.visual.cells.map{($0.key,$0.terrain)})
            for key in transitionPlan.shared{
                guard let a=old[key],let b=cells[key],
                      a.vertices==b.vertices,a.indices==b.indices,
                      a.sourceTileSHA256==b.sourceTileSHA256 else{throw Invalid.identity}
            }
            if transitionPlan.requiresBridge{
                // Resolve only the preflight's true old/new edge set.
                // Cache each perimeter once for this transaction.
                var perimeters=[Key:V15TerrainBoundaryTopology.Perimeter]()
                func perimeter(_ key:Key)throws->V15TerrainBoundaryTopology.Perimeter{
                    if let p=perimeters[key]{return p}
                    guard let value=old[key] ?? cells[key] else{throw Invalid.coverage}
                    let result=try V15TerrainBoundaryTopology.perimeter(value)
                    perimeters[key]=result
                    return result
                }
                for edge in transitionPlan.bridgeEdges{
                    let first=try perimeter(edge.lower),second=try perimeter(edge.upper)
                    let side:V15TerrainBoundaryTopology.Side=edge.axis == .x ? .east:.south
                    let proof=try V15TerrainBoundaryTopology.compare(first,side:side,right:second)
                    guard proof.fullyConnected else{throw Invalid.seam}
                    transition.append(.init(edge:edge,comparison:proof))
                }
            }
        }
        return .init(visual:staged,layout:layout,seams:seams,transitionSeams:transition,
                     catalog:ObjectIdentifier(self),batchIdentity:UUID(),
                     transitionPriorRetainedBytes:previous?.visual.retainedBytes ?? 0)
    }
    /// Serialized candidate preparation keeps independently bounded readers
    /// from admitting simultaneous duplicate work. Use on worker, not UIKit.
    func prepareConnected(keys:[Key],previous:ConnectedBatch?=nil,
                          budget:Int=S.maximumBudget)throws->ConnectedBatch{
        try queue.sync{try prepare(keys:keys,previous:previous,budget:budget)}
    }
}


/// Bind verified contact candidates to the exact prepared visual batch.
/// The existing simulation owner still owns terrain precedence, native
/// installation, revisioned leases, map publication and actor admission.
/// A failure here returns no partially prepared contact set.
extension V15RegionalCandidateCatalog{
    struct ContactCell{
        let key:Key
        let terrain:V15RegionalContactGeometry.TerrainCandidate
        let road:V15RegionalContactGeometry.Candidate
        let obstacles:V15RegionalFoundationVisual.ObstacleCandidate
        let terrainReservation:Int
        let roadReservation:Int
        let obstacleReservation:Int
        let platform:V15RegionalFoundationVisual.PlatformCandidate?
        let platformReservation:Int
        var retainedBytes:Int{terrain.contact.count+road.contact.count+obstacles.retainedBytes+(platform?.retainedBytes ?? 0)}
        var stagingReservation:Int{terrainReservation+roadReservation+obstacleReservation+platformReservation}
    }
    struct ContactBatch{
        let cells:[ContactCell]
        let visualKeys:[Key]
        let reservedBytes:Int
        let retainedBytes:Int
        let componentCount:Int
        let censusWorkspaceBytes:Int
        let semanticResidentBytes:Int
        let semanticRevision:String?
        fileprivate let catalogIdentity:ObjectIdentifier
        fileprivate let visualIdentity:UUID
        var platformTriangles:Int{cells.reduce(0){$0+($1.platform?.padTriangles ?? 0)}}
        var totalCandidateTriangles:Int{totalGroundTriangles+platformTriangles}
        var padPrecedenceQualified:Bool{false}
        var terrainTriangles:Int{cells.reduce(0){$0+$1.terrain.triangles}}
        var roadContactTriangles:Int{cells.reduce(0){$0+$1.road.contactTriangles}}
        var totalGroundTriangles:Int{terrainTriangles+roadContactTriangles}
        var canActivateDefaultWorld:Bool{false}
    }
    /// Bind an immutable contact batch to the exact visual preparation, not
    /// merely the same coordinate list. No native-world admission is implied.
    func matchesContact(_ contact:ContactBatch,to visual:ConnectedBatch)->Bool{
        guard visual.catalog==ObjectIdentifier(self),contact.catalogIdentity==visual.catalog,
              contact.visualIdentity==visual.batchIdentity,visual.completeTerrainEdges,
              contact.visualKeys==visual.keys,contact.cells.map(\.key)==visual.keys,
              contact.cells.count==visual.visual.cells.count else{return false}
        return zip(contact.cells,visual.visual.cells).allSatisfy{pair in
            let (c,v)=pair
            return c.key==v.key && c.terrain.sourceTileSHA256==v.terrain.sourceTileSHA256 &&
                c.road.receipt==v.roadReceipt && c.obstacles.receipt==v.foundationReceipt &&
                c.terrain.triangles==v.terrain.triangleCount &&
                c.road.contactTriangles==v.roadReceipt.contactCandidates
        }
    }
    /// Use the same serialized worker lane as prepareConnected. Existing
    /// visuals and previously returned candidates must remain charged.
    func prepareContactCandidates(_ batch:ConnectedBatch,
                                  existingContactBytes:Int=0,
                                  semantics:V15RegionalFoundationVisual.SemanticCatalog?=nil,
                                  budget:Int=S.maximumBudget)throws->ContactBatch{
        try queue.sync{
            guard batch.catalog==ObjectIdentifier(self),
                  batch.completeTerrainEdges,
                  !batch.keys.isEmpty,
                  batch.keys.count<=S.BatchPlan.maximumCells,
                  (1...S.maximumBudget).contains(budget),
                  (0...budget).contains(existingContactBytes)
            else{throw Invalid.identity}
            let currentVisual=batch.visual.retainedBytes
            let priorVisual=batch.transitionPriorRetainedBytes
            guard priorVisual>=0,currentVisual>=0,priorVisual<=budget-currentVisual
            else{throw Invalid.budget}
            let base=currentVisual+priorVisual
            guard base<=budget-existingContactBytes else{throw Invalid.budget}
            let semanticCharge=try semantics.map{try foundations.semanticResidentReservation($0)} ?? 0
            guard semanticCharge<=budget-base-existingContactBytes else{throw Invalid.budget}
            let existing=base+existingContactBytes+semanticCharge
            var reserved=existing,peak=existing
            var cells=[ContactCell]()
            var census=V15RegionalFoundationVisual.ObstacleCensus()
            for visual in batch.visual.cells{
                let key=visual.key
                guard !primaryKeys.contains(key),
                      let sector=sector(key),let reader=roads[sector],
                      reader.receipt(key)==visual.roadReceipt,
                      foundations.receipt(key)==visual.foundationReceipt,
                      visual.roadReceipt.terrainSHA256==terrain.meshDigest(key),
                      visual.foundationReceipt.terrainSHA256==terrain.meshDigest(key)
                else{throw Invalid.identity}
                let terrainCharge=try V15RegionalContactGeometry.terrainReservation(visual.terrain)
                let roadCharge=try V15RegionalContactGeometry.reservation(visual.roadReceipt)
                guard visual.terrain.key==key,
                      visual.terrain.sourceTileSHA256==terrain.sourceTileDigest(key),
                      visual.terrain.triangleCount+visual.roadReceipt.contactCandidates<=131072
                else{throw Invalid.identity}
                guard let obstacleCharge=try foundations.obstacleRequestReservation(for:key) else{
                    throw Invalid.identity
                }
                guard obstacleCharge<=V15RegionalFoundationVisual.maximumObstacleReservation
                else{throw Invalid.budget}
                // Both reservations come from authenticated page and sidecar
                // counts. No blanket 32 MB guess and no uncharged decode.

                let platformCharge:Int
                if let semantics{
                    guard let needed=try foundations.platformReservation(key,catalog:semantics)
                    else{throw Invalid.identity}
                    platformCharge=needed
                }else{platformCharge=0}
                let censusCharge=census.workspaceReservation
                guard terrainCharge<=budget-reserved,
                      roadCharge<=budget-reserved-terrainCharge,
                      obstacleCharge<=budget-reserved-terrainCharge-roadCharge,
                      platformCharge<=budget-reserved-terrainCharge-roadCharge-obstacleCharge,
                      censusCharge<=budget-reserved-terrainCharge-roadCharge-obstacleCharge-platformCharge
                else{throw Invalid.budget}
                peak=max(peak,reserved+censusCharge+terrainCharge+roadCharge+obstacleCharge+platformCharge)
                let terrain=try V15RegionalContactGeometry.projectTerrain(visual.terrain)
                guard terrain.key==key,terrain.sourceTileSHA256==visual.terrain.sourceTileSHA256,
                      terrain.triangles+visual.roadReceipt.contactCandidates<=131072 else{
                    throw Invalid.identity
                }
                guard let road=try reader.deriveContactCandidate(key,budget:roadCharge,retainedPages:visual.road),
                      let obstacles=try foundations.obstacleCandidate(key,budget:obstacleCharge),
                      road.receipt==visual.roadReceipt,
                      obstacles.receipt==visual.foundationReceipt,
                      !road.canInstallNativeContact,!obstacles.canInstallNativeObstacles
                else{throw Invalid.identity}
                let platform:V15RegionalFoundationVisual.PlatformCandidate?
                if let semantics{
                    guard let value=try foundations.platformCandidate(key,catalog:semantics,budget:platformCharge),
                          value.receipt==visual.foundationReceipt,
                          value.sourceSemanticSHA256==semantics.revision,
                          value.positions.count==value.padTriangles*36,
                          value.padTriangles<=131072-terrain.triangles-road.contactTriangles,
                          !value.canInstallNativeContact,!value.padPrecedenceQualified
                    else{throw Invalid.identity}
                    platform=value
                }else{platform=nil}
                try census.accept(obstacles)
                let cell=ContactCell(key:key,terrain:terrain,road:road,obstacles:obstacles,
                    terrainReservation:terrainCharge,roadReservation:roadCharge,
                    obstacleReservation:obstacleCharge,platform:platform,platformReservation:platformCharge)
                guard cell.retainedBytes<=cell.stagingReservation,
                      cell.retainedBytes<=budget-reserved else{throw Invalid.budget}
                reserved+=cell.retainedBytes
                cells.append(cell)
                let censusAfter=census.workspaceReservation
                guard censusAfter<=budget-reserved else{throw Invalid.budget}
                peak=max(peak,reserved+censusAfter)
            }
            guard cells.map(\.key)==batch.keys,census.cellCount==cells.count
            else{throw Invalid.identity}
            // The reservation shown is a conservative admission envelope,
            // not measured process RSS. A later caller needs separate
            // physics and GPU retirement accounting before publication.
            return .init(cells:cells,visualKeys:batch.keys,reservedBytes:peak,
                         retainedBytes:reserved-existing,componentCount:census.componentCount,
                         censusWorkspaceBytes:census.workspaceReservation,
                         semanticResidentBytes:semanticCharge,semanticRevision:semantics?.revision,
                         catalogIdentity:ObjectIdentifier(self),visualIdentity:batch.batchIdentity)
        }
    }
}
