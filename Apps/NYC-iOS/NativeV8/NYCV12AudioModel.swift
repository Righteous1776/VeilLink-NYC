import Foundation

enum V13SourceKind:UInt32,Hashable {case car,bus,pedestrian}
struct V12AudioSource: Equatable {
    let id:UInt32
    let x,y,z,speed:Double
    var kind:V13SourceKind = .car
}
struct V12AudioVoice: Equatable {
    let id:UInt32
    let x,y,z,gain,rate:Float
    var kind:V13SourceKind = .car
    var key:UInt64{UInt64(kind.rawValue)<<32 | UInt64(id)}
}
enum V13AcousticZone:Int,Equatable {case outdoor,cabin,lobby,gallery,cafe,concourse,platform
    var roomGain:Float{switch self{case .outdoor:return 0;case .cabin:return 0.025;case .lobby:return 0.035;case .gallery:return 0.025;case .cafe:return 0.065;case .concourse:return 0.075;case .platform:return 0.085}}
    var stepScale:Float{switch self{case .outdoor,.cabin:return 1;case .gallery:return 0.7;case .cafe:return 0.8;case .lobby:return 1;case .concourse,.platform:return 1.15}}
}
struct V12AudioFrame {
    let voices:[V12AudioVoice]
    let wind,rain,traffic,stepGain,playerGain,playerRate:Float
    let playerKind:Int // 0 none, 1 motor, 2 rotor
    let yaw:Float
    var zone:V13AcousticZone = .outdoor
    var roomGain:Float=0
    var contactFootsteps=false
}
struct V12AudioMixer {
    private var lastDistance:Double?
    private var strideRemainder=0.0
    private var indoorPrevious:(zone:V13AcousticZone,x:Double,z:Double)?
    private var indoorDistance=0.0
    mutating func reset(){lastDistance=nil;strideRemainder=0;indoorPrevious=nil;indoorDistance=0}
    static func unit(_ x:Double)->Double{x.isFinite ? max(0,min(1,x)):0}
    mutating func sample(sources:[V12AudioSource],x:Double,y:Double,z:Double,yaw:Double,
        playerSpeed:Double,playerKind:Int,walking:Bool,walkDistance:Double,
        rain:Double,pressure:UInt32,zone:V13AcousticZone = .outdoor,synchronizedFootsteps:Bool=false)->V12AudioFrame {
        let limit=pressure>=2 ? 2:pressure==1 ? 4:6
        let ordered=sources.compactMap{s -> (V12AudioSource,Double)? in
            let d=hypot(hypot(s.x-x,s.z-z),s.y-y)
            guard d.isFinite,s.speed.isFinite,d <= (s.kind == .pedestrian ? 22:160),s.kind != .pedestrian || abs(s.speed)>0.15 else{return nil}
            return (s,d)
        }.sorted{a,b in a.1==b.1 ? a.0.id<b.0.id:a.1<b.1}
        var seen=Set<UInt64>()
        let voices=ordered.filter{seen.insert(UInt64($0.0.kind.rawValue)<<32 | UInt64($0.0.id)).inserted}.prefix(limit).map{s,d in
            let fade=s.kind == .pedestrian ? Self.unit((22-d)/18):Self.unit((160-d)/48)
            let base=s.kind == .pedestrian ? 0.07:s.kind == .bus ? 0.20:0.12
            return V12AudioVoice(id:s.id,x:Float(s.x-x),y:Float(s.y-y),z:Float(s.z-z),
                gain:Float((base+Self.unit(abs(s.speed)/12)*0.12)*fade*fade)*(zone == .cabin ? 0.4:1),
                rate:s.kind == .pedestrian ? Float(0.7+Self.unit(abs(s.speed)/2.5)*0.7):Float(0.7+Self.unit(abs(s.speed)/24)*1.35),kind:s.kind)
        }
        let speed=Self.unit(abs(playerSpeed)/32),wet=Self.unit(rain)
        var step:Float=0
        if synchronizedFootsteps && walking{
            lastDistance=nil;strideRemainder=0
        }else if walking,walkDistance.isFinite,walkDistance>=0 {
            if let lastDistance,walkDistance>=lastDistance,walkDistance-lastDistance<=1 {
                strideRemainder+=walkDistance-lastDistance
                let stride=V14AudioPreferences.stepLength(playerSpeed)
                if strideRemainder>=stride {
                    strideRemainder=strideRemainder.truncatingRemainder(dividingBy:stride)
                    step=Float(0.12+0.12*Self.unit(abs(playerSpeed)/4.2))
                }
            }else{strideRemainder=0}
            lastDistance=walkDistance
        }else{reset()}
        return .init(voices:Array(voices),wind:Float(0.035+0.14*speed+0.06*wet)*(zone == .cabin ? 0.35:1),
            rain:Float(0.19*wet),traffic:Float(0.055*Self.unit(Double(ordered.filter{$0.0.kind != .pedestrian}.count)/18))*(zone == .cabin ? 0.35:1),
            stepGain:step,playerGain:playerKind==0 ? 0:Float(0.14+0.13*speed),
            playerRate:Float(0.75+speed*1.25),playerKind:playerKind,yaw:yaw.isFinite ? Float(yaw):0,zone:zone,roomGain:zone.roomGain,contactFootsteps:synchronizedFootsteps && walking)
    }
    mutating func sampleIndoor(zone:V13AcousticZone,x:Double,z:Double,yaw:Double,dt:Double,pressure:UInt32)->V12AudioFrame{
        guard zone != .outdoor,zone != .cabin,x.isFinite,z.isFinite,dt.isFinite,dt>0 else{reset();return .init(voices:[],wind:0,rain:0,traffic:0,stepGain:0,playerGain:0,playerRate:1,playerKind:0,yaw:0)}
        var speed=0.0
        if let p=indoorPrevious,p.zone==zone{
            let delta=hypot(x-p.x,z-p.z)
            if delta<=1{indoorDistance+=delta;speed=min(4.2,delta/max(0.01,dt))}else{lastDistance=nil;strideRemainder=0;indoorDistance=0}
        }else{lastDistance=nil;strideRemainder=0;indoorDistance=0}
        indoorPrevious=(zone,x,z)
        let step=sample(sources:[],x:0,y:0,z:0,yaw:yaw,playerSpeed:speed,playerKind:0,walking:true,walkDistance:indoorDistance,rain:0,pressure:pressure,zone:zone).stepGain
        return .init(voices:[],wind:0,rain:0,traffic:0,stepGain:min(0.3,step*zone.stepScale),playerGain:0,playerRate:1,playerKind:0,yaw:yaw.isFinite ? Float(yaw):0,zone:zone,roomGain:zone.roomGain)
    }
    mutating func leaveIndoor(){if indoorPrevious != nil{reset()}}
}

