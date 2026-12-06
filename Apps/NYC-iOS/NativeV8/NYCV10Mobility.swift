import Foundation

// One requested/active mode, one transition owner (the render thread).
enum V10MobilityMode: String, CaseIterable {
    case orbit, sedan, walk, bicycle, motorcycle, helicopter
    var label: String {
        switch self {
        case .orbit: return "Orbit"
        case .sedan: return "Drive"
        case .walk: return "Walk"
        case .bicycle: return "Bicycle"
        case .motorcycle: return "Motorcycle"
        case .helicopter: return "Helicopter"
        }
    }
    var icon: String {
        switch self {
        case .orbit: return "globe.americas"
        case .sedan: return "car.fill"
        case .walk: return "figure.walk"
        case .bicycle: return "bicycle"
        case .motorcycle: return "motorcycle"
        case .helicopter: return "airplane"
        }
    }
    var powered: Bool { self != .orbit && self != .walk }
    var groundVehicle: Bool { self == .sedan || self == .bicycle || self == .motorcycle }
    var rideCode: UInt32 { self == .bicycle ? 1 : self == .motorcycle ? 2 : self == .helicopter ? 3 : 0 }
    var chaseDistance: Float {
        switch self {
        case .orbit: return 110
        case .sedan: return 9
        case .walk: return 4.5
        case .bicycle: return 4.8
        case .motorcycle: return 6.5
        case .helicopter: return 11.4
        }
    }
    // Approximate eye anchors pending asset-specific cockpit QA.
    var eyeHeight: Float {
        switch self {
        case .sedan: return 1.35
        case .walk: return 1.65
        case .bicycle: return 1.70
        case .motorcycle: return 1.55
        case .helicopter: return 1.65
        case .orbit: return 1.65
        }
    }
}

enum V10TransitionDecision: Equatable {
    case accept, wait, reject(String)
    static func evaluate(from: V10MobilityMode, to: V10MobilityMode, altitude: Double,
                         verticalSpeed: Double, speed: Double, clearance: UInt32) -> Self {
        if from == to { return .accept }
        if from == .helicopter && (altitude > 0.5 || abs(verticalSpeed) > 0.5) {
            return .reject("Land before switching")
        }
        if from.powered && abs(speed) > 0.8 { return .reject("Stop before switching") }
        if from.powered && to.powered {return .reject("Exit vehicle before switching")}
        if to == .orbit { return .accept }
        switch clearance {
        case 0: return .accept
        case 1: return .wait
        case 2: return .reject("Spawn obstructed")
        default: return .reject("No valid ground")
        }
    }
}

// Analog gamepad inputs are isolated from touch controls.
struct V13ControllerSample {
    var x=0.0, z=0.0, gas=0.0, brake=0.0, look=0.0
    static func axis(_ value:Double)->Double {
        guard value.isFinite,abs(value)>0.12 else{return 0}
        return (value<0 ? -1.0:1.0)*min(1,(abs(value)-0.12)/0.88)
    }
    static func trigger(_ value:Double)->Double {
        guard value.isFinite,value>0.05 else{return 0}
        return min(1,(value-0.05)/0.95)
    }
    var normalized:Self {.init(x:Self.axis(x),z:Self.axis(z),gas:Self.trigger(gas),brake:Self.trigger(brake),look:Self.axis(look))}
    var neutral:Bool {x==0 && z==0 && gas==0 && brake==0 && look==0}
}
struct V13DriveCommand {
    var steer=0.0, gas=0.0, brake=0.0
    var reverse=false
}
struct V10MobilityState {
    private(set) var active: V10MobilityMode = .orbit
    private(set) var pending: V10MobilityMode?
    private(set) var generation: UInt64 = 0
    var input = SIMD2<Double>.zero
    var accelerator = false
    var brake = false
    var yaw: Float = 0
    var look: Float = 0
    var firstPerson = false

