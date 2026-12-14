"""Replay the final surveyed tree admissions against original instanced assets."""
import argparse
from collections import Counter
import json
import math
import os
from pathlib import Path
import tempfile
import numpy as np
from shapely.geometry import Point
from align_v15_primary_street import OWNERSHIP_SHA,FROZEN_SHA,solid_membership
from build_v15_primary_ownership import COMPLETE_SHA,EXTENT,DOMAIN
from build_v15_primary_street_mesh import ALIGNMENT_SHA,require
from build_v15_trees import load_sources
from v15_urban_sources import read_bytes,sha,f32

SCHEMA="nyc-v15-primary-tree-mesh.v1"

def validate_pose(tree,row):
    old=tree.pose
    new=row["pose"]
    offset=row["offsetY"]
    require(row["sourcePose"]==old and set(old)==set(new),"tree original pose")
    require(math.isfinite(offset) and abs(offset)<1000,"tree vertical offset")
    require(new==tree.translated(offset),"tree translated pose")
    x,z=tree.anchor
    require((row["x"],row["z"])==(x,z),"tree original horizontal anchor")
    require(all(old[k]==new[k] for k in old if k not in ("matrix","center")),
            "tree nonvertical attributes")
    require(all(old["matrix"][i]==new["matrix"][i] for i in range(16) if i!=13)
            and old["center"][0]==new["center"][0] and old["center"][2]==new["center"][2],
            "tree horizontal transform")
    require(all(math.isfinite(v) for v in new["matrix"]+new["center"]+new["tint"]),
            "tree finite placement")
    require(new["matrix"][13]==f32(old["matrix"][13]+offset)
            and new["center"][1]==f32(old["center"][1]+offset),"tree vertical replay")
    return new

def validate_root(tree,row,*,domain=DOMAIN,extent=EXTENT):
    shape=tree.trunk()
    require(domain.covers(shape) and abs(shape.area-row["rootArea"])<=1e-8,
            "tree root identity")
    low,high=row["targetMin"],row["targetMax"]
    require(math.isfinite(low) and math.isfinite(high) and 0<=high-low<=.055001,
            "tree final support relief")
    a,b,c,d=shape.bounds
    lower=min(row["pose"]["matrix"][13],low)
    expected=tuple(f32(v) for v in ((a+c)/2,(b+d)/2,(c-a)/2,(d-b)/2,0,lower,lower+2))
    require(tuple(row["solid"])==expected,"tree source trunk solid")
    require(0<expected[2]<=1.5 and 0<expected[3]<=1.5,
            "tree root budget")
    require(row["collisionCells"]==solid_membership(expected,extent),"tree solid membership")
    require(shape.distance(Point(5,50))>1.49,"tree primary spawn clearance")
    return expected

def read_alignment(root):
    raw=(root/"alignment.json").read_bytes()
    require(sha(raw)==ALIGNMENT_SHA,"tree alignment digest")
    m=json.loads(raw)
    require(m["schema"]=="nyc-v15-primary-street-alignment.v1" and
            m["status"]=="candidate-not-active" and
            m["sourceCompleteSHA256"]==COMPLETE_SHA and
            m["sourceOwnershipSHA256"]==OWNERSHIP_SHA and
            m["sourceFrozenSHA256"]==FROZEN_SHA and
            m["treeSummary"]["admitted"]==49 and m["treeSummary"]["review"]==84,
            "tree alignment ancestry")
    r=m["treeReceipts"]
    require(r["file"]=="tree-edits.json","tree receipt name")
    data=read_bytes(root/r["file"],r["bytes"],r["sha256"],1024*1024)
    records=json.loads(data)
    require(len(records)==133 and len({r["id"] for r in records})==133 and
            Counter(r["status"] for r in records)=={"admitted":49,"review":84},
            "tree receipt inventory")
    return m,records,data

