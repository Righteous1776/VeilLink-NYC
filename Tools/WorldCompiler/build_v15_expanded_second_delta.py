"""Compile the 17 grade-approved groups from the authenticated expanded audit.

This is the second immutable foundation delta; it does not revise the
shared candidate, and all eight outside-domain groups remain held.
"""
import argparse
from collections import Counter,OrderedDict
import json
from pathlib import Path
import tempfile
import os

from shapely.geometry import box
from shapely.ops import unary_union
from build_v15_primary_terrain_extension import read,WORKLIST_SHA
from audit_v15_expanded_recovery import REVISION
from build_v15_expanded_world_handoff import DELTA_SHA
from build_v15_primary_ownership import COMPLETE_SHA,DOMAIN,foundation_ranges,require
from build_v15_slope_pilot import recover_groups
from reconcile_v15_foundation_authority import reconcile_group,emit_level,encode,decode
from v15_authority_terrain_field import TerrainField
from v15_urban_sources import load_masses,sha,Spatial
from v15_urban_mesh import CellMesh

EXTENSION_SHA="0774e3621fe6394a3843462fffd9e11aa784e764bb6c3b2989724a0cae83760b"
REVIEW_SHA="1b984610b94184c057934768f00459f52dd2bdc3e9884f44b42c152a27b80ece"

class ExtendedField(TerrainField):
    def __init__(self,root,manifest):
        self.root=root
        self.manifest=manifest
        self.rows={(r["x"],r["z"]):r for r in manifest["rows"]}
        self.extent=set(self.rows)
        a,b,c,d=manifest["bounds"]
        self.domain=box(a*64,b*64,(c+1)*64,(d+1)*64)
        require(len(self.rows)==manifest["cells"]==110 and self.extent==
                {(x,z) for x in range(a,c+1) for z in range(b,d+1)},
                "extended field extent")
        self.cache=OrderedDict()
        self.limit=9

def ensure_group(source,work,masses):
    ids=source["members"]
    require(len(ids)==len(set(ids)) and sorted(ids)==sorted(work["members"]),
            "boundary group source IDs")
    require([masses[i].raw_hash for i in work["members"]]==work["componentDigests"],"source component digest")
    shape=unary_union([masses[i].footprint() for i in ids])
    require(shape.is_valid and shape.area>0 and list(shape.bounds)==work["bounds"],
            "boundary group full footprint")
    return shape

def candidate_reason(record,inside,recovered):
    if not inside:return "outside-expanded-survey"
    if record["status"]!="level-group-candidate":return record["status"]
    if not recovered:return "accepted-group-reconstruction-missing"
    return None

