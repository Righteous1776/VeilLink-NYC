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

typealias Layout=S.FrameLayout
let layout=try Layout(keys:Array(quadrantKeys.reversed()),primaryKeys:[])
check(layout.placements.count==4 && layout.edges.count==4,"square cardinal edges")
check(layout.widthMeters==128 && layout.depthMeters==128,"world extent")
check(layout.minimumX == -1 && layout.minimumZ == -1,"signed anchor")
reject{_=try Layout(keys:[quadrantKeys[0],quadrantKeys[3]],primaryKeys:[])}
reject{_=try Layout(keys:[quadrantKeys[0],quadrantKeys[0]],primaryKeys:[])}
reject{_=try Layout(keys:quadrantKeys,primaryKeys:[quadrantKeys[2]])}
reject{_=try Layout(keys:[.init(x:24,z:0)],primaryKeys:[])}
reject{_=try Layout(keys:[],primaryKeys:[])}
var layouts=0
for x in -24..<24 {
    for z in -24..<24 {
        let a=S.Key(x:x,z:z)
        for b in [S.Key(x:x+1,z:z),S.Key(x:x,z:z+1)] where b.valid {
            let l=try Layout(keys:[b,a],primaryKeys:[])
            check(l.edges.count==1 && l.edges[0].lower==a && l.edges[0].upper==b,"unique oriented edge")
            let e=l.edges[0]
            let acrossX=e.axis == .x
            let localA=SIMD3<Float>(acrossX ? 64:23,12,acrossX ? 23:64)
            let localB=SIMD3<Float>(acrossX ? 0:23,12,acrossX ? 23:0)
            let wa=try l.worldPoint(key:a,local:localA)
            let wb=try l.worldPoint(key:b,local:localB)
            check(wa==wb,"signed world seam position")
            check(l.placement(a)?.offsetX==0 && l.placement(a)?.offsetZ==0,"lower origin")
            check(l.placement(b)?.offsetX==(acrossX ? 64:0),"x offset")
            check(l.placement(b)?.offsetZ==(acrossX ? 0:64),"z offset")
            layouts+=1
        }
    }
}
func terrainCell(_ key:S.Key,_ p:[SIMD3<Float>])->V15RegionalTerrainPack.Cell{
    .init(key:key,inherited:false,sourceTileSHA256:digest,vertices:p,indices:[])
}
for edge in layout.edges{
    let x=edge.axis == .x
    func points(_ boundary:Float,_ heights:[Float])->[SIMD3<Float>]{
        heights.enumerated().map{i,h in
            .init(x ? boundary:Float(i),h,x ? Float(i):boundary)
        }
    }
    let a=terrainCell(edge.lower,points(64,[1,2,3]))
    let b=terrainCell(edge.upper,points(0,[1,2,3]))
    let full=try S.compareSeam(edge,lower:a,upper:b)
    check(full.samplesAgree && full.matchedSamples==3 && full.maximumHeightDelta==0,"exact seam")
    let uneven=terrainCell(edge.upper,points(0,[1,2.125,3]))
    let mismatch=try S.compareSeam(edge,lower:a,upper:uneven)
    check(!mismatch.samplesAgree && mismatch.unequalHeights==1 && mismatch.maximumHeightDelta==0.125,"unequal seam")
    let shorter=terrainCell(edge.upper,points(0,[1,2]))
    let gap=try S.compareSeam(edge,lower:a,upper:shorter)
    check(!gap.samplesAgree && gap.unmatchedSamples==1,"sample gap retained")
    let bad=terrainCell(edge.upper,points(0,[1,.nan,3]))
    reject{_=try S.compareSeam(edge,lower:a,upper:bad)}
    reject{_=try S.compareSeam(edge,lower:b,upper:a)}
    let conflict=terrainCell(edge.lower,points(64,[1,2,3])+points(64,[9]))
    reject{_=try S.compareSeam(edge,lower:conflict,upper:b)}
}
print("REGIONAL_FRAME_LAYOUT PASS cardinalPairs=\(layouts)")


// Exercise the same preflight used by the compact catalog before any IO.
// Distinct old/new residency generations are never joined across a gap.
typealias Transition=V15RegionalCandidateCatalog.TransitionLayout
typealias Catalog=V15RegionalCandidateCatalog
let protected=Catalog.inheritedKeys
check(protected.count==110,"all inherited primary cells protected")
let left=S.Key(x:-1,z:-8),right=S.Key(x:0,z:-8)
let below=S.Key(x:-1,z:-7),diagonal=S.Key(x:0,z:-7)
let across=try Transition(old:[left,below],next:[right,diagonal],primary:protected)
check(across.shared.isEmpty && across.departing==Set([left,below]) &&
      across.arriving==Set([right,diagonal]) && across.requiresBridge,
      "old/new residency partition")
