import Foundation

func check(_ condition: @autoclosure () -> Bool, _ label: String) {
    precondition(condition(), label)
}
func near(_ a: Double, _ b: Double, tolerance: Double = 1e-7) -> Bool {
    abs(a - b) <= tolerance
}
func advance(_ motion: inout V15AerospaceMotion, seconds: Double, fps: Int) {
    for _ in 0..<Int((seconds * Double(fps)).rounded()) {
        motion.advance(1 / Double(fps))
    }
}

let rides = V15AerospaceRide.allCases
check(rides.count == 4 && Set(rides.map(\.id)).count == 4, "unique ride IDs")
check(rides.allSatisfy { $0.tuning.valid }, "all tuning records valid")
check(V15AerospaceRide.baggageTractor.tuning.maxDisplayKPH <
      V15AerospaceRide.airliner.tuning.maxDisplayKPH, "ground vs scenic air speed")
check(V15AerospaceRide.shuttle.tuning.maxDisplayKPH >
      V15AerospaceRide.freighter.tuning.maxDisplayKPH, "different fictional vehicle personalities")
check(V15AerospaceRide.freighter.tuning.responseSeconds >
      V15AerospaceRide.shuttle.tuning.responseSeconds, "heavy fictional ride responds more slowly")

for ride in rides {
    let tuning = ride.tuning
    var motion = V15AerospaceMotion(ride: ride)
    motion.sample(.init(drive: 1), eligible: true)
    advance(&motion, seconds: 1, fps: 60)
    check(motion.frame.tick == 0 && motion.frame.speed == 0, "paused owner blocks input")
    motion.setPaused(false)
    motion.sample(.init(drive: 1), eligible: true)
    advance(&motion, seconds: 1, fps: 60)
    check(motion.frame.speed == 0 && !motion.frame.inputOwned, "held input not armed")
    motion.sample(.init(), eligible: true)
    check(motion.frame.inputOwned, "neutral input re-arms")
    motion.sample(.init(drive: 1, lane: 1), eligible: true)
    advance(&motion, seconds: tuning.responseSeconds / 2, fps: 60)
    check(near(motion.frame.displayKPH, tuning.maxDisplayKPH * 0.5), "half response speed")
    check(motion.frame.lane > 0 && motion.frame.lane < 1, "bounded lateral response")
    advance(&motion, seconds: tuning.responseSeconds / 2, fps: 60)
    check(near(motion.frame.displayKPH, tuning.maxDisplayKPH), "full response speed")
    let distance = motion.frame.distance
    advance(&motion, seconds: 1, fps: 60)
    check(near(motion.frame.distance - distance, tuning.maximumGameMetresPerSecond), "distance/speed unit consistency")
    check((0..<1).contains(motion.frame.courseFraction), "course fraction bounded")
    let before = motion.frame
    motion.advance(.infinity)
    motion.advance(-1)
    motion.advance(.nan)
    check(motion.frame == before, "invalid time rejected")
    motion.advance(10)
    check(motion.frame.tick - before.tick <= 6, "bounded delayed frame")
    motion.sample(.init(drive: 1, slow: 1), eligible: true)
    advance(&motion, seconds: tuning.stopSeconds, fps: 60)
    check(near(motion.frame.speed, 0), "slow input takes precedence")
    motion.sample(.init(drive: .nan, slow: .infinity, lane: -.infinity), eligible: true)
    advance(&motion, seconds: 1, fps: 60)
    check(motion.frame.speed == 0 && motion.frame.lane.isFinite, "invalid hardware values rejected")

    var thirty = V15AerospaceMotion(ride: ride)
    var sixty = V15AerospaceMotion(ride: ride)
    for fps in [30, 60] {
        var value = V15AerospaceMotion(ride: ride)
        value.setPaused(false)
        value.sample(.init(), eligible: true)
        value.sample(.init(drive: 0.7, lane: -0.6), eligible: true)
        advance(&value, seconds: 8, fps: fps)
        if fps == 30 { thirty = value } else { sixty = value }
    }
    check(thirty.frame.tick == sixty.frame.tick, "fixed-step frame count")
    check(near(thirty.frame.speed, sixty.frame.speed) &&
          near(thirty.frame.distance, sixty.frame.distance) &&
          near(thirty.frame.lane, sixty.frame.lane), "30/60 Hz parity")
    thirty.setPaused(true)
    let stopped = thirty.frame
    advance(&thirty, seconds: 4, fps: 60)
    check(thirty.frame == stopped, "pause freezes session")
    thirty.setPaused(false)
    thirty.sample(.init(drive: 1), eligible: true)
    check(!thirty.frame.inputOwned, "resume requires neutral")
    let next = rides.first { $0 != ride }!
    thirty.select(next)
    check(thirty.frame.ride == next && thirty.frame.distance == 0 &&
          thirty.frame.speed == 0 && thirty.frame.lane == 0 && thirty.frame.tick == 0,
          "ride selection resets independent scene state")
    print("V15_AEROSPACE_TUNE", ride.rawValue, tuning.maxDisplayKPH,
          tuning.responseSeconds, tuning.stopSeconds, "PASS")
}
print("V15_AEROSPACE_MOTION PASS", rides.count, "fictional game profiles")


