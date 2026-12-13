import Foundation

/// Bounded performance evidence for the primary-world candidate only.
/// Frame interval is CPU submission cadence, NOT display presentation
/// cadence. GPU timestamps may be unavailable on a simulator. Never
/// synthesize them from command completion latency.
final class V15PrimaryFrameEvidence{
    enum Phase:Int,CaseIterable{case steady,preparing,crossing}
    struct Sample{
        let intervalMS:Double?
        let encodeMS:Double
        let gpuMS:Double?
        let phase:Phase
    }
    struct Distribution:Equatable{
        let count:Int
        let median,p95,maximum:Double?
        let over16,over33,over50:Int

        init(_ values:[Double]){
            let sorted=values.sorted()
            count=sorted.count
            func percentile(_ q:Double)->Double?{
                guard !sorted.isEmpty else{return nil}
                let i=max(0,min(sorted.count-1,Int(ceil(Double(sorted.count)*q))-1))
                return sorted[i]
            }
            median=percentile(0.5);p95=percentile(0.95);maximum=sorted.last
            over16=sorted.filter{$0>1000/60}.count
            over33=sorted.filter{$0>1000/30}.count
            over50=sorted.filter{$0>50}.count
        }
    }
    struct Snapshot{
        let completed:UInt64
        let discarded:UInt64
        let windowCount:Int
        let interval,encode,gpu:Distribution
        let preparing,crossing:Distribution
        var receipt:String{
            func number(_ n:Double?)->String{
                guard let n else{return "NA"}
                return String(format:"%.2f",locale:Locale(identifier:"en_US_POSIX"),n)
            }
            return "Frames \(completed) · Window \(windowCount) · IntervalP95 \(number(interval.p95)) · CPU P95 \(number(encode.p95)) · GPU P95 \(number(gpu.p95)) · GPU N \(gpu.count) · Over33 \(interval.over33) · PrepP95 \(number(preparing.p95)) · CrossP95 \(number(crossing.p95)) · Invalid \(discarded)"
        }
    }
    private let lock=NSLock()
    private let capacity:Int
    private var samples:[Sample?]
    private var next=0,count=0
    private var total:UInt64=0,rejected:UInt64=0
    init(capacity:Int=240){
        precondition((8...2048).contains(capacity))
        self.capacity=capacity
        samples=Array(repeating:nil,count:capacity)
    }
    private static func valid(_ v:Double?)->Bool{
        guard let v else{return true}
        return v.isFinite && v>=0 && v<=60_000
    }
    func append(_ value:Sample){
        lock.lock();defer{lock.unlock()}
        guard Self.valid(value.intervalMS),Self.valid(value.encodeMS),
              Self.valid(value.gpuMS) else{rejected+=1;return}
        samples[next]=value
        next=(next+1)%capacity;count=min(capacity,count+1);total+=1
    }
    func snapshot()->Snapshot{
        lock.lock()
        let values=samples.compactMap{$0},completed=total,discarded=rejected,n=count
        lock.unlock()
        return .init(completed:completed,discarded:discarded,windowCount:n,
            interval:.init(values.compactMap(\.intervalMS)),
            encode:.init(values.map(\.encodeMS)),gpu:.init(values.compactMap(\.gpuMS)),
            preparing:.init(values.filter{$0.phase == .preparing}.compactMap(\.intervalMS)),
            crossing:.init(values.filter{$0.phase == .crossing}.compactMap(\.intervalMS)))
    }
    /// A missing, zero, reversed or non-finite GPU timestamp is unavailable,
    /// not a zero-cost GPU frame.
    static func gpuMilliseconds(start:Double,end:Double)->Double?{
        guard start.isFinite,end.isFinite,start>0,end>start else{return nil}
        let ms=(end-start)*1000
        return valid(ms) ? ms:nil
    }
}
