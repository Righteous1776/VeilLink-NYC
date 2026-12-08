"""Verify the small regrade+street extension against both verified parents.

No street pose or collision record may be silently copied from the earlier
ground version. New admission is independently recomputed. The delta
receipt is an engineering report, not a release authorization.
"""
import argparse
from collections import Counter
import json
import math
from pathlib import Path

from v15_urban_sources import sha,read_json,finite

def require(condition,label):
    if not condition:
        raise ValueError(label)

def receipt(root):
    street=read_json(root/"Street"/"street.json")
    urban=read_json(root/"Urban"/"urban.json")
    raw=(root/"Street"/"admission.json").read_bytes()
    require(len(raw)==street["admissionBytes"] and sha(raw)==street["admissionSHA256"],"admission digest")
    require(street["urbanSHA256"]==sha((root/"Urban"/"urban.json").read_bytes()),"street version binding")
    rows=json.loads(raw)
    indexed={}
    poses=set()
    for r in rows:
        i=r["id"]
        require(i not in indexed and isinstance(i,int) and 0<=i<1000000,"street admission identity")
        require(r["status"] in ("admitted","review"),"street admission status")
        members=r["sourcePoseIDs"]
        require(bool(members) and len(set(members))==len(members) and not poses.intersection(members),"street source pose membership")
        poses.update(members)
        if r["status"]=="admitted":
            require(finite([r["x"],r["z"],r["offsetY"],r["supportError"]],10000),"street admission numbers")
            require(r["supportError"]>=0 and bool(r["cells"]),"street support receipt")
        else:
            require(bool(r["reason"]),"street review receipt")
        indexed[i]=r
    require(len(poses)==street["selectedPoses"],"street selected pose count")
    return street,urban,indexed,poses

def same_transform(a,b):
    if a["sourcePoseIDs"]!=b["sourcePoseIDs"] or a["kind"]!=b["kind"]:
        raise ValueError("street source identity changed")
    if (a["x"],a["z"])!=(b["x"],b["z"]):
        raise ValueError("street horizontal anchor changed")
    if abs(a["offsetY"]-b["offsetY"])>1e-7:
        return False
    if (a["plane"] is None)!=(b["plane"] is None):
        return False
    if a["plane"] is not None:
        if set(a["plane"])!=set(b["plane"]) or any(abs(a["plane"][k]-b["plane"][k])>1e-8 for k in a["plane"]):
            return False
    if (a["obstacle"] is None)!=(b["obstacle"] is None):
        return False
    if a["obstacle"] is not None:
        if len(a["obstacle"])!=7 or len(b["obstacle"])!=7 or any(abs(u-v)>1e-6 for u,v in zip(a["obstacle"],b["obstacle"])):
            return False
    return True

def run(prior_street,slope,combined,out):
    a,old_urban,old,old_poses=receipt(prior_street)
    b,new_urban,new,new_poses=receipt(combined)
    require(a["sourceFurniture"]==b["sourceFurniture"] and a["sourceSelection"]==b["sourceSelection"],"street source set")
    require(old_poses==new_poses and set(old)==set(new),"street source IDs")
    require(old_urban["sourceMassingSHA256"]==new_urban["sourceMassingSHA256"],"urban massing source")
    require(new_urban["incrementalGrade"]["parentUrbanSHA256"]==a["urbanSHA256"],"urban parent version")
    require(a["urbanSHA256"]!=b["urbanSHA256"],"street layer stale version")
    # A street extension must leave the freshly graded base byte-identical.
    for p in slope.rglob("*"):
        if p.is_file():
            q=combined/p.relative_to(slope)
            require(q.is_file() and sha(p.read_bytes())==sha(q.read_bytes()),"street mutated graded base")
    counts=Counter()
    details=[]
    for i in sorted(old):
        x,y=old[i],new[i]
        require(x["sourcePoseIDs"]==y["sourcePoseIDs"],"street pose membership changed")
        if x["status"]=="admitted" and y["status"]=="admitted":
            state="unchanged-transform" if same_transform(x,y) else "repositioned"
        elif x["status"]=="admitted":
            state="withdrawn-after-regrade"
        elif y["status"]=="admitted":
            state="newly-admitted-after-regrade"
        else:
            state="still-review"
        counts[state]+=1
        details.append(dict(id=i,state=state,previous=x["status"],current=y["status"],
                            previousOffset=x.get("offsetY"),currentOffset=y.get("offsetY"),
                            currentReason=y.get("reason")))
    require(sum(counts.values())==len(old),"street delta coverage")
    previous_cells={(r["x"],r["z"]):r for r in a["cells"]}
    current_cells={(r["x"],r["z"]):r for r in b["cells"]}
    require(set(previous_cells)==set(current_cells) and len(previous_cells)==25,"street delta cells")
    same=[list(k) for k in sorted(previous_cells) if previous_cells[k]["sha256"]==current_cells[k]["sha256"]]
    different=[list(k) for k in sorted(previous_cells) if previous_cells[k]["sha256"]!=current_cells[k]["sha256"]]
    result=dict(schema="nyc-v15-slope-street-delta.v1",status="diagnostic-only",
                previousUrbanSHA256=a["urbanSHA256"],currentUrbanSHA256=b["urbanSHA256"],
                previousStreetSHA256=sha((prior_street/"Street"/"street.json").read_bytes()),
                currentStreetSHA256=sha((combined/"Street"/"street.json").read_bytes()),
                previousAdmitted=a["admittedProps"],currentAdmitted=b["admittedProps"],
                previousTriangles=a["triangles"],currentTriangles=b["triangles"],
                unchangedStreetCells=same,changedStreetCells=different,
                counts=dict(counts),details=details)
    out.parent.mkdir(parents=True,exist_ok=True)
    out.write_text(json.dumps(result,separators=(",",":")))
    print(json.dumps({k:v for k,v in result.items() if k!="details"}))

if __name__=="__main__":
    p=argparse.ArgumentParser()
    for name in ("prior_street","slope","combined","output"):
        p.add_argument(name,type=Path)
    a=p.parse_args()
    run(a.prior_street,a.slope,a.combined,a.output)
