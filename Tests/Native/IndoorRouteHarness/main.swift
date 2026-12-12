import Foundation
func check(_ value:@autoclosure ()->Bool,_ label:String){precondition(value(),label)}
func clear(_ x:Double,_ z:Double)->Bool{
    x>=0 && x<=5 && z>=0 && z<=5 && !(x>1.8 && x<3.2 && z<4)
}
let grid=try V15IndoorRouteGrid(bounds:CGRect(x:0,y:0,width:5,height:5),clear:clear)
let start=V15IndoorPoint(x:1,z:1),goal=V15IndoorPoint(x:4,z:1)
let path=try V15IndoorRouteSolver.route(grid:grid,from:start,to:goal,clear:clear)
check(path.valid && path.distance>6,"detour around wall")
check(path.points.first==start && path.points.last==goal,"exact endpoints")
for pair in zip(path.points,path.points.dropFirst()){check(grid.segment(pair.0,pair.1,clear:clear),"swept segment")}
let mall=V14InteriorNavigation.mall
let state=V13InteriorState(room:.cafe,x:mall.entry.x,z:mall.entry.y,visited:4,sourceLayout:15,retailPortalID:"market-10-0")
check(state.valid && state.interaction == .exit,"direct shop exit")
let retailGrid=try V15IndoorRouteGrid(bounds:state.floorPlan().bounds,clear:state.clear)
let from=V15IndoorPoint(x:state.x,z:state.z)
for fixture in V15RetailLayout.fixtures{
    let to=V15IndoorPoint(x:fixture.approach.x,z:fixture.approach.z)
    let result=try V15IndoorRouteSolver.route(grid:retailGrid,from:from,to:to,clear:state.clear)
    check(result.valid && result.distance>0,"reachable actual shelf")
}
let checkout=try V15IndoorRouteSolver.route(grid:retailGrid,from:from,
    to:.init(x:V15RetailLayout.checkout.x,z:V15RetailLayout.checkout.z),clear:state.clear)
check(checkout.valid,"reachable actual checkout")


// Presentation may use only the actual qualified path; no shortcut around walls.
do {
    let progress = V15IndoorRouteProgress(path:path,position:start)!
    check(progress.goal==goal && progress.remaining==path.distance,"qualified remaining distance")
    check(progress.nextPoint==path.points[1] && progress.segmentCount==path.points.count-1,"next map waypoint")
    check(!progress.reached && progress.upcomingBend != nil,"wall detour not arrived")
    check(V15IndoorRouteProgress(path:path,position:goal)==nil,"stale route rejected")
    let origin=V15IndoorPoint(x:0,z:0),east=V15IndoorPoint(x:1,z:0)
    let south=V15IndoorPoint(x:1,z:1),north=V15IndoorPoint(x:1,z:-1)
    func progressFor(_ points:[V15IndoorPoint])->V15IndoorRouteProgress {
        V15IndoorRouteProgress(path:.init(points:points,visitedNodes:0),position:origin)!
    }
    check(progressFor([origin,east,south]).upcomingBend == .right,"right bend in map coordinates")
    check(progressFor([origin,east,north]).upcomingBend == .left,"left bend in map coordinates")
    check(progressFor([origin,east,.init(x:2,z:0)]).upcomingBend == .straight,"straight continuation")
    check(progressFor([origin,east,origin]).upcomingBend == .reverse,"reverse bend")
    check(progressFor([origin,origin,east]).segmentCount == 1,"duplicate nodes ignored")
    check(progressFor([origin,origin]).reached,"zero-length arrival")
    check(progressFor([origin,.init(x:0.3,z:0)]).reached,"arrival radius")
    check(!progressFor([origin,.init(x:0.4,z:0)]).reached,"outside arrival radius")
    check(!progressFor([origin,east,origin]).reached,"near goal across detour is not arrival")
    check(V15IndoorRouteProgress(path:.init(points:[origin,east],visitedNodes:0),
                                 position:origin,arrivalRadius:.nan)==nil,"invalid threshold")
    check(V15IndoorRouteProgress(path:.init(points:[origin,east],visitedNodes:0),
                                 position:.init(x:.infinity,z:0))==nil,"invalid player position")
    check(V15IndoorRouteProgress(path:.init(points:[origin],visitedNodes:0),
                                 position:origin)==nil,"malformed path")
    check(V15IndoorRouteProgress(path:.init(points:[origin,east],visitedNodes:0),
                                 position:.init(x:0.1,z:0))?.nextDistance==0.9,"small motion updates next distance")
}



do {
    let choices = ["shelf", "checkout", "exit"]
    check(V15IndoorChoiceCycle.next(in:choices,current:"shelf",delta:1)=="checkout","next room destination")
    check(V15IndoorChoiceCycle.next(in:choices,current:"exit",delta:1)=="shelf","wrap forward")
    check(V15IndoorChoiceCycle.next(in:choices,current:"shelf",delta:-1)=="exit","wrap backward")
    check(V15IndoorChoiceCycle.next(in:choices,current:"retired",delta:1)=="shelf","stale target forward")
    check(V15IndoorChoiceCycle.next(in:choices,current:nil,delta:-1)=="exit","missing target backward")
    check(V15IndoorChoiceCycle.next(in:["only"],current:"only",delta:1)==nil,"single target not cycled")
    check(V15IndoorChoiceCycle.next(in:[String](),current:nil,delta:1)==nil,"empty room")
    check(V15IndoorChoiceCycle.next(in:choices,current:"shelf",delta:2)==nil,"invalid direction")
    var pad=V15IndoorPadGate()
    check(pad.poll(left:true,right:false,other:false,neutral:false,eligible:true)==nil,"held on entry rejected")
    check(pad.poll(left:false,right:false,other:false,neutral:false,eligible:true)==nil,"analog not neutral")
    check(pad.poll(left:false,right:true,other:false,neutral:false,eligible:true)==nil,"still disarmed")
    _=pad.poll(left:false,right:false,other:false,neutral:true,eligible:true)
    check(pad.poll(left:true,right:false,other:false,neutral:false,eligible:true) == -1,"left edge")
    check(pad.poll(left:true,right:false,other:false,neutral:false,eligible:true)==nil,"hold not repeated")
    check(pad.poll(left:false,right:true,other:false,neutral:false,eligible:true)==nil,"direction change requires release")
    _=pad.poll(left:false,right:false,other:false,neutral:true,eligible:true)
    check(pad.poll(left:false,right:true,other:false,neutral:false,eligible:true)==1,"right edge")
    check(pad.poll(left:true,right:true,other:false,neutral:false,eligible:true)==nil,"conflicting direction")
    check(pad.poll(left:true,right:false,other:false,neutral:false,eligible:true)==nil,"chord release not accepted")
    _=pad.poll(left:false,right:false,other:false,neutral:true,eligible:true)
    check(pad.poll(left:true,right:false,other:true,neutral:false,eligible:true)==nil,"unrelated button chord")
    _=pad.poll(left:false,right:false,other:false,neutral:true,eligible:true)
    check(pad.poll(left:true,right:false,other:false,neutral:false,eligible:false)==nil,"modal resets gate")
    check(pad.poll(left:true,right:false,other:false,neutral:false,eligible:true)==nil,"resume held rejected")
    _=pad.poll(left:false,right:false,other:false,neutral:true,eligible:true)
    check(pad.poll(left:false,right:true,other:false,neutral:false,eligible:true)==1,"resume neutral rearmed")
    pad.reset()
    check(pad.poll(left:false,right:true,other:false,neutral:false,eligible:true)==nil,"room or hardware reset")
}

print("V15 interior collision-aware path guidance passed")
