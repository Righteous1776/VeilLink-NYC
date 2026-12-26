import Foundation
let p=V15PublicationGate.pairs(massing:[1:"m1",2:"m2",3:"m3"],ground:[1:"g1",2:"g2",4:"g4"])
precondition(Set(p.keys)==Set([1,2]))
let old=[1:V15CellRevision(massing:"m1",ground:"g0"),2:V15CellRevision(massing:"m2",ground:"g2"),4:V15CellRevision(massing:"m4",ground:"g4")]
precondition(V15PublicationGate.matching(expected:p,installed:old)==Set([2]))
precondition(V15PublicationGate.hasStale(massing:[1:"m1",2:"m2"],ground:[1:"g1",2:"g2"],installed:old))
precondition(!V15PublicationGate.hasStale(massing:[1:"m1",2:"m2"],ground:[1:"g1",2:"g2"],installed:[2:p[2]!]))
precondition(V15PublicationGate.matching(expected:p,installed:[:]).isEmpty)
precondition(V15PublicationGate.matching(expected:p,installed:p)==Set([1,2]))
precondition(!V15PublicationGate.hasStale(massing:[1:"m1",2:"m2"],ground:[1:"g1",2:"g2"],installed:p))
print("V15 render/physics version gate, missing and stale receipt isolation PASS")

// Failure reproduced with a streamed single layer: no complete expected
// pair exists, yet the old contact cell still owns the previous version.
let priorContact=[4:V15CellRevision(massing:"m4",ground:"g4")]
precondition(V15PublicationGate.pairs(massing:[:],ground:[4:"new-ground"]).isEmpty)
precondition(V15PublicationGate.hasStale(massing:[:],ground:[4:"new-ground"],installed:priorContact))
precondition(V15PublicationGate.hasStale(massing:[4:"new-massing"],ground:[:],installed:priorContact))
precondition(!V15PublicationGate.hasStale(massing:[4:"m4"],ground:[:],installed:priorContact))
precondition(!V15PublicationGate.hasStale(massing:[:],ground:[4:"g4"],installed:priorContact))
precondition(!V15PublicationGate.hasStale(massing:[:],ground:[4:"new-ground"],installed:[:]))
precondition(!V15PublicationGate.hasStale(massing:[9:"m9"],ground:[9:"g9"],installed:priorContact))
print("V15_PARTIAL_LAYER_CONTACT_FENCE PASS old contact, both half-revisions, matching partial and unloaded cells")


// A finite hold cannot be extended by changing the wanted optional set,
// by missing readiness, or by regressing the time sample.
do{
    var window=V15MassingContinuity()
    precondition(window.window(now:10))
    precondition(window.window(now:10.016))
    precondition(window.window(now:10.25))
    precondition(!window.window(now:10.251))
    precondition(!window.window(now:10.1))
    window.reset()
    precondition(window.window(now:20))
    precondition(!window.window(now:19.9))
    precondition(!window.window(now:21))
    window.reset()
    precondition(!window.window(now:.nan))
    precondition(!window.window(now:22))
    window.reset()
    precondition(window.window(now:23))
}

let critical:Set<Int>=[1,2]
let committedNear=[1:"m1",2:"m2",3:"m3"]
let desiredNear=[1:"m1",2:"m2",5:"m5"]
let committedFar=[10:"f10",11:"f11"]
let desiredFar=[10:"f10",12:"f12"]
let ground=[1:"g1",2:"g2"]
let native=V15PublicationGate.pairs(massing:desiredNear,ground:ground)
func continuity(epoch:UInt64=7,committed:UInt64?=7,proof:Bool=true,pressure:UInt32=0,
                thermal:Int=0,diagnostic:Bool=false,healthy:Bool=true,
                required:Set<Int>=critical,near:[Int:String]=desiredNear,far:[Int:String]=desiredFar,
                previousNear:[Int:String]=committedNear,previousFar:[Int:String]=committedFar,
                roads:[Int:String]=ground,receipts:[Int:V15CellRevision]=native)->Bool{
    V15MassingContinuity.eligible(epoch:epoch,committedEpoch:committed,hasProof:proof,
        pressure:pressure,thermal:thermal,diagnostic:diagnostic,physicsHealthy:healthy,
        physical:required,desiredNear:near,desiredFar:far,committedNear:previousNear,
        committedFar:previousFar,desiredGround:roads,installed:receipts)
}
precondition(continuity())
precondition(continuity(thermal:1))
precondition(!continuity(epoch:8))
precondition(!continuity(committed:nil))
precondition(!continuity(proof:false))
precondition(!continuity(pressure:1))
precondition(!continuity(pressure:2))
precondition(!continuity(thermal:2))
precondition(!continuity(thermal:-1))
precondition(!continuity(diagnostic:true))
precondition(!continuity(healthy:false))
precondition(!continuity(required:[]))
precondition(!continuity(required:[1,2,5]))
precondition(!continuity(near:[1:"m1",5:"m5"]))
precondition(!continuity(near:[1:"m1",2:"m2",3:"changed"]))
precondition(!continuity(far:[10:"changed"]))
precondition(!continuity(previousNear:[1:"m1"]))
precondition(!continuity(previousNear:[:]))
precondition(!continuity(roads:[1:"g1"]))
precondition(!continuity(roads:[1:"g1",2:"changed"]))
precondition(!continuity(receipts:[:]))
precondition(!continuity(receipts:[1:native[1]!]))
precondition(!continuity(receipts:[1:native[1]!,2:.init(massing:"old",ground:"g2")]))
print("V15 bounded same-epoch massing continuity and strict physics-version isolation PASS")
