import Foundation
let args=CommandLine.arguments
guard args.count==5 else{fatalError("ownership JSON, original world, frozen root, staging receipt")}
let ownershipURL=URL(fileURLWithPath:args[1]),original=URL(fileURLWithPath:args[2],isDirectory:true)
let archive=URL(fileURLWithPath:args[3],isDirectory:true),staging=URL(fileURLWithPath:args[4])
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
let contract=try V15PrimaryOwnership(data:raw,expectedRevision:V15PrimaryOwnership.pinnedRevision,verify:verify)
let frozen=try V15FrozenUrbanSource(root:archive,stagingData:Data(contentsOf:staging),
    stagingRevision:V15FrozenUrbanSource.pinnedStagingRevision,verify:verify)
precondition(!contract.canActivateDefaultWorld && contract.cells.count==81 && contract.components.count==294 && contract.groupCount==95)
precondition(contract.totals["replaceStaticTriangles"]==2162 && contract.totals["retainStaticTriangles"]==16224)
precondition(contract.totals["buildingTriangles"]==6524 && contract.totals["padTriangles"]==81215)
precondition(contract.blockerCells["unresolved-massing"]==18 && contract.totals["unresolvedMassingMemberships"]==65)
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
    let foundation=try frozen.flat.load(id,.foundation)
    let spans=try contract.foundationPads(foundation)
    precondition(spans==receipt.padRuns)
    pads+=spans.reduce(0){$0+$1.count}
    buildings+=receipt.buildingTriangles
    staticKept+=index;staticRemoved+=receipt.replaceStaticTriangles
}
precondition(cells.count==81 && staticKept==16224 && staticRemoved==2162 && pads==81215 && buildings==6524)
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
precondition(translated==294 && seen==Set(contract.components.keys) && unchanged>0)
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
print("V15 primary-world exact Swift ownership PASS cells=\(cells.count) translatedComponents=\(translated) preservedStatic=\(staticKept) replacedStatic=\(staticRemoved) padFaces=\(pads) diagnosticBuildingFaces=\(buildings) defaultActivation=false")

// Optionally hand the identical assembled bytes to V15FrozenSeamMovement
// and the local geometry preview. Never install these diagnostics as a pack.
let export = ProcessInfo.processInfo.environment["NYC_SURFACE_EXPORT"].map {
    URL(fileURLWithPath: $0, isDirectory: true)
}
if let root = export {
    for folder in ["Contact", "Foundation", "Visual"] {
        try fm.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
    }
}
var surfaces = [V15PrimaryOwnership.Surface]()
var roadFaces = 0, contactFaces = 0
for id in cells.sorted(by: { ($0.z, $0.x) < ($1.z, $1.x) }) {
    let stem = "\(id.x)_\(id.z)"
    var visual = Data()
    guard let pair = try frozen.face.deriveContact(id, receive: { page in
        if export != nil { visual.append(page.expand().positions) }
    }) else { fatalError("missing road") }
    let context = try frozen.flat.load(id, .context)
    let foundation = try frozen.flat.load(id, .foundation)
    let ready = try contract.prepareSurface(source: frozen, road: pair.receipt, contact: pair.bytes,
                                            context: context, foundation: foundation)
    let native = ready.physics
    precondition(ready.visual.id == native.id && !ready.visual.blockers.isEmpty)
    precondition(ready.visual.padRuns.reduce(0) { $0 + $1.count } == native.padTriangles)
    if surfaces.isEmpty {
        var broken = pair.bytes
        broken[0] ^= 1
        rejects { _ = try contract.prepareSurface(source: frozen, road: pair.receipt, contact: broken,
                                                  context: context, foundation: foundation) }
        rejects { _ = try contract.prepareSurface(source: frozen, road: pair.receipt, contact: pair.bytes,
                                                  context: foundation, foundation: context) }
        rejects { _ = try contract.facadeInstances([ready.visual, ready.visual]) }
    }
    surfaces.append(ready.visual)
    roadFaces += pair.receipt.triangles
    contactFaces += native.contactTriangles
    if let root = export {
        try native.contact.write(to: root.appendingPathComponent("Contact/\(stem).tri"))
        var f = Data("NYCFND01".utf8)
        func wordOut(_ value: UInt32) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { f.append(contentsOf: $0) }
        }
        func boxOut(_ b: V15UrbanBox) {
            wordOut(b.id)
            for v in [b.x,b.z,b.halfX,b.halfZ,b.yaw] { wordOut(v.bitPattern) }
        }
        wordOut(UInt32(bitPattern: id.x)); wordOut(UInt32(bitPattern: id.z))
        for n in [foundation.triangles, native.boxes.count, native.air.count,
                  native.buildingTriangles, native.padTriangles] { wordOut(UInt32(n)) }
        let all = foundation.expand()
        f.append(all)
        for b in native.boxes { boxOut(b) }
        for a in native.air { boxOut(a.box); wordOut(a.minY.bitPattern); wordOut(a.maxY.bitPattern) }
        try f.write(to: root.appendingPathComponent("Foundation/\(stem).fnd"))
        visual.append(context.expand())
        for r in ready.visual.padRuns { visual.append(all[r.first*48..<r.end*48]) }
        try visual.write(to: root.appendingPathComponent("Visual/\(stem).bin"))
    }
}
let draws = try contract.facadeInstances(surfaces)
precondition(draws.count == 294 * 3 && roadFaces == 5146427 && contactFaces == 3250896)
let reverseDraws = try contract.facadeInstances(surfaces.reversed())
precondition(draws == reverseDraws)
for (i,id) in contract.components.keys.sorted().enumerated() {
    let c = contract.components[id]!
    precondition(draws[i*3].y == c.translatedY && draws[i*3+2].x == -2048 - c.offsetY)
}
if let root = export {
    try draws.withUnsafeBytes { try Data($0).write(to: root.appendingPathComponent("facades.bin")) }
}
print("V15 primary surface join PASS cells=\(surfaces.count) road=\(roadFaces) contact=\(contactFaces) uniqueBuildings=\(draws.count/3) defaultActivation=false")