/// Deterministic procedural mono waveforms inspired by the original game's
/// combustion pulses, filtered wind and transient footsteps; no external audio.
enum V12AudioWave:CaseIterable {
    case engine,rotor,wind,rain,traffic,footstep,room,bus,pedestrian,music
    static let rate=24000
    func samples()->[Float] {
        let n=self == .footstep ? 5520:self == .music ? Self.rate*16:Self.rate*2
        var seed:UInt32=0x93a517d3,low=0.0,mid=0.0
        // Preallocate the score once, never allocate chord arrays per sample.
        let chords:[[Double]]=[[130.81,164.81,196,246.94],[110,130.81,164.81,196],[87.31,130.81,174.61,220],[98,146.83,196,246.94]]
        var out=[Float]();out.reserveCapacity(n)
        for i in 0..<n {
            let t=Double(i)/Double(Self.rate)
            seed=1664525 &* seed &+ 1013904223
            let noise=Double(seed)/Double(UInt32.max)*2-1
            low+=(noise-low)*0.012;mid+=(noise-mid)*0.16
            let v:Double
            switch self {
            case .engine:
                let cycle=(t*40).truncatingRemainder(dividingBy:1)
                v=0.40*sin(2*Double.pi*40*t)+0.18*sin(2*Double.pi*80*t)+0.18*exp(-cycle*7)*sin(2*Double.pi*120*t)+mid*0.15
            case .bus:
                let pulse=(t*26).truncatingRemainder(dividingBy:1)
                v=0.32*sin(2*Double.pi*26*t)+0.18*sin(2*Double.pi*52*t)+mid*0.23*exp(-pulse*3)
            case .pedestrian:
                let step=t.truncatingRemainder(dividingBy:0.5)
                v=(mid-low)*(1-exp(-step*200))*exp(-step*38)*0.75
            case .rotor:
                let pulse=(t*20).truncatingRemainder(dividingBy:1)
                v=sin(2*Double.pi*20*t)*0.22+exp(-pulse*5)*(0.30*mid+0.15*sin(2*Double.pi*60*t))
            case .wind:v=low*1.7+mid*0.12
            case .rain:v=(mid-low)*0.34+low*0.22
            case .traffic:v=low*1.4+sin(2*Double.pi*55*t)*0.08+mid*0.08
            case .room:v=low*0.9+sin(2*Double.pi*60*t)*0.12+sin(2*Double.pi*120*t)*0.045
            case .footstep:
                let sole=max(0,t-0.048)
                // Short heel thump and filtered sole texture, not a white-noise click.
                v=0.42*sin(2*Double.pi*92*t)*(1-exp(-t*180))*exp(-t*34)+(mid-low)*0.38*(1-exp(-t*220))*exp(-t*48)+(mid-low)*0.24*(1-exp(-sole*180))*exp(-sole*38)
            case .music:
                // Original procedural four-chord ambient bed, no external recording.
                let bar=min(3,Int(t/4)),u=t-Double(bar)*4
                let envelope=min(1,u/0.65,(4-u)/0.65)
                var pad=0.0
                for hz in chords[bar]{
                    pad+=sin(2*Double.pi*hz*t)*0.07+sin(2*Double.pi*hz*2*t)*0.012
                }
                v=pad*max(0,envelope)*(0.82+0.18*sin(2*Double.pi*0.25*t))
            }
            let fade=min(1,Double(i)/240,Double(n-1-i)/240)
            out.append(Float(max(-0.8,min(0.8,v*fade))))
        }
        return out
    }
}

