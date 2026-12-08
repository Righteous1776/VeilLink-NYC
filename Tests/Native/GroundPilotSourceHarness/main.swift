import Foundation
let root=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
// The packager and separate Python hash audit verify files before Linux
// runs this injected checksum path. Apple uses CryptoKit.
let source=try V15GroundPilotSource(root:root,verify:{_,_ in true})
var visual=0,contact=0,peak=0
for x in -2...2{for z in -2...2{
    let c=try source.load(.init(x:Int32(x),z:Int32(z)))
    precondition(c.background?.omittedQuads==0 && c.background?.triangleCount==8192)
    precondition(c.urban==nil && c.id==V8CellID(x:Int32(x),z:Int32(z)))
    precondition(c.chargedBytes<=20*1024*1024)
    visual+=c.visual.count/3
    contact+=c.contact.count/3
    peak=max(peak,c.chargedBytes)
}}
precondition(visual==source.triangleCount && contact>0)
print("V15 isolated source 25 cells visual=\(visual) contact=\(contact) peakCharged=\(peak) PASS")
