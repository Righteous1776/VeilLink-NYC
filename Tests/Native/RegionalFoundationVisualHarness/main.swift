import Foundation
typealias Pack=V15RegionalFoundationVisual
typealias Key=Pack.Key
func check(_ value:@autoclosure ()->Bool,_ label:String){precondition(value(),label)}
func reject(_ label:String,_ body:()throws->Void){
    do{try body();fatalError("accepted "+label)}catch{}
}
func trace(_ label:String){
    FileHandle.standardError.write(Data(("TRACE "+label+"\n").utf8))
}
func wordData(_ words:[UInt32])->Data{
    var d=Data()
    for w in words{
        var le=w.littleEndian
        withUnsafeBytes(of:&le){d.append(contentsOf:$0)}
    }
    return d
}
let key=Key(x:10,z:10)
let digest=String(repeating:"a",count:64)
let a=SIMD3<Float>(0,20,0),b=SIMD3<Float>(0,21,1),c=SIMD3<Float>(1,21,1)
func geo(_ p:[SIMD3<Float>])->Data{
    wordData(p.flatMap{[$0.x.bitPattern,$0.y.bitPattern,$0.z.bitPattern,Float(123).bitPattern]})
}
func payload(key:Key=key,vertices:Data=geo([a,b,c]))->Data{
    var data=Data("NYCFND01".utf8)
    data.append(wordData([UInt32(bitPattern:Int32(key.x)),UInt32(bitPattern:Int32(key.z)),1,0,0,1,0]))
    data.append(vertices)
    return data
}
let raw=payload()
let r=Pack.Receipt(key:key,terrainSHA256:digest,triangles:1,buildingTriangles:1,padTriangles:0,payloadBytes:raw.count)
let decoded=try Pack.visual(raw,receipt:r,groundCount:0,airCount:0)
check(decoded==geo([a,b,c]),"original visual")
reject("truncated"){_=try Pack.visual(Data(raw.dropLast()),receipt:r,groundCount:0,airCount:0)}
reject("wrong cell"){_=try Pack.visual(payload(key:.init(x:11,z:10)),receipt:r,groundCount:0,airCount:0)}
reject("zero face"){_=try Pack.visual(payload(vertices:geo([a,b,a])),receipt:r,groundCount:0,airCount:0)}
reject("nonfinite"){_=try Pack.visual(payload(vertices:geo([a,b,.init(1,.nan,1)])),receipt:r,groundCount:0,airCount:0)}
reject("outside"){_=try Pack.visual(payload(vertices:geo([a,b,.init(65,21,1)])),receipt:r,groundCount:0,airCount:0)}
reject("off lattice"){_=try Pack.visual(payload(vertices:geo([a,b,.init(1.00001,21,1)])),receipt:r,groundCount:0,airCount:0)}
// The suffix preserves exact source component IDs and box words.
func boxWords(_ id:UInt32,_ x:Float,_ z:Float,_ halfX:Float=3,_ halfZ:Float=4,_ yaw:Float=0)->[UInt32]{
    [id,x.bitPattern,z.bitPattern,halfX.bitPattern,halfZ.bitPattern,yaw.bitPattern]
}
let ground=boxWords(11,704,704),second=boxWords(13,650,650,2,2)
func obstacles(_ k:Key=key,groundWords:[UInt32]=ground,
               airWords:[UInt32]?=nil)->(Data,Pack.Receipt){
    var d=Data("NYCFND01".utf8)
    d.append(wordData([UInt32(bitPattern:Int32(k.x)),UInt32(bitPattern:Int32(k.z)),1,1,2,1,0]))
    d.append(geo([a,b,c]));d.append(wordData(groundWords))
    let firstAir=ground+[Float(19).bitPattern,Float(33).bitPattern]
    let secondAir=second+[Float(25).bitPattern,Float(45).bitPattern]
    d.append(wordData(airWords ?? (firstAir+secondAir)))
    return (d,.init(key:k,terrainSHA256:digest,triangles:1,buildingTriangles:1,padTriangles:0,payloadBytes:d.count))
}
trace("obstacle fixture decode begin")
let (obstacleBytes,obstacleReceipt)=obstacles()
let obstacle=try Pack.decodeObstacles(obstacleBytes,receipt:obstacleReceipt,
                                      groundIDs:[11],airIDs:[11,13],groups:[1])
