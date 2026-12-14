import Foundation
let args=CommandLine.arguments
guard args.count==4 else{fatalError("expanded ownership JSON, original world, reader root")}
let ownershipURL=URL(fileURLWithPath:args[1]),original=URL(fileURLWithPath:args[2],isDirectory:true)
let archive=URL(fileURLWithPath:args[3],isDirectory:true)
let fm=FileManager.default
let temp=fm.temporaryDirectory.appendingPathComponent("primary-"+UUID().uuidString,isDirectory:true)
try fm.createDirectory(at:temp,withIntermediateDirectories:true)
defer{try? fm.removeItem(at:temp)}
let hash=temp.appendingPathComponent("hash")
func verify(_ data:Data,_ expected:String)->Bool{
    do{
        try data.write(to:hash)
        let p=Process(),pipe=Pipe()
        p.executableURL=URL(fileURLWithPath:"/usr/bin/sha256sum")
        p.arguments=[hash.path];p.standardOutput=pipe
        // Avoid the polling latency of waitUntilExit on Linux for thousands of pages.
        let finished = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in finished.signal() }
        try p.run()
        let result=pipe.fileHandleForReading.readDataToEndOfFile()
        finished.wait()
        return p.terminationStatus==0 && String(decoding:result,as:UTF8.self).split(separator:" ").first.map(String.init)==expected
    }catch{return false}
}
func rejects(_ body:()throws->Void){
    do{try body();fatalError("invalid primary ownership input admitted")}
    catch{}
}
func file(_ name:String)throws->Data{try Data(contentsOf:original.appendingPathComponent(name))}
struct SourceIndex:Decodable{
    struct Row:Decodable{
        let x,z:Int32
        let offset,bytes,count:Int
        let sha256:String
    }
    struct Material:Decodable{
        let materials:[V11MaterialDescriptor]
        let sha256:String
    }
    let binarySHA256:String
    let chunks:[Row]
    let materialProtocol:Material?
}
let raw=try Data(contentsOf:ownershipURL)
let contract=try V15PrimaryOwnership(data:raw,expectedRevision:V15PrimaryOwnership.expandedRevision,verify:verify,expandedWorld:V15PrimaryOwnership.expandedWorld)
let reader=try V15ExpandedRuntimeSource(root:archive,verify:verify)
precondition(contract.worldRevision==reader.handoff.worldRevision)
precondition(!contract.canActivateDefaultWorld && contract.cells.count==110 && contract.components.count==433 && contract.groupCount==131)
precondition(contract.totals["replaceStaticTriangles"]==2754 && contract.totals["retainStaticTriangles"]==20288)
precondition(contract.totals["buildingTriangles"]==8834 && contract.totals["padTriangles"]==103010)
precondition(contract.blockerCells["unresolved-massing"]==10 && contract.totals["unresolvedMassingMemberships"]==51)
let staticIndex=try JSONDecoder().decode(SourceIndex.self,from:file("world-static.index.json"))
let staticRaw=try file("world-static.bin"),materialRaw=try file("world-static.materials.bin"),attributes=try file("world-static.attributes.bin")
precondition(verify(staticRaw,V15PrimaryOwnership.staticRevision))
precondition(verify(materialRaw,contract.materialRevision) && verify(attributes,contract.attributeRevision))
let table=staticIndex.materialProtocol!.materials
func word(_ d:Data,_ i:Int)->UInt32{V15PrimaryOwnership.word(d,i)}
func float(_ d:Data,_ i:Int)->Float{Float(bitPattern:word(d,i))}
func vec(_ d:Data,_ i:Int)->SIMD4<Float>{.init(float(d,i),float(d,i+4),float(d,i+8),float(d,i+12))}
var staticKept=0,staticRemoved=0,pads=0,buildings=0
var cells=Set<V8CellID>()
for row in staticIndex.chunks{
    let id=V8CellID(x:row.x,z:row.z)
    guard let receipt=contract.cells[id] else{continue}
    precondition(cells.insert(id).inserted && row.offset==receipt.legacyStaticOffset)
    precondition(row.sha256==receipt.legacyStaticSHA256 && row.count==receipt.legacyStaticTriangles && row.bytes==row.count*48)
    let first=row.offset/48
    let vertices=(0..<row.count*3).map{vec(staticRaw,row.offset+$0*16)}
    let ids=(0..<row.count).map{i -> UInt16 in
        let k=(first+i)*2
        return UInt16(materialRaw[k])|UInt16(materialRaw[k+1])<<8
    }
    let side=attributes.subdata(in:first*36..<(first+row.count)*36)
    let original=V8LineChunk(id:id,vertices:vertices,materialIDs:ids,materialTable:table,attributes:side,revision:row.sha256)
    let retained=try contract.retainedStatic(original)
    var index=0
    for r in receipt.retainStaticRuns{
        for i in r.first..<r.end{
            precondition(retained.materialIDs[index]==ids[i])
            for k in 0..<3{precondition(retained.vertices[index*3+k]==vertices[i*3+k])}
            precondition(retained.attributes[index*36..<index*36+36]==side[i*36..<i*36+36])
            index+=1
        }
    }
    precondition(index==receipt.retainStaticTriangles)
    var invalid=vertices;invalid[0].x += 1
    let altered=V8LineChunk(id:id,vertices:invalid,materialIDs:ids,materialTable:table,attributes:side)
    rejects{_=try contract.retainedStatic(altered)}
    let foundation=try reader.flat.load(id,.foundation)
    let spans=try contract.foundationPads(foundation)
    precondition(spans==receipt.padRuns)
    pads+=spans.reduce(0){$0+$1.count}
    buildings+=receipt.buildingTriangles
    staticKept+=index;staticRemoved+=receipt.replaceStaticTriangles
}
precondition(cells.count==110 && staticKept==20288 && staticRemoved==2754 && pads==103010 && buildings==8834,
    "expanded census cells=\(cells.count) kept=\(staticKept) removed=\(staticRemoved) pads=\(pads) buildings=\(buildings)")
