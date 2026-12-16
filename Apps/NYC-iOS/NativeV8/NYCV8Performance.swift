import Foundation

// Measurements are rolling samples, not a claim of total process memory.
final class V8PerformanceWindow {
    struct Sample:Codable {
        let cpuMS,gpuMS:Double
        let completedFrames:UInt64
        let cacheBytes,bufferBytes:Int
        let pressure:UInt32
        let thermal:Int
        let time:Double
    }
    struct Summary:Codable {
        let sampleCount:Int
        let windowSeconds:Double
        let completedFramesPerSecond:Double?
        let cpuP50MS,cpuP95MS,gpuP50MS,gpuP95MS:Double?
        let peakCacheBytes,peakBufferBytes:Int
        let peakPressure:UInt32
        let peakThermal:Int
    }
    private let lock=NSLock()
    private var samples=[Sample]()
    func append(_ sample:Sample) {
        guard sample.time.isFinite,sample.cpuMS.isFinite,sample.cpuMS>=0,
              sample.gpuMS.isFinite,sample.cacheBytes>=0,sample.bufferBytes>=0 else{return}
        lock.lock();defer{lock.unlock()}
        if let last=samples.last,sample.time<=last.time{return}
        if samples.count>=120 {samples.removeFirst()}
        samples.append(sample)
    }
    func snapshot()->Summary {
        lock.lock();defer{lock.unlock()}
        func percentile(_ values:[Double],_ p:Double)->Double? {
            let sorted=values.sorted()
            guard !sorted.isEmpty else{return nil}
            return sorted[max(0,Int(ceil(p*Double(sorted.count)))-1)]
        }
        let duration=(samples.last?.time ?? 0)-(samples.first?.time ?? 0)
        var fps:Double?
        if let first=samples.first,let last=samples.last,duration>0,last.completedFrames>=first.completedFrames {
            fps=Double(last.completedFrames-first.completedFrames)/duration
        }
        let cpu=samples.map(\.cpuMS),gpu=samples.map(\.gpuMS).filter{$0>=0}
        return Summary(sampleCount:samples.count,windowSeconds:duration,completedFramesPerSecond:fps,
            cpuP50MS:percentile(cpu,0.5),cpuP95MS:percentile(cpu,0.95),
            gpuP50MS:percentile(gpu,0.5),gpuP95MS:percentile(gpu,0.95),
            peakCacheBytes:samples.map(\.cacheBytes).max() ?? 0,
            peakBufferBytes:samples.map(\.bufferBytes).max() ?? 0,
            peakPressure:samples.map(\.pressure).max() ?? 0,peakThermal:samples.map(\.thermal).max() ?? 0)
    }
    func reset() {lock.lock();defer{lock.unlock()};samples.removeAll(keepingCapacity:true)}
}


/// Bounded actual-frame observations, independent of the once-per-second
/// resource samples above. Never treat GPU completion as display presentation.
final class V15FrameEvidenceWindow {
    struct Distribution:Codable,Equatable{
        let samples:Int
        let p50MS,p95MS,p99MS,maximumMS:Double?
        let overBudget,over100MS:Int
    }
    struct Summary:Codable,Equatable{
        let epoch:UInt64?
        let completed,invalidGPU,presented,invalidPresentation:UInt64
        let cpu,gpu,presentation:Distribution
        let presentedFPS:Double?
    }
    private struct Ring{
        var values=[Double]()
        var next=0
        let capacity=600
        mutating func append(_ value:Double){
            if values.count<capacity{values.append(value)}
            else{values[next]=value;next=(next+1)%capacity}
        }
        func summary(budget:Double)->Distribution{
            let ordered=values.sorted()
            func percentile(_ fraction:Double)->Double?{
                guard !ordered.isEmpty else{return nil}
                return ordered[max(0,Int(ceil(fraction*Double(ordered.count)))-1)]
            }
            return .init(samples:values.count,p50MS:percentile(0.50),p95MS:percentile(0.95),
                p99MS:percentile(0.99),maximumMS:ordered.last,
                overBudget:values.filter{$0>budget}.count,over100MS:values.filter{$0>100}.count)
        }
    }
    private let lock=NSLock()
    private var epoch:UInt64?
    private var active=true
    private var floor:UInt64=0
    private var lastCompleted:UInt64=0,lastPresented:UInt64=0
    private var lastPresentationTime:Double?
    private var completed:UInt64=0,invalidGPU:UInt64=0,presented:UInt64=0,invalidPresentation:UInt64=0
    private var cpu=Ring(),gpu=Ring(),presentation=Ring()
    private func clear(){
        epoch=nil;lastCompleted=0;lastPresented=0;lastPresentationTime=nil
        completed=0;invalidGPU=0;presented=0;invalidPresentation=0
        cpu=Ring();gpu=Ring();presentation=Ring()
    }
    /// Lifecycle admission is explicit. An in-flight old callback cannot
    /// resurrect a reset window, even if it passed a previous journal check.
    func lifecycle(active next:Bool,epoch current:UInt64){
        lock.lock();defer{lock.unlock()}
        if !next{
            active=false;floor=max(floor,current);clear()
        }else if !active{
            active=true;floor=max(floor,current);clear()
        }
    }
    private func admit(_ next:UInt64)->Bool{
        guard active,next>=floor else{return false}
        if let epoch,next<epoch{return false}
        if epoch != next{clear();epoch=next;floor=max(floor,next)}
        return true
    }
    func complete(epoch:UInt64,frame:UInt64,cpuMS:Double,gpuMS:Double){
        lock.lock();defer{lock.unlock()}
        guard frame>0,admit(epoch),frame>lastCompleted else{return}
        lastCompleted=frame;completed &+= 1
        if cpuMS.isFinite,cpuMS>=0{cpu.append(cpuMS)}
        if gpuMS.isFinite,gpuMS>=0{gpu.append(gpuMS)}else{invalidGPU &+= 1}
    }
    func present(epoch:UInt64,frame:UInt64,time:Double){
        lock.lock();defer{lock.unlock()}
        guard frame>0,admit(epoch),frame>lastPresented else{return}
        lastPresented=frame
        guard time.isFinite,time>0 else{invalidPresentation &+= 1;lastPresentationTime=nil;return}
        if let previous=lastPresentationTime{
            guard time>previous else{invalidPresentation &+= 1;lastPresentationTime=nil;return}
            let interval=(time-previous)*1000
            guard interval.isFinite else{invalidPresentation &+= 1;lastPresentationTime=nil;return}
            presentation.append(interval)
        }
        lastPresentationTime=time;presented &+= 1
    }
    /// Capture and close under one lock, rejecting late callbacks.
    func seal(epoch current:UInt64)->Summary?{
        lock.lock();defer{lock.unlock()}
        let result=active && epoch==current ? snapshotLocked():nil
        active=false;floor=max(floor,current);clear()
        return result
    }
    func snapshot()->Summary{
        lock.lock();defer{lock.unlock()}
        return snapshotLocked()
    }
    private func snapshotLocked()->Summary{
        let intervals=presentation.values
        let mean=intervals.isEmpty ? 0:intervals.reduce(0,+)/Double(intervals.count)
        return .init(epoch:epoch,completed:completed,invalidGPU:invalidGPU,presented:presented,
            invalidPresentation:invalidPresentation,cpu:cpu.summary(budget:1000/60),
            gpu:gpu.summary(budget:1000/60),presentation:presentation.summary(budget:1000/60),
            presentedFPS:mean.isFinite && mean>0 ? 1000/mean:nil)
    }
}
