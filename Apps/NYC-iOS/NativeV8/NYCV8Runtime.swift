import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// Geometry-only, independent of Metal and native handles. The authored
// model +Z heading convention is identical to NYCWorld::bodyGap.
struct V15RoadFootprint:Equatable{
    let x,z,yaw,halfX,halfZ:Double
    var valid:Bool{
        [x,z,yaw,halfX,halfZ].allSatisfy{$0.isFinite} &&
        halfX>0 && halfZ>0
    }
    private var axisX:SIMD2<Double>{.init(cos(yaw),-sin(yaw))}
    private var axisZ:SIMD2<Double>{.init(sin(yaw),cos(yaw))}
    private func dot(_ a:SIMD2<Double>,_ b:SIMD2<Double>)->Double{a.x*b.x+a.y*b.y}
    private func local(_ px:Double,_ pz:Double)->SIMD2<Double>{
        let d=SIMD2(px-x,pz-z)
        return .init(dot(d,axisX),dot(d,axisZ))
    }
    func gap(_ other:Self)->Double{
        guard valid,other.valid else{return -.infinity}
        let d=SIMD2(other.x-x,other.z-z)
        let axes=[axisX,axisZ,other.axisX,other.axisZ]
        return axes.map{axis in
            let a=halfX*abs(dot(axisX,axis))+halfZ*abs(dot(axisZ,axis))
            let b=other.halfX*abs(dot(other.axisX,axis))+other.halfZ*abs(dot(other.axisZ,axis))
            return abs(dot(d,axis))-a-b
        }.max() ?? -.infinity
    }
    private func localGap(_ p:SIMD2<Double>)->Double{
        let qx=abs(p.x)-halfX,qz=abs(p.y)-halfZ
        return hypot(max(0,qx),max(0,qz))+min(0,max(qx,qz))
    }
    func pointGap(x:Double,z:Double)->Double{
        guard valid,x.isFinite,z.isFinite else{return -.infinity}
        return localGap(local(x,z))
    }
    // Minimum unsigned segment-to-rectangle distance. First use a slab
    // intersection test; for a disjoint segment, its closest pair is an
    // endpoint/edge or a rectangle corner/segment pair. No point sampling.
    func segmentGap(ax:Double,az:Double,bx:Double,bz:Double)->Double{
        guard valid,[ax,az,bx,bz].allSatisfy({$0.isFinite}) else{return -.infinity}
        let a=local(ax,az),b=local(bx,bz),d=b-a
        var lo=0.0,hi=1.0
        var intersects=true
        for i in 0..<2{
            let extent=i==0 ? halfX:halfZ
            if abs(d[i])<1e-12{
                if abs(a[i])>extent{intersects=false;break}
            }else{
                let t0=(-extent-a[i])/d[i],t1=(extent-a[i])/d[i]
                lo=max(lo,min(t0,t1));hi=min(hi,max(t0,t1))
                if lo>hi{intersects=false;break}
            }
        }
        if intersects{return 0}
        var distance=min(max(0,localGap(a)),max(0,localGap(b)))
        let length2=dot(d,d)
        for cx in [-halfX,halfX]{for cz in [-halfZ,halfZ]{
            let corner=SIMD2(cx,cz)
            let t=length2>0 ? max(0,min(1,dot(corner-a,d)/length2)):0
            let delta=corner-(a+d*t)
            distance=min(distance,hypot(delta.x,delta.y))
        }}
        return distance
    }
    func clearTransfer(ax:Double,az:Double,bx:Double,bz:Double,radius:Double,endRadius:Double)->Bool{
        guard radius.isFinite,endRadius.isFinite,radius>0,endRadius>0 else{return false}
        let start=pointGap(x:ax,z:az),end=pointGap(x:bx,z:bz)
        let minimum=segmentGap(ax:ax,az:az,bx:bx,bz:bz)
        guard start>=0,end>=endRadius else{return false}
        // Existing shallow footprint overlap may separate, not worsen.
        return minimum>=min(radius,start)-1e-8
    }
}
struct V12ParkedSedan: Codable, Equatable {
    let x,z,y,heading:Double
    // Older observer records decode as the ordinary sedan. Nondefault
    // families require the V3 checkpoint's exact admitted road policy.
    var family:UInt32? = nil
    var roadFamily:UInt32{family ?? 0}
    var radius:Double{
        switch roadFamily{
        case 1:return hypot(1.06,2.42)+0.03
        case 2:return hypot(1.05,2.52)+0.03
        case 3:return hypot(1.05,2.32)+0.03
        case 4:return hypot(1.08,2.72)+0.03
        case 5:return hypot(1.20,2.88)+0.03
        default:return 2.35
        }
    }
    // Save validator cannot depend on native handles. These six structural
    // dimensions are pinned to native NYCV15RoadFleet profile revision 1.
    var footprint:V15RoadFootprint{
        let size:(Double,Double)
        switch roadFamily{
        case 1:size=(1.06,2.42)
        case 2:size=(1.05,2.52)
        case 3:size=(1.05,2.32)
        case 4:size=(1.08,2.72)
        case 5:size=(1.20,2.88)
        default:size=(1.04,2.25)
        }
        return .init(x:x,z:z,yaw:Double.pi-heading,halfX:size.0,halfZ:size.1)
    }
    var valid:Bool {
        x.isFinite && z.isFinite && y.isFinite && heading.isFinite &&
        abs(x)<=1_000_000 && abs(z)<=1_000_000 &&
        (0...5).contains(roadFamily) &&
        (-10000...10000).contains(y) &&
        abs(heading)<=Double.pi+0.001
    }
}
struct V13ParkedVehicle:Codable,Equatable {
    let mode:String
    let x,z,y,heading,wheel,crank,rotor:Double
    var id:UInt32 {mode=="bicycle" ? 2:mode=="motorcycle" ? 3:4}
    var radius:Double {mode=="helicopter" ? 6.5:mode=="motorcycle" ? 1.2:0.8}
    // Ground rides store the native absolute support elevation, just like
    // parked sedans. The legacy helicopter field remains its existing
    // bounded parked altitude; do not reinterpret old checkpoint bytes.
    var validParkedHeight:Bool{
        y.isFinite && (mode=="helicopter" ? (0.25...0.5).contains(y):(-10000...10000).contains(y))
    }
    var valid:Bool{
        ["bicycle","motorcycle","helicopter"].contains(mode) &&
        [x,z,y,heading,wheel,crank,rotor].allSatisfy{$0.isFinite} &&
        abs(x)<=1_000_000 && abs(z)<=1_000_000 && validParkedHeight &&
        [heading,wheel,crank,rotor].allSatisfy{abs($0)<=Double.pi+0.001}
    }
}
// Each admitted family owns at most one parked slot. This is a bounded
// inventory, not an unbounded entity list; family IDs remain stable.
struct V15ParkedRoadFleet:Equatable {
    // Structural capacity, not an asset admission. Family 5 may only
    // enter a live session through its exact renderer-backed road mask.
    static let capacity=6
    private(set) var cars:[V12ParkedSedan]
    init(_ cars:[V12ParkedSedan]=[]){self.cars=cars.sorted{$0.roadFamily<$1.roadFamily}}
    var valid:Bool{
        cars.count<=Self.capacity && cars.allSatisfy{$0.valid} &&
        Set(cars.map(\.roadFamily)).count==cars.count &&
        cars.indices.allSatisfy{i in
            cars.indices.allSatisfy{j in
                j<=i || cars[i].footprint.gap(cars[j].footprint)>=0
            }
        }
    }
    func car(_ family:UInt32)->V12ParkedSedan?{cars.first{$0.roadFamily==family}}
    func selected(requested:UInt32?,fallback:UInt32)->UInt32{
        if let requested{return requested}
        return car(fallback)?.roadFamily ?? cars.first?.roadFamily ?? fallback
    }
    mutating func park(_ car:V12ParkedSedan)->Bool{
        guard self.car(car.roadFamily)==nil else{return false}
        let next=Self(cars+[car])
        guard next.valid else{return false}
        self=next;return true
    }
    @discardableResult mutating func take(_ family:UInt32)->V12ParkedSedan?{
        guard let i=cars.firstIndex(where:{$0.roadFamily==family}) else{return nil}
        return cars.remove(at:i)
    }
    func others(excluding:UInt32?)->[V12ParkedSedan]{
        cars.filter{Optional($0.roadFamily) != excluding}
    }
}
struct V8ObserverCheckpoint: Codable, Equatable {
    let schema:Int
    let x,z,yaw:Double
    let parked:V12ParkedSedan?
    let parkedVehicles:[V13ParkedVehicle]?
    let additionalParkedRoads:[V12ParkedSedan]?
    var parkedRoads:[V12ParkedSedan]{(parked.map{[$0]} ?? [])+(additionalParkedRoads ?? [])}
    init(x:Double,z:Double,yaw:Double,parked:V12ParkedSedan?=nil,parkedVehicles:[V13ParkedVehicle]?=nil,additionalParkedRoads:[V12ParkedSedan]?=nil) {
        schema=(additionalParkedRoads?.isEmpty == false) ? 2:1
        self.x=x;self.z=z;self.yaw=yaw;self.parked=parked;self.parkedVehicles=parkedVehicles
        self.additionalParkedRoads=additionalParkedRoads?.isEmpty == false ? additionalParkedRoads:nil
    }
    init(x:Double,z:Double,yaw:Double,roadFleet:V15ParkedRoadFleet,parkedVehicles:[V13ParkedVehicle]?=nil){
        self.init(x:x,z:z,yaw:yaw,parked:roadFleet.cars.first,parkedVehicles:parkedVehicles,
                  additionalParkedRoads:Array(roadFleet.cars.dropFirst()))
    }
    var valid:Bool {
        let slots=parkedVehicles ?? []
        let roads=parkedRoads
        guard (schema==1 && additionalParkedRoads==nil) ||
              (schema==2 && parked != nil && roads.count>=2) else{return false}
        guard x.isFinite,z.isFinite,yaw.isFinite,abs(x)<=1_000_000,abs(z)<=1_000_000,abs(yaw)<=Double.pi+0.001,
              V15ParkedRoadFleet(roads).valid,
              roads.map(\.roadFamily)==roads.map(\.roadFamily).sorted(),
              slots.count<=3,Set(slots.map{$0.mode}).count==slots.count,slots.allSatisfy({$0.valid}) else{return false}
        // Road-road pairs have already been checked by the oriented fleet.
        // Other parked rides retain the existing conservative radius policy.
        for i in slots.indices{for j in slots.indices where j>i{
            if hypot(slots[i].x-slots[j].x,slots[i].z-slots[j].z)<slots[i].radius+slots[j].radius{return false}
        }}
        for road in roads{for ride in slots{
            if road.footprint.pointGap(x:ride.x,z:ride.z)<ride.radius{return false}
        }}
        return true
    }
    static func decode(_ data:Data?) -> Self? {
        guard let data,data.count<=4096,let value=try? JSONDecoder().decode(Self.self,from:data),value.valid else{return nil}
        return value
    }
}
/// Source-side unique massing identities, shared across near and skyline
/// chunks. Each source ID contributes exactly one expected encoded instance.
struct V12MassingCoverage {
    private(set) var ids=Set<UInt32>()
    init(ids:Set<UInt32>=[]){self.ids=ids}
    @discardableResult mutating func include(_ id:UInt32)->Bool{ids.insert(id).inserted}
    var count:Int{ids.count}
}
/// Single-session journal. GPU callbacks and UI can call it concurrently.
/// Bounded ring of short events, no device identifiers or network calls.
final class V8RuntimeJournal {
    enum Phase:String,Codable {case boot,metal,streaming,firstFrame,running,suspended,failed}
    struct Event:Codable {
        let elapsedMS:Int;let kind:String;let detail:String
        // Optional for schema-1 diagnostic exports from older installs.
        let sequence:UInt64?
        let epoch:UInt64?
    }
    /// Additive on-disk DTO, independent of the live frame sampler.
    struct FrameEvidenceRecord:Codable,Equatable {
        struct Distribution:Codable,Equatable {
            let samples:Int
            let p50MS,p95MS,p99MS,maximumMS:Double?
            let overBudget,over100MS:Int
        }
        let epoch:UInt64
        let completed,invalidGPU,presented,invalidPresentation:UInt64
        let cpu,gpu,presentation:Distribution
        let presentedFPS:Double?
        func dominates(_ old:Self)->Bool {
            epoch==old.epoch && completed>=old.completed && presented>=old.presented &&
            invalidGPU>=old.invalidGPU && invalidPresentation>=old.invalidPresentation
        }
    }
    // Session milestone, not a frame cadence estimate or process launch time.
    struct StartupFrameRecord:Codable,Equatable {
        let epoch,receipt:UInt64
        let elapsedMS:Double
        let scene:String
    }
    struct Diagnostics:Codable {
        let schema:Int
        let session:String
        let epoch:UInt64
        let normal,critical:[Event]
        let firstFault:Event?
        let droppedNormal,droppedCritical,staleCallbacks:UInt64
        let gpuOutstanding:Int
        let resources:V12ResourceAuthority.Snapshot
        let simulationHeartbeat:Double?
        let simulationFreezeEpoch,renderProofEpoch:UInt64?
        let pendingFreezeEpoch:UInt64?
        let retirement:RetirementStatus
        let lastSceneEvidence:SceneEvidence?
        let lastSceneReceipt:UInt64?
        var frameEvidence:FrameEvidenceRecord?=nil
        var startupPresentation:StartupFrameRecord?=nil
        var startupGPUCompletion:StartupFrameRecord?=nil
        var presentationHealth:V15PresentationHealth.Snapshot?=nil
        var sourceCommit:String?=nil
    }
    /// Encoded geometry from this command, never a CPU-only readiness claim.
    /// Counts certify geometry submission/completion, not pixel visibility.
    struct SceneEvidence:Codable {
        let build,session:String
        let epoch,tick:UInt64
        let width,height:Int
        let x,z,altitude:Double
        let flying,resourcesReady,terrainReady:Bool
        let expectedMassing,encodedMassing,expectedStatic,encodedStatic:Int
        let expectedTerrain,encodedTerrain,boroughVisible:Int
        var interiorRoom:Int?=nil
        var interiorTriangles:Int?=nil
        var expectedInteriorTriangles:Int?=nil
        var classification:String? {
            guard build.utf8.count==40,build.allSatisfy({"0123456789abcdef".contains($0)}),
                  width>0,height>0,width<=16384,height<=16384,x.isFinite,z.isFinite,altitude.isFinite,
                  abs(x)<=1_000_000,abs(z)<=1_000_000,resourcesReady else{return nil}
            let counts=[expectedMassing,encodedMassing,expectedStatic,encodedStatic,expectedTerrain,encodedTerrain,boroughVisible]
            guard counts.allSatisfy({$0>=0 && $0<=100_000_000}),encodedMassing==expectedMassing,encodedStatic==expectedStatic,
                  encodedTerrain==expectedTerrain else{return nil}
            if let room=interiorRoom{
                guard V13InteriorRoom(rawValue:room) != nil,let count=interiorTriangles,count>100,count<=32768,
                      count==expectedInteriorTriangles,encodedMassing==0,encodedStatic==0,encodedTerrain==0,boroughVisible==0 else{return nil}
                return "interior"
            }
            guard interiorTriangles==nil,expectedInteriorTriangles==nil else{return nil}
            if encodedMassing>100 && encodedStatic>100{return "urban"}
            // Require real non-water world geometry, not the analytic harbor
            // plane, sky, actors, HUD or a successful empty command.
            guard terrainReady,encodedStatic>0 || encodedTerrain>0 else{return nil}
            return flying && altitude>=20 ? "airborne-land":"sparse-land"
        }
    }
    struct GPUReceipt:Equatable {
        let epoch,id:UInt64
    }
    struct Snapshot:Codable {
        let schema:Int;let session:String;let phase:Phase;let firstFrameMS:Int?
        let frames:UInt64;let dropped:UInt64;let events:[Event]
    }
    private let lock=NSLock()
    private let start=ProcessInfo.processInfo.systemUptime
    let session:String
    private let sourceCommit:String?
    init(session:String=UUID().uuidString,sourceCommit:String?=nil){
        self.session=session
        self.sourceCommit=sourceCommit.flatMap{Self.validSourceCommit($0) ? $0:nil}
    }
    static func validSourceCommit(_ value:String)->Bool{
        value.utf8.count==40 && value.utf8.allSatisfy{(48...57).contains($0)||(97...102).contains($0)}
    }
    private var phase:Phase = .boot
    private var beforeSuspend:Phase = .boot
    private var firstFrameMS:Int?
    private var frames:UInt64=0,dropped:UInt64=0
    private var events=[Event]()
    private let capacity=128 // compatibility projection
    private var normal=[Event](),critical=[Event]()
    private var firstFault:Event?
    private var sequence:UInt64=0,epoch:UInt64=0
    private var droppedNormal:UInt64=0,droppedCritical:UInt64=0,staleCallbacks:UInt64=0
    private var surfacePaused=false
    enum RetirementOwner:String,CaseIterable,Codable {case simulation,audio,render}
    struct RetirementStatus:Codable {
        let epoch:UInt64?
        let acknowledged:[RetirementOwner]
        let gpuOutstanding,leases,ioTickets:Int
        let allocationTickets:Int?
        var drained:Bool {epoch != nil && acknowledged.count==RetirementOwner.allCases.count && gpuOutstanding==0 && leases==0 && ioTickets==0 && (allocationTickets ?? 0)==0}
    }
    private var lastSceneEvidence:SceneEvidence?
    private var lastSceneReceipt:UInt64?
    private var qualifiedAt:Double?
    private var sampledScene:UInt64=0
    private var sampledDisplay:UInt64=0
    func consumeRecoveryProgress(now:Double,requiresDisplay:Bool)->Bool{
        lock.lock();defer{lock.unlock()}
        guard phase == .running,activeRenderWatchLocked(),renderProofEpoch==epoch,
              simulationEpoch==epoch,let pulse=simulationHeartbeat,now>=pulse,now-pulse<=2,
              let at=qualifiedAt,now>=at,now-at<=2,
              let frame=lastSceneReceipt,frame>sampledScene else{return false}
        if requiresDisplay{
            guard let h=presentationHealth,h.epoch==epoch,!h.snapshot.gapActive,
                  let shown=h.snapshot.lastPresentedFrame,shown>sampledDisplay,
                  let time=h.snapshot.lastPresentationUptime,now>=time-0.05,now-time<=2 else{return false}
            sampledDisplay=shown
        }
        sampledScene=frame
        return true
    }
    private var retirementEpoch:UInt64?
    private var retirementACK=Set<RetirementOwner>()
    func beginRetirement()->UInt64{
        lock.lock();defer{lock.unlock()}
        if let retirementEpoch{return retirementEpoch}
        epoch &+= 1;retirementEpoch=epoch;pendingFreezeEpoch=nil;startupPresentationPending.removeAll()
        resources.closeAdmission()
        append("scope","retirement requested epoch \(epoch)")
        return epoch
    }
    @discardableResult func acknowledgeRetirement(_ owner:RetirementOwner,epoch value:UInt64)->Bool{
        lock.lock();defer{lock.unlock()}
        guard retirementEpoch==value,retirementACK.insert(owner).inserted else{return false}
        append("scope","retirement ACK \(owner.rawValue) epoch \(value)")
        return true
    }
    private func retirementStatusLocked()->RetirementStatus{
        let sample=resources.snapshot()
        return .init(epoch:retirementEpoch,acknowledged:RetirementOwner.allCases.filter{retirementACK.contains($0)},gpuOutstanding:outstanding.count,leases:sample.leases,ioTickets:sample.ioTickets,allocationTickets:sample.allocationTickets)
    }
    func retirementStatus()->RetirementStatus{lock.lock();defer{lock.unlock()};return retirementStatusLocked()}
    private struct StartupPresentationPending {
        let receipt:GPUReceipt
        var scene:String?
        var presentedAt:Double?
    }
    private var startupPresentation:StartupFrameRecord?
    private var startupGPUCompletion:StartupFrameRecord?
    private var startupPresentationPending=[UInt64:StartupPresentationPending]()
    private let startupPresentationCapacity=8
    // Register only actual device drawable callbacks, before commit.
    // A GPU completion alone or an unqualified presented frame never counts.
    @discardableResult func registerStartupPresentation(_ receipt:GPUReceipt)->Bool{
        lock.lock();defer{lock.unlock()}
        guard startupPresentation==nil,outstanding[receipt.id]==receipt,
              receipt.epoch==epoch,retirementEpoch==nil,pendingFreezeEpoch==nil,
              !surfacePaused,phase != .failed,phase != .suspended else{return false}
        startupPresentationPending=startupPresentationPending.filter{$0.value.receipt.epoch==epoch}
        guard startupPresentationPending[receipt.id]==nil else{return false}
        if startupPresentationPending.count>=startupPresentationCapacity,
           let oldest=startupPresentationPending.keys.min(){startupPresentationPending.removeValue(forKey:oldest)}
        startupPresentationPending[receipt.id] = .init(receipt:receipt)
        return true
    }
    // The callbacks may be delivered in either order. The first observed
    // exact pair is a milestone; it is not claimed to be the earliest
    // physical display timestamp among callbacks delayed or never delivered.
    private func matchStartupPresentationLocked(_ receipt:GPUReceipt)->Bool{
        guard startupPresentation==nil,let pair=startupPresentationPending[receipt.id],
              pair.receipt==receipt,receipt.epoch==epoch,let scene=pair.scene,
              let time=pair.presentedAt else{return false}
        let value=StartupFrameRecord(epoch:epoch,receipt:receipt.id,
                                            elapsedMS:(time-start)*1000,scene:scene)
        startupPresentation=value;startupPresentationPending.removeAll()
        append("startupPresented","receipt=\(receipt.id) scene=\(scene) presentedMS=\(value.elapsedMS)")
        return true
    }
    @discardableResult func observeStartupPresentation(_ receipt:GPUReceipt,time:Double,
        now:Double=ProcessInfo.processInfo.systemUptime)->Bool{
        lock.lock();defer{lock.unlock()}
        guard startupPresentation==nil,receipt.epoch==epoch,retirementEpoch==nil,
              pendingFreezeEpoch==nil,!surfacePaused,phase != .failed,phase != .suspended,
              now.isFinite,time.isFinite,time>=start,time<=now+0.05,
              var pair=startupPresentationPending[receipt.id],pair.receipt==receipt,
              pair.presentedAt==nil else{return false}
        pair.presentedAt=time;startupPresentationPending[receipt.id]=pair
        return matchStartupPresentationLocked(receipt)
    }
    // The regular presentation health channel is independent of the
    // one-time startup proof and optional QA recording. Physical device
    // callers register the exact drawable receipt before command commit.
    private var presentationHealth:V15PresentationHealth?
    @discardableResult func registerPresentationHealth(_ receipt:GPUReceipt,
        now:Double=ProcessInfo.processInfo.systemUptime)->Bool{
        lock.lock();defer{lock.unlock()}
        guard outstanding[receipt.id]==receipt,receipt.epoch==epoch,retirementEpoch==nil,
              pendingFreezeEpoch==nil,!surfacePaused,phase != .failed,phase != .suspended,
              now.isFinite,now>=0 else{return false}
        if presentationHealth?.epoch != epoch{presentationHealth = .init(epoch:epoch)}
        return presentationHealth?.register(frame:receipt.id,now:now)==true
    }
    @discardableResult func observePresentationHealth(_ receipt:GPUReceipt,time:Double,
        now:Double=ProcessInfo.processInfo.systemUptime)->(accepted:Bool,recovered:Bool){
        lock.lock();defer{lock.unlock()}
        guard receipt.epoch==epoch,presentationHealth?.epoch==epoch,retirementEpoch==nil,
              pendingFreezeEpoch==nil,!surfacePaused,phase != .failed,phase != .suspended else{return (false,false)}
        let result=presentationHealth!.observe(frame:receipt.id,time:time,now:now)
        if result.recovered{append("presentationRecovered","actual callback resumed receipt=\(receipt.id)")}
        return result
    }
    // Missing callbacks are not proof of a lost display or GPU hang.
    // The first gap is nonterminal and only archives an observation. A
    // separate, stricter predicate below may request bounded recovery after
    // a second active window with real GPU progress and no outstanding work.
    @discardableResult func checkPresentationGap(now:Double)->Bool{
        lock.lock();defer{lock.unlock()}
        guard activeRenderWatchLocked(),firstFrameMS != nil,presentationHealth?.epoch==epoch,
              presentationHealth?.check(now:now)==true else{return false}
        let sample=presentationHealth!.snapshot
        append("presentationGap","no valid presentation callback for >=15 active seconds; successful registered GPU commands since last observation=\(sample.completedSincePresentation); display state unknown")
        return true
    }
    /// A persistent device-only callback gap may be recoverable, but it is
    /// never promoted from one missing callback alone. Require a previously
    /// observed drawable, two completion windows, a recent real GPU
    /// completion, and an empty receipt set before the existing bounded
    /// recovery budget can consider a session restart.
    func presentationRecoveryEligible(now:Double)->Bool{
        lock.lock();defer{lock.unlock()}
        guard now.isFinite,activeRenderWatchLocked(),firstFrameMS != nil,
              outstanding.isEmpty,presentationHealth?.epoch==epoch,
              presentationHealth?.secondWindow(now:now)==true,
              let sample=presentationHealth?.snapshot,sample.gapActive,
              sample.completedSincePresentation >= V15PresentationHealth.minimumCompletions*2,
              let presented=sample.lastPresentationUptime,
              let gpu=sample.lastGPUCompletionUptime,
              now >= presented + V15PresentationHealth.gapSeconds*2,
              now >= gpu,now-gpu <= V15PresentationHealth.recentGPUSeconds else{return false}
        return true
    }
    private func notePresentationCompletionLocked(_ receipt:GPUReceipt,success:Bool,now:Double){
        guard presentationHealth?.epoch==receipt.epoch else{return}
        presentationHealth?.complete(frame:receipt.id,success:success,now:now)
    }
    private var nextGPU:UInt64=0
    private var outstanding:[UInt64:GPUReceipt]=[:]
    // Each admitted receipt retains its own timeout until the actual
    // completion/cancellation. Unrelated work cannot mask an older hang.
    private var outstandingSince:[UInt64:Double]=[:]
    private func rebaseGPUTimeoutLocked(now:Double){
        guard now.isFinite,now>=0 else{return}
        for id in outstanding.keys{outstandingSince[id]=now}
    }
    private let gpuStallSeconds=15.0
    // Independent active-surface progress, including the case where no
    // command is outstanding. A reservation or cancellation is not a
    // completed frame. Lifecycle epochs fence all observations.
    private var renderWatchEpoch:UInt64?
    private var renderWatchStart:Double?
    private var lastRenderCompletion:Double?
    private var lastDrawEntry:Double?
    private var lastRenderBlock:String?
    private func prepareRenderWatchLocked(now:Double){
        if renderWatchEpoch != epoch {
            renderWatchEpoch=epoch;renderWatchStart=now
            lastRenderCompletion=nil;lastDrawEntry=nil;lastRenderBlock=nil
        }
    }
    private func activeRenderWatchLocked()->Bool{
        retirementEpoch==nil && pendingFreezeEpoch==nil && !surfacePaused &&
            (phase == .firstFrame || phase == .running)
    }
    func noteDrawEntry(epoch value:UInt64,now:Double=ProcessInfo.processInfo.systemUptime){
        lock.lock();defer{lock.unlock()}
        guard value==epoch,now.isFinite,now>=0,activeRenderWatchLocked() else{return}
        prepareRenderWatchLocked(now:now)
        lastDrawEntry=max(lastDrawEntry ?? now,now)
    }
    func noteRenderBlocked(_ reason:String,epoch value:UInt64,now:Double=ProcessInfo.processInfo.systemUptime){
        lock.lock();defer{lock.unlock()}
        guard value==epoch,now.isFinite,now>=0,activeRenderWatchLocked(),!reason.isEmpty else{return}
        prepareRenderWatchLocked(now:now)
        lastRenderBlock=String(decoding:reason.utf8.prefix(120),as:UTF8.self)
    }
    private func noteRenderCompletionLocked(now:Double){
        guard now.isFinite,now>=0 else{return}
        prepareRenderWatchLocked(now:now)
        // Delayed callbacks must not move the progress clock backwards.
        if now >= (lastRenderCompletion ?? now){
            lastRenderCompletion=now;lastRenderBlock=nil
        }
    }
    /// A single atomic watchdog transaction. The production health owner
    /// consumes this receipt; individual probes remain available to fixtures.
    enum RuntimeFaultDomain:String,Equatable {
        case gpu,simulation,streamingIO,resumeProof,noDraw,noSubmission
        var message:String {
            switch self {
            case .gpu:return "GPU stall: no command completion for 15 active seconds"
            case .simulation:return "Simulation stall: no snapshot progress for 15 active seconds"
            case .streamingIO:return "Streaming IO stall: no completion within 45 active seconds"
            case .resumeProof:return "Resume proof timeout: no qualifying frame within 30 active seconds"
            case .noDraw:return "Render stall: no draw callback progress for 15 active seconds"
            case .noSubmission:return "Render stall: draw callbacks without successful GPU submission for 15 active seconds"
            }
        }
    }
    struct RuntimeFaultReceipt:Equatable {
        let epoch:UInt64
        let domain:RuntimeFaultDomain
    }
    /// A render-starvation restart must use a recent checkpoint from the
    /// same qualified scene lineage, not simply any valid saved observer.
    struct RenderRecoveryFence:Equatable{
        let epoch,sceneFrame,sceneTick:UInt64
        // The simulation runs at a fixed 60Hz; allow at most five seconds
        // between the last qualified scene and its committed checkpoint.
        static let maximumCheckpointTickLag:UInt64=300
        func accepts(epoch:UInt64,frame:UInt64,tick:UInt64)->Bool{
            epoch==self.epoch && frame>0 && frame<=sceneFrame &&
                tick<=sceneTick && sceneTick-tick<=Self.maximumCheckpointTickLag
        }
    }
    private var recoveryFault:RuntimeFaultReceipt?
    private var renderRecoveryFence:RenderRecoveryFence?
    // Unlike the watchdog grace timestamp, this value is written only by
    // the simulation host after it really publishes a snapshot.
    private var publishedSimulationPulse:(epoch:UInt64,time:Double)?
    func pollTerminalHealth(now:Double)->RuntimeFaultReceipt?{
        lock.lock();defer{lock.unlock()}
        let domain:RuntimeFaultDomain
        if checkGPUStallLocked(now:now){domain = .gpu}
        else if checkSimulationStallLocked(now:now){domain = .simulation}
        else if checkIOStallLocked(now:now){domain = .streamingIO}
        else if checkResumeProofStallLocked(now:now){domain = .resumeProof}
        else if let starvation=checkRenderStarvationLocked(now:now){
            domain=starvation == .noDraw ? .noDraw:.noSubmission
        }else{return nil}
        return .init(epoch:epoch,domain:domain)
    }
    enum RenderStarvation:String,Equatable{
        case noDraw,noSubmission
    }
    // Existing GPU watchdog owns outstanding work; this watchdog only
    // detects starvation with an empty GPU queue after actual startup.
    // Never fabricate a frame receipt, release a lease or restart the app.
    func checkRenderStarvation(now:Double)->RenderStarvation?{
        lock.lock();defer{lock.unlock()}
        return checkRenderStarvationLocked(now:now)
    }
    private func checkRenderStarvationLocked(now:Double)->RenderStarvation?{
        guard now.isFinite,now>=0,activeRenderWatchLocked(),firstFrameMS != nil else{return nil}
        prepareRenderWatchLocked(now:now)
        guard outstanding.isEmpty,let since=lastRenderCompletion ?? renderWatchStart,
              now-since>=gpuStallSeconds else{return nil}
        let kind:RenderStarvation
        if let draw=lastDrawEntry,now-draw<gpuStallSeconds{kind = .noSubmission}
        else{kind = .noDraw}
        // Recovery is a narrowly scoped admission, not a second way to
        // treat a GPU, IO or simulation hang as drained. It requires an
        // actual qualified scene shortly before the render stopped, plus a
        // fresh real simulation publication and no unfinished monitored IO.
        if simulationExpected,renderProofEpoch==epoch,
           let pulse=publishedSimulationPulse,pulse.epoch==epoch,
           now>=pulse.time,now-pulse.time<=2,
           let scene=lastSceneEvidence,scene.epoch==epoch,
           let frame=lastSceneReceipt,let at=qualifiedAt,
           let completion=lastRenderCompletion,
           completion>=at,completion-at<=2,
           resources.oldestUnfinishedIO()==nil {
            recoveryFault = .init(epoch:epoch,domain:kind == .noDraw ? .noDraw:.noSubmission)
            renderRecoveryFence = .init(epoch:epoch,sceneFrame:frame,sceneTick:scene.tick)
        }
        phase = .failed
        append("phase","failed render starvation kind=\(kind.rawValue) no successful GPU command for 15 active seconds; lastBlock=\(lastRenderBlock ?? "none")")
        return kind
    }
    let resources=V12ResourceAuthority()
    let deviceTrace=V12DeviceTrace()
    private var simulationHeartbeat:Double?
    private var simulationExpected=false
    private var simulationEpoch:UInt64?
    private var simulationFreezeEpoch,renderProofEpoch:UInt64?
    // An actual owner boundary must acknowledge every pause transaction,
    // including a pause/resume entirely between two simulation pulses.
    private var pendingFreezeEpoch:UInt64?
    private var proofWatchEpoch:UInt64?
    private var proofWatchStart:Double?
    private func recoveryFaultLocked()->RuntimeFaultReceipt?{
        guard phase == .failed,retirementEpoch==nil,firstFrameMS != nil,
              !surfacePaused,pendingFreezeEpoch==nil,
              let fault=recoveryFault,fault.epoch==epoch else{return nil}
        return fault
    }
    func terminalRecoveryFault()->RuntimeFaultReceipt?{
        lock.lock();defer{lock.unlock()}
        return recoveryFaultLocked()
    }
    func starvationRecoveryFence()->RenderRecoveryFence?{
        lock.lock();defer{lock.unlock()}
        guard let fault=recoveryFaultLocked(),
              fault.domain == .noDraw || fault.domain == .noSubmission,
              outstanding.isEmpty,resources.oldestUnfinishedIO()==nil,
              let fence=renderRecoveryFence,fence.epoch==epoch else{return nil}
        return fence
    }
    func eligibleForRecovery()->Bool{terminalRecoveryFault() != nil}
    private var ioEpoch:UInt64?
    private var ioGraceStart:Double=0
    func freezeRequest()->UInt64?{
        lock.lock();defer{lock.unlock()};return pendingFreezeEpoch
    }
    // Called exclusively on the serial simulation owner, between pulses.
    @discardableResult func acknowledgeSimulationFreeze(epoch value:UInt64)->Bool{
        lock.lock();defer{lock.unlock()}
        guard simulationExpected,pendingFreezeEpoch==value else{return false}
        pendingFreezeEpoch=nil
        simulationFreezeEpoch=value
        append("scope","simulation frozen at epoch \(value)")
        return true
    }
    func waitingForResumeProof()->Bool{
        lock.lock();defer{lock.unlock()}
        return simulationExpected && firstFrameMS != nil && renderProofEpoch != epoch
    }
    func checkResumeProofStall(now:Double)->Bool{
        lock.lock();defer{lock.unlock()}
        return checkResumeProofStallLocked(now:now)
    }
    private func checkResumeProofStallLocked(now:Double)->Bool{
        guard retirementEpoch==nil,simulationExpected,now.isFinite,!surfacePaused,phase != .suspended,phase != .failed,
              pendingFreezeEpoch==nil,firstFrameMS != nil,renderProofEpoch != epoch else{
            proofWatchEpoch=nil;proofWatchStart=nil;return false
        }
        if proofWatchEpoch != epoch {proofWatchEpoch=epoch;proofWatchStart=now;return false}
        guard let since=proofWatchStart,now-since>=30 else{return false}
        phase = .failed;recoveryFault = .init(epoch:epoch,domain:.resumeProof)
        append("phase","failed resume: no qualifying current-epoch GPU proof within 30 active seconds")
        return true
    }
    func hasCurrentRenderProof()->Bool{
        lock.lock();defer{lock.unlock()}
        return renderProofEpoch==epoch && retirementEpoch==nil && pendingFreezeEpoch==nil && !surfacePaused && phase != .suspended && phase != .failed
    }
    func checkIOStall(now:Double)->Bool{
        lock.lock();defer{lock.unlock()}
        return checkIOStallLocked(now:now)
    }
    private func checkIOStallLocked(now:Double)->Bool{
        guard retirementEpoch==nil,simulationExpected,now.isFinite,!surfacePaused,phase != .suspended,phase != .failed else{return false}
        if ioEpoch != epoch {ioEpoch=epoch;ioGraceStart=now}
        guard let oldest=resources.oldestUnfinishedIO(),now-max(oldest,ioGraceStart)>=45 else{return false}
        phase = .failed;append("phase","failed monitored streaming IO no completion within 45 active seconds")
        return true
    }
    /// Start admission is atomic with retirement and terminal failure.
    /// A suspended owner may install its timer solely to service freeze
    /// acknowledgements; it cannot advance simulation until resumed.
    @discardableResult func expectSimulation(now:Double=ProcessInfo.processInfo.systemUptime)->Bool{
        lock.lock();defer{lock.unlock()}
        guard retirementEpoch==nil,phase != .failed,!simulationExpected,now.isFinite else{return false}
        simulationExpected=true;simulationEpoch=epoch;simulationHeartbeat=now
        if surfacePaused || phase == .suspended {pendingFreezeEpoch=epoch}
        return true
    }
    func startupPublicationState()->V15StartupPublicationState{
        lock.lock();defer{lock.unlock()}
        if retirementEpoch != nil || phase == .failed{return .discard}
        if surfacePaused || phase == .suspended || pendingFreezeEpoch != nil{return .deferUntilActive}
        return phase == .boot || phase == .metal ? .publish:.discard
    }
    func pulseSimulation(epoch value:UInt64,now:Double=ProcessInfo.processInfo.systemUptime){
        lock.lock();defer{lock.unlock()}
        guard simulationExpected,value==epoch,retirementEpoch==nil,pendingFreezeEpoch==nil,
              !surfacePaused,phase != .suspended,phase != .failed,now.isFinite,now>=0 else{return}
        if let old=publishedSimulationPulse,old.epoch==value,now<old.time{return}
        simulationEpoch=value;simulationHeartbeat=now
        publishedSimulationPulse=(value,now)
    }
    func checkSimulationStall(now:Double)->Bool{
        lock.lock();defer{lock.unlock()}
        return checkSimulationStallLocked(now:now)
    }
    private func checkSimulationStallLocked(now:Double)->Bool{
        guard retirementEpoch==nil,simulationExpected,now.isFinite,!surfacePaused,phase != .suspended,phase != .failed else{return false}
        // A fresh active epoch receives a full timeout grace interval.
        if simulationEpoch != epoch {simulationEpoch=epoch;simulationHeartbeat=now;return false}
        guard let last=simulationHeartbeat,now-last>=15 else{return false}
        phase = .failed;append("phase","failed SimulationHost no published progress for 15 active seconds")
        return true
    }
    func diagnosticSnapshot()->Diagnostics {
        lock.lock();defer{lock.unlock()}
        return .init(schema:3,session:session,epoch:epoch,normal:normal,critical:critical,firstFault:firstFault,
                     droppedNormal:droppedNormal,droppedCritical:droppedCritical,staleCallbacks:staleCallbacks,gpuOutstanding:outstanding.count,resources:resources.snapshot(),simulationHeartbeat:simulationHeartbeat,simulationFreezeEpoch:simulationFreezeEpoch,renderProofEpoch:renderProofEpoch,pendingFreezeEpoch:pendingFreezeEpoch,retirement:retirementStatusLocked(),lastSceneEvidence:lastSceneEvidence,lastSceneReceipt:lastSceneReceipt,startupPresentation:startupPresentation,startupGPUCompletion:startupGPUCompletion,presentationHealth:presentationHealth?.epoch==epoch ? presentationHealth?.snapshot:nil,sourceCommit:sourceCommit)
    }
    func scope()->UInt64 {lock.lock();defer{lock.unlock()};return epoch}
    func accepts(_ value:UInt64)->Bool {
        lock.lock();defer{lock.unlock()}
        return value==epoch && retirementEpoch==nil && pendingFreezeEpoch==nil && !surfacePaused && phase != .suspended && phase != .failed
    }
    // Failure announcements may reach the main queue after the journal
    // entered its terminal phase. Admit that exact epoch's error text,
    // never an ordinary HUD update or retired/suspended owner.
    func acceptsReport(epoch value:UInt64,terminal:Bool)->Bool{
        lock.lock();defer{lock.unlock()}
        guard value==epoch,retirementEpoch==nil else{return false}
        if phase == .failed{return terminal}
        return pendingFreezeEpoch==nil && !surfacePaused && phase != .suspended
    }
    // Surface/modal and app lifecycle both invalidate old frame evidence.
    // Outstanding GPU receipts remain owned until real callbacks arrive.
    func setSurfacePaused(_ paused:Bool,now:Double=ProcessInfo.processInfo.systemUptime) {
        lock.lock();defer{lock.unlock()}
        guard retirementEpoch==nil,surfacePaused != paused else{return}
        surfacePaused=paused;epoch &+= 1;startupPresentationPending.removeAll();rebaseGPUTimeoutLocked(now:now)
        if paused && simulationExpected {pendingFreezeEpoch=epoch}
        append("scope",paused ? "surface paused":"surface resumed")
    }
    func beginGPUFrame(epoch value:UInt64,now:Double=ProcessInfo.processInfo.systemUptime)->GPUReceipt? {
        lock.lock();defer{lock.unlock()}
        guard value==epoch,retirementEpoch==nil,pendingFreezeEpoch==nil,!surfacePaused,phase != .suspended,phase != .failed,outstanding.count<2,now.isFinite else{return nil}
        nextGPU &+= 1
        let receipt=GPUReceipt(epoch:value,id:nextGPU)
        outstanding[receipt.id]=receipt;outstandingSince[receipt.id]=now
        return receipt
    }
    @discardableResult func finishGPUFrame(_ receipt:GPUReceipt,now:Double=ProcessInfo.processInfo.systemUptime,completedSuccessfully:Bool=false)->Bool {
        lock.lock();defer{lock.unlock()}
        guard outstanding[receipt.id]==receipt else{return false}
        outstanding.removeValue(forKey:receipt.id)
        outstandingSince.removeValue(forKey:receipt.id)
        startupPresentationPending.removeValue(forKey:receipt.id)
        let current=receipt.epoch==epoch && retirementEpoch==nil && pendingFreezeEpoch==nil && !surfacePaused && phase != .suspended && phase != .failed
        if !current {staleCallbacks &+= 1}
        else {
            notePresentationCompletionLocked(receipt,success:completedSuccessfully,now:now)
            if completedSuccessfully{noteRenderCompletionLocked(now:now)}
        }
        return current
    }
    /// Candidate successful GPU completion: consume the exact receipt and
    /// qualify its evidence atomically. A stale or duplicate callback cannot
    /// advance frame counters, certify a scene, or revive a retired session.
    func completeScene(_ receipt:GPUReceipt,evidence:SceneEvidence,issue:String?,now:Double=ProcessInfo.processInfo.systemUptime)->(accepted:Bool,first:Bool,qualified:Bool,newEpoch:Bool){
        lock.lock();defer{lock.unlock()}
        guard outstanding[receipt.id]==receipt else{return (false,false,false,false)}
        outstanding.removeValue(forKey:receipt.id)
        outstandingSince.removeValue(forKey:receipt.id)
        guard receipt.epoch==epoch,retirementEpoch==nil,pendingFreezeEpoch==nil,!surfacePaused,phase != .suspended,phase != .failed else{
            startupPresentationPending.removeValue(forKey:receipt.id)
            staleCallbacks &+= 1;return (false,false,false,false)
        }
        noteRenderCompletionLocked(now:now)
        notePresentationCompletionLocked(receipt,success:true,now:now)
        frames+=1
        guard evidence.epoch==receipt.epoch,evidence.session==session,issue==nil,let scene=evidence.classification else{
            startupPresentationPending.removeValue(forKey:receipt.id)
            // Bounded diagnostic output; preserve evidence on startup/reproof
            // even when successful GPU commands do not qualify.
            if renderProofEpoch != epoch && (frames==1 || frames%60==0) {
                append("sceneProof","rejected ready=\(evidence.resourcesReady) terrainReady=\(evidence.terrainReady) mass=\(evidence.encodedMassing)/\(evidence.expectedMassing) static=\(evidence.encodedStatic)/\(evidence.expectedStatic) terrain=\(evidence.encodedTerrain)/\(evidence.expectedTerrain) buildLength=\(evidence.build.utf8.count) issue=\(issue ?? "none")")
            }
            return (true,false,false,false)
        }
        recordStartupGPUCompletionLocked(receipt,scene:scene)
        if var pair=startupPresentationPending[receipt.id],pair.receipt==receipt{
            pair.scene=scene;startupPresentationPending[receipt.id]=pair
            _=matchStartupPresentationLocked(receipt)
        }
        // Out-of-order completions may retire their own leases but never
        // replace a newer proof record.
        if lastSceneReceipt.map({receipt.id>$0}) ?? true {
            lastSceneEvidence=evidence;lastSceneReceipt=receipt.id;qualifiedAt=now
        }
        let newEpoch=renderProofEpoch != epoch
        if newEpoch {
            renderProofEpoch=epoch
            append("scope","qualifying scene \(scene) epoch \(epoch) receipt \(receipt.id) tick \(evidence.tick)")
        }
        if firstFrameMS==nil {
            firstFrameMS=elapsed();phase = .firstFrame
            append("firstFrame","scene=\(scene) massing=\(evidence.encodedMassing) static=\(evidence.encodedStatic) terrain=\(evidence.encodedTerrain)")
            return (true,true,true,newEpoch)
        }
        if phase == .firstFrame {phase = .running;append("phase","running")}
        return (true,false,true,newEpoch)
    }
    // Called from a separate monotonic timer; do not free Metal leases or
    // attempt recovery when a GPU command has not actually completed.
    func checkGPUStall(now:Double)->Bool {
        lock.lock();defer{lock.unlock()}
        return checkGPUStallLocked(now:now)
    }
    private func checkGPUStallLocked(now:Double)->Bool{
        guard retirementEpoch==nil,now.isFinite,!surfacePaused,phase != .suspended,phase != .failed,
              let oldest=outstandingSince.min(by:{a,b in a.value==b.value ? a.key<b.key:a.value<b.value}),
              now-oldest.value>=gpuStallSeconds else{return false}
        phase = .failed
        append("phase","failed GPU receipt=\(oldest.key) no completion for 15 active seconds; outstanding=\(outstanding.count)")
        return true
    }
    @discardableResult func scopedFailure(_ detail:String,epoch value:UInt64)->Bool {
        lock.lock();defer{lock.unlock()}
        guard retirementEpoch==nil,value==epoch,!surfacePaused,phase != .suspended,phase != .failed else{return false}
        phase = .failed;append("phase","failed "+detail);return true
    }
    private func elapsed()->Int {Int(max(0,ProcessInfo.processInfo.systemUptime-start)*1000)}
    private func append(_ kind:String,_ detail:String) {
        if events.count==capacity {events.removeFirst();dropped+=1}
        sequence &+= 1
        let row=Event(elapsedMS:elapsed(),kind:String(decoding:kind.utf8.prefix(40),as:UTF8.self),detail:String(decoding:detail.utf8.prefix(320),as:UTF8.self),sequence:sequence,epoch:epoch)
        events.append(row)
        let fault=kind=="phase" && detail.hasPrefix("failed")
        if fault && firstFault==nil{firstFault=row}
        if fault || ["phase","scope","restore","launch","startupPresented","presentationGap","presentationRecovered","gpuSelfTest","screenSelfTest","hdrSelfTest","shadowSelfTest"].contains(kind){
            if critical.count==128{critical.removeFirst();droppedCritical &+= 1}
            critical.append(row)
        }else{
            if normal.count==1024{normal.removeFirst();droppedNormal &+= 1}
            normal.append(row)
        }
    }
    func transition(_ next:Phase,detail:String="") {
        lock.lock();defer{lock.unlock()}
        guard retirementEpoch==nil,phase != .failed, phase != next else{return}
        // A late GPU completion must never revive a failed or suspended session.
        if next == .suspended {beforeSuspend=phase;epoch &+= 1;startupPresentationPending.removeAll();if simulationExpected{pendingFreezeEpoch=epoch}}
        else if phase == .suspended && next != .failed {return}
        phase=next;append("phase",next.rawValue+" "+detail)
    }
    func resume() {
        lock.lock();defer{lock.unlock()}
        guard retirementEpoch==nil,phase == .suspended else{return}
        epoch &+= 1;startupPresentationPending.removeAll();rebaseGPUTimeoutLocked(now:ProcessInfo.processInfo.systemUptime)
        phase=beforeSuspend;append("phase","resume "+phase.rawValue)
    }
    func record(_ kind:String,_ detail:String) {
        lock.lock();defer{lock.unlock()};append(kind,detail)
    }
    struct RenderPassSample {
        let shadowCPUms,sceneCPUms,compositeCPUms,gpuCommandMS:Double
        let shadowConsidered,shadowCulled,shadowDraws,shadowTriangles,shadowMass:Int
        let meshDraws,meshPipelineChanges,meshFrustumCulled,meshFrustumTriangles:Int
        let meshCullEnabled,visualFault,massingContinuity:Bool
        let actorRejected:V15ActorRejectionKind?
    }
    func recordRenderPass(_ sample:RenderPassSample,receipt:GPUReceipt) {
        lock.lock();defer{lock.unlock()}
        guard receipt.epoch==epoch,retirementEpoch==nil,pendingFreezeEpoch==nil,
              !surfacePaused,phase != .failed,phase != .suspended else{return}
        let locale=Locale(identifier:"en_US_POSIX")
        func time(_ value:Double)->String {
            value.isFinite && value>=0 ? String(format:"%.6g",locale:locale,value):"unavailable"
        }
        let frame="receipt=\(receipt.id)"
        // Separate timings from draw counts so the bounded journal detail
        // retains both. The lock prevents lifecycle rotation between them.
        append("v15RenderPass",frame+" gpuCommandMS=\(time(sample.gpuCommandMS)) shadowCPUms=\(time(sample.shadowCPUms)) sceneCPUms=\(time(sample.sceneCPUms)) compositeCPUms=\(time(sample.compositeCPUms)) actorRejected=\(sample.actorRejected?.rawValue ?? "none") visualFault=\(sample.visualFault) massingContinuity=\(sample.massingContinuity)")
        append("v15RenderCulling",frame+" meshCullEnabled=\(sample.meshCullEnabled) shadowConsidered=\(sample.shadowConsidered) shadowCulled=\(sample.shadowCulled) shadowDraws=\(sample.shadowDraws) shadowTriangles=\(sample.shadowTriangles) shadowMass=\(sample.shadowMass)")
        append("v15RenderMesh",frame+" meshDraws=\(sample.meshDraws) meshPipelineChanges=\(sample.meshPipelineChanges) meshFrustumCulled=\(sample.meshFrustumCulled) meshFrustumTriangles=\(sample.meshFrustumTriangles)")
    }
    @discardableResult func completed(massing:Int,triangles:Int,issue:String?,resourcesReady:Bool=true,diagnosticTerrain:Int?=nil,scope:UInt64?=nil)->Bool {
        lock.lock();defer{lock.unlock()}
        guard phase != .failed && phase != .suspended,retirementEpoch==nil,pendingFreezeEpoch==nil,!surfacePaused,scope.map({$0==epoch}) ?? true else{return false}
        frames+=1
        let qualifying=diagnosticTerrain.map{$0>1806} ?? (resourcesReady && massing>100 && triangles>100)
        guard issue==nil,qualifying else{return false}
        if renderProofEpoch != epoch {renderProofEpoch=epoch;append("scope","qualifying GPU frame epoch \(epoch)")}
        if firstFrameMS==nil {
            firstFrameMS=elapsed();phase = .firstFrame
            append("firstFrame",diagnosticTerrain.map{"diagnostic terrain=\($0)"} ?? "massing=\(massing) static=\(triangles)")
            return true
        }
        if phase == .firstFrame {phase = .running;append("phase","running")}
        return false
    }
    // Legacy draw-driven world uses its original geometry qualification,
    // but consumes the exact GPU receipt and pairs an actual drawable
    // observation atomically, as the candidate renderer already does.
    // Diagnostic terrain captures are not ordinary startup display proof.
    func completeLegacyScene(_ receipt:GPUReceipt,massing:Int,triangles:Int,issue:String?,
        resourcesReady:Bool,diagnosticTerrain:Int?=nil,now:Double=ProcessInfo.processInfo.systemUptime)->(accepted:Bool,first:Bool){
        lock.lock();defer{lock.unlock()}
        guard outstanding[receipt.id]==receipt else{return (false,false)}
        outstanding.removeValue(forKey:receipt.id);outstandingSince.removeValue(forKey:receipt.id)
        guard receipt.epoch==epoch,retirementEpoch==nil,pendingFreezeEpoch==nil,
              !surfacePaused,phase != .suspended,phase != .failed else{
            startupPresentationPending.removeValue(forKey:receipt.id);staleCallbacks &+= 1
            return (false,false)
        }
        noteRenderCompletionLocked(now:now)
        notePresentationCompletionLocked(receipt,success:true,now:now)
        frames+=1
        let qualifying=diagnosticTerrain.map{$0>1806} ?? (resourcesReady && massing>100 && triangles>100)
        guard issue==nil,qualifying else{
            startupPresentationPending.removeValue(forKey:receipt.id);return (true,false)
        }
        if diagnosticTerrain==nil {
            recordStartupGPUCompletionLocked(receipt,scene:"urban")
            if var pair=startupPresentationPending[receipt.id],pair.receipt==receipt{
                pair.scene="urban";startupPresentationPending[receipt.id]=pair
                _=matchStartupPresentationLocked(receipt)
            }
        }else{startupPresentationPending.removeValue(forKey:receipt.id)}
        if renderProofEpoch != epoch{renderProofEpoch=epoch;append("scope","qualifying GPU frame epoch \(epoch)")}
        if firstFrameMS==nil{
            firstFrameMS=elapsed();phase = .firstFrame
            append("firstFrame",diagnosticTerrain.map{"diagnostic terrain=\($0)"} ?? "massing=\(massing) static=\(triangles)")
            return (true,true)
        }
        if phase == .firstFrame{phase = .running;append("phase","running")}
        return (true,false)
    }
    private func recordStartupGPUCompletionLocked(_ receipt:GPUReceipt,scene:String) {
        guard startupGPUCompletion==nil else{return}
        startupGPUCompletion = .init(epoch:receipt.epoch,receipt:receipt.id,
                                     elapsedMS:Double(elapsed()),scene:scene)
    }
    // Atomic with GPU completion; a deadline racing a valid first frame
    // cannot turn that successfully started session into a failure.
    @discardableResult func expireStartup()->Bool {
        lock.lock();defer{lock.unlock()}
        guard retirementEpoch==nil,firstFrameMS==nil,phase != .failed,phase != .suspended else{return false}
        phase = .failed
        append("phase","failed startup deadline; no qualifying frame")
        return true
    }
    func currentPhase()->Phase {lock.lock();defer{lock.unlock()};return phase}
    func snapshot()->Snapshot {
        lock.lock();defer{lock.unlock()}
        return Snapshot(schema:1,session:session,phase:phase,firstFrameMS:firstFrameMS,frames:frames,dropped:dropped,events:events)
    }
}