let massIndex=try JSONDecoder().decode(SourceIndex.self,from:file("world-massing.index.json"))
let mass=try file("world-massing.bin")
precondition(verify(mass,V15PrimaryOwnership.massRevision))
var seen=Set<Int>(),translated=0,unchanged=0
for row in massIndex.chunks{
    let id=V8CellID(x:row.x,z:row.z)
    guard contract.cells[id] != nil else{continue}
    for at in stride(from:row.offset,to:row.offset+row.bytes,by:48){
        let ident=Int(word(mass,at)),material=word(mass,at+4)
        let a=SIMD4<Float>(float(mass,at+8),float(mass,at+12),float(mass,at+16),Float(material))
        let b=vec(mass,at+20)
        let c=SIMD4<Float>(Float(ident),float(mass,at+36),Float(word(mass,at+40)),float(mass,at+44))
        let source=try V15PrimaryOwnership.sourceMassBytes(a,b,c)
        precondition(source==mass[at..<at+48])
        if let converted=try contract.translatedMass(a,b,c){
            let entry=contract.components[ident]!
            precondition(converted.0.x==a.x && converted.0.z==a.z && converted.0.w==a.w &&
                converted.0.y.bitPattern==entry.translatedY.bitPattern && converted.1==b && converted.2==c)
            if seen.insert(ident).inserted{translated+=1}
            var bad=a;bad.y+=0.25
            rejects{_=try contract.translatedMass(bad,b,c)}
        }else{unchanged+=1}
    }
}
precondition(translated==433 && seen==Set(contract.components.keys) && unchanged>0)
rejects{_=try V15PrimaryOwnership(data:raw,expectedRevision:String(repeating:"0",count:64),verify:verify)}
let invalidPartitions:[([V15PrimaryOwnership.Span],[V15PrimaryOwnership.Span],Int)] = [
    ([V15PrimaryOwnership.Span(first:0,count:2)],[.init(first:1,count:1)],3),
    ([.init(first:1,count:1)],[.init(first:2,count:1)],2),
    ([.init(first:0,count:Int.max)],[],1)
]
for (a,b,limit) in invalidPartitions{
    rejects{try V15PrimaryOwnership.partition(a,b,limit:limit,firstCount:2,secondCount:1)}
}
precondition(contract.blockers(for:cells).contains("unclassified-static"))
precondition(contract.blockers(for:[.init(x:100,z:0)]).contains("outside-domain-transition"))
print("V15 expanded exact Swift ownership PASS cells=\(cells.count) translatedComponents=\(translated) preservedStatic=\(staticKept) replacedStatic=\(staticRemoved) padFaces=\(pads) diagnosticBuildingFaces=\(buildings) defaultActivation=false")


