import Foundation

enum V15RoadLODLevel:String{case near,far}
/// Render-only hysteresis. The physics owner never consumes this state.
/// Distances in virtual metres from the nearest cell boundary.
struct V15RoadLODPolicy{
    let enterFar:Double
    let exitFar:Double
    private(set) var level:V15RoadLODLevel = .near
    init?(enterFar:Double=120,exitFar:Double=90){
        guard enterFar.isFinite,exitFar.isFinite,exitFar>0,enterFar>exitFar else{return nil}
        self.enterFar=enterFar;self.exitFar=exitFar
    }
    mutating func update(distance:Double,farReady:Bool,physicsCritical:Bool)->V15RoadLODLevel{
        guard distance.isFinite,distance>=0,farReady,!physicsCritical else{level = .near;return level}
        switch level{
        case .near:if distance>=enterFar{level = .far}
        case .far:if distance<=exitFar{level = .near}
        }
        return level
    }
}
