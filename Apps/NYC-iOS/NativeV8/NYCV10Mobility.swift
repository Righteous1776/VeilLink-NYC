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
    var x=0.0, z=0.0, gas=0.0, brake=0.0, look=0.0, pitch=0.0
    var cameraGain=1.0,gyroYaw=0.0,gyroPitch=0.0
    static func axis(_ value:Double)->Double {
        guard value.isFinite,abs(value)>0.12 else{return 0}
        return (value<0 ? -1.0:1.0)*min(1,(abs(value)-0.12)/0.88)
    }
    static func trigger(_ value:Double)->Double {
        guard value.isFinite,value>0.05 else{return 0}
        return min(1,(value-0.05)/0.95)
    }
    var normalized:Self {.init(x:Self.axis(x),z:Self.axis(z),gas:Self.trigger(gas),brake:Self.trigger(brake),look:Self.axis(look),pitch:Self.axis(pitch),cameraGain:cameraGain.isFinite ? max(0.6,min(1.4,cameraGain)):1,gyroYaw:V14GyroFilter.bounded(gyroYaw),gyroPitch:V14GyroFilter.bounded(gyroPitch))}
    var neutral:Bool {x==0 && z==0 && gas==0 && brake==0 && look==0 && pitch==0}
}
// Standard extended-controller contract. Nova Pro can present itself as
// a DS4-compatible device on iOS; never key input acceptance on vendor name.
struct V14PadButtons:OptionSet {
    let rawValue:UInt16
    static let a=Self(rawValue:1<<0),b=Self(rawValue:1<<1),x=Self(rawValue:1<<2),y=Self(rawValue:1<<3)
    static let lb=Self(rawValue:1<<4),rb=Self(rawValue:1<<5),up=Self(rawValue:1<<6),down=Self(rawValue:1<<7)
    static let left=Self(rawValue:1<<8),right=Self(rawValue:1<<9),menu=Self(rawValue:1<<10),options=Self(rawValue:1<<11)
    static let ls=Self(rawValue:1<<12),rs=Self(rawValue:1<<13)
    static let l4=Self(rawValue:1<<14),r4=Self(rawValue:1<<15)
}
// Event latch: one action per logical key per poll, with neutral rearm.
// No queued actions survive context, owner or lifecycle boundaries.
struct V14NovaEventLatch{
    private var pending:V14PadButtons=[]
    private var armed=false
    mutating func reset(){pending=[];armed=false}
    mutating func capture(_ key:V14PadButtons,pressed:Bool){if armed && pressed{pending.formUnion(key)}}
    mutating func drain(held:V14PadButtons)->V14PadButtons{
        guard armed else{if held.isEmpty{armed=true};pending=[];return []}
        let result=pending;pending=[];return result
    }
}
struct V14PadEdges {
    private var previous:V14PadButtons=[]
    private var armed=false
    mutating func reset(){previous=[];armed=false}
    mutating func sample(_ held:V14PadButtons)->V14PadButtons{
        defer{previous=held}
        if !armed{if held.isEmpty{armed=true};return []}
        return held.subtracting(previous)
    }
}
enum V14PadContext:Equatable {case gameplay,map,settings,environment,photo,blocked}
enum V14PadAction:Equatable {
    case settings,map,close,interact,exitVehicle,gear,perspective,recenter
    case previousMode,nextMode,confirmMode,walk
    case previousItem,nextItem,activateItem
    case mapPin,mapClear,mapCenter,zoomIn,zoomOut,previousLandmark,nextLandmark,shutter,photo
    static func select(_ e:V14PadButtons,context:V14PadContext,mode:V10MobilityMode)->Self?{
        switch context{
        case .blocked:return nil
        case .map:
            if !e.intersection([.b,.menu,.options]).isEmpty{return .close}
            if e.contains(.a){return .mapPin};if e.contains(.x){return .mapClear}
            if e.contains(.y)||e.contains(.rs){return .mapCenter}
            if e.contains(.rb){return .zoomIn};if e.contains(.lb){return .zoomOut}
            if e.contains(.left){return .previousLandmark};if e.contains(.right){return .nextLandmark}
        case .settings,.environment:
            if !e.intersection([.b,.menu,.options]).isEmpty{return .close}
            if e.contains(.up)||e.contains(.left){return .previousItem}
            if e.contains(.down)||e.contains(.right){return .nextItem}
            if e.contains(.a){return .activateItem}
        case .photo:
            if !e.intersection([.b,.menu,.options]).isEmpty{return .close}
            if e.contains(.a)||e.contains(.x){return .shutter}
            if e.contains(.rs){return .recenter}
        case .gameplay:
            if e.contains(.menu){return .settings};if e.contains(.options){return .map}
            if e.contains(.b){return .exitVehicle}
            if e.contains(.x){return mode == .sedan ? .gear:.recenter}
            if e.contains(.y){return .perspective}
            if e.contains(.rs){return .recenter}
            if e.contains(.ls){return .photo}
            if e.contains(.left){return .previousMode};if e.contains(.right){return .nextMode}
            if e.contains(.up){return .confirmMode};if e.contains(.down){return .walk}
            if e.contains(.a){return .interact}
        }
        return nil
    }
}
struct V14PadMapCommand:Equatable {
    var serial:UInt64=0
    var dx=0.0,dy=0.0,zoom=0.0
    var action:V14PadAction?
}
/// Raw, sanitized controller telemetry for physical input diagnosis.
/// Never fed back into physics without the existing dead-zone and ownership gate.
struct V14PadReadout:Equatable{
    var lx=0.0,ly=0.0,rx=0.0,ry=0.0,lt=0.0,rt=0.0
    var buttons:V14PadButtons=[]
    static func finiteAxis(_ v:Double)->Double{v.isFinite ? max(-1,min(1,v)):0}
    static func finiteTrigger(_ v:Double)->Double{v.isFinite ? max(0,min(1,v)):0}
    var safe:Self{.init(lx:Self.finiteAxis(lx),ly:Self.finiteAxis(ly),rx:Self.finiteAxis(rx),ry:Self.finiteAxis(ry),lt:Self.finiteTrigger(lt),rt:Self.finiteTrigger(rt),buttons:buttons)}
    var analogNeutral:Bool{[lx,ly,rx,ry].allSatisfy{V13ControllerSample.axis($0)==0} && V13ControllerSample.trigger(lt)==0 && V13ControllerSample.trigger(rt)==0}
    var pressedNames:[String]{
        [(V14PadButtons.a,"A"),(.b,"B"),(.x,"X"),(.y,"Y"),(.lb,"LB"),(.rb,"RB"),(.up,"↑"),(.down,"↓"),(.left,"←"),(.right,"→"),(.menu,"+"),(.options,"−"),(.ls,"L3"),(.rs,"R3")].compactMap{buttons.contains($0.0) ? $0.1:nil}
    }
}
// Game-side conditioning for Hall sticks and analog/short-travel triggers.
// Preserve the existing mobility ABI: encode conditioned values so the
// existing V13 normalizer recovers exactly the intended response.
// Independent presets store response choices, without modifying global dead
// zones or the calibrated physical range. Invalid persisted values inherit.
struct V14NovaSceneProfiles{
    static let labels=["Global","Fast","Linear","Precision"]
    static let keys=["orbit","sedan","walk","bicycle","motorcycle","helicopter","photo"]
    private(set) var values:[Int]
    init(_ stored:String=""){
        let raw=stored.split(separator:",").compactMap{Int($0)}
        values=raw.count==21 && raw.allSatisfy{(0...3).contains($0)} ? raw:Array(repeating:0,count:21)
    }
    var stored:String{values.map(String.init).joined(separator:",")}
    mutating func step(scene:Int,axis:Int,delta:Int){
        guard (0..<7).contains(scene),(0..<3).contains(axis),abs(delta)==1 else{return}
        let i=scene*3+axis;values[i]=(values[i]+4+delta)%4
    }
    func apply(_ base:V14NovaTuning,mode:V10MobilityMode,photo:Bool)->V14NovaTuning{
        let i=(photo ? 6:Self.keys.firstIndex(of:mode.rawValue) ?? 0)*3
        func choose(_ index:Int,_ fallback:Double)->Double{switch values[index]{case 1:return 0.7;case 2:return 1;case 3:return 1.6;default:return fallback}}
        var t=base;t.steerPower=choose(i,base.steerPower);t.lookPower=choose(i+1,base.lookPower);t.triggerPower=choose(i+2,base.triggerPower);return t
    }
}
struct V14NovaTuning:Equatable{
    var leftDead=0.12,rightDead=0.12,triggerDead=0.05
    var steerPower=1.0,lookPower=1.0,triggerPower=1.0
    var shortTravel=false
    var leftTriggerLimit=1.0,rightTriggerLimit=1.0
    var leftShortOverride:Bool?=nil,rightShortOverride:Bool?=nil
    static func bounded(_ v:Double,_ fallback:Double,_ low:Double,_ high:Double)->Double{
        v.isFinite ? max(low,min(high,v)):fallback
    }
    static func axis(_ value:Double,dead:Double,power:Double)->Double{
        let v=V14PadReadout.finiteAxis(value),d=bounded(dead,0.12,0.04,0.25),p=bounded(power,1,0.65,2)
        guard abs(v)>d else{return 0}
        return (v<0 ? -1:1)*pow((abs(v)-d)/(1-d),p)
    }
    static func trigger(_ value:Double,dead:Double,power:Double,shortTravel:Bool,limit:Double=1)->Double{
        let v=V14PadReadout.finiteTrigger(value),d=bounded(dead,0.05,0.02,0.20),p=bounded(power,1,0.65,2)
        guard v>d else{return 0}
        // Short-travel mode is explicit and never assumes firmware exposes analog range.
        let ceiling=shortTravel ? min(0.55,bounded(limit,1,0.35,1)):bounded(limit,1,0.35,1)
        return pow(min(1,(v-d)/(ceiling-d)),p)
    }
    static func radial(_ x:Double,_ y:Double,dead:Double,power:Double)->SIMD2<Double>{
        let v=SIMD2(V14PadReadout.finiteAxis(x),V14PadReadout.finiteAxis(y))
        let magnitude=hypot(v.x,v.y)
        guard magnitude>0 else{return .zero}
        let response=Self.axis(min(1,magnitude),dead:dead,power:power)
        return v/magnitude*response
    }
    func condition(_ raw:V14PadReadout,radial:Bool=false)->V14PadReadout{
        func encAxis(_ v:Double)->Double{v==0 ? 0:(v<0 ? -1:1)*(0.12+0.88*abs(v))}
        func encTrigger(_ v:Double)->Double{v==0 ? 0:0.05+0.95*v}
        let l=radial ? Self.radial(raw.lx,raw.ly,dead:leftDead,power:steerPower):SIMD2(Self.axis(raw.lx,dead:leftDead,power:steerPower),Self.axis(raw.ly,dead:leftDead,power:steerPower))
        let r=radial ? Self.radial(raw.rx,raw.ry,dead:rightDead,power:lookPower):SIMD2(Self.axis(raw.rx,dead:rightDead,power:lookPower),Self.axis(raw.ry,dead:rightDead,power:lookPower))
        return .init(lx:encAxis(l.x),
                     ly:encAxis(l.y),
                     rx:encAxis(r.x),
                     ry:encAxis(r.y),
                     lt:encTrigger(Self.trigger(raw.lt,dead:triggerDead,power:triggerPower,shortTravel:leftShortOverride ?? shortTravel,limit:leftTriggerLimit)),
                     rt:encTrigger(Self.trigger(raw.rt,dead:triggerDead,power:triggerPower,shortTravel:rightShortOverride ?? shortTravel,limit:rightTriggerLimit)),buttons:raw.buttons)
    }
}
// Isolated physical-button audit. Do not guess an identity from an alias.
// One released baseline, then one or more reported button names; no commands.
struct V14NovaButtonAudit{
    private(set) var target:String?
    private(set) var deadline=0.0
    private var armed=false
    private(set) var observations:[String:String]=[:]
    mutating func begin(_ target:String,now:Double){
        self.target=target;deadline=now+8;armed=false
    }
    mutating func cancel(){target=nil;armed=false}
    mutating func sample(_ names:[String],now:Double)->Bool{
        guard let target else{return false}
        if now>=deadline{observations[target]="No input reported";cancel();return true}
        let unique=Array(Set(names)).sorted()
        if !armed{if unique.isEmpty{armed=true};return false}
        if !unique.isEmpty{observations[target]=unique.joined(separator:" + ");cancel();return true}
        return false
    }
}
// Gameplay remapping is a permutation; modal controls remain canonical.
struct V14NovaMapping:Equatable{
    static let slots:[V14PadButtons]=[.a,.b,.x,.y,.ls,.rs]
    static let labels=["A","B","X","Y","L3","R3"]
    private(set) var order:[Int]
    init(_ stored:String=""){
        let parsed=stored.split(separator:",").compactMap{Int($0)}
        order=parsed.count==6 && Set(parsed)==Set(0..<6) ? parsed:Array(0..<6)
    }
    var stored:String{order.map(String.init).joined(separator:",")}
    mutating func assign(physical:Int,logical:Int){
        guard order.indices.contains(physical),let other=order.firstIndex(of:logical) else{return}
        order.swapAt(physical,other)
    }
    func map(_ keys:V14PadButtons)->V14PadButtons{
        var result=keys
        for slot in Self.slots{result.remove(slot)}
        for i in Self.slots.indices where keys.contains(Self.slots[i]){result.insert(Self.slots[order[i]])}
        return result
    }
    // Rear shortcuts are explicitly optional aliases; standard bindings remain reachable.
    static func rear(_ keys:V14PadButtons,left:Int,right:Int)->V14PadButtons{
        var result=keys
        result.remove([.l4,.r4])
        if keys.contains(.l4),(1...6).contains(left){result.insert(slots[left-1])}
        if keys.contains(.r4),(1...6).contains(right){result.insert(slots[right-1])}
        return result
    }
    func physicalLabel(for logical:Int)->String{
        guard let i=order.firstIndex(of:logical) else{return "—"}
        return Self.labels[i]
    }
}
// Two-stage calibration: stable released baseline, then all four directions
// on each stick. Reject incomplete/unstable samples rather than amplifying noise.
struct V14NovaCalibration:Codable,Equatable{
    var lx=0.0,ly=0.0,rx=0.0,ry=0.0
    var leftRange=1.0,rightRange=1.0
    func correct(_ input:V14PadReadout)->V14PadReadout{
        func pair(_ x:Double,_ y:Double,_ cx:Double,_ cy:Double,_ range:Double)->SIMD2<Double>{
            let c=SIMD2(V14NovaTuning.bounded(cx,0,-0.12,0.12),V14NovaTuning.bounded(cy,0,-0.12,0.12))
            let v=(SIMD2(x,y)-c)/V14NovaTuning.bounded(range,1,0.70,1.15)
            let radius=hypot(v.x,v.y)
            return radius>1 ? v/radius:v
        }
        let l=pair(input.lx,input.ly,lx,ly,leftRange),r=pair(input.rx,input.ry,rx,ry,rightRange)
        return .init(lx:l.x,ly:l.y,rx:r.x,ry:r.y,lt:input.lt,rt:input.rt,buttons:input.buttons)
    }
}
struct V14NovaCalibrationRun{
    private(set) var stage=0
    private(set) var result:V14NovaCalibration?
    private(set) var message=""
    private var start=0.0,count=0
    private var sum=SIMD4<Double>.zero
    private var low=SIMD4<Double>(repeating:1),high=SIMD4<Double>(repeating:-1)
    private var center=SIMD4<Double>.zero
    private var reach=SIMD4<Double>.zero,negative=SIMD4<Double>.zero
    mutating func begin(now:Double){self=Self();stage=1;start=now;message="Release both sticks"}
    mutating func sample(_ raw:V14PadReadout,now:Double){
        guard stage != 0 else{return}
        let v=SIMD4(raw.lx,raw.ly,raw.rx,raw.ry)
        if stage==1{
            for i in 0..<4{low[i]=min(low[i],v[i]);high[i]=max(high[i],v[i])}
            sum+=v;count+=1
            guard now-start>=1 else{return}
            guard count>=20,(0..<4).allSatisfy({high[$0]-low[$0]<0.05 && abs(sum[$0]/Double(count))<=0.12}) else{stage=0;message="Unstable center; retry";return}
            center=sum/Double(count);stage=2;start=now;message="Rotate both sticks to all edges"
        }else{
            let d=v-center
            for i in 0..<4{reach[i]=max(reach[i],d[i]);negative[i]=max(negative[i],-d[i])}
            guard now-start>=6 else{return}
            guard (0..<4).allSatisfy({reach[$0]>=0.7 && negative[$0]>=0.7}) else{stage=0;message="Incomplete sweep; retry";return}
            result = .init(lx:center.x,ly:center.y,rx:center.z,ry:center.w,leftRange:min(reach.x,reach.y,negative.x,negative.y),rightRange:min(reach.z,reach.w,negative.z,negative.w))
            stage=0;message="Calibration saved"
        }
    }
}
// Measured application poll intervals, not Bluetooth transport latency.
struct V14NovaTiming{
    private(set) var samples=0,gaps=0
    private(set) var mean=0.0,peak=0.0
    private var last:Double?
    mutating func sample(_ now:Double)->Bool{
        defer{last=now}
        guard let last,now.isFinite,now>last else{return false}
        let dt=now-last
        samples+=1;mean+=(dt-mean)/Double(samples);peak=max(peak,dt)
        if dt>0.12{gaps+=1;return true}
        return false
    }
}
struct V14PadAnalogGate{
    private var context:V14PadContext?
    private var armed=false
    mutating func reset(){context=nil;armed=false}
    mutating func admit(_ readout:V14PadReadout,context next:V14PadContext)->Bool{
        if context != next{context=next;armed=false}
        if !armed{if readout.analogNeutral{armed=true};return false}
        return next == .gameplay || next == .map || next == .photo
    }
}
// Motion is presentation only. Calibrate while the controller is still;
// reject nonfinite values, clamp angular velocity, attenuate noise and
// never integrate a long runloop gap. Independent from flight steering.
struct V14GyroFilter{
    private var elapsed=0.0
    private var total=SIMD2<Double>.zero
    private var bias:SIMD2<Double>?
    private var previous=SIMD2<Double>.zero
    var calibrated:Bool{bias != nil}
    static func bounded(_ value:Double)->Double{value.isFinite ? max(-2,min(2,value)):0}
    mutating func reset(){self=Self()}
    mutating func update(pitch:Double,yaw:Double,dt:Double)->SIMD2<Double>{
        guard pitch.isFinite,yaw.isFinite,dt.isFinite,dt>0,dt<=0.05 else{reset();return .zero}
        let raw=SIMD2(pitch,yaw)
        if bias==nil{
            guard abs(pitch)<0.18,abs(yaw)<0.18 else{reset();return .zero}
            total+=raw*dt;elapsed+=dt
            if elapsed>=0.45{bias=total/elapsed}
            return .zero
        }
        let v=raw-(bias ?? .zero)
        func dead(_ x:Double)->Double{abs(x)<0.035 ? 0:Self.bounded(x)}
        let target=SIMD2(dead(v.x),dead(v.y))
        previous+=(target-previous)*(1-exp(-dt*16))
        if target == .zero && abs(previous.x)<0.005 && abs(previous.y)<0.005{previous = .zero}
        return previous
    }
}
enum V14PadModeSelection {
    // Only actual vehicles participate in quick switching.
    static let rides:[V10MobilityMode]=[.sedan,.motorcycle,.bicycle,.helicopter]
    static func rideStep(_ mode:V10MobilityMode,delta:Int)->V10MobilityMode{
        guard let i=rides.firstIndex(of:mode) else{return delta<0 ? .sedan:.helicopter}
        return rides[(i+(delta<0 ? 1:rides.count-1))%rides.count]
    }
    static func target(_ action:V14PadAction,active:V10MobilityMode,cursor:V10MobilityMode)->V10MobilityMode?{
        switch action{
        case .previousMode:return rideStep(cursor,delta:-1)
        case .nextMode:return rideStep(cursor,delta:1)
        case .confirmMode:return .orbit
        case .walk,.exitVehicle:return .walk
        default:return nil
        }
    }
    static func step(_ mode:V10MobilityMode,delta:Int)->V10MobilityMode{
        let modes=V10MobilityMode.allCases,i=modes.firstIndex(of:mode) ?? 0
        return modes[(i+(delta<0 ? modes.count-1:1))%modes.count]
    }
}
struct V13DriveCommand {
    var steer=0.0, gas=0.0, brake=0.0
    var reverse=false
}
// Touch-only flight command ownership. The two independent gestures can
// remain active at neutral; a controller cannot seize one half of the input.
struct V15FlightTouchAxes {
    enum Stick {case translation,orientation}
    private(set) var translation=SIMD2<Double>.zero
    private(set) var orientation=SIMD2<Double>.zero
    private(set) var translationHeld=false
    private(set) var orientationHeld=false
    var owns:Bool{translationHeld || orientationHeld}
    static func normalized(_ x:Double,_ y:Double)->SIMD2<Double>{
        guard x.isFinite,y.isFinite else{return .zero}
        let point=SIMD2(max(-1,min(1,x)),max(-1,min(1,y)))
        let magnitude=hypot(point.x,point.y)
        guard magnitude>0.10 else{return .zero}
        let amount=(min(1,magnitude)-0.10)/0.90
        return point/magnitude*amount
    }
    mutating func update(_ stick:Stick,x:Double,y:Double,held:Bool){
        let value=held ? Self.normalized(x,y):.zero
        switch stick{
        case .translation:translation=value;translationHeld=held
        case .orientation:orientation=value;orientationHeld=held
        }
    }
    mutating func reset(){self=Self()}
}
// A specific road family is part of the same immutable request generation
// as the mobility mode. The simulation owns parked slots per road family.
struct V15RoadSelection:Equatable {
    let family:UInt32
    let returning:Bool
    let replacing:Bool
    init(requested:UInt32?,parked:UInt32?,fallback:UInt32){
        family=requested ?? parked ?? fallback
        returning=parked == family
        replacing=parked != nil && !returning
    }
    func admitted(mask:UInt32)->Bool{
        family==0 || ((1...5).contains(family) && (mask & (1<<family)) != 0)
    }
}
/// Identity is shared across batches; the registry retains slot lifecycle.
struct V15ExternalMobilityOwner:Equatable,Hashable {
    let slotID,revision:String
    let epoch,serial,instanceGeneration:UInt64
    var valid:Bool{
        !slotID.isEmpty && slotID.utf8.count<=80 &&
        revision.utf8.count==64 && revision.utf8.allSatisfy{(48...57).contains($0)||(97...102).contains($0)} &&
        epoch>0 && serial>0 && instanceGeneration>0
    }
}
// Generic game input only. No new controller or player authority.
enum V15ExternalInputSource:String,Equatable {case touch,controller}
struct V15ExternalInputAxes:Equatable{
    var x=0.0,y=0.0,u=0.0,v=0.0,positive=0.0,negative=0.0
    var valid:Bool{
        [x,y,u,v].allSatisfy{$0.isFinite && (-1...1).contains($0)} &&
        [positive,negative].allSatisfy{$0.isFinite && (0...1).contains($0)}
    }
    var neutral:Bool{x==0 && y==0 && u==0 && v==0 && positive==0 && negative==0}
    static func controller(_ sample:V13ControllerSample)->Self{
        let n=sample.normalized
        return .init(x:n.x,y:n.z,u:n.look,v:n.pitch,positive:n.gas,negative:n.brake)
    }
}
// Separate the gamepad producer from the old walking/vehicle command
// mapper. A held digital key cannot wake a fresh external input stream.
enum V15ExternalPadSample {
    static func axes(_ readout:V14PadReadout,requireNeutral:Bool)->V15ExternalInputAxes?{
        let safe=readout.safe
        let value=V15ExternalInputAxes.controller(.init(x:safe.lx,z:-safe.ly,gas:safe.rt,
            brake:safe.lt,look:safe.rx,pitch:safe.ry))
        guard !requireNeutral || (safe.buttons.isEmpty && value.neutral) else{return nil}
        return value
    }
}
struct V15ExternalInputFrame:Equatable{
    let owner:V15ExternalMobilityOwner
    let source:V15ExternalInputSource
    let serial:UInt64
    let time:Double
    let axes:V15ExternalInputAxes
}
struct V15ExternalInputGate {
    static let maxAge=0.25
    private(set) var owner:V15ExternalMobilityOwner?
    private(set) var source:V15ExternalInputSource?
    private var serial:UInt64=0
    private var lastTime:Double = -1
    private var sample:V15ExternalInputFrame?
    private var armed=false
    private(set) var presentationActive=true
    private(set) var sceneActive=true
    /// Separate producer/UI lifecycle from the simulation scene owner.
    /// Neither barrier can reopen input closed by the other.
    mutating func setSceneActive(_ active:Bool,now:Double){
        if sceneActive != active{interrupt(now:now)}
        sceneActive=active
    }
    mutating func setPresentationActive(_ active:Bool,now:Double){
        if presentationActive != active{interrupt(now:now)}
        presentationActive=active
    }
    // A legacy controller poll may release every frame. Never cancel a
    // held touch gesture merely because the other source disconnected.
    mutating func interrupt(source:V15ExternalInputSource,now:Double){
        if self.source==source{interrupt(now:now)}
    }
    mutating func bind(_ owner:V15ExternalMobilityOwner?){
        self.owner=owner;source=nil;serial=0;lastTime = -1;sample=nil;armed=false
    }
    mutating func interrupt(now:Double){
        if now.isFinite && now>=0{lastTime=max(lastTime,now)}
        sample=nil;source=nil;armed=false
    }
    @discardableResult mutating func submit(_ next:V15ExternalInputFrame,now:Double)->Bool{
        guard presentationActive,sceneActive,let owner,next.owner==owner,next.serial>serial,next.axes.valid,
              now.isFinite,now>=0,next.time.isFinite,next.time>=0,
              next.time>=lastTime,next.time<=now,now-next.time<=Self.maxAge else{return false}
        if source != nil,now-lastTime>Self.maxAge{sample=nil;source=nil;armed=false}
        if let source,source != next.source{
            // An idle pad is not a held gesture. Touch may acquire only
            // with a fresh neutral packet; an active pad stays exclusive.
            guard source == .controller,next.source == .touch,
                  sample?.axes.neutral==true,next.axes.neutral else{return false}
            sample=nil;self.source=nil;armed=false
        }
        serial=next.serial;lastTime=next.time
        if !armed{
            guard next.axes.neutral else{sample=nil;source=nil;return false}
            armed=true
        }
        source=next.source;sample=next
        return true
    }
    @discardableResult mutating func release(owner:V15ExternalMobilityOwner,source:V15ExternalInputSource,
                                             serial:UInt64,now:Double)->Bool{
        guard owner==self.owner,source==self.source,serial>self.serial,
              now.isFinite,now>=0,now>=lastTime else{return false}
        self.serial=serial
        interrupt(now:now)
        return true
    }
    // Local producers can let the existing lock-protected owner assign
    // sequence numbers. Both explicit and local submissions share the floor.
    @discardableResult mutating func submitLocal(owner:V15ExternalMobilityOwner,source:V15ExternalInputSource,
                                                  axes:V15ExternalInputAxes,now:Double)->Bool{
        guard serial<UInt64.max else{return false}
        return submit(.init(owner:owner,source:source,serial:serial+1,time:now,axes:axes),now:now)
    }
    @discardableResult mutating func releaseLocal(owner:V15ExternalMobilityOwner,source:V15ExternalInputSource,now:Double)->Bool{
        guard serial<UInt64.max else{return false}
        return release(owner:owner,source:source,serial:serial+1,now:now)
    }
    func axes(owner:V15ExternalMobilityOwner,now:Double)->V15ExternalInputAxes{
        guard presentationActive,sceneActive,self.owner==owner,armed,let sample,now.isFinite,now>=sample.time,
              now-sample.time<=Self.maxAge else{return .init()}
        return sample.axes
    }
}
struct V15MobilityCheckpointFence:Equatable {
    let revision:UInt64
    let allowed:Bool
    func accepts(_ captured:Self?)->Bool{
        guard allowed else{return false}
        guard let captured else{return revision==0}
        return captured.allowed && captured.revision==revision
    }
}
struct V10MobilityState {
    private(set) var active: V10MobilityMode = .orbit
    private(set) var pending: V10MobilityMode?
    private(set) var pendingRoadFamily:UInt32?
    private(set) var generation: UInt64 = 0
    private(set) var externalOwner:V15ExternalMobilityOwner?
    private var externalInput=V15ExternalInputGate()
    @discardableResult mutating func submitExternalInput(_ frame:V15ExternalInputFrame,now:Double)->Bool{
        guard externalOwner==frame.owner,!externalRecoveryRequired else{return false}
        return externalInput.submit(frame,now:now)
    }
    @discardableResult mutating func releaseExternalInput(owner:V15ExternalMobilityOwner,source:V15ExternalInputSource,
                                                          serial:UInt64,now:Double)->Bool{
        guard externalOwner==owner,!externalRecoveryRequired else{return false}
        return externalInput.release(owner:owner,source:source,serial:serial,now:now)
    }
    func externalAxes(owner:V15ExternalMobilityOwner,now:Double)->V15ExternalInputAxes{
        guard externalOwner==owner,!externalRecoveryRequired else{return .init()}
        return externalInput.axes(owner:owner,now:now)
    }
    mutating func interruptExternalInput(now:Double){externalInput.interrupt(now:now)}
    mutating func interruptExternalController(now:Double){externalInput.interrupt(source:.controller,now:now)}
    mutating func externalPresentation(active:Bool,now:Double){externalInput.setPresentationActive(active,now:now)}
    @discardableResult mutating func externalScene(owner:V15ExternalMobilityOwner,active:Bool,now:Double)->Bool{
        guard externalOwner==owner,!externalRecoveryRequired,now.isFinite,now>=0 else{return false}
        externalInput.setSceneActive(active,now:now)
        return true
    }
    @discardableResult mutating func submitLocalExternalInput(owner:V15ExternalMobilityOwner,source:V15ExternalInputSource,
                                                                axes:V15ExternalInputAxes,now:Double)->Bool{
        guard externalOwner==owner,!externalRecoveryRequired else{return false}
        return externalInput.submitLocal(owner:owner,source:source,axes:axes,now:now)
    }
    @discardableResult mutating func releaseLocalExternalInput(owner:V15ExternalMobilityOwner,source:V15ExternalInputSource,now:Double)->Bool{
        guard externalOwner==owner,!externalRecoveryRequired else{return false}
        return externalInput.releaseLocal(owner:owner,source:source,now:now)
    }
    private(set) var externalRecoveryRequired=false
    private var externalHandoffRevision:UInt64=0
    var legacyControlsAllowed:Bool{externalOwner==nil && !externalRecoveryRequired}
    var checkpointAllowed:Bool{legacyControlsAllowed}
    var checkpointFence:V15MobilityCheckpointFence{
        .init(revision:externalHandoffRevision,allowed:checkpointAllowed)
    }
    mutating func claimExternal(_ owner:V15ExternalMobilityOwner,expectedGeneration:UInt64)->Bool{
        guard owner.valid,active == .walk,pending==nil,legacyControlsAllowed,
              generation==expectedGeneration,generation<UInt64.max-1,
              externalHandoffRevision<UInt64.max-1 else{return false}
        release();generation+=1;externalHandoffRevision+=1;externalOwner=owner;externalInput.bind(owner)
        // Generic bridge callers retain historical behavior. The production
        // model closes the scene barrier atomically before exposing a claim.
        externalInput.setSceneActive(true,now:0)
        return true
    }
    /// Rotate the same occupied instance through a world lifecycle barrier.
    /// Never open legacy control or a checkpoint fence between owners.
    /// Call only in the joint scene/player transaction after fresh evidence.
    mutating func rotateExternalEpoch(_ old:V15ExternalMobilityOwner,to next:V15ExternalMobilityOwner,
                                      expectedGeneration:UInt64,now:Double)->Bool{
        guard old.valid,next.valid,externalOwner==old,!externalRecoveryRequired,
              active == .walk,pending==nil,generation==expectedGeneration,
              generation<UInt64.max-1,externalHandoffRevision<UInt64.max-1,
              next.slotID==old.slotID,next.revision==old.revision,
              next.instanceGeneration==old.instanceGeneration,next.epoch>old.epoch,
              next.serial==generation+1,next.serial>old.serial,now.isFinite,now>=0
        else{return false}
        release();generation+=1;externalHandoffRevision+=1
        externalOwner=next;externalInput.bind(next)
        externalInput.setSceneActive(false,now:now)
        return true
    }
    mutating func releaseExternal(_ owner:V15ExternalMobilityOwner)->Bool{
        guard externalOwner==owner,generation<UInt64.max,externalHandoffRevision<UInt64.max else{return false}
        release();generation+=1;externalHandoffRevision+=1;externalOwner=nil;externalInput.bind(nil)
        return true
    }
    // Retirement is not a legal exit. Reconstruct a legal session before
    // re-enabling old movement or persistence.
    mutating func retireExternal(_ owner:V15ExternalMobilityOwner)->Bool{
        guard externalOwner==owner else{return false}
        release()
        if generation<UInt64.max{generation+=1}
        if externalHandoffRevision<UInt64.max{externalHandoffRevision+=1}
        externalOwner=nil;externalInput.bind(nil);externalRecoveryRequired=true
        return true
    }
    var input = SIMD2<Double>.zero
    var accelerator = false
    var brake = false
    var yaw: Float = 0
    var look: Float = 0
    private(set) var viewPitch:Float=0
    var firstPerson = false

