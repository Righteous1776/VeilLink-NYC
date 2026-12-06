import Foundation
import simd
precondition(MemoryLayout<V9Environment>.stride==112)
for h in stride(from:-48.0,through:72.0,by:0.125){
 let e=V9Environment.at(hour:h)
 precondition(abs(simd_length(SIMD3(e.sun.x,e.sun.y,e.sun.z))-1)<0.0001)
 precondition(e.state.y>=0.079 && e.state.y<=0.621)
 precondition(e.state.x>=0.239 && e.state.x<=1.551)
}
precondition(V9Environment.at(hour:17.75).state==V9Environment.golden.state)
precondition(V9Environment.at(hour:23).state==V9Environment.midnight.state)
precondition(simd_distance(V9Environment.at(hour:0).state,V9Environment.at(hour:24).state)<0.00001)
precondition(V9TimeMode.golden.sample(elapsed:9999).state==V9Environment.golden.state)
print("V9 environment: source presets, 112-byte ABI, normalized light and periodic cycle PASS")

var weather=V12Weather()
let base=V9Environment.midday
precondition(weather.apply(to:base).state==base.state)
for _ in 0..<1000 {weather.advance(dt:0.1,mode:.rain)}
precondition(weather.rain>0.8 && weather.cloud>0.95 && weather.water>0.8)
let wet=weather.apply(to:base)
precondition(wet.sun.w<base.sun.w && wet.state.y>base.state.y && wet.state.z>base.state.z && wet.state.x>base.state.x)
let waterBefore=weather.water
for _ in 0..<200 {weather.advance(dt:0.1,mode:.clear)}
precondition(weather.rain<0.03 && weather.water>0.6 && weather.water<waterBefore)
let stopped=weather.elapsed
weather.advance(dt:.nan,mode:.fog);weather.advance(dt:-1,mode:.fog)
precondition(weather.elapsed==stopped)
precondition(V12Weather.automatic(at:0 ) == .clear)
precondition(V12Weather.automatic(at:100 ) == .overcast)
precondition(V12Weather.automatic(at:200 ) == .rain)
precondition(V12Weather.automatic(at:400 ) == .fog)
precondition(V12Weather.automatic(at:540 ) == .clear)
var a=V12Weather(),b=V12Weather()
for _ in 0..<600{a.advance(dt:1.0/60,mode:.rain)}
for _ in 0..<300{b.advance(dt:1.0/30,mode:.rain)}
precondition(abs(a.rain-b.rain)<1e-9 && abs(a.cloud-b.cloud)<1e-9 && abs(a.water-b.water)<0.001)
print("V12 weather: automatic timeline, gradual rain/cloud/fog, retained water, frame-rate equivalence PASS")

let uniform=weather.shader
let urban=V12Weather.urbanShader(weather:uniform,landUseAvailable:true)
precondition(urban.x==uniform.x && urban.y==1 && urban.z==uniform.z && urban.w==uniform.y)
precondition(V12Weather.urbanShader(weather:.zero,landUseAvailable:false) == .zero)
var continued=V12Weather()
precondition(continued.restore(elapsed:weather.elapsed,cloud:weather.cloud,rain:weather.rain,fog:weather.fog,water:weather.water,phase:weather.current))
precondition(continued.shader==weather.shader)
print("V13 weather: shared visual time, dry diagnostic uniform and restored weather phase PASS")

precondition(V9TimeMode.midday.hour(elapsed:0)==13.5)
precondition(V9TimeMode.cycle.hour(elapsed:720)==17.75)
precondition(V13Atmosphere.uniform(hour:23,pressure:0,enabled:true)==SIMD4(23,8,1,0))
precondition(V13Atmosphere.uniform(hour:23,pressure:2,enabled:false)==SIMD4(23,3,0,0))
var minimum=1.0,maximum=0.0
for x in stride(from:-14000.0,through:18000.0,by:500){
    let a=V13Atmosphere.coverage(x:x,z:1200,time:30)
    let b=V13Atmosphere.coverage(x:x,z:1200,time:3630)
    precondition((0.179999...1.000001).contains(a) && abs(a-b)<1e-10)
    precondition(abs(a-V13Atmosphere.coverage(x:x+1,z:1200,time:30))<0.005)
    minimum=min(minimum,a);maximum=max(maximum,a)
}
precondition(maximum-minimum>0.5)
print("V13 periodic spatial weather, hour and bounded sky quality PASS")

var clouds=V12Weather()
for _ in 0..<1000{clouds.advance(dt:0.1,mode:.overcast)}
let shaded=clouds.apply(to:base,localCoverage:1),open=clouds.apply(to:base,localCoverage:0.18)
precondition(open.sun.w>shaded.sun.w && open.sun.w<=base.sun.w)
precondition(clouds.apply(to:base)==shaded)
print("V13 local cloud attenuation PASS")

var regional=V13SurfaceWater()
for i in 1...1200{regional.advance(dt:0.1,rain:0.85,time:Double(i)/10)}
precondition(regional.valid)
let lo=regional.values.min()!,hi=regional.values.max()!
precondition(hi-lo>0.25)
let beforeDry=regional
for i in 1...200{regional.advance(dt:0.1,rain:0,time:120+Double(i)/10)}
precondition(regional.values.max()! < hi && regional.values.max()!>hi*0.7)
precondition(abs(beforeDry.sample(x:-13000,z:-23000)-Double(beforeDry.values[0]))<1e-6)
precondition(abs(beforeDry.sample(x:-12000,z:-23000)-Double(beforeDry.values[0]+beforeDry.values[1])*0.5)<1e-6)
precondition(beforeDry.sample(x:18000,z:0,fallback:0.42)==0.42)
let encodedRegional=try JSONEncoder().encode(regional)
var resumedRegional=try JSONDecoder().decode(V13SurfaceWater.self,from:encodedRegional)
precondition(resumedRegional==regional)
for i in 1...100{
    regional.advance(dt:0.1,rain:0.6,time:140+Double(i)/10)
    resumedRegional.advance(dt:0.1,rain:0.6,time:140+Double(i)/10)
}
precondition(regional==resumedRegional)
print("V13 persistent regional water, bilinear samples, dry retention and continuation PASS")

precondition(V9Environment.at(hour:0)==V9Environment.midnight)
precondition(V9Environment.at(hour:4)==V9Environment.midnight)
precondition(V9Environment.at(hour:6.5)==V9Environment.dawn)
precondition(V9Environment.at(hour:13.5)==V9Environment.midday)
for mode in [V9TimeMode.midday,.golden,.twilight,.midnight]{
    let e=mode.sample(elapsed:0)
    precondition(e.sunColor.w==e.state.y)
    precondition(V12Weather.roadWetness(baseline:e,regional:0)==Double(e.state.y))
    precondition(V12Weather.roadWetness(baseline:e,regional:0.95)==0.95)
    precondition(V12Weather.roadWetness(baseline:e,regional:.nan)==Double(e.state.y))
    precondition(weather.apply(to:e).sunColor.w==e.sunColor.w)
}
for h in stride(from:0.0,through:24.0,by:0.25){
    let e=V9Environment.at(hour:h)
    precondition(abs(e.state.y-e.sunColor.w)<1e-6)
}
print("V14 deep-night hold, dawn, shared CPU/GPU road wetness floor PASS")
