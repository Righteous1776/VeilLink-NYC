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
print("V15 interior collision-aware path guidance passed")
