import Foundation
import simd

typealias V=SIMD3<Double>
func check(_ p:[SIMD4<Float>]){
    precondition(p.count==30)
    for i in 0..<15{
        let q=p[2*i],t=p[2*i+1]
        precondition([q.x,q.y,q.z,q.w,t.x,t.y,t.z,t.w].allSatisfy{$0.isFinite})
        precondition(abs(simd_length(q)-1)<0.001 && t.w==1)
    }
    func joint(_ b:Int,_ bind:V)->V{
        let q=p[2*b],t=p[2*b+1]
        let r=simd_quatd(ix:Double(q.x),iy:Double(q.y),iz:Double(q.z),r:Double(q.w))
        return r.act(bind)+V(Double(t.x),Double(t.y),Double(t.z))
    }
    for i in 0..<2{
        let s=i==0 ? 0.09:-0.09,b=7+i*4
        let hip=joint(b,V(s,0.92,0)),knee=joint(b+1,V(s,0.5,0)),ankle=joint(b+2,V(s,0.08,0))
        precondition(abs(simd_length(hip-knee)-0.42)<0.0001)
        precondition(abs(simd_length(knee-ankle)-0.42)<0.0001)
    }
}
for x in -8...8{for y in -8...8{for z in -8...8{
    let h=V(0,0.92,0),t=V(Double(x)*0.1,0.92+Double(y)*0.1,Double(z)*0.1)
    let s=V13PlantedRig.leg(hip:h,target:t,front:V(0,0,1))
    precondition(abs(simd_length(s.knee-h)-0.42)<1e-9)
    precondition(abs(simd_length(s.ankle-s.knee)-0.42)<1e-9)
}}}
var rig=V13PlantedRig(),other=V13PlantedRig()
var x=5000.0,z=4000.0,heading=0.0
var previous=rig.contacts,locked=0
for i in 0..<1200{
    let speed=i<120 ? 0.0:i<480 ? 1.55:i<840 ? 4.2:i<960 ? 1.55:0
    heading += (i>=480 && i<600 ? Double.pi/240:0)
    x+=sin(heading)*speed/60;z+=cos(heading)*speed/60
    let a=rig.update(x:x,z:z,ground:0.16,heading:heading,dt:1.0/60)
    let b=other.update(x:x,z:z,ground:0.16,heading:heading,dt:1.0/60)
    check(a);precondition(a==b)
    let contacts=rig.contacts
    if i>0{for j in 0..<2 where !previous[j].swing && !contacts[j].swing{
        precondition(previous[j].plant==contacts[j].plant);locked+=1
    }}
    previous=contacts
}
precondition(locked>200)
check(rig.update(x:x+5,z:z,ground:0.16,heading:heading,dt:1.0/60))
precondition(rig.update(x:.nan,z:0,ground:0,heading:0,dt:1.0/60).isEmpty)
check(rig.update(x:0,z:0,ground:0,heading:0,dt:1.0/60))
print("V13 planted rig: 4913 leg targets and 1200 deterministic pose frames")

let candidates=(1...20).map{(id:UInt32($0),distance:Double($0))}
let selected=V13CrowdIKSelection.choose(candidates,previous:[])
precondition(selected==Array(1...12).map{UInt32($0)})
let reversed=V13CrowdIKSelection.choose(Array(candidates.reversed()),previous:[])
precondition(selected==reversed)
let sticky=V13CrowdIKSelection.choose([(id:1,distance:24),(id:2,distance:24.001),(id:3,distance:18),(id:4,distance:18.001),(id:5,distance:.nan),(id:6,distance:-1),(id:3,distance:18)],previous:[1,2])
precondition(sticky==[1,3])
precondition(V13CrowdIKSelection.choose([],previous:Set(selected)).isEmpty)
var seededA=V13PlantedRig(seed:0.1),seededB=V13PlantedRig(seed:0.9)
let a=seededA.update(x:0,z:0,ground:0.16,heading:0,dt:1.0/60)
let b=seededB.update(x:0,z:0,ground:0.16,heading:0,dt:1.0/60)
check(a);check(b);precondition(a != b)
seededA.reset()
precondition(seededA.update(x:0,z:0,ground:0.16,heading:0,dt:1.0/60)==a)
for n in 0...V13CrowdIKSelection.capacity{
    var total=0
    for start in stride(from:0,to:n,by:8){
        let count=min(8,n-start)
        precondition(count*480<=4096);total+=count
    }
    precondition(total==n)
}
print("V13 crowd IK: deterministic selection, hysteresis, seeds and inline batch bounds")

