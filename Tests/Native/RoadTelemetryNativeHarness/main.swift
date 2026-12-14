import Foundation
import NYCRoadCore

// The actual C++ game core is linked into this executable. No synthetic
// force arrays or duplicate vehicle physics are used for this test.
enum Fault:Error{
    case world,ground,profile,selection,capture,restore,parking,collision
}
func check(_ value:Bool,_ message:String){
    precondition(value,message)
}
func close(_ a:Double,_ b:Double,_ message:String,tolerance:Double=1e-8){
    check(abs(a-b)<=tolerance,message+" got "+String(a)+" expected "+String(b))
}

final class NativeWorld{
    let pointer:OpaquePointer
    init(x:Double=16,z:Double=16,grade:Double=0)throws{
        guard let pointer=nyc_world_create() else{throw Fault.world}
        do{
            guard nyc_world_restore_observer(pointer,x,z) != 0 else{throw Fault.world}
            for cx in -1...1{
                for cz in -10...2{
                    let a=Float(cx*64),b=Float(cz*64),c=a+64,d=b+64
                    let by=Float(-Double(b)*grade),dy=Float(-Double(d)*grade)
                    let ground=[
                        NYCGroundTriangle(ax:a,ay:by,az:b,bx:c,by:dy,bz:d,cx:c,cy:by,cz:b),
                        NYCGroundTriangle(ax:a,ay:by,az:b,bx:a,by:dy,bz:d,cx:c,cy:dy,cz:d)
                    ]
                    let installed=ground.withUnsafeBufferPointer{
                        nyc_world_set_surveyed_physics_cell(pointer,Int32(cx),Int32(cz),
                            nil,0,$0.baseAddress,UInt32($0.count))
                    }
                    guard installed != 0 else{throw Fault.ground}
                }
            }
            nyc_world_reset_drive(pointer,0)
        }catch{
            nyc_world_destroy(pointer)
            throw error
        }
        self.pointer=pointer
    }
    deinit{nyc_world_destroy(pointer)}
    func select(_ family:UInt32)throws{
        guard nyc_world_select_drive_family(pointer,family,1)==UInt32(NYC_DRIVE_CLEAR) else{
            throw Fault.selection
        }
    }
    func capture(_ tick:UInt64,wet:Double,reverse:Bool)throws->V15RoadTelemetrySample{
        guard let value=V15RoadTelemetryNative.capture(world:pointer,tick:tick,
            seconds:Double(tick)/60,wetness:wet,reverse:reverse) else{
            let p=nyc_world_stats(pointer),d=nyc_world_drive_stats(pointer)
            let dyn=nyc_world_drive_dynamics(pointer)
            let f=nyc_world_drive_family(pointer)
            print("CAPTURE REJECT family",f,"tick",tick,"speed",d.speed,
                  "pos",p.x,p.z,"ground",d.groundY,"contacts",dyn.contacts,
                  "grip",dyn.grip,"slip",dyn.slip,"steer",dyn.steering)
            for i:UInt32 in 0..<4{
                let w=nyc_world_drive_wheel_force(pointer,i)
                print("WHEEL",i,w.load,w.longitudinal,w.lateral,w.utilization)
            }
            throw Fault.capture
        }
        return value
    }
    func step(_ command:Command,wet:Double,dt:Double=1.0/60){
        nyc_world_drive_surface(pointer,command.steer,command.gas,command.brake,
                               command.reverse ? 1:0,wet,dt)
    }
    func setCircle(x:Double,z:Double,radius:Double)throws{
        var circle=NYCDynamicCircle(x:Float(x),z:Float(z),radius:Float(radius))
        let ok=withUnsafePointer(to:&circle){nyc_world_set_dynamic(pointer,$0,1)}
        guard ok != 0 else{throw Fault.collision}
    }
    func clearCircles()throws{
        guard nyc_world_set_dynamic(pointer,nil,0) != 0 else{throw Fault.collision}
    }
}
struct Command{
    let steer,gas,brake:Double
    let reverse:Bool
    let ticks:Int
}
let trace:[Command]=[
    .init(steer:0,gas:0.65,brake:0,reverse:false,ticks:90),
    .init(steer:0.3,gas:0.35,brake:0,reverse:false,ticks:30),
    .init(steer:-0.2,gas:0.25,brake:0,reverse:false,ticks:30),
    .init(steer:0,gas:0,brake:1,reverse:false,ticks:240),
    .init(steer:0,gas:0.5,brake:0,reverse:true,ticks:60),
    .init(steer:0.15,gas:0.35,brake:0,reverse:true,ticks:30),
    .init(steer:0,gas:0,brake:1,reverse:true,ticks:240)
]
let stop=Command(steer:0,gas:0,brake:1,reverse:false,ticks:240)
let forward=Command(steer:0,gas:0.65,brake:0,reverse:false,ticks:90)
let backward=Command(steer:0,gas:0.65,brake:0,reverse:true,ticks:90)

