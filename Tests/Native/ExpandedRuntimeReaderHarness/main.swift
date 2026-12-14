import Foundation
let args=CommandLine.arguments
guard args.count==2 else{fatalError("expanded runtime root")}
let root=URL(fileURLWithPath:args[1],isDirectory:true)
#if canImport(CryptoKit)
let verify:((Data,String)->Bool)?=nil
#else
let tmp=FileManager.default.temporaryDirectory.appendingPathComponent("v15-expanded-"+UUID().uuidString)
defer{try? FileManager.default.removeItem(at:tmp)}
let verify:((Data,String)->Bool)?={data,digest in
    do{
        try data.write(to:tmp)
        let p=Process(),pipe=Pipe()
        p.executableURL=URL(fileURLWithPath:"/usr/bin/sha256sum")
        p.arguments=[tmp.path];p.standardOutput=pipe
        try p.run()
        let raw=pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus==0 && String(decoding:raw,as:UTF8.self).split(separator:" ").first.map(String.init)==digest
    }catch{return false}
}
#endif
let source=try V15ExpandedRuntimeSource(root:root,verify:verify)
var centers=Set<V8CellID>(),eligible=Set<V8CellID>()
for id in source.ids{
    if V15ExpandedRuntimeSource.halo(id).count==9{
        centers.insert(id)
        if (try? source.initialPlan(id)) != nil{eligible.insert(id)}
    }
}
precondition(centers.count==72 && eligible.count==64)
var directed=0,peak=0,edges=[V8CellID:Set<V8CellID>]()
for a in centers{
    for d in [SIMD2<Int32>(-1,0),SIMD2<Int32>(1,0),SIMD2<Int32>(0,-1),SIMD2<Int32>(0,1)]{
        let b=V8CellID(x:a.x+d.x,z:a.z+d.y)
        if let p=try? source.transition(from:a,to:b,active:V15ExpandedRuntimeSource.halo(a),observedBytes:0){
            precondition(p.load.count==3 && p.keep.count==6 && p.retire.count==3)
            directed+=1;peak=max(peak,p.modeledPeak);edges[a,default:[]].insert(b)
        }
    }
}
var seen:Set<V8CellID>=[.init(x:0,z:0)],queue=Array(seen)
while !queue.isEmpty{
    for b in edges[queue.removeFirst()] ?? [] where seen.insert(b).inserted{queue.append(b)}
}
precondition(directed==224 && seen.count==64 && peak==127278952)
precondition(V15PrimaryHaloPlan.halo(.init(x:4,z:3)).isEmpty)
precondition(V15ExpandedRuntimeSource.halo(.init(x:4,z:3)).count==9)
do{
    _=try source.transition(from:.init(x:0,z:0),to:.init(x:0,z:-1),
        active:V15ExpandedRuntimeSource.halo(.init(x:0,z:0)),observedBytes:V15ExpandedRuntimeSource.global)
    fatalError("over-budget transition accepted")
}catch{}
print("EXPANDED SWIFT PLAN PASS centers=72 eligible=64 directions=\(directed) reachable=\(seen.count) peak=\(peak)")
var pages=0,road=0,contact=0,context=0,foundation=0,ground=0,air=0
var held=0
for id in source.ids{
    if !source.qualified.contains(id){
        do{_ = try source.prepare(id);fatalError("held cell delivered")}
        catch V15ExpandedRuntimeSource.Fault.held{held+=1}
    }
    var local=0
    let cell=try source.prepare(id,requireOwnership:false){page in local+=1;precondition(page.bytes>0)}
    precondition(cell.road.pageCount==local && cell.id==id)
    pages+=local;road+=cell.road.triangles;contact+=cell.road.contactTriangles
    context+=cell.context.triangles;foundation+=cell.foundation.triangles
    ground+=cell.obstacles.ground.count;air+=cell.obstacles.air.count
}
precondition(source.ids.count==110 && held==10 && pages==376 && road==5249947 && contact==3336335)
precondition(context==1360465 && foundation==111844 && ground==582 && air==898)
// Check the new serial upload seam independently of Metal and compare
// its exact contact and native source receipts to the full reader.
let probeID=V8CellID(x:0,z:0)
let reference=try source.prepare(probeID)
var streamedPages=0
var kinds=[V15FlatLayer.Kind]()
let streamed=try source.stream(probeID,roadPage:{p in
    precondition(p.bytes>0);streamedPages+=1
},flatLayer:{layer in
    kinds.append(layer.kind)
    let expected=layer.kind == .context ? reference.context:reference.foundation
    precondition(layer.vertices==expected.vertices && layer.indices==expected.indices)
})
precondition(streamed.road==reference.road && streamed.contact==reference.contact &&
    streamed.obstacles.originalPayload==reference.obstacles.originalPayload)
precondition(streamedPages==reference.road.pageCount && kinds==[.context,.foundation])
enum UploadFailure:Error{case cancelled}
do{
    _=try source.stream(probeID,roadPage:{_ in throw UploadFailure.cancelled},flatLayer:{_ in fatalError("flat stage after failed road")})
    fatalError("failed upload returned native receipt")
}catch UploadFailure.cancelled{}
let retry=try source.stream(probeID,roadPage:{_ in},flatLayer:{_ in})
precondition(retry.contact==reference.contact)
print("EXPANDED STREAM STAGING PASS exact CPU payload parity, cancelled upload, retry")
let world=root.appendingPathComponent("World")
do{
    _=try V15FaceRoadPack(root:root.appendingPathComponent("FaceRoads"),complete:world,
        expectedComplete:source.receipt.parentSHA256,expectedCompact:source.receipt.faceSHA256,verify:verify)
    fatalError("legacy reader accepted expanded schema")
}catch V15FaceRoadPack.Invalid.manifest{}
do{
    _=try V15FlatLayerPack(root:root.appendingPathComponent("FlatLayers"),completeManifest:world.appendingPathComponent("complete.json"),
        expectedRevision:source.receipt.flatSHA256,verify:verify,expandedWorld:String(repeating:"a",count:64),expandedParent:source.receipt.parentSHA256)
    fatalError("wrong world revision accepted")
}catch V15FlatLayerPack.Invalid.manifest{}
print("EXPANDED SWIFT READER PASS cells=110 pages=\(pages) road=\(road) contact=\(contact) context=\(context) foundation=\(foundation) ground=\(ground) air=\(air) held=\(held)")
