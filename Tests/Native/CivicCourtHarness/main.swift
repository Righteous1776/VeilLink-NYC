import Foundation
let root=URL(fileURLWithPath:CommandLine.arguments[1])
guard let court=V15CivicCourt.load(root) else{fatalError("source court rejected")}
precondition(court.valid && court.walkableCells==9324 && court.triangles==1556)
precondition(court.clear(court.entry.x,court.entry.y) && court.clear(court.far.x,court.far.y))
precondition(!court.clear(.nan,0) && !court.clear(40,40))
precondition(court.nearExit(x:court.entry.x,z:court.entry.y) && !court.nearExit(x:court.far.x,z:court.far.y))
precondition(court.markers(fallback:false).count==6 && court.markers(fallback:true).count/3<=4096)
let grid=try V15IndoorRouteGrid(bounds:court.floorBounds,resolution:0.5,clear:court.clear)
let a=V15IndoorPoint(x:court.entry.x,z:court.entry.y),b=V15IndoorPoint(x:court.far.x,z:court.far.y)
let route=try V15IndoorRouteSolver.route(grid:grid,from:a,to:b,clear:court.clear)
precondition(route.valid && route.distance>20)
precondition(route.points.allSatisfy{court.clear($0.x,$0.z)})
for (p,q) in zip(route.points,route.points.dropFirst()){precondition(grid.segment(p,q,clear:court.clear))}
print("V15_CIVIC_COURT_NATIVE PASS",court.walkableCells,court.triangles,route.distance)
