import Foundation
typealias Plan=V15PrimaryHaloPlan
func id(_ x:Int32,_ z:Int32)->V8CellID{.init(x:x,z:z)}
let centers=(-3...3).flatMap{x in (-3...3).map{z in id(Int32(x),Int32(z))}}
let all=Set((-4...4).flatMap{x in (-4...4).map{z in id(Int32(x),Int32(z))}})
let costs=Dictionary(uniqueKeysWithValues:all.map{($0,Plan.Cost(resident:1_000_000,request:2_000_000))})
var edges=0,cardinal=0,diagonal=0
for a in centers{
    let old=Plan.halo(a)
    precondition(old.count==9)
    for b in centers where a != b && abs(a.x-b.x)<=1 && abs(a.z-b.z)<=1{
        let p=try Plan(source:a,target:b,active:old,qualified:all,costs:costs,
                       currentBytes:10_000_000,presentationAllowance:250_000,limit:128*1024*1024)
        let next=Plan.halo(b)
        precondition(p.keep.union(p.retire)==old)
        precondition(p.keep.union(Set(p.load))==next)
        precondition(p.keep.isDisjoint(with:p.retire) && Set(p.load).isDisjoint(with:old))
        precondition(p.modeledPeak<=128*1024*1024)
        if a.x==b.x || a.z==b.z{
            cardinal+=1;precondition(p.load.count==3 && p.keep.count==6)
        }else{diagonal+=1;precondition(p.load.count==5 && p.keep.count==4)}
        edges+=1
    }
}
precondition(edges==312 && cardinal==168 && diagonal==144)
let start=id(0,0),next=id(0,-1),old=Plan.halo(start)
func reject(_ expected:Plan.Invalid,_ work:()throws->Void){
    do{try work();fatalError("invalid transition accepted")}
    catch let e as Plan.Invalid{precondition(e==expected)}
    catch{fatalError("wrong error")}
}
reject(.ownership){
    _=try Plan(source:start,target:next,active:old,qualified:all.subtracting([id(0,-2)]),
               costs:costs,currentBytes:10_000_000,presentationAllowance:0,limit:128*1024*1024)
}
reject(.budget){
    _=try Plan(source:start,target:next,active:old,qualified:all,costs:costs,
               currentBytes:127*1024*1024,presentationAllowance:0,limit:128*1024*1024)
}
reject(.domain){
    _=try Plan(source:start,target:id(4,0),active:old,qualified:all,costs:costs,
               currentBytes:0,presentationAllowance:0,limit:128*1024*1024)
}
reject(.identity){
    _=try Plan(source:start,target:next,active:old.subtracting([start]),qualified:all,costs:costs,
               currentBytes:0,presentationAllowance:0,limit:128*1024*1024)
}
precondition(Plan.center(x:-0.001,z:-64.001)==id(-1,-2))
precondition(Plan.center(x:.nan,z:0)==nil)
precondition(Plan.intent(x:5,z:0.05,dx:0,dz:-1)==next)
precondition(Plan.confined(x:5,z:0.05,dx:0.3,dz:-1,to:start)==SIMD2(0.3,0))
precondition(Plan.confined(x:63.95,z:63.95,dx:1,dz:1,to:start) == .zero)
precondition(Plan.confined(x:5,z:0.05,dx:0,dz:1,to:start)==SIMD2(0,1))
print("V15 halo plan PASS 312 directed edges, 168 cardinal, 144 diagonal; ownership/budget/domain/identity refusal and seam input confinement")
