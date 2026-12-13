"""Exact unresolved source-building inventory for the primary halo.

This is a recovery worklist, not a new ownership grant. Source records and
connected groups are authenticated against the frozen foundation ancestry.
Quantify which held groups block which centers without removing a building,
moving geometry, or weakening the existing runtime admission.
"""
import argparse
from collections import Counter, defaultdict, deque
import json
from pathlib import Path

from shapely.geometry import box
from shapely.ops import unary_union

from build_v15_primary_ownership import COMPLETE_SHA, DOMAIN, EXTENT, require
from v15_urban_sources import MASS_SHA, STATIC_SHA, load_masses, sha
from v15_urban_grade import connected_building_components
from audit_v15_primary_halo import CENTERS, halo, neighbors

OWNERSHIP_SHA="d53a7cec22f464e7e531705e7cf49ce3ab91352e7b8cd0574df48ea924fde8f5"
ROAD_COVERAGE_SHA="9e70acc91414310c56e0e70210964f93831a4bc8f7f04d36ab146f06d278bf00"

def read(path,expected):
    raw=path.read_bytes()
    require(0<len(raw)<=64*1024*1024 and sha(raw)==expected,"source digest: "+path.name)
    return json.loads(raw)

def by_id(rows):
    m={r["id"]:r for r in rows}
    require(len(m)==len(rows),"unique source record IDs")
    return m

def reach(held, waived=frozenset()):
    # Cardinal only: matches the asynchronous runtime's current predictor.
    # The result is ownership-only, not a verified route or budget receipt.
    allowed={c for c in CENTERS if not any(held.get(k,set())-waived for k in halo(c))}
    require((0,0) in allowed,"spawn ownership")
    seen={(0,0)}
    queue=deque(seen)
    while queue:
        p=queue.popleft()
        for q in neighbors(p):
            if abs(q[0]-p[0])+abs(q[1]-p[1])!=1 or q not in allowed or q in seen:
                continue
            seen.add(q);queue.append(q)
    return allowed,seen

def disposition(old,new,inside):
    require(old["members"]==new["members"],"slope membership changed")
    status=new["status"]
    if not inside:
        return "outside-frozen-domain"
    if status=="level-group-candidate":
        # A fully inside accepted group missing from final ownership is
        # an ancestry discrepancy, not permission to synthesize a pad.
        return "accepted-group-missing-foundation"
    if status=="terrace-basement-review":
        return "grade-review"
    if status=="unsupported-elevated-component-review":
        return "elevated-support-review"
    if status in ("outside-single-buildable-domain-review","park-domain-review"):
        return "lot-domain-review"
    if status in ("authored-lane-overlap-review","known-width-road-overlap-review"):
        return "travel-overlap-review"
    if status=="protected-structure-review":
        return "protected-structure-review"
    if status=="multi-group-footprint-review":
        return "overlapping-group-review"
    return "other-source-review"

