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
}
