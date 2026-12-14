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

var indoor=V12AudioMixer()
let lobby=indoor.sampleIndoor(zone:.lobby,x:0,z:4.8,yaw:0,dt:0.1,pressure:0)
check(lobby.zone == .lobby && lobby.roomGain>0 && lobby.voices.isEmpty && lobby.rain==0 && lobby.stepGain==0,"indoor admission")
_ = indoor.sampleIndoor(zone:.lobby,x:0,z:4.45,yaw:0,dt:0.1,pressure:0)
_ = indoor.sampleIndoor(zone:.lobby,x:0,z:4.1,yaw:0,dt:0.1,pressure:0)
let stepInside=indoor.sampleIndoor(zone:.lobby,x:0,z:3.75,yaw:0,dt:0.1,pressure:0)
check(stepInside.stepGain>0,"room-local movement produces steps")
let gallery=indoor.sampleIndoor(zone:.gallery,x:0,z:-4.8,yaw:0,dt:0.1,pressure:0)
check(gallery.stepGain==0 && gallery.roomGain != lobby.roomGain,"door transition resets stride")
let invalid=indoor.sampleIndoor(zone:.gallery,x:.nan,z:0,yaw:0,dt:0.1,pressure:0)
check(invalid.stepGain==0 && invalid.roomGain==0,"reject invalid pose")
var outsideMixer=V12AudioMixer()
let outside=outsideMixer.sample(sources:sources,x:0,y:0,z:0,yaw:0,playerSpeed:10,playerKind:1,walking:false,walkDistance:0,rain:1,pressure:0)
let cabin=outsideMixer.sample(sources:sources,x:0,y:0,z:0,yaw:0,playerSpeed:10,playerKind:1,walking:false,walkDistance:0,rain:0.25,pressure:0,zone:.cabin)
check(cabin.voices[0].gain<outside.voices[0].gain && cabin.wind<outside.wind && cabin.rain<outside.rain && cabin.playerGain==outside.playerGain,"cabin attenuation keeps local engine")
print("V13 acoustic zones: room movement, door discontinuity, invalid pose and cabin attenuation PASS")

var fleetMixer=V12AudioMixer()
let mixedSources=[
    V12AudioSource(id:7,x:3,y:0,z:0,speed:8,kind:.car),
    V12AudioSource(id:7,x:4,y:0,z:0,speed:8,kind:.bus),
    V12AudioSource(id:7,x:5,y:0,z:0,speed:1.5,kind:.pedestrian),
    V12AudioSource(id:8,x:6,y:0,z:0,speed:0,kind:.pedestrian),
    V12AudioSource(id:9,x:30,y:0,z:0,speed:1.5,kind:.pedestrian)
]
let mixed=fleetMixer.sample(sources:mixedSources,x:0,y:0,z:0,yaw:0,playerSpeed:0,playerKind:0,walking:false,walkDistance:0,rain:0,pressure:0)
check(mixed.voices.map{$0.kind} == [.car,.bus,.pedestrian],"typed nearby voices exclude distant and stationary pedestrians")
check(Set(mixed.voices.map{$0.key}).count==3,"actor namespaces cannot alias")
let limited=fleetMixer.sample(sources:mixedSources,x:0,y:0,z:0,yaw:0,playerSpeed:0,playerKind:0,walking:false,walkDistance:0,rain:0,pressure:2)
check(limited.voices.count==2,"shared spatial voice ceiling")
print("V13 fleet and pedestrian audio source fixtures PASS")

check(V14AudioPreferences.bounded(.nan)==0 && V14AudioPreferences.bounded(2)==1,"volume range")
check(V14AudioPreferences.stepLength(1.55)==0.63 && abs(V14AudioPreferences.stepLength(4.2)-0.88)<1e-8,"stride endpoints")
check(abs(V14AudioPreferences.stepLength(2.35)-V14AudioPreferences.stepLength(2.36))<0.01,"no abrupt stride threshold")
let music=V12AudioWave.music.samples()
check(music.count==V12AudioWave.rate*16 && music.first==0 && music.last==0,"bounded offline music loop")
print("V14 audio gain, stride and original music fixtures PASS")

