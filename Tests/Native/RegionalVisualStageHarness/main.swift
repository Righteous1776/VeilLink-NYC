import Foundation
typealias S=V15RegionalVisualStage
typealias R=V15RegionalFacePack.Receipt
typealias F=V15RegionalFoundationVisual.Receipt
let k=S.Key(x:10,z:10),digest=String(repeating:"a",count:64)
func check(_ b:@autoclosure ()->Bool,_ s:String){precondition(b(),s)}
func reject(_ body:()throws->Void){do{try body();fatalError("accepted invalid budget")}catch{}}
func road(_ n:Int,_ pages:Int,_ vertices:Int,_ request:Int)->R{
    .init(key:k,triangles:n,vertices:vertices,contactCandidates:n,pageCount:pages,
          payloadBytes:pages*32+vertices*20+n*16,sourceBytes:n*86,
          requestBytes:request,terrainSHA256:digest,worldGeometrySHA256:digest)
}
func foundation(_ n:Int)->F{
    .init(key:k,terrainSHA256:digest,triangles:n,buildingTriangles:n/2,
          padTriangles:n-n/2,payloadBytes:36+n*48)
}
var tested=0
for n in [1,100,16000,100000,262144]{
    for f in [1,100,1000,10000,131072]{
        let r=road(n,(n+15999)/16000,2*n,2*1024*1024)
        let found=foundation(f)
        let base=1024*1024+r.requestBytes+r.renderBytes+found.requestBytes+found.visualBytes
        if base>S.maximumBudget || found.requestBytes>V15RegionalFoundationVisual.maximumRequest{continue}
        let p=try S.Plan(terrainRequest:1024*1024,road:r,foundation:found,budget:base)
        check(p.totalReservation==base,"exact base reservation")
        check(p.indexWorkspace>=found.visualBytes,"exact raw fallback")
        reject{_=try S.Plan(terrainRequest:1024*1024,road:r,foundation:found,budget:base-1)}
        let full=try S.Plan(terrainRequest:1024*1024,road:r,foundation:found,budget:S.maximumBudget)
        check(full.totalReservation<=S.maximumBudget && full.indexWorkspace>=p.indexWorkspace,"bounded index reservation")
        tested+=1
    }
}
reject{_=try S.Plan(terrainRequest:0,road:road(1,1,2,100),foundation:foundation(1),budget:S.maximumBudget)}
reject{_=try S.Plan(terrainRequest:1024,road:road(1,18,2,100),foundation:foundation(1),budget:S.maximumBudget)}
reject{_=try S.Plan(terrainRequest:1024,road:road(1,1,2,100),foundation:foundation(0),budget:S.maximumBudget)}
reject{_=try S.Plan(terrainRequest:1024,road:road(1,1,2,100),foundation:foundation(1),budget:Int.max)}
print("REGIONAL_VISUAL_STAGE PASS budgetCases=\(tested) conservative reservation and exact fallback")

typealias BP=S.BatchPlan
func input(_ key:S.Key,_ n:Int=100,_ f:Int=100)->S.BatchInput{
    let r=road(n,1,n*2,200000)
    let rr=R(key:key,triangles:r.triangles,vertices:r.vertices,
             contactCandidates:r.contactCandidates,pageCount:r.pageCount,
             payloadBytes:r.payloadBytes,sourceBytes:r.sourceBytes,
             requestBytes:r.requestBytes,terrainSHA256:r.terrainSHA256,
             worldGeometrySHA256:r.worldGeometrySHA256)
    let ff=F(key:key,terrainSHA256:digest,triangles:f,
             buildingTriangles:f/2,padTriangles:f-f/2,payloadBytes:36+f*48)
    return .init(key:key,terrainRequest:100000,road:rr,foundation:ff)
}
let quadrantKeys=[S.Key(x:-1,z:-1),S.Key(x:0,z:-1),
                  S.Key(x:-1,z:0),S.Key(x:0,z:0)]
let four=quadrantKeys.map{input($0)}
let minBytes=try four.reduce(0){try $0+$1.minimumPlan().totalReservation}
let old=32000
let exact=try BP(inputs:four,primaryKeys:[],existingRetainedBytes:old,budget:minBytes+old)
check(exact.totalReservation==minBytes+old,"old and all new minima reserved")
check(exact.entries.map{$0.input.key}==quadrantKeys,"preserve request order")
reject{_=try BP(inputs:four,primaryKeys:[],existingRetainedBytes:old,budget:minBytes+old-1)}
reject{_=try BP(inputs:[four[0],four[0]],primaryKeys:[],existingRetainedBytes:0,budget:S.maximumBudget)}
reject{_=try BP(inputs:four,primaryKeys:[quadrantKeys[1]],existingRetainedBytes:0,budget:S.maximumBudget)}
reject{_=try BP(inputs:[],primaryKeys:[],existingRetainedBytes:0,budget:S.maximumBudget)}
reject{_=try BP(inputs:[input(.init(x:24,z:0))],primaryKeys:[],existingRetainedBytes:0,budget:S.maximumBudget)}
reject{_=try BP(inputs:four,primaryKeys:[],existingRetainedBytes:-1,budget:S.maximumBudget)}
reject{_=try BP(inputs:four,primaryKeys:[],existingRetainedBytes:Int.max,budget:S.maximumBudget)}
let mismatch=S.BatchInput(key:quadrantKeys[1],terrainRequest:100000,
                          road:four[0].road,foundation:four[1].foundation)
reject{_=try BP(inputs:[mismatch],primaryKeys:[],existingRetainedBytes:0,budget:S.maximumBudget)}
let wrongFoundation=F(key:quadrantKeys[0],terrainSHA256:String(repeating:"b",count:64),
                      triangles:100,buildingTriangles:50,padTriangles:50,payloadBytes:4836)
let wrongDigest=S.BatchInput(key:quadrantKeys[0],terrainRequest:100000,
                             road:four[0].road,foundation:wrongFoundation)
reject{_=try BP(inputs:[wrongDigest],primaryKeys:[],existingRetainedBytes:0,budget:S.maximumBudget)}
let thirtyTwo=(0..<32).map{input(.init(x:$0%8-4,z:$0/8-2),100+$0,100+$0)}
let thirtyThree=thirtyTwo+[input(.init(x:8,z:8))]
reject{_=try BP(inputs:thirtyThree,primaryKeys:[],existingRetainedBytes:0,budget:S.maximumBudget)}
var batchCases=0
for count in [1,2,4,8,16,32] {
    let candidates=Array(thirtyTwo.prefix(count))
    let base=try candidates.reduce(0){try $0+$1.minimumPlan().totalReservation}
    for previous in [0,32000,1_000_000] {
        for surplus in [0,1,10000,1000000] {
            let cap=base+previous+surplus
            let p=try BP(inputs:candidates,primaryKeys:[],existingRetainedBytes:previous,budget:cap)
            check(p.entries.count==count,"full plan")
            check(p.totalReservation<=cap,"cumulative budget")
            check(p.totalReservation==previous+p.entries.reduce(0){$0+$1.plan.totalReservation},"reservation conservation")
            for e in p.entries {
                let minimum=try e.input.minimumPlan()
                check(e.plan.totalReservation>=minimum.totalReservation,"later minimum protected")
            }
            batchCases+=1
        }
    }
}
print("REGIONAL_VISUAL_BATCH_PLAN PASS cases=\(batchCases) identity, primary exclusion, old-retained and all-cell reservation")