let drift = V15AerospaceInput(drive: 0.04, slow: 0.05, lane: -0.12)
check(drift.neutral && drift.conditioned == .init(), "dead zone rejects drift")
let half = V15AerospaceInput(drive: 0.525, slow: 0.525, lane: -0.56).conditioned
check(near(half.drive, 0.5) && near(half.slow, 0.5) && near(half.lane, -0.5),
      "continuous input normalization")
check(V15AerospaceInput(drive: 1, slow: 1, lane: 1).conditioned ==
      .init(drive: 1, slow: 1, lane: 1), "full input endpoints preserved")
var touch = V15AerospaceTouchState()
touch.set(.drive, held: true)
touch.set(.left, held: true)
check(touch.active && touch.input.drive == 1 && touch.input.lane == -1, "two simultaneous controls")
touch.set(.right, held: true)
check(touch.input.lane == 0, "opposing directions cancel")
touch.set(.right, held: false)
check(touch.input.lane == -1, "held direction restored")
touch.set(.slow, held: true)
touch.set(.drive, held: false)
check(touch.input.drive == 0 && touch.input.slow == 1 && touch.input.lane == -1,
      "independent touch release")
touch.reset()
check(!touch.active && touch.input == .init(), "touch reset")

for ride in rides {
    let domain = ride.domain
    let scale = V15AerospaceVisual.distanceScale(domain)
    let period = V15AerospaceVisual.period
    let sample = period / scale
    check(near(V15AerospaceVisual.markerOffset(distance: 0, domain: domain), 0),
          "initial scenery phase")
    check(near(V15AerospaceVisual.markerOffset(distance: sample + 2, domain: domain), 2 * scale),
          "repeat period continuity")
    check(V15AerospaceVisual.markerOffset(distance: .infinity, domain: domain) == 0,
          "invalid scene distance")
    check(V15AerospaceVisual.markerPosition(index: -1, distance: 10, domain: domain) == nil &&
          V15AerospaceVisual.markerPosition(index: 20, distance: 10, domain: domain) == nil,
          "invalid marker indices")
    for marker in 0..<V15AerospaceVisual.markerCount {
        let position = V15AerospaceVisual.markerPosition(index: marker, distance: 1e12, domain: domain)!
        check(position.isFinite && position > -108 && position <= 12, "bounded long-session scenery")
    }
}
let sky = V15AerospaceVisual.distanceScale(.sky)
let space = V15AerospaceVisual.distanceScale(.fictionalSpace)
check(sky == space, "shared fast-domain visual scale")
check(V15AerospaceRide.shuttle.tuning.maximumGameMetresPerSecond * space >
      V15AerospaceRide.freighter.tuning.maximumGameMetresPerSecond * space,
      "faster fictional ride has faster scenery movement")
print("V15_AEROSPACE_INPUT_VISUAL PASS")