var contactMixer=V12AudioMixer()
func contactFrame(_ distance:Double,_ sync:Bool)->V12AudioFrame{
    contactMixer.sample(sources:[],x:0,y:0,z:0,yaw:0,playerSpeed:1.55,playerKind:0,walking:true,walkDistance:distance,rain:0,pressure:0,synchronizedFootsteps:sync)
}
var contacts=V12AudioExchange()
check(contacts.setActive(true,epoch:7),"contact scope")
let contactState=contactFrame(0,true)
check(contactState.contactFootsteps && contactFrame(0.8,true).stepGain==0,"no distance double-trigger")
check(contacts.submit(contactState,epoch:7,now:10),"contact state")
_ = contacts.take(now:10)
check(contacts.submitContact(gain:0.18,receipt:1,epoch:7,encodedAt:10.02,now:10.05),"completed frame contact")
check(!contacts.submitContact(gain:0.18,receipt:1,epoch:7,encodedAt:10.02,now:10.06),"duplicate contact rejected")
check(contacts.take(now:10.07)?.step==0.18,"event wakes mailbox without a new continuous frame")
check(!contacts.submitContact(gain:0.18,receipt:2,epoch:7,encodedAt:10.01,now:10.4),"expired contact rejected")
check(contacts.submit(contactFrame(1,false),epoch:7,now:10.41),"first person transition")
check(!contacts.submitContact(gain:0.18,receipt:3,epoch:7,encodedAt:10.42,now:10.43),"reject contact after view transition")
check(contacts.setActive(false,epoch:8),"freeze contact scope")
check(!contacts.submitContact(gain:0.18,receipt:4,epoch:7,encodedAt:10.44,now:10.45),"stale epoch rejected")
print("V14 GPU-qualified foot contact mailbox, deduplication, expiry and perspective fallback PASS")

precondition(V14AudioPreferences.authoredMusicIndex(zone:.outdoor,count:2)==0)
precondition(V14AudioPreferences.authoredMusicIndex(zone:.cabin,count:2)==1)
precondition(V14AudioPreferences.authoredMusicIndex(zone:.cabin,count:1)==0)
print("V14_AUTHORED_MUSIC_SELECTION PASS")

do{
    let waves=V15ActivityCue.allCases.map{$0.samples()}
    check(waves.count==3 && Set(waves.map{$0.count}).count==2,"three distinct cue designs")
    for wave in waves{
        check(wave.count>0 && wave.count<=V15ActivityCue.rate/2,"short bounded cue")
        check(wave.allSatisfy{$0.isFinite && abs($0)<=0.45},"finite bounded samples")
        check(wave.first==0 && abs(wave.last ?? 1)<0.001,"smooth transient endpoints")
        check(wave.contains{abs($0)>0.05},"nonempty audio")
    }
    check(waves[0] != waves[2],"stop and revisit distinguishable")
    var box=V15ActivityCueMailbox()
    func receipt(_ epoch:UInt64,_ frame:UInt64,_ time:Double,_ cue:V15ActivityCue = .stop)->V15ActivityCueReceipt{
        .init(cue:cue,epoch:epoch,frame:frame,observedAt:time)
    }
    check(box.offer(receipt(1,1,10),now:10,epoch:1),"first")
    check(!box.offer(receipt(1,1,10),now:10,epoch:1),"duplicate")
    check(box.offer(receipt(1,2,10.01,.completed),now:10.01,epoch:1),"coalesce")
    check(box.take(now:10.02,epoch:1,eligible:true)?.cue == .completed,"newest only")
    check(box.take(now:10.02,epoch:1,eligible:true)==nil,"consume once")
    check(!box.offer(receipt(1,2,10.02),now:10.02,epoch:1),"high water retained")
    check(box.offer(receipt(1,3,10.03),now:10.03,epoch:1),"next")
    check(box.take(now:10.04,epoch:1,eligible:false)==nil,"muted or paused")
    check(!box.offer(receipt(1,3,10.04),now:10.04,epoch:1),"no reactivation replay")
    check(box.offer(receipt(1,4,10.05),now:10.05,epoch:1),"new")
    check(box.take(now:10.5,epoch:1,eligible:true)==nil,"expired")
    check(box.offer(receipt(2,1,11,.revisit),now:11,epoch:2),"new epoch")
    box.discard()
    check(box.take(now:11,epoch:2,eligible:true)==nil,"interruption discards")
    check(!box.offer(receipt(1,99,11),now:11,epoch:2),"stale scope")
    check(!box.offer(receipt(2,2,12),now:11,epoch:2),"future receipt")
}
print("V15_ACTIVITY_AUDIO_CUES PASS")
