import Foundation
let root=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
let expected="48bd9431cfdf18efe221778e39fbba25d236fb58fdd96bd6813f3dec73483d67"
let pack=try V15FoundationPack(directory:root,expectedMassingSHA256:expected,verify:{_,_ in true})
var seen=Set<Int>(),members=0
for x in -12...12{for z in -12...12{
    for row in pack.cell(x:x,z:z){
        precondition(row.valid && row.renderSize.y>0 && row.minimumY<=row.buildingBase)
        seen.insert(row.id);members+=1
    }
}}
precondition(seen.count==944 && pack.count==944 && members==1750)
do{_ = try V15FoundationPack(directory:root,expectedMassingSHA256:"wrong",verify:{_,_ in true});fatalError("wrong massing accepted")}catch V15FoundationPack.Invalid.manifest{}
print("V15 real foundation pack IDs=\(seen.count), memberships=\(members) PASS")
