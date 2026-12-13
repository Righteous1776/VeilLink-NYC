"""Classify every remaining source group in the 110-cell candidate.

A candidate is not a runtime authorization. All original ownership and
grade rules remain in force; hypothetical recovery is explicitly separate.
"""
import argparse
from collections import Counter,defaultdict,deque
import json
from pathlib import Path
from shapely.geometry import box
from shapely.ops import unary_union
from build_v15_primary_terrain_extension import read
from build_v15_primary_foundation_delta import EXTENSION_SHA,ExtendedField
from build_v15_expanded_world_handoff import OWNERSHIP_SHA,DELTA_SHA
from build_v15_primary_ownership import COMPLETE_SHA,require
from v15_urban_sources import load_masses,sha,Spatial
from v15_urban_grade import connected_building_components
from build_v15_slope_pilot import recover_groups
from reconcile_v15_foundation_authority import reconcile_group

REVISION="cc093e551b0d2329d7585f90839763d5a2dedd151bb32c1fae847c714b5b8f25"
HANDOFF_SHA="202ee7a85448c83e52444fd33b60aef7a2631996bd210b10e5669f2bc2a101e1"
BOUNDS=(-5,-5,5,4)

def halo(k):
    x,z=k
    return {(x+a,z+b) for a in (-1,0,1) for b in (-1,0,1)}

def reach(keys,held,waived=frozenset()):
    centers={k for k in keys if halo(k)<=keys}
    allowed={k for k in centers if not any(held.get(n,set())-waived for n in halo(k))}
    require((0,0) in allowed,"spawn candidate ownership")
    seen={(0,0)};queue=deque(seen)
    while queue:
        x,z=queue.popleft()
        for n in ((x-1,z),(x+1,z),(x,z-1),(x,z+1)):
            if n in allowed and n not in seen:
                seen.add(n);queue.append(n)
    return centers,allowed,seen

def classify(record,inside,reconstructed):
    if not inside:return "outside-expanded-boundary"
    if record["status"]!="level-group-candidate":return record["status"]
    return "grade-recheck" if reconstructed else "reconstruction-missing"

def inventory(packet,masses,membership,owners,prior,slope,field,recovered,steps,existing):
    keys=field.extent
    rows={(r["x"],r["z"]):r for r in packet["cells"]}
    require(set(rows)==keys and len(rows)==len(packet["cells"])==110,"handoff identity")
    require(not packet["canQualifyParking"] and not packet["runtimeQualifiedCells"] and
            not packet["admittedSlots"],"candidate-only handoff")
    actual,shapes=connected_building_components(masses)
    a={r["id"]:r for r in prior["records"]};b={r["id"]:r for r in slope["records"]}
    require(set(a)==set(b)==set(actual),"source group partition")
    member_group={}
    for i,ids in actual.items():
        require(ids==a[i]["members"]==b[i]["members"],"source membership identity")
        for ident in ids:
            require(ident not in member_group,"source alias")
            member_group[ident]=i
    require(set(member_group)==set(masses),"complete source partition")
    expected=defaultdict(set);source_ids=defaultdict(set)
    for ident,m in masses.items():
        if not shapes[ident].intersects(field.domain):continue
        for k in membership[ident]&keys:
            source_ids[k].add(ident)
            if ident not in owners:expected[k].add(ident)
    held=defaultdict(set);refs=defaultdict(set)
    for k,r in rows.items():
        require(not r["runtimeQualified"] and not r["parkingQualified"],"invalid candidate cell authority")
        require(r["geometryCandidate"] and set(r["sourceMassingIDs"])==source_ids[k] and
                set(r["unresolvedMassingIDs"])==expected[k],"candidate source census")
        for ident in expected[k]:
            gid=member_group[ident];held[k].add(gid);refs[gid].add(k)
    require(len(refs)>0 and len([k for k,v in held.items() if v])==17 and
            sum(map(len,expected.values()))==117 and
            len(set().union(*expected.values()))==71,"expanded unresolved census")
    centers,allowed,seen=reach(keys,held)
    require(len(centers)==72,"expanded halo center census")
    # Existing authored foundations remain unchanged; grade candidates
    # must avoid their footprints and each other.
    old=Spatial((i,g.footprint) for i,g in existing.items())
    results=[];eligible={}
    for gid,affected in sorted(refs.items()):
        ids=actual[gid]
        require(not set(ids)&owners,"partial admitted source group")
        full=unary_union([shapes[i] for i in ids])
        require(full.is_valid and full.area>0,"group geometry")
        inside=field.domain.covers(full)
        reason=classify(b[gid],inside,gid in recovered)
        require(reason!="reconstruction-missing","accepted interior group missing from replay")
        detail=None
        if reason=="grade-recheck":
            g=recovered[gid]
            require(g.full_footprint.equals(full),"recovered footprint parity")
            if next(old.intersections(g.footprint,True),None):
                reason="existing-grade-overlap"
            else:
                candidate,detail=reconcile_group(field,g,steps.get(gid))
                if candidate is None:reason="final-terrain-grade-limit"
                else:
                    eligible[gid]=candidate
                    reason="grade-candidate"
        _,_,hypothetical=reach(keys,held,{gid})
        results.append(dict(id=gid,members=ids,sourceStatus=b[gid]["status"],disposition=reason,
                            fullFootprintInside=inside,bounds=list(full.bounds),
                            outsideArea=full.difference(field.domain).area,
                            blockedCells=[list(k) for k in sorted(affected)],
                            componentDigests=[masses[i].raw_hash for i in ids],
                            gradeDetail=detail,hypotheticalReachGain=len(hypothetical-seen)))
    spatial=Spatial((i,g.footprint) for i,g in eligible.items())
    conflicts={i for i,g in eligible.items()
               if any(j!=i for j,_ in spatial.intersections(g.footprint,True))}
    for r in results:
        if r["id"] in conflicts:r["disposition"]="new-grade-overlap"
    eligible_ids=set(eligible)-conflicts
    _,potential_allowed,potential_seen=reach(keys,held,eligible_ids)
    reasons=Counter(r["disposition"] for r in results)
    results.sort(key=lambda r:(r["disposition"]!="grade-candidate",-r["hypotheticalReachGain"],r["id"]))
    return dict(schema="nyc-v15-expanded-recovery.v1",status="diagnostic-only",worldRevision=REVISION,
                blockedCells=17,unresolvedComponents=71,unresolvedMemberships=117,
                unresolvedGroups=len(results),dispositions=dict(reasons),
                possibleCenters=len(centers),ownershipOnlyCenters=len(allowed),
                ownershipOnlyReachable=len(seen),gradeCandidateGroups=len(eligible_ids),
                gradeCandidateComponents=sum(len(r["members"]) for r in results if r["id"] in eligible_ids),
                hypotheticalCentersAfterGrade=len(potential_allowed),
                hypotheticalReachableAfterGrade=len(potential_seen),
                runtimeQualifiedCells=[],admittedSlots=[],groups=results,
                cellRequirements=[dict(cell=list(k),groups=sorted(v)) for k,v in sorted(held.items()) if v],
                limitations=["no foundation output or ownership grant","reachability is cardinal halo topology only",
                             "no physical path, dynamic clearance or runtime activation"])

