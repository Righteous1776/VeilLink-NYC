import Foundation
let path=URL(fileURLWithPath:CommandLine.arguments[1])
guard let catalogue=V15HospitalCatalogue.load(path) else{fatalError("source navigation rejected")}
for room in V15HospitalRoom.allCases{
    let grid=catalogue.grid(room)!
    precondition(grid.valid && grid.triangles==room.triangles)
    let entry=grid.entry!,exit=grid.exit!
    precondition(grid.clear(entry.x,entry.y) && grid.clear(exit.x,exit.y))
    precondition(V15HospitalAccess.action(room:room,grid:grid,x:entry.x,z:entry.y) == .back)
    if room.next != nil{precondition(V15HospitalAccess.action(room:room,grid:grid,x:exit.x,z:exit.y) == .forward)}
    precondition(!grid.clear(.nan,0) && !grid.clear(100,100))
    precondition(grid.markers(fallback:true).count/3<4096)
}
precondition(V15HospitalRoom.ward.triangleBudget>V15HospitalRoom.ward.triangles)
print("V15 hospital source-connected native navigation passed")
