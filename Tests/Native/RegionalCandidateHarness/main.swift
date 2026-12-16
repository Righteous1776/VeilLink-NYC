import Foundation
import CryptoKit
#if V15_NATIVE_STAGE_HARNESS
import Metal
#endif

// The actual app-side catalog is opened from a minimal offline staging
// directory. No raw road page directory is present. The result is CPU
// visual evidence only, never a render/contact or traversal receipt.
typealias Catalog=V15RegionalCandidateCatalog
typealias Key=Catalog.Key
typealias Sector=Catalog.Sector
typealias Stage=V15RegionalVisualStage
typealias Batch=Catalog.ConnectedBatch
typealias Side=V15TerrainBoundaryTopology.Side
enum Failure:Error{case args,inventory,missing,budget,coverage}
func check(_ value:@autoclosure ()->Bool,_ label:String){
    let accepted=value()
    if !accepted{FileHandle.standardError.write(Data(("REGIONAL_ASSERTION_FAIL "+label+"\n").utf8))}
    precondition(accepted,label)
}
func reject(_ label:String,_ body:()throws->Void){
    do{try body();fatalError("accepted "+label)}catch{}
}
func expect(_ expected:Catalog.Invalid,_ label:String,_ body:()throws->Void){
    do{try body();fatalError("accepted "+label)}
    catch let error as Catalog.Invalid{check(error==expected,label+" rejection")}
    catch{fatalError(label+" unexpected error \(error)")}
}
struct Receipt:Decodable{
    struct Member:Decodable{
        let path,sha256:String
        let bytes:Int
    }
    let schema,status,inventorySHA256:String
    let terrainCells,primaryCells,roadCells,foundationCells,jointVisualCandidates:Int
    let memberCount,candidateBytes:Int
    let sourceRoadPageBytesNotDuplicated:Int
    let runtimeQualifiedCells:[Key]
    let actualIPA,releaseAccepted,dependencyClosureAccepted:Bool
    let members:[Member]
}
func hash(_ url:URL)throws->String{
    let handle=try FileHandle(forReadingFrom:url)
    defer{try? handle.close()}
    var sha=SHA256()
    while let data=try handle.read(upToCount:1024*1024),!data.isEmpty{sha.update(data:data)}
    return sha.finalize().map{String(format:"%02x",$0)}.joined()
}
let args=CommandLine.arguments
guard [3,4,7].contains(args.count) else{throw Failure.args}
let root=URL(fileURLWithPath:args[1],isDirectory:true)
let receiptURL=URL(fileURLWithPath:args[2])
let receipt=try JSONDecoder().decode(Receipt.self,from:Data(contentsOf:receiptURL))
check(receipt.schema=="nyc-v15-regional-compact-candidate.v1" &&
      receipt.status=="visual-candidate-not-active" && receipt.runtimeQualifiedCells.isEmpty &&
      !receipt.actualIPA && !receipt.releaseAccepted && !receipt.dependencyClosureAccepted,
      "candidate scope")
check(receipt.terrainCells==2259 && receipt.primaryCells==110 &&
      receipt.roadCells==2063 && receipt.foundationCells==1771,"original counts")
var memberNames=Set<String>(),memberBytes=0
for row in receipt.members{
    let parts=row.path.split(separator:"/",omittingEmptySubsequences:false)
    check(!parts.isEmpty && parts.allSatisfy{!$0.isEmpty && $0 != "." && $0 != ".."} &&
          !row.path.hasPrefix("/") && !row.path.contains("\\"),"safe candidate path")
    check(memberNames.insert(row.path).inserted,"duplicate member")
    let url=root.appendingPathComponent(row.path)
    let attrs=try FileManager.default.attributesOfItem(atPath:url.path)
    check(attrs[.type] as? FileAttributeType == .typeRegular &&
          (attrs[.size] as? NSNumber)?.intValue==row.bytes,"candidate member extent")
    let observed=try hash(url)
    check(observed==row.sha256,"candidate member digest")
    memberBytes+=row.bytes
    if row.path.hasPrefix("RoadAncestry/"){
        check(row.path.hasSuffix("/regional-roads.json"),"no duplicated raw pages")
    }
}
check(memberNames.count==receipt.memberCount && memberBytes==receipt.candidateBytes,
      "candidate inventory totals")
guard let enumerator=FileManager.default.enumerator(at:root,
    includingPropertiesForKeys:[.isRegularFileKey,.isDirectoryKey,.isSymbolicLinkKey]) else{throw Failure.inventory}
var actual=Set<String>()
for case let url as URL in enumerator{
    let attrs=try FileManager.default.attributesOfItem(atPath:url.path)
    if attrs[.type] as? FileAttributeType == .typeDirectory{continue}
    guard attrs[.type] as? FileAttributeType == .typeRegular,
          url.path.hasPrefix(root.path+"/") else{throw Failure.inventory}
    actual.insert(String(url.path.dropFirst(root.path.count+1)))
}
check(actual==memberNames,"no missing or extra staged bytes")
let catalog=try Catalog(root:root)
// Two independently measured complete transports. Do not accept a
// mixture of arbitrary stored sizes just because its logical size matches.
let expectedOld=["Terrain/mesh.bin":29056393,"RoadVisual/ne/pages.bin":93248087,
    "RoadVisual/nw/pages.bin":96606300,"RoadVisual/se/pages.bin":94789095,
    "RoadVisual/sw/pages.bin":102283274]
let expectedPredictive=["Terrain/mesh.bin":19384320,"RoadVisual/ne/pages.bin":72453193,
    "RoadVisual/nw/pages.bin":73656378,"RoadVisual/se/pages.bin":73880459,
    "RoadVisual/sw/pages.bin":77867229]
let transportSizes=Dictionary(uniqueKeysWithValues:receipt.members.filter{
    expectedOld[$0.path] != nil
}.map{($0.path,$0.bytes)})
check((transportSizes==expectedOld || transportSizes==expectedPredictive) &&
      catalog.compactBytes==transportSizes.values.reduce(0,+) &&
      catalog.logicalBytes==2394668816,"measured complete shared transport payload")
