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