def audit(ownership,prior,slope,masses,membership):
    cells={(c["x"],c["z"]):c for c in ownership["cells"]}
    require(len(cells)==len(ownership["cells"])==81 and set(cells)==EXTENT,"ownership cell set")
    owners=by_id(ownership["components"])
    a,b=by_id(prior["records"]),by_id(slope["records"])
    actual,shapes=connected_building_components(masses)
    require(set(a)==set(b)==set(actual),"source group partition")
    member_group={}
    for gid,ids in actual.items():
        require(ids==a[gid]["members"]==b[gid]["members"],"source group identity")
        for i in ids:
            require(i not in member_group,"source group alias")
            member_group[i]=gid
    require(set(member_group)==set(masses),"source group coverage")
    expected=defaultdict(set)
    for i,m in masses.items():
        if i not in owners and shapes[i].intersects(DOMAIN):
            for key in membership[i]&EXTENT:expected[key].add(i)
    held=defaultdict(set)
    refs=defaultdict(set)
    for key,c in cells.items():
        ids=c["unresolvedMassingIDs"]
        require(ids==sorted(set(ids)) and set(ids)==expected[key],"unresolved membership parity")
        require(bool(ids)==("unresolved-massing" in c["blockers"]),"blocker parity")
        require(set(ids)<=set(c["sourceMassingIDs"]),"source cell membership")
        for i in ids:
            gid=member_group[i]
            held[key].add(gid);refs[gid].add(key)
    require(len([k for k,v in held.items() if v])==18 and sum(map(len,expected.values()))==65,
            "pinned unresolved census")
    allowed,reachable=reach(held)
    require(len(allowed)==33,"prior center admission")
    groups=[]
    reasons=Counter()
    for gid,keys in sorted(refs.items()):
        ids=actual[gid]
        full=unary_union([shapes[i] for i in ids])
        require(full.is_valid and full.area>0,"group footprint")
        require(not set(ids)&set(owners),"partial group ownership")
        inside=DOMAIN.covers(full)
        reason=disposition(a[gid],b[gid],inside)
        original=b[gid]["status"]
        require(reason!="accepted-group-missing-foundation","inside accepted group omitted from frozen foundation")
        # Counterfactual ranking only; no waiver is emitted to the runtime.
        _,after=reach(held,{gid})
        releasable=sorted(k for k in keys if held[k]=={gid})
        affected=sorted(c for c in CENTERS if halo(c)&keys)
        groups.append(dict(id=gid,originalStatus=a[gid]["status"],latestStatus=original,
                           slopeReview=b[gid].get("slopeReview"),disposition=reason,
                           fullFootprintInside=inside,footprintArea=full.area,
                           outsideArea=full.difference(DOMAIN).area,bounds=list(full.bounds),
                           members=[dict(id=i,sha256=masses[i].raw_hash,material=masses[i].material,
                                         base=masses[i].base,top=masses[i].top,
                                         membership=[list(k) for k in sorted(membership[i])])
                                    for i in ids],
                           blockedCells=[list(k) for k in sorted(keys)],
                           affectedCenters=[list(k) for k in affected],
                           hypotheticalSingleGroupCells=[list(k) for k in releasable],
                           hypotheticalSingleGroupReachGain=len(after-reachable)))
        reasons[reason]+=1
    groups.sort(key=lambda r:(-r["hypotheticalSingleGroupReachGain"],
                              -len(r["hypotheticalSingleGroupCells"]),r["id"]))
    centers=[]
    for c in sorted(CENTERS-allowed):
        need=set().union(*(held[k] for k in halo(c)))
        _,after=reach(held,need)
        centers.append(dict(center=list(c),requiresGroups=sorted(need),
                            counterfactualReachable=c in after,
                            counterfactualReachGain=len(after-reachable)))
    centers.sort(key=lambda r:(len(r["requiresGroups"]),-r["counterfactualReachGain"],r["center"]))
    return dict(schema="nyc-v15-primary-recovery-worklist.v1",status="diagnostic-only",
                blockedCells=18,unresolvedMemberships=65,
                uniqueUnresolvedComponents=len(set().union(*expected.values())),
                unresolvedGroups=len(groups),dispositions=dict(reasons),
                ownershipQualifiedCenters=len(allowed),cardinalOwnershipReachable=len(reachable),
                groups=groups,centers=centers,
                cellRequirements=[dict(cell=list(k),groups=sorted(v)) for k,v in sorted(held.items()) if v],
                limitations=["counterfactual recovery priorities only; no admission change",
                             "source geometry and all original blockers preserved",
                             "no claim of physical route or memory budget for hypothetical centers"])

def run(world,ownership_path,complete_path,foundation_path,prior_path,slope_path,road_path,out):
    own=read(ownership_path,OWNERSHIP_SHA)
    complete=read(complete_path,COMPLETE_SHA)
    require(own["sourceCompleteSHA256"]==COMPLETE_SHA and own["sourceFoundationSHA256"]==complete["sourceFoundationSHA256"],
            "ownership foundation ancestry")
    foundation=read(foundation_path,complete["sourceFoundationSHA256"])
    prior=read(prior_path,foundation["sourcePriorAuditSHA256"])
    slope=read(slope_path,foundation["sourceSlopeAuditSHA256"])
    require(slope["parentAuditSHA256"]==foundation["sourcePriorAuditSHA256"] and
            own["sourceLegacyMassingSHA256"]==MASS_SHA and own["sourceLegacyStaticSHA256"]==STATIC_SHA and
            all(m["sourceMassingSHA256"]==MASS_SHA and m["sourceStaticSHA256"]==STATIC_SHA for m in (prior,slope)),
            "source lineage")
    road=read(road_path,ROAD_COVERAGE_SHA)
    require(road["sourceOwnershipSHA256"]==OWNERSHIP_SHA and road["sourceCompleteSHA256"]==COMPLETE_SHA,
            "road lineage")
    masses,_,membership=load_masses(world)
    result=audit(own,prior,slope,masses,membership)
    result["sourcePins"]=dict(ownership=OWNERSHIP_SHA,complete=COMPLETE_SHA,
                             foundation=complete["sourceFoundationSHA256"],prior=foundation["sourcePriorAuditSHA256"],
                             slope=foundation["sourceSlopeAuditSHA256"],road=ROAD_COVERAGE_SHA)
    result["legacyRoadStatus"]=road["counts"]
    out.parent.mkdir(parents=True,exist_ok=True)
    require(not out.exists(),"worklist exists")
    payload=json.dumps(result,separators=(",",":"),allow_nan=False).encode()
    out.write_bytes(payload)
    print(json.dumps({k:v for k,v in result.items() if k not in ("groups","centers","cellRequirements","sourcePins")}))
    print("PRIMARY RECOVERY PRIORITIES "+json.dumps([dict(id=g["id"],reason=g["disposition"],
        components=len(g["members"]),cells=len(g["blockedCells"]),gain=g["hypotheticalSingleGroupReachGain"])
        for g in result["groups"]]))
    print("PRIMARY RECOVERY SHA256 "+sha(payload))

if __name__=="__main__":
    p=argparse.ArgumentParser()
    for name in ("world","ownership","complete","foundation","prior","slope","road","output"):
        p.add_argument(name,type=Path)
    a=p.parse_args()
    run(a.world,a.ownership,a.complete,a.foundation,a.prior,a.slope,a.road,a.output)