print("V15_REGIONAL_TRANSPORT_VERSION PASS predictive=\(transportSizes==expectedPredictive) stored=\(catalog.compactBytes)")
check(catalog.primaryKeys.count==110,"protected inherited primary ownership")
let coverage=catalog.coverage()
check(coverage.statuses.count==2304 && coverage.primary==110,"complete regional review")
check(coverage.ready<=receipt.jointVisualCandidates && coverage.ready>0,"joint source availability")
check(coverage.ready+coverage.primary+coverage.unavailable==2304,"availability partition")
let reasons=coverage.statuses.reduce(into:[String:Int]()){out,row in
    out[String(describing:row.availability),default:0]+=1
}
print("V15_REGIONAL_CANDIDATE_INVENTORY PASS members=\(memberNames.count) bytes=\(memberBytes) ready=\(coverage.ready) primary=\(coverage.primary) unavailable=\(coverage.unavailable) reasons=\(reasons) sourcePageBytesNotDuplicated=\(receipt.sourceRoadPageBytesNotDuplicated)")
let inherited=Key(x:0,z:0)
check(catalog.status(inherited).availability == .primary,"primary exclusion cannot be removed")
check(catalog.status(.init(x:24,z:0)).availability == .outside,"outside cell denied")
let ready=Set(coverage.statuses.filter{$0.availability == .ready}.map{$0.key})
let cap=Stage.maximumBudget
let ordered=ready.sorted{($0.x,$0.z)<($1.x,$1.z)}
func sector(_ k:Key)->Sector?{Sector.allCases.first{$0.contains(k)}}
var pair:(Key,Key)?
var noncross:(Key,Key)?
for key in ordered{
    for side in [Side.east,Side.south]{
        let next=side.neighbor(of:key)
        guard ready.contains(next),let a=try catalog.terrain.load(key),
              let b=try catalog.terrain.load(next) else{continue}
        let pa=try V15TerrainBoundaryTopology.perimeter(a)
        let pb=try V15TerrainBoundaryTopology.perimeter(b)
        let proof=try V15TerrainBoundaryTopology.compare(pa,side:side,right:pb)
        guard proof.fullyConnected else{continue}
        if sector(key) != sector(next){
            pair=(key,next);break
        }else if noncross==nil{noncross=(key,next)}
    }
    if pair != nil{break}
}
guard let (a,b)=pair,sector(a) != sector(b) else{throw Failure.coverage}
catalog.terrain.trim()
let first=try catalog.prepareConnected(keys:[a],budget:cap)
check(first.keys==[a] && !first.canActivateDefaultWorld,"first immutable candidate")
let merged=try catalog.prepareConnected(keys:[a,b],previous:first,budget:cap)
check(merged.keys==[a,b] && merged.seams.count==1 &&
      merged.completeTerrainEdges && !merged.canActivateDefaultWorld,"exact cross-sector candidate seam")
check(merged.visual.plan.existingRetainedBytes==first.visual.retainedBytes &&
      merged.transitionPriorRetainedBytes==first.visual.retainedBytes &&
      merged.totalVisualStagingBytes==merged.visual.retainedBytes+first.visual.retainedBytes &&
      merged.visual.plan.totalReservation<=cap,"old/new combined charge")
let returned=try catalog.prepareConnected(keys:[b],previous:first,budget:cap)
check(returned.keys==[b] && returned.transitionSeams.count==1 &&
      returned.completeTerrainEdges &&
      returned.transitionPriorRetainedBytes==first.visual.retainedBytes,
      "adjacent nonoverlapping replacement retains prior visual charge")
let reverse=try catalog.prepareConnected(keys:[a],previous:returned,budget:cap)
check(reverse.keys==[a] && reverse.transitionSeams.count==1 &&
      reverse.transitionPriorRetainedBytes==returned.visual.retainedBytes,
      "reverse replacement retains current predecessor charge")
check(first.keys==[a] && first.visual.retainedBytes>0,"old candidate preserved")
reject("duplicate keys"){_=try catalog.prepareConnected(keys:[a,a],budget:cap)}
reject("primary collision"){_=try catalog.prepareConnected(keys:[inherited],budget:cap)}
reject("inadequate budget"){
    _=try catalog.prepareConnected(keys:[a,b],previous:first,budget:first.visual.retainedBytes)
}
let far=ordered.first{abs($0.x-a.x)+abs($0.z-a.z)>5}
if let far{
    expect(.disconnected,"nonadjacent jump"){
        _=try catalog.prepareConnected(keys:[far],previous:first,budget:cap)
    }
}
let extra=try Catalog(root:root,additionalPrimary:[a])
check(extra.status(a).availability == .primary && extra.primaryKeys.count==111,"additional primary restriction")
expect(.identity,"foreign previous candidate"){
    _=try extra.prepareConnected(keys:[b],previous:first,budget:cap)
}
let ancestry=try V15RegionalRoadPack(root:root.appendingPathComponent("RoadAncestry/"+sector(a)!.rawValue),
    sector:sector(a)!,originalIndex:root.appendingPathComponent("world-static.index.json"),
    terrain:catalog.terrain,ancestryOnly:true)
check(ancestry.ancestryOnly && ancestry.receipt(a) != nil,"manifest-only ancestry usable")
var callbacks=0
reject("raw page read from ancestry-only reader"){
    _=try ancestry.stream(a,requestBudget:V15RegionalRoadPack.maximumPageRequest){_ in callbacks+=1}
}
check(callbacks==0,"no raw page escaped")
print("V15_REGIONAL_CANDIDATE_CONNECTED PASS sectors=\(sector(a)!.rawValue)/\(sector(b)!.rawValue) triangles=\(merged.visual.triangleCount) reservation=\(merged.visual.plan.totalReservation) prior=\(first.visual.retainedBytes) sharedMeters=\(merged.seams[0].comparison.sharedMeters) return=true primaryExcluded=true activation=false")
if let (x,y)=noncross{
    let sample=try catalog.prepareConnected(keys:[x,y],budget:cap)
    check(sample.completeTerrainEdges && sample.seams.count==1,"same-sector parity")
    print("V15_REGIONAL_CANDIDATE_SAME_SECTOR PASS triangles=\(sample.visual.triangleCount)")
}


