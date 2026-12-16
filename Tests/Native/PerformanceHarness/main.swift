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


// Actual per-frame samples keep stalls visible despite the one-second
// resource sampling cadence. No synthetic display FPS on simulator.
do{
    let evidence=V15FrameEvidenceWindow()
    for i in 1...120{
        evidence.complete(epoch:2,frame:UInt64(i),cpuMS:i==119 ? 120:8,gpuMS:i==120 ? -1:10)
    }
    let sample=evidence.snapshot()
    precondition(sample.completed==120 && sample.invalidGPU==1)
    precondition(sample.cpu.samples==120 && sample.cpu.maximumMS==120 && sample.cpu.over100MS==1)
    precondition(sample.gpu.samples==119 && sample.gpu.p95MS==10)
    precondition(sample.presentedFPS==nil && sample.presentation.samples==0)
    evidence.present(epoch:2,frame:1,time:1)
    evidence.present(epoch:2,frame:2,time:1.016)
    evidence.present(epoch:2,frame:3,time:1.216)
    evidence.present(epoch:2,frame:3,time:1.3)
    let present=evidence.snapshot()
    precondition(present.presented==3 && present.presentation.samples==2)
    precondition(present.presentation.over100MS==1 && present.presentedFPS != nil)
    evidence.present(epoch:2,frame:4,time:Double.nan)
    evidence.present(epoch:2,frame:5,time:2)
    precondition(evidence.snapshot().invalidPresentation==1 && evidence.snapshot().presentation.samples==2)
    evidence.lifecycle(active:false,epoch:2)
    evidence.complete(epoch:2,frame:121,cpuMS:8,gpuMS:10)
    precondition(evidence.snapshot().completed==0)
    evidence.lifecycle(active:true,epoch:3)
    evidence.present(epoch:2,frame:123,time:3)
    evidence.complete(epoch:2,frame:123,cpuMS:8,gpuMS:10)
    precondition(evidence.snapshot().epoch==nil)
    for i in 1...700{evidence.complete(epoch:3,frame:UInt64(i),cpuMS:i<=100 ? 200:7,gpuMS:9)}
    let bounded=evidence.snapshot()
    precondition(bounded.completed==700 && bounded.cpu.samples==600 && bounded.cpu.maximumMS==7)
    precondition(bounded.cpu.over100MS==0 && bounded.gpu.samples==600)
    let roundTrip=try JSONDecoder().decode(V15FrameEvidenceWindow.Summary.self,from:JSONEncoder().encode(bounded))
    precondition(roundTrip==bounded)
}
print("V15 FRAME actual per-frame evidence, presentation separation, epoch and bounded ring PASS")