func sameNative(_ value:V15RoadTelemetrySample,_ world:NativeWorld){
    let p=nyc_world_stats(world.pointer)
    let d=nyc_world_drive_stats(world.pointer)
    let v=nyc_world_drive_dynamics(world.pointer)
    check(value.profile.family==nyc_world_drive_family(world.pointer),"family")
    close(value.x,p.x,"native x")
    close(value.z,p.z,"native z")
    close(value.y,d.groundY,"native ground")
    close(value.speed,d.speed,"native signed speed")
    close(value.heading,d.heading,"native heading")
    close(value.steering,v.steering,"native steer")
    close(value.wheelPhase,v.wheel,"native wheel")
    close(value.pitch,v.pitch,"native pitch")
    close(value.roll,v.roll,"native roll")
    close(value.heave,v.heave,"native heave")
    close(value.grip,v.grip,"native grip")
    close(value.slip,v.slip,"native slip")
    check(value.contacts==v.contacts && value.ready==(d.ready != 0),"native support")
    check(value.blocked.rawValue==d.blocked,"native block")
    var load=0.0
    for i in 0..<4{
        let f=nyc_world_drive_wheel_force(world.pointer,UInt32(i))
        let row=value.wheels[i]
        close(row.load,f.load,"native wheel load")
        close(row.longitudinal,f.longitudinal,"native tire longitudinal")
        close(row.lateral,f.lateral,"native tire lateral")
        close(row.utilization,f.utilization,"native tire usage")
        load+=f.load
    }
    close(value.totalLoad,load,"native total load")
    if load>1e-5{
        close((0..<4).compactMap{value.loadShare($0)}.reduce(0,+),1,"wheel load distribution")
    }
}
var samples=0
for family:UInt32 in 0...5{
    guard let profile=V15RoadTelemetryNative.profile(family:family) else{throw Fault.profile}
    check(profile.valid,"real native profile")
    for grade in [-0.08,0,0.08]{
        for wet in [0.0,1.0]{
            let world=try NativeWorld(grade:grade)
            try world.select(family)
            var telemetry=V15RoadTripAccumulator()
            var tick:UInt64=0
            var last=try world.capture(tick,wet:wet,reverse:false)
            _=telemetry.observe(last)
            var actualDistance=0.0
            var sawForward=false,sawReverse=false,sawSteer=false,sawLoad=false
            var peak=0.0
            for command in trace{
                for _ in 0..<command.ticks{
                    world.step(command,wet:wet)
                    tick+=1
                    let value=try world.capture(tick,wet:wet,reverse:command.reverse)
                    sameNative(value,world)
                    let reading=telemetry.observe(value)!
                    check(telemetry.observe(value)==reading,"duplicate fixed tick")
                    if reading.segmentAccepted{
                        actualDistance+=hypot(hypot(value.x-last.x,value.z-last.z),value.y-last.y)
                    }
                    close(reading.trip.distance,actualDistance,"accepted movement census",tolerance:1e-6)
                    check(value.speed>=(-profile.reverseLimit-0.001) &&
                          value.speed<=profile.forwardLimit+0.001,"native speed envelope")
                    check(abs(value.steering)<=profile.steeringLimit+0.001,"native steering envelope")
                    sawForward = sawForward || value.speed>0.1
                    sawReverse = sawReverse || value.speed<(-0.1)
                    sawSteer = sawSteer || abs(value.steering)>0.01
                    sawLoad = sawLoad || value.totalLoad>1
                    peak=max(peak,value.absoluteSpeed)
                    last=value
                    samples+=1
                }
            }
            check(sawForward && sawReverse && sawSteer && sawLoad,"actual movement and tire force")
            check(actualDistance>1 && peak>0.1,"nonempty journey")
            check(abs(last.speed)<0.001,"stopped after braking")
            check(telemetry.reading!.trip.reverseDistance>0,"reverse traveled")
            print("V15_NATIVE_TELEMETRY_TRACE",family,grade,wet,tick,
                  "distance",actualDistance,"peak",peak)
        }
    }
}
check(samples==36*720,"complete native step census")
print("V15_NATIVE_TELEMETRY_MATRIX PASS",samples,"actual native steps")