var surfaces=[V15PrimaryOwnership.Surface]()
var roadFaces=0,contactFaces=0
let catalog=Dictionary(uniqueKeysWithValues:reader.handoff.cells.map{($0.id,$0)})
for id in reader.ids{
    let p=try reader.prepare(id,requireOwnership:false)
    let c=contract.cells[id]!,h=catalog[id]!
    precondition(c.terrainSHA256==h.terrainSHA256 && c.sourceRoadSHA256==h.roadGeometrySHA256 &&
        c.sourceContactSHA256==h.contactSHA256 && c.sourceMassingIDs==h.sourceMassingIDs.map(Int.init) &&
        c.unresolvedMassingIDs==h.unresolvedMassingIDs.map(Int.init))
    let v=try contract.prepareExpandedSurface(road:p.road,contact:p.contact,context:p.context,
        foundation:p.foundation,native:p.obstacles)
    precondition(v.padRuns.reduce(0){$0+$1.count}==c.padTriangles)
    if surfaces.isEmpty{
        var broken=p.contact;broken[0]^=1
        rejects{_=try contract.prepareExpandedSurface(road:p.road,contact:broken,context:p.context,
            foundation:p.foundation,native:p.obstacles)}
        rejects{_=try contract.facadeInstances([v,v])}
    }
    surfaces.append(v);roadFaces+=p.road.triangles;contactFaces+=p.road.contactTriangles
}
let draws=try contract.facadeInstances(surfaces)
precondition(draws.count==433*3 && roadFaces==5249947 && contactFaces==3336335)
let reversedDraws=try contract.facadeInstances(surfaces.reversed())
precondition(reversedDraws==draws)
rejects{_=try V15PrimaryOwnership(data:raw,expectedRevision:V15PrimaryOwnership.expandedRevision,verify:verify)}
rejects{_=try V15PrimaryOwnership(data:raw,expectedRevision:V15PrimaryOwnership.expandedRevision,
    verify:verify,expandedWorld:String(repeating:"0",count:64))}
for (i,id) in contract.components.keys.sorted().enumerated(){
    let c=contract.components[id]!
    precondition(draws[i*3].y==c.translatedY && draws[i*3+2].x == -2048-c.offsetY)
}
print("EXPANDED FACADE JOIN PASS cells=\(surfaces.count) uniqueBuildings=\(draws.count/3) road=\(roadFaces) contact=\(contactFaces) defaultActivation=false")

