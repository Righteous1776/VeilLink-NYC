"""Expand the proved 25-cell district using existing survey/road artifacts.

This is still an isolated game world. Reuse old urban payloads if and only
if the entire set of intersecting admitted group IDs remains unchanged and
the corresponding original ground pages and elevation bytes are identical.
The new square is 576 m per side, not an extension of the NYC city limits.
"""
import argparse
from collections import Counter
import json
import math
import os
from pathlib import Path
import shutil
import tempfile

from shapely.geometry import box
from v15_urban_sources import Spatial,read_json,sha,STATIC_SHA,MASS_SHA
from v15_urban_mesh import CellMesh
from build_v15_urban_pilot import read_survey
from build_v15_slope_pilot import recover_groups,authenticate_base,compile_cell
from verify_v15_urban_pilot import read_cell

RADIUS=4
DISTRICT=box(-RADIUS*64,-RADIUS*64,(RADIUS+1)*64,(RADIUS+1)*64)

def grid_rows(index,key):
    rows=index[key]
    result={(r["x"],r["z"]):r for r in rows}
    if len(rows)!=len(result):
        raise ValueError("duplicate grid cell")
    return result

def verify_subset(previous,expanded):
    a=read_json(previous/"pilot.json")
    b=read_json(expanded/"pilot.json")
    if (a["minCell"],a["maxCell"],a["cells"])!=(-2,2,25) or (b["minCell"],b["maxCell"],b["cells"])!=(-4,4,81):
        raise ValueError("invalid parent or expanded extent")
    for k in ("sourceStaticSHA256","sourceLatticeSHA256","materialsSHA256"):
        if a[k]!=b[k]:
            raise ValueError("expanded source identity "+k)
    old=grid_rows(read_json(previous/"Ground"/"alignment-index.json"),"tiles")
    new=grid_rows(read_json(expanded/"Ground"/"alignment-index.json"),"tiles")
    if len(old)!=25 or len(new)!=81 or not set(old).issubset(new):
        raise ValueError("expanded ground coverage")
    for k,r in old.items():
        if r!=new[k]:
            raise ValueError("expanded parent ground row")
        files=[(f"{k[0]}_{k[1]}.tri",r["geometrySHA256"])]
        for p in r["pages"]:
            files.extend((p["stem"]+"."+ext,p[dig]) for ext,dig in (("metal","geometrySHA256"),("mat","materialSHA256"),("uvn","attributeSHA256")))
        for name,digest in files:
            if sha((previous/"Ground"/name).read_bytes())!=digest or sha((expanded/"Ground"/name).read_bytes())!=digest:
                raise ValueError("expanded parent ground bytes")
    old_dem=grid_rows(read_json(previous/"Elevation"/"index.json"),"tiles")
    new_dem=grid_rows(read_json(expanded/"Elevation"/"index.json"),"tiles")
    old_raw=(previous/"Elevation"/"height.bin").read_bytes()
    new_raw=(expanded/"Elevation"/"height.bin").read_bytes()
    for k,r in old_dem.items():
        n=new_dem[k]
        if r["sha256"]!=n["sha256"] or r["length"]!=n["length"]:
            raise ValueError("expanded parent DEM row")
        old_bytes=old_raw[r["offset"]:r["offset"]+r["length"]]
        new_bytes=new_raw[n["offset"]:n["offset"]+n["length"]]
        if old_bytes!=new_bytes or sha(new_bytes)!=r["sha256"]:
            raise ValueError("expanded parent DEM bytes")
    return new

