import Foundation
import simd

/// Source: Engine/Scene/js/lighting.js TIME_PRESETS. Colors are linear RGB.
/// Seven SIMD4 fields match Metal V9Environment (112 bytes).
struct V9Environment:Equatable {
    var sun:SIMD4<Float>       // direction, source intensity
    var sunColor:SIMD4<Float>   // linear RGB, w = source preset wetness floor
    var top:SIMD4<Float>
    var horizon:SIMD4<Float>
    var hemi:SIMD4<Float>      // linear sky RGB, source hemi intensity
    var ground:SIMD4<Float>    // linear ground RGB, canyon bounce
    var state:SIMD4<Float>     // interior glow, wetness, fog density, night factor
    static func rgb(_ c:UInt32)->SIMD3<Float>{
        func linear(_ v:UInt32)->Float {let x=Float(v)/255;return x<=0.04045 ? x/12.92:pow((x+0.055)/1.055,2.4)}
        return SIMD3(linear((c>>16)&255),linear((c>>8)&255),linear(c&255))
    }
    static func make(_ dir:SIMD3<Float>,_ intensity:Float,_ sunColor:UInt32,_ top:UInt32,_ horizon:UInt32,_ hemi:UInt32,_ hemiIntensity:Float,_ ground:UInt32,_ bounce:Float,_ glow:Float,_ wet:Float,_ fog:Float,_ night:Float)->Self {
        func c(_ hex:UInt32,_ w:Float=0)->SIMD4<Float>{let v=rgb(hex);return SIMD4(v.x,v.y,v.z,w)}
        let n=simd_normalize(dir)
        return Self(sun:SIMD4(n.x,n.y,n.z,intensity),sunColor:c(sunColor,wet),top:c(top),horizon:c(horizon),hemi:c(hemi,hemiIntensity),ground:c(ground,bounce),state:SIMD4(glow,wet,fog,night))
    }
    static let midday=make(SIMD3(-0.34,0.82,-0.46),6.6,0xfff5e8,0x225ea8,0xc8dff5,0xaad2ff,1.58,0xb89678,0.58,0.24,0.08,0.00018,0)
    static let golden=make(SIMD3(-0.44,0.58,-0.68),5.8,0xffca92,0x2c568c,0xebd1b5,0x9abbe6,1.48,0xc88a62,0.52,0.48,0.28,0.00024,0)
    static let twilight=make(SIMD3(-0.52,0.36,-0.77),3.1,0xff9466,0x102248,0xb86b6c,0x4c6ca8,0.85,0x6e5048,0.32,1.25,0.55,0.00032,0.28)
    static let midnight=make(SIMD3(0.42,0.68,-0.60),1.45,0x8cb0e8,0x060c1a,0x182640,0x263a62,0.72,0x382e36,0.18,1.55,0.62,0.00036,0.86)
    // Dawn is a new stylized bridge; the four authored source presets stay exact.
    static let dawn=make(SIMD3(0.68,0.30,0.66),3.0,0xffbd96,0x243e70,0xe1b3a0,0x7896c4,1.05,0x98725c,0.34,0.90,0.30,0.00030,0.30)
    static func blend(_ a:Self,_ b:Self,_ fraction:Float)->Self {
        // Exact authored presets and constant intervals must not incur
        // a second normalization or floating-point endpoint interpolation.
        if fraction<=0 || a==b{return a}
        if fraction>=1{return b}
        let t=max(0,min(1,fraction)),k=t*t*(3-2*t)
        func mix(_ x:SIMD4<Float>,_ y:SIMD4<Float>)->SIMD4<Float>{x+(y-x)*k}
        let s=mix(a.sun,b.sun),dir=simd_normalize(SIMD3(s.x,s.y,s.z))
        return Self(sun:SIMD4(dir.x,dir.y,dir.z,s.w),sunColor:mix(a.sunColor,b.sunColor),top:mix(a.top,b.top),horizon:mix(a.horizon,b.horizon),hemi:mix(a.hemi,b.hemi),ground:mix(a.ground,b.ground),state:mix(a.state,b.state))
    }
    // A stylized cycle through the four source presets, not astronomical solar time.
    static func at(hour:Double)->Self{
        guard hour.isFinite else{return golden}
        let h=(hour.truncatingRemainder(dividingBy:24)+24).truncatingRemainder(dividingBy:24)
        // Hold deep night across midnight; do not blend toward noon for
        // the entire night. Dawn and morning have their own bounded interval.
        let keys:[(Double,Self)]=[(0,midnight),(5,midnight),(6.5,dawn),(10,midday),(13.5,midday),(17.75,golden),(19.25,twilight),(23,midnight),(24,midnight)]
        for i in 0..<keys.count-1 where h>=keys[i].0 && h<=keys[i+1].0{
            return blend(keys[i].1,keys[i+1].1,Float((h-keys[i].0)/(keys[i+1].0-keys[i].0)))
        }
        return golden
    }
}
enum V9TimeMode:String,CaseIterable {
    case midday,golden,twilight,midnight,cycle
    var label:String {switch self{case .midday:return "Midday · 13:30";case .golden:return "Golden · 17:45";case .twilight:return "Blue hour · 19:15";case .midnight:return "Night · 23:00";case .cycle:return "Auto cycle"}}
    func hour(elapsed:Double)->Double{
        let h:Double
        switch self{case .midday:h=13.5;case .golden:h=17.75;case .twilight:h=19.25;case .midnight:h=23;case .cycle:h=17.75+elapsed/30}
        return h.isFinite ? (h.truncatingRemainder(dividingBy:24)+24).truncatingRemainder(dividingBy:24):17.75
    }
    func sample(elapsed:Double)->V9Environment{
        switch self{case .midday:return .midday;case .golden:return .golden;case .twilight:return .twilight;case .midnight:return .midnight;case .cycle:return .at(hour:17.75+elapsed/30)}
    }
}