let surfaceByID=Dictionary(uniqueKeysWithValues:surfaces.map{($0.id,$0)})
var presentations=[V8CellID:V15PrimaryOwnership.ExpandedPresentation]()
var rejected=0,maxInstances=0,maxSteady=0
for center in reader.ids{
    let halo=V15ExpandedRuntimeSource.halo(center)
    guard halo.count==9 else{continue}
    let members=halo.map{surfaceByID[$0]!}
    if !halo.isSubset(of:reader.qualified){
        do{_=try contract.expandedPresentation(center:center,surfaces:members);fatalError("held facade halo accepted")}
        catch V15PrimaryOwnership.Invalid.unresolved{rejected+=1}
        continue
    }
    let p=try contract.expandedPresentation(center:center,surfaces:members)
    precondition(p.cells==halo && p.instances.count==p.buildingIDs.count*3)
    precondition(p.buildingIDs==Array(Set(members.flatMap(\.buildingIDs))).sorted())
    precondition(p.padRuns.count==9 && p.rawBytes==p.instances.count*16)
    precondition(p.modeledGPUBytes+p.modeledStagingBytes<=V15PrimaryOwnership.expandedPresentationLimit)
    maxInstances=max(maxInstances,p.buildingIDs.count)
    maxSteady=max(maxSteady,p.modeledGPUBytes+p.modeledStagingBytes)
    presentations[center]=p
}
precondition(presentations.count==64 && rejected==8)
var pairs=0,maxOverlap=0
for (center,old) in presentations{
    for d in [SIMD2<Int32>(1,0),.init(-1,0),.init(0,1),.init(0,-1)]{
        let next=V8CellID(x:center.x+d.x,z:center.z+d.y)
        guard let new=presentations[next] else{continue}
        maxOverlap=max(maxOverlap,try contract.expandedPresentationOverlap(from:old,to:new))
        pairs+=1
    }
}
precondition(pairs>=224 && maxOverlap<=V15PrimaryOwnership.expandedPresentationLimit)
let spawn=V8CellID(x:0,z:0),p=presentations[spawn]!
rejects{_=try contract.expandedPresentation(center:spawn,surfaces:[surfaceByID[spawn]!])}
rejects{_=try contract.expandedPresentation(center:spawn,surfaces:Array(repeating:surfaceByID[spawn]!,count:9))}
rejects{_=try contract.expandedPresentationOverlap(from:p,to:p)}
print("EXPANDED FACADE PRESENTATION PASS halos=\(presentations.count) held=\(rejected) cardinalPairs=\(pairs) maxInstances=\(maxInstances) maxSteady=\(maxSteady) maxOverlap=\(maxOverlap)")

 // Exercise the exact same streaming callback as the Metal renderer.
 // A failed ownership callback must stop before the foundation upload.
let streamedID=V8CellID(x:0,z:0)
var stageOrder=[String](),streamedSurface:V15PrimaryOwnership.Surface?
let streamed=try reader.stream(streamedID,roadPage:{_ in stageOrder.append("road")},flatLayer:{layer in
    stageOrder.append(layer.kind == .context ? "context":"foundation")
},verifySurface:{road,contact,contextID,foundation,native in
    streamedSurface=try contract.prepareExpandedSurface(road:road,contact:contact,
        contextID:contextID,foundation:foundation,native:native)
    stageOrder.append("ownership")
})
let expected=surfaceByID[streamedID]!
precondition(streamedSurface?.buildingIDs==expected.buildingIDs && streamedSurface?.padRuns==expected.padRuns)
precondition(streamed.road==expected.road && Array(stageOrder.suffix(3))==["context","ownership","foundation"])
enum FacadeUploadFailure:Error{case rejected}
var foundationUploads=0
do{
    _=try reader.stream(streamedID,roadPage:{_ in},flatLayer:{layer in
        if layer.kind == .foundation{foundationUploads+=1}
    },verifySurface:{_,_,_,_,_ in throw FacadeUploadFailure.rejected})
    fatalError("rejected facade surface returned a native receipt")
}catch FacadeUploadFailure.rejected{}
precondition(foundationUploads==0)
let retry=try reader.stream(streamedID,roadPage:{_ in},flatLayer:{_ in})
precondition(retry.road==streamed.road && retry.contact==streamed.contact)
print("EXPANDED FACADE STREAM PASS exact ownership before upload, rejected foundation, byte-exact retry")