trace("obstacle fixture decode passed")
check(obstacle.ground.count==1 && obstacle.air.count==2 &&
      obstacle.ground[0]==obstacle.air[0].box && obstacle.air[1].maxY==45 &&
      !obstacle.canInstallNativeObstacles,"original obstacle candidate")
reject("wrong membership"){_=try Pack.decodeObstacles(obstacleBytes,receipt:obstacleReceipt,groundIDs:[12],airIDs:[12,13],groups:[1])}
reject("unsorted membership"){_=try Pack.decodeObstacles(obstacleBytes,receipt:obstacleReceipt,groundIDs:[11],airIDs:[13,11],groups:[1])}
reject("duplicate membership"){_=try Pack.decodeObstacles(obstacleBytes,receipt:obstacleReceipt,groundIDs:[11],airIDs:[11,11],groups:[1])}
reject("group identity"){_=try Pack.decodeObstacles(obstacleBytes,receipt:obstacleReceipt,groundIDs:[11],airIDs:[11,13],groups:[])}
for words in [boxWords(11,7000,650),boxWords(11,704,704,-1,4),boxWords(11,704,704,3,4,.nan),boxWords(11,703,704)]{
    let (d,rec)=obstacles(groundWords:words)
    reject("invalid or disagreeing ground box"){_=try Pack.decodeObstacles(d,receipt:rec,groundIDs:[11],airIDs:[11,13],groups:[1])}
}
let inverted=ground+[Float(33).bitPattern,Float(19).bitPattern]+second+[Float(25).bitPattern,Float(45).bitPattern]
let (invalidAir,invalidReceipt)=obstacles(airWords:inverted)
reject("inverted air height"){_=try Pack.decodeObstacles(invalidAir,receipt:invalidReceipt,groundIDs:[11],airIDs:[11,13],groups:[1])}
trace("census tests begin")
var census=Pack.ObstacleCensus()
let emptyCensusWorkspace=census.workspaceReservation
try census.accept(obstacle)
let firstCensusWorkspace=census.workspaceReservation
check(census.cellCount==1 && census.componentCount==2 && census.groupCount==1 &&
      firstCensusWorkspace>emptyCensusWorkspace,"first census and workspace charge")
reject("duplicate cell"){try census.accept(obstacle)}
let otherReceipt=Pack.Receipt(key:.init(x:11,z:10),terrainSHA256:digest,triangles:1,buildingTriangles:1,padTriangles:0,payloadBytes:36+48+24+32)
// Only the component crossing the real shared boundary is carried here.
let shared=Pack.ObstacleCandidate(receipt:otherReceipt,ground:[obstacle.ground[0]],air:[obstacle.air[0]],groups:[1])
try census.accept(shared)
let sharedCensusWorkspace=census.workspaceReservation
check(census.cellCount==2 && census.componentCount==2 && census.groundMemberships==2 &&
      census.airMemberships==3 && sharedCensusWorkspace>firstCensusWorkspace,
      "shared component identity and cumulative workspace")
let wrongBox=Pack.ObstacleBox(id:11,x:705,z:704,halfX:3,halfZ:4,yaw:0)
let wrongAir=Pack.AirObstacle(box:wrongBox,minY:19,maxY:33)
let third=Pack.Receipt(key:.init(x:10,z:11),terrainSHA256:digest,triangles:1,buildingTriangles:1,padTriangles:0,payloadBytes:36+48+24+32)
let conflict=Pack.ObstacleCandidate(receipt:third,ground:[wrongBox],air:[wrongAir],groups:[1])
reject("cross-cell component conflict"){try census.accept(conflict)}
check(census.cellCount==2 && census.groundMemberships==2 && census.airMemberships==3 &&
      census.workspaceReservation==sharedCensusWorkspace,"atomic conflict rejection and workspace rollback")
print("REGIONAL_FOUNDATION_OBSTACLES PASS exact suffix, membership, geometry and shared IDs")