    private(set) var reverseSelected=false
    private var pad=V13ControllerSample()
    private var padArmed=false
    private var yawLeft=false,yawRight=false
    private var flightTouch=V15FlightTouchAxes()
    private var touchOwns:Bool {input != .zero || accelerator || brake || yawLeft || yawRight || flightTouch.owns}
    mutating func releaseController(){pad = .init();padArmed=false}
    mutating func release() { input = .zero; accelerator = false; brake = false; yawLeft=false;yawRight=false;flightTouch.reset();releaseController() }
    mutating func flightStick(_ stick:V15FlightTouchAxes.Stick,x:Double,y:Double,held:Bool){
        guard legacyControlsAllowed,active == .helicopter,pending==nil else{return}
        if held{releaseController();input = .zero;accelerator=false;brake=false;yawLeft=false;yawRight=false}
        flightTouch.update(stick,x:x,y:y,held:held)
    }
    mutating func flightYaw(right:Bool,held:Bool){
        guard legacyControlsAllowed,active == .helicopter,pending==nil else{return}
        if held{releaseController()}
        if right{yawRight=held}else{yawLeft=held}
    }
    var effectiveFlightYaw:Double {
        guard legacyControlsAllowed,pending==nil,active == .helicopter else{return 0}
        if flightTouch.owns{return flightTouch.orientation.x}
        return touchOwns ? (yawLeft == yawRight ? 0:yawRight ? 1:-1):pad.look
    }
    mutating func sampleController(_ sample:V13ControllerSample?,mode:V10MobilityMode,dt:Double){
        guard legacyControlsAllowed,pending==nil,active==mode,let sample else{releaseController();return}
        let v=sample.normalized
        if touchOwns {releaseController();return}
        if !padArmed {if v.neutral{padArmed=true};return}
        pad=v
        if dt.isFinite {
            let duration=max(0,min(0.05,dt))
            let delta=Float(-v.look*1.8*duration*v.cameraGain)
            let gyroDelta=Float(-v.gyroYaw*duration*v.cameraGain)
            pitchDelta(Float((v.pitch*1.3+v.gyroPitch)*duration*v.cameraGain))
            if active == .walk || active == .orbit {yaw=(yaw+delta+gyroDelta).remainder(dividingBy:2 * .pi)}
            else {look=max(-1.55,min(1.55,look+(active == .helicopter ? 0:delta)+gyroDelta))}
        }
    }
    mutating func pitchDelta(_ value:Float){guard legacyControlsAllowed,value.isFinite,pending==nil else{return};viewPitch=V14CameraPitch.limit(viewPitch+value)}
    mutating func resetViewPitch(){viewPitch=0}
    var effectiveInput:SIMD2<Double>{
        guard legacyControlsAllowed,pending==nil else{return .zero}
        if active == .helicopter && flightTouch.owns{return flightTouch.translation}
        if touchOwns{return input}
        if active.groundVehicle{return .init(pad.x,pad.brake>0 ? pad.brake : -pad.gas)}
        return .init(pad.x,pad.z)
    }
    var effectiveLift:Double{
        guard legacyControlsAllowed,pending==nil else{return 0}
        if active == .helicopter && flightTouch.owns{return -flightTouch.orientation.y}
        return touchOwns ? lift:pad.gas-pad.brake
    }
    var driveCommand:V13DriveCommand {
        if !legacyControlsAllowed || pending != nil{return .init(steer:0,gas:0,brake:0,reverse:false)}
        return .init(steer:touchOwns ? input.x:pad.x,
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
        guard legacyControlsAllowed,generation==token,active == .orbit,pending==nil,yaw.isFinite,look.isFinite else{return false}
        generation &+= 1;active=mode;pending=nil;pendingRoadFamily=nil;release();reverseSelected=mode == .sedan && reverse
        self.yaw=yaw.remainder(dividingBy:2 * .pi)
        self.look=max(-1.55,min(1.55,look));viewPitch=0
        self.firstPerson=mode != .orbit && firstPerson
        return true
    }
    mutating func cancelPending(){
        guard legacyControlsAllowed else{release();return}
        generation &+= 1;pending=nil;pendingRoadFamily=nil;release()
    }
    mutating func request(_ mode: V10MobilityMode,roadFamily:UInt32?=nil) {
        guard legacyControlsAllowed else{release();return}
        generation &+= 1
        release()
        pending = mode == active ? nil : mode
        pendingRoadFamily = pending == .sedan ? roadFamily:nil
    }
    mutating func resolve(_ mode: V10MobilityMode, generation token: UInt64, decision: V10TransitionDecision, heading: Double) -> Bool {
        guard legacyControlsAllowed,generation == token, pending == mode else { return false }
        if decision == .wait { return false }
        pending = nil
        pendingRoadFamily=nil
        release()
        if decision == .accept {
            active = mode
            reverseSelected=false
            yaw = -Float(heading)
            look = 0;viewPitch=0
            if mode == .orbit { firstPerson = false }
        }
        return true
    }
    mutating func move(_ x: Double, _ z: Double, mode: V10MobilityMode) {
        guard legacyControlsAllowed,pending == nil, mode == active else { return }
        func axis(_ v: Double) -> Double {
            guard v.isFinite, abs(v) > 0.07 else { return 0 }
            return max(-1, min(1, v))
        }
        if axis(x) != 0 || axis(z) != 0 {releaseController()}
        input.x = axis(x)
        if !active.groundVehicle { input.y = axis(z) }
    }
    mutating func pedal(_ up: Bool, held: Bool, mode: V10MobilityMode) {
        guard legacyControlsAllowed,pending == nil, mode == active, active.powered else { return }
        if held {releaseController()}
        if up { accelerator = held } else { brake = held }
        if active.groundVehicle { input.y = brake ? 1 : accelerator ? -1 : 0 }
    }
    var lift: Double { accelerator == brake ? 0 : accelerator ? 1 : -1 }
}

// Preserve the existing 16-byte camera ABI. mode.w's integral legacy
// selection remains separated by the 0.5 threshold, and the bounded
// residual carries presentation pitch only. Zero exactly preserves V13.
enum V14CameraPitch {
    static func limit(_ value:Float)->Float{value.isFinite ? max(-0.70,min(0.70,value)):0}
    static func encode(_ pitch:Float,legacy:Bool)->Float{(legacy ? 1:0)+limit(pitch)/4}
    static func decode(_ value:Float)->Float{limit((value-(value>0.5 ? 1:0))*4)}
    static func elevation(horizontal:Float,vertical:Float,packed:Float)->Float{
        let pitch=decode(packed)
        guard pitch != 0,horizontal.isFinite,horizontal>0.0001,vertical.isFinite else{return vertical}
        let angle=max(-1.20,min(1.20,atan2(vertical,horizontal)+pitch))
        return horizontal*tan(angle)
    }
}
struct V10CameraRig {
    private(set) var yaw: Float?
    private(set) var distance: Float?
    private var pitch:Float?
    private var mode: V10MobilityMode?
    private func weight(_ dt: Double) -> Float { Float(1 - exp(-12 * max(0, min(dt, 0.1)))) }
    mutating func sampleYaw(mode next: V10MobilityMode,targetYaw: Float,dt: Double) -> Float {
        if mode != next || yaw == nil {
            yaw=targetYaw; distance=nil;pitch=nil; mode=next
        } else if let previous=yaw {
            let delta=(targetYaw-previous).remainder(dividingBy:2 * .pi)
            yaw=(previous+delta*weight(dt)).remainder(dividingBy:2 * .pi)
        }
        return yaw ?? targetYaw
    }
    mutating func samplePitch(_ target:Float,dt:Double)->Float{
        let next=V14CameraPitch.limit(target)
        pitch=pitch.map{$0+(next-$0)*weight(dt)} ?? next
        return pitch ?? next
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
// Controller-only road feel layers over the existing high-priority event gate.
struct V14NovaRoadFeel{
    private var last = -Double.infinity
    private var speed:Double?
    private var smoothedSpeed:Double?
    mutating func reset(){self=Self()}
    mutating func pulses(mode:V10MobilityMode,now:Double,speed next:Double,impact:V13VehicleHaptic?,strength:Double)->[V13VehicleHaptic.Pulse]{
        guard now.isFinite,next.isFinite,next>=0 else{reset();return []}
        let gain=Float(V14NovaTuning.bounded(strength,0.7,0,1))
        let old=speed;speed=next
        let smooth=(smoothedSpeed ?? next)*0.65+next*0.35;smoothedSpeed=smooth
        guard gain>0 else{return []}
        if let impact{last=now;return impact.pulses.map{.init(time:$0.time,intensity:$0.intensity*gain,sharpness:$0.sharpness)}}
        guard mode.powered,now-last>=0.5 else{return []}
        let brake=(old ?? next)-next
        if brake>2.5{last=now;return [.init(time:0,intensity:0.44*gain,sharpness:0.32)]}
        guard next>1.2 else{return []}
        last=now
        let scale=Float(min(1,smooth/18))
        switch mode{
        case .sedan:return [.init(time:0,intensity:(0.10+0.13*scale)*gain,sharpness:0.19)]
        case .motorcycle:return [.init(time:0,intensity:(0.17+0.19*scale)*gain,sharpness:0.65),.init(time:0.065,intensity:0.12*gain,sharpness:0.58)]
        case .bicycle:return [.init(time:0,intensity:0.10*gain,sharpness:0.78)]
        case .helicopter:return [.init(time:0,intensity:0.18*gain,sharpness:0.42),.init(time:0.09,intensity:0.14*gain,sharpness:0.38)]
        default:return []
        }
    }
}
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
    static let pilotEyeHeight:Float=1.20
    static func nearPlane(_ mode:SIMD4<Float>)->Float{isSeat(mode) && abs(mode.z+pilotEyeHeight)<0.0001 && mode.w<0.5 ? 0.08:0.5}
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

// Presentation-only preferences; stable input and save identifiers are unchanged.
enum V14Language:String,CaseIterable {
    case english, simplifiedChinese
    static let key="NYC.V14.language"
    var label:String{self == .english ? "English":"简体中文"}
    static var selected:Self{Self(rawValue:UserDefaults.standard.string(forKey:key) ?? "") ?? .english}
    func text(_ key:String)->String{
        guard self == .simplifiedChinese else{return key}
        if let translated=Self.zh[key]{return translated}
        for (prefix,translation) in [("Bear right in ","右转"),("Bear left in ","左转")] where key.hasPrefix(prefix) && key.hasSuffix(" m"){
            let number=String(key.dropFirst(prefix.count).dropLast(2))
            if let meters=Int(number),(0...100000).contains(meters){return "\(meters) 米后\(translation)"}
        }
        return key
    }
    private static let zh:[String:String]=[
        "NYC SETTINGS":"纽约 · 设置",
        "TIME & WEATHER":"时间与天气",
        "Time":"时间",
        "Weather":"天气",
        "Close settings":"关闭设置",
        "Close environment":"关闭环境面板",
        "Language":"语言",
        "Sound: On":"音效：开",
        "Sound: Off":"音效：关",
        "Photo mode":"摄影模式",
        "Resume saved observer":"恢复存档位置",
        "Restart from origin":"从起点重新开始",
        "Start device QA recording":"开始真机诊断记录",
        "Stop & export device QA":"停止并导出诊断",
        "Export black box":"导出黑匣子",
        "Vehicle haptics: On":"车辆触觉：开",
        "Vehicle haptics: Off":"车辆触觉：关",
        "Hide diagnostics":"隐藏诊断",
        "Show diagnostics":"显示诊断",
        "Trim cache":"清理缓存",
        "Use legacy on next launch":"下次启动使用旧运行时",
        "Use V14 candidate on next launch":"下次启动使用候选运行时",
        "Performance · applies on resume":"性能设置 · 恢复游戏后生效",
        "Auto":"自动",
        "Balanced":"均衡",
        "Performance":"性能优先",
        "Endurance":"续航优先",
        "Custom":"自定义",
        "FPS limit":"帧率上限",
        "60 FPS adaptive":"60 FPS 自适应",
        "Allow expanded cache":"允许扩大缓存",
        "Optional render scale":"可选渲染比例",
        "Render scale":"渲染比例",
        "Optional shadow resolution":"可选阴影分辨率",
        "Shadow resolution":"阴影分辨率",
        "Safety limits always apply. Only explicit Custom selections reduce resolution or shadows.":"安全限制始终生效。仅显式自定义设置可降低分辨率或阴影。",
        "Reset performance defaults":"恢复默认性能设置",
        "World cache preference · restart to apply":"世界缓存设置 · 重启后生效",
        "Auto · 136–208 MiB":"自动 · 136–208 MiB",
        "Standard · 136 MiB":"标准 · 136 MiB",
        "Expanded allowed · 208 MiB":"允许扩展 · 208 MiB",
        "Midday · 13:30":"正午 · 13:30",
        "Golden · 17:45":"黄金时刻 · 17:45",
        "Blue hour · 19:15":"蓝调时刻 · 19:15",
        "Night · 23:00":"夜间 · 23:00",
        "Auto cycle":"自动昼夜",
        "Automatic weather":"自动天气",
        "Clear":"晴天",
        "Overcast":"阴天",
        "Rain":"雨天",
        "Fog":"雾天",
        "NEW YORK":"纽约",
        "SEDAN":"轿车",
        "BICYCLE":"自行车",
        "MOTORCYCLE":"摩托车",
        "HELICOPTER":"直升机",
        "PEDESTRIAN":"步行",
        "R · Reverse":"R · 倒车",
        "D · Drive":"D · 前进",
        "YAW L":"左偏航",
        "YAW R":"右偏航",
        "DOWN":"下降",
        "UP":"上升",
        "BRAKE":"刹车",
        "GAS":"油门",
        "PEDAL":"踩踏",
        "Orbit":"自由视角",
        "Sedan":"轿车",
        "Walk":"步行",
        "Bicycle":"自行车",
        "Motorcycle":"摩托车",
        "Helicopter":"直升机",
        "Vehicle paint":"车辆颜色",
        "Music":"背景音乐",
        "Effects volume":"音效音量",
        "Music volume":"音乐音量",
        "Glacier silver":"冰川银",
        "Midnight blue":"午夜蓝",
        "Crimson":"绯红",
        "Graphite":"石墨灰",
        "Sand":"沙金",
        "Ocean blue":"海洋蓝",
        "Forest":"森林绿",
        "Pearl white":"珍珠白",
        "Copper":"赤铜",
        "Plum":"梅紫",
        "Slate":"岩灰",
        "Black":"曜石黑",
        "No connected road route":"未找到连通道路",
        "Stop before switching":"停车后才能切换",
        "Dismiss message":"关闭提示",
        "Drive":"驾驶",
        "NEW YORK / ATLAS":"纽约 / 城市地图",
        "Offline · tap waypoint · drag map":"离线地图 · 点击设置路点 · 拖动浏览",
        "No source landmarks available":"没有可用的地标",
        "Landmarks":"地标",
        "Explorer profile":"探索档案",
        "Pavilion map":"展馆地图",
        "Pavilion tour":"城市展馆导览",
        "Pavilion tour complete":"城市展馆导览已完成",
        "Next room":"下一展区",
        "CITY PAVILION":"城市展馆",
        "ARCHITECTURE GALLERY":"建筑展厅",
        "CITY CAFE":"城市咖啡馆",
        "UNDERGROUND CONCOURSE":"地下大厅",
        "TRANSIT EXHIBIT":"公共交通展区",
        "Read visitor guide":"阅读参观指南",
        "Inspect model":"查看建筑模型",
        "Rest":"在休息区停留",
        "Read exhibit map":"阅读展区地图",
        "Inspect transit display":"查看交通展品",
        "Navigate to current stop":"导航至当前站点",
        "Cancel mission":"取消任务",
        "Start taxi service":"开始出租车服务",
        "Start city tour":"开始城市观光",
        "Zoom out":"缩小",
        "Zoom in":"放大",
        "Center on player":"定位玩家",
        "Clear route":"清除路线",
        "Close map":"关闭地图",
        "Bus stops unavailable":"公交站不可用",
        "B · Simulated bus stop (not MTA)":"B · 模拟公交站（非 MTA 官方站点）",
        "Loading offline map…":"正在加载离线地图…",
        "Map unavailable":"地图不可用",
        "Destination reached (road access)":"已抵达目的地道路入口",
        "New York":"纽约",
        "Choose destination":"请选择目的地",
        "Loading road network…":"正在加载道路网络…",
        "Road network unavailable":"道路网络不可用",
        "Calculating road route…":"正在规划道路路线…",
        "Destination ahead":"目的地在前方",
        "Continue straight":"继续直行",
        "Taxi service":"出租车服务",
        "City tour":"城市观光",
        "Pickup":"接乘客",
        "Drop-off":"送乘客",
        "No clear transfer path":"没有安全的切换路径",
        "Parking area occupied":"停车区域被占用",
        "Invalid parking state":"无效的停车状态",
        "No clear exit beside vehicle":"车辆旁无可用下车空间",
        "Vehicle recall area occupied":"车辆召回区域被占用",
        "Vehicle entry obstructed":"上车路径受阻",
        "Vehicle spawn occupied":"载具生成区域被占用",
        "Time and weather":"时间与天气",
        "Open map":"打开地图",
        "Center camera":"重置视角",
        "Toggle camera perspective":"切换第一/第三人称",
        "Settings":"设置",
        "Open offline city map":"打开离线城市地图",
        "Change drive gear":"切换挡位",
        "Controller connected":"手柄已连接",
        "Controller controls":"手柄操作",
        "Controller quick menu":"手柄快捷菜单",
        "Controller diagnostics":"手柄输入检测",
        "Gyro camera":"体感视角",
        "Camera sensitivity":"视角灵敏度",
        "Invert vertical look":"反转垂直视角",
        "Controller gyro unavailable":"当前连接模式未提供陀螺仪",
        "Keep controller still":"保持手柄静止，正在校准",
        "Gyro ready":"陀螺仪已校准",
        "Controller disconnected":"未连接手柄",
        "No button pressed":"未按下按键",
        "Detected buttons":"已识别按键",
        "Resume game":"继续游戏",
        "Controller selection":"手柄选中载具",
        "Controller: release sticks and triggers":"手柄：请松开摇杆和扳机",
        "Time & weather":"时间与天气",
        "Export latest photo":"导出最新照片",
        "Take photograph":"拍照",
        "Vehicle type":"载具类型"
    ]
}
enum V14VehiclePaint:Int,CaseIterable {
    case silver,midnight,crimson,graphite,sand,ocean,forest,pearl,copper,plum,slate,black
    static let key="NYC.V14.vehiclePaint"
    static var selected:Self{Self(rawValue:UserDefaults.standard.object(forKey:key) as? Int ?? 5) ?? .ocean}
    var label:String{["Glacier silver","Midnight blue","Crimson","Graphite","Sand","Ocean blue","Forest","Pearl white","Copper","Plum","Slate","Black"][rawValue]}
    static func traffic(_ id:UInt32)->Int{Int((id &* 2654435761 ^ (id >> 8)) % UInt32(allCases.count))}
}


// Independent cosmetic preferences, migrated from the old shared paint.
enum V14PaintVehicle:String,CaseIterable,Codable{
    case sedan,bicycle,motorcycle,helicopter
    var label:String{switch self{case .sedan:return "Sedan";case .bicycle:return "Bicycle";case .motorcycle:return "Motorcycle";case .helicopter:return "Helicopter"}}
}
struct V14PaintSettings:Equatable {
    static let key="NYC.V14.vehiclePaintByMode"
    private var values:[String:Int]
    init(raw:[String:Int]=[:],legacy:Int=5){
        let fallback=V14VehiclePaint(rawValue:legacy) ?? .ocean
        values=Dictionary(uniqueKeysWithValues:V14PaintVehicle.allCases.map{mode in
            (mode.rawValue,(V14VehiclePaint(rawValue:raw[mode.rawValue] ?? legacy) ?? fallback).rawValue)
        })
    }
    subscript(mode:V14PaintVehicle)->V14VehiclePaint{
        get{V14VehiclePaint(rawValue:values[mode.rawValue] ?? 5) ?? .ocean}
        set{values[mode.rawValue]=newValue.rawValue}
    }
    static func load(_ defaults:UserDefaults = .standard)->Self{
        let raw=defaults.dictionary(forKey:key) ?? [:]
        let valid=raw.compactMapValues{$0 as? Int}
        return Self(raw:valid,legacy:defaults.object(forKey:V14VehiclePaint.key) as? Int ?? 5)
    }
    func save(_ defaults:UserDefaults = .standard){defaults.set(values,forKey:Self.key)}
}


// One continuous gesture, one flat wheel, no nested confirmation.
// Screen Y increases downward; controller Y increases upward.
struct V15RideWheelItem:Equatable,Identifiable{
    let mode:V10MobilityMode
    let family:UInt32?
    var id:String{family.map{"road-"+String($0)} ?? mode.rawValue}
    var icon:String{
        switch family{
        case 1:return "bolt.car"
        case 2:return "car.side"
        case 3:return "car.side.fill"
        case 4:return "flag.checkered"
        case 5:return "truck.pickup.side"
        default:return mode.icon
        }
    }
    func label(chinese:Bool)->String{
        if let family{
            let en=["Sedan","Electric GT","Muscle","Supercar","Formula","Pickup"]
            let zh=["普通轿车","电动 GT","肌肉车","超级跑车","方程式赛车","电动皮卡"]
            return family<6 ? (chinese ? zh[Int(family)]:en[Int(family)]):"—"
        }
        if !chinese{return mode.label}
        switch mode{
        case .orbit:return "自由观察"
        case .sedan:return "汽车"
        case .walk:return "步行"
        case .bicycle:return "自行车"
        case .motorcycle:return "摩托车"
        case .helicopter:return "直升机"
        }
    }
    func shortLabel(chinese:Bool)->String{
        if let family{
            let en=["Sedan","GT","Muscle","Super","Formula","Pickup"]
            let zh=["轿车","电动 GT","肌肉车","超跑","方程式","皮卡"]
            return family<6 ? (chinese ? zh[Int(family)]:en[Int(family)]):"—"
        }
        return label(chinese:chinese)
    }
}
struct V15RideWheel:Equatable{
    private(set) var open=false
    private(set) var highlighted:Int?
    private(set) var items:[V15RideWheelItem]=[]
    private(set) var pointer=SIMD2<Double>.zero
    private(set) var ownedFamily:UInt32?
    private(set) var allowsReplacement=false
    private(set) var parkedFamilies:Set<UInt32>=[]
    private var neutralRequired=true
    static let touchDead=18.0
    static let touchFull=62.0
    static let stickDead=0.38
    // Small angular hysteresis avoids flicker between adjacent wedges.
    static let sectorHysteresis=4.0*Double.pi/180
    static let other:[V15RideWheelItem]=[.init(mode:.motorcycle,family:nil),.init(mode:.bicycle,family:nil),
        .init(mode:.walk,family:nil),.init(mode:.orbit,family:nil),.init(mode:.helicopter,family:nil)]
    var selected:V15RideWheelItem?{highlighted.flatMap{items.indices.contains($0) ? items[$0]:nil}}
    func available(_ item:V15RideWheelItem)->Bool{
        guard let family=item.family,let ownedFamily else{return true}
        return family==ownedFamily || allowsReplacement
    }
    func replacesOwned(_ item:V15RideWheelItem)->Bool{
        guard allowsReplacement,let ownedFamily,let family=item.family else{return false}
        return family != ownedFamily
    }
    func isParked(_ item:V15RideWheelItem)->Bool{
        guard let family=item.family else{return false}
        return parkedFamilies.contains(family)
    }
    mutating func begin(admitted:[UInt32],owned:UInt32?=nil,allowReplacement:Bool=false,parked:[UInt32]=[]){
        let ids=[0]+Set(admitted.filter{(1...5).contains($0)}).sorted()
        items=ids.map{.init(mode:.sedan,family:$0)}+Self.other
        ownedFamily=owned
        allowsReplacement=allowReplacement
        parkedFamilies=Set(parked).intersection(Set(ids))
        highlighted=nil;pointer = .zero;open=true;neutralRequired=true
    }
    mutating func cancel(){self=Self()}
    static func sector(x:Double,y:Double,count:Int,dead:Double)->Int?{
        guard count>0,count<=12,x.isFinite,y.isFinite,dead.isFinite,dead>=0,
              hypot(x,y)>max(0,dead) else{return nil}
        let turn=2*Double.pi
        let angle=atan2(x,-y)
        let width=turn/Double(count)
        let positive=(angle+width/2+turn).truncatingRemainder(dividingBy:turn)
        return min(count-1,Int(floor(positive/width)))
    }
    static func center(index:Int,count:Int,radius:Double)->SIMD2<Double>{
        guard count>0,(0..<count).contains(index),radius.isFinite else{return .zero}
        let a=Double(index)*2*Double.pi/Double(count)
        return SIMD2(sin(a)*radius,-cos(a)*radius)
    }
    private mutating func clearAim(){
        pointer = .zero
        highlighted=nil
    }
    private mutating func update(x:Double,y:Double,dead:Double,full:Double){
        guard open else{return}
        guard x.isFinite,y.isFinite,full>dead else{clearAim();return}
        let length=hypot(x,y)
        guard length.isFinite else{clearAim();return}
        let scale=length>0 ? min(1,length/full)/length:0
        pointer=SIMD2(x*scale,y*scale)
        guard let next=Self.sector(x:x,y:y,count:items.count,dead:dead) else{
            highlighted=nil;return
        }
        if let current=highlighted,current != next,items.indices.contains(current){
            let angle=atan2(x,-y)
            let center=Double(current)*2*Double.pi/Double(items.count)
            let distance=abs(atan2(sin(angle-center),cos(angle-center)))
            let halfWidth=Double.pi/Double(items.count)
            if distance<=halfWidth+Self.sectorHysteresis{return}
        }
        highlighted=next
    }
    mutating func touch(x:Double,y:Double){
        update(x:x,y:y,dead:Self.touchDead,full:Self.touchFull)
    }
    mutating func aim(x:Double,y:Double){
        guard open else{return}
        guard x.isFinite,y.isFinite,hypot(x,y).isFinite else{
            clearAim();neutralRequired=true;return
        }
        if neutralRequired{
            if hypot(x,y)<0.22{neutralRequired=false}
            return
        }
        update(x:x,y:-y,dead:Self.stickDead,full:1)
    }
    // Returning to neutral cancels, including when a locked model was highlighted.
    mutating func release()->V15RideWheelItem?{
        let item=selected.flatMap{available($0) ? $0:nil}
        cancel();return item
    }
}
// Physical D-pad hold recognizer. No edge callback can open the wheel;
// an actual continuous held sample must cross the threshold.
struct V15RideHold:Equatable{
    enum Event:Equatable{case idle,waiting,opened,holding,released,cancelled}
    static let delay=0.28
    private var armed=false
    private var since:Double?
    private var opened=false
    mutating func reset(){self=Self()}
    mutating func poll(held:Bool,now:Double,eligible:Bool)->Event{
        guard eligible,now.isFinite else{
            let active=opened || since != nil
            reset();return active ? .cancelled:.idle
        }
        if !held{
            let event:Event=opened ? .released:since != nil ? .cancelled:.idle
            armed=true;since=nil;opened=false;return event
        }
        guard armed else{return .idle}
        guard let start=since else{since=now;return .waiting}
        guard now>=start else{reset();return .cancelled}
        if opened{return .holding}
        if now-start>=Self.delay{opened=true;return .opened}
        return .waiting
    }
}
