import Foundation
import CryptoKit

// This exercises the actual shared app transport, not a surrogate codec.
// Baseline and candidate are compared against the original pinned page
// digests, in both forward and reverse order. Host timing is not iPhone
// timing or qualification for default-world activation.
typealias Storage=V15RegionalPageStorage
struct Page:Decodable{
    let offset:UInt64
    let bytes:Int
    let sha256:String
    var span:Storage.Span{.init(offset:offset,bytes:bytes)}
}
struct Manifest:Decodable{
    struct Cell:Decodable{let pages:[Page]?}
    let cells:[Cell]?
    let rows:[Page]?
}
struct Pins:Decodable{
    let manifest:String
    let logicalBytes,storedBytes,pages:Int
}
struct Receipt:Decodable{
    let schema,sector,sourceManifestSHA256,logicalSHA256:String
    let logicalBytes,storedBytes,pages,reverseReads,previousStoredBytes:Int
    let previousZIPPayloadBytes,newZIPPayloadBytes,version:Int
    let originalPageHashesVerified,nativeDecoderQualified,actualIPA,releaseAccepted:Bool
}
enum Failure:Error{case arguments,identity,extent,decode}
func check(_ b:@autoclosure ()->Bool,_ message:String){
    precondition(b(),message)
}
func reject(_ label:String,_ body:()throws->Void){
    do{try body();fatalError("accepted "+label)}catch{}
}
func hash(_ data:Data)->String{
    SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()
}
func file(_ path:URL)throws->Data{
    try Data(contentsOf:path)
}
let pins=[
    "nw":("979aa4963443ec251aef49423d9b5126a8fc8a5b601e7855b14e62f42e682a08",1535,532218216),
    "ne":("4729b66375aff4abbf89b8f9a37a0c5787099736cd2666edacd65619d44741c3",1381,476860904),
    "sw":("354e78fb23d1c4ccdeb0601ed60f29a15afa60f6c30e604e92b3d7d1406dcc91",1591,553206212),
    "se":("d2f3b27a1972f85f948ec8eb03568a3601883da2e08813cd05d742ca5156b526",1390,474814612),
    "terrain":("b57adcaf4f0280e29428e6ae911870b04a5cfd17df6d23ef6fe4439265cfb93d",2259,357568872)
]
// Independent scalar oracle for the optimized inverse. Deliberately
// avoid using the production pointer writes or UInt16/32 reconstruction.
func scalarInverse(_ encoded:Data,indexOnly:Bool)throws->Data{
    let header:Int
    let layout:[(Int,Int,Int)]
    func count(_ offset:Int)->Int{
        (0..<4).reduce(0){$0 | (Int(encoded[offset+$1]) << (8*$1))}
    }
    if encoded.prefix(8)==Data("NYCFC001".utf8){
        let n=count(20),k=count(24)
        header=32;layout=[(k,20,4),(n,6,2),(n,8,4),(n,2,2)]
    }else if encoded.prefix(8)==Data("NYCADP01".utf8){
        header=24;layout=[(count(16),12,4),(count(20),12,4)]
    }else{throw Failure.decode}
    var result=Data(count:encoded.count)
    result.replaceSubrange(0..<header,with:encoded.prefix(header))
    var start=header
    for (section,entry) in layout.enumerated(){
        let (n,stride,width)=entry
        for field in Swift.stride(from:0,to:stride,by:width){
            var previous:UInt64=0
            let mask=(UInt64(1) << (width*8))-1
            for row in 0..<n{
                var value:UInt64=0
                for byte in 0..<width{
                    value |= UInt64(encoded[start+(field+byte)*n+row]) << (byte*8)
                }
                if !indexOnly || section==1{
                    previous=(previous+value)&mask;value=previous
                }
                for byte in 0..<width{
                    result[start+row*stride+field+byte]=UInt8(truncatingIfNeeded:value >> (byte*8))
                }
            }
        }
        start+=n*stride
    }
    check(start==encoded.count,"oracle extent")
    return result
}
func inverseFixtures()throws{
    // Arbitrary bit patterns, including overflow and unaligned record starts.
    // These test the inverse transform, not semantic mesh validity.
    var state:UInt64=0x123456789abcdef
    func randomByte()->UInt8{
        state=state &* 6364136223846793005 &+ 1
        return UInt8(truncatingIfNeeded:state >> 32)
    }
    func put(_ value:UInt32,_ at:Int,_ data:inout Data){
        for i in 0..<4{data[at+i]=UInt8(truncatingIfNeeded:value >> (8*i))}
    }
    var cases=0
    for n in [1,2,3,7,16,31,32,63,64,127,256,1024,16000]{
        for terrain in [false,true]{
            let k=terrain ? n+1 : min(n*3,n+1)
            let header=terrain ? 24:32
            let length=terrain ? header+12*(n+k):header+20*k+16*n
            var page=Data((0..<length).map{_ in randomByte()})
            page.replaceSubrange(0..<8,with:Data((terrain ? "NYCADP01":"NYCFC001").utf8))
            if terrain{put(UInt32(n),16,&page);put(UInt32(k),20,&page)}
            else{put(UInt32(n),20,&page);put(UInt32(k),24,&page);put(0,28,&page)}
            for indexOnly in [false,true]{
                let expected=try scalarInverse(page,indexOnly:indexOnly)
                let actual=try Storage.unPredict(page,indexOnly:indexOnly)
                check(actual==expected,"specialized inverse exact bytes")
                cases+=1
            }
        }
    }
    print("V15_PREDICTIVE_INVERSE PASS cases=\(cases)")
}

