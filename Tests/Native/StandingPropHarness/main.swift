import Foundation
let root=URL(fileURLWithPath:CommandLine.arguments[1])
var variants=0,triangles=0
for kind in V14StandingPropPlan.Kind.allCases{
    let folder=V14StandingPropPlan.folder(root,kind)
    let manifest=try V14StandingPropPlan.read(folder.appendingPathComponent("MODEL.json"),cap:128*1024)
    let bytes=try V14StandingPropPlan.read(folder.appendingPathComponent("geometry.meshbin"),cap:3*1024*1024)
    var total=0
    for v in 0..<kind.variants{
        let plan=try V14StandingPropPlan.decode(kind:kind,variant:v,manifest:manifest,geometry:bytes)
        precondition(plan.vertices.count%3==0 && plan.draws.reduce(0){$0+$1.vertices.count}==plan.vertices.count)
        if plan.groundMounted{precondition(abs(plan.min.y)<0.00001 && abs(plan.min.x+plan.max.x)<0.00001 && abs(plan.min.z+plan.max.z)<0.00001)}
        else{precondition(plan.draws.filter{$0.glass}.count==1 && plan.draws.filter{$0.emissive}.count==1 && plan.min.z > -0.00001)}
        if kind == .trash{precondition(plan.footprint.x<0.8 && plan.height<1)}
        for d in plan.draws{for im in d.images{precondition(FileManager.default.fileExists(atPath:folder.appendingPathComponent(im.path).path))}}
        print("V14_STANDING_PROP",kind.rawValue,v,plan.triangles,plan.footprint.x,plan.footprint.y,plan.height)
        variants+=1;triangles+=plan.triangles;total+=plan.vertices.count
    }
    precondition(total==kind.sourceVertices)
    do{_=try V14StandingPropPlan.decode(kind:kind,variant:kind.variants,manifest:manifest,geometry:bytes);fatalError("accepted invalid variant")}catch{}
    do{_=try V14StandingPropPlan.decode(kind:kind,variant:0,manifest:manifest,geometry:Data(bytes.dropLast()));fatalError("accepted truncated geometry")}catch{}
}
precondition(variants==6 && triangles==65568)
print("V14_STANDING_PROP_PLAN PASS",variants,triangles)