    private(set) var reverseSelected=false
    private var pad=V13ControllerSample()
    private var padArmed=false
    private var yawLeft=false,yawRight=false
    private var touchOwns:Bool {input != .zero || accelerator || brake || yawLeft || yawRight}
    mutating func releaseController(){pad = .init();padArmed=false}
    mutating func release() { input = .zero; accelerator = false; brake = false; yawLeft=false;yawRight=false;releaseController() }
    mutating func flightYaw(right:Bool,held:Bool){
        guard active == .helicopter,pending==nil else{return}
        if held{releaseController()}
        if right{yawRight=held}else{yawLeft=held}
    }
    var effectiveFlightYaw:Double {
        guard active == .helicopter else{return 0}
        return touchOwns ? (yawLeft == yawRight ? 0:yawRight ? 1:-1):pad.look
    }
    mutating func sampleController(_ sample:V13ControllerSample?,mode:V10MobilityMode,dt:Double){
        guard pending==nil,active==mode,let sample else{releaseController();return}
        let v=sample.normalized
        if touchOwns {releaseController();return}
        if !padArmed {if v.neutral{padArmed=true};return}
        pad=v
        if dt.isFinite {
            let delta=Float(-v.look*1.8*max(0,min(0.05,dt)))
            if active == .walk || active == .orbit {yaw=(yaw+delta).remainder(dividingBy:2 * .pi)}
            else if active != .helicopter {look=max(-1.55,min(1.55,look+delta))}
        }
    }
    var effectiveInput:SIMD2<Double>{
        if touchOwns{return input}
        if active.groundVehicle{return .init(pad.x,pad.brake>0 ? pad.brake : -pad.gas)}
        return .init(pad.x,pad.z)
    }
    var effectiveLift:Double{touchOwns ? lift:pad.gas-pad.brake}
    var driveCommand:V13DriveCommand {
        .init(steer:touchOwns ? input.x:pad.x,
              gas:touchOwns ? (accelerator && !brake ? 1:0):(pad.brake>0 ? 0:pad.gas),
              brake:touchOwns ? (brake ? 1:0):pad.brake,reverse:reverseSelected)
    }
    mutating func selectReverse(_ reverse:Bool,stopped:Bool)->Bool {
        guard active == .sedan,pending==nil,stopped else{return false}
        release();reverseSelected=reverse;return true
    }
    // Only the simulation owner calls this after native restore preflight.
    // A newer user request must win over an older continuation.
    mutating func restoreMode(_ mode:V10MobilityMode,token:UInt64,yaw:Float,look:Float,firstPerson:Bool,reverse:Bool=false)->Bool{
        guard generation==token,active == .orbit,pending==nil,yaw.isFinite,look.isFinite else{return false}
        generation &+= 1;active=mode;pending=nil;release();reverseSelected=mode == .sedan && reverse
        self.yaw=yaw.remainder(dividingBy:2 * .pi)
        self.look=max(-1.55,min(1.55,look))
        self.firstPerson=mode != .orbit && firstPerson
        return true
    }
    mutating func cancelPending(){
        generation &+= 1;pending=nil;release()
    }
    mutating func request(_ mode: V10MobilityMode) {
        generation &+= 1
        release()
        pending = mode == active ? nil : mode
    }
    mutating func resolve(_ mode: V10MobilityMode, generation token: UInt64, decision: V10TransitionDecision, heading: Double) -> Bool {
        guard generation == token, pending == mode else { return false }
        if decision == .wait { return false }
        pending = nil
        release()
        if decision == .accept {
            active = mode
            reverseSelected=false
            yaw = -Float(heading)
            look = 0
            if mode == .orbit { firstPerson = false }
        }
        return true
    }
    mutating func move(_ x: Double, _ z: Double, mode: V10MobilityMode) {
        guard pending == nil, mode == active else { return }
        func axis(_ v: Double) -> Double {
            guard v.isFinite, abs(v) > 0.07 else { return 0 }
            return max(-1, min(1, v))
        }
        if axis(x) != 0 || axis(z) != 0 {releaseController()}
        input.x = axis(x)
        if !active.groundVehicle { input.y = axis(z) }
    }
    mutating func pedal(_ up: Bool, held: Bool, mode: V10MobilityMode) {
        guard pending == nil, mode == active, active.powered else { return }
        if held {releaseController()}
        if up { accelerator = held } else { brake = held }
        if active.groundVehicle { input.y = brake ? 1 : accelerator ? -1 : 0 }
    }
    var lift: Double { accelerator == brake ? 0 : accelerator ? 1 : -1 }
}