// Native 30 Hz presentation calls must not change the underlying 60 Hz
// result or the derived signed motion/force snapshot.
for family:UInt32 in 0...5{
    let a=try NativeWorld(grade:0.04),b=try NativeWorld(grade:0.04)
    try a.select(family)
    try b.select(family)
    var tick:UInt64=0
    for command in trace{
        for _ in 0..<(command.ticks/2){
            a.step(command,wet:0.7)
            a.step(command,wet:0.7)
            b.step(command,wet:0.7,dt:2.0/60)
            tick+=2
            let x=try a.capture(tick,wet:0.7,reverse:command.reverse)
            let y=try b.capture(tick,wet:0.7,reverse:command.reverse)
            close(x.x,y.x,"cadence x")
            close(x.z,y.z,"cadence z")
            close(x.speed,y.speed,"cadence speed")
            close(x.steering,y.steering,"cadence steer")
            close(x.wheelPhase,y.wheelPhase,"cadence wheel")
            check(x.contacts==y.contacts && x.wheels==y.wheels,"cadence wheel receipt")
        }
    }
}
print("V15_NATIVE_TELEMETRY_CADENCE PASS six native profiles")

// Test the exact nondefault save/restore boundary against the live profile.
// Restoration is a new telemetry anchor, not a fictitious long trip.
for family:UInt32 in 1...5{
    let original=try NativeWorld(grade:0.03)
    try original.select(family)
    for _ in 0..<90{original.step(forward,wet:0.2)}
    let before=try original.capture(90,wet:0.2,reverse:false)
    let target=try NativeWorld(x:before.x,z:before.z,grade:0.03)
    var motion=NYCPlayerMotion()
    motion.mode=1
    motion.heading=before.heading
    motion.speed=before.speed
    var continuation=nyc_world_capture_drive_continuation(original.pointer)
    let rejected=nyc_world_restore_road_family(target.pointer,family,2,&motion,&continuation,1)
    check(rejected==UInt32(NYC_DRIVE_COLLISION),"wrong revision rejects")
    check(nyc_world_drive_family(target.pointer)==0,"wrong revision nonmutating")
    let probe=nyc_world_restore_road_family(target.pointer,family,1,&motion,&continuation,0)
    check(probe==UInt32(NYC_DRIVE_CLEAR),"native restore probe")
    check(nyc_world_drive_family(target.pointer)==0,"probe nonmutating")
    let committed=nyc_world_restore_road_family(target.pointer,family,1,&motion,&continuation,1)
    check(committed==UInt32(NYC_DRIVE_CLEAR),"native restore commit")
    let restored=try target.capture(91,wet:0.2,reverse:false)
    check(restored.profile.family==family,"restored identity")
    close(restored.speed,before.speed,"restored speed")
    close(restored.heading,before.heading,"restored heading")
    close(restored.wheelPhase,before.wheelPhase,"restored wheel")
    close(restored.steering,before.steering,"restored steer")
    close(restored.x,before.x,"restored x")
    close(restored.z,before.z,"restored z")
    var telemetry=V15RoadTripAccumulator()
    let first=telemetry.observe(restored)!
    check(first.trip.distance==0 && !first.segmentAccepted,"restore anchor")
    target.step(forward,wet:0.2)
    let next=try target.capture(92,wet:0.2,reverse:false)
    let second=telemetry.observe(next)!
    check(second.trip.distance>0 && second.segmentAccepted,"restore resumes motion")
}
print("V15_NATIVE_TELEMETRY_RESTORE PASS five nondefault native profiles")

