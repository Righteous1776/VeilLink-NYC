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

let url=URL(fileURLWithPath:CommandLine.arguments[1]).deletingLastPathComponent().appendingPathComponent("TURNS.json")
let turns=try JSONDecoder().decode(V14TurnCurves.self,from:Data(contentsOf:url))
precondition(turns.valid)
var samples=0
for (i,c) in turns.turns.enumerated(){
    precondition(turns.index(walking:c.mode=="walk",direction:c.direction)==i)
    for side in 0...1{
        let first=turns.arm(index:i,side:side,progress:0)!,last=turns.arm(index:i,side:side,progress:1)!
        precondition(first.flex==c.samples[0][side*2] && abs(last.flex-c.samples[63][side*2])<1e-9)
        precondition(turns.arm(index:i,side:side,progress:-1)!.flex==first.flex && turns.arm(index:i,side:side,progress:2)!.flex==last.flex)
        for j in 0...256{
            let a=turns.arm(index:i,side:side,progress:Double(j)/256)!
            precondition(a.flex.isFinite && a.elbow.isFinite && (-0.65...0.65).contains(a.flex) && (0...0.95).contains(a.elbow))
            samples+=1
        }
    }
    var playback=V14TurnPlayback()
    let speed=c.mode=="walk" ? 1.55:0.0
    var last=0.0
    for _ in 0..<30{
        playback.update(speed:speed,yawDelta:Double(c.direction)*0.024,headingError:Double(c.direction)*0.6,dt:1.0/60,curves:turns)
        precondition(playback.index==i && playback.progress>=last && playback.weight<=0.60)
        last=playback.progress
    }
    precondition(playback.progress>0 && playback.weight>0.4)
    for _ in 0..<90{playback.update(speed:speed,yawDelta:0,headingError:0,dt:1.0/60,curves:turns)}
    precondition(playback.index==nil && playback.weight==0)
}
var reversed=V14TurnPlayback()
for _ in 0..<30{reversed.update(speed:1.55,yawDelta:0.02,headingError:0.6,dt:1.0/60,curves:turns)}
precondition(reversed.index==3)
for _ in 0..<90{reversed.update(speed:1.55,yawDelta:-0.01,headingError:-0.6,dt:1.0/60,curves:turns)}
precondition(reversed.index==2 && reversed.weight>0)
print("V14 four authored turns native selection, nonlooping interpolation and fade PASS",samples)

for c in turns.turns{
    var held=V14TurnPlayback()
    let speed=c.mode=="walk" ? 1.55:0.0
    for _ in 0..<600{
        held.update(speed:speed,yawDelta:Double(c.direction)*0.04,headingError:Double(c.direction)*0.5,dt:1.0/60,curves:turns)
    }
    precondition(held.index==nil && held.weight==0,"completed transition retriggered during held turn")
    held.update(speed:speed,yawDelta:0,headingError:0,dt:1.0/60,curves:turns)
    held.update(speed:speed,yawDelta:Double(c.direction)*0.04,headingError:Double(c.direction)*0.5,dt:1.0/60,curves:turns)
    precondition(held.index==turns.index(walking:c.mode=="walk",direction:c.direction))
}
print("V14 sustained turn single-shot completion and rearm PASS")
