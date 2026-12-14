import Foundation
typealias Plan=V15PrimaryHaloPlan
func id(_ x:Int32,_ z:Int32)->V8CellID{.init(x:x,z:z)}
let centers=(-3...3).flatMap{x in (-3...3).map{z in id(Int32(x),Int32(z))}}
let all=Set((-4...4).flatMap{x in (-4...4).map{z in id(Int32(x),Int32(z))}})
let costs=Dictionary(uniqueKeysWithValues:all.map{($0,Plan.Cost(resident:1_000_000,request:2_000_000))})
var edges=0,cardinal=0,diagonal=0
for a in centers{
    let old=Plan.halo(a)
    precondition(old.count==9)
    for b in centers where a != b && abs(a.x-b.x)<=1 && abs(a.z-b.z)<=1{
        let p=try Plan(source:a,target:b,active:old,qualified:all,costs:costs,
                       currentBytes:10_000_000,presentationAllowance:250_000,limit:128*1024*1024)
        let next=Plan.halo(b)
        precondition(p.keep.union(p.retire)==old)
        precondition(p.keep.union(Set(p.load))==next)
        precondition(p.keep.isDisjoint(with:p.retire) && Set(p.load).isDisjoint(with:old))
        precondition(p.modeledPeak<=128*1024*1024)
        if a.x==b.x || a.z==b.z{
            cardinal+=1;precondition(p.load.count==3 && p.keep.count==6)
        }else{diagonal+=1;precondition(p.load.count==5 && p.keep.count==4)}
        edges+=1
    }
}
precondition(edges==312 && cardinal==168 && diagonal==144)
let start=id(0,0),next=id(0,-1),old=Plan.halo(start)
func reject(_ expected:Plan.Invalid,_ work:()throws->Void){
    do{try work();fatalError("invalid transition accepted")}
    catch let e as Plan.Invalid{precondition(e==expected)}
    catch{fatalError("wrong error")}
}
reject(.ownership){
    _=try Plan(source:start,target:next,active:old,qualified:all.subtracting([id(0,-2)]),
               costs:costs,currentBytes:10_000_000,presentationAllowance:0,limit:128*1024*1024)
}
reject(.budget){
    _=try Plan(source:start,target:next,active:old,qualified:all,costs:costs,
               currentBytes:127*1024*1024,presentationAllowance:0,limit:128*1024*1024)
}
reject(.domain){
    _=try Plan(source:start,target:id(4,0),active:old,qualified:all,costs:costs,
               currentBytes:0,presentationAllowance:0,limit:128*1024*1024)
}
reject(.identity){
    _=try Plan(source:start,target:next,active:old.subtracting([start]),qualified:all,costs:costs,
               currentBytes:0,presentationAllowance:0,limit:128*1024*1024)
}
precondition(Plan.center(x:-0.001,z:-64.001)==id(-1,-2))
precondition(Plan.center(x:.nan,z:0)==nil)
precondition(Plan.intent(x:5,z:0.05,dx:0,dz:-1)==next)
precondition(Plan.confined(x:5,z:0.05,dx:0.3,dz:-1,to:start)==SIMD2(0.3,0))
precondition(Plan.confined(x:63.95,z:63.95,dx:1,dz:1,to:start) == .zero)
precondition(Plan.confined(x:5,z:0.05,dx:0,dz:1,to:start)==SIMD2(0,1))
print("V15 halo plan PASS 312 directed edges, 168 cardinal, 144 diagonal; ownership/budget/domain/identity refusal and seam input confinement")

precondition(Plan.forward(x:5,z:11,dx:0,dz:-1,from:start)==next)
precondition(Plan.forward(x:5,z:13,dx:0,dz:-1,from:start)==nil)
precondition(Plan.forward(x:5,z:0.05,dx:0,dz:1,from:start)==nil)
precondition(Plan.crossing(x:5,z:0.05,dx:0,dz:-1,from:start,ready:nil) == .zero)
precondition(Plan.crossing(x:5,z:0.05,dx:0,dz:-1,from:start,ready:next)==SIMD2(0,-1))
let corner=Plan.forward(x:63.95,z:63.95,dx:1,dz:1,from:start,lookahead:0.12)!
let step=Plan.crossing(x:63.95,z:63.95,dx:1,dz:1,from:start,ready:corner)
precondition(abs(step.x)+abs(step.y)==1)
let worker=DispatchQueue(label:"isolated-test")
let slot=V15PrimaryAsyncSlot<Int>(),gate=DispatchSemaphore(value:0),finished=DispatchSemaphore(value:0)
precondition(slot.start(queue:worker){gate.wait();defer{finished.signal()};return 42})
precondition(slot.busy && slot.take()==nil)
precondition(!slot.start(queue:worker){0})
gate.signal();precondition(finished.wait(timeout:.now()+5) == .success)
let deadline=Date().addingTimeInterval(5)
var result:Result<Int,Error>?
while result==nil && Date()<deadline{result=slot.take();if result==nil{Thread.sleep(forTimeInterval:0.001)}}
precondition(try! result!.get()==42 && !slot.busy)
enum SampleError:Error{case expected}
precondition(slot.start(queue:worker){throw SampleError.expected})
var failed:Result<Int,Error>?
while failed==nil && Date()<deadline{failed=slot.take();if failed==nil{Thread.sleep(forTimeInterval:0.001)}}
if case .failure?=failed{}else{fatalError("worker error lost")}
let signal=V15PrimaryRetirementSignal()
precondition(!signal.finished);signal.complete();precondition(!signal.finished)
signal.publish();precondition(signal.finished)
let lock=NSLock()
var releases=0
let lease=V15PrimaryAllocationLease{lock.lock();releases+=1;lock.unlock()}
DispatchQueue.concurrentPerform(iterations:32){_ in lease.finish()}
precondition(releases==1)
print("V15 forward prefetch and mailbox PASS: single-flight, failure handoff, seam crossing guard, lease once")

