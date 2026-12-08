"""Build a compact indexed adaptive candidate using the verified C1 source."""
import argparse
from collections import Counter
import json
import os
from pathlib import Path
import struct
import shutil
import tempfile
import numpy as np
from v15_urban_sources import read_json,sha
from build_v15_smooth_surface import source
from v15_adaptive_smooth_mesh import hessian_bound,choose_levels,edge_rates,build_tile,TARGET,CELL_TRIANGLE_LIMIT
HEADER=struct.Struct("<8siiII")
MAGIC=b"NYCADP01"

def run(base,previous,out,refined=None):
    p,radius,s=source(base)
    prior=read_json(previous/"smooth.json")
    if prior["schema"]!="nyc-v15-smooth-surface.v1" or prior["status"]!="candidate-not-active" or prior["sourcePilotSHA256"]!=sha((base/"pilot.json").read_bytes()):
        raise ValueError("adaptive parent")
    old={(r["x"],r["z"]):r for r in prior["cells"]}
    if len(old)!=p["cells"]:raise ValueError("adaptive previous coverage")
    bound=hessian_bound(s)
    maximum=32 if refined is not None else 8
    levels=choose_levels(bound,maximum=maximum)
    edges=edge_rates(levels)
    reuse={}
    if refined is not None:
        prior_mesh=read_json(refined/'adaptive.json')
        if prior_mesh['schema']!='nyc-v15-adaptive-smooth.v1' or prior_mesh['sourcePilotSHA256']!=prior['sourcePilotSHA256'] or prior_mesh['sourceSmoothSHA256']!=sha((previous/'smooth.json').read_bytes()):
            raise ValueError('refined predecessor identity')
        old_levels=choose_levels(bound)
        raw=(refined/'levels.bin').read_bytes()
        if sha(raw)!=prior_mesh['levelsSHA256'] or raw!=old_levels.tobytes():raise ValueError('refined predecessor levels')
        old_edges=edge_rates(old_levels)
        for r in prior_mesh['cells']:
            x,z=r['x'],r['z'];j,i=(z+radius)*64,(x+radius)*64
            if r['file'] and np.array_equal(levels[j:j+64,i:i+64],old_levels[j:j+64,i:i+64]) and np.array_equal(edges[j:j+64,i:i+64],old_edges[j:j+64,i:i+64]):reuse[(x,z)]=r
    remainder=bound/levels.astype(np.float64)**2
    if out.exists():raise ValueError("adaptive output exists")
    out.parent.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out.parent) as td:
        stage=Path(td)/"Adaptive";stage.mkdir()
        raw=levels.tobytes()
        (stage/"levels.bin").write_bytes(raw)
        rows=[]
        totals=Counter()
        for z in range(-radius,radius+1):
            for x in range(-radius,radius+1):
                j,i=(z+radius)*64,(x+radius)*64
                local=remainder[j:j+64,i:i+64]
                previous_row=reuse.get((x,z))
                mesh,n=build_tile(s,levels,edges,x,z) if previous_row is None else (None,0)
                reason=[]
                if old[(x,z)]["maximumCurveChange"]>prior["reviewLimits"]["curveChange"]:
                    reason.append("source-displacement-review")
                if float(local.max())>TARGET:
                    reason.append("maximum-refinement-review")
                row=dict(x=x,z=z,maximumAnalyticMeshError=float(local.max()),
                         overTargetSquares=int((local>TARGET).sum()),
                         sourceCurveSampleChange=old[(x,z)]["maximumCurveChange"])
                if previous_row is not None:
                    name=previous_row['file']
                    data=(refined/name).read_bytes()
                    if len(data)!=previous_row['bytes'] or sha(data)!=previous_row['sha256']:raise ValueError('refined reused cell digest')
                    (stage/name).write_bytes(data)
                    row.update(file=name,triangles=previous_row['triangles'],vertices=previous_row['vertices'],bytes=len(data),sha256=sha(data))
                    totals['triangles']+=row['triangles'];totals['vertices']+=row['vertices'];totals['bytes']+=len(data);totals['builtCells']+=1;totals['reusedCells']+=1
                elif mesh is None:
                    reason.append("native-triangle-budget-review")
                    row.update(file=None,triangles=None,vertices=None,bytes=0,triangleLowerBound=n)
                else:
                    vertices,indices=mesh
                    data=HEADER.pack(MAGIC,x,z,len(vertices),len(indices))+vertices.tobytes()+indices.tobytes()
                    name=f"{x}_{z}.adp"
                    (stage/name).write_bytes(data)
                    row.update(file=name,triangles=len(indices),vertices=len(vertices),bytes=len(data),sha256=sha(data))
                    totals["triangles"]+=len(indices)
                    totals["vertices"]+=len(vertices)
                    totals["bytes"]+=len(data)
                    totals["builtCells"]+=1
                row.update(status="review" if reason else "within-analytic-mesh-bound",reasons=reason)
                totals["reviewCells"]+=bool(reason)
                rows.append(row)
        result=dict(schema="nyc-v15-adaptive-smooth.v1" if refined is None else "nyc-v15-adaptive-smooth.v2",status="candidate-not-active",
                    sourcePilotSHA256=prior["sourcePilotSHA256"],
                    sourceSmoothSHA256=sha((previous/"smooth.json").read_bytes()),
                    sourceElevationIndexSHA256=p["elevationIndexSHA256"],
                    sourceElevationBinarySHA256=p["elevationBinarySHA256"],
                    verticalDatum="NAVD88",levelsBytes=len(raw),levelsSHA256=sha(raw),
                    levelsWidth=levels.shape[1],levelsHeight=levels.shape[0],
                    levelCounts={str(n):int((levels==n).sum()) for n in (1,2,4,8,16,32) if n<=maximum},
                    maximumSubdivision=maximum,sourcePredecessorSHA256=sha((refined/"adaptive.json").read_bytes()) if refined is not None else None,
                    targetErrorMeters=TARGET,triangleLimit=CELL_TRIANGLE_LIMIT,
                    maximumBound=float(remainder.max()),**dict(totals),cells=rows,
                    uniformHalfMeterTriangles=p["cells"]*32768,
                    limitations=["unclassified surface candidate, not the actual road layer",
                        "analytic bound describes curve approximation, not real-world accuracy",
                        "source displacement review sampled by previous build",
                        "no source asset or production activation"])
        (stage/"adaptive.json").write_text(json.dumps(result,separators=(",",":"),allow_nan=False))
        os.rename(stage,out)
    print(json.dumps({k:v for k,v in result.items() if k!="cells"}))

if __name__=="__main__":
    p=argparse.ArgumentParser()
    for n in ("base","previous","output"):p.add_argument(n,type=Path)
    p.add_argument('--refined',type=Path)
    a=p.parse_args();run(a.base,a.previous,a.output,a.refined)