trace("census tests passed")
let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at:folder.appendingPathComponent("Cells"),withIntermediateDirectories:true)
defer{try? FileManager.default.removeItem(at:folder)}
let totals=["triangles":1,"groundMemberships":0,"airMemberships":0,"groups":1,"components":0,
            "cells":1,"sourceComponents":1,"sourceGroups":1,"heldGroups":0]
let row:[String:Any]=["x":10,"z":10,"file":"10_10.fnd","sha256":digest,"sourceTerrainSHA256":digest,
    "triangles":1,"buildingTriangles":1,"padTriangles":0,"bytes":raw.count,"groupIDs":[1],
    "groundIDs":[],"airIDs":[]]
let manifest:[String:Any]=["schema":"nyc-v15-regional-foundation-candidate.v1","status":"candidate-not-active",
    "sourceTerrainSHA256":Pack.terrainPin,"sourceTerrainVerificationSHA256":V15RegionalRoadPack.terrainVerification,
    "sourceStaticSHA256":V15RegionalRoadPack.originalStatic,"sourceMassingSHA256":Pack.originalMassing,
    "coordinateStep":8192,"gameCutFillLimitMeters":1.5,"sourceBounds":[-1536,-1536,1536,1536],
    "inheritedBounds":[-320,-320,384,320],"summary":totals,"cells":[row],"runtimeQualifiedCells":[]]
let proof:[String:Any]=["schema":"nyc-v15-regional-foundation-verification.v1","status":"foundation-candidate-verified",
    "sourceFoundationSHA256":digest,"sourceTerrainSHA256":Pack.terrainPin,"totals":totals,"runtimeQualifiedCells":[]]
let m=try JSONSerialization.data(withJSONObject:manifest)
let v=try JSONSerialization.data(withJSONObject:proof)
try m.write(to:folder.appendingPathComponent("regional-foundations.json"))
try v.write(to:folder.appendingPathComponent("verification.json"))
let file=folder.appendingPathComponent("Cells/10_10.fnd")
try raw.write(to:file)
let verify:(Data,String)->Bool={($0==m || $0==raw) && $1==digest}
let lookup:(Key)->String?={$0==key ? digest:nil}
trace("reader init begin")
let pack=try Pack(root:folder,expectedRevision:digest,expectedTotals:totals,terrainDigest:lookup,verify:verify)
trace("reader init passed")
check(pack.keys==[key] && pack.triangleCount==1,"inventory")
trace("obstacle reservation begin")
guard let obstacleRequest=try pack.obstacleRequestReservation(for:key) else{fatalError("missing obstacle reservation")}
trace("obstacle reservation passed")
check(obstacleRequest==r.requestBytes+65536+16 &&
      obstacleRequest<=Pack.maximumObstacleReservation,
      "exact manifest-derived obstacle reservation")
trace("obstacle candidate decode begin")
let obstacleResult:Pack.ObstacleCandidate?
do{
    obstacleResult=try pack.obstacleCandidate(key,budget:obstacleRequest)
}catch{
    trace("obstacle candidate threw: \\(error)")
    throw error
}
guard let emptyObstacle=obstacleResult else{
    trace("obstacle candidate returned nil")
    fatalError("missing empty obstacle candidate")
}
trace("obstacle candidate decode passed")
check(emptyObstacle.ground.isEmpty && emptyObstacle.air.isEmpty &&
      emptyObstacle.groups==[1] && emptyObstacle.retainedBytes==MemoryLayout<Int>.stride,
      "zero-obstacle exact source group")
reject("obstacle reservation one byte short"){
    _=try pack.obstacleCandidate(key,budget:obstacleRequest-1)
}
trace("visual load begin")
let loaded=try pack.load(key,budget:r.requestBytes)
trace("visual load passed")
check(loaded?.bytes==decoded && loaded?.receipt==r,"visual load")
let missing=try pack.load(.init(x:11,z:10),budget:r.requestBytes)
check(missing==nil,"missing row")
reject("budget"){_=try pack.load(key,budget:r.requestBytes-1)}
reject("parent"){_=try Pack(root:folder,expectedRevision:digest,expectedTotals:totals,terrainDigest:{_ in nil},verify:verify)}
var bad=raw;bad[bad.count-1]^=1
try bad.write(to:file)
reject("corruption"){_=try pack.load(key,budget:r.requestBytes)}
print("REGIONAL_FOUNDATION_VISUAL PASS: exact bytes, ancestry, held rows, malformed geometry and budget")


