import Foundation
func check(_ v:@autoclosure()->Bool,_ reason:String){if !v(){fatalError(reason)}}
let sources=(0..<20).map{V12AudioSource(id:UInt32($0),x:Double($0*10),y:0,z:0,speed:10)}
var mixer=V12AudioMixer()
func frame(_ pressure:UInt32,_ distance:Double,_ rain:Double=0)->V12AudioFrame{
    mixer.sample(sources:sources,x:0,y:0,z:0,yaw:0,playerSpeed:1.55,playerKind:0,walking:true,walkDistance:distance,rain:rain,pressure:pressure)
}
let normal=frame(0,0)
check(normal.voices.count==6&&normal.voices.map{$0.id}==[0,1,2,3,4,5],"nearest stable bounded voices")
check(frame(1,0).voices.count==4&&frame(2,0).voices.count==2,"pressure")
check(frame(0,0.3).stepGain==0&&frame(0,0.7).stepGain>0,"distance footsteps")
check(frame(0,10).stepGain==0,"reset discontinuity")
check(frame(0,10,1).rain>normal.rain,"weather")
for kind in V12AudioWave.allCases {
    let a=kind.samples(),b=kind.samples()
    check(a==b && a.first==0 && a.last==0 && a.allSatisfy{$0.isFinite && abs($0)<=0.8},"deterministic bounded waveform")
    check(a.contains{abs($0)>0.01},"non-silent")
}
print("V12 audio: deterministic synthesis, bounded nearest voices, pressure and distance footsteps PASS")
