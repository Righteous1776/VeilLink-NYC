import Foundation

/// Read-only HUD publication tied to an accepted primary world frame.
/// This state never requests a claim, changes a controller or spawns a model.
struct V15ParkingHUDObservation: Equatable {
    let scope,frame:UInt64
    let observedAt:Double
    let hints:[V15ParkingInteractionHint]
    var valid:Bool{
        scope>0 && frame>0 && observedAt.isFinite && observedAt>=0 &&
        hints.count<=64 && Set(hints.map(\.id)).count==hints.count &&
        hints.allSatisfy{
            V15ParkingCatalog.validID($0.id) && $0.generation>0 &&
            $0.distance.isFinite && $0.distance>=0 &&
            $0.distance<=$0.family.maxInteractionDistance
        }
    }
}

/// Main UI lane only. New scope invalidates older asynchronous callbacks,
/// including an empty observation, so an old hint cannot resurrect itself.
struct V15ParkingHUDGate {
    private var scope:UInt64=0
    private var frame:UInt64=0
    private(set) var observation:V15ParkingHUDObservation?

    @discardableResult
    mutating func accept(_ sample:V15ParkingHUDObservation,currentScope:UInt64)->Bool{
        guard sample.valid,sample.scope==currentScope,sample.scope>=scope,
              sample.scope>scope || sample.frame>frame else{return false}
        scope=sample.scope;frame=sample.frame
        observation=sample.hints.isEmpty ? nil:sample
        return true
    }

    /// Expiration uses uptime, not the game clock or wall time. The HUD
    /// is hidden while paused or when the actual frame scope is invalid.
    func visible(now:Double,currentScope:UInt64,eligible:Bool)->[V15ParkingInteractionHint] {
        guard eligible,let observation,observation.scope==currentScope,
              now.isFinite,now>=observation.observedAt,
              now-observation.observedAt<=0.8 else{return []}
        return observation.hints.sorted{
            $0.distance==$1.distance ? $0.id<$1.id:$0.distance<$1.distance
        }
    }
}

#if canImport(SwiftUI)
import SwiftUI

/// Small passive HUD, never an independent panel or an entry control.
/// Actual entry will be exposed only after owner-side claim is wired.
struct V15ParkingNearbyHUD: View {
    let hint:V15ParkingInteractionHint
    let additional:Int
    let chinese:Bool

    private var title:String{
        if chinese{return hint.family.title}
        switch hint.family{
        case .service:return "Baggage tractor"
        case .passenger:return "Civilian airliner"
        case .shuttle:return "Fictional shuttle"
        case .freighter:return "Fictional freighter"
        }
    }
    private var symbol:String{
        switch hint.family{
        case .service:return "truck.box"
        case .passenger:return "airplane"
        case .shuttle,.freighter:return "sparkles"
        }
    }
    var body:some View{
        HStack(spacing:7){
            Image(systemName:symbol).font(.system(size:15,weight:.medium)).foregroundColor(.mint)
            VStack(alignment:.leading,spacing:3){
                Text(title).font(.system(size:11,weight:.semibold)).lineLimit(1)
                Text(chinese ? "附近停放 · "+String(format:"%.1f m",hint.distance):
                    "PARKED NEARBY · "+String(format:"%.1f m",hint.distance))
                    .font(.system(size:9,weight:.medium,design:.monospaced))
                    .foregroundColor(.white.opacity(0.75)).lineLimit(1)
            }
            if additional>0{
                Text("+\(additional)").font(.system(size:9,weight:.semibold,design:.monospaced))
                    .foregroundColor(.mint)
            }
        }
        .padding(.horizontal,9).padding(.vertical,7)
        .background(.black.opacity(0.72),in:RoundedRectangle(cornerRadius:9))
        .accessibilityElement(children:.combine)
        .accessibilityIdentifier("nyc.parking.nearby")
        .allowsHitTesting(false)
    }
}
#endif
