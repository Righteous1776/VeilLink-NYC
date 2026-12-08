import Foundation
let p=V15PublicationGate.pairs(massing:[1:"m1",2:"m2",3:"m3"],ground:[1:"g1",2:"g2",4:"g4"])
precondition(Set(p.keys)==Set([1,2]))
let old=[1:V15CellRevision(massing:"m1",ground:"g0"),2:V15CellRevision(massing:"m2",ground:"g2"),4:V15CellRevision(massing:"m4",ground:"g4")]
precondition(V15PublicationGate.matching(expected:p,installed:old)==Set([2]))
precondition(V15PublicationGate.hasStale(expected:p,installed:old))
precondition(!V15PublicationGate.hasStale(expected:p,installed:[2:p[2]!]))
precondition(V15PublicationGate.matching(expected:p,installed:[:]).isEmpty)
precondition(V15PublicationGate.matching(expected:p,installed:p)==Set([1,2]))
precondition(!V15PublicationGate.hasStale(expected:p,installed:p))
print("V15 render/physics version gate, missing and stale receipt isolation PASS")
