import Foundation

enum V13PerformanceProfile:String,Codable,CaseIterable {
    case auto,balanced,performance,endurance,custom
    var label:String{rawValue.capitalized}
}
struct V13PerformanceSettings:Codable,Equatable {
    static let key="NYC.PERF10.settings.v1"
    var schema=1
    var profile:V13PerformanceProfile = .auto
    var customFPS=60
    var customAdmissions=4
    var customExpansion=false
    var customRenderScale:Int?=nil
    var customShadowSize:Int?=nil
    var valid:Bool{schema==1 && [30,60].contains(customFPS) && (2...6).contains(customAdmissions) &&
        [70,85,100].contains(customRenderScale ?? 100) && [1024,2048].contains(customShadowSize ?? 2048)}
    var renderScale:Int{profile == .custom ? customRenderScale ?? 100:100}
    var shadowSize:Int{profile == .custom ? customShadowSize ?? 2048:2048}
    var promotionFrames:Int{profile == .performance ? 90:profile == .balanced ? 180:120}
    var requestedFPS:Int{profile == .endurance ? 30:profile == .custom ? customFPS:60}
    var allowsExpansion:Bool{profile == .auto || profile == .performance || (profile == .custom && customExpansion)}
    var maxAdmissions:Int{
        switch profile{case .auto,.performance:return 6;case .balanced:return 4;case .endurance:return 2;case .custom:return customAdmissions}
    }
    static func decode(_ data:Data?)->Self{
        guard let data,let settings=try? JSONDecoder().decode(Self.self,from:data),settings.valid else{return .init()}
        return settings
    }
    static var selected:Self{decode(UserDefaults.standard.data(forKey:key))}
    func save(){if valid,let data=try? JSONEncoder().encode(self){UserDefaults.standard.set(data,forKey:Self.key)}}
}
/// Hardware capability evidence, never a device-model allowlist. The
/// current runtime still qualifies only 30/60 Hz: a 120 Hz screen is not
/// proof of sustainable 120 Hz rendering. No quality setting is derived
/// from these values.
struct V15DeviceCapabilities:Codable,Equatable {
    let displayMaximumFPS:Int
    let physicalMemory:UInt64
    let maximumBufferBytes:UInt64
    let apple6OrLater,apple7OrLater:Bool

    var valid:Bool {
        (1...240).contains(displayMaximumFPS) && physicalMemory>0 &&
        maximumBufferBytes>0 && (!apple7OrLater || apple6OrLater)
    }
    var permitsSixty:Bool {valid && displayMaximumFPS>=60}
    var permitsExpandedCache:Bool {valid && physicalMemory>=5*1024*1_048_576}
    var displaySupports120:Bool {valid && displayMaximumFPS>=120}
    var qualifiedCadenceCeiling:Int {permitsSixty ? 60:30}
}

// Safety overrides are independent of preference. A sustained fair state
// limits work before serious; serious/critical enforce a cooldown.
struct V13LoadPolicy {
    struct Decision:Equatable {
        let ceiling,admissions:Int
        let expansion:Bool
        let reason:String
    }
    private var fairSince:Double?
    private var thermalHoldUntil:Double=0
    private var lastTime:Double?
    mutating func decide(now:Double,thermal:Int,pressure:UInt32,headroom:UInt64,lowPower:Bool,settings:V13PerformanceSettings)->Decision{
        guard now.isFinite,now>=0,(0...3).contains(thermal),
              lastTime.map({now >= $0}) ?? true else {
            // Invalid/regressed timing cannot grant a new promotion or
            // end an existing safety hold.
            return .init(ceiling:30,admissions:min(2,settings.maxAdmissions),
                         expansion:false,reason:"invalidSample")
        }
        lastTime=now
        if thermal>=2{thermalHoldUntil=max(thermalHoldUntil,now+15)}
        if thermal==1{if fairSince==nil{fairSince=now}}else{fairSince=nil}
        let warm=thermal==1 && now-(fairSince ?? now)>=15
        let thermalLimited=thermal>=2 || now<thermalHoldUntil || warm
        let memoryLimited=pressure>0 || headroom<384*1024*1024
        let reason=thermalLimited ? "thermal":memoryLimited ? (headroom==0 ? "unknownHeadroom":"memory"):lowPower ? "lowPower":settings.requestedFPS==30 ? "profile":"adaptive"
        let limited=thermalLimited || memoryLimited || lowPower
        return .init(ceiling:limited ? 30:settings.requestedFPS,
            admissions:limited ? min(2,settings.maxAdmissions):settings.maxAdmissions,
            expansion:!limited && settings.allowsExpansion,reason:reason)
    }
}

