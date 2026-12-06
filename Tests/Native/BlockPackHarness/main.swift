import Foundation
import CryptoKit
let source=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
let candidate=URL(fileURLWithPath:CommandLine.arguments[2],isDirectory:true)
let report=URL(fileURLWithPath:CommandLine.arguments[3])
struct Manifest:Decodable{
    struct Row:Decodable{let name:String;let raw,stored:Int;let packed:Bool;let sha256:String?}
    let files:[Row]
}
let manifest=try JSONDecoder().decode(Manifest.self,from:Data(contentsOf:report))
var verified=0
for row in manifest.files where row.packed{
    let path=candidate.appendingPathComponent(row.name)
    let reader=try V14BlockFile(url:path,expected:row.raw)
    precondition(reader.isPacked)
    var sha=SHA256()
    var offset=0
    // Deliberately unaligned reads exercise cross-block joins and tail lengths.
    while offset<row.raw {
        let n=min(390_013,row.raw-offset)
        sha.update(data:try reader.read(offset:offset,count:n));offset+=n
    }
    let actual=sha.finalize().map{String(format:"%02x",$0)}.joined()
    precondition(actual==row.sha256)
    verified+=row.raw
}
for kind in [V8PackKind.lines,.massing,.skyline,.staticMesh,.scenery,.street,.boroughs,.terrain]{
    let name=kind.stem+".index.json"
    let rawIndex=source.appendingPathComponent(name),packedIndex=candidate.appendingPathComponent(name)
    let original=try Data(contentsOf:rawIndex,options:.mappedIfSafe)
    let decoded=try V14BlockFile.indexData(url:packedIndex,maximum:(kind == .terrain ? 64:32)*1024*1024)
    precondition(original==decoded)
    print("V14_INDEX_PARITY "+name+" logical=\(decoded.count)")
    let a=try V8LinePack(directory:source,kind:kind),b=try V8LinePack(directory:candidate,kind:kind)
    precondition(Set(a.indexedCells)==Set(b.indexedCells))
    for id in a.indexedCells.sorted(by:{$0.x==$1.x ? $0.z<$1.z:$0.x<$1.x}).prefix(24){
        let x=try a.read(id),y=try b.read(id)
        precondition(x.vertices==y.vertices && x.materialIDs==y.materialIDs && x.attributes==y.attributes)
        precondition(b.readReservationBytes(id)>=a.readReservationBytes(id))
    }
}
// Check the same whole-payload decode entry point used by the tree loader,
// and the logical extent used before admitting GPU/bootstrap allocations.
for name in ["furniture-mesh.bin","furniture-poses.bin","trees-mesh.bin","trees-atlas.bin","trees-placements.json"]{
    guard let row=manifest.files.first(where:{$0.name==name}),let sha=row.sha256 else{fatalError("Missing bootstrap asset "+name)}
    let raw=source.appendingPathComponent(name),packed=candidate.appendingPathComponent(name)
    let logical=try V14BlockFile.logicalSize(url:packed,maximum:128*1024*1024)
    precondition(logical==row.raw)
    let expected=try Data(contentsOf:raw,options:.mappedIfSafe)
    let decoded=try V14BlockFile.verifiedData(url:packed,expected:row.raw,maximum:128*1024*1024,sha256:sha)
    precondition(decoded==expected)
    do{_ = try V14BlockFile.verifiedData(url:packed,expected:row.raw,maximum:128*1024*1024,sha256:String(repeating:"0",count:64));fatalError("Wrong bootstrap hash accepted")}
    catch is V8PackError{}
    print("V14_BOOTSTRAP_PARITY "+name+" logical=\(logical) stored=\(row.stored)")
}
let row=manifest.files.first(where:{$0.packed})!
let bad=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
defer{try? FileManager.default.removeItem(at:bad)}
try FileManager.default.copyItem(at:candidate.appendingPathComponent(row.name),to:bad)
let fh=try FileHandle(forUpdating:bad)
try fh.seek(toOffset:24)
try fh.write(contentsOf:Data(repeating:255,count:8))
try fh.close()
do{_ = try V14BlockFile(url:bad,expected:row.raw);fatalError("Corrupt table accepted")}
catch let error as V8PackError{print("Expected rejection: \(error.localizedDescription)")}
print("V14_BLOCK_PARITY verifiedBytes=\(verified)")
