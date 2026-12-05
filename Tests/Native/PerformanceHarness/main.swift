import Foundation
let p=V8PerformanceWindow()
precondition(p.snapshot().sampleCount==0 && p.snapshot().gpuP95MS==nil)
for i in 0..<130 {
    p.append(.init(cpuMS:Double(i),gpuMS:i%2==0 ? 5:-1,completedFrames:UInt64(i*30),cacheBytes:i,bufferBytes:i*2,pressure:0,thermal:0,time:Double(i)))
}
let s=p.snapshot()
precondition(s.sampleCount==120 && s.windowSeconds==119)
precondition(s.completedFramesPerSecond==30 && s.cpuP50MS==69 && s.cpuP95MS==123 && s.gpuP95MS==5)
precondition(s.peakCacheBytes==129 && s.peakBufferBytes==258)
p.reset();precondition(p.snapshot().sampleCount==0)
print("V8 performance window: bounded samples, percentiles, completed frame rate and reset PASS")
