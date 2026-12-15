import Foundation
import CryptoKit

// Independently reconstruct every platform coordinate from retained
// visual bytes and source-emission ordinal ranges. The native candidate
// reader validates the original foundation and class digests first.
// No gameplay actor, live collision owner or precedence is installed.
typealias Pack=V15RegionalFoundationVisual
typealias Key=Pack.Key
enum Invalid:Error{case arguments,identity,extent,budget}
func check(_ ok:@autoclosure ()->Bool,_ label:String){
    let value=ok()
    if !value{FileHandle.standardError.write(Data(("FOUNDATION_SEMANTICS_FAIL "+label+"\n").utf8))}
    precondition(value,label)
}
struct Manifest:Decodable{
    let cells:[Pack.SemanticRow]
    let totals:[String:Int]
}
func digest(_ data:Data)->String{
    SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()
}
let args=CommandLine.arguments
guard args.count==7 else{throw Invalid.arguments}
let retained=URL(fileURLWithPath:args[1],isDirectory:true)
let terrain=try V15RegionalTerrainPack(root:URL(fileURLWithPath:args[2],isDirectory:true),
    expectedRevision:V15RegionalRoadPack.terrainPin,expectedVerification:V15RegionalRoadPack.terrainVerification)
let sidecar=URL(fileURLWithPath:args[3])
let proof=URL(fileURLWithPath:args[4])
let expectedSidecar=args[5],expectedProof=args[6]
let reader=try Pack(root:retained,terrain:terrain)
let catalog=try reader.loadSemanticCatalog(sidecar:sidecar,proof:proof,
    expectedSidecar:expectedSidecar,expectedProof:expectedProof)
let rawManifest=try Data(contentsOf:sidecar)
check(digest(rawManifest)==expectedSidecar,"independent sidecar identity")
let manifest=try JSONDecoder().decode(Manifest.self,from:rawManifest)
let entries=Dictionary(uniqueKeysWithValues:manifest.cells.map{($0.key,$0)})
check(catalog.keys==reader.keys && catalog.totals==manifest.totals &&
      catalog.keys.count==1771 && !catalog.canActivateDefaultWorld,"original complete cell coverage")
var totals=["pad":0,"skirt":0,"building":0]
var hashes=[Key:String]()
var groups=Set<Int>()
var largestReservation=0,largestRetained=0,projectedBytes=0
var combined=SHA256()
for key in catalog.keys{
    guard let row=entries[key],let budget=try reader.platformReservation(key,catalog:catalog),
          let candidate=try reader.platformCandidate(key,catalog:catalog,budget:budget)
    else{throw Invalid.identity}
    let raw=try Data(contentsOf:retained.appendingPathComponent("Cells/\(key.x)_\(key.z).fnd"))
    check(digest(raw)==row.sourceCellSHA256,"independent original cell SHA")
    var expected=Data(capacity:candidate.positions.count)
    var localGroups=Set<Int>()
    // Deliberately use byte assembly rather than the reader's pointer
    // traversal. No changes to the original order or vertex winding.
    for run in row.runs where run.kind == .pad{
        localGroups.insert(run.group)
        for face in run.first..<(run.first+run.count){
            for vertex in 0..<3{
                for axis in 0..<3{
                    let at=36+face*48+vertex*16+axis*4
                    let bits=(0..<4).reduce(UInt32(0)){v,i in v | (UInt32(raw[at+i]) << (8*i))}
                    let p=Float(bitPattern:bits)
                    let world=axis==0 ? p+Float(key.x)*64 : axis==2 ? p+Float(key.z)*64:p
                    let w=world.bitPattern
                    for i in 0..<4{expected.append(UInt8(truncatingIfNeeded:w >> (8*i)))}
                }
            }
        }
    }
    check(candidate.positions==expected && candidate.padGroups==localGroups.sorted() &&
          candidate.padTriangles==row.counts["pad"] &&
          candidate.skirtTriangles==row.counts["skirt"] &&
          candidate.buildingTriangles==row.counts["building"] &&
          candidate.retainedBytes<=budget && candidate.reservation==budget &&
          candidate.sourceSemanticSHA256==expectedSidecar &&
          !candidate.canInstallNativeContact && !candidate.padPrecedenceQualified,
          "independent platform bytes/counts")
    for kind in Pack.SurfaceKind.allCases{totals[kind.rawValue,default:0]+=row.counts[kind.rawValue,default:0]}
    groups.formUnion(localGroups)
    hashes[key]=digest(expected)
    combined.update(data:expected)
    largestReservation=max(largestReservation,budget)
    largestRetained=max(largestRetained,candidate.retainedBytes)
    projectedBytes+=expected.count
    if hashes.count%256==0{print("V15_FOUNDATION_SEMANTIC_REPLAY cells=\(hashes.count)")}
}
check(totals==manifest.totals && totals.values.reduce(0,+)==1889963 &&
      projectedBytes==totals["pad",default:0]*36,"full original class census")
for key in catalog.keys.reversed(){
    guard let budget=try reader.platformReservation(key,catalog:catalog),
          let replay=try reader.platformCandidate(key,catalog:catalog,budget:budget)
    else{throw Invalid.identity}
    check(digest(replay.positions)==hashes[key],"reverse exact projection")
}
let logical=combined.finalize().map{String(format:"%02x",$0)}.joined()
print("V15_FOUNDATION_SEMANTIC_NATIVE PASS cells=\(hashes.count) reverse=\(hashes.count) pad=\(totals["pad",default:0]) skirt=\(totals["skirt",default:0]) building=\(totals["building",default:0]) groups=\(groups.count) projectedBytes=\(projectedBytes) maxReservation=\(largestReservation) maxRetained=\(largestRetained) sha256=\(logical) padPrecedence=false defaultActivation=false")
