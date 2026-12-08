"""Verify indexed payloads, area, internal topology, analytic error and seams."""
import argparse
from pathlib import Path
import numpy as np
from v15_urban_sources import read_json,read_bytes,sha
from build_v15_smooth_surface import source
from build_v15_adaptive_smooth import HEADER,MAGIC
from v15_adaptive_smooth_mesh import hessian_bound,choose_levels,boundaries,TARGET,CELL_TRIANGLE_LIMIT

def require(ok,label):
    if not ok:raise ValueError(label)

def run(base,previous,root):
    p,radius,s=source(base)
    r=read_json(root/"adaptive.json")
    require(r["schema"] in ("nyc-v15-adaptive-smooth.v1","nyc-v15-adaptive-smooth.v2") and r["status"]=="candidate-not-active","adaptive manifest")
    maximum=32 if r["schema"].endswith(".v2") else 8
    require(r.get("maximumSubdivision",8)==maximum,"adaptive refinement limit")
    require(r["sourcePilotSHA256"]==sha((base/"pilot.json").read_bytes()) and r["sourceSmoothSHA256"]==sha((previous/"smooth.json").read_bytes()),"adaptive parent")
    require(r["sourceElevationIndexSHA256"]==p["elevationIndexSHA256"] and r["sourceElevationBinarySHA256"]==p["elevationBinarySHA256"],"adaptive elevation")
    require(r["targetErrorMeters"]==TARGET and r["triangleLimit"]==CELL_TRIANGLE_LIMIT,"adaptive budget")
    levels=np.frombuffer(read_bytes(root/"levels.bin",r["levelsBytes"],r["levelsSHA256"],1024*1024),dtype=np.uint8).reshape(r["levelsHeight"],r["levelsWidth"])
    bound=hessian_bound(s)
    require(np.array_equal(levels,choose_levels(bound,maximum=maximum)),"adaptive level replay")
    bound=bound/levels.astype(np.float64)**2
    old={(q["x"],q["z"]):q for q in read_json(previous/"smooth.json")["cells"]}
    seen=set();edges={};heights={};triangles=vertices=probes=0;maxerr=0.;reviews=0
    for row in r["cells"]:
        x,z=row["x"],row["z"];key=(x,z)
        require(-radius<=x<=radius and -radius<=z<=radius and key not in seen,"adaptive tile")
        seen.add(key)
        j,i=(z+radius)*64,(x+radius)*64
        local=bound[j:j+64,i:i+64]
        require(row["maximumAnalyticMeshError"]==float(local.max()) and row["overTargetSquares"]==int((local>TARGET).sum()),"adaptive bound")
        reasons=[]
        if old[key]["maximumCurveChange"]>.12:reasons.append("source-displacement-review")
        if local.max()>TARGET:reasons.append("maximum-refinement-review")
        if row["file"] is None:
            require(row["triangleLowerBound"]>CELL_TRIANGLE_LIMIT,"adaptive skipped budget")
            reasons.append("native-triangle-budget-review")
            require(row["reasons"]==reasons and row["status"]=="review","adaptive skip reasons")
            reviews+=1;continue
        require(row["reasons"]==reasons and row["status"]==("review" if reasons else "within-analytic-mesh-bound"),"adaptive status")
        reviews+=bool(reasons)
        require(row["file"]==f"{x}_{z}.adp","adaptive filename")
        n,m=row["vertices"],row["triangles"]
        require(0<n<=393216 and 0<m<=CELL_TRIANGLE_LIMIT and row["bytes"]==24+12*n+12*m,"adaptive payload extent")
        raw=read_bytes(root/row["file"],row["bytes"],row["sha256"],8*1024*1024)
        require(HEADER.unpack_from(raw)==(MAGIC,x,z,n,m),"adaptive header")
        v=np.frombuffer(raw,dtype="<f4",offset=24,count=n*3).reshape(n,3)
        t=np.frombuffer(raw,dtype="<u4",offset=24+12*n,count=m*3).reshape(m,3)
        require(np.isfinite(v).all() and (t<n).all() and (v[:,[0,2]]>=0).all() and (v[:,[0,2]]<=64).all(),"adaptive vertex bounds")
        uv=v[:,[0,2]].astype(np.float64)
        require(np.array_equal(uv*(64 if maximum==32 else 16),np.round(uv*(64 if maximum==32 else 16))) and len(np.unique(uv,axis=0))==n,"adaptive lattice identity")
        require(np.array_equal(v[:,1],s.evaluate(x*64+uv[:,0],z*64+uv[:,1])[0].astype("<f4")),"adaptive curve node identity")
        whole=np.all(uv==np.floor(uv),axis=1)
        require(int(whole.sum())==4225,"adaptive measured nodes")
        q=uv[t]
        det=(q[:,1,0]-q[:,0,0])*(q[:,2,1]-q[:,0,1])-(q[:,1,1]-q[:,0,1])*(q[:,2,0]-q[:,0,0])
        require((det<0).all() and -det.sum()==8192,"adaptive area winding")
        # Every non-boundary edge must be shared exactly twice. This
        # catches T-junctions, holes and duplicate interior triangles.
        e=np.sort(np.concatenate((t[:,[0,1]],t[:,[1,2]],t[:,[2,0]])),axis=1)
        unique,counts=np.unique(e,axis=0,return_counts=True)
        ends=uv[unique]
        outer=np.any((ends[:,0]==ends[:,1]) & ((ends[:,0]==0)|(ends[:,0]==64)),axis=1)
        require(np.all(counts==np.where(outer,1,2)),"adaptive internal edge incidence")
        edges[key]=boundaries(v,t)
        heights[key]={tuple(a):float(h) for a,h in zip(uv,v[:,1]) if a[0] in (0,64) or a[1] in (0,64)}
        center=q.mean(axis=1)
        ij=np.minimum(np.floor(center).astype(int),63)
        limit=local[ij[:,1],ij[:,0]]
        # Every triangle must stay within the original metre square.
        require(np.all(q>=ij[:,None,:]) and np.all(q<=ij[:,None,:]+1),"adaptive square ownership")
        for weights in ((1/3,1/3,1/3),(.6,.2,.2),(.2,.6,.2),(.2,.2,.6)):
            a=np.asarray(weights)
            point=a@v[t].astype(np.float64)
            y=s.evaluate(x*64+point[:,0],z*64+point[:,2])[0]
            error=np.abs(y-point[:,1])
            require(np.all(error<=limit+1e-5),"adaptive analytic error violation")
            maxerr=max(maxerr,float(error.max()));probes+=m
        vertices+=n;triangles+=m
    require(len(seen)==p["cells"] and reviews==r["reviewCells"] and vertices==r["vertices"] and triangles==r["triangles"],"adaptive aggregate")
    seams=0
    for (x,z),e in edges.items():
        if (x+1,z) in edges:
            require(np.array_equal(e["right"],edges[(x+1,z)]["left"]),"adaptive X segmentation")
            for v in np.unique(e["right"]):
                require(heights[(x,z)][(64,v)]==heights[(x+1,z)][(0,v)],"adaptive X height")
            seams+=1
        if (x,z+1) in edges:
            require(np.array_equal(e["top"],edges[(x,z+1)]["bottom"]),"adaptive Z segmentation")
            for u in np.unique(e["top"]):
                require(heights[(x,z)][(u,64)]==heights[(x,z+1)][(u,0)],"adaptive Z height")
            seams+=1
    print(dict(result="PASS",builtCells=len(edges),reviewCells=reviews,triangles=triangles,vertices=vertices,
               exactAdaptiveSeams=seams,meshProbes=probes,maximumSampledMeshError=maxerr))

if __name__=="__main__":
    p=argparse.ArgumentParser()
    for n in ("base","previous","root"):p.add_argument(n,type=Path)
    a=p.parse_args();run(a.base,a.previous,a.root)