def run(world,terrain,expanded,complete,foundation,delta,ownership,prior,slope,out):
    m=read(expanded/"expanded-world.json",REVISION)
    p=read(expanded/"world-handoff.json",HANDOFF_SHA)
    t=read(terrain/"extension.json",EXTENSION_SHA)
    c=read(complete/"complete.json",COMPLETE_SHA)
    f=read(foundation/"foundations.json",c["sourceFoundationSHA256"])
    d=read(delta/"foundation-delta.json",DELTA_SHA)
    o=read(ownership/"ownership.json",OWNERSHIP_SHA)
    a=read(prior/"audit.json",f["sourcePriorAuditSHA256"])
    b=read(slope/"audit.json",f["sourceSlopeAuditSHA256"])
    require(p["worldRevision"]==REVISION and tuple(p["bounds"])==BOUNDS and
            m["sourcePins"]["terrain"]==EXTENSION_SHA and
            m["sourcePins"]["foundationDelta"]==DELTA_SHA and
            m["sourcePins"]["ownership"]==OWNERSHIP_SHA,"expanded lineage")
    field=ExtendedField(terrain,t)
    masses,_,membership=load_masses(world)
    original,stepped=recover_groups(world,a,b,field.domain)
    recovered={g.id:g for g in original+[g for g,_ in stepped]}
    steps={g.id:s for g,s in stepped}
    accepted={r["id"] for r in f["records"]}|{r["id"] for r in d["records"] if r["status"]=="candidate-delta"}
    owners={r["id"] for r in o["components"]}|{i for r in d["records"] if r["status"]=="candidate-delta" for i in r["members"]}
    require(len(accepted)==114 and len(owners)==390 and accepted<=set(recovered),"existing ownership replay")
    existing={i:recovered[i] for i in accepted}
    report=inventory(p,masses,membership,owners,a,b,field,recovered,steps,existing)
    require(not out.exists(),"recovery output already exists")
    out.parent.mkdir(parents=True,exist_ok=True)
    raw=json.dumps(report,separators=(",",":"),allow_nan=False).encode()
    out.write_bytes(raw)
    print("EXPANDED RECOVERY "+json.dumps({k:v for k,v in report.items() if k not in ("groups","cellRequirements")}))
    print("EXPANDED RECOVERY SHA256 "+sha(raw))

if __name__=="__main__":
    p=argparse.ArgumentParser()
    for n in ("world","terrain","expanded","complete","foundation","delta","ownership","prior","slope","output"):
        p.add_argument(n,type=Path)
    a=p.parse_args()
    run(a.world,a.terrain,a.expanded,a.complete,a.foundation,a.delta,a.ownership,a.prior,a.slope,a.output)