/// Bounded exact-receipt health channel. No Metal dependency so callback
/// ordering, capacity, missing observations and monotonic clocks can be
/// exercised by the portable runtime harness. Caller owns serialization.
struct V15PresentationHealth {
    static let capacity=64
    static let gapSeconds=15.0
    static let recentGPUSeconds=2.0
    static let minimumCompletions:UInt64=30
    struct Snapshot:Codable,Equatable{
        let epoch,revision,registered,successfulGPU,observed,rejected,evicted,cancelled:UInt64
        let episodes,recoveries,completedSincePresentation:UInt64
        let pending:Int
        let gapActive:Bool
        let lastPresentedFrame:UInt64?
        let lastPresentationUptime,lastGPUCompletionUptime:Double?
        var valid:Bool{
            successfulGPU<=registered && observed<=registered && evicted<=registered &&
            cancelled<=registered && recoveries<=episodes &&
            completedSincePresentation<=successfulGPU &&
            pending>=0 && pending<=V15PresentationHealth.capacity &&
            (gapActive ? episodes>recoveries:episodes==recoveries) &&
            (lastPresentedFrame != nil)==(observed>0) &&
            (lastPresentationUptime != nil)==(observed>0) &&
            (lastGPUCompletionUptime != nil)==(successfulGPU>0) &&
            [lastPresentationUptime,lastGPUCompletionUptime].compactMap{$0}.allSatisfy{$0.isFinite && $0>=0}
        }
        func dominates(_ old:Self)->Bool{
            epoch==old.epoch && revision>=old.revision && registered>=old.registered &&
            successfulGPU>=old.successfulGPU && observed>=old.observed && rejected>=old.rejected &&
            evicted>=old.evicted && cancelled>=old.cancelled && episodes>=old.episodes && recoveries>=old.recoveries
        }
    }
    private struct Registration{
        let at:Double
        var completed=false
        var presented=false
    }
    let epoch:UInt64
    private var pending:[UInt64:Registration]=[:]
    private var highFrame:UInt64=0
    private var revision:UInt64=0
    private var registered:UInt64=0,successfulGPU:UInt64=0,observed:UInt64=0
    private var rejected:UInt64=0,evicted:UInt64=0,cancelled:UInt64=0
    private var episodes:UInt64=0,recoveries:UInt64=0,completedSincePresentation:UInt64=0
    private var activeSince:Double?
    private var lastPresentedFrame:UInt64?
    private var lastPresentationUptime:Double?
    private var lastGPUCompletionUptime:Double?
    private var gapActive=false
    private var gapStart:Double?
    private var gapCount:UInt64=0
    private var observedAt:Double?
    func secondWindow(now:Double)->Bool{
        guard let start=gapStart,now-start>=Self.gapSeconds else{return false}
        return successfulGPU>=gapCount && successfulGPU-gapCount>=Self.minimumCompletions
    }
    init(epoch:UInt64){self.epoch=epoch}
    private mutating func changed(){revision &+= 1}
    var snapshot:Snapshot{
        .init(epoch:epoch,revision:revision,registered:registered,successfulGPU:successfulGPU,
            observed:observed,rejected:rejected,evicted:evicted,cancelled:cancelled,
            episodes:episodes,recoveries:recoveries,completedSincePresentation:completedSincePresentation,
            pending:pending.count,gapActive:gapActive,lastPresentedFrame:lastPresentedFrame,
            lastPresentationUptime:lastPresentationUptime,lastGPUCompletionUptime:lastGPUCompletionUptime)
    }
    @discardableResult mutating func register(frame:UInt64,now:Double)->Bool{
        guard frame>highFrame,now.isFinite,now>=0 else{return false}
        if pending.count>=Self.capacity,let oldest=pending.keys.min(){
            pending.removeValue(forKey:oldest);evicted &+= 1
        }
        highFrame=frame;pending[frame] = .init(at:now);registered &+= 1;changed()
        return true
    }
    // GPU completion only affects the GPU-side count. Cancellations and
    // failures remove ownership; they cannot count as actual presentation.
    mutating func complete(frame:UInt64,success:Bool,now:Double){
        guard var row=pending[frame],!row.completed,now.isFinite,now>=row.at else{return}
        guard success else{
            pending.removeValue(forKey:frame);cancelled &+= 1;changed();return
        }
        row.completed=true;successfulGPU &+= 1
        lastGPUCompletionUptime=max(lastGPUCompletionUptime ?? now,now)
        if frame>(lastPresentedFrame ?? 0){completedSincePresentation &+= 1}
        if row.presented{pending.removeValue(forKey:frame)}else{pending[frame]=row}
        changed()
    }
    @discardableResult mutating func observe(frame:UInt64,time:Double,now:Double)->(accepted:Bool,recovered:Bool){
        guard var row=pending[frame],!row.presented,
              time.isFinite,now.isFinite,time>0,now>=row.at,
              time>=row.at-0.05,time<=now+0.05,
              frame>(lastPresentedFrame ?? 0),
              time>(lastPresentationUptime ?? 0) else{
            rejected &+= 1;changed()
            return (false,false)
        }
        row.presented=true;observed &+= 1
        lastPresentedFrame=frame;lastPresentationUptime=time;observedAt=now;gapStart=nil
        completedSincePresentation=0
        if row.completed{pending.removeValue(forKey:frame)}else{pending[frame]=row}
        // A delayed old display timestamp is not a fresh recovery.
        let recovered=gapActive && now-time<=Self.recentGPUSeconds
        if recovered{gapActive=false;recoveries &+= 1}
        changed()
        return (true,recovered)
    }
    @discardableResult mutating func check(now:Double)->Bool{
        guard now.isFinite,now>=0,registered>0 else{return false}
        if activeSince==nil{activeSince=now}
        guard gapStart==nil,completedSincePresentation>=Self.minimumCompletions,
              let activeSince,let gpu=lastGPUCompletionUptime,now>=gpu,
              now-gpu<=Self.recentGPUSeconds,
              now-max(activeSince,lastPresentationUptime ?? activeSince)>=Self.gapSeconds else{return false}
        if let observedAt,now-observedAt<Self.gapSeconds{return false}
        gapStart=now;gapCount=successfulGPU
        guard !gapActive else{return false}
        gapActive=true;episodes &+= 1;changed();return true
    }
}

