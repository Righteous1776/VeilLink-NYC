import Foundation

struct V15GalleryCameraFrame:Equatable {
    let eye:V15GalleryVector
    let target:V15GalleryVector
    let clipped:Bool
    var valid:Bool {
        eye.valid && target.valid && eye.distance(target)>0.05
    }
}
enum V15GalleryCamera {
    /// Camera remains inside the authored view volume, away from opaque pillars.
    /// This is a visual camera query; it never modifies game movement.
    static func frame(pose:V15GalleryPose,layout:V15GalleryLayout)->V15GalleryCameraFrame {
        let direction=V15GalleryVector(x:sin(pose.yaw),y:0,z:-cos(pose.yaw))
        let target=pose.position + direction*1.4 + .init(x:0,y:0.2,z:0)
        let desired=pose.position - direction*4.2 + .init(x:0,y:2.5,z:0)
        let delta=desired-pose.position
        let viewBounds=V15GalleryBounds(
            minimum:.init(x:layout.bounds.minimum.x+0.2,y:0.2,z:layout.bounds.minimum.z+0.2),
            maximum:.init(x:layout.bounds.maximum.x-0.2,y:layout.bounds.maximum.y+1.5,z:layout.bounds.maximum.z-0.2))
        var eye=pose.position
        var clipped=false
        for step in 1...32 {
            let candidate=pose.position + delta*(Double(step)/32)
            guard viewBounds.contains(candidate),
                  !layout.pillars.contains(where: { pillar in
                      expanded(pillar.bounds,margin:0.2).contains(candidate)
                  }) else {
                clipped=true
                break
            }
            eye=candidate
        }
        if eye.distance(target)<=0.05 {
            eye=pose.position
        }
        return .init(eye:eye,target:target,clipped:clipped)
    }
    private static func expanded(_ bounds:V15GalleryBounds,margin:Double)->V15GalleryBounds {
        let inset=V15GalleryVector(x:margin,y:margin,z:margin)
        return .init(minimum:bounds.minimum-inset,maximum:bounds.maximum+inset)
    }
}

struct V15GalleryFrameReceipt:Equatable {
    let submission:UInt64
    let simulationTick:UInt64
    let completed:Bool
}
struct V15GalleryFrameLedger {
    private(set) var accepted:V15GalleryFrameReceipt?
    private(set) var rejected=0
    mutating func consume(_ receipt:V15GalleryFrameReceipt)->Bool {
        guard receipt.completed,receipt.submission>0,
              receipt.submission>(accepted?.submission ?? 0),
              receipt.simulationTick>=(accepted?.simulationTick ?? 0) else {
            rejected=min(1_000_000,rejected+1)
            return false
        }
        accepted=receipt
        return true
    }
    mutating func reset() {
        accepted=nil
        rejected=0
    }
}