def build(world,extension,complete_path,foundation_path,prior_path,slope_path,worklist_path,delta_path,out):
    m=read(extension/"extension.json",EXTENSION_SHA)
    c=read(complete_path,COMPLETE_SHA)
    work=read(worklist_path,REVIEW_SHA)
    first_delta=read(delta_path,DELTA_SHA)
    require(work["worldRevision"]==REVISION and work["gradeCandidateGroups"]==17 and
            work["gradeCandidateComponents"]==43 and work["unresolvedGroups"]==25,
            "pinned expanded review")
    require(first_delta["sourceExtensionSHA256"]==EXTENSION_SHA and first_delta["candidateGroups"]==19,
            "pinned first delta")
    old=read(foundation_path,c["sourceFoundationSHA256"])
    prior=read(prior_path,old["sourcePriorAuditSHA256"])
    slope=read(slope_path,old["sourceSlopeAuditSHA256"])
    require(m["sourceCompleteSHA256"]==COMPLETE_SHA and m["sourceWorklistSHA256"]==WORKLIST_SHA
            and m["sourceAuthoritySHA256"]==c["sourceAuthoritySHA256"] and
            m["containedWorklistGroups"]==19 and m["exactSeams"]==199,
            "extension lineage")
    field=ExtendedField(extension,m)
    masses,_,membership=load_masses(world)
    originals,stepped=recover_groups(world,prior,slope,field.domain)
    recovered={g.id:g for g in originals+[g for g,_ in stepped]}
    steps={g.id:s for g,s in stepped}
    before={r["id"]:r for r in old["records"]}
    require(len(before)==95,"old groups")
    first={r["id"]:r for r in first_delta["records"] if r["status"]=="candidate-delta"}
    require(len(first)==19 and not set(first)&set(before),"first delta groups")
    before.update(first)
    require(len(before)==114 and set(before)<=set(recovered),"frozen groups preserved")
    prior_spatial=Spatial((i,recovered[i].footprint) for i in before)
    source={r["id"]:r for r in slope["records"]}
    admitted={};receipts={};reasons=Counter()
    targets={r["id"]:r for r in work["groups"] if r["disposition"]=="grade-candidate"}
    require(len(targets)==17 and not set(targets)&set(before),"expanded target inventory")
    for ident,r in sorted(targets.items()):
        s=source[ident]
        full=ensure_group(s,r,masses)
        reason=candidate_reason(s,field.domain.covers(full),ident in recovered)
        if reason is not None:
            require(reason!="accepted-group-reconstruction-missing",reason)
            receipts[ident]=dict(id=ident,status="review",reason=reason,members=s["members"])
            continue
        g=recovered[ident]
        require(g.full_footprint.equals(full),"recovered footprint parity")
        if next(prior_spatial.intersections(g.footprint,True),None):
            receipts[ident]=dict(id=ident,status="review",reason="existing-grade-overlap",members=s["members"])
            continue
        new,detail=reconcile_group(field,g,steps.get(ident))
        if new is None:
            receipts[ident]=dict(detail,status="review",reason="final-terrain-grade-limit")
            continue
        admitted[ident]=new
        receipts[ident]=dict(detail,status="candidate-delta",reason=None)
    # No two independently restored groups can claim overlapping base areas.
    spatial=Spatial((i,g.footprint) for i,g in admitted.items())
    conflicts={i for i,g in admitted.items()
               if any(j!=i for j,_ in spatial.intersections(g.footprint,True))}
    for i in conflicts:
        admitted.pop(i)
        receipts[i].update(status="review",reason="new-grade-overlap")
    for r in receipts.values():reasons[r["reason"] or "candidate-delta"]+=1
    require(set(receipts)==set(targets) and set(admitted)==set(targets),
            "approved grade replay changed")
    require(all(receipts[i]["offsetY"]==targets[i]["gradeDetail"]["offsetY"] for i in targets),
            "grade offset replay")
    require(not out.exists(),"foundation delta output exists")
    out.parent.mkdir(parents=True,exist_ok=True)
    spatial=Spatial((i,g.full_footprint) for i,g in admitted.items())
    rows=[];component_ids=set();touched=set()
    with tempfile.TemporaryDirectory(dir=out.parent) as td:
        stage=Path(td)/"FoundationDelta";stage.mkdir()
        for key in sorted(field.extent):
            cell=CellMesh(*key)
            ids=sorted(i for i,_ in spatial.intersections(cell.cell_shape))
            if not ids:continue
            for i in ids:
                g=admitted[i]
                if i in steps:steps[i].emit(cell,field)
                else:emit_level(cell,g,field)
                for member in g.members:
                    if member.footprint().intersects(cell.cell_shape):
                        cell.building(member,g)
            raw=encode(cell)
            visual,ground,air,counts=decode(raw,key)
            partition=foundation_ranges(raw,key,dict(groupIDs=ids),admitted,masses)
            require(partition["foundationTriangles"]==len(visual) and
                    set(ground)<=set(air),"foundation delta replay")
            require(set(air)<=set(m.id for i in ids for m in admitted[i].members),
                    "unowned delta obstacle")
            component_ids.update(air)
            touched.update(ids)
            name=f"{key[0]}_{key[1]}.fnd"
            (stage/name).write_bytes(raw)
            rows.append(dict(x=key[0],z=key[1],file=name,bytes=len(raw),sha256=sha(raw),
                             groupIDs=ids,sourceTerrainSHA256=field.rows[key]["sha256"],
                             groundBoxes=len(ground),airBoxes=len(air),**partition))
        require(len(component_ids)==43 and touched==set(admitted) and component_ids=={member.id for g in admitted.values() for member in g.members},
                "delta component and group coverage")
        result=dict(schema="nyc-v15-expanded-foundation-delta.v2",status="candidate-not-active",
                    sourceExtensionSHA256=EXTENSION_SHA,sourceCompleteSHA256=COMPLETE_SHA,
                    sourceExpandedReviewSHA256=REVIEW_SHA,sourceFirstDeltaSHA256=DELTA_SHA,
                    sourceWorldRevision=REVISION,sourcePriorSHA256=old["sourcePriorAuditSHA256"],
                    sourceSlopeSHA256=old["sourceSlopeAuditSHA256"],
                    requestedGroups=17,candidateGroups=len(admitted),heldGroups=17-len(admitted),
                    otherBoundaryGroupsHeld=8,
                    candidateComponents=len(component_ids),affectedCells=len(rows),
                    affectedOldCells=sum(DOMAIN.covers(box(r["x"]*64,r["z"]*64,(r["x"]+1)*64,(r["z"]+1)*64)) for r in rows),
                    triangles=sum(r["foundationTriangles"] for r in rows),bytes=sum(r["bytes"] for r in rows),
                    reasons=dict(reasons),records=[receipts[i] for i in sorted(receipts)],cells=rows,
                    limitations=["separate delta; existing frozen foundations unchanged",
                                 "requires new road/contact clipping and merged ownership",
                                 "no default publication, native activation or IPA"])
        data=json.dumps(result,separators=(",",":"),allow_nan=False).encode()
        (stage/"foundation-delta.json").write_bytes(data)
        (stage/"foundation-delta.sha256").write_text(sha(data)+"\n")
        os.rename(stage,out)
    print(json.dumps({k:v for k,v in result.items() if k not in ("records","cells")}))
    print("EXPANDED SECOND FOUNDATION DELTA SHA256 "+sha(data))

if __name__=="__main__":
    p=argparse.ArgumentParser()
    for k in ("world","extension","complete","foundation","prior","slope","worklist","delta","output"):
        p.add_argument(k,type=Path)
    a=p.parse_args()
    build(a.world,a.extension,a.complete,a.foundation,a.prior,a.slope,a.worklist,a.delta,a.output)
