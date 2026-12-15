import Foundation
typealias Pack=V15RegionalFoundationVisual
typealias Key=Pack.Key
func check(_ value:@autoclosure ()->Bool,_ label:String){precondition(value(),label)}
func reject(_ label:String,_ body:()throws->Void){
    do{try body();fatalError("accepted "+label)}catch{}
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
let pack=try Pack(root:folder,expectedRevision:digest,expectedTotals:totals,terrainDigest:lookup,verify:verify)
check(pack.keys==[key] && pack.triangleCount==1,"inventory")
let loaded=try pack.load(key,budget:r.requestBytes)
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
    var readCells=0,faces=0,building=0,pads=0,bytes=0,largest=0
    var maxReceipt:Pack.Receipt?
    for key in retained.keys{
        guard let expected=retained.receipt(key) else{fatalError("missing receipt")}
        check(expected.terrainSHA256==parent.meshDigest(key),"terrain lineage")
        guard let v=try retained.load(key,budget:expected.requestBytes) else{fatalError("missing retained visual")}
        check(v.receipt==expected && v.bytes.count==expected.visualBytes,"whole visual span")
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