/// Main-owner handoff for immutable compiler results. The renderer's
/// ticket still fences worker generations. Paused surfaces retain one
/// result; terminal owners discard it and never publish a new delegate.
enum V15StartupPublicationState{case publish,deferUntilActive,discard}
/// Cancellation is checked between compiler operations. A terminal journal
/// stops further work even when the main owner has not handled the failure.
final class V15StartupWorkTicket {
    private struct Cancelled:LocalizedError {
        var errorDescription:String?{"Cancelled Metal startup"}
    }
    private let lock=NSLock()
    private var cancelled=false
    private let journal:V8RuntimeJournal
    init(journal:V8RuntimeJournal){self.journal=journal}
    func cancel(){lock.lock();cancelled=true;lock.unlock()}
    func check()throws{
        lock.lock();let invalid=cancelled;lock.unlock()
        guard !invalid,journal.startupPublicationState() != .discard else{throw Cancelled()}
    }
}
struct V15StartupPublication<Value>{
    private var pending:Value?
    var hasPending:Bool{pending != nil}
    @discardableResult mutating func offer(_ value:Value)->Bool{
        guard pending==nil else{return false}
        pending=value;return true
    }
    mutating func take(_ state:V15StartupPublicationState)->Value?{
        switch state{
        case .deferUntilActive:return nil
        case .discard:pending=nil;return nil
        case .publish:
            let value=pending;pending=nil;return value
        }
    }
    mutating func cancel(){pending=nil}
}

