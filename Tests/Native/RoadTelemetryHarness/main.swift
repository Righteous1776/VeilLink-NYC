import Foundation

func check(_ value:Bool,_ message:String){
    precondition(value,message)
}
func close(_ a:Double,_ b:Double,_ message:String){
    check(abs(a-b)<1e-8,message)
}
let profiles:[V15RoadTelemetryProfile]=[
    .init(family:0,mass:1600,wheelRadius:0.35,forwardLimit:44,reverseLimit:7,steeringLimit:0.52),
    .init(family:1,mass:2050,wheelRadius:0.36,forwardLimit:49,reverseLimit:7,steeringLimit:0.51),
    .init(family:2,mass:1830,wheelRadius:0.36,forwardLimit:48,reverseLimit:7,steeringLimit:0.48),
    .init(family:3,mass:1480,wheelRadius:0.34,forwardLimit:55,reverseLimit:7,steeringLimit:0.48),
    .init(family:4,mass:810,wheelRadius:0.33,forwardLimit:58,reverseLimit:5,steeringLimit:0.43),
    .init(family:5,mass:2950,wheelRadius:0.42,forwardLimit:43,reverseLimit:6,steeringLimit:0.48)
]
let tires:[V15RoadWheelTelemetry]=[
    .init(load:2.8,longitudinal:0.8,lateral:0.1,utilization:0.7),
    .init(load:2.5,longitudinal:0.6,lateral:0.2,utilization:0.5),
    .init(load:2.4,longitudinal:0.3,lateral:0.3,utilization:0.9),
    .init(load:2.3,longitudinal:0.2,lateral:0.4,utilization:0.2)
]
func sample(_ family:Int=0,tick:UInt64=1,time:Double=0,x:Double=0,y:Double=0,z:Double=0,
            speed:Double=0,steering:Double=0,phase:Double=0,pitch:Double=0,
            roll:Double=0,heave:Double=0,grip:Double=0.9,slip:Double=0,wet:Double=0,
            contacts:UInt32=15,blocked:V15RoadContactState = .clear,reverse:Bool=false,ready:Bool=true,
            wheels:[V15RoadWheelTelemetry]=tires)->V15RoadTelemetrySample{
    .init(profile:profiles[family],tick:tick,seconds:time,x:x,y:y,z:z,heading:0,
          speed:speed,steering:steering,wheelPhase:phase,pitch:pitch,roll:roll,
          heave:heave,grip:grip,slip:slip,wetness:wet,contacts:contacts,
          blocked:blocked,reverse:reverse,ready:ready,wheels:wheels)
}

for family in profiles.indices{
    let p=profiles[family]
    check(p.valid,"profile")
    let atLimit=sample(family,speed:p.forwardLimit,steering:p.steeringLimit)
    check(atLimit.valid && atLimit.fullContact && atLimit.contactCount==4,"limit")
    close(atLimit.speedFraction,1,"forward fraction")
    close(atLimit.speedKPH,p.forwardLimit*3.6,"speed kph")
    close(atLimit.speedMPH,p.forwardLimit*2.2369362920544,"speed mph")
    close(atLimit.steeringDegrees,p.steeringLimit*180/Double.pi,"steering degrees")
    close(atLimit.totalLoad,10,"normal load in m/s²")
    close(atLimit.normalForce,p.mass*10,"normal force in newtons")
    close(atLimit.longitudinalAcceleration,1.9,"longitudinal acceleration")
    close(atLimit.lateralAcceleration,1,"lateral acceleration")
    close(atLimit.longitudinalForce,1.9*p.mass,"longitudinal force")
    close(atLimit.lateralForce,p.mass,"lateral force")
    close(atLimit.maxUtilization,0.9,"utilization")
    close(atLimit.loadShare(0)!,0.28,"wheel share")
    check(atLimit.loadShare(4)==nil && !atLimit.touching(-1) && !atLimit.touching(4),"index bound")
    let reverse=sample(family,speed:-p.reverseLimit,reverse:true)
    check(reverse.valid && reverse.reverse,"reverse")
    close(reverse.speedFraction,1,"reverse fraction")
    check(!sample(family,speed:p.forwardLimit+0.01).valid,"overspeed")
    check(!sample(family,speed:-p.reverseLimit-0.01).valid,"reverse overspeed")
    check(!sample(family,steering:p.steeringLimit+0.01).valid,"steering bound")
    for mask:UInt32 in 0...15{
        let contact=sample(family,contacts:mask)
        check(contact.valid && contact.contactCount==mask.nonzeroBitCount,"contact mask")
        for i in 0..<4{
            check(contact.touching(i)==((mask & (1<<UInt32(i))) != 0),"per wheel contact")
        }
    }
    check(!sample(family,contacts:16).valid,"invalid mask")
    for invalid in [Double.nan,Double.infinity,-Double.infinity]{
        check(!sample(family,x:invalid).valid,"position finite")
        check(!sample(family,time:invalid).valid,"clock finite")
        check(!sample(family,grip:invalid).valid,"grip finite")
        check(!sample(family,slip:invalid).valid,"slip finite")
        check(!sample(family,phase:invalid).valid,"wheel finite")
    }
    check(!sample(family,slip:1.01).valid,"slip bound")
    check(!sample(family,wet:-0.1).valid,"wetness bound")
    check(!sample(family,heave:0.15).valid,"heave bound")
    check(!sample(family,wheels:[]).valid,"missing tire data")
    let noLoad=Array(repeating:V15RoadWheelTelemetry(load:0,longitudinal:0,lateral:0,utilization:0),count:4)
    check(sample(family,wheels:noLoad).loadShare(0)==nil,"zero load unavailable")
    var bad=tires
    bad[2] = .init(load:0.25,longitudinal:0,lateral:0,utilization:1.1)
    check(!sample(family,wheels:bad).valid,"invalid tire")
}
print("V15_ROAD_TELEMETRY_PROFILE PASS six families and bounded wheel data")