// In the retained-resource job, run the app's actual reader against the
// complete immutable producer, with real SHA-256 rather than fixture pins.
if CommandLine.arguments.count==3{
    let foundation=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
    let terrain=URL(fileURLWithPath:CommandLine.arguments[2],isDirectory:true)
    func sha(_ data:Data,_ expected:String)->Bool{
        let process=Process(),input=Pipe(),output=Pipe()
        process.executableURL=URL(fileURLWithPath:"/usr/bin/sha256sum")
        process.standardInput=input;process.standardOutput=output
        do{
            try process.run()
            try input.fileHandleForWriting.write(contentsOf:data)
            try input.fileHandleForWriting.close()
            let result=output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus==0,let text=String(data:result,encoding:.utf8) else{return false}
            return text.split(separator:" ").first.map(String.init)==expected
        }catch{
            try? input.fileHandleForWriting.close()
            if process.isRunning{process.terminate();process.waitUntilExit()}
            return false
        }
    }
    let parent=try V15RegionalTerrainPack(root:terrain,expectedRevision:Pack.terrainPin,
        expectedVerification:V15RegionalRoadPack.terrainVerification,budget:24*1024*1024,verify:sha)
    let retained=try Pack(root:foundation,expectedRevision:Pack.revision,
        expectedTotals:Pack.retainedTotals,terrainDigest:parent.meshDigest,verify:sha)
    check(retained.cellCount==1771 && retained.triangleCount==1889963,"verified retained census")
    var obstacles=Pack.ObstacleCensus()
    var readCells=0,faces=0,building=0,pads=0,bytes=0,largest=0
    var maxReceipt:Pack.Receipt?
    for key in retained.keys{
        guard let expected=retained.receipt(key) else{fatalError("missing receipt")}
        check(expected.terrainSHA256==parent.meshDigest(key),"terrain lineage")
        guard let v=try retained.load(key,budget:expected.requestBytes) else{fatalError("missing retained visual")}
        check(v.receipt==expected && v.bytes.count==expected.visualBytes,"whole visual span")
        guard let obstacle=try retained.obstacleCandidate(key,budget:32*1024*1024) else{fatalError("missing original obstacle candidate")}
        try obstacles.accept(obstacle)
        readCells+=1
        faces+=expected.triangles
        building+=expected.buildingTriangles
        pads+=expected.padTriangles
        bytes+=v.bytes.count
        largest=max(largest,expected.requestBytes)
        if maxReceipt==nil || expected.requestBytes>maxReceipt!.requestBytes{maxReceipt=expected}
    }
    check(readCells==1771 && faces==1889963 && building+pads==faces && bytes==faces*48,"actual visual census")
    check(largest<=Pack.maximumRequest,"actual request bound")
    check(obstacles.cellCount==1771 && obstacles.componentCount==13133 && obstacles.groupCount==5385 &&
          obstacles.groundMemberships==17173 && obstacles.airMemberships==19918,"retained exact obstacle census")
    print("REGIONAL_REAL_OBSTACLES PASS cells=\(obstacles.cellCount) components=\(obstacles.componentCount) ground=\(obstacles.groundMemberships) air=\(obstacles.airMemberships) groups=\(obstacles.groupCount) nativeInstallation=false")
    if let maxReceipt{
        reject("real budget"){_=try retained.load(maxReceipt.key,budget:maxReceipt.requestBytes-1)}
        let retry=try retained.load(maxReceipt.key,budget:maxReceipt.requestBytes)
        check(retry?.receipt==maxReceipt,"real retry")
    }
    var held=0
    for x in -24..<24{for z in -24..<24{
        let k=Key(x:x,z:z)
        if retained.receipt(k)==nil{
            let result=try retained.load(k,budget:Pack.maximumRequest)
            check(result==nil,"absent visual")
            held+=1
        }
    }}
    check(held==2304-readCells,"complete regional visual partition")
    print("REGIONAL_REAL_FOUNDATION PASS cells=\(readCells) faces=\(faces) building=\(building) pads=\(pads) visualBytes=\(bytes) maxRequest=\(largest) noVisualCells=\(held)")
}