/// Only the two explicitly recognized simulation rejection categories
/// may be separated from visual proof. Asset load errors, unknown actor
/// errors, collision failures and Metal failures remain fail-closed.
enum V15ActorRejectionKind:String,Equatable{
    case obstacles,crossing
    init?(issue:String){
        if issue.hasPrefix("Traffic snapshot rejected: obstacles count="){self = .obstacles}
        else if issue.hasPrefix("Traffic snapshot rejected: active crossing conflict tick="){self = .crossing}
        else{return nil}
    }
}
struct V15FrameFaultDomains{
    let visualIssue:String?
    let actorIssue:String?
    let recoverableActor:V15ActorRejectionKind?
    init(visual:[String?],actor:String?){
        actorIssue=actor
        recoverableActor=actor.flatMap{V15ActorRejectionKind(issue:$0)}
        visualIssue=visual.compactMap{$0}.first ?? (recoverableActor==nil ? actor:nil)
    }
    var fullIssue:String?{visualIssue ?? actorIssue}
    // Render receipts certify geometry only. This must never be used as
    // an interaction, save, traffic progression or benchmark promotion gate.
    var allowsSimulationDependentEvidence:Bool{fullIssue==nil}
}
/// Bounded session-lifetime counters independent of the rolling journal.
struct V15ActorRejectionLedger{
    private(set) var obstacleTicks:UInt64=0
    private(set) var crossingTicks:UInt64=0
    private(set) var consecutive:UInt64=0
    private(set) var longest:UInt64=0
    private(set) var recoveries:UInt64=0
    private(set) var firstKind:V15ActorRejectionKind?
    private(set) var firstTrafficTick:UInt64?
    private(set) var currentKind:V15ActorRejectionKind?
    private(set) var lastRecoveredLength:UInt64=0
    mutating func reject(_ kind:V15ActorRejectionKind,trafficTick:UInt64){
        if firstKind==nil{firstKind=kind;firstTrafficTick=trafficTick}
        switch kind{
        case .obstacles:obstacleTicks &+= 1
        case .crossing:crossingTicks &+= 1
        }
        consecutive &+= 1
        longest=max(longest,consecutive)
        currentKind=kind
    }
    @discardableResult mutating func accept()->Bool{
        guard consecutive>0 else{return false}
        lastRecoveredLength=consecutive
        recoveries &+= 1;consecutive=0;currentKind=nil
        return true
    }
    // Attempted fixed quanta, not wall-clock stall time; excludes pauses.
    var consecutiveAttemptSeconds:Double{Double(consecutive)*V15ActorQuantumClock.quantum}
}
/// Actor time is committed only when the pedestrian/traffic owner accepts
/// a complete 100 ms quantum. A save never includes an unexecuted fraction.
struct V15ActorQuantumClock{
    static let quantum=0.1
    private(set) var committed=0.0
    private(set) var fraction=0.0
    private(set) var awaitingResult=false
    private var held=true
    var presentationFraction:Double{held ? 1:max(0,min(1,fraction/Self.quantum))}
    mutating func offer(_ dt:Double)->Bool{
        guard !awaitingResult,dt.isFinite,dt>0 else{return false}
        fraction+=min(dt,Self.quantum)
        guard fraction>=Self.quantum-1e-10 else{return false}
        fraction=max(0,fraction-Self.quantum)
        awaitingResult=true
        return true
    }
    @discardableResult mutating func resolve(accepted:Bool)->Bool{
        guard awaitingResult else{return false}
        awaitingResult=false
        if accepted{committed+=Self.quantum;held=false}
        else{fraction=0;held=true}
        return true
    }
    mutating func resetFraction(){
        fraction=0;awaitingResult=false;held=true
    }
    @discardableResult mutating func restore(_ elapsed:Double)->Bool{
        guard elapsed.isFinite,(0...31_622_400).contains(elapsed) else{return false}
        // Preserve valid legacy checkpoint elapsed exactly; do not rewrite
        // historical saves or derive time from an unrelated traffic counter.
        committed=elapsed;resetFraction();return true
    }
}

// Time spent in background or large timer gaps cannot consume the deadline.
// The timeout is a recoverable diagnostic gate, not evidence of rendering.
struct V8StartupWatchdog {
    private var elapsed:Double=0
    private var previous:Double?
    mutating func sample(now:Double,active:Bool,ready:Bool)->Bool {
        guard now.isFinite else{return false}
        if ready {previous=nil;elapsed=0;return false}
        guard active else{previous=nil;return false}
        if let previous {elapsed += min(2,max(0,now-previous))}
        previous=now
        return elapsed>=60
    }
}

/// Bounded asynchronous diagnostics archive. One latest snapshot per session,
/// at most five files. Legacy observer storage is intentionally unchanged.
/// Retain a bounded set of actual lifecycle snapshots alongside the
/// backward-compatible latest-session JSON. Never enumerate save roots.
enum V15DiagnosticSegments {
    static let sessionLimit=5
    static let segmentLimit=4
    static let byteLimit=2*1024*1024
    typealias Snapshot=V8RuntimeJournal.Diagnostics
    struct Identity:Equatable,Hashable{
        let session:String
        let epoch:UInt64
    }
    static func identity(_ snapshot:Snapshot)->Identity{
        .init(session:snapshot.session,epoch:snapshot.epoch)
    }
    static func sequence(_ snapshot:Snapshot)->UInt64{
        max(snapshot.normal.last?.sequence ?? 0,snapshot.critical.last?.sequence ?? 0,snapshot.firstFault?.sequence ?? 0)
    }
    static func newer(_ next:Snapshot,than old:Snapshot)->Bool{
        next.session==old.session &&
        (next.epoch>old.epoch || (next.epoch==old.epoch && sequence(next)>=sequence(old)))
    }
    private static func compatibleSource(_ a:Snapshot,_ b:Snapshot)->Bool{
        a.sourceCommit==nil || b.sourceCommit==nil || a.sourceCommit==b.sourceCommit
    }
    /// Keep event ordering independent of the exact-epoch frame summary.
    static func merge(_ next:Snapshot,with old:Snapshot)->Snapshot {
        guard identity(next)==identity(old) else{return next}
        guard compatibleSource(next,old) else{return old}
        var selected=newer(next,than:old) ? next:old
        selected.sourceCommit=old.sourceCommit ?? next.sourceCommit
        selected.startupPresentation=old.startupPresentation ?? next.startupPresentation
        selected.startupGPUCompletion=old.startupGPUCompletion ?? next.startupGPUCompletion
        let prior=old.frameEvidence.flatMap{$0.epoch==old.epoch ? $0:nil}
        let incoming=next.frameEvidence.flatMap{$0.epoch==next.epoch ? $0:nil}
        if let incoming,prior.map({incoming.dominates($0)}) ?? true{
            selected.frameEvidence=incoming
        }else{
            selected.frameEvidence=prior
        }
        let priorHealth=old.presentationHealth.flatMap{$0.epoch==old.epoch && $0.valid ? $0:nil}
        let incomingHealth=next.presentationHealth.flatMap{$0.epoch==next.epoch && $0.valid ? $0:nil}
        if let incomingHealth,priorHealth.map({incomingHealth.dominates($0)}) ?? true{
            selected.presentationHealth=incomingHealth
        }else{selected.presentationHealth=priorHealth}
        return selected
    }
    /// Coalesce only within an epoch; retain the latest four epochs per
    /// session. Bounded backlog independent of disk speed.
    static func enqueue(_ snapshot:Snapshot,into pending:inout [Snapshot]){
        guard UUID(uuidString:snapshot.session) != nil,
              snapshot.sourceCommit.map(V8RuntimeJournal.validSourceCommit) ?? true,
              !pending.contains(where:{$0.session==snapshot.session && !compatibleSource($0,snapshot)}),
              snapshot.frameEvidence.map({$0.epoch==snapshot.epoch}) ?? true,
              snapshot.presentationHealth.map({$0.epoch==snapshot.epoch && $0.valid}) ?? true else{return}
        if let index=pending.firstIndex(where:{identity($0)==identity(snapshot)}){
            pending[index]=merge(snapshot,with:pending[index])
        }else{pending.append(snapshot)}
        let sessions=Array(Set(pending.map(\.session)))
        for session in sessions{
            let indices=pending.indices.filter{pending[$0].session==session}
            if indices.count>segmentLimit{
                let ordered=indices.sorted{pending[$0].epoch<pending[$1].epoch}
                for index in ordered.dropLast(segmentLimit).sorted(by:>){pending.remove(at:index)}
            }
        }
        while pending.count>sessionLimit*segmentLimit{pending.removeFirst()}
    }
    private static func regular(_ url:URL)->Bool{
        guard let info=try? url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey]) else{return false}
        return info.isRegularFile==true && info.isSymbolicLink != true
    }
    private static func read(_ url:URL)throws->Snapshot?{
        try readWithBytes(url)?.snapshot
    }
    private static func readWithBytes(_ url:URL)throws->(snapshot:Snapshot,bytes:Data)?{
        guard pathExists(url) else{return nil}
        guard regular(url),let size=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize,size<=byteLimit else{
            throw CocoaError(.fileReadCorruptFile)
        }
        let data=try Data(contentsOf:url)
        guard data.count<=byteLimit else{throw CocoaError(.fileReadCorruptFile)}
        let snapshot=try JSONDecoder().decode(Snapshot.self,from:data)
        guard snapshot.sourceCommit.map(V8RuntimeJournal.validSourceCommit) ?? true,
              snapshot.frameEvidence.map({$0.epoch==snapshot.epoch}) ?? true,
              snapshot.presentationHealth.map({$0.epoch==snapshot.epoch && $0.valid}) ?? true else{throw CocoaError(.fileReadCorruptFile)}
        return (snapshot,data)
    }
    private static func parseSegment(_ url:URL)->Identity?{
        let name=url.lastPathComponent
        let fields=name.split(separator:".")
        guard fields.count==4,fields[2]=="segment",fields[3]=="json",
              UUID(uuidString:String(fields[0])) != nil,let epoch=UInt64(fields[1]) else{return nil}
        return .init(session:String(fields[0]),epoch:epoch)
    }
    private static func store(_ value:Snapshot,to url:URL)throws{
        let data=try JSONEncoder().encode(value)
        guard data.count<=byteLimit else{throw CocoaError(.fileWriteOutOfSpace)}
        try data.write(to:url,options:.atomic)
    }
    private static func pathExists(_ url:URL)->Bool{
        FileManager.default.fileExists(atPath:url.path) ||
            (try? FileManager.default.destinationOfSymbolicLink(atPath:url.path)) != nil
    }
    private static func restoreCopy(_ value:Snapshot,to url:URL,date:Date)throws{
        try store(value,to:url)
        // Repairing an old session must not make it appear to be the
        // newest session and evict newer real recordings.
        try FileManager.default.setAttributes([.modificationDate:date],ofItemAtPath:url.path)
    }
    private static func latestSession(_ url:URL)->String?{
        let name=url.deletingPathExtension().lastPathComponent
        return url.pathExtension=="json" && UUID(uuidString:name) != nil ? name:nil
    }
    private static func modified(_ url:URL)->Date{
        (try? url.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    }
    struct RecoveryReport:Codable,Equatable{
        var sessions=0
        var validFiles=0
        var corruptFiles=0
        var rebuiltLatest=0
        var rebuiltSegments=0
        var reconciledCopies=0
        var conflictingSourceSessions:Int?=nil
    }
    /// Run once on the archive worker before the new session is written.
    /// A crash after the segment rename but before the latest projection
    /// is not an empty session. An invalid file is never used as proof
    /// or silently overwritten; the other valid copy remains readable.
    static func recover(folder:URL,preserving:String)throws->RecoveryReport{
        let fm=FileManager.default
        var report=RecoveryReport()
        guard fm.fileExists(atPath:folder.path) else{return report}
        try prune(folder:folder,preserving:preserving)
        let files=try fm.contentsOfDirectory(at:folder,includingPropertiesForKeys:[.isRegularFileKey,.isSymbolicLinkKey])
        var sessions=[String:[URL]]()
        for url in files where regular(url){
            if let id=parseSegment(url){sessions[id.session,default:[]].append(url)}
            else if let session=latestSession(url){sessions[session,default:[]].append(url)}
        }
        report.sessions=sessions.count
        for (session,urls) in sessions.sorted(by:{$0.key<$1.key}){
            var epochs=[UInt64:Snapshot]()
            var validLatest:Snapshot?
            var validSegments=[UInt64:Snapshot]()
            var builds=Set<String>()
            for url in urls.sorted(by:{$0.lastPathComponent<$1.lastPathComponent}){
                do{
                    guard let value=try read(url),value.session==session,
                          parseSegment(url).map({$0.epoch==value.epoch}) ?? true
                    else{throw CocoaError(.fileReadCorruptFile)}
                    report.validFiles+=1
                    if let source=value.sourceCommit{builds.insert(source)}
                    if let id=parseSegment(url){validSegments[id.epoch]=value}
                    else{validLatest=value}
                    if let prior=epochs[value.epoch]{epochs[value.epoch]=merge(value,with:prior)}
                    else{epochs[value.epoch]=value}
                }catch{report.corruptFiles+=1}
            }
            if builds.count>1 {
                report.conflictingSourceSessions=(report.conflictingSourceSessions ?? 0)+1
                continue
            }
            guard let newest=epochs.keys.max(),let value=epochs[newest] else{continue}
            let latest=folder.appendingPathComponent(session+".json")
            let historicalDate=urls.map(modified).max() ?? .distantPast
            if !pathExists(latest){
                try restoreCopy(value,to:latest,date:historicalDate);report.rebuiltLatest+=1
            }else if let old=validLatest,try differs(value,old){
                try restoreCopy(value,to:latest,date:modified(latest));report.reconciledCopies+=1
            }
            // Recreate only an absent latest-epoch segment within the
            // existing retention budget. Do not replace corrupt bytes.
            for epoch in epochs.keys.sorted(by:>).prefix(segmentLimit){
                guard let value=epochs[epoch] else{continue}
                let segment=folder.appendingPathComponent(session+"."+String(epoch)+".segment.json")
                if !pathExists(segment){
                    try restoreCopy(value,to:segment,date:historicalDate);report.rebuiltSegments+=1
                }else if let old=validSegments[epoch],try differs(value,old){
                    try restoreCopy(value,to:segment,date:modified(segment));report.reconciledCopies+=1
                }
            }
        }
        try prune(folder:folder,preserving:preserving)
        return report
    }
    private static func differs(_ a:Snapshot,_ b:Snapshot)throws->Bool{
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
        return try encoder.encode(a) != encoder.encode(b)
    }

    /// Read-only export of retained on-disk copies. The current in-memory
    /// journal is exported separately by the caller. Distinguish a retained
    /// file inventory from complete lifetime recording coverage.
    struct ExportCopy:Codable {
        let session:String
        let epoch:UInt64
        let kind:String
        let sequence:UInt64
        let payloadBytes:Int
        let sourceBytes:Int
        let sourceCRC32:String
        let sequenceCoverage:SequenceCoverage
        let snapshot:Snapshot
    }

    /// CRC-32/ISO-HDLC of the exact source JSON bytes, not a security
    /// signature or a digest of a later re-encoding of the snapshot.
    private static let crcTable:[UInt32]=(0..<256).map{value in
        var crc=UInt32(value)
        for _ in 0..<8{crc=(crc&1)==1 ? (crc>>1)^0xEDB88320:crc>>1}
        return crc
    }
    static func sourceCRC32(_ data:Data)->String{
        var crc=UInt32.max
        for byte in data{crc=(crc>>8)^crcTable[Int((crc^UInt32(byte))&255)]}
        let hex=String(crc^UInt32.max,radix:16)
        return String(repeating:"0",count:8-hex.count)+hex
    }
    struct SequenceCoverage:Codable,Equatable{
        let first,last:UInt64?
        let uniqueNumbered,unnumbered:Int
        let interiorMissing:UInt64
        let duplicateOccurrences:Int
        /// Normal and critical rings share sequence IDs and firstFault may
        /// duplicate a retained event. Count distinct IDs, never count the
        /// duplicated first-fault projection as another event.
        static func measure(_ value:Snapshot)->Self{
            let events=value.normal+value.critical+(value.firstFault.map{[$0]} ?? [])
            let numbers=events.compactMap(\.sequence)
            let unique=Set(numbers)
            let first=unique.min(),last=unique.max()
            let missing:UInt64
            if let first,let last{missing=last-first-UInt64(unique.count-1)}
            else{missing=0}
            return .init(first:first,last:last,uniqueNumbered:unique.count,
                         unnumbered:events.count-numbers.count,interiorMissing:missing,
                         duplicateOccurrences:numbers.count-unique.count)
        }
    }
    struct ExportIssue:Codable {
        let session:String
        let epoch:UInt64?
        let kind:String
        let reason:String
    }
    struct ExportReport:Encodable {
        let schema=1
        let scope="retained archive copies; not complete session history"
        let payloadBudget:Int
        let fileBudget:Int
        var recognizedFiles=0
        var inspectedFiles=0
        var omittedByFileLimit=0
        var omittedByByteLimit=0
        var payloadBytes=0
        var copies:[ExportCopy]=[]
        var issues:[ExportIssue]=[]
        var directoryError:String?
        var complete:Bool{
            directoryError==nil && omittedByFileLimit==0 && omittedByByteLimit==0 && issues.isEmpty &&
                copies.count==recognizedFiles
        }
        enum CodingKeys:String,CodingKey {
            case schema,scope,payloadBudget,fileBudget,recognizedFiles,inspectedFiles,omittedByFileLimit,
                 omittedByByteLimit,payloadBytes,copies,issues,directoryError,complete
        }
        func encode(to encoder:Encoder)throws{
            var c=encoder.container(keyedBy:CodingKeys.self)
            try c.encode(schema,forKey:.schema);try c.encode(scope,forKey:.scope)
            try c.encode(payloadBudget,forKey:.payloadBudget);try c.encode(fileBudget,forKey:.fileBudget)
            try c.encode(recognizedFiles,forKey:.recognizedFiles);try c.encode(inspectedFiles,forKey:.inspectedFiles)
            try c.encode(omittedByFileLimit,forKey:.omittedByFileLimit);try c.encode(omittedByByteLimit,forKey:.omittedByByteLimit)
            try c.encode(payloadBytes,forKey:.payloadBytes);try c.encode(copies,forKey:.copies)
            try c.encode(issues,forKey:.issues);try c.encodeIfPresent(directoryError,forKey:.directoryError)
            try c.encode(complete,forKey:.complete)
        }
    }
    static let exportPayloadLimit=8*1024*1024
    static let exportFileLimit=sessionLimit*(segmentLimit+1)
    /// Must run on the archive's serial worker. No pruning, repairing or
    /// copying unknown directory contents as part of a user export.
    static func exportRetained(folder:URL,currentSession:String,
                               payloadLimit:Int=exportPayloadLimit)->ExportReport{
        struct Candidate{
            let url:URL
            let session:String
            let epoch:UInt64?
            let kind:String
            let date:Date
        }
        let limit=max(0,min(payloadLimit,exportPayloadLimit))
        var report=ExportReport(payloadBudget:limit,fileBudget:exportFileLimit)
        guard pathExists(folder) else{return report}
        // A substituted directory must not redirect archive reads to an
        // unrelated save location.
        guard let info=try? folder.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey]),
              info.isDirectory==true,info.isSymbolicLink != true else{
            report.directoryError="invalid archive directory";return report
        }
        let files:[URL]
        do{files=try FileManager.default.contentsOfDirectory(at:folder,
              includingPropertiesForKeys:[.isRegularFileKey,.isSymbolicLinkKey,.contentModificationDateKey])}
        catch{report.directoryError="archive directory unavailable";return report}
        let candidates=files.compactMap{url -> Candidate? in
            if let id=parseSegment(url){
                return .init(url:url,session:id.session,epoch:id.epoch,kind:"segment",date:modified(url))
            }
            if let session=latestSession(url){
                return .init(url:url,session:session,epoch:nil,kind:"latest",date:modified(url))
            }
            return nil
        }.sorted{a,b in
            if (a.session==currentSession) != (b.session==currentSession){return a.session==currentSession}
            if a.date != b.date{return a.date>b.date}
            return a.url.lastPathComponent<b.url.lastPathComponent
        }
        report.recognizedFiles=candidates.count
        report.omittedByFileLimit=max(0,candidates.count-exportFileLimit)
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
        for candidate in candidates.prefix(exportFileLimit){
            report.inspectedFiles+=1
            do{
                guard let source=try readWithBytes(candidate.url),source.snapshot.session==candidate.session,
                      candidate.epoch.map({$0==source.snapshot.epoch}) ?? true else{
                    throw CocoaError(.fileReadCorruptFile)
                }
                let value=source.snapshot
                let bytes=try encoder.encode(value).count
                guard bytes<=limit-report.payloadBytes else{
                    report.omittedByByteLimit+=1
                    report.issues.append(.init(session:candidate.session,epoch:value.epoch,kind:candidate.kind,reason:"payload budget"))
                    continue
                }
                report.payloadBytes+=bytes
                report.copies.append(.init(session:value.session,epoch:value.epoch,kind:candidate.kind,
                                           sequence:sequence(value),payloadBytes:bytes,sourceBytes:source.bytes.count,
                                           sourceCRC32:sourceCRC32(source.bytes),sequenceCoverage:.measure(value),snapshot:value))
            }catch{
                report.issues.append(.init(session:candidate.session,epoch:candidate.epoch,kind:candidate.kind,
                                           reason:"invalid, unreadable or mismatched archive copy"))
            }
        }
        return report
    }

    static func write(_ snapshot:Snapshot,folder:URL)throws{
        let fm=FileManager.default
        guard UUID(uuidString:snapshot.session) != nil else{throw CocoaError(.fileWriteInvalidFileName)}
        try fm.createDirectory(at:folder,withIntermediateDirectories:true)
        let latest=folder.appendingPathComponent(snapshot.session+".json")
        let segment=folder.appendingPathComponent(snapshot.session+"."+String(snapshot.epoch)+".segment.json")
        guard snapshot.sourceCommit.map(V8RuntimeJournal.validSourceCommit) ?? true,
              snapshot.frameEvidence.map({$0.epoch==snapshot.epoch}) ?? true,
              snapshot.presentationHealth.map({$0.epoch==snapshot.epoch && $0.valid}) ?? true else{throw CocoaError(.fileReadCorruptFile)}
        // Each file is atomic, not a two-file transaction. Reconcile
        // matching evidence from both copies on the next write.
        var retained=snapshot
        if let old=try read(segment){
            guard identity(old)==identity(snapshot),compatibleSource(old,snapshot) else{throw CocoaError(.fileReadCorruptFile)}
            retained=merge(snapshot,with:old)
        }
        let previous=try read(latest)
        if let previous{
            guard previous.session==snapshot.session,compatibleSource(previous,retained) else{throw CocoaError(.fileReadCorruptFile)}
            if identity(previous)==identity(retained){retained=merge(retained,with:previous)}
        }
        try store(retained,to:segment)
        if let previous{
            if newer(retained,than:previous){try store(retained,to:latest)}
        }else{try store(retained,to:latest)}
        try prune(folder:folder,preserving:snapshot.session)
    }
    static func prune(folder:URL,preserving:String)throws{
        let fm=FileManager.default
        let files=try fm.contentsOfDirectory(at:folder,includingPropertiesForKeys:[.isRegularFileKey,.isSymbolicLinkKey,.contentModificationDateKey])
        var latest=[String:URL]()
        var segments=[String:[(UInt64,URL)]]()
        for url in files where regular(url){
            if let id=parseSegment(url){segments[id.session,default:[]].append((id.epoch,url))}
            else if let session=latestSession(url){latest[session]=url}
        }
        let sessions=Set(latest.keys).union(segments.keys)
        // A stale projection can coexist with a newer segment after an
        // interrupted write. Rank by the most recent surviving copy;
        // otherwise prune can evict the freshest session before recovery.
        let dates:[String:Date]=Dictionary(uniqueKeysWithValues:sessions.map{session in
            let latestDate=latest[session].map(modified) ?? .distantPast
            let segmentDate=segments[session]?.map{modified($0.1)}.max() ?? .distantPast
            return (session,max(latestDate,segmentDate))
        })
        let sorted=sessions.sorted{left,right in
            if left==preserving{return right != preserving}
            if right==preserving{return false}
            let x=dates[left] ?? .distantPast,y=dates[right] ?? .distantPast
            return x==y ? left<right:x>y
        }
        let retained=Set(sorted.prefix(sessionLimit))
        for (session,url) in latest where !retained.contains(session){try fm.removeItem(at:url)}
        for (session,group) in segments{
            let ordered=group.sorted{$0.0>$1.0}
            let expired=retained.contains(session) ? Array(ordered.dropFirst(segmentLimit)) : ordered
            for (_,url) in expired{
                try fm.removeItem(at:url)
            }
        }
    }
}
final class V12DiagnosticArchive {
    static let shared=V12DiagnosticArchive()
    private let lock=NSLock()
    private let queue=DispatchQueue(label:"nyc.native.diagnostics",qos:.utility)
    private var pending:[V8RuntimeJournal.Diagnostics]=[]
    private var scheduled=false
    private var initialRecoveryPending=true
    private var recoveryReport:V15DiagnosticSegments.RecoveryReport?
    private let folder:URL
    private init(){
        folder=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("NYC-Native-Diagnostics",isDirectory:true)
    }
    func submit(_ snapshot:V8RuntimeJournal.Diagnostics){
        lock.lock()
        V15DiagnosticSegments.enqueue(snapshot,into:&pending)
        if scheduled{lock.unlock();return}
        scheduled=true;lock.unlock()
        queue.async{self.drain()}
    }
    private func drain(){
        while true {
            lock.lock()
            guard !pending.isEmpty else{scheduled=false;lock.unlock();return}
            let next=pending.removeFirst();lock.unlock()
            if initialRecoveryPending{
                initialRecoveryPending=false
                do{
                    let report=try V15DiagnosticSegments.recover(folder:folder,preserving:next.session)
                    lock.lock();recoveryReport=report;lock.unlock()
                }catch{
                    lock.lock();storageError=String(("Archive recovery: "+error.localizedDescription).prefix(200));lock.unlock()
                }
            }
            do{try V15DiagnosticSegments.write(next,folder:folder)}
            catch{
                lock.lock();storageError=String(error.localizedDescription.prefix(200));lock.unlock()
            }
        }
    }
    private var storageError:String?
    func error()->String?{lock.lock();defer{lock.unlock()};return storageError}
    func recovery()->V15DiagnosticSegments.RecoveryReport?{lock.lock();defer{lock.unlock()};return recoveryReport}
    /// Serialize the read with recovery and writes; the completion executes on the worker.
    func exportRetained(currentSession:String,completion:@escaping(V15DiagnosticSegments.ExportReport)->Void){
        queue.async{completion(V15DiagnosticSegments.exportRetained(folder:self.folder,currentSession:currentSession))}
    }
}

