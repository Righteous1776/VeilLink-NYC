"""Add a source-owned street layer to the already verified urban pilot.

Never mutate the existing Urban files. Street is a separate authenticated
sidecar, with exact source-pose and support receipts.
"""
import argparse
import collections
import json
import math
import os
from pathlib import Path
import shutil
import tempfile

from v15_urban_sources import load_masses,protected_landmarks,lane_hazards,sha,read_json
from v15_street_assets import load_poses,group_props,original_support,revised_support,occupancy,pilot_radius,district_shape
from v15_street_mesh import admit,StreetCell

def run(base,world,out):
    radius=pilot_radius(base)
    district=district_shape(radius)
    poses,selection,source=load_poses(world,district)
    props,held=group_props(poses)
    original=original_support(world,radius)
    revised,urban=revised_support(base)
    masses,roads,_=load_masses(world)
    landmarks,landmark_sha=protected_landmarks(world)
    lanes,lane_sha=lane_hazards(world)
    blocked=occupancy(masses,landmarks,district)
    cells={(x,z):StreetCell(x,z) for x in range(-radius,radius+1) for z in range(-radius,radius+1)}
    counts=collections.Counter()
    records=[]
    prior=[]
    for prop in props:
        try:
            item=admit(prop,original,revised,blocked,lanes,roads,urban["spawn"],prior,district)
        except ValueError as e:
            counts["review:"+str(e)]+=1
            records.append(dict(id=prop.id,kind=prop.kind,sourcePoseIDs=[m.id for m in prop.members],status="review",reason=str(e)))
            continue
        touched=[]
        for key,cell in cells.items():
            if item.full.intersects(cell.shape):
                n=cell.add(item)
                if n:
                    touched.append([*key,n])
        if not touched:
            raise ValueError("admitted prop omitted")
        prior.append(item.full)
        counts["admitted:"+prop.kind]+=1
        records.append(dict(item.receipt(),status="admitted",cells=touched))
    for i in held:
        records.append(dict(id=i,status="review",reason="unpaired lamp source",sourcePoseIDs=[i]))
    selected={p.id for p in poses}
    actual=[i for row in records for i in row["sourcePoseIDs"]]
    if len(actual)!=len(set(actual)) or set(actual)!=selected:
        raise ValueError("street pose accounting")
    admitted=[r for r in records if r["status"]=="admitted"]
    if not admitted:
        raise ValueError("no selected source street props admitted")
    if out.exists():
        raise ValueError("output exists")
    out.parent.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out.parent) as td:
        stage=Path(td)/"V15StreetPilot"
        shutil.copytree(base,stage)
        street=stage/"Street"
        street.mkdir()
        rows=[]
        for (x,z),cell in cells.items():
            data=cell.encode()
            name=f"{x}_{z}.str"
            (street/name).write_bytes(data)
            rows.append(dict(x=x,z=z,file=name,bytes=len(data),sha256=sha(data),
                             triangles=cell.triangles,instances=len(cell.records),solids=len(cell.solids),
                             kinds=dict(cell.counts)))
        raw=json.dumps(records,separators=(",",":")).encode()
        (street/"admission.json").write_bytes(raw)
        manifest=dict(schema="nyc-v15-street-pilot.v1",status="diagnostic-only",
                      urbanSHA256=sha((base/"Urban"/"urban.json").read_bytes()),
                      sourceFurniture=source,sourceLandmarkSHA256=landmark_sha,sourceLaneSHA256=lane_sha,
                      sourceSelection=selection,selectedPoses=len(poses),
                      admittedProps=len(admitted),admittedPoses=sum(len(r["sourcePoseIDs"]) for r in admitted),
                      reviewedPoses=len(poses)-sum(len(r["sourcePoseIDs"]) for r in admitted),
                      counts=dict(counts),admissionSHA256=sha(raw),admissionBytes=len(raw),
                      triangles=sum(r["triangles"] for r in rows),solidMemberships=sum(r["solids"] for r in rows),
                      instanceMemberships=sum(r["instances"] for r in rows),cells=rows,
                      limitations=["source named templates only","simple colors, no real light emission",
                                   "plates follow fitted support plane; larger variation rejected",
                                   "no change to production world or traffic"])
        (street/"street.json").write_text(json.dumps(manifest,separators=(",",":")))
        os.rename(stage,out)
    print(json.dumps({k:v for k,v in manifest.items() if k!="cells"}))

if __name__=="__main__":
    p=argparse.ArgumentParser()
    for name in ("base","world","output"):
        p.add_argument(name,type=Path)
    a=p.parse_args()
    run(a.base,a.world,a.output)