let args=CommandLine.arguments
guard args.count==4 || args.count==5 else{throw Failure.arguments}
let previous=URL(fileURLWithPath:args[1],isDirectory:true)
let candidate=URL(fileURLWithPath:args[2],isDirectory:true)
let sector=args[3]
let terrain=sector=="terrain"
let fixture=args.count==5
let manifestPin:String,pageCount:Int,logicalBytes:Int
let fixturePins:Pins?
if fixture{
    let p=try JSONDecoder().decode(Pins.self,from:file(URL(fileURLWithPath:args[4])))
    fixturePins=p;manifestPin=p.manifest;pageCount=p.pages;logicalBytes=p.logicalBytes
}else{
    guard let pin=pins[sector] else{throw Failure.arguments}
    fixturePins=nil;manifestPin=pin.0;pageCount=pin.1;logicalBytes=pin.2
}
let metadataName=terrain ? "regional-mesh.json":"regional-face-pages.json"
let payloadName=terrain ? "mesh.bin":"pages.bin"
let rawManifest=try file(previous.appendingPathComponent(metadataName))
let newManifest=try file(candidate.appendingPathComponent(metadataName))
check(hash(rawManifest)==manifestPin && rawManifest==newManifest,"original manifest binding")
for metadata in terrain ? ["verification.json"]:["verification.json","materials.json"]{
    let a=try file(previous.appendingPathComponent(metadata))
    let b=try file(candidate.appendingPathComponent(metadata))
    check(a==b,"unchanged pinned metadata")
}
let manifest=try JSONDecoder().decode(Manifest.self,from:rawManifest)
guard let pages=terrain ? manifest.rows:manifest.cells?.flatMap({$0.pages ?? []})
else{throw Failure.identity}
check(pages.count==pageCount && pages.reduce(0){$0+$1.bytes}==logicalBytes,"original page census")
let spans=pages.map(\.span)
let oldURL=previous.appendingPathComponent(payloadName)
let newURL=candidate.appendingPathComponent(payloadName)
let limit=terrain ? Storage.maximumTerrainBytes:Storage.maximumPageBytes
let old=try Storage(url:oldURL,logicalBytes:logicalBytes,manifestSHA256:manifestPin,spans:spans,spanLimit:limit)
let new=try Storage(url:newURL,logicalBytes:logicalBytes,manifestSHA256:manifestPin,spans:spans,spanLimit:limit)
let left=try FileHandle(forReadingFrom:oldURL)
let right=try FileHandle(forReadingFrom:newURL)
defer{try? left.close();try? right.close()}
let marker=try right.read(upToCount:8)
let v2=marker==Data("NYCRPG02".utf8)
let receipt:Receipt?
if let fixturePins{
    check(new.storedBytes==fixturePins.storedBytes && v2,"forced predictive fixture")
    receipt=nil
}else{
    let r=try JSONDecoder().decode(Receipt.self,from:file(candidate.appendingPathComponent("predictive-receipt.json")))
    check(r.schema=="nyc-v15-predictive-page-storage-candidate.v1" &&
          r.sector==sector && r.sourceManifestSHA256==manifestPin &&
          r.logicalBytes==logicalBytes && r.pages==pageCount && r.reverseReads==pageCount &&
          r.previousStoredBytes==old.storedBytes && r.storedBytes==new.storedBytes &&
          r.newZIPPayloadBytes<=r.previousZIPPayloadBytes &&
          r.originalPageHashesVerified && !r.nativeDecoderQualified && !r.actualIPA && !r.releaseAccepted &&
          new.storedBytes<=old.storedBytes && (r.version==2)==v2,"verified candidate receipt scope")
    receipt=r
}
var oldSeconds=0.0,newSeconds=0.0
var maximum=0
var oldHash=SHA256(),newHash=SHA256()
for p in pages{
    let a0=ProcessInfo.processInfo.systemUptime
    let a=try old.read(left,span:p.span)
    oldSeconds+=ProcessInfo.processInfo.systemUptime-a0
    let b0=ProcessInfo.processInfo.systemUptime
    let b=try new.read(right,span:p.span)
    newSeconds+=ProcessInfo.processInfo.systemUptime-b0
    check(a==b && hash(a)==p.sha256,"exact original page")
    oldHash.update(data:a);newHash.update(data:b)
    maximum=max(maximum,Storage.workspace(p.bytes))
}
let digest=oldHash.finalize().map{String(format:"%02x",$0)}.joined()
check(digest==newHash.finalize().map{String(format:"%02x",$0)}.joined(),"whole logical identity")
if let receipt{check(digest==receipt.logicalSHA256,"producer/native whole identity")}
for p in pages.reversed(){
    let a=try old.read(left,span:p.span)
    let b=try new.read(right,span:p.span)
    check(a==b && hash(b)==p.sha256,"exact reverse random access")
}
if fixture{
    try inverseFixtures()
    let original=try file(newURL)
    let tmp=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at:tmp,withIntermediateDirectories:true)
    defer{try? FileManager.default.removeItem(at:tmp)}
    let bad=tmp.appendingPathComponent("bad.bin")
    func open(_ data:Data)throws->Storage{
        try data.write(to:bad)
        return try Storage(url:bad,logicalBytes:logicalBytes,manifestSHA256:manifestPin,spans:spans,spanLimit:limit)
    }
    for offset in [0,8,16,20,24,56,64,72,80,84,92]{
        var corrupted=original
        corrupted[offset]^=1
        reject("mutated predictive header/table \(offset)"){_=try open(corrupted)}
    }
    var wrongVersion=original
    wrongVersion[7]=49
    reject("V1 cannot use predictive modes"){_=try open(wrongVersion)}
    reject("truncated candidate"){_=try open(Data(original.dropLast()))}
    var extended=original;extended.append(0)
    reject("trailing candidate bytes"){_=try open(extended)}
    let reopened=try open(original)
    check(reopened.storedBytes==new.storedBytes,"reopen valid candidate")
}
print("V15_PREDICTIVE_NATIVE PASS sector=\(sector) fixture=\(fixture) pages=\(pageCount) logical=\(logicalBytes) previous=\(old.storedBytes) candidate=\(new.storedBytes) reverse=\(pageCount) maxWorkspace=\(maximum) oldReadSeconds=\(oldSeconds) newReadSeconds=\(newSeconds) v2=\(v2) sha256=\(digest) defaultActivation=false")
