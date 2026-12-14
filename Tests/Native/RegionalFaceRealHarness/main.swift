import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

// Exercise the exact retained real producer output with an actual digest
// function. The synthetic fixture never participates in this verification.
enum RealHarnessError:Error{case arguments,identity,receipt,budget,callback}
func require(_ condition:@autoclosure ()->Bool,_ label:String){
    precondition(condition(),label)
}
func actualSHA(_ data:Data,_ expected:String)->Bool{
    #if canImport(CryptoKit)
    return SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()==expected
    #else
    let p=Process(),input=Pipe(),output=Pipe()
    p.executableURL=URL(fileURLWithPath:"/usr/bin/sha256sum")
    p.standardInput=input;p.standardOutput=output
    do{
        try p.run()
        try input.fileHandleForWriting.write(contentsOf:data)
        try input.fileHandleForWriting.close()
        let d=output.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus==0,let text=String(data:d,encoding:.utf8) else{return false}
        return text.split(separator:" ").first.map(String.init)==expected
    }catch{
        try? input.fileHandleForWriting.close()
        if p.isRunning{p.terminate();p.waitUntilExit()}
        return false
    }
    #endif
}

typealias Face=V15RegionalFacePack
typealias Terrain=V15RegionalTerrainPack
typealias Road=V15RegionalRoadPack

struct RunTotals{
    var cells=0
    var faces=0
    var vertices=0
    var contacts=0
    var pages=0
    var packed=0
    var source=0
    var largestDecode=0
    var largestCell=0
    var largestPage=0
    var firstPass=0
    var secondPass=0

    mutating func observe(_ r:Face.Receipt,pages actualPages:Int,faces actualFaces:Int,
                          vertices actualVertices:Int,bytes actualBytes:Int){
        require(actualPages==r.pageCount && actualFaces==r.triangles &&
                actualVertices==r.vertices && actualBytes==r.renderBytes,"callback census")
        cells+=1
        faces+=actualFaces
        vertices+=actualVertices
        contacts+=r.contactCandidates
        pages+=actualPages
        packed+=r.payloadBytes
        source+=r.sourceBytes
        largestDecode=max(largestDecode,r.requestBytes)
        largestCell=max(largestCell,r.renderBytes)
        firstPass+=1
    }
    func matches(_ pin:Face.Retained)->Bool{
        cells==pin.cells && faces==pin.triangles && vertices==pin.vertices &&
            contacts==pin.contactCandidates && pages==pin.pages &&
            packed==pin.bytes && source==pin.sourceBytes
    }
}
func verify(root:URL,sourceRoot:URL,terrainRoot:URL,originalIndex:URL,
            sector:Road.Sector)throws{
    guard let pin=Face.retained[sector],pin.valid else{throw RealHarnessError.identity}
    let terrain=try Terrain(root:terrainRoot,expectedRevision:Road.terrainPin,
        expectedVerification:Road.terrainVerification,budget:24*1024*1024,verify:actualSHA)
    require(terrain.geometryCount==2259 && terrain.inheritedCount==110 &&
            terrain.heldCount==1 && terrain.absentCount==44,"actual terrain census")
    let source=try Road(root:sourceRoot,sector:sector,expectedRevision:sector.pin,
        originalIndex:originalIndex,terrainRevision:terrain.revision,meshDigest:terrain.meshDigest,verify:actualSHA)
    let pack=try Face(retained:root,source:source,verify:actualSHA)
    require(pack.keys==source.keys && pack.revision==pin.revision,"actual source inventory")
    var totals=RunTotals()
    var heaviest:Face.Receipt?
    for key in pack.keys{
        guard let expected=pack.receipt(key),let original=source.receipt(key),
              expected.terrainSHA256==terrain.meshDigest(key),
              expected.triangles==original.triangles,expected.contactCandidates==original.contactCandidates,
              expected.requestBytes<=Face.maximumPageRequest else{throw RealHarnessError.receipt}
        if heaviest==nil || expected.requestBytes>heaviest!.requestBytes{heaviest=expected}
        var pages=0,faces=0,vertices=0,bytes=0
        let actual=try pack.stream(key,budget:expected.requestBytes){page in
            require(page.bytes==page.vertexCount*20+page.triangles*16,"Metal ABI bytes")
            require(page.triangles>0 && page.triangles<=16000,"page capacity")
            require(page.indices.count==page.triangles*6,"index span")
            require(page.faces.count==page.triangles*8,"face span")
            require(page.materials.count==page.triangles*2,"material span")
            pages+=1;faces+=page.triangles;vertices+=page.vertexCount;bytes+=page.bytes
            totals.largestPage=max(totals.largestPage,page.bytes)
        }
        require(actual==expected,"entire cell verified")
        totals.observe(expected,pages:pages,faces:faces,vertices:vertices,bytes:bytes)
    }
    require(totals.matches(pin) && totals.firstPass==pin.cells,"retained exact census")
    guard let maxReceipt=heaviest else{throw RealHarnessError.identity}
    // Verify that rejecting a request before allocation does not call
    // the consumer, and that a failed consumer cannot poison a retry.
    var rejectedCallbacks=0
    do{
        _=try pack.stream(maxReceipt.key,budget:maxReceipt.requestBytes-1){_ in rejectedCallbacks+=1}
        throw RealHarnessError.budget
    }catch Face.Invalid.budget{}
    require(rejectedCallbacks==0,"budget preflight")
    var aborted=0
    do{
        _=try pack.stream(maxReceipt.key,budget:maxReceipt.requestBytes){_ in
            aborted+=1
            throw RealHarnessError.callback
        }
        throw RealHarnessError.receipt
    }catch RealHarnessError.callback{}
    require(aborted==1,"consumer failure stops stream")
    let restored=try pack.stream(maxReceipt.key,budget:maxReceipt.requestBytes){_ in totals.secondPass+=1}
    require(restored==maxReceipt && totals.secondPass==maxReceipt.pageCount,"complete retry")
    // A held cell has no receipt and no bytes to send to the GPU.
    var held=0
    for x in -24..<24{for z in -24..<24{
        let key=Face.Key(x:x,z:z)
        guard sector.contains(key),source.receipt(key)==nil else{continue}
        require(pack.receipt(key)==nil,"held identity")
        let result=try pack.stream(key,budget:Face.maximumPageRequest){_ in
            fatalError("held resource escaped")
        }
        require(result==nil,"held result")
        held+=1
    }}
    require(held==576-pin.cells,"held partition")
    print("REGIONAL_REAL_FACE PASS sector=\(sector.rawValue) cells=\(totals.cells) " +
        "faces=\(totals.faces) vertices=\(totals.vertices) pages=\(totals.pages) " +
        "contactCandidates=\(totals.contacts) packed=\(totals.packed) source=\(totals.source) " +
        "maxDecodeRequest=\(totals.largestDecode) maxCellRenderBytes=\(totals.largestCell) " +
        "maxPageRenderBytes=\(totals.largestPage) held=\(held) retryPages=\(totals.secondPass)")
}
let args=CommandLine.arguments
guard args.count==6,let sector=Road.Sector(rawValue:args[5]) else{throw RealHarnessError.arguments}
try verify(root:URL(fileURLWithPath:args[1],isDirectory:true),
    sourceRoot:URL(fileURLWithPath:args[2],isDirectory:true),
    terrainRoot:URL(fileURLWithPath:args[3],isDirectory:true),
    originalIndex:URL(fileURLWithPath:args[4]),sector:sector)
