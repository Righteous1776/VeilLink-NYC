"""Author candidate level building pads for NYC game geometry, not real engineering.
Only survey samples inside an existing ordinary building footprint are used.
Existing high-point foundation pack remains diagnostic. No terrain mutation.
"""
import argparse,json,math,statistics,struct,tempfile,os
from pathlib import Path
from align_v15_massing import load_pilot,f32
from pack_v15_elevation import sha,MISSING

SOURCE='48bd9431cfdf18efe221778e39fbba25d236fb58fdd96bd6813f3dec73483d67'
RELIEF=0.5 # provisional visual/game policy, not a building-code threshold
def corners(p):
    x,z,w,d,r=(p[k] for k in ('x','z','width','depth','yaw'))
    c,s=math.cos(r),math.sin(r)
    return [(x+u*c+v*s,z-u*s+v*c) for u,v in ((-w/2,-d/2),(w/2,-d/2),(w/2,d/2),(-w/2,d/2))]
def overlaps(a,b):
    # Separating axis test for convex rectangles; touching is not overlap.
    for p in (a,b):
        for i in (0,1):
            x,z=p[i];X,Z=p[i+1];axis=(Z-z,x-X)
            def span(q):
                v=[u*axis[0]+w*axis[1] for u,w in q];return min(v),max(v)
            lo,hi=span(a);L,H=span(b)
            if hi<=L+1e-9 or H<=lo+1e-9:return False
    return True
def proposal(p,nodes):
    id=p['id']
    if p['status']!='rigid-translation-candidate':return dict(id=id,status=p['status'])
    q=corners(p)
    x,z,w,d,r=(p[k] for k in ('x','z','width','depth','yaw'))
    c,s=math.cos(r),math.sin(r)
    samples=[]
    for Z in range(math.floor(min(v[1] for v in q)),math.ceil(max(v[1] for v in q))+1):
        for X in range(math.floor(min(v[0] for v in q)),math.ceil(max(v[0] for v in q))+1):
            dx,dz=X-x,Z-z
            if abs(dx*c-dz*s)>w/2 or abs(dx*s+dz*c)>d/2:continue
            h=nodes.get((X,Z),MISSING)
            if h==MISSING:return dict(id=id,status='missing-footprint-review')
            samples.append(h/100)
    if len(samples)<4:return dict(id=id,status='sparse-footprint-review')
    # Use the prior conservative complete enclosing rectangle as a guard,
    # including terrain triangles crossing the footprint edges.
    lo,hi=p['terrainLower'],p['terrainUpper']
    if hi-lo>RELIEF:return dict(id=id,status='terrace-or-basement-review',reliefBound=hi-lo)
    level=f32(statistics.median(samples))
    base=f32(level+p['originalBase'])
    y=f32(base+p['height']/2)
    # Actual flat game pad geometry, upward winding, no road or DEM edit.
    v=[[f32(X),level,f32(Z)] for X,Z in q]
    return dict(id=id,status='level-pad-candidate',levelY=level,buildingCenterY=y,buildingBaseY=base,originalHeight=p['height'],terrainLower=lo,terrainUpper=hi,cutBound=max(0,hi-level),fillBound=max(0,level-lo),sampleCount=len(samples),vertices=v,indices=[0,2,1,0,3,2],review=['public-surface-overlap','entrance-and-interior','runtime-terrain-clipping'])
def run(dem,massing,out):
    source=json.loads((massing/'foundation-plan.json').read_text())
    if source['candidateMassingSHA256']!=SOURCE or sha((massing/'world-massing.bin').read_bytes())!=SOURCE:raise ValueError('source identity')
    if len(source['records'])!=1506 or len({r['id'] for r in source['records']})!=1506:raise ValueError('source candidate count')
    nodes=load_pilot(dem)
    records=[proposal(p,nodes) for p in source['records']]
    polygons={p['id']:corners(p) for p in source['records'] if p['status']=='rigid-translation-candidate'}
    # Treat overlapping ordinary component footprints as unresolved, not
    # independent pads with different heights. Other structures are still review.
    for r in records:
        if r['status']!='level-pad-candidate':continue
        q=polygons[r['id']]
        if any(k!=r['id'] and overlaps(q,v) for k,v in polygons.items()):
            ident=r['id'];r.clear();r.update(id=ident,status='overlapping-footprint-review')
    counts={}
    for r in records:counts[r['status']]=counts.get(r['status'],0)+1
    result=dict(schema='nyc-v15-level-pad-candidate.v1',status='candidate-not-active',sourceMassingSHA256=SOURCE,sourceElevationArtifact=16134910032,sourceMassingArtifact=16133029420,sourceDEMUnchanged=True,gameReliefLimitMeters=RELIEF,counts=counts,records=records)
    out.parent.mkdir(parents=True,exist_ok=True)
    if out.exists():raise ValueError('output exists')
    with tempfile.TemporaryDirectory(dir=out.parent) as d:
        stage=Path(d)/'LevelPads';stage.mkdir()
        data=json.dumps(result,separators=(',',':')).encode()
        (stage/'level-pads.json').write_bytes(data)
        (stage/'receipt.json').write_text(json.dumps(dict(schema='nyc-v15-level-pad-receipt.v1',bytes=len(data),sha256=sha(data),sourceMassingSHA256=SOURCE)))
        os.rename(stage,out)
    print(json.dumps(dict(counts=counts,sourceCandidates=len(records),sourceDEMUnchanged=True)))
if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('elevation',type=Path);p.add_argument('massing',type=Path);p.add_argument('out',type=Path);a=p.parse_args();run(a.elevation,a.massing,a.out)