check(across.bridgeEdges.count==2,"all bridge edges included")
for edge in across.bridgeEdges{
    check(edge.axis == .x && edge.lower.x == -1 && edge.upper.x==0 &&
          edge.lower.z==edge.upper.z,"canonical cross-sector edge")
}
let backwards=try Transition(old:[diagonal,right],next:[below,left],primary:protected)
check(backwards.bridgeEdges==across.bridgeEdges,"reverse route identical bridge topology")
let overlapping=try Transition(old:[left,right],next:[right,diagonal],primary:protected)
check(overlapping.shared==Set([right]) && overlapping.departing==Set([left]) &&
      overlapping.arriving==Set([diagonal]) && !overlapping.requiresBridge &&
      overlapping.bridgeEdges.isEmpty,"shared identity instead of manufactured bridge")
let identical=try Transition(old:[left],next:[left],primary:protected)
check(identical.shared==Set([left]) && identical.departing.isEmpty &&
      identical.arriving.isEmpty,"idempotent residency")
reject{_=try Transition(old:[left],next:[diagonal],primary:protected)}
reject{_=try Transition(old:[left,left],next:[right],primary:protected)}
reject{_=try Transition(old:[left],next:[right,right],primary:protected)}
reject{_=try Transition(old:[],next:[right],primary:protected)}
reject{_=try Transition(old:[left],next:[],primary:protected)}
reject{_=try Transition(old:[.init(x:0,z:0)],next:[right],primary:protected)}
reject{_=try Transition(old:[left],next:[right],primary:protected.union([right]))}
reject{_=try Transition(old:[left,diagonal],next:[right],primary:protected)}
var bridgeCases=0
for x in -24..<24{
    for z in -24..<24{
        let a=S.Key(x:x,z:z)
        guard !protected.contains(a) else{continue}
        for b in [S.Key(x:x+1,z:z),S.Key(x:x,z:z+1)] where b.valid && !protected.contains(b){
            let p=try Transition(old:[a],next:[b],primary:protected)
            let q=try Transition(old:[b],next:[a],primary:protected)
            check(p.requiresBridge && q.requiresBridge &&
                  p.bridgeEdges==q.bridgeEdges && p.bridgeEdges.count==1,
                  "bidirectional canonical adjacent edge")
            check(p.bridgeEdges[0].lower==a && p.bridgeEdges[0].upper==b,
                  "signed coordinate orientation")
            bridgeCases+=1
        }
    }
}
// Actual triangle topology (not merely a list of matching samples) is
// required by the catalog's connected stage.
func fullTile(_ key:S.Key,height:Float=20)->V15RegionalTerrainPack.Cell{
    .init(key:key,inherited:false,sourceTileSHA256:digest,
        vertices:[.init(0,height,0),.init(64,height,0),
                  .init(0,height,64),.init(64,height,64)],
        indices:[0,3,1,0,2,3])
}
let pairLayout=try S.FrameLayout(keys:[left,right],primaryKeys:protected)
let seamProof=try Catalog.checkedSeams(layout:pairLayout,cells:[
    left:fullTile(left),right:fullTile(right)
])
check(seamProof.count==1 && seamProof[0].comparison.fullyConnected &&
      seamProof[0].comparison.sharedMeters==64,"full indexed edge")
reject{_=try Catalog.checkedSeams(layout:pairLayout,cells:[left:fullTile(left)])}
reject{_=try Catalog.checkedSeams(layout:pairLayout,cells:[
    left:fullTile(left),right:fullTile(left)
])}
reject{_=try Catalog.checkedSeams(layout:pairLayout,cells:[
    left:fullTile(left),right:fullTile(right,height:21)
])}
let gap=V15RegionalTerrainPack.Cell(key:right,inherited:false,sourceTileSHA256:digest,
    vertices:[.init(0,20,0),.init(64,20,0),.init(0,20,32),.init(64,20,32)],
    indices:[0,3,1,0,2,3])
reject{_=try Catalog.checkedSeams(layout:pairLayout,cells:[left:fullTile(left),right:gap])}
let subdivided=V15RegionalTerrainPack.Cell(key:right,inherited:false,sourceTileSHA256:digest,
    vertices:[.init(0,20,0),.init(64,20,0),.init(0,20,32),.init(64,20,32),
              .init(0,20,64),.init(64,20,64)],
    indices:[0,3,1,0,2,3,2,5,3,2,4,5])
reject{_=try Catalog.checkedSeams(layout:pairLayout,cells:[left:fullTile(left),right:subdivided])}
let square=try S.FrameLayout(keys:[left,right,below,diagonal],primaryKeys:protected)
let all=try Catalog.checkedSeams(layout:square,cells:Dictionary(uniqueKeysWithValues:
    [left,right,below,diagonal].map{($0,fullTile($0))}))
check(all.count==4 && all.allSatisfy{$0.comparison.fullyConnected},
      "four-cell actual topology")
print("V15_REGIONAL_TRANSITION_PREFLIGHT PASS adjacentPairs=\(bridgeCases) old-new identity, exact indexed seam, primary exclusion and gap rejection")
