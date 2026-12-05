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