/// Session-wide accounting of observed resource ownership. GPU leases refer
/// to a subset of Metal allocation, not additional bytes. CPU cache sizes are
/// payload estimates, not RSS. Never add these fields to infer physical RAM.
// PERF10: candidate heavy asset bootstrap jobs share one serial worker.
// Do not put frame-critical chunk reads on this queue.
enum V13AssetLoadQueue {
    static let shared=DispatchQueue(label:"com.zeostudio.nyc.perf10.assets",qos:.userInitiated)
}
// Estimate whole-job declared payload. Binary files include upload copies;
// JSON multiplier is a conservative policy estimate, not measured heap use.
enum V13BootstrapBudget {
    static let cap=256*1024*1024
    enum Fault:Error{case invalidFile,capacity}
    static func estimate(_ files:[(bytes:Int,multiplier:Int)])throws->Int{
        var total=0
        for file in files{
            guard file.bytes>0,(1...4).contains(file.multiplier) else{throw Fault.invalidFile}
            guard file.bytes<=(cap-total)/file.multiplier else{throw Fault.capacity}
            total+=file.bytes*file.multiplier
        }
        guard total>0 else{throw Fault.invalidFile}
        return total
    }
    static func estimate(directory:URL,files:[(String,Int)])throws->Int{
        try estimate(files.map{file in
            let bytes=try directory.appendingPathComponent(file.0).resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
            return (bytes:bytes,multiplier:file.1)
        })
    }
}
// Poll-driven startup job: only one attempt per loader, no sleeping on the
// shared serial worker, no unbounded callback/timer queue. A denied permit is
// retried at most twice per second by the render owner. Actual asset faults
// are terminal, not silently retried. Existing startup watchdog remains active.
// I/O completion and resident-memory retirement are independent milestones.
// A decoded reply awaiting its render consumer is no longer unfinished I/O.
struct V13BootstrapReservation {
    let completed:()->Void
    let release:()->Void
}
final class V13BootstrapLoader<Asset> {
    private let lock=NSLock()
    private var running=false,terminal=false,cancelled=false
    private var nextAttempt:Double=0
    private var reply:(Result<Asset,Error>,(() -> Void)?)?
    private let worker:DispatchQueue
    private let estimate:()->IntResult
    private let admit:((Int)->(() -> Void)?)?
    private let trackedAdmit:((Int)->V13BootstrapReservation?)?
    private let load:()->AssetResult
    private typealias IntResult=Result<Int,Error>
    private typealias AssetResult=Result<Asset,Error>
    init(candidate:Bool,estimate:@escaping()->Result<Int,Error>,admit:((Int)->(() -> Void)?)?,trackedAdmit:((Int)->V13BootstrapReservation?)?=nil,load:@escaping()->Result<Asset,Error>){
        // Both paths load the same large immutable payloads; serialize
        // bootstrap jobs even in legacy mode to bound overlapping heap peaks.
        // The candidate still owns the explicit admission/retirement contract.
        worker=V13AssetLoadQueue.shared
        self.estimate=estimate;self.admit=admit;self.trackedAdmit=trackedAdmit;self.load=load
    }
    private func loadBounded()->AssetResult{
        #if canImport(ObjectiveC)
        return autoreleasepool{self.load()}
        #else
        // Linux Swift regression harness has no Objective-C runtime.
        return self.load()
        #endif
    }
    // Render owner can discard stale jobs without retaining their replies.
    // A running synchronous decoder is allowed to finish, but must release
    // its reservation and can never publish to an obsolete consumer.
    func cancel(){
        lock.lock();cancelled=true;terminal=true
        let finish=reply?.1;reply=nil;lock.unlock()
        finish?()
    }
    deinit{cancel()}
    private var isCancelled:Bool{lock.lock();defer{lock.unlock()};return cancelled}
    func poll(now:Double=ProcessInfo.processInfo.systemUptime,allowStart:Bool=true)->Result<Asset,Error>?{
        lock.lock()
        if let result=reply{reply=nil;lock.unlock();result.1?();return result.0}
        guard allowStart,now.isFinite,!terminal,!running,now>=nextAttempt else{lock.unlock();return nil}
        running=true;lock.unlock()
        worker.async{[weak self] in
            guard let self else{return}
            guard !self.isCancelled else{self.finishCancelled();return}
            if self.trackedAdmit != nil || self.admit != nil{
                switch self.estimate(){
                case .failure(let e):self.complete(.failure(e));return
                case .success(let bytes):
                    let reservation:V13BootstrapReservation?
                    if let tracked=self.trackedAdmit{reservation=tracked(bytes)}
                    else if let release=self.admit?(bytes){reservation=V13BootstrapReservation(completed:{},release:release)}
                    else{reservation=nil}
                    guard let reservation else{
                        self.lock.lock();self.running=false
                        self.nextAttempt=ProcessInfo.processInfo.systemUptime+0.5
                        self.lock.unlock();return
                    }
                    // A completed but unclaimed asset still consumes memory.
                    // Keep its reservation until poll, cancel or destruction.
                    guard !self.isCancelled else{reservation.completed();reservation.release();self.finishCancelled();return}
                    let result=self.loadBounded()
                    reservation.completed()
                    self.complete(result,finish:reservation.release)
                }
            }else if !self.isCancelled{self.complete(self.loadBounded())}
            else{self.finishCancelled()}
        }
        return nil
    }
    private func finishCancelled(){lock.lock();running=false;lock.unlock()}
    private func complete(_ result:Result<Asset,Error>,finish:(()->Void)?=nil){
        lock.lock()
        let discard=cancelled
        if !discard{reply=(result,finish)}
        terminal=true;running=false;lock.unlock()
        if discard{finish?()}
    }
}
/// Single asynchronous candidate slot. Render owner supplies desired key and
/// takes replies; all worker publication and cancellation is serialized.
/// Presence is a cheap discovery gate, not integrity admission. The pinned
/// loaders still check exact index, geometry, texture hashes before use.
struct V14AuthoredVehiclePolicy {
    let available:Set<String>,dynamic:Bool,traffic:Bool,automatic:Bool,lod:Bool
    static let players=["sedan","bicycle","motorcycle","helicopter"]
    static func root(_ mode:String,lod:Int)->(String,String){
        let id=mode=="sedan" ? "family-sedan":mode=="bicycle" ? "city-bicycle":mode=="motorcycle" ? "sport-motorcycle":"light-helicopter"
        if lod==2{return ("V14VehicleLOD2/"+id,id)}
        return (mode=="sedan" ? "V14SedanPilot":"V14MobilityPilot/"+id,id)
    }
    static func inspect(candidate:Bool,args:[String],directory:URL)->Self{
        let off=args.contains("--nyc-v14-disable-authored-vehicles")
        guard candidate,!off else{return .init(available:[],dynamic:false,traffic:false,automatic:false,lod:false)}
        let fixed=args.contains("--nyc-v14-sedan-pilot") || args.contains{ $0.hasPrefix("--nyc-v14-mobility-pilot=") }
        let explicit=args.contains("--nyc-v14-dynamic-vehicles")
        let auto = !fixed && !explicit
        func exists(_ path:String)->Bool{
            let u=directory.appendingPathComponent(path)
            guard let v=try? u.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]) else{return false}
            return v.isRegularFile==true && v.isSymbolicLink != true && (v.fileSize ?? 0)>0
        }
        var ready=Set<String>()
        for mode in players{
            for lod in [1,2]{
                let (folder,id)=root(mode,lod:lod),base=folder+"/geometry/"+id+"/lod"+String(lod)
                if exists(base+".json") && exists(base+".meshbin"){ready.insert(mode+":"+String(lod))}
            }
        }
        for (id,folder) in [("taxi","V14TrafficLOD2/yellow-taxi/geometry/yellow-taxi"),("bus","V14TrafficLOD2/city-bus/geometry/city-bus"),("suv","V14SUVLOD2/suv/geometry/suv")]{
            if exists(folder+"/lod2.json") && exists(folder+"/lod2.meshbin"){ready.insert(id+":2")}
        }
        let hasPlayer=players.contains{ready.contains($0+":1") || ready.contains($0+":2")}
        let hasTraffic=["taxi:2","bus:2","suv:2","sedan:2"].contains{ready.contains($0)}
        return .init(available:ready,dynamic:explicit || (auto && hasPlayer),traffic:args.contains("--nyc-v14-traffic-pilot") || (auto && hasTraffic),automatic:auto,lod:args.contains("--nyc-v14-dynamic-lod") || auto)
    }
    func preferred(mode:String,wanted:Int,firstPerson:Bool,pressure:UInt32)->Int?{
        guard dynamic,Self.players.contains(mode),pressure<2 else{return nil}
        // Do not admit LOD1 at moderate pressure, or simplified cabins.
        if firstPerson{return pressure==0 && available.contains(mode+":1") ? 1:nil}
        if wanted==2 || pressure==1{
            if available.contains(mode+":2"){return 2}
            if pressure==1{return nil}
        }
        // At normal pressure a missing detailed exterior must not make the
        // same family's verified coarse exterior disappear at close range.
        // This does not admit coarse geometry to a cockpit or bypass verification.
        if available.contains(mode+":1"){return 1}
        return available.contains(mode+":2") ? 2:nil
    }
}
/// Reversible eviction policy for optional GPU resources. Render-owner
/// confined. Pressure or an inactive domain resets the cooldown; failure
/// remains a separate terminal state until a new runtime owner starts.
struct V14OptionalResidencyPolicy {
    private(set) var resumeAfter:Double=0
    mutating func suspend(now:Double,cooldown:Double=5){
        guard now.isFinite,now>=0,cooldown.isFinite,cooldown>=0 else{return}
        resumeAfter=max(resumeAfter,now+cooldown)
    }
    func mayLoad(now:Double,active:Bool,pressure:UInt32,inFlight:Bool)->Bool{
        active && pressure==0 && !inFlight && now.isFinite && now>=resumeAfter
    }
}
/// Keep the visible admitted renderer during a normal same-family LOD load.
/// Never carry an exterior across a mode, a cockpit boundary or pressure trim.
enum V14DynamicVehicleContinuity {
    static func retain(displayed:String?,requested:String?,modeChanged:Bool,pressure:UInt32,firstPerson:Bool)->Bool{
        guard !modeChanged,pressure==0,!firstPerson,let displayed,let requested else{return false}
        let a=displayed.split(separator:":",omittingEmptySubsequences:false)
        let b=requested.split(separator:":",omittingEmptySubsequences:false)
        guard a.count==2,b.count==2,!a[0].isEmpty,a[0]==b[0],
              ["1","2"].contains(String(a[1])),["1","2"].contains(String(b[1])) else{return false}
        return true
    }
}
final class V14DynamicAssetSlot<Asset> {
    private let lock=NSLock()
    private var desired:String?,running=false,closed=false,failed=false
    private var generation:UInt64=0
    private var reply:(Result<Asset,Error>,()->Void)?
    private var retryAt:Double=0
    func select(_ key:String?){
        lock.lock()
        guard !closed,desired != key else{lock.unlock();return}
        desired=key;generation &+= 1;failed=false;retryAt=0
        let finish=reply?.1;reply=nil;lock.unlock()
        finish?()
    }
    func failCurrent(){
        lock.lock()
        guard !closed else{lock.unlock();return}
        generation &+= 1;failed=true
        let finish=reply?.1;reply=nil;lock.unlock()
        finish?()
    }
    func close(){
        lock.lock()
        guard !closed else{lock.unlock();return}
        closed=true;desired=nil;generation &+= 1
        let finish=reply?.1;reply=nil;lock.unlock()
        finish?()
    }
    // A ready reply can outlive the external owner until the serial
    // worker releases its capture. Destruction must retire that ticket.
    deinit{close()}
    // Render owner can consume a finished result before attempting any
    // further GPU allocation. Never schedules work on this path.
    func takeReady(key:String)->Result<Asset,Error>?{
        lock.lock()
        guard !closed,desired==key,let ready=reply else{lock.unlock();return nil}
        reply=nil;if case .failure=ready.0{failed=true}
        lock.unlock();ready.1();return ready.0
    }
    /// Reservation is acquired before scheduling and held until the reply is
    /// consumed or discarded; retirement therefore sees queued/running work.
    func poll(key:String,now:Double,mayStart:Bool,admit:()->(()->Void)?,load:@escaping()->Result<Asset,Error>)->Result<Asset,Error>?{
        lock.lock()
        guard !closed,desired==key else{lock.unlock();return nil}
        if let ready=reply{
            reply=nil;if case .failure=ready.0{failed=true}
            lock.unlock();ready.1();return ready.0
        }
        guard mayStart,!failed,!running,now.isFinite,now>=retryAt else{lock.unlock();return nil}
        guard let finish=admit() else{retryAt=now+0.5;lock.unlock();return nil}
        let token=generation;running=true;lock.unlock()
        V13AssetLoadQueue.shared.async{[self] in
            // A mode changed while queued: do not decode a stale model.
            lock.lock()
            let current = !closed && generation==token && desired==key
            if !current{running=false;lock.unlock();finish();return}
            lock.unlock()
            #if canImport(ObjectiveC)
            var result:Result<Asset,Error>?=autoreleasepool{load()}
            #else
            var result:Result<Asset,Error>?=load()
            #endif
            lock.lock()
            running=false
            if !closed && generation==token && desired==key,let value=result{
                reply=(value,finish);lock.unlock()
            }else{
                result=nil;lock.unlock();finish()
            }
        }
        return nil
    }
}
final class V12ResourceAuthority {
    struct Sample:Codable,Equatable {
        let nearCPU,coarseCPU,nearGPU,coarseGPU,hdr,shadow,metalAllocated,headroom,nearBudget,pendingIO:Int
        let epoch:UInt64
        let timestamp:Double
        var valid:Bool{
            timestamp.isFinite && timestamp>=0 &&
            [nearCPU,coarseCPU,nearGPU,coarseGPU,hdr,shadow,metalAllocated,headroom,nearBudget,pendingIO].allSatisfy{$0>=0 && $0<=Int.max/16}
        }
    }
    struct Snapshot:Codable {
        let sample:Sample?
        let leases,leasedBytes,peakLeasedBytes:Int
        let peakMetalAllocated,peakNearCPU:Int
        let rejected,duplicateReleases:UInt64
        let trimRecommended:Bool
        let ioTickets,ioBytes,peakIOBytes,unfinishedIO:Int
        let ioDenied,allocationApproved,allocationDenied:UInt64
        let allocationTickets,allocationReservedBytes,peakAllocationReservedBytes:Int?
        // Selected streamed buffers only; overlap Metal currentAllocatedSize.
        let trackedGPUResidentBytes,trackedGPUInFlightBytes,trackedGPURetiredBytes,peakTrackedGPURetiredBytes:Int?
    }
    struct TrackedGPUResource {
        let object:AnyObject
        let bytes:Int
        var key:ObjectIdentifier{ObjectIdentifier(object)}
    }
    private struct Lease {
        let epoch:UInt64;let bytes:Int
        let tracked:[ObjectIdentifier:TrackedGPUResource]
    }
    private var trackedResident:[ObjectIdentifier:Int]=[:]
    private var peakTrackedRetired=0
    private func trackedInFlightLocked()->[ObjectIdentifier:Int]{
        var result=[ObjectIdentifier:Int]()
        for lease in leases.values{for (key,value) in lease.tracked{result[key]=value.bytes}}
        return result
    }
    private func trackedRetiredLocked(_ inFlight:[ObjectIdentifier:Int])->Int{
        inFlight.reduce(0){$0+(trackedResident[$1.key]==nil ? $1.value:0)}
    }
    /// Exact previous candidate buffers must leave all GPU frame leases before
    /// admitting another candidate, without waiting for unrelated city frames.
    func hasTrackedInFlight(_ keys:Set<ObjectIdentifier>)->Bool{
        lock.lock();defer{lock.unlock()}
        return leases.values.contains{lease in lease.tracked.keys.contains{keys.contains($0)}}
    }
    func updateTrackedGPUResident(_ resources:[TrackedGPUResource]){
        lock.lock();defer{lock.unlock()}
        trackedResident.removeAll(keepingCapacity:true)
        for resource in resources where resource.bytes>0 && resource.bytes<=256*1024*1024{
            trackedResident[resource.key]=resource.bytes
        }
        peakTrackedRetired=max(peakTrackedRetired,trackedRetiredLocked(trackedInFlightLocked()))
    }
    private let lock=NSLock()
    private var sample:Sample?
    private var leases:[UInt64:Lease]=[:]
    private var peakLeasedBytes=0,peakMetalAllocated=0,peakNearCPU=0
    private var rejected:UInt64=0,duplicateReleases:UInt64=0
    private struct IOEntry {let bytes:Int;let admitted:Double;var finished:Bool}
    private var io:[UInt64:IOEntry]=[:]
    private var nextIO:UInt64=0,ioDenied:UInt64=0,allocationApproved:UInt64=0,allocationDenied:UInt64=0
    private var peakIOBytes=0
    private var pendingAllocations:[UInt64:Int]=[:]
    private var nextAllocation:UInt64=0
    private var peakAllocationReservedBytes=0
    private let allocationBudget=256*1024*1024
    private func allocationReservedLocked()->Int{pendingAllocations.values.reduce(0,+)}
    // Bounds declared decoded payload + known read/merge scratch in transit.
    // Allocator overhead and index parsing are not included; not an RSS cap.
    private let ioBudget=64*1024*1024
    private let headroomFloor:UInt64=64*1024*1024
    private func unfinishedIOBytesLocked()->Int{
        io.values.reduce(0){$0+($1.finished ? 0:$1.bytes)}
    }
    private func headroomAllowsLocked(bytes:Int,headroom:UInt64)->Bool{
        // Unknown headroom retains bounded admission; do not invent a reading.
        guard headroom>0 else{return true}
        return headroom>=headroomFloor+UInt64(bytes)+UInt64(unfinishedIOBytesLocked())+UInt64(allocationReservedLocked())
    }
    private var admissionClosed=false
    func closeAdmission(){lock.lock();defer{lock.unlock()};admissionClosed=true}
    func reserveIO(bytes:Int,now:Double=ProcessInfo.processInfo.systemUptime,headroom:UInt64=0)->UInt64?{
        lock.lock();defer{lock.unlock()}
        let used=io.values.reduce(0){$0+$1.bytes}
        guard !admissionClosed,now.isFinite,now>=0,bytes>=0,bytes<=ioBudget-used,io.count<40,nextIO<UInt64.max,
              (bytes==0 || headroomAllowsLocked(bytes:bytes,headroom:headroom)) else{ioDenied &+= 1;return nil}
        nextIO+=1;io[nextIO]=IOEntry(bytes:bytes,admitted:now,finished:false)
        peakIOBytes=max(peakIOBytes,used+bytes);return nextIO
    }
    func finishIO(_ token:UInt64){lock.lock();defer{lock.unlock()};if var entry=io[token]{entry.finished=true;io[token]=entry}}
    func releaseIO(_ token:UInt64){lock.lock();defer{lock.unlock()};io.removeValue(forKey:token)}
    func oldestUnfinishedIO()->Double?{
        lock.lock();defer{lock.unlock()};return io.values.filter{!$0.finished}.map(\.admitted).min()
    }
    // Hold the reservation only while creating Metal resources; afterwards
    // actual residency is tracked by Metal and existing frame-fence leases.
    // The returned completion must run on every success/failure exit.
    func reserveAllocation(bytes:Int,headroom:UInt64)->(() -> Void)?{
        lock.lock();defer{lock.unlock()}
        let used=allocationReservedLocked()
        guard !admissionClosed,bytes>0,bytes<=allocationBudget-used,
              pendingAllocations.count<32,nextAllocation<UInt64.max,
              headroomAllowsLocked(bytes:bytes,headroom:headroom)
        else{allocationDenied &+= 1;return nil}
        nextAllocation+=1
        let ticket=nextAllocation
        pendingAllocations[ticket]=bytes;allocationApproved &+= 1
        peakAllocationReservedBytes=max(peakAllocationReservedBytes,used+bytes)
        return { [self] in finishAllocation(ticket) }
    }
    private func finishAllocation(_ ticket:UInt64){
        lock.lock();defer{lock.unlock()}
        pendingAllocations.removeValue(forKey:ticket)
    }
    // Legacy synchronous allocation preflight: never counts this as allocated RAM.
    // A zero OS headroom reading is unknown, not evidence of exhaustion.
    func authorizeAllocation(bytes:Int,headroom:UInt64)->Bool{
        lock.lock();defer{lock.unlock()}
        let ok = !admissionClosed && bytes>0 && bytes<=allocationBudget-allocationReservedLocked() && headroomAllowsLocked(bytes:bytes,headroom:headroom)
        if ok {allocationApproved &+= 1}else{allocationDenied &+= 1}
        return ok
    }
    @discardableResult func observe(_ value:Sample)->Bool {
        lock.lock();defer{lock.unlock()}
        guard value.valid,sample.map({value.epoch >= $0.epoch && value.timestamp >= $0.timestamp}) ?? true else{rejected &+= 1;return false}
        sample=value;peakMetalAllocated=max(peakMetalAllocated,value.metalAllocated);peakNearCPU=max(peakNearCPU,value.nearCPU)
        return true
    }
    @discardableResult func admit(id:UInt64,epoch:UInt64,bytes:Int,tracked:[TrackedGPUResource]=[])->Bool{
        lock.lock();defer{lock.unlock()}
        guard !admissionClosed,id>0,bytes>0,bytes<=Int.max/16,leases.count<2,leases[id]==nil else{rejected &+= 1;return false}
        var unique=[ObjectIdentifier:TrackedGPUResource]()
        for resource in tracked{
            guard resource.bytes>0,resource.bytes<=256*1024*1024,
                  unique[resource.key].map({$0.bytes==resource.bytes}) ?? true else{rejected &+= 1;return false}
            unique[resource.key]=resource
        }
        leases[id]=Lease(epoch:epoch,bytes:bytes,tracked:unique)
        peakTrackedRetired=max(peakTrackedRetired,trackedRetiredLocked(trackedInFlightLocked()))
        peakLeasedBytes=max(peakLeasedBytes,leases.values.reduce(0){$0+$1.bytes})
        return true
    }
    @discardableResult func release(id:UInt64,epoch:UInt64)->Bool{
        lock.lock();defer{lock.unlock()}
        guard leases[id]?.epoch==epoch else{duplicateReleases &+= 1;return false}
        leases.removeValue(forKey:id);return true
    }
    // A stale render sample must not continuously refresh a trim hold
    // when admission is deferred. Live headroom is sampled separately.
    func shouldTrim(epoch:UInt64,now:Double)->Bool{
        lock.lock();defer{lock.unlock()}
        guard let sample,sample.epoch==epoch,now>=sample.timestamp,now-sample.timestamp<=2.5 else{return false}
        return sample.nearCPU>sample.nearBudget
    }
    func snapshot()->Snapshot{
        lock.lock();defer{lock.unlock()}
        let trackedInFlight=trackedInFlightLocked()
        let trackedRetired=trackedRetiredLocked(trackedInFlight)
        let trim=sample.map{$0.nearCPU>$0.nearBudget || ($0.headroom>0 && $0.headroom<128*1024*1024)} ?? false
        return .init(sample:sample,leases:leases.count,leasedBytes:leases.values.reduce(0){$0+$1.bytes},peakLeasedBytes:peakLeasedBytes,
                     peakMetalAllocated:peakMetalAllocated,peakNearCPU:peakNearCPU,rejected:rejected,duplicateReleases:duplicateReleases,trimRecommended:trim,ioTickets:io.count,ioBytes:io.values.reduce(0){$0+$1.bytes},peakIOBytes:peakIOBytes,unfinishedIO:io.values.filter{!$0.finished}.count,ioDenied:ioDenied,allocationApproved:allocationApproved,allocationDenied:allocationDenied,
                     allocationTickets:pendingAllocations.count,allocationReservedBytes:allocationReservedLocked(),peakAllocationReservedBytes:peakAllocationReservedBytes,
                     trackedGPUResidentBytes:trackedResident.values.reduce(0,+),trackedGPUInFlightBytes:trackedInFlight.values.reduce(0,+),trackedGPURetiredBytes:trackedRetired,peakTrackedGPURetiredBytes:peakTrackedRetired)
    }
}