// Reconstruct native-contact candidate bytes directly from the very
// indexed pages already staged for rendering. Independently expand the
// visual ABI to verify selection, ordering and Float32 world translation.
typealias Contact=V15RegionalContactGeometry
func independentContact(_ cell:Stage.Result,table:[V11MaterialDescriptor])throws->Data{
    var result=Data()
    for page in cell.road{
        let original=page.expand().positions
        try page.materials.withUnsafeBytes{m in
            try original.withUnsafeBytes{raw in
                for i in 0..<page.triangles{
                    let id=Int(UInt16(littleEndian:m.loadUnaligned(fromByteOffset:i*2,as:UInt16.self)))
                    guard table.indices.contains(id) else{throw Failure.inventory}
                    if table[id].family=="curb"{continue}
                    for j in 0..<3{
                        let at=i*48+j*16
                        for axis in 0..<3{
                            let bits=UInt32(littleEndian:raw.loadUnaligned(fromByteOffset:at+axis*4,as:UInt32.self))
                            let value=Float(bitPattern:bits)
                            var word=(axis==0 ? (value+Float(cell.key.x)*64).bitPattern :
                                      axis==2 ? (value+Float(cell.key.z)*64).bitPattern : bits).littleEndian
                            withUnsafeBytes(of:&word){result.append(contentsOf:$0)}
                        }
                    }
                }
            }
        }
    }
    return result
}
func independentTerrain(_ cell:Stage.Result)throws->Data{
    let source=cell.terrain
    var output=Data()
    output.reserveCapacity(source.triangleCount*36)
    func append(_ value:Float){
        var word=value.bitPattern.littleEndian
        withUnsafeBytes(of:&word){output.append(contentsOf:$0)}
    }
    let ox=Float(source.key.x)*64,oz=Float(source.key.z)*64
    for i in stride(from:0,to:source.indices.count,by:3){
        let ia=source.indices[i],ib=source.indices[i+1],ic=source.indices[i+2]
        guard ia<source.vertices.count,ib<source.vertices.count,ic<source.vertices.count else{
            throw Failure.inventory
        }
        let a=source.vertices[Int(ia)],b=source.vertices[Int(ib)],c=source.vertices[Int(ic)]
        let wa=SIMD3(a.x+ox,a.y,a.z+oz)
        let wb=SIMD3(b.x+ox,b.y,b.z+oz)
        let wc=SIMD3(c.x+ox,c.y,c.z+oz)
        let u=wb-wa,v=wc-wa
        let det=Double(u.x)*Double(v.z)-Double(u.z)*Double(v.x)
        guard det < -1e-9 else{throw Failure.inventory}
        for j in 0..<3{
            let p=j==0 ? a:(j==1 ? b:c)
            guard [p.x,p.y,p.z].allSatisfy(\.isFinite),
                  (0...64).contains(p.x),(0...64).contains(p.z),abs(p.y)<=10000
            else{throw Failure.inventory}
            append(p.x+ox);append(p.y);append(p.z+oz)
        }
    }
    return output
}
var contactCount=0,roadCount=0,walkCount=0,curbCount=0,maxReservation=0
for cell in merged.visual.cells{
    guard let s=sector(cell.key),let reader=catalog.roads[s] else{throw Failure.missing}
    let required=try Contact.reservation(cell.roadReceipt)
    reject("contact budget one byte below admission"){
        _=try reader.deriveContactCandidate(cell.key,budget:required-1)
    }
    guard let derived=try reader.deriveContactCandidate(cell.key,budget:required)
    else{throw Failure.missing}
    let independent=try independentContact(cell,table:reader.materialTable)
    guard let retained=try reader.deriveContactCandidate(cell.key,budget:required,retainedPages:cell.road)
    else{throw Failure.missing}
    check(retained.receipt==derived.receipt && retained.contact==derived.contact &&
          retained.roadTriangles==derived.roadTriangles && retained.sidewalkTriangles==derived.sidewalkTriangles &&
          retained.curbTriangles==derived.curbTriangles && retained.reservedBytes==derived.reservedBytes,
          "authenticated retained render page contact equals independent storage replay")
    reject("missing retained page"){
        _=try reader.deriveContactCandidate(cell.key,budget:required,retainedPages:Array(cell.road.dropLast()))
    }
    reject("retained page budget"){
        _=try reader.deriveContactCandidate(cell.key,budget:required-1,retainedPages:cell.road)
    }
    if cell.road.count>1{
        reject("reordered retained pages"){
            _=try reader.deriveContactCandidate(cell.key,budget:required,retainedPages:Array(cell.road.reversed()))
        }
    }
    // Changing a single UV/position bit cannot silently pass via a
    // matching contact-only digest. All original packed data is pinned.
    var altered=cell.road
    let first=altered[0]
    var changed=first.vertices;changed[0]^=1
    altered[0] = .init(vertices:changed,indices:first.indices,faces:first.faces,
                       materials:first.materials,vertexCount:first.vertexCount,triangles:first.triangles)
    reject("retained page bit mutation"){
        _=try reader.deriveContactCandidate(cell.key,budget:required,retainedPages:altered)
    }
    check(derived.receipt==cell.roadReceipt && derived.contact==independent,
          "exact render-contact candidate parity")
    check(derived.contactTriangles==cell.roadReceipt.contactCandidates &&
          derived.contact.count==derived.contactTriangles*36 &&
          derived.contactTriangles+derived.curbTriangles==cell.roadReceipt.triangles,
          "original contact and non-contact partition")
    check(!derived.canInstallNativeContact,"candidate cannot authorize native installation")
    contactCount+=derived.contactTriangles
    roadCount+=derived.roadTriangles;walkCount+=derived.sidewalkTriangles
    curbCount+=derived.curbTriangles;maxReservation=max(maxReservation,required)
}
check(contactCount>0 && contactCount==roadCount+walkCount,"real road contact census")
print("V15_REGIONAL_CONTACT_CANDIDATE PASS cells=\(merged.keys.count) contact=\(contactCount) road=\(roadCount) sidewalk=\(walkCount) curb=\(curbCount) maxReservation=\(maxReservation) originalWorldDigest=true retainedPageReplay=true nativeInstallation=false")

let contactBatch=try catalog.prepareContactCandidates(merged,budget:cap)
check(contactBatch.visualKeys==merged.keys && contactBatch.cells.count==merged.keys.count &&
      contactBatch.semanticRevision==nil && contactBatch.semanticResidentBytes==0 &&
      contactBatch.platformTriangles==0 && contactBatch.totalCandidateTriangles==contactBatch.totalGroundTriangles &&
      contactBatch.cells.allSatisfy({$0.platform==nil && $0.platformReservation==0}) &&
      !contactBatch.padPrecedenceQualified && !contactBatch.canActivateDefaultWorld,
      "joint visual/contact candidate identity and legacy scope")
check(contactBatch.retainedBytes==contactBatch.cells.reduce(0){$0+$1.retainedBytes} &&
      contactBatch.cells.allSatisfy({$0.stagingReservation==$0.terrainReservation+$0.roadReservation+$0.obstacleReservation &&
          $0.terrain.contact.count==$0.terrain.triangles*36 &&
          $0.terrain.sourceTileSHA256==catalog.terrain.sourceTileDigest($0.key) &&
          $0.road.receipt.terrainSHA256==catalog.terrain.meshDigest($0.key) &&
          $0.obstacles.receipt.terrainSHA256==catalog.terrain.meshDigest($0.key) &&
          $0.retainedBytes<=$0.stagingReservation}) &&
      contactBatch.reservedBytes >= (merged.totalVisualStagingBytes +
          contactBatch.retainedBytes + contactBatch.censusWorkspaceBytes) &&
      contactBatch.reservedBytes<=cap,"joint exact bounded contact staging")