// Drive 60 accepted steps, deliberately republish each immutable tick.
for family in profiles.indices{
    var trip=V15RoadTripAccumulator()
    _=trip.observe(sample(family,tick:1,time:0,speed:6))
    for i in 1...60{
        let s=sample(family,tick:UInt64(i+1),time:Double(i)/60,z:-Double(i)/10,speed:6)
        let first=trip.observe(s)!
        let repeated=trip.observe(s)!
        check(first==repeated && first.segmentAccepted,"duplicate presentation")
    }
    let end=trip.reading!
    close(end.trip.distance,6,"accepted distance")
    close(end.trip.driveSeconds,1,"elapsed")
    close(end.trip.averageMovingSpeed!,6,"moving speed")
    check(end.trip.acceptedSegments==60,"segment count")
    close(end.trip.maximumSpeed,6,"max speed")
    check(trip.observe(sample(family,tick:3,time:0.1))==nil,"out of order")
    check(trip.reading==end,"old tick cannot change state")
    let jump=trip.observe(sample(family,tick:62,time:61.0/60,z:400,speed:6))!
    check(!jump.segmentAccepted && jump.trip.discontinuities==1,"teleport")
    close(jump.trip.distance,6,"no teleport mileage")
    let missing=trip.observe(sample(family,tick:63,time:62.0/60,z:400,speed:0,contacts:0,blocked:.streaming,ready:false))!
    check(!missing.segmentAccepted && missing.trip.discontinuities==2,"missing ground")
    let recovery=trip.observe(sample(family,tick:64,time:63.0/60,z:400,speed:0))!
    check(!recovery.segmentAccepted,"no mileage across recovery")
    let idle=trip.observe(sample(family,tick:65,time:64.0/60,z:400,speed:0))!
    check(idle.segmentAccepted,"idle")
    close(idle.trip.stoppedSeconds,1.0/60,"idle time")
    let reverse=trip.observe(sample(family,tick:66,time:65.0/60,z:400.01,speed:-0.6,slip:0.2,reverse:true))!
    close(reverse.trip.reverseDistance,0.01,"reverse distance")
    close(reverse.trip.slipSeconds,1.0/60,"slip time")
    close(reverse.measuredAcceleration!,-36,"signed acceleration")
    let blocked=trip.observe(sample(family,tick:67,time:66.0/60,z:400.01,speed:0,blocked:.collision))!
    close(blocked.trip.blockedSeconds,1.0/60,"blocked time")
    let oldSession=blocked.session
    check(trip.observe(nil)==nil && trip.reading==nil,"walk clears")
    let next=trip.observe(sample(family,tick:1,time:0))!
    check(next.session>oldSession && next.trip.distance==0,"new drive")
    let other=trip.observe(sample((family+1)%6,tick:2,time:0.1))!
    check(other.session>next.session && other.trip.acceptedSegments==0,"family replacement")
}
print("V15_ROAD_TELEMETRY_TRIP PASS six fixed-step sequences, reverse, recovery and discontinuity")

var trip=V15RoadTripAccumulator()
let reading=trip.observe(sample(5,tick:1,time:0))!
var gate=V15RoadTelemetryGate()
func receipt(_ epoch:UInt64,_ frame:UInt64,_ time:Double,_ value:V15RoadTelemetryReading?=reading)->V15RoadTelemetryReceipt{
    .init(epoch:epoch,frame:frame,observedAt:time,reading:value)
}
check(!gate.accept(receipt(1,1,0),currentEpoch:2),"wrong epoch")
check(gate.accept(receipt(2,1,10),currentEpoch:2),"qualified")
check(gate.visible(now:10.5,currentEpoch:2,family:5,eligible:true)==reading,"visible")
check(gate.visible(now:11.6,currentEpoch:2,family:5,eligible:true)==nil,"stale")
check(gate.visible(now:9,currentEpoch:2,family:5,eligible:true)==nil,"future sample")
check(gate.visible(now:10.1,currentEpoch:2,family:0,eligible:true)==nil,"wrong vehicle")
check(gate.visible(now:10.1,currentEpoch:2,family:5,eligible:false)==nil,"modal")
check(!gate.accept(receipt(2,1,10.1),currentEpoch:2),"duplicate")
check(!gate.accept(receipt(2,2,9),currentEpoch:2),"clock backwards")
check(gate.accept(receipt(2,2,10.2,nil),currentEpoch:2),"leave")
check(gate.visible(now:10.3,currentEpoch:2,family:5,eligible:true)==nil,"leave clears")
check(!gate.accept(receipt(2,1,10.4),currentEpoch:2),"old callback")
check(gate.accept(receipt(3,1,0.1),currentEpoch:3),"new epoch lower frame")
check(!gate.accept(receipt(2,100,100),currentEpoch:3),"stale epoch")
check(gate.visible(now:0.2,currentEpoch:3,family:5,eligible:true)==reading,"new epoch")
print("V15_ROAD_TELEMETRY_GATE PASS qualified receipts, mode, family, stale and epoch fences")