// Source-emission semantics uses independently pinned manifests. These
// abstract fixtures use a byte-exact injected verifier (also on Linux).
func semanticFixtures()throws{
    let k=Key(x:11,z:10)
    let localFolder=folder.appendingPathComponent("Semantic")
    try FileManager.default.createDirectory(at:localFolder.appendingPathComponent("Cells"),withIntermediateDirectories:true)
    let pad=geo([.init(1,10,1),.init(1,10,2),.init(2,10,1)])
    let skirt=geo([.init(1,9,1),.init(1,10,1),.init(1,10,2)])
    let building=geo([.init(2,10,2),.init(2,11,3),.init(3,11,3)])
    var original=Data("NYCFND01".utf8)
    original.append(wordData([11,10,3,0,0,1,2]))
    original.append(pad);original.append(skirt);original.append(building)
    let manifestPin=String(repeating:"b",count:64)
    let cellPin=String(repeating:"c",count:64)
    let semanticPin=String(repeating:"d",count:64)
    let proofPin=String(repeating:"e",count:64)
    let padPin=String(repeating:"1",count:64)
    let skirtPin=String(repeating:"2",count:64)
    let buildingPin=String(repeating:"3",count:64)
    let semanticTotals=["pad":1,"skirt":1,"building":1]
    var newTotals=totals;newTotals["triangles"]=3
    var cellRow=row
    cellRow["x"]=11;cellRow["file"]="11_10.fnd";cellRow["sha256"]=cellPin
    cellRow["triangles"]=3;cellRow["buildingTriangles"]=1;cellRow["padTriangles"]=2
    cellRow["bytes"]=original.count
    var source=manifest
    source["summary"]=newTotals;source["cells"]=[cellRow]
    var sourceProof=proof
    sourceProof["sourceFoundationSHA256"]=manifestPin;sourceProof["totals"]=newTotals
    let sourceBytes=try JSONSerialization.data(withJSONObject:source)
    let sourceProofBytes=try JSONSerialization.data(withJSONObject:sourceProof)
    try sourceBytes.write(to:localFolder.appendingPathComponent("regional-foundations.json"))
    try sourceProofBytes.write(to:localFolder.appendingPathComponent("verification.json"))
    try original.write(to:localFolder.appendingPathComponent("Cells/11_10.fnd"))
    let tags:[String:Any]=["x":11,"z":10,"sourceCellSHA256":cellPin,"sourceTerrainSHA256":digest,
        "triangles":3,"runs":[[1,"pad",0,1],[1,"skirt",1,1],[1,"building",2,1]],
        "counts":semanticTotals,"classSHA256":["pad":padPin,"skirt":skirtPin,"building":buildingPin]]
    let sidecar:[String:Any]=["schema":Pack.semanticSchema,"sourceFoundationSHA256":manifestPin,
        "sourceTerrainSHA256":Pack.terrainPin,"sourceDomainsSHA256":digest,"cells":[tags],"totals":semanticTotals,
        "sourceEmissionCaptured":true,"retainedReplayVerified":false,"padPrecedenceQualified":false,
        "runtimeQualifiedCells":[],"defaultActivation":false,"actualIPA":false,"releaseAccepted":false]
    let sideProof:[String:Any]=["schema":Pack.semanticSchema,"sourceFoundationSHA256":manifestPin,
        "sidecarSHA256":semanticPin,"cells":1,"totals":semanticTotals,"originalPayloadsIdentical":true,
        "sourceEmissionCaptured":true,"retainedReplayVerified":true,"padPrecedenceQualified":false,
        "runtimeQualifiedCells":[],"defaultActivation":false,"actualIPA":false,"releaseAccepted":false]
    let semanticURL=localFolder.appendingPathComponent("emission.json")
    let proofURL=localFolder.appendingPathComponent("semantic-proof.json")
    var authenticated=[manifestPin:sourceBytes,cellPin:original,padPin:pad,skirtPin:skirt,buildingPin:building]
    let reader=try Pack(root:localFolder,expectedRevision:manifestPin,expectedTotals:newTotals,
        terrainDigest:{$0==k ? digest:nil},verify:{authenticated[$1]==$0})
    func write(_ a:[String:Any],_ b:[String:Any])throws{
        let s=try JSONSerialization.data(withJSONObject:a)
        let p=try JSONSerialization.data(withJSONObject:b)
        authenticated[semanticPin]=s;authenticated[proofPin]=p
        try s.write(to:semanticURL);try p.write(to:proofURL)
    }
    func load()throws->Pack.SemanticCatalog{
        try reader.loadSemanticCatalog(sidecar:semanticURL,proof:proofURL,
            expectedSidecar:semanticPin,expectedProof:proofPin)
    }
    try write(sidecar,sideProof)
    let catalog=try load()
    check(catalog.keys==[k] && catalog.totals==semanticTotals && !catalog.canActivateDefaultWorld,"semantic inventory")
    guard let budget=try reader.platformReservation(k,catalog:catalog),
          let platform=try reader.platformCandidate(k,catalog:catalog,budget:budget)
    else{fatalError("missing platform")}
    let positions=[SIMD3<Float>(705,10,641),.init(705,10,642),.init(706,10,641)]
    let expected=wordData(positions.flatMap{[$0.x.bitPattern,$0.y.bitPattern,$0.z.bitPattern]})
    check(platform.positions==expected && platform.padGroups==[1] && platform.padTriangles==1 &&
          platform.skirtTriangles==1 && platform.buildingTriangles==1 &&
          platform.retainedBytes<=budget && !platform.canInstallNativeContact &&
          !platform.padPrecedenceQualified,"exact source pad projection")
    reject("platform budget"){_=try reader.platformCandidate(k,catalog:catalog,budget:budget-1)}
    reject("cross reader catalog"){_=try pack.platformReservation(k,catalog:catalog)}
    reject("wrong sidecar pin"){
        _=try reader.loadSemanticCatalog(sidecar:semanticURL,proof:proofURL,
            expectedSidecar:cellPin,expectedProof:proofPin)
    }
    for field in ["defaultActivation","actualIPA","releaseAccepted","padPrecedenceQualified","retainedReplayVerified"]{
        var bad=sidecar;bad[field]=true
        try write(bad,sideProof)
        reject("invalid semantic scope "+field){_=try load()}
    }
    var unverified=sideProof;unverified["originalPayloadsIdentical"]=false
    try write(sidecar,unverified)
    reject("missing reproduction proof"){_=try load()}
    for runs in [[[1,"pad",0,1],[1,"skirt",2,1],[1,"building",2,1]],
                 [[2,"pad",0,1],[2,"skirt",1,1],[2,"building",2,1]],
                 [[1,"pad",0,1],[1,"pad",1,1],[1,"building",2,1]]] as [[[Any]]]{
        var changed=tags;changed["runs"]=runs
        var bad=sidecar;bad["cells"]=[changed]
        try write(bad,sideProof)
        reject("invalid semantic ordinals or groups"){_=try load()}
    }
    var wrongHash=tags
    wrongHash["classSHA256"]=["pad":skirtPin,"skirt":padPin,"building":buildingPin]
    var wrong=sidecar;wrong["cells"]=[wrongHash]
    try write(wrong,sideProof)
    let wrongCatalog=try load()
    reject("class hash mismatch"){_=try reader.platformCandidate(k,catalog:wrongCatalog,budget:budget)}
    // Relabel a sloping/vertical skirt as a pad even with matching class
    // hashes. Geometry validation remains independent of provenance.
    var wrongPlane=tags
    wrongPlane["runs"]=[[1,"skirt",0,1],[1,"pad",1,1],[1,"building",2,1]]
    wrongPlane["classSHA256"]=["pad":skirtPin,"skirt":padPin,"building":buildingPin]
    wrong["cells"]=[wrongPlane]
    try write(wrong,sideProof)
    let badPlane=try load()
    reject("vertical platform"){_=try reader.platformCandidate(k,catalog:badPlane,budget:budget)}
    print("V15_FOUNDATION_SEMANTIC_FIXTURES PASS sourceOrder=true originalClassHashes=true nativeActivation=false")
}
try semanticFixtures()