var independentTerrainCount=0
for candidate in contactBatch.cells{
    guard let source=merged.visual.cells.first(where:{$0.key==candidate.key}) else{throw Failure.missing}
    let expected=try independentTerrain(source)
    check(candidate.terrain.contact==expected &&
          candidate.terrain.triangles==source.terrain.triangleCount &&
          candidate.terrain.sourceTileSHA256==source.terrain.sourceTileSHA256,
          "exact indexed base terrain world-coordinate parity")
    independentTerrainCount+=candidate.terrain.triangles
}
check(independentTerrainCount==contactBatch.terrainTriangles &&
      contactBatch.totalGroundTriangles==contactBatch.terrainTriangles+contactCount,
      "complete base terrain and road support census")
check(contactBatch.cells.reduce(0){$0+$1.road.contactTriangles}==contactCount,
      "same original road candidate census")
reject("contact reservation cannot consume existing visible bytes"){
    _=try catalog.prepareContactCandidates(merged,existingContactBytes:cap,budget:cap)
}
reject("joint peak one byte below admission"){
    _=try catalog.prepareContactCandidates(merged,budget:contactBatch.reservedBytes-1)
}
let retryAfterRejected=try catalog.prepareContactCandidates(merged,budget:cap)
check(retryAfterRejected.cells.map{$0.terrain.contact}==contactBatch.cells.map{$0.terrain.contact} &&
      retryAfterRejected.cells.map{$0.road.contact}==contactBatch.cells.map{$0.road.contact} &&
      retryAfterRejected.cells.map{$0.obstacles.air}==contactBatch.cells.map{$0.obstacles.air},
      "failed joint preparation leaves retry unchanged")
let repeatedContact=try catalog.prepareContactCandidates(merged,existingContactBytes:contactBatch.retainedBytes,budget:cap)
check(repeatedContact.cells.map{$0.terrain.contact}==contactBatch.cells.map{$0.terrain.contact} &&
      repeatedContact.cells.map{$0.road.contact}==contactBatch.cells.map{$0.road.contact} &&
      repeatedContact.cells.map{$0.obstacleReservation}==contactBatch.cells.map{$0.obstacleReservation} &&
      repeatedContact.reservedBytes>=contactBatch.reservedBytes+contactBatch.retainedBytes,
      "preserve old contact reservation and exact replay")
print("V15_REGIONAL_CONTACT_BATCH PASS cells=\(contactBatch.cells.count) terrainTriangles=\(contactBatch.terrainTriangles) roadTriangles=\(contactBatch.roadContactTriangles) totalGround=\(contactBatch.totalGroundTriangles) components=\(contactBatch.componentCount) retained=\(contactBatch.retainedBytes) peakReservation=\(contactBatch.reservedBytes) nativeInstallation=false")