struct V10CameraRig {
    private(set) var yaw: Float?
    private(set) var distance: Float?
    private var mode: V10MobilityMode?
    private func weight(_ dt: Double) -> Float { Float(1 - exp(-12 * max(0, min(dt, 0.1)))) }
    mutating func sampleYaw(mode next: V10MobilityMode,targetYaw: Float,dt: Double) -> Float {
        if mode != next || yaw == nil {
            yaw=targetYaw; distance=nil; mode=next
        } else if let previous=yaw {
            let delta=(targetYaw-previous).remainder(dividingBy:2 * .pi)
            yaw=(previous+delta*weight(dt)).remainder(dividingBy:2 * .pi)
        }
        return yaw ?? targetYaw
    }
    // Probe at the rendered yaw, then apply the resulting safe distance.
    mutating func sampleDistance(limit: Float,dt: Double) -> Float {
        if let previous=distance {
            distance=limit < previous ? limit : previous+(limit-previous)*weight(dt)
        } else { distance=limit }
        return distance ?? limit
    }
}


// Pure event classifier; no UI or hardware on the simulation/render thread.
enum V13VehicleHaptic:Equatable {
    case impact,traction,suspension
    struct Pulse:Equatable {
        let time:Double
        let intensity,sharpness:Float
    }
    var pulses:[Pulse] {
        switch self{
        case .impact:return [.init(time:0,intensity:0.90,sharpness:0.65),.init(time:0.055,intensity:0.36,sharpness:0.25)]
        case .traction:return [.init(time:0,intensity:0.30,sharpness:0.85),.init(time:0.065,intensity:0.38,sharpness:0.75),.init(time:0.13,intensity:0.24,sharpness:0.65)]
        case .suspension:return [.init(time:0,intensity:0.42,sharpness:0.28)]
        }
    }
}
// Output fallback order is deterministic and never duplicates a successful event.
enum V13HapticOutput:Equatable {
    case controller,device,uiKit
    static func candidates(controller:Bool,device:Bool)->[Self]{
        (controller ? [.controller]:[]) + (device ? [.device]:[]) + [.uiKit]
    }
}
struct V13VehicleHapticGate {
    private var previous:(time:Double,speed:Double,blocked:UInt32,heave:Double)?
    private var lastEvent = -Double.infinity
    mutating func reset(){previous=nil;lastEvent = -Double.infinity}
    mutating func sample(now:Double,speed:Double,blocked:UInt32,slip:Double,heave:Double)->V13VehicleHaptic?{
        guard [now,speed,slip,heave].allSatisfy({$0.isFinite}),speed>=0 else{reset();return nil}
        defer{previous=(now,speed,blocked,heave)}
        guard let old=previous,now>old.time,now-old.time<=0.75 else{lastEvent = -Double.infinity;return nil}
        guard now-lastEvent>=0.35 else{return nil}
        let event:V13VehicleHaptic?
        if blocked==2 && old.blocked != 2 && old.speed>1.5 && old.speed-speed>1.0 {event = .impact}
        else if blocked==0 && speed>3 && slip>0.25 && now-lastEvent>=0.85 {event = .traction}
        else if blocked==0 && speed>1 && abs(heave-old.heave)>0.025 && now-lastEvent>=0.55 {event = .suspension}
        else {event=nil}
        if event != nil{lastEvent=now}
        return event
    }
}


// First-person sedan uses the spare fractional mode.x range. The actual
// heading (not camera yaw/look direction) anchors the left-seat eye.
enum V13SedanCamera {
    static func encode(heading:Double)->Float{
        guard heading.isFinite else{return 1}
        let h=heading.truncatingRemainder(dividingBy:2*Double.pi)
        let wrapped=h>Double.pi ? h-2*Double.pi:h < -Double.pi ? h+2*Double.pi:h
        return 1+Float(wrapped)/8
    }
    static func offset(encoded:Float)->SIMD2<Float>{
        let a=Float.pi-(encoded-1)*8
        return SIMD2(0.38*cos(a)-0.12*sin(a),-0.38*sin(a)-0.12*cos(a))
    }
    static func isSeat(_ mode:SIMD4<Float>)->Bool{mode.z<0 && mode.x>0.5 && mode.x<1.5}
}


// A request belongs to one generation; a stale deadline cannot cancel a
// subsequent request or a completed transition.
struct V13MobilityDeadline {
    private var token:UInt64?
    private var start:Double=0
    mutating func begin(generation:UInt64,now:Double){
        guard now.isFinite else{clear();return}
        token=generation;start=now
    }
    mutating func clear(){token=nil;start=0}
    func expired(generation:UInt64,now:Double)->Bool{
        token==generation && now.isFinite && now>=start && now-start>=8
    }
}