def compile_rows(trees,records,*,domain=DOMAIN,extent=EXTENT,expected=49):
    by_id={t.id:t for t in trees}
    require(set(by_id)=={r["id"] for r in records},"tree source selection")
    cells={key:dict(poses=[],solids=[]) for key in sorted(extent)}
    admitted=[]
    for r in sorted(records,key=lambda r:r["id"]):
        t=by_id[r["id"]]
        if r["status"]=="review":
            require(bool(r["reason"]) and "pose" not in r and "solid" not in r,
                    "held tree geometry")
            continue
        p=validate_pose(t,r)
        validate_root(t,r,domain=domain,extent=extent)
        key=math.floor(p["matrix"][12]/64),math.floor(p["matrix"][14]/64)
        require(key in cells,"tree anchor cell")
        cells[key]["poses"].append(t.id)
        for cell in r["collisionCells"]:
            cells[tuple(cell)]["solids"].append(t.id)
        admitted.append(r)
    require(len(admitted)==(expected if expected is not None else sum(r["status"]=="admitted" for r in records)),"tree admission total")
    require(sum(len(c["poses"]) for c in cells.values())==len(admitted),"tree pose membership")
    return admitted,cells

def run(world,alignment,out):
    m,records,raw=read_alignment(alignment)
    source,mesh,atlas,trees=load_sources(world,DOMAIN)
    require(source["sourceSitesSHA256"]==m["sourceTreeSitesSHA256"] and
            source["files"]==m["sourceTreeFiles"],"tree original asset ancestry")
    admitted,cells=compile_rows(trees,records)
    # Original mesh ABI, UVs, normals, alpha atlas and all mip levels remain
    # byte-identical. LOD choices are retained, not regenerated.
    rows=[dict(x=x,z=z,**c) for (x,z),c in sorted(cells.items())]
    totals=[sum(source["types"][r["pose"]["types"][lod]]["vertices"]//3
                for r in admitted) for lod in range(3)]
    result=dict(schema=SCHEMA,status="candidate-not-active",
                sourceAlignmentSHA256=ALIGNMENT_SHA,sourceCompleteSHA256=COMPLETE_SHA,
                sourceOwnershipSHA256=OWNERSHIP_SHA,sourceFrozenSHA256=FROZEN_SHA,
                sourceTreeIndexSHA256=sha((world/"trees.index.json").read_bytes()),
                sourceSitesSHA256=source["sourceSitesSHA256"],sourceFiles=source["files"],
                selected=133,admitted=49,reviewed=84,
                solidMemberships=sum(len(r["solids"]) for r in rows),
                admissionBytes=len(raw),admissionSHA256=sha(raw),
                types=source["types"],mips=source["mips"],cells=rows,
                lodTriangles=totals,
                limitations=["trunk root support only, canopy not solid",
                             "original meshes and atlas unmodified",
                             "requires pinned native and Apple acceptance"])
    require(not out.exists(),"tree output already exists")
    out.parent.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out.parent) as temp:
        stage=Path(temp)/"PrimaryTrees"
        stage.mkdir()
        (stage/"trees-mesh.bin").write_bytes(mesh)
        (stage/"trees-atlas.bin").write_bytes(atlas)
        (stage/"admission.json").write_bytes(raw)
        payload=json.dumps(result,separators=(",",":"),allow_nan=False).encode()
        (stage/"trees.json").write_bytes(payload)
        (stage/"trees.sha256").write_text(sha(payload)+"\n")
        os.rename(stage,out)
    print(json.dumps({k:v for k,v in result.items() if k not in ("cells","types","mips","sourceFiles")}))
    print("V15 primary trees SHA256 "+sha(payload))
    print("V15 primary tree shared asset bytes",len(mesh)+len(atlas))

if __name__=="__main__":
    p=argparse.ArgumentParser()
    for name in ("world","alignment","output"):
        p.add_argument(name,type=Path)
    a=p.parse_args()
    run(a.world,a.alignment,a.output)
