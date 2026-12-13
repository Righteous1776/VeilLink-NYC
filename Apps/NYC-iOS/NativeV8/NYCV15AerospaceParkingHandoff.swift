import Foundation

/// Model-local handoff for the shared world candidate. No production
/// coordinates or authorizing flags can be issued from this structure.
struct V15ParkingAssetEnvelope: Decodable {
    struct Hint: Decodable {
        let id:String
        let x,y,z:Double
    }
    struct Asset: Decodable {
        let id,sourceSHA256,indexSHA256,geometrySHA256:String
        let lod,vertexSamples,triangles:Int
        let gameMin,gameMax:[Double]
        let uniformScale:Double
        let approachHints:[Hint]
        var family:V15ParkingFamily? { V15ParkingFamily(rawValue:id) }
        var valid:Bool {
            guard let family,sourceSHA256 == V15ParkingAssetEnvelope.pins[family],
                  V15ParkingCatalog.validDigest(indexSHA256),V15ParkingCatalog.validDigest(geometrySHA256),
                  lod==0,(1...3_000_000).contains(vertexSamples),
                  (1...1_000_000).contains(triangles),
                  gameMin.count==3,gameMax.count==3,
                  (gameMin+gameMax).allSatisfy({$0.isFinite && abs($0)<=9}),
                  uniformScale.isFinite,uniformScale>0.0001,uniformScale<100 else{return false}
            let widths=zip(gameMin,gameMax).map{$1-$0}
            guard widths.allSatisfy({$0>0}),abs((widths.max() ?? 0)-9)<1e-7,
                  abs(gameMin[0]+gameMax[0])<1e-7,
                  abs(gameMin[2]+gameMax[2])<1e-7,gameMin[1]==0,
                  approachHints.count==4,Set(approachHints.map(\.id))==Set(["left","right","front","rear"])
            else{return false}
            for hint in approachHints {
                guard [hint.x,hint.y,hint.z].allSatisfy({$0.isFinite}),hint.y==0 else{return false}
                let expected:(Double,Double)
                switch hint.id {
                case "left":expected=(gameMin[0]-1,0)
                case "right":expected=(gameMax[0]+1,0)
                case "front":expected=(0,gameMin[2]-1)
                case "rear":expected=(0,gameMax[2]+1)
                default:return false
                }
                guard abs(hint.x-expected.0)<1e-7,abs(hint.z-expected.1)<1e-7 else{return false}
            }
            return true
        }
    }
    enum Fault:Error,Equatable {case extent,identity,authority}
    static let pins:[V15ParkingFamily:String]=[
        .service:"15f59f862360e5e78dbc42f328df1a519fb54453ea1238bc414f65fd3d6d607a",
        .passenger:"77022c6c7b9f72633af2e0b9e28a010ee856ebbaaa4e1ffa5d5559756e520e54",
        .shuttle:"a4c00ffd3e6c8d8ca769f7be5be029057668b671f078645678b5af619fc966f7",
        .freighter:"053e9b6449b3544795b41b62f0623038bdecc8f4250ec4ae2db7a7c40fe666f1"
    ]
    let schema,status,coordinateFrame,sourceCommit,previewReceiptSHA256:String
    let convertedRun:Int
    let gameSpan:Double
    let canQualifyParking:Bool
    let assets:[Asset]

    static func decode(_ data:Data,expectedReceipt:String)throws->Self {
        guard !data.isEmpty,data.count<=128*1024 else{throw Fault.extent}
        let packet=try JSONDecoder().decode(Self.self,from:data)
        guard packet.schema=="nyc-v15-parking-asset-envelope.v1",
              packet.status=="asset-candidate-not-world-authority",
              packet.coordinateFrame=="fictional-game-display-local",
              packet.sourceCommit=="855a6482d0bf11d9e63a6c9481b1e281d53dd9d2",
              packet.convertedRun==48213389101,packet.gameSpan==9,
              V15ParkingCatalog.validDigest(expectedReceipt),packet.previewReceiptSHA256==expectedReceipt,
              packet.assets.count==4,Set(packet.assets.compactMap(\.family))==Set(V15ParkingFamily.allCases),
              packet.assets.allSatisfy(\.valid) else{throw Fault.identity}
        guard !packet.canQualifyParking else{throw Fault.authority}
        return packet
    }
}

/// Candidate association only. Pair measured assets with Batch 01's
/// decoded inventory without converting either packet into runtime evidence.
struct V15ParkingIntegrationInventory {
    let world:V15ExpandedWorldHandoff
    let envelopes:V15ParkingAssetEnvelope
    var geometryCandidateCount:Int{world.geometryCandidateCount}
    var assetCount:Int{envelopes.assets.count}
    var admittedSlotCount:Int{0}
    var canQualifyParking:Bool{false}

    func isNewCandidate(_ cell:V15ParkingCell)->Bool {
        guard cell.valid,let row=world.cell(x:Double(cell.x)*64+32,z:Double(cell.z)*64+32),
              row.geometryCandidate else{return false}
        return !((-4...4).contains(cell.x) && (-4...4).contains(cell.z))
    }

    func sourceAsset(_ family:V15ParkingFamily)->V15ParkingAssetEnvelope.Asset? {
        envelopes.assets.first{$0.family==family}
    }
}

/// Completion token contract for future primary Metal integration. A draw
/// submission alone cannot construct accepted evidence. The caller must
/// supply independently verified completed-frame facts on the owner lane.
struct V15ParkingPresentationWitness {
    let worldRevision:String
    let epoch,frame,generation:UInt64
    let slotID,assetID,sourceSHA256,indexSHA256,geometrySHA256:String
    let submittedOriginal,completedGPU,visible:Bool
    func rendered(slot:V15ParkingDisplay,asset:V15ParkingAssetEnvelope.Asset,
                  current:V15ParkingWorldEvidence)->V15ParkingRendered? {
        guard current.valid,current.revision==worldRevision,current.epoch==epoch,
              current.expandedCells.contains(slot.slot.cell),current.admittedSlots.contains(slot.id),
              frame>0,generation>0,generation==slot.generation,slotID==slot.id,
              case .parked=slot.availability,asset.valid,asset.family==slot.slot.family,
              assetID==asset.id,sourceSHA256==asset.sourceSHA256,
              indexSHA256==asset.indexSHA256,geometrySHA256==asset.geometrySHA256,
              submittedOriginal,completedGPU,visible else{return nil}
        return .init(slotID:slotID,epoch:epoch,frame:frame,worldRevision:worldRevision,
                     originalModel:true,generation:generation)
    }
}