// Real Swift-to-C++ staging is a separately compiled retained V2 job.
#if V15_NATIVE_STAGE_HARNESS
var layeredWalkSeed:(x:Double,z:Double,dx:Double,dz:Double,height:Double)?
do{
    let limit:UInt64=128*1024*1024
    check(transportSizes==expectedPredictive,"real native-stage job requires retained V2")
    check(catalog.matchesContact(contactBatch,to:merged),"exact visual/contact identity")
    let freshVisual=try catalog.prepareConnected(keys:merged.keys,budget:cap)
    check(!catalog.matchesContact(contactBatch,to:freshVisual),"same keys are not the same preparation")
    reject("wrong visual preparation native stage"){
        _=try V15RegionalNativeStage.prepare(catalog:catalog,visual:freshVisual,contact:contactBatch,budget:limit)
    }
    reject("insufficient combined input and native staging budget"){
        _=try V15RegionalNativeStage.prepare(catalog:catalog,visual:merged,contact:contactBatch,
            budget:UInt64(contactBatch.reservedBytes))
    }
    let staged=try V15RegionalNativeStage.prepare(catalog:catalog,visual:merged,contact:contactBatch,budget:limit)
    let keys=Set(merged.keys)
    check(staged.validates(keys) && staged.originalReceipts.count==2 &&
          !staged.canActivateDefaultWorld && staged.peakAccountedBytes<=limit,"native capacity and scope")
    check(staged.originalReceipts.reduce(0){$0+$1.triangles}==contactBatch.totalGroundTriangles,
          "real native triangle identity")
    check(Set(staged.originalReceipts.map(\.sourceSHA256)).count==2 &&
          staged.originalReceipts.allSatisfy{$0.sourceSHA256.count==64},"canonical source digests")
    guard let target=nyc_world_create() else{throw Failure.missing}
    defer{nyc_world_destroy(target)}
    let before=nyc_world_stats(target)
    check(staged.diagnosticTransfer(to:target,incoming:keys,retiring:[]),"real initial transfer")
    check(staged.resident.isEmpty && !staged.validates(keys),"consumed ownership")
    let nativeBytes=staged.originalReceipts.reduce(UInt64(0)){$0+$1.nativeBytes}
    let repeatStage=try V15RegionalNativeStage.prepare(catalog:catalog,visual:merged,contact:contactBatch,
        budget:limit,existingNativeBytes:nativeBytes)
    check(repeatStage.originalReceipts==staged.originalReceipts,"exact repeat source and capacity")
    check(!repeatStage.diagnosticTransfer(to:target,incoming:keys,retiring:[]),"no implicit overwrite")
    check(repeatStage.validates(keys),"failed transfer preserves staging")
    check(repeatStage.diagnosticTransfer(to:target,incoming:keys,retiring:keys),"real atomic replacement")
    for row in repeatStage.originalReceipts{
        let r=nyc_world_physics_memory(target,Int32(row.key.x),Int32(row.key.z))
        check(r.present != 0 && r.groundCount==UInt32(row.triangles),"native committed triangle count")
    }
    check(repeatStage.diagnosticTransfer(to:target,incoming:[],retiring:keys),"real atomic retirement")
    for key in keys{check(nyc_world_physics_memory(target,Int32(key.x),Int32(key.z)).present==0,"retired exact cell")}
    let after=nyc_world_stats(target)
    check(before.tick==after.tick && before.x==after.x && before.z==after.z,"no world advancement or teleport")
    print("V15_REGIONAL_V2_SWIFT_NATIVE_STAGE PASS cells=\(keys.count) triangles=\(contactBatch.totalGroundTriangles) nativeBytes=\(nativeBytes) peak=\(repeatStage.peakAccountedBytes) exactReplacement=true padPrecedence=false defaultActivation=false")
    guard let device=MTLCreateSystemDefaultDevice() else{throw Failure.missing}
    let owner=try V15RegionalJointOwner(catalog:catalog,device:device,epoch:1,budget:limit)
    let renderer=try V15RegionalJointRenderer(device:device)
    reject("render target pre-admission budget"){_=try V15RegionalJointRenderer(device:device,targetBudget:1)}
    func drawJoint(_ layers:Set<V15RegionalJointRenderer.Layer>=Set(V15RegionalJointRenderer.Layer.allCases))throws->V15RegionalJointRenderer.FrameEvidence{
        let submission=try renderer.submit(owner:owner,layers:layers)
        check(owner.outstandingFrames==1,"actual Metal submission owns frame lease")
        reject("second frame cannot overwrite active target"){_=try renderer.submit(owner:owner,layers:layers)}
        submission.waitForDiagnostic()
        let frame=try renderer.finish(submission)
        check(owner.outstandingFrames==0 && frame.pixels.total>0,"actual completed frame retirement")
        reject("duplicate GPU evidence completion"){_=try renderer.finish(submission)}
        return frame
    }
    let firstKey=merged.keys[0],secondKey=merged.keys[1]
    check(owner.request([inherited])==nil,"protected source request")
    check(owner.request([firstKey,firstKey])==nil,"duplicate demand")
    let firstDemand=owner.request([firstKey])!
    let first=try owner.prepare(firstDemand)
    reject("one outstanding staged payload"){_=try owner.prepare(firstDemand)}
    check(first.verifiesGPU(),"actual Metal buffer exact bytes")
    let initial=try owner.commit(first,occupied:[])
    check(!first.hasPayload && owner.verifiesCurrentGPU(),"committed prepared payload released")
    check(initial.keys==Set([firstKey]) && initial.totalResidentBytes<=limit &&
          initial.triangles==first.visualTriangles && !initial.defaultWorldActive,"joint initial publication")
    let abandoned=try owner.prepare(owner.request([firstKey,secondKey])!)
    let secondDemand=owner.request([firstKey,secondKey])!
    check(!abandoned.hasPayload,"superseded payload revoked even when metadata retained")
    let second=try owner.prepare(secondDemand)
    reject("superseded prepared joint snapshot"){_=try owner.commit(abandoned,occupied:[])}
    check(owner.snapshot?.generation==initial.generation,"superseded owner unchanged")
    let leases=(0..<V15RegionalJointOwner.maximumFrames).map{_ in owner.acquireFrame()!}
    check(owner.acquireFrame()==nil,"bounded frames in flight")
    reject("in-flight render generation cannot retire"){_=try owner.commit(second,occupied:[])}
    check(!owner.stop(),"cannot destroy a leased generation")
    for lease in leases{
        check(owner.withFrameCells(lease){rows in
            check(rows.count==initial.cells.count && rows.allSatisfy{$0.verifies()},"borrow exact leased buffers")
        },"current frame borrow")
        check(owner.completeFrame(lease),"frame release")
        check(!owner.withFrameCells(lease){_ in fatalError("retired lease") },"retired lease cannot borrow")
    }
    check(!owner.completeFrame(leases[0]),"duplicate completion rejected")
    let actual=try renderer.submit(owner:owner)
    reject("submitted GPU frame blocks native/visual replacement"){_=try owner.commit(second,occupied:[])}
    actual.waitForDiagnostic()
    let initialFrame=try renderer.finish(actual)
    check(initialFrame.submitted.total==initial.triangles && initialFrame.perCell[firstKey,default:0]>0,
          "initial resource rendered without alternate GPU upload")
    let joined=try owner.commit(second,occupied:[firstKey])
    check(joined.reusedGPUBytes>0 && joined.reusedGPUBytes<=initial.gpuBytes,"unchanged shared buffers reused")
    check(joined.keys==keys && joined.generation==initial.generation+1 && joined.peakBytes<=limit &&
          joined.cells.first(where:{$0.key==firstKey})?.contact==initial.cells[0].contact,
          "shared occupied source native identity preserved")
    let joinedFrame=try drawJoint()
    check(joinedFrame.submitted.total==joined.triangles && joinedFrame.sourceIdentity==joined.sourceIdentity &&
          joinedFrame.perCell.count==2 && joinedFrame.perCell.values.allSatisfy{$0>0},
          "joint completed frame covers both actual source cells")
    var separate=0
    for layer in V15RegionalJointRenderer.Layer.allCases{
        let frame=try drawJoint([layer])
        check(frame.pixels[layer]>0 && frame.submitted[layer]>0 &&
              frame.submitted.total==frame.submitted[layer],"isolated actual layer rasterization")
        separate+=frame.submitted.total
    }
    check(separate==joined.triangles,"complete geometry submitted without simplification")
    let departure=try owner.prepare(owner.request([secondKey])!)
    reject("occupied departing cell cannot retire"){_=try owner.commit(departure,occupied:[firstKey])}
    check(owner.snapshot?.keys==keys,"blocked retirement unchanged")
    let single=try owner.commit(departure,occupied:[secondKey])
    check(single.keys==Set([secondKey]),"continuous departure")
    let old=try owner.prepare(owner.request([firstKey,secondKey])!)
    check(owner.suspend(nextEpoch:2),"new lifecycle")
    check(!old.hasPayload,"suspension releases staged resources")
    check(owner.acquireFrame()==nil && owner.request([secondKey])==nil,"suspension rejects demand")
    check(owner.resume(epoch:2) && owner.acquireFrame()==nil,"no old-epoch frame on resume")
    reject("pre-suspend batch rejected"){_=try owner.commit(old,occupied:[])}
    let returned=try owner.prepare(owner.request([firstKey,secondKey])!)
    let final=try owner.commit(returned,occupied:[secondKey])
    check(final.epoch==2 && final.keys==keys && final.cells.map(\.contact)==joined.cells.map(\.contact),
          "cross-sector return exact source binding")
    check(owner.verifiesCurrentGPU(),"resident buffer parity")
    let finalFrame=try drawJoint()
    check(finalFrame.pixelSHA256==joinedFrame.pixelSHA256 &&
          finalFrame.submitted==joinedFrame.submitted && finalFrame.perCell==joinedFrame.perCell,
          "actual GPU pixel parity after cross-sector return and lifecycle")
    print("V15_REGIONAL_JOINT_RENDER PASS triangles=\(finalFrame.submitted.total) pixels=\(finalFrame.pixels.total) sharedGPUBytes=\(final.reusedGPUBytes) targetBytes=\(finalFrame.targetBytes) sha256=\(finalFrame.pixelSHA256) realCommandFence=true returnParity=true defaultActivation=false")
    for cell in final.cells{
        let x=Double(cell.key.x)*64+32,z=Double(cell.key.z)*64+32
        check(owner.diagnosticGround(x:x,z:z)?.isFinite==true,"native ground in joint snapshot")
    }
    // Find a short actual clear corridor across the qualified seam.
    // Native walk radius and ground samples are authoritative. Search
    // uses no generated collision data and never moves the observer.
    struct Corridor {
        let x,z,dx,dz:Double
    }
    func corridor()->Corridor?{
        let a=merged.keys[0],b=merged.keys[1]
        let dx=Double(b.x-a.x),dz=Double(b.z-a.z)
        for lateral in stride(from:1.0,through:63.0,by:0.5){
            let seamX=Double(a.x)*64+(dx>0 ? 64:dx<0 ? 0:lateral)
            let seamZ=Double(a.z)*64+(dz>0 ? 64:dz<0 ? 0:lateral)
            let x=seamX-dx*1.5,z=seamZ-dz*1.5
            var previous:Double?,clear=true
            for i in 0...80{
                let p=Double(i)*0.05
                guard let height=owner.probeWalk(x:x+dx*p,z:z+dz*p),
                      previous.map({abs(height-$0)<=0.10}) ?? true else{clear=false;break}
                previous=height
            }
            if clear{return .init(x:x,z:z,dx:dx,dz:dz)}
        }
        return nil
    }
    guard let route=corridor(),let seedHeight=owner.probeWalk(x:route.x,z:route.z) else{throw Failure.coverage}
    layeredWalkSeed=(route.x,route.z,route.dx,route.dz,seedHeight)
    check(owner.stop() && owner.snapshot==nil && owner.acquireFrame()==nil,"joint teardown")
    let walkOwner=try V15RegionalJointOwner(catalog:catalog,device:device,epoch:20,budget:limit,
        observer:.init(x:route.x,z:route.z))
    let walkPlanner=V15RegionalDemandPlanner(available:keys,primary:catalog.primaryKeys,maximumCells:2)
    let walkStream=V15RegionalStreamSession(owner:walkOwner,planner:walkPlanner)
    let walk=V15RegionalWalkSession(stream:walkStream)
    var walkClock=1.0
    let walkDeadline=ProcessInfo.processInfo.systemUptime+30
    while walkOwner.snapshot==nil && ProcessInfo.processInfo.systemUptime<walkDeadline{
        _=walk.update(.init(x:0,z:0,seconds:1.0/60,now:walkClock))
        walkClock+=0.01
        if walkOwner.snapshot==nil{Thread.sleep(forTimeInterval:0.002)}
    }
    check(walkOwner.snapshot?.keys==keys,"actual walk footprint loaded")
    // Caller supplies no occupied cells. Native observer protection
    // independently rejects retirement of the cell under the player.
    let invalidRetire=try walkOwner.prepare(walkOwner.request([merged.keys[1]])!)
    reject("automatic actual observer retirement protection"){_=try walkOwner.commit(invalidRetire,occupied:[])}
    walkOwner.cancelDemand()
    let seed=walkOwner.observer!
    var last=seed
    var reached=false
    for _ in 0..<240{
        let result=walk.update(.init(x:route.dx,z:route.dz,seconds:1.0/60,now:walkClock))
        walkClock+=1.0/60
        guard let result else{throw Failure.coverage}
        let next=result.observer
        check(hypot(next.x-last.x,next.z-last.z)<=0.071,
            "native movement per fixed step; no teleport")
        check(next.tick>=last.tick && next.distance>=last.distance,"native motion clock continuity")
        last=next
        let progress=(next.x-route.x)*route.dx+(next.z-route.z)*route.dz
        if progress>=3{reached=true;break}
    }
    check(reached && walk.metrics.crossedCells>=1 &&
          walk.metrics.distance>=3 && last.tick>seed.tick,
          "actual native observer walked across a real sector boundary")
    check(walkStream.stop(),"native walk candidate teardown")
    print("V15_REGIONAL_NATIVE_WALK PASS distance=\(walk.metrics.distance) crossed=\(walk.metrics.crossedCells) nativeSteps=\(walk.metrics.nativeSteps) noTeleport=true actualFootprintProtection=true defaultActivation=false")
    // The worker/controller uses the actual two-cell cross-sector source,
    // but an intentionally bounded coverage subset for deterministic demand.
    let planner=V15RegionalDemandPlanner(available:keys,primary:catalog.primaryKeys,maximumCells:2)
    let movingOwner=try V15RegionalJointOwner(catalog:catalog,device:device,epoch:10,budget:limit)
    let stream=V15RegionalStreamSession(owner:movingOwner,planner:planner)
    let x=Double(firstKey.x)*64+32,z=Double(firstKey.z)*64+32
    func observation(_ time:Double,epoch:UInt64=10,occupied:Set<Key>=[])->V15RegionalDemandPlanner.Observation{
        .init(x:x,z:z,vx:Double(secondKey.x-firstKey.x)*4,vz:Double(secondKey.z-firstKey.z)*4,
            radius:0.4,occupied:occupied,epoch:epoch,now:time)
    }
    check(stream.update(observation(1)) == .preparing,"async actual regional preparation begins")
    for i in 1...12{_=stream.update(observation(1+Double(i)/1000))}
    check(stream.metrics.starts==1,"same demand coalesces while worker runs")
    let deadline=ProcessInfo.processInfo.systemUptime+30
    var clock=2.0
    while movingOwner.snapshot==nil && ProcessInfo.processInfo.systemUptime<deadline{
        _=stream.update(observation(clock));clock+=0.01
        if movingOwner.snapshot==nil{Thread.sleep(forTimeInterval:0.002)}
    }
    check(movingOwner.snapshot?.keys==keys && stream.metrics.commits==1 && stream.metrics.starts==1,
          "actual background decode/Metal/native commit")
    let wrong=V15RegionalDemandPlanner.Observation(x:32,z:32,vx:0,vz:0,radius:0.4,
        occupied:[],epoch:10,now:clock)
    check(stream.update(wrong) == .held(.primaryBoundary),"no entry into protected primary from candidate owner")
    clock+=1
    let request=movingOwner.request([firstKey])!
    check(movingOwner.beginPreparation(request),"second actual worker flight")
    check(!movingOwner.beginPreparation(request),"no overlapping resource preparations")
    check(stream.suspend(nextEpoch:11),"cancel in-flight on lifecycle change")
    let drainDeadline=ProcessInfo.processInfo.systemUptime+30
    while movingOwner.preparationInFlight && ProcessInfo.processInfo.systemUptime<drainDeadline{
        stream.drainRetiredPreparation()
        if movingOwner.preparationInFlight{Thread.sleep(forTimeInterval:0.002)}
    }
    check(!movingOwner.preparationInFlight && movingOwner.snapshot?.epoch==10,
          "old result discarded without changing committed generation")
    check(stream.resume(epoch:11),"new epoch resumes")
    let resumeDeadline=ProcessInfo.processInfo.systemUptime+30
    while movingOwner.snapshot?.epoch != 11 && ProcessInfo.processInfo.systemUptime<resumeDeadline{
        _=stream.update(observation(clock,epoch:11));clock+=0.01
        if movingOwner.snapshot?.epoch != 11{Thread.sleep(forTimeInterval:0.002)}
    }
    check(movingOwner.snapshot?.epoch==11 && stream.metrics.discarded>=1 && stream.metrics.commits==2,
          "new lifecycle admits only freshly prepared generation")
    check(stream.stop(),"async controller teardown")
    print("V15_REGIONAL_ASYNC_STREAM PASS starts=\(stream.metrics.starts) commits=\(stream.metrics.commits) discarded=\(stream.metrics.discarded) coalesced=\(stream.metrics.coalesced) singleFlight=true defaultActivation=false")
    print("V15_REGIONAL_JOINT_OWNER PASS visualTriangles=\(final.triangles) nativeBytes=\(final.nativeBytes) gpuBytes=\(final.gpuBytes) peak=\(final.peakBytes) generations=\(final.generation) epoch=\(final.epoch) exactShared=true gpuFence=true defaultActivation=false")
}
#endif