/// Root-owned policy survives replacement of the SwiftUI session. All calls
/// on main. Active elapsed time never includes suspension or large timer gaps.
final class V12RecoveryBudget {
    private var previous:Double?
    private var activeSeconds=0.0
    private var healthySeconds=0.0
    private var attempts:[Double]=[]
    private var episodeAttempted=false
    func sample(now:Double,active:Bool,healthy:Bool){
        guard now.isFinite,active else{previous=nil;healthySeconds=0;return}
        let delta=previous.map{now-$0} ?? 0
        guard delta>=0,delta<=2 else{previous=now;healthySeconds=0;return}
        previous=now;activeSeconds+=delta
        attempts.removeAll{activeSeconds-$0>=600}
        if healthy {
            healthySeconds+=delta
            if healthySeconds>=60 {episodeAttempted=false}
        }else{healthySeconds=0}
    }
    func claim(active:Bool,eligible:Bool,checkpoint:Bool,headroom:UInt64)->Bool{
        guard active,eligible,checkpoint,headroom>=768*1024*1024,!episodeAttempted,attempts.count<2 else{return false}
        episodeAttempted=true;healthySeconds=0;attempts.append(activeSeconds)
        return true
    }
    var count:Int{attempts.count}
}

/// Release selection is resolved once at process launch. Diagnostic and
/// explicit legacy arguments override both candidate flag and preference.
enum V12RuntimeSelection {
    static let preferenceKey="NYC.V12.Candidate.NextLaunch"
    static func candidate(arguments:[String],preference:Bool,optInAvailable:Bool)->Bool{
        let exclusions=["--nyc-v12-legacy-runtime","--nyc-v9-facade-comparison","--nyc-v11-liberty-capture","--nyc-v8-gpu-test"]
        if exclusions.contains(where:{arguments.contains($0)}){return false}
        return arguments.contains("--nyc-v12-simulation-candidate") || (optInAvailable && preference)
    }
}

/// Session-scoped, opt-in offline device QA recorder. Completed-command
/// distributions are 0.5 ms buckets, 250 ms overflow; no frame-sized data.
/// At most 7200 interval samples. No personal identifiers or route names.
final class V12DeviceTrace {
    struct Histogram:Codable {
        private(set) var bins=Array(repeating:0,count:501)
        private(set) var count=0
        mutating func add(_ ms:Double){
            guard ms.isFinite,ms>=0 else{return}
            let i=Int(min(500,ceil(ms*2)));bins[i]+=1;count+=1
        }
        func percentile(_ p:Double)->Double?{
            guard count>0 else{return nil}
            let rank=max(1,Int(ceil(Double(count)*p)));var sum=0
            for (i,n) in bins.enumerated(){sum+=n;if sum>=rank{return Double(i)/2}}
            return nil
        }
    }
    struct Audio:Codable {
        let epoch:UInt64
        let outputTypes:[String]
        let routeSpatial,headTrackingRequested,engineRunning,wanted,interrupted:Bool
    }
    // Optional additive PERF10 fields: old schema-1 exports remain readable.
    struct MemoryLedger:Codable {
        let allocationTickets,allocationReservedBytes,peakAllocationReservedBytes:Int
        let trackedGPUResidentBytes,trackedGPUInFlightBytes,trackedGPURetiredBytes,peakTrackedGPURetiredBytes:Int
        var valid:Bool{
            let values=[allocationTickets,allocationReservedBytes,peakAllocationReservedBytes,trackedGPUResidentBytes,trackedGPUInFlightBytes,trackedGPURetiredBytes,peakTrackedGPURetiredBytes]
            return values.allSatisfy{$0>=0 && $0<=Int.max/16} &&
                allocationTickets<=32 && allocationReservedBytes<=256*1024*1024 &&
                peakAllocationReservedBytes<=256*1024*1024 &&
                (allocationTickets==0)==(allocationReservedBytes==0) &&
                allocationReservedBytes<=peakAllocationReservedBytes &&
                trackedGPURetiredBytes<=trackedGPUInFlightBytes &&
                trackedGPURetiredBytes<=peakTrackedGPURetiredBytes
        }
        init?(snapshot:V12ResourceAuthority.Snapshot){
            guard let tickets=snapshot.allocationTickets,let reserved=snapshot.allocationReservedBytes,
                let peak=snapshot.peakAllocationReservedBytes,let resident=snapshot.trackedGPUResidentBytes,
                let inFlight=snapshot.trackedGPUInFlightBytes,let retired=snapshot.trackedGPURetiredBytes,
                let retiredPeak=snapshot.peakTrackedGPURetiredBytes else{return nil}
            allocationTickets=tickets;allocationReservedBytes=reserved;peakAllocationReservedBytes=peak
            trackedGPUResidentBytes=resident;trackedGPUInFlightBytes=inFlight;trackedGPURetiredBytes=retired
            peakTrackedGPURetiredBytes=retiredPeak
            guard valid else{return nil}
        }
    }
    struct Tuning:Codable {
        let profile,reason:String
        let requestedFPS,admissions,renderScale,shadowSize:Int
        let deferredFrames,retrySkippedTicks:UInt64
        var valid:Bool{
            ["auto","balanced","performance","endurance","custom"].contains(profile) &&
            ["adaptive","startup","waitingSimulation","interior","thermal","memory","lowPower","profile","profileChange"].contains(reason) &&
            [30,60].contains(requestedFPS) && (2...6).contains(admissions) &&
            [70,85,100].contains(renderScale) && [1024,2048].contains(shadowSize)
        }
    }
    struct Perf10:Codable {
        let targetFPS:Int
        let lowPowerMode:Bool
        let batteryLevel:Double?
        let batteryState:Int?
        let resourceAgeSeconds:Double?
        let resource:V12ResourceAuthority.Sample?
        let leasedBytes,ioBytes,unfinishedIO:Int
        let allocationDenied,ioDenied:UInt64
        var memoryLedger:MemoryLedger?=nil
        var tuning:Tuning?=nil
        var valid:Bool{
            (1...240).contains(targetFPS) &&
            (batteryLevel.map{$0.isFinite && (0...1).contains($0)} ?? true) &&
            (batteryState.map{(1...3).contains($0)} ?? true) &&
            (resourceAgeSeconds.map{$0.isFinite && (0...2.5).contains($0)} ?? true) &&
            (resource == nil) == (resourceAgeSeconds == nil) &&
            (resource?.valid ?? true) && (memoryLedger?.valid ?? true) && (tuning?.valid ?? true) &&
            [leasedBytes,ioBytes,unfinishedIO].allSatisfy{$0>=0 && $0<=Int.max/16}
        }
    }
    struct Interval:Codable {
        let perf10:Perf10?
        let presentation:PresentationWindow?
        let elapsed,duration:Double
        let active,continuous:Bool
        let epoch:UInt64
        let phase,mode:String
        // Additive field: old schema-1 recordings still decode. This is
        // the published scene domain, not independent GPU image proof.
        let sceneDomain:String?
        let tick:UInt64?
        let completed,submitted,backpressure:UInt64
        let completedFPS,cpuP50,cpuP95,cpuP99,gpuP50,gpuP95,gpuP99:Double?
        let cpuCount,gpuCount:Int
        let headroom,footprint:UInt64?
        let metalAllocated,cacheBytes:Int?
        let thermal:Int
        let pressure:UInt32?
        let audio:Audio?
        let travelMeters:[String:Double]
    }
    struct PresentationWindow:Codable {
        var intervalCount=0,longFrames=0,estimatedMissedSlots=0
        var maxIntervalMS:Double?
        var totalIntervalMS:Double=0
        mutating func add(ms:Double,missed:Int){
            intervalCount+=1;totalIntervalMS+=ms
            if ms>100{longFrames+=1}
            estimatedMissedSlots+=missed
            maxIntervalMS=max(maxIntervalMS ?? 0,ms)
        }
    }
    struct Presentation:Codable {
        var registered=0,observed=0,rejected=0,longFrames=0,estimatedMissedSlots=0
        var intervals=Histogram()
        var byTargetFPS:[String:Histogram]?=[:]
        var maxIntervalMS:Double?
    }
    struct Report:Codable {
        let schema:Int
        let recording:Bool
        let samples:[Interval]
        let cpu,gpu:Histogram
        let capacityReached:Bool
        let presentation:Presentation?
    }
    private let lock=NSLock()
    private var recording=false,capacityReached=false
    private var began:Double?,last:Double?,lastActive=false,lastEpoch:UInt64?
    private var intervals=[Interval]()
    private var cpu=Histogram(),gpu=Histogram(),totalCPU=Histogram(),totalGPU=Histogram()
    private var latestAudio:Audio?
    private var motion:(epoch:UInt64,tick:UInt64,mode:String,x:Double,z:Double)?
    private var distances=[String:Double]()
    private var lastPressure:UInt32?
    private var presentation=Presentation()
    private var presentationWindow=PresentationWindow()
    private var presentationGeneration:UInt64=0
    private var presentationActive=false
    private var presentedPrior:(epoch:UInt64,frame:UInt64,time:Double,target:Int)?
    var isRecording:Bool{lock.lock();defer{lock.unlock()};return recording}
    func start(now:Double){
        lock.lock();defer{lock.unlock()}
        guard now.isFinite,!recording else{return}
        recording=true;capacityReached=false;began=now;last=nil;lastActive=false;lastEpoch=nil
        intervals.removeAll(keepingCapacity:true);cpu=Histogram();gpu=Histogram();totalCPU=Histogram();totalGPU=Histogram()
        motion=nil;distances.removeAll();lastPressure=nil
        presentation=Presentation();presentationWindow=PresentationWindow();presentationGeneration &+= 1;presentedPrior=nil;presentationActive=true
    }
    func stop(){lock.lock();defer{lock.unlock()};recording=false;presentationActive=false;presentationGeneration &+= 1;presentedPrior=nil}
    // A callback can arrive after suspend or recording restart; invalidate its
    // token at boundaries rather than attributing it to the next session.
    func presentationLifecycle(active:Bool){
        lock.lock();defer{lock.unlock()}
        if presentationActive != active{presentationGeneration &+= 1;presentedPrior=nil;presentationActive=active}
    }
    func registerPresentation()->UInt64?{
        lock.lock();defer{lock.unlock()}
        guard recording,presentationActive else{return nil}
        presentation.registered+=1;return presentationGeneration
    }
    func presented(token:UInt64,epoch:UInt64,frame:UInt64,time:Double,targetFPS:Int){
        lock.lock();defer{lock.unlock()}
        guard recording,presentationActive,token==presentationGeneration else{return}
        guard frame>0,time.isFinite,time>0,(1...240).contains(targetFPS) else{presentation.rejected+=1;return}
        if let p=presentedPrior{
            guard epoch>=p.epoch,frame>p.frame,time>p.time else{presentation.rejected+=1;return}
            if epoch==p.epoch,targetFPS==p.target{
                let ms=(time-p.time)*1000
                guard ms.isFinite,ms>0 else{presentation.rejected+=1;return}
                presentation.intervals.add(ms)
                if targetFPS==30 || targetFPS==60{
                    presentation.byTargetFPS?[String(targetFPS),default:Histogram()].add(ms)
                }
                presentation.maxIntervalMS=max(presentation.maxIntervalMS ?? 0,ms)
                if ms>100{presentation.longFrames+=1}
                // Cadence-relative diagnostic estimate, not an OS dropped-frame count.
                let slots=min(1_000_000.0,(ms*Double(targetFPS)/1000).rounded())
                let missed=max(0,Int(slots)-1)
                presentation.estimatedMissedSlots+=missed
                presentationWindow.add(ms:ms,missed:missed)
            }
        }
        presentation.observed+=1;presentedPrior=(epoch,frame,time,targetFPS)
    }
    func frame(cpuMS:Double,gpuMS:Double,pressure:UInt32){
        lock.lock();defer{lock.unlock()};guard recording else{return}
        cpu.add(cpuMS);gpu.add(gpuMS);totalCPU.add(cpuMS);totalGPU.add(gpuMS);lastPressure=pressure
    }
    func simulation(epoch:UInt64,tick:UInt64,mode:String,x:Double,z:Double){
        lock.lock();defer{lock.unlock()}
        guard recording,x.isFinite,z.isFinite,["orbit","walk","sedan","bicycle","motorcycle","helicopter"].contains(mode) else{return}
        if let prior=motion {
            guard epoch>=prior.epoch else{return}
            if epoch==prior.epoch {
                guard tick>=prior.tick else{return}
                if tick>prior.tick,mode==prior.mode {
                    let step=hypot(x-prior.x,z-prior.z)
                    // Discontinuities are not travel evidence.
                    if step.isFinite,step<=100{distances[mode,default:0]+=step}
                }
            }
        }
        motion=(epoch,tick,mode,x,z)
    }
    func audio(_ state:Audio){lock.lock();defer{lock.unlock()};latestAudio=state}
    func sample(now:Double,active:Bool,epoch:UInt64,phase:String,mode:String,completed:UInt64,submitted:UInt64,backpressure:UInt64,headroom:UInt64?,footprint:UInt64?,metalAllocated:Int?,cacheBytes:Int?,thermal:Int,perf10:Perf10?=nil,sceneDomain:String?=nil){
        lock.lock();defer{lock.unlock()}
        guard recording,let began,now.isFinite,now>=began else{return}
        if let last,now<=last{return}
        let duration=last.map{now-$0} ?? 0
        let continuous=active && lastActive && lastEpoch==epoch && duration>0 && duration<=2.5
        var fps:Double?
        if continuous,let prior=intervals.last,completed>=prior.completed{fps=Double(completed-prior.completed)/duration}
        let validatedPerf10=perf10.flatMap{p in
            p.valid && (p.resource.map{$0.epoch==epoch && now >= $0.timestamp && abs((now-$0.timestamp)-(p.resourceAgeSeconds ?? -1))<0.001} ?? true) ? p : nil
        }
        intervals.append(.init(perf10:validatedPerf10,presentation:presentationWindow,elapsed:now-began,duration:duration,active:active,continuous:continuous,epoch:epoch,phase:phase,mode:mode,sceneDomain:sceneDomain.flatMap{["outdoor","indoor"].contains($0) ? $0:nil},
            tick:motion?.epoch==epoch ? motion?.tick:nil,completed:completed,submitted:submitted,backpressure:backpressure,
            completedFPS:fps,cpuP50:cpu.percentile(0.5),cpuP95:cpu.percentile(0.95),cpuP99:cpu.percentile(0.99),
            gpuP50:gpu.percentile(0.5),gpuP95:gpu.percentile(0.95),gpuP99:gpu.percentile(0.99),cpuCount:cpu.count,gpuCount:gpu.count,
            headroom:headroom,footprint:footprint,metalAllocated:metalAllocated,cacheBytes:cacheBytes,thermal:thermal,pressure:lastPressure,
            audio:latestAudio?.epoch==epoch ? latestAudio:nil,travelMeters:distances))
        last=now;lastActive=active;lastEpoch=epoch;cpu=Histogram();gpu=Histogram();lastPressure=nil;presentationWindow=PresentationWindow()
        if intervals.count>=7200{recording=false;capacityReached=true}
    }
    func report()->Report{
        lock.lock();defer{lock.unlock()}
        return .init(schema:1,recording:recording,samples:intervals,cpu:totalCPU,gpu:totalGPU,capacityReached:capacityReached,presentation:presentation)
    }
}


