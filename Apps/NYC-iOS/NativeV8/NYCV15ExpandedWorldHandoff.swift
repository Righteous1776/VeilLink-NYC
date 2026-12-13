import Foundation

/// Batch 01/02/03 shared candidate inventory. This type intentionally
/// cannot construct a V15ParkingWorldEvidence or a mobility owner token.
/// Future runtime authority has a distinct schema and proof lifecycle.
struct V15ExpandedWorldHandoff:Decodable{
    struct Cell:Decodable{
        let x,z:Int
        let terrainSHA256:String
        let geometryCandidate:Bool
        let roadGeometrySHA256,contactSHA256,foundationSHA256,contextSHA256:String?
        let sourceMassingIDs,unresolvedMassingIDs:[UInt32]
        let retainedStaticTriangles:Int
        let runtimeQualified,parkingQualified:Bool
        let blockers:[String]

        var id:V8CellID{.init(x:Int32(x),z:Int32(z))}
        var valid:Bool{
            guard (-5...5).contains(x),(-5...4).contains(z),
                  V15ExpandedWorldHandoff.digest(terrainSHA256),
                  !runtimeQualified,!parkingQualified,
                  retainedStaticTriangles>=0,retainedStaticTriangles<=1000000,
                  sourceMassingIDs.count<=1000000,
                  sourceMassingIDs==Array(Set(sourceMassingIDs)).sorted(),
                  unresolvedMassingIDs==Array(Set(unresolvedMassingIDs)).sorted(),
                  Set(unresolvedMassingIDs).isSubset(of:Set(sourceMassingIDs)),
                  blockers.count<=16,Set(blockers).count==blockers.count,
                  Set(["runtime-admission","street-overlays","legacy-static-and-road-authority",
                       "boundary-transition","parcel-envelope-and-access"]).isSubset(of:Set(blockers)),
                  blockers.contains("unresolved-massing")==(!unresolvedMassingIDs.isEmpty),
                  blockers.contains("unclassified-static")==(retainedStaticTriangles>0)
            else{return false}
            let digests=[roadGeometrySHA256,contactSHA256,foundationSHA256,contextSHA256]
            return geometryCandidate ? digests.allSatisfy{$0.map(V15ExpandedWorldHandoff.digest)==true}:
                digests.allSatisfy{$0==nil}
        }
    }
    enum Fault:Error,Equatable{case extent,digest,identity,authority}
    let schema,status,worldRevision,coordinateFrame,verticalDatum:String
    let cellMeters:Int
    let bounds:[Int]
    let cells:[Cell]
    // Candidate-only packet requires these to remain empty. Use
    // the actual parking cell DTO shape, not a fabricated epoch.
    struct Coordinate:Decodable{let x,z:Int}
    let runtimeQualifiedCells:[Coordinate]
    let admittedSlots:[String]
    let canQualifyParking:Bool
    let groundQuery,staticWalkQuery:String
    let groundReadyCode:Int
    static func digest(_ s:String)->Bool{
        s.utf8.count==64 && s.utf8.allSatisfy{(48...57).contains($0)||(97...102).contains($0)}
    }
    static func decode(_ data:Data,expectedRevision:String)throws->Self{
        guard !data.isEmpty,data.count<=2*1024*1024 else{throw Fault.extent}
        guard digest(expectedRevision) else{throw Fault.digest}
        let packet=try JSONDecoder().decode(Self.self,from:data)
        guard packet.worldRevision==expectedRevision else{throw Fault.digest}
        guard packet.schema=="nyc-v15-world-handoff.v1",packet.status=="candidate-not-active",
              packet.coordinateFrame=="game-local-meters",packet.verticalDatum=="NAVD88",
              packet.cellMeters==64,packet.bounds==[-5,-5,5,4],
              packet.groundQuery=="nyc_world_actor_ground",packet.groundReadyCode==2,
              packet.staticWalkQuery=="nyc_world_probe_walk",
              packet.cells.count==110,packet.cells.allSatisfy(\.valid),
              Set(packet.cells.map(\.id)).count==110 else{throw Fault.identity}
        guard !packet.canQualifyParking,packet.runtimeQualifiedCells.isEmpty,
              packet.admittedSlots.isEmpty else{throw Fault.authority}
        return packet
    }
    /// Coordinate lookup is for the game world only. No facility or
    /// real-world coordinates and no assertion of ground or clearance.
    func cell(x:Double,z:Double)->Cell?{
        guard x.isFinite,z.isFinite,(-320..<384).contains(x),(-320..<320).contains(z) else{return nil}
        let a=Int(floor(x/64)),b=Int(floor(z/64))
        return cells.first{$0.x==a && $0.z==b}
    }
    var geometryCandidateCount:Int{cells.filter(\.geometryCandidate).count}
    var heldMassingCellCount:Int{cells.filter{!$0.unresolvedMassingIDs.isEmpty}.count}
}
