import Foundation

func site(_ id:UInt32,_ x:Float,_ z:Float=0,_ y:Float=24.02)->V15PrimaryLampSite{
    .init(id:id,propID:id+1000,x:x,y:y,z:z,originalY:4.02,offsetY:y-4.02,
          range:14.5,intensity:30,color:0xffe0aa,cell:[Int32(floor(x/64)),Int32(floor(z/64))])
}
let fixtures=(0..<20).map{site(UInt32($0),Float($0)+1)}
let allowed=Set(fixtures.map(\.propID))
let pool=try V15PrimaryLampPool(sites:Array(fixtures.reversed()),allowedProps:allowed)
let night=pool.sample(x:0,z:0,glow:1.55,pressure:0)
precondition(night.ids==Array(0..<12).map(UInt32.init))
precondition(night.records.count==36 && night.records[0]==SIMD4(1,24.02,0,14.5))
precondition(night.records[1].w>0 && night.records[2]==SIMD4(0,-1,0,0))
let lower=pool.sample(x:0,z:0,glow:1.55,pressure:1)
precondition(lower.count==6 && lower.records.dropFirst(18).allSatisfy{$0 == .zero})
for sample in [pool.sample(x:0,z:0,glow:0.24,pressure:0),
               pool.sample(x:0,z:0,glow:1.55,pressure:2),
               pool.sample(x:.nan,z:0,glow:1.55,pressure:0),
               pool.sample(x:300,z:300,glow:1.55,pressure:0)]{
    precondition(sample.count==0 && sample.records.allSatisfy{$0 == .zero})
}
let shifted=pool.sample(x:3,z:2,glow:1.55,pressure:0)
let i=shifted.ids.firstIndex(of:0)!
precondition(shifted.records[3*i]==SIMD4(-2,24.02,-2,14.5))
let tie=try V15PrimaryLampPool(sites:[site(8,-1),site(7,1)],allowedProps:[1008,1007])
precondition(tie.sample(x:0,z:0,glow:1.55,pressure:0).ids==[7,8])
let one=try V15PrimaryLampPool(sites:[site(0,0)],allowedProps:[1000])
let values=one.sample(x:0,z:0,glow:1.55,pressure:0).records
let near=V15PrimaryLampPool.referenceContribution(position:.init(0,20,0),normal:.init(0,1,0),records:values)
let back=V15PrimaryLampPool.referenceContribution(position:.init(0,20,0),normal:.init(0,-1,0),records:values)
let outside=V15PrimaryLampPool.referenceContribution(position:.init(30,20,0),normal:.init(0,1,0),records:values)
precondition(near.x>near.y && near.y>near.z && near.z>0 && back == .zero && outside == .zero)
do{
    _=try V15PrimaryLampPool(sites:[site(0,0),site(0,1)],allowedProps:[1000])
    fatalError("duplicate source accepted")
}catch V15PrimaryLampPool.Invalid.identity{}
do{
    _=try V15PrimaryLampPool(sites:[site(0,0)],allowedProps:[])
    fatalError("unqualified prop accepted")
}catch V15PrimaryLampPool.Invalid.identity{}
print("V15 primary lamp pool PASS deterministic ordering, pressure, day/night, camera-relative XZ, surveyed Y, Lambert response")