enum V12WeatherMode:String,CaseIterable {
    case automatic,clear,overcast,rain,fog
    var label:String {
        switch self {
        case .automatic:return "Automatic weather"
        case .clear:return "Clear"
        case .overcast:return "Overcast"
        case .rain:return "Rain"
        case .fog:return "Fog"
        }
    }
    var target:SIMD3<Double> {
        switch self {
        case .automatic,.clear:return .zero
        case .overcast:return SIMD3(0.85,0,0.12)
        case .rain:return SIMD3(1,0.85,0.30)
        case .fog:return SIMD3(0.55,0,0.95)
        }
    }
}

/// Render-owner weather state; no real-world feed or wall clock. Rainfall,
/// cloud cover, fog and retained surface water deliberately evolve separately.
struct V12Weather {
    private(set) var elapsed:Double=0
    private(set) var cloud:Double=0
    private(set) var rain:Double=0
    private(set) var fog:Double=0
    private(set) var water:Double=0
    private(set) var current:V12WeatherMode = .clear
    mutating func restore(elapsed:Double,cloud:Double,rain:Double,fog:Double,water:Double,phase:V12WeatherMode)->Bool{
        guard elapsed.isFinite,elapsed>=0,elapsed<=60*60*24*366,phase != .automatic,
              [cloud,rain,fog,water].allSatisfy({$0.isFinite && (0...1).contains($0)}) else{return false}
        self.elapsed=elapsed;self.cloud=cloud;self.rain=rain;self.fog=fog;self.water=water;current=phase
        return true
    }
    static func automatic(at time:Double)->V12WeatherMode {
        guard time.isFinite else{return .clear}
        let t=max(0,time).truncatingRemainder(dividingBy:540)
        if t<90{return .clear}
        if t<150{return .overcast}
        if t<300{return .rain}
        if t<375{return .overcast}
        if t<450{return .fog}
        return .clear
    }
    mutating func advance(dt:Double,mode:V12WeatherMode) {
        guard dt.isFinite,dt>=0 else{return}
        let step=min(dt,0.1)
        elapsed+=step
        current=mode == .automatic ? Self.automatic(at:elapsed):mode
        let target=current.target
        func approach(_ value:Double,_ goal:Double,_ tau:Double)->Double {
            max(0,min(1,goal+(value-goal)*exp(-step/tau)))
        }
        cloud=approach(cloud,target.x,9)
        rain=approach(rain,target.y,5)
        fog=approach(fog,target.z,12)
        // Rain accumulation is faster than evaporation, including after skies clear.
        let waterTarget=min(1,rain*1.25)
        water=approach(water,waterTarget,waterTarget>water ? 18:80)
    }
    func apply(to original:V9Environment,localCoverage:Double=1)->V9Environment {
        var e=original
        let coverage=localCoverage.isFinite ? max(0,min(1,localCoverage)):1
        let c=Float(cloud*(0.4+0.6*coverage)),f=Float(fog),r=Float(rain),w=Float(water)
        e.sun.w*=1-0.76*c
        // Linear RGB, dark overcast in daytime and muted sky at night.
        let gray=mix3(V9Environment.rgb(0x89949e),V9Environment.rgb(0x17202c),e.state.w)
        func sky(_ v:SIMD4<Float>,_ amount:Float)->SIMD4<Float>{
            let rgb=mix3(SIMD3(v.x,v.y,v.z),gray,amount)
            return SIMD4(rgb.x,rgb.y,rgb.z,v.w)
        }
        e.top=sky(e.top,c*0.8);e.horizon=sky(e.horizon,max(c*0.65,f*0.65))
        e.hemi=sky(e.hemi,c*0.45);e.hemi.w*=1-c*0.18
        e.state.x=min(1.65,e.state.x+c*0.48+f*0.18)
        e.state.y=max(e.state.y,w)
        e.state.z=min(0.012,e.state.z+f*0.0045+r*0.0018)
        return e
    }
    private func mix3(_ a:SIMD3<Float>,_ b:SIMD3<Float>,_ t:Float)->SIMD3<Float>{a+(b-a)*max(0,min(1,t))}
    // Exact same wetness floor as v14RoadWetness in Metal.
    static func roadWetness(baseline:V9Environment,regional:Double)->Double{
        let w=regional.isFinite ? max(0,min(1,regional)):0
        return max(Double(baseline.sunColor.w),w)
    }
    // A single weather clock drives precipitation and wet-road perturbations.
    var shader:SIMD4<Float> {SIMD4(Float(elapsed.truncatingRemainder(dividingBy:3600)),Float(rain),Float(cloud),Float(water))}
    // The old urban vector includes availability of baked land-use data;
    // preserve that ABI while aligning the visual weather clock.
    static func urbanShader(weather:SIMD4<Float>,landUseAvailable:Bool)->SIMD4<Float>{
        SIMD4(weather.x,landUseAvailable ? 1:0,weather.z,weather.y)
    }
}

