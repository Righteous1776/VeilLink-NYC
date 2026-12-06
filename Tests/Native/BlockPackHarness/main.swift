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
    let a=try V8LinePack(directory:source,kind:kind),b=try V8LinePack(directory:candidate,kind:kind)
    precondition(Set(a.indexedCells)==Set(b.indexedCells))
    for id in a.indexedCells.sorted(by:{$0.x==$1.x ? $0.z<$1.z:$0.x<$1.x}).prefix(24){
        let x=try a.read(id),y=try b.read(id)
        precondition(x.vertices==y.vertices && x.materialIDs==y.materialIDs && x.attributes==y.attributes)
        precondition(b.readReservationBytes(id)>=a.readReservationBytes(id))
    }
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
