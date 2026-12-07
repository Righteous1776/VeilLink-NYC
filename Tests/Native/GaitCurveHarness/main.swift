import Foundation
let data=try Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments[1]))
let source=try JSONDecoder().decode(V14GaitCurves.self,from:data)
precondition(source.valid)
for side in 0...1{
    for speed in stride(from:0.0,through:4.0,by:0.05){
        for i in 0..<128{
            let p=Double(i)/128
            let a=source.arm(side:side,phase:p,speed:speed)!
            let b=source.arm(side:side,phase:p+1,speed:speed)!
            precondition(a.flex.isFinite && a.elbow.isFinite)
            precondition((-0.65...0.65).contains(a.flex) && (0...0.95).contains(a.elbow))
            precondition(abs(a.flex-b.flex)<1e-9 && abs(a.elbow-b.elbow)<1e-9)
            let next=source.arm(side:side,phase:p+1.0/128,speed:speed)!
            precondition(abs(a.flex-next.flex)<0.08 && abs(a.elbow-next.elbow)<0.08)
        }
    }
}
precondition(source.arm(side:0,phase:.nan,speed:1)==nil)
precondition(source.arm(side:2,phase:0,speed:1)==nil)
let a=source.arm(side:0,phase:0.25,speed:0.7)!,b=source.arm(side:0,phase:0.25,speed:2.4)!
precondition(abs(a.flex-b.flex)>0.01 || abs(a.elbow-b.elbow)>0.01)
print("V14 actual source gait native curve interpolation PASS",3*64,2*81*128)
