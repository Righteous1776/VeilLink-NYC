import Foundation

func check(_ value: @autoclosure () -> Bool, _ label: String) {
    precondition(value(), label)
}
func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-8 }

var orbit = V15ExhibitOrbit()
for mode in V15ExhibitOrbit.Preset.allCases {
    orbit.preset(mode)
    let pose = orbit.pose
    let dy = pose.y - pose.targetY
    check(near(sqrt(pose.x * pose.x + dy * dy + pose.z * pose.z), orbit.distance),
          "camera radius")
    check([pose.x, pose.y, pose.z, pose.targetY].allSatisfy { $0.isFinite }, "finite camera")
}
orbit.preset(.front)
check(near(orbit.pose.x, 0), "front view")
orbit.center(99)
check(near(orbit.targetY, 5.5), "upper target bound")
orbit.center(-99)
check(near(orbit.targetY, 0.2), "lower target bound")
let before = orbit
orbit.center(.nan)
orbit.rotate(horizontal: .infinity, vertical: 0)
orbit.rotate(horizontal: 0, vertical: .nan)
orbit.zoom(.infinity)
check(orbit == before, "reject invalid input")
for _ in 0..<10000 {
    orbit.rotate(horizontal: 99, vertical: 99)
    orbit.zoom(99)
}
check(abs(orbit.yaw) < 2 * .pi && near(orbit.pitch, 1.1) && near(orbit.distance, 36),
      "long positive input bounded")
for _ in 0..<10000 {
    orbit.rotate(horizontal: -99, vertical: -99)
    orbit.zoom(-99)
}
check(abs(orbit.yaw) < 2 * .pi && near(orbit.pitch, -0.12) && near(orbit.distance, 13),
      "long negative input bounded")
orbit.preset(.orbit)
check(near(orbit.distance, 20) && near(orbit.pitch, 0.36), "preset deterministic")
print("V15_AEROSPACE_EXHIBIT_CAMERA PASS")
