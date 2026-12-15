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
}