// Fictional gameplay pavilion. Independent coordinate domain; never
// subtract its level from the actual exterior world or claim real plans.
enum V13InteriorRoom:Int,Codable,CaseIterable {
    case lobby,gallery,cafe,concourse,platform
    var title:String{
        switch self{
        case .lobby:return "CITY PAVILION"
        case .gallery:return "ARCHITECTURE GALLERY"
        case .cafe:return "CITY CAFE"
        case .concourse:return "UNDERGROUND CONCOURSE"
        case .platform:return "TRANSIT EXHIBIT"
        }
    }
    var floor:Float{rawValue>=3 ? -5:0}
    var furniture:[V13InteriorBox]{
        switch self{
        case .lobby:return [.init(x:-3,z:-1,y:0.55,hx:1.3,hz:0.65,hy:0.55,color:0x806d56),.init(x:3,z:1,y:0.45,hx:1.25,hz:0.55,hy:0.45,color:0x536f76)]
        case .gallery:return [-2.8,2.8].flatMap{x in [-2.0,1.8].map{z in .init(x:x,z:z,y:0.55,hx:0.55,hz:0.55,hy:0.55,color:0x9b8d77)}}
        case .cafe:return [-2.7,2.7].flatMap{x in [-2.0,1.8].map{z in .init(x:x,z:z,y:0.45,hx:0.85,hz:0.85,hy:0.45,color:0x805739)}}
        case .concourse:return [.init(x:-3,z:0,y:0.55,hx:0.7,hz:1.8,hy:0.55,color:0x637883),.init(x:3,z:0,y:0.55,hx:0.7,hz:1.8,hy:0.55,color:0x637883)]
        case .platform:return [.init(x:-3,z:0,y:0.55,hx:0.75,hz:2.6,hy:0.55,color:0x76838a),.init(x:3,z:0,y:0.45,hx:0.65,hz:1.7,hy:0.45,color:0x566d75)]
        }
    }
    var actionFeedback:String{
        switch self{
        case .lobby:return "Visitor guide read"
        case .gallery:return "Art Deco model inspected"
        case .cafe:return "Rest area visited"
        case .concourse:return "Exhibit map read"
        case .platform:return "Transit display inspected"
        }
    }
    var actionName:String{
        switch self{case .lobby:return "Read visitor guide";case .gallery:return "Inspect model";case .cafe:return "Rest";case .concourse:return "Read exhibit map";case .platform:return "Inspect transit display"}
    }
}
struct V15PavilionTour {
    enum Step:Equatable{case activity(V13InteriorRoom),door(V13InteriorRoom),complete}

    let completed:UInt32
    let room:V13InteriorRoom

    static var activityCount:Int{V13InteriorRoom.allCases.count}
    var completedCount:Int{V13InteriorRoom.allCases.filter(hasCompleted).count}

    private func hasCompleted(_ room:V13InteriorRoom)->Bool{
        completed & (1 << UInt32(room.rawValue)) != 0
    }

    var nextStep:Step{
        if !hasCompleted(room){return .activity(room)}
        let rooms=V13InteriorRoom.allCases
        guard let target=rooms.first(where:{!hasCompleted($0)}) else{return .complete}
        // The pavilion's portals connect consecutive rooms in both directions.
        let delta=target.rawValue>room.rawValue ? 1:-1
        return .door(rooms[room.rawValue+delta])
    }

    func mapTarget(in state:V13InteriorState)->SIMD2<Double>?{
        guard state.room==room,!state.directRetail,state.lodging==nil,state.hospitalRoom==nil,!state.courtActive else{return nil}
        let point:SIMD2<Double>
        let expected:V13InteriorState.Interaction
        let grid=state.navigation
        switch nextStep{
        case .activity:
            point=grid?.amenity ?? .zero
            expected = .amenity
        case .door(let destination):
            let forward=destination.rawValue>room.rawValue
            point=forward ? (grid?.exit ?? .init(0,-4.8)):(grid?.entry ?? .init(0,4.8))
            expected = .door(destination)
        case .complete:
            return nil
        }
        var probe=state
        probe.x=point.x;probe.z=point.y
        return probe.valid && probe.interaction==expected ? point:nil
    }
}

struct V13InteriorBox{
    let x,z,y,hx,hz,hy:Double
    let color:UInt32
    func blocks(_ px:Double,_ pz:Double,radius:Double)->Bool{
        abs(px-x)<hx+radius && abs(pz-z)<hz+radius
    }
}
// V14: source-derived conservative flat-floor navigation. 25cm cells;
// each accepted center is >=46cm from projected source geometry in the
// 0.12...1.8m body band. Only the component connected to the entrance is
// retained. Source meshes: verified BATCH15 lod0 MODEL manifests.
enum V14InteriorNavigation {
    struct Grid{
        let minX,minZ:Double
        let width:Int
        let rows:[[UInt8]]
        let entry,exit,amenity:SIMD2<Double>
        let closeFront:Bool
        init(_ x:Double,_ z:Double,_ width:Int,_ hex:[String],_ entry:SIMD2<Double>,_ exit:SIMD2<Double>,_ amenity:SIMD2<Double>,closeFront:Bool=false){
            minX=x;minZ=z;self.width=width
            rows=hex.map{line in stride(from:0,to:line.count,by:2).map{i in
                let a=line.index(line.startIndex,offsetBy:i),b=line.index(a,offsetBy:2)
                return UInt8(line[a..<b],radix:16)!
            }}
            self.entry=entry;self.exit=exit;self.amenity=amenity;self.closeFront=closeFront
        }
        func open(_ col:Int,_ row:Int)->Bool{
            guard row>=0,row<rows.count,col>=0,col<width else{return false}
            return (rows[row][col/8] & (UInt8(128) >> (col%8))) != 0
        }
        func clear(_ x:Double,_ z:Double)->Bool{
            guard x.isFinite,z.isFinite,abs(x)<100,abs(z)<100 else{return false}
            return open(Int(floor((x-minX)*4)),Int(floor((z-minZ)*4)))
        }
        func near(_ x:Double,_ z:Double,_ target:SIMD2<Double>,radius:Double)->Bool{
            hypot(x-target.x,z-target.y)<=radius
        }
        var count:Int{rows.indices.reduce(0){n,y in n+(0..<width).filter{open($0,y)}.count}}
        // Simple matched collision fallback: actual walkable strips and
        // boundary planes rather than an unrelated procedural room.
        func mesh(floorY:Float,sourceReady:Bool)->[SIMD4<Float>]{
            var out=[SIMD4<Float>]()
            func quad(_ a:SIMD3<Float>,_ b:SIMD3<Float>,_ c:SIMD3<Float>,_ d:SIMD3<Float>,_ color:UInt32){
                for p in [a,b,c,a,c,d]{out.append(.init(p.x,p.y,p.z,Float(color)))}
            }
            func p(_ x:Double,_ y:Float,_ z:Double)->SIMD3<Float>{.init(Float(x),floorY+y,Float(z))}
            if !sourceReady{
                for row in rows.indices{
                    var col=0
                    while col<width{
                        if !open(col,row){col+=1;continue}
                        let start=col;while col<width && open(col,row){col+=1}
                        let a=minX+Double(start)*0.25,b=minX+Double(col)*0.25,z=minZ+Double(row)*0.25
                        quad(p(a,0,z),p(b,0,z),p(b,0,z+0.25),p(a,0,z+0.25),0x747c80)
                        quad(p(a,2.85,z),p(a,2.85,z+0.25),p(b,2.85,z+0.25),p(b,2.85,z),0xabb1ae)
                    }
                    for col in 0..<width where open(col,row){
                        let a=minX+Double(col)*0.25,b=a+0.25,z=minZ+Double(row)*0.25,w=z+0.25
                        if !open(col-1,row){quad(p(a,0,z),p(a,0,w),p(a,2.8,w),p(a,2.8,z),0x81919a)}
                        if !open(col+1,row){quad(p(b,0,w),p(b,0,z),p(b,2.8,z),p(b,2.8,w),0x81919a)}
                        if !open(col,row-1){quad(p(b,0,z),p(a,0,z),p(a,2.8,z),p(b,2.8,z),0x81919a)}
                        if !open(col,row+1){quad(p(a,0,w),p(b,0,w),p(b,2.8,w),p(a,2.8,w),0x81919a)}
                    }
                }
            }
            if sourceReady && closeFront{
                // The original apartment is open-front. Close only that
                // presentation edge, outside the admitted navigation cells.
                let z=2.035
                for (a,b) in [(-3.04,-0.53),(0.53,3.04)]{
                    quad(p(a,0,z),p(b,0,z),p(b,2.60,z),p(a,2.60,z),0xc7c1b3)
                }
                quad(p(-0.53,2.12,z),p(0.53,2.12,z),p(0.53,2.60,z),p(-0.53,2.60,z),0xc7c1b3)
                quad(p(-0.53,0,z-0.01),p(0.53,0,z-0.01),p(0.53,2.12,z-0.01),p(-0.53,2.12,z-0.01),0x53646b)
            }
            // Explicit fictional domain portals; not claims of real station connectivity.
            for (v,color) in [(entry,UInt32(0x315c69)),(exit,UInt32(0xd5a64b)),(amenity,UInt32(0x9b8d77))]{
                let x=v.x,z=v.y
                quad(p(x-0.20,0.018,z-0.20),p(x+0.20,0.018,z-0.20),p(x+0.20,0.018,z+0.20),p(x-0.20,0.018,z+0.20),color)
            }
            return out
        }
    }
    static let apartment=Grid(-3.25,-2.25,26,["00000000","00000000","00000000","00000000","00000e00","00001e00","03003e00","03807e00","0f807c00","0f807c00","0ffffc00","0ffffc00","0ffffe00","1ffffe00","1ffffe00","1ffffe00","1ffffe00","00000000"],.init(0,1.7),.init(2.125,1.125),.init(0,0.75),closeFront:true)
    static let hall=Grid(-10.25,-6.25,82,["0000000000000000000000","0000000000000000000000","0000000000000000000000","0000000000000000000000","0000000000000000000000","0000000000000000000000","0000000000000000000000","0000000000000000000000","0000000000000000000000","0000000000000000000000","0000000000000000000000","0000000000000000000000","0000000000000000000000","0000000000000000000000","0000000000000000000000","0000000000000000000000","0000000000000000000000","0000000000000000000000","0000000000000000000000","0000000000000000000000","0000000000000000000000","1ffffff0000003fffffe00","1ffffff0000003fffffe00","1ffffff0000043fffffe00","1ffffffffffffffffffe00","1fffff0ffffffc3ffffe00","1ffffe0ffffffc1ffffe00","1ffffe0ffffffc1ffffc00","1ffffe0ffffffc1ffff800","1fffff1ffffffe3ffff800","1ffffffffffffffffff800","1ffffffffffffffffff800","1feffffffffffffffff800","0000fffffffffffffff800","000040ffffffffc0fff800","000040ffffffffc0fff800","000040ffffffffc0fff800","000040ffffffffc0fff800","000040ffffffffc0fff800","000040ffffffffc0fff800","00007ffffffffffffff800","00007ffffffffffffff800","00007ffffffffffffffe00","00007ffffffffffffffe00","00007ffffffffffffffe00","00007ffffffffffffffe00","00007ffffffffffffffe00","00000000ffffc000000000","000000007fff8000000000","000000007fff8000000000","000000007fff8000000000","000000007fff8000000000","000000007fff8000000000","000000007fff8000000000","000000007fff8000000000","000000007fff8000000000","000000007fff8000000000","0000000000000000000000"],.init(0,7.3),.init(9.125,0.125),.init(0,2))
    static let platform=Grid(-9,-4,72,["000000000000000000","000000000000000000","3f81f87f81f87f81f8","3f81ffff81ffff81fc","3f81ffff81ffff81fc","3ffffffffffffffffc","3ffffffffffffffffc","3ffffffffffffffffc","3ffffffffffffffffc","3ffffffffffffffffc","3ffffffffffffffffc","3ffffffffffffffffc","3ffffffffffffffffc","3ffffffffffffffffc","000000000000000000","000000000000000000"],.init(-8.125,-1.375),.init(7.875,-1.375),.init(0.125,-1.375))
    static let hotel=Grid(-1.25,-6,10,["0000","0000","3f00","3f00","3f00","3f00","3f00","3f00","3f00","3f00","3f00","3f00","3f00","3f00","3f00","3f00","3f00","3f00","3f00","3f00","3f00","3f00","3f00","3f00","3f00","3f00","3f00","3f00","3f00","3f00","3f00","3f00","3f00","3f00","3f00","3f00","3f00","3f00","3f00","3f00","3f00","3f00","3f00","3f00","3f00","3f00","0000","0000"],.init(-0.125,5.125),.init(0.125,-5.125),.init(-0.125,-0.125))
    static let mall=Grid(-3,-6,24,["000000","000000","3ffffc","3ffffc","3ffffc","3ffffc","3ffffc","3ffffc","3ffffc","3ffffc","3ffffc","3ffffc","3ffffc","00fffc","007ffc","007ffc","007ffc","007ffc","00fffc","3ffffc","3ffffc","3ffffc","3ffffc","3ffffc","3ffffc","3ffffc","3ffffc","3ffffc","3ffffc","3ffffc","3ffffc","3ffffc","3ffffc","3ffffc","3ffffc","3ffffc","3ffffc","3ffffc","3ffffc","3ffffc","3ffffc","3ffffc","3ffffc","3ffffc","3ffffc","3ffffc","000000","000000"],.init(0.125,5.125),.init(-0.125,-5.125),.init(-0.125,-0.125))
    static func grid(_ room:V13InteriorRoom,layout:Int?=14)->Grid?{
        guard layout==14 || layout==15 else{return nil}
        switch room{
        case .gallery:return apartment
        case .concourse:return hall
        case .lobby:return layout==15 ? hotel:nil
        case .cafe:return layout==15 ? mall:nil
        case .platform:return layout==15 ? platform:nil
        }
    }
}

