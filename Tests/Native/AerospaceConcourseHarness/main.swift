import Foundation

func check(_ condition: @autoclosure () -> Bool, _ label: String) {
    precondition(condition(), label)
}
func near(_ a: Double, _ b: Double, tolerance: Double = 1e-8) -> Bool {
    abs(a-b) <= tolerance
}
func move(_ state: inout V15ExhibitWalk, _ input: V15ExhibitWalkInput,
          seconds: Double, fps: Int = 60) {
    state.sample(input, eligible: true)
    for _ in 0..<Int(seconds*Double(fps)) { state.advance(1/Double(fps)) }
}
let grid = try V15ExhibitConcourse.grid()
for start in V15ExhibitStop.allCases {
    check(V15ExhibitConcourse.clear(start.position.x,start.position.z),"clear destination")
    for end in V15ExhibitStop.allCases {
        let path = try V15ExhibitConcourse.path(from:start.position,to:end,grid:grid)
        check(path.valid && path.points.first == start.position &&
              path.points.last == end.position,"connected visitor ring")
        for (a,b) in zip(path.points,path.points.dropFirst()) {
            check(grid.segment(a,b,clear:V15ExhibitConcourse.clear),"route clear")
        }
    }
}
check(!V15ExhibitConcourse.clear(0,0),"central display blocked")
check(!V15ExhibitConcourse.clear(12,8),"edge blocked")
check(!V15ExhibitConcourse.clear(.nan,9),"invalid coordinate")
var walk = V15ExhibitWalk()
walk.sample(.init(forward:1),eligible:true)
walk.advance(0.1)
check(walk.frame.tick == 0,"paused")
walk.setPaused(false)
move(&walk,.init(forward:1),seconds:1)
check(walk.frame.position == V15ExhibitStop.entrance.position,"held entry rejected")
walk.sample(.init(),eligible:true)
move(&walk,.init(forward:1),seconds:10)
check(walk.frame.position.z > 6.32 && walk.frame.position.z < 6.37,"display collision")
check(walk.frame.speed == 0,"blocked speed")
move(&walk,.init(strafe:1),seconds:20)
check(walk.frame.position.x <= 11.68 && walk.frame.position.x > 11.64,"outer edge collision")
move(&walk,.init(forward:1),seconds:20)
check(walk.frame.position.z >= -11.68 && walk.frame.position.z < -11.64,"outer corner")
let before = walk.frame
walk.advance(.nan)
walk.advance(-1)
check(walk.frame == before,"bad time rejected")
walk.advance(100)
check(walk.frame.tick - before.tick <= 6,"bounded time")
walk.rotate(horizontal:.nan,vertical:1)
check(walk.frame.yaw == before.yaw,"bad camera input")
for _ in 0..<1000 { walk.rotate(horizontal:100,vertical:100) }
check(abs(walk.frame.yaw) < 2 * .pi && near(walk.frame.pitch,0.9),"bounded view")
check(walk.frame.target.y.isFinite && walk.frame.eyeY.isFinite,"camera finite")
walk.setPaused(true)
let paused = walk.frame
walk.advance(1)
check(walk.frame == paused,"pause freeze")
var a = V15ExhibitWalk(), b = V15ExhibitWalk()
for fps in [30,60] {
    var w = V15ExhibitWalk()
    w.setPaused(false)
    w.sample(.init(),eligible:true)
    move(&w,.init(strafe:1,forward:1),seconds:2,fps:fps)
    if fps == 30 { a = w } else { b = w }
}
check(a.frame == b.frame,"fixed step 30/60 parity")
check(a.frame.travel <= V15ExhibitWalk.maxSpeed*2+1e-8,"diagonal normalized")
var guide = V15ExhibitWalkGuide()
guide.update(position:V15ExhibitStop.entrance.position,stop:.far)
check((guide.progress?.remaining ?? 0) > 18,"detour around display")
guide.update(position:V15ExhibitStop.far.position,stop:.far)
check(guide.progress?.reached == true,"arrived")
guide.clear()
check(guide.route == nil && guide.progress == nil,"clear route")
print("V15_AEROSPACE_CONCOURSE PASS")
