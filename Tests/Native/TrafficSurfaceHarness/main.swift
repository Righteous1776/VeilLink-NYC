import Foundation

func near(_ a: Double, _ b: Double, tolerance: Double = 0.000001) {
    precondition(abs(a-b) <= tolerance, "\(a) != \(b)")
}
func support(_ result: V15TrafficSurface.Assessment) -> V15TrafficSurface {
    guard case .supported(let value)=result else{fatalError("Expected support, got \(result)")}
    precondition(value.valid)
    return value
}
let footprint=V15TrafficSurface.Footprint.source(kind:0)!
precondition(footprint.valid)
precondition(V15TrafficSurface.Footprint.source(kind:1)==footprint)
precondition(V15TrafficSurface.Footprint.source(kind:2) != nil)
precondition(V15TrafficSurface.Footprint.source(kind:3)==nil)
precondition(V15TrafficSurface.Footprint.source(kind:99)==nil)
let center=SIMD2<Double>(10,20)
let flat=support(V15TrafficSurface.assess(position:center,heading:0,footprint:footprint){_ in 42})
near(flat.center,42)
near(flat.supportHeight,42)
near(flat.pitch,0)
near(flat.roll,0)
precondition(flat.shaderAngles == .zero)
let grade=support(V15TrafficSurface.assess(position:center,heading:0,footprint:footprint){20+$0.x*0.1-$0.y*0.2})
near(grade.center,17)
near(tan(grade.pitch),0.2)
near(tan(grade.roll),-0.1)
near(grade.residual,0)
let flipped=support(V15TrafficSurface.assess(position:center,heading:Double.pi,footprint:footprint){20+$0.x*0.1-$0.y*0.2})
near(tan(flipped.pitch),-0.2)
near(tan(flipped.roll),0.1)
let missing=V15TrafficSurface.assess(position:center,heading:0,footprint:footprint){point in
    point.x<center.x ? nil:20
}
precondition(missing == .held(.incomplete))
let bad=V15TrafficSurface.assess(position:center,heading:0,footprint:footprint){_ in Double.nan}
precondition(bad == .held(.incomplete))
let steep=V15TrafficSurface.assess(position:center,heading:0,footprint:footprint){$0.y*0.6}
precondition(steep == .held(.steep))
let ridge=V15TrafficSurface.assess(position:center,heading:0,footprint:footprint){$0==center ? 1:0}
precondition(ridge == .held(.nonPlanar))
let invalid=V15TrafficSurface.assess(position:center,heading:Double.nan,footprint:footprint){_ in 0}
precondition(invalid == .held(.invalid))
let mild=support(V15TrafficSurface.assess(position:center,heading:0,footprint:footprint){$0==center ? 0.1:0})
near(mild.residual,0.1)
near(mild.supportHeight,0)
for heading in stride(from: -Double.pi, through: Double.pi, by: 0.05){
    let value=support(V15TrafficSurface.assess(position:center,heading:heading,footprint:footprint){20+$0.x*0.1-$0.y*0.2})
    let yaw=Double.pi-heading
    near(tan(value.pitch),0.1*sin(yaw)-0.2*cos(yaw))
    near(tan(value.roll),0.1*cos(yaw)+0.2*sin(yaw))
    near(value.supportHeight,17)
    let point=SIMD3<Double>(0.83,0.8,1.38)
    let rotated=V15TrafficSurface.rotate(point,pitch:value.pitch,roll:value.roll)
    near(point.x*point.x+point.y*point.y+point.z*point.z,
         rotated.x*rotated.x+rotated.y*rotated.y+rotated.z*rotated.z)
}
let a=V15TrafficSurface.rotate(SIMD3<Double>(0,0,1),pitch:0.2,roll:0)
near(a.y,sin(0.2))
let b=V15TrafficSurface.rotate(SIMD3<Double>(1,0,0),pitch:0,roll:0.2)
near(b.y,sin(0.2))
precondition(V15TrafficInstanceABI.batchActors==85)
precondition(V15TrafficInstanceABI.batchVectors*16==4080)
for count in [0,1,84,85,86,128,170,171,256,4096]{
    let ranges=V15TrafficInstanceABI.ranges(vectorCount:count*3)
    precondition(ranges.reduce(0){$0+$1.count}==count*3)
    precondition(ranges.allSatisfy{$0.count%3==0 && $0.count*16<=4096})
    precondition((ranges.first?.lowerBound ?? 0)==0)
    for pair in zip(ranges,ranges.dropFirst()){
        precondition(pair.0.upperBound==pair.1.lowerBound)
    }
}
precondition(V15TrafficInstanceABI.ranges(vectorCount:2).isEmpty)
print("V15 traffic surveyed support, rigid angles, missing coverage, curvature and instance ABI PASS")
