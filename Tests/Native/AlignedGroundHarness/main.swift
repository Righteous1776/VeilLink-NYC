import Foundation
// CI's preceding compiler verifies actual SHA256s. Linux has no CryptoKit;
// this injected verifier is only for the test, not the application path.
let root=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
let pack=try V15AlignedGroundPack(directory:root,verify:{_,_ in true})
var cells=0,vertices=0
for x in -8...7{for z in -8...7{
    if let c=try pack.load(x:x,z:z){
        precondition(c.worldVertices.count==c.pages.reduce(0){$0+$1.vertices.count})
        cells+=1;vertices+=c.worldVertices.count
    }
}}
precondition(cells==pack.tileCount && vertices>0)
print("V15 aligned runtime reader \(cells) cells \(vertices) shared vertices PASS")