let gateLock=NSLock()
var gateReleases=0
let fenceFirst=V15PrimaryRetirementSignal{gateLock.lock();gateReleases+=1;gateLock.unlock()}
fenceFirst.complete()
precondition(!fenceFirst.finished && gateReleases==0)
fenceFirst.publish()
precondition(fenceFirst.finished && gateReleases==1)
let publicationFirst=V15PrimaryRetirementSignal{gateLock.lock();gateReleases+=1;gateLock.unlock()}
publicationFirst.publish()
precondition(!publicationFirst.finished && gateReleases==1)
DispatchQueue.concurrentPerform(iterations:64){i in
    if i%2==0{publicationFirst.publish()}else{publicationFirst.complete()}
}
precondition(publicationFirst.finished && gateReleases==2)
let meter=V15PrimaryFrameEvidence(capacity:8)
for i in 1...10{
    meter.append(.init(intervalMS:Double(i)*5,encodeMS:Double(i),
        gpuMS:i%2==0 ? Double(i)/2:nil,phase:i>8 ? .crossing:.preparing))
}
let stats=meter.snapshot()
precondition(stats.completed==10 && stats.windowCount==8)
precondition(stats.interval.median==30 && stats.interval.p95==50 && stats.interval.maximum==50)
precondition(stats.interval.over33==4 && stats.interval.over50==0)
precondition(stats.gpu.count==4 && stats.preparing.count==6 && stats.crossing.count==2)
meter.append(.init(intervalMS:.nan,encodeMS:1,gpuMS:nil,phase:.steady))
precondition(meter.snapshot().discarded==1)
precondition(V15PrimaryFrameEvidence.gpuMilliseconds(start:0,end:0)==nil)
precondition(V15PrimaryFrameEvidence.gpuMilliseconds(start:10,end:9)==nil)
precondition(abs(V15PrimaryFrameEvidence.gpuMilliseconds(start:10,end:10.02)!-20)<0.00001)
let concurrent=V15PrimaryFrameEvidence(capacity:240)
DispatchQueue.concurrentPerform(iterations:1000){i in
    concurrent.append(.init(intervalMS:16,encodeMS:2,gpuMS:nil,phase:.steady))
    if i%10==0{_ = concurrent.snapshot()}
}
let bounded=concurrent.snapshot()
precondition(bounded.completed==1000 && bounded.windowCount==240 && bounded.gpu.count==0)
precondition(bounded.receipt.contains("GPU P95 NA"))
print("V15 frame evidence PASS: rolling bounded window, percentile math, unavailable GPU timing, concurrency, two-phase retirement")


// Cancelled requests retain their reservation until completion; changing
// direction A->B->A may not resurrect an obsolete staging generation.
var ticket=V15ExpandedPreparationTicket()
let north=id(0,-1),east=id(1,0)
precondition(ticket.begin(north) && ticket.busy && ticket.valid)
ticket.want(east)
precondition(ticket.busy && !ticket.valid)
ticket.want(north)
precondition(!ticket.valid && !ticket.begin(east))
precondition(!ticket.finish(wanted:north) && !ticket.busy)
precondition(ticket.begin(east))
ticket.cancel()
precondition(!ticket.begin(north) && !ticket.finish(wanted:east))
precondition(ticket.begin(north) && ticket.finish(wanted:north))
precondition(!ticket.finish(wanted:north) && !ticket.busy)
precondition(ticket.begin(north))
ticket.want(nil)
precondition(!ticket.finish(wanted:nil))
precondition(ticket.begin(east) && ticket.finish(wanted:east))
typealias Stick=V15ExpandedAnalogInput
precondition(Stick.vector(x:0,z:0) == .zero)
precondition(Stick.vector(x:12,z:0) == .zero)
precondition(Stick.vector(x:36,z:0) == SIMD2(0.5,0))
precondition(Stick.vector(x:100,z:0) == SIMD2(1,0))
precondition(Stick.vector(x:.nan,z:1) == .zero)
precondition(Stick.vector(x:1,z:1,radius:0) == .zero)
let diagonalStick=Stick.vector(x:60,z:60)
precondition(abs(hypot(diagonalStick.x,diagonalStick.y)-1)<1e-12)
let tangent=Plan.crossing(x:63.95,z:32,dx:diagonalStick.x,dz:diagonalStick.y,
                          from:start,ready:nil)