// Optional original source semantic proof: the combined candidate must
// preserve all prior contact layers and charge the platform data separately.
if args.count==7{
    let semantics=try catalog.foundations.loadSemanticCatalog(
        sidecar:URL(fileURLWithPath:args[3]),proof:URL(fileURLWithPath:args[4]),
        expectedSidecar:args[5],expectedProof:args[6])
    let joint=try catalog.prepareContactCandidates(merged,semantics:semantics,budget:cap)
    check(joint.semanticRevision==semantics.revision &&
          joint.semanticResidentBytes==semantics.residentReservation &&
          joint.visualKeys==contactBatch.visualKeys &&
          joint.cells.count==contactBatch.cells.count &&
          joint.totalGroundTriangles==contactBatch.totalGroundTriangles &&
          joint.totalCandidateTriangles==joint.totalGroundTriangles+joint.platformTriangles &&
          joint.retainedBytes==joint.cells.reduce(0){$0+$1.retainedBytes} &&
          joint.reservedBytes >= (merged.totalVisualStagingBytes + joint.semanticResidentBytes +
              joint.retainedBytes + joint.censusWorkspaceBytes) &&
          joint.reservedBytes<=cap &&
          !joint.padPrecedenceQualified && !joint.canActivateDefaultWorld,"joint platform identity/budget")
    for (prior,next) in zip(contactBatch.cells,joint.cells){
        guard let platform=next.platform,
              let separate=try catalog.foundations.platformCandidate(next.key,catalog:semantics,budget:next.platformReservation)
        else{throw Failure.missing}
        check(prior.key==next.key && prior.terrain.contact==next.terrain.contact &&
              prior.road.contact==next.road.contact &&
              prior.obstacles.ground==next.obstacles.ground && prior.obstacles.air==next.obstacles.air &&
              platform.positions==separate.positions && platform.padGroups==separate.padGroups &&
              platform.receipt==next.obstacles.receipt &&
              next.retainedBytes<=next.stagingReservation &&
              next.stagingReservation==prior.stagingReservation+next.platformReservation,
              "joint preserves terrain road obstacle and exact platform bytes")
    }
    reject("semantic residency budget"){_=try catalog.prepareContactCandidates(merged,
        existingContactBytes:cap,semantics:semantics,budget:cap)}
    reject("semantic joint peak one byte short"){_=try catalog.prepareContactCandidates(merged,
        semantics:semantics,budget:joint.reservedBytes-1)}
    let repeated=try catalog.prepareContactCandidates(merged,existingContactBytes:joint.retainedBytes,
        semantics:semantics,budget:cap)
    check(repeated.cells.map{$0.platform?.positions}==joint.cells.map{$0.platform?.positions} &&
          repeated.reservedBytes>=joint.reservedBytes+joint.retainedBytes,"semantic joint retry and prior residency")
    #if V15_NATIVE_STAGE_HARNESS
    // Source-backed layered contact is now the actual joint native owner,
    // rather than a separate census world. Preserve all authored pads,
    // but choose an explicit base-only walking policy for this regression.
    guard let device=MTLCreateSystemDefaultDevice(),let seed=layeredWalkSeed else{throw Failure.missing}
    let limit=UInt64(cap)
    reject("unknown native support mask"){
        _=try V15RegionalJointOwner(catalog:catalog,device:device,epoch:29,budget:limit,
            semantics:semantics,allowedSupport:8)
    }
    reject("layered observer requires authored height"){
        _=try V15RegionalJointOwner(catalog:catalog,device:device,epoch:29,budget:limit,
            observer:.init(x:seed.x,z:seed.z),semantics:semantics)
    }
    let layered=try V15RegionalNativeStage.prepare(catalog:catalog,visual:merged,contact:joint,budget:limit)
    check(layered.originalReceipts.reduce(0){$0+$1.triangles}==joint.totalCandidateTriangles &&
          layered.originalReceipts.allSatisfy{$0.layered && $0.semanticRevision==semantics.revision},
          "layered original source geometry retained")
    let isolated=try V15RegionalJointOwner(catalog:catalog,device:device,epoch:30,budget:limit,
        observer:.init(x:seed.x,z:seed.z,supportReference:seed.height+1000,preferredLayer:0),
        semantics:semantics)
    let invalid=try isolated.prepare(isolated.request(merged.keys)!)
    reject("invalid authored seed cannot publish either world"){_=try isolated.commit(invalid,occupied:[])}
    check(isolated.snapshot==nil && isolated.generation==0 && isolated.observer?.tick==0,
          "seed rejection atomic")
    check(isolated.stop(),"invalid seed isolated teardown")
    let owner=try V15RegionalJointOwner(catalog:catalog,device:device,epoch:40,budget:limit,
        observer:.init(x:seed.x,z:seed.z,supportReference:seed.height,preferredLayer:0),
        semantics:semantics,allowedSupport:3)
    let planner=V15RegionalDemandPlanner(available:Set(merged.keys),primary:catalog.primaryKeys,maximumCells:2)
    let stream=V15RegionalStreamSession(owner:owner,planner:planner)
    let walk=V15RegionalWalkSession(stream:stream)
    var clock=1.0
    let deadline=ProcessInfo.processInfo.systemUptime+30
    while owner.snapshot==nil && ProcessInfo.processInfo.systemUptime<deadline{
        _=walk.update(.init(x:0,z:0,seconds:1.0/60,now:clock));clock+=0.01
        if owner.snapshot==nil{Thread.sleep(forTimeInterval:0.002)}
    }
    guard let published=owner.snapshot,let start=owner.observer,let initialSupport=owner.observerSupport
    else{throw Failure.coverage}
    check(published.cells.reduce(0){$0+$1.contact.padTriangles}==joint.platformTriangles &&
          published.cells.reduce(0){$0+$1.contact.triangles}==joint.totalCandidateTriangles &&
          published.cpuBytes>=UInt64(semantics.residentReservation) &&
          published.totalResidentBytes<=limit,"layered native/visual publication and semantic charge")
    check(initialSupport.layer==1 || initialSupport.layer==2,"explicit initial base support")
    var padProbes=0
    for cell in joint.cells{
        guard let platform=cell.platform else{throw Failure.missing}
        try platform.positions.withUnsafeBytes{raw in
            func coord(_ at:Int)->Double{
                Double(Float(bitPattern:UInt32(littleEndian:raw.loadUnaligned(fromByteOffset:at,as:UInt32.self))))
            }
            for i in 0..<platform.padTriangles{
                let at=i*36
                let x=(coord(at)+coord(at+12)+coord(at+24))/3
                let z=(coord(at+8)+coord(at+20)+coord(at+32))/3
                guard let layers=owner.supportLayers(x:x,z:z),layers.mask&4 != 0 else{throw Failure.coverage}
                padProbes+=1
            }
        }
    }
    let renderer=try V15RegionalJointRenderer(device:device)
    let frame=try renderer.submit(owner:owner)
    frame.waitForDiagnostic()
    let evidence=try renderer.finish(frame)
    check(evidence.submitted.total==published.triangles && evidence.perCell.values.allSatisfy{$0>0},
          "original visual draw with layered native ownership")
    var last=start,reached=false
    for _ in 0..<240{
        guard let update=walk.update(.init(x:seed.dx,z:seed.dz,seconds:1.0/60,now:clock)),
              let support=owner.observerSupport else{throw Failure.coverage}
        clock+=1.0/60
        let next=update.observer
        check(support.layer==1 || support.layer==2,"no unintended platform admission")
        check(abs(next.groundY-last.groundY)<=0.350001 && hypot(next.x-last.x,next.z-last.z)<=0.071,
              "same integrator and continuous support")
        last=next
        if (last.x-seed.x)*seed.dx+(last.z-seed.z)*seed.dz>=3{reached=true;break}
    }
    check(reached && walk.metrics.crossedCells>=1 && last.tick>start.tick,"real layered seam walk")
    let supportBefore=owner.observerSupport
    check(stream.suspend(nextEpoch:41) && stream.resume(epoch:41),"layered lifecycle")
    let resumeDeadline=ProcessInfo.processInfo.systemUptime+30
    while owner.snapshot?.epoch != 41 && ProcessInfo.processInfo.systemUptime<resumeDeadline{
        _=walk.update(.init(x:0,z:0,seconds:1.0/60,now:clock));clock+=0.01
        if owner.snapshot?.epoch != 41{Thread.sleep(forTimeInterval:0.002)}
    }
    check(owner.snapshot?.epoch==41 && owner.observerSupport==supportBefore,
          "shared source ordinal survives lifecycle without reseeding")
    check(stream.stop(),"layered teardown")
    print("V15_REGIONAL_LAYERED_JOINT_WALK PASS nativeTriangles=\(joint.totalCandidateTriangles) pads=\(joint.platformTriangles) padProbes=\(padProbes) distance=\(walk.metrics.distance) crossed=\(walk.metrics.crossedCells) visualTriangles=\(evidence.submitted.total) explicitBasePolicy=true defaultActivation=false")
    #endif
    print("V15_REGIONAL_PLATFORM_BATCH PASS cells=\(joint.cells.count) terrain=\(joint.terrainTriangles) road=\(joint.roadContactTriangles) pad=\(joint.platformTriangles) candidate=\(joint.totalCandidateTriangles) semanticBytes=\(joint.semanticResidentBytes) retained=\(joint.retainedBytes) peak=\(joint.reservedBytes) padPrecedence=false defaultActivation=false")
}

