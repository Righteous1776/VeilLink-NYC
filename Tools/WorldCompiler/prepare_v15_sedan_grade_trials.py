"""Create bounded identical virtual sedan trials from authenticated road meshes.

Only lanes with a complete sampled road-surface footprint in all three
variants qualify. Cells without sufficient support remain explicitly
reported, never silently treated as having passed. This is a diagnostic
game physics fixture, not real traffic, obstacle or on-device testing.
"""
import argparse
from collections import defaultdict,Counter
from pathlib import Path
import json
import math
import numpy as np
from v15_urban_sources import read_json,sha
from verify_v15_curve_roads import HeightIndex,pages,require,lane_points
from compare_v15_curve_road_density import index
STEP=.25
DISTANCE=20
DURATION_TICKS=240
MAX_PER_CELL=2

def common_windows(points,indices,cell,indices_by_variant):
    groups=defaultdict(list)
    for i in indices:
        lane,n,x,z=points[i]
        groups[lane].append((n,x,z))
    x0,z0=cell[0]*64,cell[1]*64
    for lane,rows in sorted(groups.items()):
        rows.sort()
        if len(rows)<DISTANCE*4+1:continue
        p=np.array(rows,dtype=np.float64)
        xy=p[:,1:]
        delta=xy[-1]-xy[0]
        length=float(np.linalg.norm(delta))
        if length<1:continue
        direction=delta/length
        normal=np.array([-direction[1],direction[0]])
        offsets=[np.zeros(2)]+[a*direction+b*normal for a in (-1.38,1.38) for b in (-.83,.83)]
        q=np.concatenate([xy+v for v in offsets])
        # Keep the vehicle within the same cell and the same authored
        # road family. No reliance on implicit neighbor-ground fallback.
        inside=((q[:,0]>=x0+2)&(q[:,0]<=x0+62)&(q[:,1]>=z0+2)&(q[:,1]<=z0+62))
        for ix in indices_by_variant:inside&=np.isfinite(ix.heights(q))
        good=inside.reshape(len(offsets),len(rows)).all(axis=0)
        size=DISTANCE*4+1
        for start in range(0,len(rows)-size+1,4):
            end=start+size
            if not good[start:end].all():continue
            if not np.all(np.diff(p[start:end,0])==1):continue
            distances=np.linalg.norm(np.diff(xy[start:end],axis=0),axis=1)
            if not np.allclose(distances,STEP,atol=1e-5):continue
            yield dict(lane=int(lane),startSample=int(p[start,0]),x=float(xy[start,0]),z=float(xy[start,1]),
                       heading=float(math.atan2(direction[0],-direction[1])),meters=DISTANCE,ticks=DURATION_TICKS)
            break

def run(base,world,refined,grade,out):
    a,A=index(refined);b,B=index(grade)
    for k in ("sourcePilotSHA256","sourceUrbanSHA256","sourceStaticSHA256","sourceMaterialSHA256","sourceAttributesSHA256"):
        require(a[k]==b[k],"trial source identity")
    require(a["sourcePilotSHA256"]==sha((base/"pilot.json").read_bytes()),"trial pilot identity")
    table=read_json(refined/"materials.json")
    require(table==read_json(grade/"materials.json"),"trial material identity")
    family=np.array([r["family"] for r in table])
    legacy={(r["x"],r["z"]):r for r in read_json(base/"Ground/alignment-index.json")["tiles"]}
    cells={k for k in A if A[k]["status"]==B[k]["status"]=="classified-candidate"}
    require(len(cells)>0,"trial common cells")
    points,by_cell=lane_points(world,cells)
    out.mkdir(parents=True,exist_ok=False)
    names=("original","refined","gradeSafe")
    for name in names:(out/name).mkdir()
    selected=[];held=[];counts=Counter()
    for cell in sorted(cells):
        samples=by_cell.get(cell,[])
        if not samples:
            held.append(dict(cell=list(cell),reason="no-lane-samples"));continue
        geometries=[pages(root,row,table)[:2] for root,row in ((base/"Ground",legacy[cell]),(refined,A[cell]),(grade,B[cell]))]
        road=[g[family[m]=="road-surface"] for g,m in geometries]
        if not all(len(t)>0 for t in road):
            held.append(dict(cell=list(cell),reason="no-road-family"));continue
        indexes=[HeightIndex(t) for t in road]
        windows=list(common_windows(points,samples,cell,indexes))[:MAX_PER_CELL]
        if not windows:
            held.append(dict(cell=list(cell),reason="no-common-complete-wheel-footprint"));continue
        x,z=cell;stem=f"{x}_{z}.tri"
        # Native contact uses the verified non-curb surface convention,
        # not only the narrower road-family selection geometry.
        for name,(g,m) in zip(names,geometries):
            contact=g[family[m]!="curb"].astype("<f4")
            require(0<len(contact)<=131072,"trial native capacity")
            raw=contact.tobytes()
            (out/name/stem).write_bytes(raw)
            counts[name]+=len(contact)
        for r in windows:
            selected.append(dict(r,id=len(selected),cell=list(cell)))
    require(selected and len({tuple(r["cell"]) for r in selected})+len(held)==len(cells),"trial coverage")
    report=dict(schema="nyc-v15-sedan-grade-fixture.v1",status="diagnostic-only",
                variants=list(names),commonCells=len(cells),selectedCells=len({tuple(r["cell"]) for r in selected}),
                routes=selected,heldCells=held,contactTriangles=dict(counts),limitations=[
                    "same single-cell source road support only","no NPC, buildings, traffic or device GPU",
                    "fixed game simulation input, not full gameplay"])
    (out/"fixture.json").write_text(json.dumps(report,separators=(",",":")))
    with (out/"routes.txt").open("w") as file:
        for r in selected:
            print(r["id"],*r["cell"],r["x"],r["z"],r["heading"],r["ticks"],file=file)
    print(json.dumps({k:v for k,v in report.items() if k not in ("routes","heldCells")}|dict(routeCount=len(selected),heldCount=len(held),heldReasons=dict(Counter(r["reason"] for r in held)))))

if __name__=="__main__":
    p=argparse.ArgumentParser()
    for name in ("base","world","refined","grade","out"):p.add_argument(name,type=Path)
    a=p.parse_args();run(a.base,a.world,a.refined,a.grade,a.out)