struct V13InteriorState:Codable,Equatable{
    enum Interaction:Equatable{case exit,door(V13InteriorRoom),amenity,lodging(V15LodgingAction),hospital(V15HospitalAction),court(V15CourtAction),none}
    var room:V13InteriorRoom = .lobby
    var x:Double=0,z:Double=4.8
    var visited:UInt32=1
    var used:UInt32=0
    var sourceLayout:Int?=nil
    var retailPortalID:String?=nil
    var lodging:V15LodgingStay?=nil
    var hospitalRoom:V15HospitalRoom?=nil
    var court:Bool?=nil
    var courtActive:Bool{court==true}
    var courtGrid:V15CivicCourt?{courtActive ? V15CivicCourt.installed:nil}
    var hospitalGrid:V15HospitalGrid?{hospitalRoom.flatMap{V15HospitalCatalogue.installed?.grid($0)}}
    var lodgingRoom:Bool{room == .gallery && lodging != nil}
    var directRetail:Bool{retailPortalID != nil}
    var navigation:V14InteriorNavigation.Grid?{V14InteriorNavigation.grid(room,layout:sourceLayout)}
    private static let halfWidth=4.53,halfDepth=5.65
    private static let furnitureClearance=0.30
    var valid:Bool{
        (!courtActive || (room == .lobby && sourceLayout==15 && lodging==nil && hospitalRoom==nil && retailPortalID==nil && courtGrid != nil)) &&
        (hospitalRoom==nil || (room == .lobby && sourceLayout==15 && lodging==nil && retailPortalID==nil && hospitalGrid != nil)) &&
        (lodging.map{$0.valid && sourceLayout==15 && retailPortalID==nil && (room == .lobby || (room == .gallery && $0.room != nil))} ?? true) &&
        (retailPortalID.map{V15RetailID.valid($0) && $0.hasPrefix("market-") && room == .cafe && sourceLayout==15} ?? true) &&
        (sourceLayout==nil || sourceLayout==14 || sourceLayout==15) && x.isFinite && z.isFinite && visited>0 && visited<32 && used<32 &&
        visited & (1<<UInt32(room.rawValue)) != 0 && used & ~visited == 0 && clear(x,z)
    }
    func clear(_ px:Double,_ pz:Double)->Bool{
        if courtActive{return courtGrid?.clear(px,pz) ?? false}
        if hospitalRoom != nil{return hospitalGrid?.clear(px,pz) ?? false}
        if let navigation{
            guard navigation.clear(px,pz) else{return false}
            return room != .cafe || sourceLayout != 15 || V15RetailLayout.clear(px,pz)
        }
        return abs(px)<=Self.halfWidth && abs(pz)<=Self.halfDepth &&
            !room.furniture.contains{$0.blocks(px,pz,radius:Self.furnitureClearance)}
    }
    // Uses the same center bounds, furniture clearance and quarter-metre
    // cells as movement. Merge runs so Canvas can fill one path.
    func floorPlan()->FloorPlan{
        if let grid=courtGrid{return .init(bounds:grid.floorBounds,walkable:grid.walkable,obstacles:[])}
        if let grid=hospitalGrid{return .init(bounds:grid.bounds,walkable:grid.walkable,obstacles:[])}
        if let grid=navigation{
            let cell=0.25
            let bounds=CGRect(x:grid.minX,y:grid.minZ,width:Double(grid.width)*cell,height:Double(grid.rows.count)*cell)
            var runs=[CGRect]()
            for row in grid.rows.indices{
                var col=0
                while col<grid.width{
                    guard grid.open(col,row) else{col+=1;continue}
                    let start=col
                    repeat{col+=1}while grid.open(col,row)
                    runs.append(CGRect(x:grid.minX+Double(start)*cell,y:grid.minZ+Double(row)*cell,
                                       width:Double(col-start)*cell,height:cell))
                }
            }
            let fixtures=room == .cafe && sourceLayout==15 ? V15RetailLayout.obstacleRects:[]
            return .init(bounds:bounds,walkable:runs,obstacles:fixtures)
        }
        let obstacles=room.furniture.map{box in
            let hx=box.hx+Self.furnitureClearance,hz=box.hz+Self.furnitureClearance
            return CGRect(x:box.x-hx,y:box.z-hz,width:2*hx,height:2*hz)
        }
        let bounds=CGRect(x:-Self.halfWidth,y:-Self.halfDepth,width:2*Self.halfWidth,height:2*Self.halfDepth)
        return .init(bounds:bounds,walkable:[bounds],obstacles:obstacles)
    }
    struct FloorPlan{
        let bounds:CGRect
        let walkable,obstacles:[CGRect]
    }
    var interaction:Interaction{
        if courtActive{return courtGrid?.nearExit(x:x,z:z)==true ? .court(.leave):.none}
        if room == .lobby,sourceLayout==15,lodging==nil,hospitalRoom==nil,V15CivicCourt.installed != nil,V15CivicCourt.nearLobby(x:x,z:z){return .court(.enter)}
        if let hospitalRoom,let grid=hospitalGrid{return V15HospitalAccess.action(room:hospitalRoom,grid:grid,x:x,z:z).map{.hospital($0)} ?? .none}
        if hospitalRoom != nil{return .none}
        if room == .lobby,sourceLayout==15,lodging==nil,V15HospitalCatalogue.installed != nil,V15HospitalAccess.nearLobby(x:x,z:z){return .hospital(.enter)}
        if let g=navigation{
            if lodgingRoom,let lodging{
                return V15LodgingLayout.roomAction(.init(x,z),stay:lodging).map{.lodging($0)} ?? .none
            }
            if g.near(x,z,g.entry,radius:0.4){return room == .lobby || directRetail ? .exit:.door(V13InteriorRoom(rawValue:room.rawValue-1)!)}
            if directRetail{return g.near(x,z,g.amenity,radius:0.45) ? .amenity:.none}
            if room == .lobby,sourceLayout==15{
                if let action=V15LodgingLayout.corridorAction(.init(x,z),stay:lodging){return .lodging(action)}
                if lodging != nil{return .none}
            }
            if g.near(x,z,g.exit,radius:0.55),let next=V13InteriorRoom(rawValue:room.rawValue+1){return .door(next)}
            if g.near(x,z,g.amenity,radius:0.45){return .amenity}
            return .none
        }
        if abs(x)<=1.0 && z>=4.25{
            return room == .lobby ? .exit:.door(V13InteriorRoom(rawValue:room.rawValue-1)!)
        }
        if abs(x)<=1.0 && z<=(-4.25),let next=V13InteriorRoom(rawValue:room.rawValue+1){return .door(next)}
        if abs(x)<=1.0 && abs(z)<=1.0{return .amenity}
        return .none
    }
    var prompt:String{
        switch interaction{
        case .exit:return "Return outdoors"
        case .door(let target):return target.floor==room.floor ? "Enter "+target.title:"Change level · "+target.title
        case .amenity:return room.actionName
        case .lodging(let action):return action.title(chinese:false)
        case .hospital(let action):return action.title
        case .court(let action):return action.title
        case .none:return lodgingRoom ? "Walk to rest area or door":lodging != nil ? "Walk to guest room or reception":"Walk to a marked door or exhibit"
        }
    }
    mutating func interact()->Interaction{
        let action=interaction
        switch action{
        case .door(let target):
            let forward=target.rawValue>room.rawValue
            room=target
            if let g=navigation{let p=forward ? g.entry:g.exit;x=p.x;z=p.y}
            else{x=0;z=forward ? 4.8:-4.8}
            visited |= 1<<UInt32(target.rawValue)
        case .amenity:used |= 1<<UInt32(room.rawValue)
        case .lodging(let intent):
            var next=self
            switch intent{
            case .checkIn:
                guard lodging==nil,room == .lobby,
                      V15LodgingLayout.validate(corridor:V14InteriorNavigation.hotel.clear,room:V14InteriorNavigation.apartment.clear)
                else{return .none}
                next.lodging=V15LodgingStay()
            case .checkOut:
                guard room == .lobby,lodging != nil else{return .none}
                next.lodging=nil
            case .enter(let number):
                guard room == .lobby,var stay=lodging,stay.assign(number) else{return .none}
                next.lodging=stay
                next.room = .gallery
                next.x=V15LodgingLayout.roomEntry.x;next.z=V15LodgingLayout.roomEntry.y
                next.visited |= 1<<UInt32(V13InteriorRoom.gallery.rawValue)
            case .leave(let number):
                guard lodgingRoom,lodging?.room==number,let door=V15LodgingLayout.door(number) else{return .none}
                next.room = .lobby
                next.x=door.approach.x;next.z=door.approach.y
            case .rest:
                guard lodgingRoom,var stay=lodging,stay.markRested() else{return .none}
                next.lodging=stay
            }
            guard next.valid else{return .none}
            self=next
        case .hospital(let intent):
            var next=self
            switch intent{
            case .enter:next.hospitalRoom = .corridor
            case .forward:
                guard let target=hospitalRoom?.next else{return .none}
                next.hospitalRoom=target
            case .back:next.hospitalRoom=hospitalRoom?.previous
            }
            if let target=next.hospitalRoom{
                guard let grid=V15HospitalCatalogue.installed?.grid(target),let p=intent == .back ? grid.exit:grid.entry else{return .none}
                next.x=p.x;next.z=p.y
            }else{next.x=V15HospitalAccess.lobby.x;next.z=V15HospitalAccess.lobby.y}
            guard next.valid else{return .none}
            self=next
        case .court(let intent):
            var next=self
            if intent == .enter{
                guard let grid=V15CivicCourt.installed else{return .none}
                next.court=true;next.x=grid.entry.x;next.z=grid.entry.y
            }else{next.court=nil;next.x=V15CivicCourt.lobby.x;next.z=V15CivicCourt.lobby.y}
            guard next.valid else{return .none}
            self=next
        case .exit,.none:break
        }
        return action
    }
    mutating func move(x dx:Double,z dz:Double,dt:Double){
        guard dx.isFinite,dz.isFinite,dt.isFinite,dt>0 else{return}
        let ax=max(-1,min(1,dx)),az=max(-1,min(1,dz))
        let length=max(1,hypot(ax,az)),d=min(dt,0.1)*3.2
        let tx=x+ax/length*d,tz=z+az/length*d
        let n=max(1,Int(ceil(hypot(tx-x,tz-z)/0.08)))
        let sx=(tx-x)/Double(n),sz=(tz-z)/Double(n)
        for _ in 0..<n{
            if clear(x+sx,z){x+=sx}
            if clear(x,z+sz){z+=sz}
        }
    }
    // Box faces with explicit winding; RGB is exact in Float32. One room
    // mesh is resident at a time and contains no external dependencies.
    static func mesh(_ room:V13InteriorRoom,authoredCafe:Bool=false,sourceLayout:Int?=nil,sourceReady:Bool=false,retailStock:V15RetailDisplayStock?=nil,lodgingRoom:Bool=false,sourceRetail:Bool=false)->[SIMD4<Float>]{
        if let g=V14InteriorNavigation.grid(room,layout:sourceLayout){
            var vertices=g.mesh(floorY:room.floor,sourceReady:sourceReady)
            if room == .cafe,sourceLayout==15,
               let catalogue=try? V15RetailCatalog.standard(),
               let retail=V15RetailMesh.build(catalog:catalogue,display:retailStock,sourceEquipment:sourceRetail){
                vertices.append(contentsOf:retail.vertices)
            }
            if sourceLayout==15,room == .lobby || lodgingRoom{
                vertices.append(contentsOf:V15LodgingLayout.markers(inRoom:lodgingRoom))
                if room == .lobby{vertices.append(contentsOf:V15HospitalAccess.lobbyMarker());vertices.append(contentsOf:V15CivicCourt.lobbyMarker())}
            }
            return vertices
        }
        func replaceCafe(_ b:V13InteriorBox)->Bool{authoredCafe && room == .cafe && b.x == -2.7 && b.z == -2.0}
        var out=[SIMD4<Float>]()
        func box(_ b:V13InteriorBox){
            let y=b.y+Double(room.floor)
            let corners:[SIMD3<Float>]=[
                .init(Float(b.x-b.hx),Float(y-b.hy),Float(b.z-b.hz)),
                .init(Float(b.x+b.hx),Float(y-b.hy),Float(b.z-b.hz)),
                .init(Float(b.x+b.hx),Float(y+b.hy),Float(b.z-b.hz)),
                .init(Float(b.x-b.hx),Float(y+b.hy),Float(b.z-b.hz)),
                .init(Float(b.x-b.hx),Float(y-b.hy),Float(b.z+b.hz)),
                .init(Float(b.x+b.hx),Float(y-b.hy),Float(b.z+b.hz)),
                .init(Float(b.x+b.hx),Float(y+b.hy),Float(b.z+b.hz)),
                .init(Float(b.x-b.hx),Float(y+b.hy),Float(b.z+b.hz))]
            for i in [0,3,2,0,2,1,4,5,6,4,6,7,0,4,7,0,7,3,1,2,6,1,6,5,0,1,5,0,5,4,3,7,6,3,6,2]{
                let p=corners[i];out.append(.init(p.x,p.y,p.z,Float(b.color)))
            }
        }
        func add(_ x:Double,_ z:Double,_ y:Double,_ hx:Double,_ hz:Double,_ hy:Double,_ rgb:UInt32){box(.init(x:x,z:z,y:y,hx:hx,hz:hz,hy:hy,color:rgb))}
        let wall:UInt32=room.rawValue>=3 ? 0x81919a:room == .cafe ? 0xa99179:0xc7c1b3
        add(0,0,-0.12,5.1,6.1,0.12,0x747c80)
        add(0,0,3.35,5.1,6.1,0.15,0xabb1ae)
        for x in [-5.05,5.05]{add(x,0,1.65,0.1,6.1,1.65,wall)}
        for z in [-6.05,6.05]{
            add(0,z,1.65,5.1,0.1,1.65,wall)
            // Solid visual door panel: domain transition is explicit, not
            // a traversable hole into unresident exterior geometry.
            if z>0 || room != .platform{
                add(0,z>0 ? 5.90:-5.90,1.15,0.9,0.05,1.15,0x315c69)
                add(0,z>0 ? 5.83:-5.83,2.55,0.95,0.04,0.12,0xfefdf1)
            }
        }
        for z in [-4.0,0,4.0]{add(0,z,3.12,2.7,0.12,0.06,0xfefdf1)}
        for x in [-4.7,4.7]{for z in [-4.0,0,4.0]{add(x,z,1.6,0.17,0.17,1.6,0x9b968b)}}
        for z in stride(from:-5.0,through:5.0,by:1.0){add(0,z,0.005,4.9,0.008,0.006,0x555e64)}
        // V13 09D3 architectural trim: all low wall fittings remain outside
        // the walkable center bounds (|x|<=4.53, |z|<=5.65). No new obstacles.
        for x in [-4.88,4.88]{
            add(x,0,0.095,0.045,5.9,0.095,0x5b6265)
            add(x,0,2.96,0.065,5.9,0.045,0x9b968b)
            for z in [-5.25,-3.75,-2.25,-0.75,0.75,2.25,3.75,5.25]{
                add(x,z,0.80,0.025,0.018,0.60,0x9b968b)
            }
        }
        for z in [-5.87,5.87]{
            if z<0 && room == .platform{continue}
            for x in [-0.94,0.94]{add(x,z,1.18,0.055,0.035,1.18,0x53646b)}
            add(0,z,2.38,0.99,0.035,0.055,0x53646b)
            add(0.66,z>0 ? 5.81:-5.81,1.02,0.055,0.035,0.11,0xb6b7ad)
            add(0.66,z>0 ? 5.77:-5.77,1.02,0.024,0.012,0.075,0x315c69)
        }
        // Suspended ceiling coffers, secondary luminous strips and diffusers.
        // Their lowest face is above the normal first-person eye.
        for z in [-4.0,0,4.0]{
            for x in [-2.8,2.8]{
                add(x,z,3.09,0.055,1.45,0.045,0x68757b)
                for dz in [-0.6,0.6]{add(x,z+dz,3.04,0.07,0.38,0.012,0xfefdf1)}
            }
        }
        for b in room.furniture where !replaceCafe(b){box(b)}
        if room == .gallery{
            // Stylized skyline exhibits, not reconstructed real interiors.
            for (i,b) in room.furniture.enumerated(){
                add(b.x,b.z,1.42,0.35,0.35,0.32,0x557d93)
                add(b.x,b.z,1.85,0.20,0.20,0.12,0xc1bda4)
                add(b.x,b.z,2.07+Double(i%2)*0.15,0.085,0.085,0.15+Double(i%2)*0.15,0xa4a9a7)
            }
        }else if room == .cafe{
            for b in room.furniture where !replaceCafe(b){
                add(b.x,b.z,0.93,0.82,0.82,0.045,0xbd9165)
                for x in [-0.23,0.23]{add(b.x+x,b.z,1.055,0.09,0.09,0.075,0xe0ddd0)}
            }
            add(-4.88,0,2.1,0.04,2.4,0.36,0x4b655e)
        }else if room == .concourse{
            for x in [-4.88,4.88]{add(x,0,2.15,0.04,2.7,0.42,0x315c69)}
        }else if room == .platform{
            // A stationary fictional transit exhibit inside the existing
            // nonwalkable furniture footprint; no real station mapping.
            add(-3,0,1.35,0.70,2.55,0.55,0x9daab1)
            for z in [-1.8,-0.6,0.6,1.8]{add(-2.29,z,1.53,0.025,0.40,0.24,0x344f62)}
            add(-2.27,0,0.97,0.018,2.5,0.075,0x315c69)
            for z in [-2.15,2.15]{add(-3,z,1.95,0.58,0.22,0.05,0x6b777d)}
        }else{
            add(-3,-1,1.15,1.25,0.6,0.05,0xc1a989)
            add(-4.88,0,2.1,0.04,2.2,0.40,0x315c69)
        }
        // Room-specific fittings either sit on an existing collision
        // footprint or on the perimeter wall; preserve all interaction zones.
        switch room{
        case .lobby:
            for z in [-3.7,-2.4,2.4,3.7]{
                add(4.86,z,1.75,0.03,0.49,0.58,0x53646b)
                add(4.81,z,1.75,0.012,0.44,0.50,0xc1a989)
                for dz in [-0.22,0,0.22]{add(4.79,z+dz,1.68,0.009,0.025,0.27,0x806d56)}
            }
        case .gallery:
            for b in room.furniture{
                add(b.x,b.z,1.125,0.52,0.52,0.018,0x53646b)
                for dx in [-0.47,0.47]{for dz in [-0.47,0.47]{
                    add(b.x+dx,b.z+dz,1.52,0.016,0.016,0.36,0x9b968b)
                }}
                add(b.x,b.z+0.47,1.94,0.48,0.018,0.016,0x9b968b)
            }
        case .cafe:
            for b in room.furniture where !replaceCafe(b){
                add(b.x,b.z,0.875,0.80,0.80,0.018,0x6e503b)
                for dx in [-0.53,0.53]{for dz in [-0.53,0.53]{
                    add(b.x+dx,b.z+dz,0.965,0.10,0.10,0.012,0x53646b)
                }}
            }
            for z in [-3.6,3.6]{for y in [1.35,1.88,2.41]{
                add(-4.82,z,y,0.12,0.64,0.025,0xbd9165)
                for dz in [-0.42,-0.14,0.14,0.42]{add(-4.83,z+dz,y+0.12,0.06,0.08,0.09,0xe0ddd0)}
            }}
        case .concourse:
            for b in room.furniture{
                add(b.x,b.z,1.13,0.66,1.76,0.035,0x9daab1)
                for z in [-1.25,0,1.25]{
                    add(b.x,b.z+z,1.19,0.60,0.025,0.024,0x315c69)
                }
            }
        case .platform:
            for z in [-1.8,-0.6,0.6,1.8]{
                for dz in [-0.43,0.43]{add(-2.26,z+dz,1.53,0.014,0.018,0.26,0x53646b)}
                add(-2.26,z,1.80,0.014,0.42,0.018,0x53646b)
                add(-2.26,z,1.26,0.014,0.42,0.018,0x53646b)
            }
            add(-2.26,0,0.81,0.014,2.5,0.024,0x9b968b)
        }
        if room.rawValue>=3{
            add(0,-3.4,0.012,4.7,0.12,0.012,0xd5a64b)
            add(0,3.4,0.012,4.7,0.12,0.012,0xd5a64b)
        }
        return out
    }
}


// Batch 05J: a completed frame from an older room/domain must not replace
// a newer presentation even when both receipts belong to the same epoch.
// Session identity is owned by the enclosing model; epoch validity is
// checked by the journal before this main-thread reducer is called.
struct V13DomainReceiptGate {
    private var epoch:UInt64?
    private var frame:UInt64=0
    mutating func accept(epoch next:UInt64,frame id:UInt64)->Bool{
        guard id>0 else{return false}
        if let epoch, next<epoch || (next==epoch && id<=frame){return false}
        epoch=next;frame=id
        return true
    }
}


// Original fixtures may only light from the immutable native lane snapshot.
// No independent clock and no inferred phase for unmatched/ambiguous heads.
struct V14StreetSignalSample {
    let x,z,dx,dz:Float
    let state:UInt32
}
/// Frame-local bounded index. The scalar resolver remains the authority.
struct V14StreetSignalIndex {
    private var bins:[SIMD2<Int32>:[V14StreetSignalSample]]=[:]
    init(_ samples:[V14StreetSignalSample]){
        for s in samples where s.x.isFinite && s.z.isFinite && abs(s.x)<=1000000 && abs(s.z)<=1000000{
            bins[SIMD2(Int32(floor(s.x/32)),Int32(floor(s.z/32))),default:[]].append(s)
        }
    }
    func resolve(x:Float,z:Float,avenue:Bool)->UInt32{
        guard x.isFinite,z.isFinite,abs(x)<=1000000,abs(z)<=1000000 else{return 0}
        let cx=Int32(floor(x/32)),cz=Int32(floor(z/32))
        var nearby=[V14StreetSignalSample]()
        for dx in Int32(-1)...1{for dz in Int32(-1)...1{
            nearby.append(contentsOf:bins[SIMD2(cx+dx,cz+dz)] ?? [])
        }}
        return V14StreetSignalPhase.resolve(x:x,z:z,avenue:avenue,samples:nearby)
    }
}
enum V14StreetSignalPhase {
    static func resolve(x:Float,z:Float,avenue:Bool,samples:[V14StreetSignalSample])->UInt32{
        guard x.isFinite,z.isFinite else{return 0}
        var state:UInt32=0
        for s in samples{
            guard s.x.isFinite,s.z.isFinite,s.dx.isFinite,s.dz.isFinite,
                  (1...3).contains(s.state),abs(s.dx)+abs(s.dz)>0.5,
                  (avenue ? abs(s.dz)>abs(s.dx):abs(s.dx)>abs(s.dz)) else{continue}
            // Snapshot positions are actual controlled approach endpoints.
            let dx=s.x-x,dz=s.z-z
            guard dx*dx+dz*dz<=900 else{continue}
            if state != 0 && state != s.state{return 0}
            state=s.state
        }
        return state
    }
}


/// Source-aligned conservative solid envelopes. The same cell membership
/// supplies ground and air collision; no decorative render triangles needed.
struct V14LandmarkBox:Decodable,Equatable{
    let minX,maxX,minY,maxY,minZ,maxZ:Float
    var valid:Bool{
        [minX,maxX,minY,maxY,minZ,maxZ].allSatisfy{$0.isFinite && abs($0)<=100000}
        && maxX>minX && maxY>minY && maxZ>minZ
        && maxX-minX<=1000 && maxY-minY<=1000 && maxZ-minZ<=1000
    }
    var blocksGround:Bool{minY<2 && maxY>0.35}
    var cells:[SIMD2<Int32>]{
        guard valid else{return []}
        let x0=Int32(floor(Double(minX)/64)),x1=Int32(floor(Double(maxX)/64))
        let z0=Int32(floor(Double(minZ)/64)),z1=Int32(floor(Double(maxZ)/64))
        return (x0...x1).flatMap{x in (z0...z1).map{SIMD2(x,$0)}}
    }
}