// Actual parking transfer and re-entry, not a change of UI selection.
for family:UInt32 in 1...5{
    let world=try NativeWorld()
    try world.select(family)
    for _ in 0..<60{world.step(forward,wet:0)}
    for _ in 0..<stop.ticks{world.step(stop,wet:0)}
    let saved=try world.capture(300,wet:0,reverse:false)
    check(saved.absoluteSpeed<0.001,"parking stationary")
    let exitX=saved.x+cos(saved.heading)*2.0
    let exitZ=saved.z+sin(saved.heading)*2.0
    let probe=nyc_world_park_transfer(world.pointer,exitX,exitZ,0.35,0,0)
    check(probe==UInt32(NYC_DRIVE_CLEAR),"exit probe")
    let transfer=nyc_world_park_transfer(world.pointer,exitX,exitZ,0.35,0,1)
    check(transfer==UInt32(NYC_DRIVE_CLEAR),"exit transfer")
    check(nyc_world_leave_drive_family(world.pointer) != 0,"leave")
    var trip=V15RoadTripAccumulator()
    _=trip.observe(saved)
    _=trip.observe(nil)
    try world.setCircle(x:saved.x,z:saved.z,radius:0.35)
    check(nyc_world_enter_drive_family(world.pointer,family,saved.x,saved.z,saved.heading,0)==UInt32(NYC_DRIVE_COLLISION),"occupied reentry")
    check(nyc_world_drive_family(world.pointer)==0,"occupied rejection retains identity")
    try world.clearCircles()
    check(nyc_world_enter_drive_family(world.pointer,family,saved.x,saved.z,saved.heading,0)==UInt32(NYC_DRIVE_CLEAR),"entry preflight")
    check(nyc_world_park_transfer(world.pointer,saved.x,saved.z,0.35,0,1)==UInt32(NYC_DRIVE_CLEAR),"entry transfer")
    check(nyc_world_enter_drive_family(world.pointer,family,saved.x,saved.z,saved.heading,1)==UInt32(NYC_DRIVE_CLEAR),"entry commit")
    let reentered=try world.capture(301,wet:0,reverse:false)
    check(reentered.profile.family==family && reentered.absoluteSpeed==0,"exact reentry")
    let fresh=trip.observe(reentered)!
    check(fresh.trip.distance==0 && fresh.session==1,"new trip after exit")
}
print("V15_NATIVE_TELEMETRY_PARKING PASS five exact native family transfers")

// Collisions and missing support cannot create fictitious odometer travel.
for family:UInt32 in 0...5{
    for reverse in [false,true]{
        let world=try NativeWorld()
        try world.select(family)
        let obstacle=reverse ? 22.0:10.0
        try world.setCircle(x:16,z:obstacle,radius:0.35)
        let command=reverse ? backward:forward
        var accumulator=V15RoadTripAccumulator()
        _=accumulator.observe(try world.capture(0,wet:0,reverse:reverse))
        for i in 1...360{
            world.step(command,wet:0)
            _=accumulator.observe(try world.capture(UInt64(i),wet:0,reverse:reverse))
        }
        let stopped=accumulator.reading!
        check(stopped.sample.blocked == .collision && stopped.sample.absoluteSpeed<0.001,"actual collision")
        let distance=stopped.trip.distance
        for i in 361...420{
            world.step(command,wet:0)
            _=accumulator.observe(try world.capture(UInt64(i),wet:0,reverse:reverse))
        }
        close(accumulator.reading!.trip.distance,distance,"no odometer while blocked")
        check(accumulator.reading!.trip.blockedSeconds>0,"blocked duration")
        nyc_world_remove_physics_cell(world.pointer,0,0)
        world.step(command,wet:0)
        if let missing=V15RoadTelemetryNative.capture(world:world.pointer,tick:421,
            seconds:421.0/60,wetness:0,reverse:reverse){
            let before=accumulator.reading!.trip.distance
            let row=accumulator.observe(missing)!
            if missing.blocked == .streaming || missing.blocked == .missingGround || !missing.ready{
                check(!row.segmentAccepted,"missing support")
                close(row.trip.distance,before,"no missing coverage mileage")
            }
        }
    }
}
check(V15RoadTelemetryNative.profile(family:6)==nil,"unsupported family")
print("V15_NATIVE_TELEMETRY_CONTACT PASS twelve collision scenarios and invalid profile")