var skipped=V13PlantedRig()
check(skipped.update(x:0,z:0,ground:0,heading:0,dt:1.0/60,authoritativeSpeed:1.55))
for i in 1...120{
    check(skipped.update(x:0,z:Double(i)*0.12,ground:0,heading:0,dt:1.0/60,authoritativeSpeed:1.55))
}
print("V14 skipped-render walking pose bounds PASS")

var contactRig=V13PlantedRig()
var landingCount=0
for i in 0..<480{
    let previous=contactRig.contacts
    check(contactRig.update(x:0,z:Double(i)*1.55/60,ground:0,heading:0,dt:1.0/60,authoritativeSpeed:1.55))
    if contactRig.landed{
        let after=contactRig.contacts
        precondition((0..<2).contains{previous[$0].swing && !after[$0].swing})
        landingCount+=1
    }
}
precondition(landingCount>5 && landingCount<40)
check(contactRig.update(x:0,z:100,ground:0,heading:0,dt:1.0/60,authoritativeSpeed:1.55))
precondition(!contactRig.landed)
print("V14 planted heel contact events and teleport reset PASS")

if CommandLine.arguments.count==2{
    let data=try Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments[1]))
    let curves=try JSONDecoder().decode(V14GaitCurves.self,from:data)
    precondition(curves.valid)
    var source=V13PlantedRig(authoredGait:curves),baseline=V13PlantedRig()
    var changes=0
    for i in 0..<480{
        let z=Double(i)*1.55/60
        let a=source.update(x:0,z:z,ground:0,heading:0,dt:1.0/60,authoritativeSpeed:1.55)
        let b=baseline.update(x:0,z:z,ground:0,heading:0,dt:1.0/60,authoritativeSpeed:1.55)
        check(a);check(b)
        // Root, head and eight leg joints are byte-identical.
        precondition(Array(a[0..<6])==Array(b[0..<6]) && Array(a[14..<30])==Array(b[14..<30]))
        precondition(source.landed==baseline.landed)
        if Array(a[6..<14]) != Array(b[6..<14]){changes+=1}
    }
    precondition(changes>300)
    print("V14 real authored upper-body gait, unchanged planted legs and root PASS",changes)
}

if CommandLine.arguments.count==2{
    let root=URL(fileURLWithPath:CommandLine.arguments[1]).deletingLastPathComponent()
    let source=try JSONDecoder().decode(V14TurnCurves.self,from:Data(contentsOf:root.appendingPathComponent("TURNS.json")))
    precondition(source.valid)
    for i in 0..<4{
        let c=source.turns[i],speed=c.mode=="walk" ? 1.55:0.0
        var a=V13PlantedRig(authoredTurns:source),b=V13PlantedRig()
        var x=0.0,z=0.0,heading=0.0,seen=false,changes=0
        for frame in 0..<420{
            if frame>=120 && frame<210{heading+=Double(c.direction)*0.018}
            x+=sin(heading)*speed/60;z+=cos(heading)*speed/60
            let p=a.update(x:x,z:z,ground:0,heading:heading,dt:1.0/60,authoritativeSpeed:speed)
            let q=b.update(x:x,z:z,ground:0,heading:heading,dt:1.0/60,authoritativeSpeed:speed)
            check(p);check(q)
            precondition(Array(p[0..<6])==Array(q[0..<6]) && Array(p[14..<30])==Array(q[14..<30]))
            precondition(a.landed==b.landed)
            if a.activeAuthoredTurn==i{seen=true}
            if Array(p[6..<14]) != Array(q[6..<14]){changes+=1}
        }
        precondition(seen && changes>20 && a.activeAuthoredTurn==nil)
    }
    print("V14 all four real turn transitions preserve root, lower-body IK and contacts PASS")
}
