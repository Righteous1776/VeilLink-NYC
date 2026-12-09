import Foundation
func portal(_ face:V15RetailFacade,id:UInt32=100)->V15RetailPortal{
    let normal=face.axis,wall=SIMD2<Double>(10,10)
    return .init(id:"market-"+String(id)+"-"+String(face.rawValue),building:id,facade:face,
        cell:.init(x:0,z:0),wallX:wall.x,wallZ:wall.y,normalX:normal.x,normalZ:normal.y,
        base:0,approachX:wall.x+normal.x*1.05,approachZ:wall.y+normal.y*1.05)
}
for face in V15RetailFacade.allCases{
    let p=portal(face),mesh=V15MarketFrontage.build(p)!
    precondition(mesh.valid && mesh.triangles>20 && mesh.vertices.count*16<=4096)
    precondition(mesh==V15MarketFrontage.build(p))
    for v in mesh.vertices{
        precondition(abs(Double(v.x)*p.normalZ-Double(v.z)*p.normalX)<=0.66)
    }
}
var cache=V15MarketFrontageCache()
let many=(0..<20).map{portal(.east,id:UInt32($0+100))}
precondition(cache.update(many).count==8)
precondition(cache.update([many[0],many[0]]).count==1)
precondition(cache.update([]).isEmpty)
print("V15 source-bound market frontage geometry and cache checks passed")
