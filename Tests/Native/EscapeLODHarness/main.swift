import Foundation
let origins:[SIMD4<Float>]=[
    .init(0,1,0,1),.init(29.99,1,0,1),.init(30,1,0,1),.init(30.01,1,0,1),
    .init(0,100,0,1),.init(-30,1,0,1),.init(0,1,-29.99,1),.init(18,1,24,1)
]
func selected(_ points:[SIMD4<Float>],_ focus:SIMD2<Float>,_ detail:Bool)->[Int]{
    var result=[Int](),lastEnd=0
    V13EscapeLOD.forEachRun(count:points.count,focus:focus,detail:detail,origin:{points[$0]}){start,count in
        precondition(count>0 && start>=lastEnd && start+count<=points.count)
        result.append(contentsOf:start..<start+count);lastEnd=start+count
    }
    return result
}
precondition(selected(origins,.zero,true)==[0,1,4,6])
precondition(selected(origins,.zero,false)==[2,3,5,7])
precondition(selected([],.zero,true).isEmpty)
let grid:[SIMD4<Float>]=(0..<1000).map{ i in
    let x:Float=Float(i % 41 - 20) * 3.0
    let y:Float=Float(i % 7)
    let z:Float=Float(i / 41 - 12) * 3.0
    return SIMD4<Float>(x,y,z,1.0)
}
for x in -10...10{for z in -10...10{
    let focus=SIMD2<Float>(Float(x)*3,Float(z)*3)
    let near=selected(grid,focus,true),far=selected(grid,focus,false)
    precondition(Set(near).isDisjoint(with:Set(far)))
    precondition((near+far).sorted()==Array(grid.indices))
}}
print("Escape LOD: boundary and 441000 site decisions conserve exclusive coverage")
