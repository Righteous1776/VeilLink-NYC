import Foundation
func check(_ value:@autoclosure ()->Bool,_ message:String){if !value(){fatalError(message)}}
for (w,h) in [(568.0,320.0),(640,320),(740,350),(780,360),(1024,768),(1366,1024)] {
    let layout=V10HUDLayout(width:w,height:h)
    check(layout.minimumBottomWidth<=w,"controls exceed safe viewport")
    check(layout.modeSize>=44 && layout.pedalWidth>=44,"tap targets")
    check(layout.modeColumns == (w<680 ? 3:6),"mode layout")
}
var s=V10MobilityState()
s.request(.sedan);let old=s.generation;s.cancelPending()
check(s.pending==nil && s.input == .zero && !s.accelerator && !s.brake,"modal reset")
check(!s.resolve(.sedan,generation:old,decision:.accept,heading:0),"cancel invalidates old request")
print("V10 HUD layout and cancellation PASS")