// Optional evidence export for the isolated C++ native ABI diagnostic.
// No application bundle, default world state or save state is changed.
// Export base-terrain plus road contact. Pad/raised-context precedence remains unqualified.
if args.count==4{
    let out=URL(fileURLWithPath:args[3],isDirectory:true)
    guard !FileManager.default.fileExists(atPath:out.path) else{throw Failure.inventory}
    try FileManager.default.createDirectory(at:out,withIntermediateDirectories:true)
    func append(_ value:UInt32,to data:inout Data){
        var word=value.littleEndian
        withUnsafeBytes(of:&word){data.append(contentsOf:$0)}
    }
    var output=Data("NYCRCD02".utf8)
    append(UInt32(contactBatch.cells.count),to:&output)
    for cell in contactBatch.cells{
        let key=cell.key,terrain=cell.terrain,road=cell.road,obstacles=cell.obstacles
        check(terrain.key==key && road.receipt.key==key && obstacles.receipt.key==key,"export source identity")
        check(terrain.contact.count==terrain.triangles*36 && road.contact.count==road.contactTriangles*36,
              "terrain and road contact spans")
        append(UInt32(bitPattern:Int32(key.x)),to:&output)
        append(UInt32(bitPattern:Int32(key.z)),to:&output)
        append(UInt32(terrain.triangles),to:&output)
        append(UInt32(road.contactTriangles),to:&output)
        append(UInt32(obstacles.ground.count),to:&output)
        append(UInt32(obstacles.air.count),to:&output)
        output.append(terrain.contact)
        output.append(road.contact)
        for box in obstacles.ground{
            for word in [box.id,box.x.bitPattern,box.z.bitPattern,box.halfX.bitPattern,
                         box.halfZ.bitPattern,box.yaw.bitPattern]{
                append(word,to:&output)
            }
        }
        for air in obstacles.air{
            let box=air.box
            for word in [box.id,box.x.bitPattern,box.z.bitPattern,box.halfX.bitPattern,
                         box.halfZ.bitPattern,box.yaw.bitPattern,
                         air.minY.bitPattern,air.maxY.bitPattern]{
                append(word,to:&output)
            }
        }
    }
    guard output.count<=32*1024*1024 else{throw Failure.budget}
    let file=out.appendingPathComponent("ground-contact-diagnostic.bin")
    try output.write(to:file,options:.withoutOverwriting)
    let sha=try hash(file)
    print("V15_REGIONAL_NATIVE_DIAGNOSTIC_EXPORT bytes=\(output.count) sha256=\(sha) terrainAndRoad=true padPrecedence=false defaultActivation=false")
}
