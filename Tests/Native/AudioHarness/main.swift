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

var mailbox=V12AudioExchange()
check(mailbox.setActive(true,epoch:1),"activate scoped audio")
_ = frame(0,20)
let event=frame(0,20.8)
check(event.stepGain>0,"fixture footstep")
check(mailbox.submit(event,epoch:1,now:1),"submit step")
check(mailbox.submit(frame(0,20.9),epoch:1,now:1.1),"coalesce continuous state")
check(mailbox.take(now:1.2)?.step==event.stepGain,"fresh step survives state replacement")
check(mailbox.take(now:1.2)==nil,"no duplicate delivery")
check(mailbox.submit(event,epoch:1,now:2),"submit delayed event")
check(mailbox.take(now:2.5)?.step==0 && mailbox.expiredSteps==1,"expired transient dropped")
check(mailbox.setActive(false,epoch:2),"pause and invalidate")
check(!mailbox.submit(event,epoch:1,now:3),"reject stale epoch")
check(mailbox.setActive(true,epoch:3),"resume")
check(!mailbox.setActive(false,epoch:2),"stale pause rejected")
check(mailbox.take(now:3)==nil,"no replay after resume")
print("V12 scoped audio: coalesced state, transient expiry, stale scope and no replay PASS")
