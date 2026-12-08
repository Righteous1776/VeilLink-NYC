"""Compare refined and coarsened road geometry on identical support.

All resource rows are authenticated by their own manifests; do not compare
whole-pack totals as the admitted-cell sets differ. The original grade
baseline, refined curve mesh and reduced mesh are measured at the same
quarter-metre lane positions. Report improvement or regression without
changing the verified inputs or treating diagnostics as a release gate.
"""
import argparse
from pathlib import Path
from collections import Counter
import json
import numpy as np
from v15_urban_sources import read_json,sha
from verify_v15_curve_roads import pages,HeightIndex,lane_points,require
from v15_smooth_surface import stats

def index(root):
    i=read_json(root/"curve-roads.json")
    require(i["schema"]=="nyc-v15-curve-roads.v1" and i["status"]=="candidate-not-active","density candidate schema")
    cells={(r["x"],r["z"]):r for r in i["cells"]}
    require(len(cells)==81,"density cell extent")
    return i,cells

def deltas(points,a,b,c):
    rows=[]
    for i in range(1,len(points)-1):
        x,y,z=points[i-1:i+2]
        if x[0]!=y[0] or y[0]!=z[0] or x[1]+1!=y[1] or y[1]+1!=z[1]:continue
        q=np.stack((a[i-1:i+2],b[i-1:i+2],c[i-1:i+2]))
        if not np.isfinite(q).all():continue
        rows.append(np.abs(q[:,2]-2*q[:,1]+q[:,0])*4)
    require(len(rows)>0,"common road support")
    return np.array(rows)

def run(base,world,old,new,out):
    a,A=index(old);b,B=index(new)
    for k in ("sourcePilotSHA256","sourceUrbanSHA256","sourceStaticSHA256","sourceMaterialSHA256","sourceAttributesSHA256"):
        require(a[k]==b[k],"density source identity")
    require(a["sourcePilotSHA256"]==sha((base/"pilot.json").read_bytes()),"density base")
    table=read_json(old/"materials.json")
    require(table==read_json(new/"materials.json"),"density materials")
    family=np.array([r["family"] for r in table])
    before={k for k,v in A.items() if v["status"]=="classified-candidate"}
    after={k for k,v in B.items() if v["status"]=="classified-candidate"}
    common=before&after
    require(common,"density common cells")
    points,groups=lane_points(world,common)
    legacy=np.full(len(points),-np.inf);refined=legacy.copy();reduced=legacy.copy()
    base_rows={(r["x"],r["z"]):r for r in read_json(base/"Ground/alignment-index.json")["tiles"]}
    sums=Counter();rows=[]
    for k in sorted(common):
        r,s=A[k],B[k]
        require(r["sourceTriangles"]==s["sourceTriangles"] and abs(r["sourceProjectedArea"]-s["sourceProjectedArea"])<=1e-6,"same original fragments")
        v0,m0,_=pages(old,r,table);v1,m1,_=pages(new,s,table)
        a0,a1=len(v0),len(v1)
        c0,c1=int((family[m0]!="curb").sum()),int((family[m1]!="curb").sum())
        sums.update(before=a0,after=a1,beforeContact=c0,afterContact=c1)
        rows.append(dict(x=k[0],z=k[1],previousTriangles=a0,candidateTriangles=a1,previousContact=c0,candidateContact=c1))
        ids=groups.get(k,[])
        if ids:
            xy=np.array([points[i][2:] for i in ids])
            orig,origmat,_=pages(base/"Ground",base_rows[k],table)
            legacy[ids]=HeightIndex(orig[family[origmat]=="road-surface"]).heights(xy)
            refined[ids]=HeightIndex(v0[family[m0]=="road-surface"]).heights(xy)
            reduced[ids]=HeightIndex(v1[family[m1]=="road-surface"]).heights(xy)
    q=deltas(points,legacy,refined,reduced)
    valid=np.isfinite(legacy)&np.isfinite(refined)&np.isfinite(reduced)
    d=np.abs(reduced[valid]-refined[valid])
    require(len(d)>0,"density height pairing")
    report=dict(schema="nyc-v15-road-density-comparison.v1",status="diagnostic-only",
                commonCells=len(common),previousCells=len(before),candidateCells=len(after),
                newlyAdmitted=[list(x) for x in sorted(after-before)],
                newlyHeld=[list(x) for x in sorted(before-after)],
                commonTriangles=dict(sums),reduction=1-sums["after"]/sums["before"],
                commonRoadHeightDelta=stats(d),pairedGradeChanges=len(q),
                originalGradeChange=stats(q[:,0]),refinedGradeChange=stats(q[:,1]),reducedGradeChange=stats(q[:,2]),
                cells=rows,limitations=["same support road centerlines only","not full vehicle dynamics or a production publication decision"])
    out.parent.mkdir(parents=True,exist_ok=True)
    out.write_text(json.dumps(report,separators=(",",":")))
    print(json.dumps({k:v for k,v in report.items() if k!="cells"}))
if __name__=="__main__":
    p=argparse.ArgumentParser()
    for n in ("base","world","old","new","out"):p.add_argument(n,type=Path)
    a=p.parse_args();run(a.base,a.world,a.old,a.new,a.out)
