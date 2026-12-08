import Foundation

private struct Catalog:Decodable{
    let schema,status:String
    let nearCells,farCells:Int
    let rows:[Row]
}
private struct Row:Decodable{
    let x,z:Int32
    let kind,finalLimit,staging,triangles:Int
}
func key(_ x:Int32,_ z:Int32,_ kind:V15RoadResourceKind)->V15RoadResourceKey{
    .init(cell:.init(x:x,z:z),kind:kind)
}
func verifyAdversarial(){
    let a=key(0,0,.near),b=key(0,0,.far),c=key(0,0,.contact),d=key(1,0,.near)
    let specs=[a,b,c,d].reduce(into:[V15RoadResourceKey:V15RoadResourceSpec]()){$0[$1] = .init(finalLimit:20,staging:10)}
    var s=V15RoadStreamLedger(budget:100,catalog:specs)!
    func demand(_ required:Set<V15RoadResourceKey>,_ optional:[V15RoadResourceKey])->V15RoadStreamDemand{
        .init(required:required,optional:optional,missing:[],valid:true)
    }
    s.reconcile(demand([c,a],[]))
    let first=s.begin()!
    precondition(first.key==c && s.charged==30)
    precondition(!s.complete(first,actualBytes:21) && s.pending==first)
    precondition(s.complete(first,actualBytes:20))
    let second=s.begin()!
    precondition(second.key==a && s.complete(second,actualBytes:20) && s.ready)
    precondition(s.submit(frame:1,tokens:Set(s.drawables.map(\.token))))
    s.reconcile(demand([], [b]))
    precondition(!s.ready && s.retiring==20 && s.drawables.first?.key==a)
    let replacement=s.begin()!
    precondition(replacement.key==b && s.complete(replacement,actualBytes:20))
    precondition(s.drawables.first?.key==b && s.retiring==40)
    precondition(!s.acknowledgeRelease(second.token))
    precondition(s.finish(frame:1))
    precondition(s.releasable.count==2)
    for r in s.releasable{precondition(s.acknowledgeRelease(r.token))}
    precondition(s.charged==20)
    s.reconcile(demand([d],[]))
    let stale=s.begin()!
    s.reconcile(demand([a],[]))
    precondition(s.pending==stale && s.charged==50)
    precondition(!s.complete(stale,actualBytes:20) && s.pending==nil && s.retiring==40)
    precondition(!s.complete(stale,actualBytes:20))
    for r in s.releasable{precondition(s.acknowledgeRelease(r.token))}
    let retry=s.begin()!
    precondition(s.fail(retry) && s.begin()==nil && !s.ready)
    s.reconcile(demand([a],[b])) // duplicate near/far same cell: invalid
    precondition(!s.demand.valid)
    precondition(!s.submit(frame:2,tokens:[999]))
}
verifyAdversarial()
let file=URL(fileURLWithPath:CommandLine.arguments[1])
private let input=try JSONDecoder().decode(Catalog.self,from:Data(contentsOf:file))
precondition(input.schema=="nyc-v15-road-stream-catalog.v1" && input.status=="diagnostic-only")
var catalog=[V15RoadResourceKey:V15RoadResourceSpec](),triangles=[V15RoadResourceKey:Int]()
for r in input.rows{
    let k=key(r.x,r.z,V15RoadResourceKind(rawValue:r.kind)!)
    precondition(catalog[k]==nil && r.triangles>0)
    catalog[k] = .init(finalLimit:r.finalLimit,staging:r.staging);triangles[k]=r.triangles
}
precondition(catalog.count==input.nearCells*2+input.farCells)
var planner=V15RoadStreamPlanner(catalog:catalog)
var ledger=V15RoadStreamLedger(catalog:catalog)!
var frame:UInt64=0
var peak=0,loads=0,releases=0,ready=0,missing=0,budgetHeld=0,farFrames=0,farTriangles=0,nearEquivalent=0
func observe(){precondition(ledger.charged<=ledger.budget);peak=max(peak,ledger.charged)}
func drain(){
    for r in ledger.releasable{precondition(ledger.acknowledgeRelease(r.token));releases+=1}
}
for z in -3...3{for i in -3...3{
    let x=(z+3)%2==0 ? i:-i
    let demand=planner.demand(x:Double(x*64+32),z:Double(z*64+32))
    ledger.reconcile(demand);observe()
    // Deliberately keep previous frame in flight through reconciliation.
    if frame>0{precondition(ledger.finish(frame:frame))}
    drain()
    for _ in 0..<300{
        if let l=ledger.begin(){
            observe()
            precondition(ledger.complete(l,actualBytes:l.finalLimit));loads+=1
            observe();drain()
        }else if !ledger.releasable.isEmpty{drain()}
        else{break}
    }
    if ledger.ready{ready+=1}
    else if !demand.missing.isEmpty{missing+=1}
    else{budgetHeld+=1}
    let draw=ledger.drawables
    precondition(Set(draw.map{ $0.key.cell }).count==draw.count)
    let far=draw.filter{$0.key.kind == .far}
    if !far.isEmpty{farFrames+=1}
    for r in far{
        farTriangles+=triangles[r.key]!
        nearEquivalent+=triangles[.init(cell:r.key.cell,kind:.near)]!
    }
    frame+=1;precondition(ledger.submit(frame:frame,tokens:Set(draw.map(\.token))))
    observe()
}}
ledger.reconcile(.init(required:[],optional:[],missing:[],valid:false))
precondition(ledger.finish(frame:frame));drain()
precondition(ledger.charged==0 && ledger.pending==nil && ready+missing+budgetHeld==49)
print("V15 road stream actual catalog cells=\(input.nearCells) paired=\(input.farCells) positions=49 ready=\(ready) missing=\(missing) budgetHeld=\(budgetHeld) loads=\(loads) releases=\(releases) peakReservation=\(peak) farFrames=\(farFrames) farTriangles=\(farTriangles) nearEquivalent=\(nearEquivalent) stale/fence/rollback PASS")