// Cadence requests, not measured FPS guarantees. No resolution or shader changes.
struct V10FramePolicy {
    private(set) var fps=30
    private var good=0,bad=0,consecutiveSkips=0,submissionDebt=0
    // A missed submission is not evidence of a continuous headroom window.
    // Bounded repeated skips also demote an already promoted cadence.
    mutating func noteBackpressure(){
        good=0
        consecutiveSkips=min(4,consecutiveSkips+1)
        if fps==60{
            // Saturating debt catches alternating skip/completion patterns
            // which would otherwise reset the consecutive-skip detector.
            submissionDebt=min(12,submissionDebt+3)
            if consecutiveSkips>=4 || submissionDebt>=12{fps=30;bad=0;submissionDebt=0}
        }
    }
    mutating func observe(cpu:Double,gpu:Double,thermal:Int,pressure:UInt32,canPromote:Bool,promotionFrames:Int=120) {
        consecutiveSkips=0
        if thermal>=2 || pressure>0 || !canPromote {fps=30;good=0;bad=0;submissionDebt=0;return}
        // Missing GPU timings must not count toward a continuous promotion window.
        guard cpu.isFinite,gpu.isFinite,cpu>=0,gpu>=0 else{good=0;return}
        if fps==30 {
            good = max(cpu,gpu)<=12 ? good+1:0
            if good>=max(90,min(180,promotionFrames)) {fps=60;good=0;bad=0}
        } else {
            submissionDebt=max(0,submissionDebt-1)
            bad = max(cpu,gpu)>17 ? bad+1:0
            if bad>=12 {fps=30;good=0;bad=0;submissionDebt=0}
        }
    }
    mutating func reset(){self=Self()}
}