enum V13Atmosphere {
    static func coverage(x:Double,z:Double,time:Double)->Double{
        guard x.isFinite,z.isFinite,time.isFinite else{return 1}
        let t=time.truncatingRemainder(dividingBy:3600)*2*Double.pi/3600
        let n=0.5+0.28*sin(x*0.0007+z*0.00031+t)+0.18*cos(z*0.00091-x*0.00023-t*2)
        let q=max(0,min(1,(n-0.18)/0.64))
        return 0.18+0.82*q*q*(3-2*q)
    }
    static func uniform(hour:Double,pressure:UInt32,enabled:Bool)->SIMD4<Float>{
        SIMD4(Float(hour),pressure==0 ? 8:pressure==1 ? 5:3,enabled ? 1:0,0)
    }
}


// Fixed 2 km weather cells covering the source land-use rectangle. Samples
// are at cell centres; both CPU and Metal use the same bilinear convention.
struct V13SurfaceWater:Codable,Equatable {
    static let width=16,height=26,count=416
    private(set) var values=[Float](repeating:0,count:count)
    private(set) var fraction:Double=0
    var valid:Bool{
        values.count==Self.count && values.allSatisfy{$0.isFinite && (0...1).contains($0)} &&
        fraction.isFinite && fraction>=0 && fraction<1
    }
    mutating func seed(global:Double,time:Double){
        fraction=0
        let w=global.isFinite ? max(0,min(1,global)):0
        for i in values.indices{
            let x = -14000.0+(Double(i%Self.width)+0.5)*2000
            let z = -24000.0+(Double(i/Self.width)+0.5)*2000
            values[i]=Float(w*V13Atmosphere.coverage(x:x,z:z,time:time))
        }
    }
    mutating func advance(dt:Double,rain:Double,time:Double){
        guard dt.isFinite,dt>=0,rain.isFinite,time.isFinite else{return}
        fraction+=min(dt,0.1)
        if fraction>=1-1e-10{
            fraction=max(0,fraction-1)
            for i in values.indices{
                let x = -14000.0+(Double(i%Self.width)+0.5)*2000
                let z = -24000.0+(Double(i/Self.width)+0.5)*2000
                let target=Float(max(0,min(1,rain*1.25*V13Atmosphere.coverage(x:x,z:z,time:time))))
                let tau:Float=target>values[i] ? 18:80
                values[i]=max(0,min(1,target+(values[i]-target)*exp(-1/tau)))
            }
        }
    }
    func sample(x:Double,z:Double,fallback:Double=0)->Double{
        guard x.isFinite,z.isFinite,x >= -14000,x<18000,z >= -24000,z<28000 else{return fallback}
        let a=max(0,min(15,(x+14000)/2000-0.5)),b=max(0,min(25,(z+24000)/2000-0.5))
        let i=Int(a),j=Int(b),ii=min(15,i+1),jj=min(25,j+1)
        let u=a-Double(i),v=b-Double(j)
        return (Double(values[j*16+i])*(1-u)+Double(values[j*16+ii])*u)*(1-v) +
            (Double(values[jj*16+i])*(1-u)+Double(values[jj*16+ii])*u)*v
    }
}
