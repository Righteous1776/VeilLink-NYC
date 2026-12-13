import Foundation
func check(_ value:@autoclosure ()->Bool,_ message:String){if !value(){fatalError(message)}}
for (w,h) in [(568.0,320.0),(640,320),(740,350),(780,360),(1024,768),(1366,1024)] {
    let layout=V10HUDLayout(width:w,height:h)
    check(layout.minimumBottomWidth<=w,"controls exceed safe viewport")
    check(layout.modeSize>=44 && layout.pedalWidth>=44,"tap targets")
    check(layout.modeColumns == (w<680 ? 3:6),"mode layout")
    let wheel=layout.rideButtonCenter(width:w,height:h)
    let half=V10HUDLayout.rideButtonSize/2
    check(wheel.x-half>=layout.padding+layout.stick,"wheel clears left stick")
    check(wheel.x+half<=w-layout.padding-2*layout.pedalWidth-layout.spacing,"wheel clears pedals")
    check(wheel.y+half<=h-layout.spacing+1e-9,"wheel stays inside safe area")
    check(wheel.x<w/2 && wheel.y>h/2,"wheel bottom-left group")
}
var s=V10MobilityState()
s.request(.sedan);let old=s.generation;s.cancelPending()
check(s.pending==nil && s.input == .zero && !s.accelerator && !s.brake,"modal reset")
check(!s.resolve(.sedan,generation:old,decision:.accept,heading:0),"cancel invalidates old request")
print("V10 HUD layout and cancellation PASS")


// Real elapsed time and completed/presented counter, not the target FPS.
var fps=V15HUDFrameRate()
check(fps.sample(count:100,now:1,active:true)==nil,"baseline only")
check(fps.sample(count:130,now:2,active:true)==30,"30 measured FPS")
check(fps.sample(count:190,now:3,active:true)==60,"60 measured FPS")
check(fps.sample(count:202,now:3.25,active:true)==nil,"short interval ignored")
check(fps.sample(count:215,now:3.5,active:true)==50,"fractional time measured")
check(fps.sample(count:215,now:4.5,active:true)==0,"no presented frames")
check(fps.sample(count:216,now:5,active:false)==nil,"pause clears display")
check(fps.sample(count:300,now:10,active:true)==nil,"resume rebaseline")
check(fps.sample(count:20,now:11,active:true)==nil,"counter reset")
check(fps.sample(count:80,now:12,active:true)==60,"counter recovery")
check(fps.sample(count:100,now:20,active:true)==nil,"long gap not averaged")
check(fps.sample(count:120,now:Double.nan,active:true)==nil,"invalid time")
print("V15 compact HUD measured frame-rate regression PASS")
