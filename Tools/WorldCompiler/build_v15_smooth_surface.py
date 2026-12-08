"""Build a half-metre indexed height lattice candidate and real lane audit.
No existing Urban, Ground, Paint, Street, Roof or tree bytes are modified.
"""
import argparse
from collections import Counter
import json
import math
import os
from pathlib import Path
import struct
import tempfile
import numpy as np
from v15_urban_sources import read_json,sha,read_bytes,lane_hazards
from build_v15_urban_pilot import read_survey
from v15_smooth_surface import Surface,mesh_height,slope_jumps,stats,profile

MAGIC=b"NYCSMO01"
HEADER=struct.Struct("<8siiII")
STEP=.5
SUB=2
CURVE_REVIEW=.12
MESH_REVIEW=.025

def source(base):
    p=read_json(base/"pilot.json")
    radius=p["maxCell"]
    if radius not in (2,4) or p["minCell"]!=-radius or p["cells"]!=(radius*2+1)**2:
        raise ValueError("pilot extent")
    for path,key in (("Elevation/index.json","elevationIndexSHA256"),("Elevation/height.bin","elevationBinarySHA256")):
        if sha((base/path).read_bytes())!=p[key]:
            raise ValueError("survey identity")
    return p,radius,Surface.from_nodes(read_survey(base/"Elevation",radius).nodes)

def lane_audit(world,s):
    _,digest=lane_hazards(world)
    data=read_json(world/"actors.index.json")
    records=[]
    old=[];new=[]
    skipped=Counter()
    for lane in data["lanes"]:
        x,z,dx,dz,L=(lane[k] for k in ("x","z","dx","dz","length"))
        # Restrict straight segments to the available rectangle; no
        # extrapolation and no deck classification implied.
        lo,hi=0.,L
        for p,d,m,M in ((x,dx,s.x0,s.x0+s.h.shape[1]-1),(z,dz,s.z0,s.z0+s.h.shape[0]-1)):
            if abs(d)<1e-12:
                if not m<=p<=M:hi=-1.
            else:
                a,b=sorted(((m-p)/d,(M-p)/d))
                lo=max(lo,a);hi=min(hi,b)
        if hi-lo<2:
            skipped["outside-or-short"]+=1;continue
        # inset very slightly from clipped boundaries to avoid fp noise
        lo+=1e-7;hi-=1e-7
        a=profile(s,x+dx*lo,z+dz*lo,dx,dz,hi-lo)
        old.extend(a["oldGradeChange"])
        new.extend(a["newGradeChange"])
        records.append(dict(id=lane["id"],start=lo,end=hi,points=len(a["distance"]),
                            previous=stats(a["oldGradeChange"]),candidate=stats(a["newGradeChange"]),
                            maximumHeightChange=float(np.max(np.abs(a["smooth"]-a["old"])))))
    if not records:raise ValueError("no source lane profiles")
    return dict(sourceActorsSHA256=digest,straightProfiles=len(records),skipped=dict(skipped),
                previousGradeChange=stats(old),candidateGradeChange=stats(new),records=records,
                limitation="survey-only centerline profiles; actual road support, intersections and bridge decks not certified")