/// Value mailbox: the newest continuous frame replaces the previous one,
/// but a fresh transient survives that replacement. At most one footstep is
/// retained; overdue events are dropped rather than played in a burst.
struct V12AudioExchange {
    private(set) var epoch:UInt64=0
    private(set) var active=false
    private var frame:V12AudioFrame?
    private var latest:(value:V12AudioFrame,time:Double)?
    private var lastReceipt:UInt64?
    private var step:(gain:Float,time:Double)?
    private(set) var overwrittenSteps:UInt64=0
    private(set) var expiredSteps:UInt64=0
    mutating func setActive(_ value:Bool,epoch next:UInt64)->Bool {
        guard next>=epoch else{return false}
        let changed=next != epoch || active != value
        if changed {frame=nil;step=nil;latest=nil;lastReceipt=nil}
        epoch=next;active=value
        return changed
    }
    mutating func discard(){frame=nil;step=nil;latest=nil;lastReceipt=nil}
    mutating func submit(_ value:V12AudioFrame,epoch expected:UInt64,now:Double)->Bool{
        guard active,expected==epoch,now.isFinite else{return false}
        if let old=latest,old.value.contactFootsteps != value.contactFootsteps{step=nil}
        latest=(value,now);frame=value
        if value.stepGain>0 {
            if step != nil{overwrittenSteps &+= 1}
            step=(value.stepGain,now)
        }
        return true
    }
    // Accept a contact only from a qualified rendered frame and a recent
    // third-person walking state; retain one transient, never a backlog.
    mutating func submitContact(gain:Float,receipt:UInt64,epoch expected:UInt64,encodedAt:Double,now:Double)->Bool{
        guard active,expected==epoch,gain.isFinite,gain>0,now.isFinite,encodedAt.isFinite,
              now>=encodedAt,now-encodedAt<=0.25,
              let latest,latest.value.contactFootsteps,now>=latest.time,now-latest.time<=0.25,
              lastReceipt.map({receipt>$0}) ?? true else{return false}
        lastReceipt=receipt
        if step != nil{overwrittenSteps &+= 1}
        step=(min(0.3,gain),encodedAt)
        if frame==nil{frame=latest.value}
        return true
    }
    mutating func take(now:Double)->(epoch:UInt64,frame:V12AudioFrame,step:Float)?{
        guard active,let value=frame else{return nil}
        let event=step;frame=nil;step=nil
        var gain:Float=0
        if let event {
            if now.isFinite,now>=event.time,now-event.time<=0.25{gain=event.gain}
            else{expiredSteps &+= 1}
        }
        return (epoch,value,gain)
    }
}

