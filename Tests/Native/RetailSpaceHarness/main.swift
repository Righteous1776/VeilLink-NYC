import Foundation

func check(_ value:@autoclosure ()->Bool,_ name:String){precondition(value(),name)}
let catalogue=try V15RetailCatalog.standard()
check(catalogue.products.count==16,"complete catalogue")
for department in V15RetailDepartment.allCases{
    check(catalogue.products(in:department).count==4,"department coverage")
}
let grid=V14InteriorNavigation.mall
check(V15RetailLayout.validate(baseClear:grid.clear,
    entry:.init(x:grid.entry.x,z:grid.entry.y),
    exit:.init(x:grid.exit.x,z:grid.exit.y),
    amenity:.init(x:grid.amenity.x,z:grid.amenity.y)),"navigation connectivity")
for fixture in V15RetailLayout.fixtures{
    check(!V15RetailLayout.clear(fixture.footprint.center.x,fixture.footprint.center.z),"solid shelf")
    check(V15RetailLayout.station(fixture.approach.x,fixture.approach.z) == .shelf(fixture.department),"shelf service")
    let state=V13InteriorState(room:.cafe,x:fixture.approach.x,z:fixture.approach.z,visited:4,sourceLayout:15)
    check(state.valid,"walkable service position")
    check(!state.clear(fixture.footprint.center.x,fixture.footprint.center.z),"native collision")
}
check(V15RetailLayout.station(V15RetailLayout.checkout.x,V15RetailLayout.checkout.z) == .checkout,"checkout")
let mesh=V15RetailMesh.build(catalog:catalogue)!
check(mesh.valid,"bounded finite mesh")
check(mesh.vertices==V15RetailMesh.build(catalog:catalogue)!.vertices,"determinism")
for ready in [false,true]{
    let combined=V13InteriorState.mesh(.cafe,sourceLayout:15,sourceReady:ready)
    check(combined.count%3==0 && combined.count/3<=4096,"combined native renderer cap")
    check(combined.count>=mesh.vertices.count,"fixture geometry integrated")
}
let state=V13InteriorState(room:.cafe,x:grid.entry.x,z:grid.entry.y,visited:4,sourceLayout:15)
check(state.floorPlan().obstacles.count==4,"map and physics footprint agreement")
print("V15 retail geometry, collision and navigation checks passed")