final class V10FrameGovernor {
    struct Snapshot:Codable {
        let targetFPS:Int
        let adaptiveFPS:Int?
        let profile:String?
        let requestedFPS:Int?
        let limitReason:String?
        let ioAdmissions:Int?
        let deferredFrames,retrySkippedTicks:UInt64?
        let renderScale,shadowSize:Int?
        let submitted,completed,backpressure:UInt64
        let deviceCapabilities:V15DeviceCapabilities?
    }
    private let lock=NSLock()
    private var policy=V10FramePolicy()
    struct Cadence {let fps:Int;let generation:UInt64}
    private var promotionAllowed=false
    private var generation:UInt64=0
    private var effectiveFPS=30
    private var preferences:V13PerformanceSettings
    private var deviceCapabilities:V15DeviceCapabilities?
    private var limitReason="startup",ioAdmissions=4
    private var deferredFrames:UInt64=0,retrySkippedTicks:UInt64=0
    private var submitted:UInt64=0,completed:UInt64=0,backpressure:UInt64=0
    init(settings:V13PerformanceSettings = .init()){preferences=settings.valid ? settings:.init()}
    /// Main-thread display observation may change on external display or
    /// window reattachment. Invalidate previous GPU timing generation,
    /// without touching persistent visual preferences.
    func setDeviceCapabilities(_ value:V15DeviceCapabilities?){
        lock.lock();defer{lock.unlock()}
        guard deviceCapabilities != value else{return}
        deviceCapabilities=value
        policy.reset();promotionAllowed=false;effectiveFPS=30;generation &+= 1
        limitReason=value.map{$0.valid ? "deviceCapabilityChange":"invalidDeviceCapability"} ?? "unknownDeviceCapability"
    }
    func capabilities()->V15DeviceCapabilities?{
        lock.lock();defer{lock.unlock()};return deviceCapabilities
    }
    func settings()->V13PerformanceSettings{lock.lock();defer{lock.unlock()};return preferences}
    func setSettings(_ value:V13PerformanceSettings){
        lock.lock();defer{lock.unlock()}
        guard value.valid,value != preferences else{return}
        preferences=value;policy.reset();promotionAllowed=false;generation &+= 1;effectiveFPS=30;limitReason="profileChange"
    }
    func deferFrame(){
        lock.lock();defer{lock.unlock()}
        deferredFrames &+= 1;policy.reset();promotionAllowed=false;generation &+= 1;effectiveFPS=30
    }
    // Resource waits are missed presentation opportunities too. Do not
    // let a retry-only tick preserve a continuous 60 Hz promotion streak.
    // Keep the prior effective request until the render owner applies it.
    func skipRetryTick(){
        lock.lock();defer{lock.unlock()}
        retrySkippedTicks &+= 1
        policy.noteBackpressure()
    }
    // Render owner applies constraints before setting the MTKView cadence.
    // Older completion evidence cannot promote a new constraint generation.
    func applyConstraints(canPromote:Bool,thermal:Int,pressure:UInt32,lowPower:Bool,reason:String="adaptive",admissions:Int=4)->Cadence{
        lock.lock();defer{lock.unlock()}
        let displayAllows=deviceCapabilities?.permitsSixty ?? false
        let allowed=canPromote && displayAllows && (0...1).contains(thermal) && pressure==0 && !lowPower && preferences.requestedFPS==60
        limitReason=reason=="adaptive" && !displayAllows ? (deviceCapabilities==nil ? "unknownDeviceCapability":"displayCapability"):reason
        ioAdmissions=max(2,min(6,admissions))
        if allowed != promotionAllowed{
            promotionAllowed=allowed;generation &+= 1;policy.reset()
        }
        if !allowed{policy.reset()}
        effectiveFPS=allowed ? policy.fps:30
        return .init(fps:effectiveFPS,generation:generation)
    }
    func submit(){lock.lock();submitted &+= 1;lock.unlock()}
    func skip(){lock.lock();backpressure &+= 1;policy.noteBackpressure();lock.unlock()}
    func complete(cpu:Double,gpu:Double,thermal:Int,pressure:UInt32,canPromote:Bool,generation evidence:UInt64?=nil){
        lock.lock();defer{lock.unlock()}
        completed &+= 1
        if let evidence,evidence != generation{return}
        policy.observe(cpu:cpu,gpu:gpu,thermal:thermal,pressure:pressure,canPromote:canPromote && (deviceCapabilities?.permitsSixty ?? false) && promotionAllowed,promotionFrames:preferences.promotionFrames)
    }
    func resetCadence(){
        lock.lock();defer{lock.unlock()}
        policy.reset();promotionAllowed=false;effectiveFPS=30;generation &+= 1
    }
    func snapshot()->Snapshot {
        lock.lock();defer{lock.unlock()}
        return .init(targetFPS:effectiveFPS,adaptiveFPS:policy.fps,profile:preferences.profile.rawValue,requestedFPS:preferences.requestedFPS,limitReason:limitReason,ioAdmissions:ioAdmissions,deferredFrames:deferredFrames,retrySkippedTicks:retrySkippedTicks,renderScale:preferences.renderScale,shadowSize:preferences.shadowSize,submitted:submitted,completed:completed,backpressure:backpressure,deviceCapabilities:deviceCapabilities)
    }
}

// Conservative hysteresis on actual process headroom; not a jetsam limit.
struct V10MemoryPolicy {
    private(set) var expanded=false
    private var goodSince:Double?
    private var lastTime:Double?
    mutating func update(now:Double,headroom:UInt64,physical:UInt64,pressure:UInt32,allowExpansion:Bool)->Bool {
        let mib:UInt64=1_048_576
        guard now.isFinite,now>=0,lastTime.map({now >= $0}) ?? true else{
            expanded=false;goodSince=nil;return false
        }
        lastTime=now
        if !allowExpansion || physical<5*1024*mib || pressure>0 || headroom==0 || headroom<384*mib {
            expanded=false;goodSince=nil;return expanded
        }
        guard headroom>=768*mib else {goodSince=nil;return expanded}
        if goodSince==nil {goodSince=now}
        if let start=goodSince,now-start>=5 {expanded=true}
        return expanded
    }
}