struct V14AudioPreferences {
    static let effectsKey="NYC.V14.effectsVolume",musicKey="NYC.V14.musicVolume",musicEnabledKey="NYC.V14.musicEnabled"
    static func bounded(_ x:Double)->Float{Float(x.isFinite ? max(0,min(1,x)):0)}
    static var effects:Float{bounded(UserDefaults.standard.object(forKey:effectsKey) as? Double ?? 0.70)}
    static var music:Float{UserDefaults.standard.bool(forKey:musicEnabledKey) ? bounded(UserDefaults.standard.object(forKey:musicKey) as? Double ?? 0.20):0}
    static func authoredMusicIndex(zone:V13AcousticZone,count:Int)->Int{count>1 && zone == .cabin ? 1:0}
    static func stepLength(_ speed:Double)->Double{
        let t=Double(V12AudioMixer.unit((abs(speed)-1.9)/1.7))
        return 0.63+0.25*t*t*(3-2*t)
    }
}

/// Original short non-spatial feedback, separate from ambient music.
/// No source recording, no network, no change to environmental gain.
enum V15ActivityCue:CaseIterable,Equatable {
    case stop,completed,revisit
    static let rate=24000
    var notes:[Double]{
        switch self{
        case .stop:return [523.25,659.25]
        case .completed:return [523.25,659.25,783.99]
        case .revisit:return [440,587.33]
        }
    }
    func samples()->[Float]{
        let tones=notes
        let spacing=0.095,duration=0.19
        let count=Int((Double(tones.count-1)*spacing+duration)*Double(Self.rate))
        return (0..<count).map{i in
            let t=Double(i)/Double(Self.rate)
            var sum=0.0
            for (j,hz) in tones.enumerated(){
                let u=t-Double(j)*spacing
                guard u>=0,u<duration else{continue}
                let envelope=min(1,u/0.012,(duration-u)/0.035)*exp(-u*8)
                let phase=2*Double.pi*hz*u
                sum+=envelope*(sin(phase)*0.18+sin(phase*2)*0.035)
            }
            return Float(max(-0.45,min(0.45,sum)))
        }
    }
}

struct V15ActivityCueReceipt:Equatable{
    let cue:V15ActivityCue
    let epoch,frame:UInt64
    let observedAt:Double
    func fresh(now:Double,epoch expected:UInt64)->Bool{
        epoch==expected && epoch>0 && frame>0 &&
        observedAt.isFinite && now.isFinite && observedAt>=0 &&
        now>=observedAt && now-observedAt<=0.35
    }
}

/// A single latest receipt, with an epoch/frame high-water mark that
/// survives consumption. No backlog or replay on resume.
struct V15ActivityCueMailbox{
    private var epoch:UInt64=0
    private var frame:UInt64=0
    private var pending:V15ActivityCueReceipt?
    @discardableResult mutating func offer(_ cue:V15ActivityCueReceipt,now:Double,epoch expected:UInt64)->Bool{
        guard cue.fresh(now:now,epoch:expected),cue.epoch>=epoch,
              cue.epoch>epoch || cue.frame>frame else{return false}
        epoch=cue.epoch;frame=cue.frame;pending=cue
        return true
    }
    mutating func take(now:Double,epoch expected:UInt64,eligible:Bool)->V15ActivityCueReceipt?{
        let value=pending;pending=nil
        guard eligible,let value,value.fresh(now:now,epoch:expected) else{return nil}
        return value
    }
    mutating func discard(){pending=nil}
}