def run(base,world,out):
    p,radius,s=source(base)
    if s.control_bounds()>1e-9:raise ValueError("surface control bounds")
    if out.exists():raise ValueError("output exists")
    out.parent.mkdir(parents=True,exist_ok=True)
    # Analytic derivative continuity at every grid edge, at the interior
    # fractions of each edge. Both endpoint tangents are shared by design.
    j,i=np.indices((s.h.shape[0]-1,s.h.shape[1]-2))
    max_seam=0.
    for t in (.0,.25,.5,.75,1.):
        a=s.evaluate_patch(i,j,1,t);b=s.evaluate_patch(i+1,j,0,t)
        max_seam=max(max_seam,*(float(np.max(np.abs(u-v))) for u,v in zip(a,b)))
    j,i=np.indices((s.h.shape[0]-2,s.h.shape[1]-1))
    for t in (.0,.25,.5,.75,1.):
        a=s.evaluate_patch(i,j,t,1);b=s.evaluate_patch(i,j+1,t,0)
        max_seam=max(max_seam,*(float(np.max(np.abs(u-v))) for u,v in zip(a,b)))
    if max_seam>1e-9:raise ValueError("analytic seam")
    lanes=lane_audit(world,s)
    with tempfile.TemporaryDirectory(dir=out.parent) as td:
        stage=Path(td)/"Smooth";stage.mkdir()
        cells=[];held=0
        global_grid=np.empty(((2*radius+1)*128+1,)*2,dtype="<f4")
        filled=np.zeros(global_grid.shape,dtype=bool)
        for z in range(-radius,radius+1):
            for x in range(-radius,radius+1):
                h=s.mesh(x,z,SUB)
                # Preserve original measured 1 m nodes and check dense
                # quarter-metre samples against both curve and old plane.
                orig=s.h[(z+radius)*64:(z+radius+1)*64+1,(x+radius)*64:(x+radius+1)*64+1]
                if not np.array_equal(h[::2,::2],orig.astype("<f4")):
                    raise ValueError("measured node mutation")
                axis=np.arange(257,dtype=np.float64)/4
                X,Z=np.meshgrid(x*64+axis,z*64+axis)
                curve=s.evaluate(X,Z)[0]
                d=np.abs(curve-s.linear(X,Z))
                error=np.abs(curve-mesh_height(h,(X-x*64)*2,(Z-z*64)*2))
                m=float(d.max());e=float(error.max())
                status="review" if m>CURVE_REVIEW or e>MESH_REVIEW else "within-sampled-review-limits"
                held+=status=="review"
                data=HEADER.pack(MAGIC,x,z,SUB,129)+h.tobytes()
                name=f"{x}_{z}.smo"
                (stage/name).write_bytes(data)
                cells.append(dict(x=x,z=z,file=name,bytes=len(data),sha256=sha(data),
                                  samples=h.size,triangles=32768,maximumCurveChange=m,maximumMeshError=e,
                                  status=status))
                a,b=(z+radius)*128,(x+radius)*128
                v=global_grid[a:a+129,b:b+129];mask=filled[a:a+129,b:b+129]
                if not np.array_equal(v[mask],h[mask]):raise ValueError("float32 cell seam")
                v[:]=h;mask[:]=True
        if not filled.all():raise ValueError("mesh coverage")
        # Same horizontal tessellation in both comparisons. This includes
        # cross-tile edges and avoids treating added vertices as evidence
        # that the original slope jumps have disappeared.
        axis=np.arange(global_grid.shape[0],dtype=np.float64)*STEP
        X,Z=np.meshgrid(s.x0+axis,s.z0+axis)
        old=s.linear(X,Z)
        previous=stats(slope_jumps(old,STEP))
        candidate=stats(slope_jumps(global_grid,STEP))
        report=dict(schema="nyc-v15-smooth-surface.v1",status="candidate-not-active",
                    sourcePilotSHA256=sha((base/"pilot.json").read_bytes()),
                    sourceElevationIndexSHA256=p["elevationIndexSHA256"],
                    sourceElevationBinarySHA256=p["elevationBinarySHA256"],
                    verticalDatum="NAVD88",spacingMeters=STEP,subdivision=SUB,
                    interpolation="bounded-bicubic-hermite-zero-mixed-derivative",
                    cells=cells,measuredNodes=int(s.h.size),uniqueMeshNodes=int(global_grid.size),
                    maximumAnalyticSeam=max_seam,controlBoundExcess=s.control_bounds(),
                    reviewLimits=dict(curveChange=CURVE_REVIEW,meshError=MESH_REVIEW),
                    reviewCells=held,previousGradientJump=previous,candidateGradientJump=candidate,
                    laneProfiles=lanes,limitations=["candidate ordinary ground only","no curb/building/deck classification",
                    "quarter-metre probes are sampled, not continuous error bounds",
                    "no render/collision or road asset activation"])
        (stage/"smooth.json").write_text(json.dumps(report,separators=(",",":"),allow_nan=False))
        os.rename(stage,out)
    print(json.dumps({k:v for k,v in report.items() if k not in ("cells","laneProfiles")}))
    print(json.dumps({k:v for k,v in lanes.items() if k!="records"}))

if __name__=="__main__":
    p=argparse.ArgumentParser()
    for n in ("base","world","output"):p.add_argument(n,type=Path)
    a=p.parse_args();run(a.base,a.world,a.output)
