import Foundation
import simd
func descriptor(_ family:String,_ params:[String:Double],texture:Bool=false)->V11MaterialDescriptor{
    .init(family:family,baseRGB:0x6b9e8c,legacyRGB:0xffffff,emissiveRGB:0,roughness:0.7,metalness:0,opacity:1,alphaTest:0,emissiveIntensity:0,side:0,transparent:false,nodeColor:true,nodeEmission:true,textureReferenced:texture,parameters:params)
}
let copper=V11MaterialGPU.encode(descriptor("landmark-weathered",["flood":0.45,"noise":0.25,"courses":0]))
precondition(copper.count==8 && MemoryLayout<SIMD4<Float>>.stride==16)
precondition(copper[0]==SIMD4<Float>(2,Float(0x6b9e8c),0.7,0))
precondition(copper[2]==SIMD4<Float>(0.25,0,0.45,0))
let granite=V11MaterialGPU.encode(descriptor("landmark-weathered",["courses":0.8,"flood":0.3]))
precondition(granite[2].y==0.8 && granite[2].z==0.3)
let facade=V11MaterialGPU.encode(descriptor("prewar",["windowWidth":2.5,"floorHeight":3.7,"windowGlassColor":0x162432,"windowRatioX":0.5]))
precondition(facade[0].x==7 && facade[2].x==2.5 && facade[3].y==Float(0x162432))
for theme in 0..<6{
    let billboard=V11MaterialGPU.encode(descriptor("billboard",["themeIndex":Double(theme)],texture:true))
    precondition(billboard.count==8 && billboard[0].x==19 && billboard[2].x==Float(theme))
}
precondition(V11MaterialGPU.encode(descriptor("texture",[:],texture:true))[0].x==0)
precondition(V11MaterialGPU.encode(descriptor("unresolved-node",[:]))[0].x==0)
print("V11 material shader ABI, authored parameters and explicit fallback PASS")

let box=V11MaterialGPU.encode(descriptor("prewar",["boxLocal":1,"boxX":100,"boxY":60,"boxZ":200,"boxW":20,"boxH":40,"boxD":30,"boxSeed":29.5,"cornerPier":1.2]))
precondition(box.count==V11MaterialGPU.vectorsPerMaterial)
precondition(box[6]==SIMD4<Float>(100,60,200,1.2))
precondition(box[7]==SIMD4<Float>(20,40,30,29.5))
precondition(facade[7] == .zero)
print("V11 landmark facade instance ABI PASS")

let land=V11MaterialGPU.encode(descriptor("borough-land",["ridge":1],texture:true))
precondition(land[0].x==16 && land[2].x==1)
let lawn=V11MaterialGPU.encode(descriptor("park-lawn",["midRGB":0x36682c,"sunRGB":0x6b9c3e]))
precondition(lawn[0].x==11 && lawn[2].x==Float(0x36682c))
let shore=V11MaterialGPU.encode(descriptor("bulkhead",["course":0.85,"wetLow":-1.95,"wetHigh":-1]))
precondition(shore[0].x==17 && shore[2].x==0.85 && shore[2].y == -1.95)
print("V11 urban material ABI PASS")
