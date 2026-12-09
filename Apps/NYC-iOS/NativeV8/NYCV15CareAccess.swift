import Foundation

/// Fictional in-game status recovery only, attached to a rendered prop.
/// The wall fixture is outside the existing corridor's walking envelope.
enum V15CareAccess {
    static let approachX = -0.125
    static let approachZ = 3.625
    static let wallX:Float = -1.04
    static let wallZ:Float = 3.625
    static let mountHeight:Float = 1.10
    static let radius=0.38
    static let recovery=25
    static func near(room:Int,layout:Int?,x:Double,z:Double,hospitalRoom:V15HospitalRoom?=nil)->Bool{
        if let hospitalRoom{
            guard hospitalRoom == .ward,room==0,layout==15,let grid=V15HospitalCatalogue.installed?.grid(.ward) else{return false}
            return grid.near(.init(x,z),grid.exit)
        }
        return room==0 && layout==15 && x.isFinite && z.isFinite &&
        hypot(x-approachX,z-approachZ)<=radius
    }
}
struct V15CareObservation:Equatable{
    let epoch,frame:UInt64
    let room:Int
    let layout:Int?
    let x,z:Double
    let observedAt:Double
    var hospitalRoom:V15HospitalRoom?=nil
    var valid:Bool{
        epoch>0 && frame>0 && observedAt.isFinite && observedAt>=0 &&
        V15CareAccess.near(room:room,layout:layout,x:x,z:z,hospitalRoom:hospitalRoom)
    }
    func fresh(now:Double,epoch:UInt64)->Bool{
        valid && self.epoch==epoch && now.isFinite && now>=observedAt &&
        now-observedAt<=1.25
    }
}
struct V15CareAdmission{
    private var epoch:UInt64=0
    private var frame:UInt64=0
    mutating func accept(_ sample:V15CareObservation,now:Double,currentEpoch:UInt64,eligible:Bool)->Bool{
        guard eligible,sample.fresh(now:now,epoch:currentEpoch),
              sample.epoch>epoch || (sample.epoch==epoch && sample.frame>frame) else{return false}
        epoch=sample.epoch;frame=sample.frame
        return true
    }
}