precondition(tangent.x==0 && tangent.y==diagonalStick.y)
let safeCorner=Plan.crossing(x:63.95,z:63.95,dx:diagonalStick.x,dz:diagonalStick.y,
                             from:start,ready:id(1,0))
precondition(abs(safeCorner.x)+abs(safeCorner.y)<=1)
for i in -80...80{
    for j in -80...80{
        let v=Stick.vector(x:Double(i),z:Double(j))
        precondition(v.x.isFinite && v.y.isFinite && hypot(v.x,v.y)<=1.0000001)
    }
}
print("V15 expanded input PASS: invalidated tickets cannot revive, single reservation, radial analog samples=25921, tangential seam confinement")


// The same legacy planner supports a larger explicit grid without altering
// old defaults. Synthetic full-grid tests do not admit any real-world cell.
let regionalDomain=Set((-24...23).flatMap{x in (-24...23).map{z in id(Int32(x),Int32(z))}})
let regionalCosts=Dictionary(uniqueKeysWithValues:regionalDomain.map{($0,Plan.Cost(resident:1_000_000,request:2_000_000))})
var regionalCardinal=0,regionalDiagonal=0,regionalCenters=0
for x in -23...22{for z in -23...22{
    let a=id(Int32(x),Int32(z))
    let old=Plan.halo(a,domain:regionalDomain,extent:.regional)
    precondition(old.count==9)
    regionalCenters+=1
    for dx in -1...1{for dz in -1...1 where dx != 0 || dz != 0{
        let b=id(a.x+Int32(dx),a.z+Int32(dz))
        let next=Plan.halo(b,domain:regionalDomain,extent:.regional)
        if next.isEmpty{continue}
        let p=try Plan(source:a,target:b,active:old,qualified:regionalDomain,costs:regionalCosts,
                       currentBytes:9_000_000,presentationAllowance:500_000,limit:128*1024*1024,
                       domain:regionalDomain,extent:.regional)
        precondition(p.keep.union(p.retire)==old && p.keep.union(Set(p.load))==next)
        precondition(p.modeledPeak<=128*1024*1024)
        if dx==0 || dz==0{regionalCardinal+=1;precondition(p.load.count==3)}
        else{regionalDiagonal+=1;precondition(p.load.count==5)}
    }}
}}
precondition(regionalCenters==2116 && regionalCardinal==8280 && regionalDiagonal==8100)
precondition(Plan.center(x:-1536,z:1535.999,extent:.regional)==id(-24,23))
precondition(Plan.center(x:1536,z:0,extent:.regional)==nil)
precondition(Plan.center(x:-1536.01,z:0,extent:.regional)==nil)
precondition(Plan.center(x:1200,z:0)==nil)
precondition(Plan.halo(id(15,0),domain:regionalDomain).isEmpty)
precondition(Plan.halo(id(15,0),extent:.regional).isEmpty)
precondition(Plan.halo(id(23,0),domain:regionalDomain,extent:.regional).isEmpty)
let remote=id(18,18),remoteNext=id(19,18)
let remoteOld=Plan.halo(remote,domain:regionalDomain,extent:.regional)
let missingDomain=regionalDomain.subtracting([id(20,18)])
reject(.domain){
    _=try Plan(source:remote,target:remoteNext,active:remoteOld,qualified:regionalDomain,costs:regionalCosts,
               currentBytes:9_000_000,presentationAllowance:0,limit:128*1024*1024,
               domain:missingDomain,extent:.regional)
}
reject(.ownership){
    _=try Plan(source:remote,target:remoteNext,active:remoteOld,qualified:missingDomain,costs:regionalCosts,
               currentBytes:9_000_000,presentationAllowance:0,limit:128*1024*1024,
               domain:regionalDomain,extent:.regional)
}
reject(.budget){
    _=try Plan(source:remote,target:remoteNext,active:remoteOld,qualified:regionalDomain,costs:regionalCosts,
               currentBytes:127*1024*1024,presentationAllowance:0,limit:128*1024*1024,
               domain:regionalDomain,extent:.regional)
}
let edgeX=19.0*64-0.05,z=18.0*64+32
precondition(Plan.crossing(x:edgeX,z:z,dx:1,dz:0,from:remote,ready:nil,extent:.regional) == .zero)
precondition(Plan.crossing(x:edgeX,z:z,dx:1,dz:0,from:remote,ready:remoteNext,extent:.regional)==SIMD2(1,0))
precondition(Plan.forward(x:1535.9,z:0,dx:1,dz:0,from:id(23,0),extent:.regional)==nil)
print("REGIONAL_HALO PASS: centers=\(regionalCenters) cardinal=\(regionalCardinal) diagonal=\(regionalDiagonal), legacy default unchanged, missing/ownership/budget held")