def run(previous,expanded,world,prior_path,new_path,out):
    prior=read_json(prior_path)
    new=read_json(new_path)
    if new["parentAuditSHA256"]!=sha(prior_path.read_bytes()):
        raise ValueError("expanded audit provenance")
    old_index=authenticate_base(previous,new_path,new)
    ground=verify_subset(previous,expanded)
    original,added=recover_groups(world,prior,new,DISTRICT)
    groups=original+[g for g,_ in added]
    steps={g.id:m for g,m in added}
    by_id={g.id:g for g in groups}
    if len(by_id)!=len(groups):
        raise ValueError("expanded group identity")
    spatial=Spatial((g.id,g.full_footprint) for g in groups)
    old_rows=grid_rows(old_index,"cells")
    survey=read_survey(expanded/"Elevation",RADIUS)
    materials=read_json(expanded/"Ground"/"materials.json")
    if out.exists():
        raise ValueError("output exists")
    out.parent.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out.parent) as td:
        stage=Path(td)/"V15ExpandedUrban"
        shutil.copytree(expanded,stage)
        urban=stage/"Urban"
        urban.mkdir()
        reused=[]
        rebuilt=[]
        fresh=[]
        cells=[]
        spawn=None
        for key,r in sorted(ground.items()):
            x,z=key
            c=CellMesh(x,z)
            local=sorted((by_id[i] for i,_ in spatial.intersections(c.cell_shape)),key=lambda g:g.id)
            ids={g.id for g in local}
            prior_row=old_rows.get(key)
            file=f"{x}_{z}.urb"
            if prior_row is not None and ids==set(prior_row["groupIDs"]):
                path=previous/"Urban"/file
                read_cell(previous/"Urban",prior_row)
                shutil.copyfile(path,urban/file)
                cells.append(prior_row)
                reused.append(dict(x=x,z=z,sha256=prior_row["sha256"]))
                if key==(0,0):
                    spawn=old_index["spawn"]
            else:
                result,data,cell=compile_cell(expanded,dict(x=x,z=z,file=file),r,materials,survey,local,steps)
                (urban/file).write_bytes(data)
                cells.append(result)
                receipt=dict(x=x,z=z,sha256=result["sha256"],groupIDs=result["groupIDs"])
                if prior_row is None:
                    fresh.append(receipt)
                else:
                    rebuilt.append(dict(receipt,previousSHA256=prior_row["sha256"]))
                if key==(0,0):
                    spawn=cell.spawn()
        if len(cells)!=81 or len(reused)+len(rebuilt)!=25 or len(fresh)!=56 or spawn is None:
            raise ValueError("expanded cell coverage")
        admitted={i for r in cells for i in r["groupIDs"]}
        if admitted!=set(by_id):
            raise ValueError("expanded group coverage")
        expected_components={m.id for g in groups for m in g.members}
        old_components=old_index["districtComponents"]
        if len(expected_components)<old_components:
            raise ValueError("expanded component loss")
        manifest=dict(schema="nyc-v15-urban-pilot.v1",status="diagnostic-only",
                      sourceGroundManifestSHA256=sha((stage/"pilot.json").read_bytes()),
                      sourceDomainAuditSHA256=sha(new_path.read_bytes()),
                      sourceStaticSHA256=STATIC_SHA,sourceMassingSHA256=MASS_SHA,
                      districtGroups=len(groups),districtComponents=len(expected_components),
                      regionalUnresolvedGroups=new["groupedBuildings"]-new["acceptedGroups"],
                      spawn=spawn,cells=cells,
                      visualTriangles=sum(r["visualTriangles"] for r in cells),
                      contactTriangles=sum(r["contactTriangles"] for r in cells),
                      groundBoxMemberships=sum(r["groundBoxes"] for r in cells),
                      airBoxMemberships=sum(r["airBoxes"] for r in cells),
                      gradedProjectedArea=sum(g.footprint.area for g in groups),
                      maxCut=max(g.cut for g in groups),maxFill=max(g.fill for g in groups),
                      expansion=dict(parentUrbanSHA256=sha((previous/"Urban"/"urban.json").read_bytes()),
                                     oldRadius=2,newRadius=4,reused=reused,rebuilt=rebuilt,fresh=fresh),
                      limitations=["bounded game district, not complete real city","unresolved structures omitted",
                                   "no default world activation","simplified building material"])
        (urban/"urban.json").write_text(json.dumps(manifest,separators=(",",":")))
        os.rename(stage,out)
    print(json.dumps(dict(cells=len(cells),groups=len(groups),components=len(expected_components),
                         reused=len(reused),rebuilt=len(rebuilt),fresh=len(fresh),
                         visualTriangles=manifest["visualTriangles"],contactTriangles=manifest["contactTriangles"],
                         gradedProjectedArea=manifest["gradedProjectedArea"],spawn=spawn)))

if __name__=="__main__":
    p=argparse.ArgumentParser()
    for name in ("previous","expanded","world","prior","audit","output"):
        p.add_argument(name,type=Path)
    a=p.parse_args()
    run(a.previous,a.expanded,a.world,a.prior,a.audit,a.output)
