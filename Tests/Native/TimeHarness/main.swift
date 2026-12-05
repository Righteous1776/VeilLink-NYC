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
