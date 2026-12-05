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
