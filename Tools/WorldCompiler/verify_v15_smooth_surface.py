"""Verify source nodes, all shared edges, data bounds and independent probes."""
import argparse
from pathlib import Path
import numpy as np
from v15_urban_sources import read_json,read_bytes,sha
from build_v15_smooth_surface import source,HEADER,MAGIC,CURVE_REVIEW,MESH_REVIEW
from v15_smooth_surface import mesh_height

def require(ok,label):
    if not ok:raise ValueError(label)

def run(base,root):
    p,radius,s=source(base)
    r=read_json(root/"smooth.json")
    require(r["schema"]=="nyc-v15-smooth-surface.v1" and r["status"]=="candidate-not-active","smooth schema")
    require(r["sourcePilotSHA256"]==sha((base/"pilot.json").read_bytes()) and r["sourceElevationIndexSHA256"]==p["elevationIndexSHA256"] and r["sourceElevationBinarySHA256"]==p["elevationBinarySHA256"],"smooth source")
    require(r["reviewLimits"]==dict(curveChange=CURVE_REVIEW,meshError=MESH_REVIEW),"review policy")
    cells={};probes=0;maxerror=0.
    # Different fractional probes from the build stage, deterministic.
    rng=np.random.default_rng(20261208)
    for row in r["cells"]:
        x,z=row["x"],row["z"]
        require(-radius<=x<=radius and -radius<=z<=radius and (x,z) not in cells,"smooth cell")
        require(row["file"]==f"{x}_{z}.smo" and row["bytes"]==24+129*129*4,"smooth extent")
        data=read_bytes(root/row["file"],row["bytes"],row["sha256"],1024*1024)
        require(HEADER.unpack_from(data)==(MAGIC,x,z,2,129),"smooth header")
        h=np.frombuffer(data,dtype="<f4",offset=24).reshape(129,129)
        require(np.isfinite(h).all(),"smooth finite")
        a,b=(z+radius)*64,(x+radius)*64
        require(np.array_equal(h[::2,::2],s.h[a:a+65,b:b+65].astype("<f4")),"survey node identity")
        require(np.array_equal(h,s.mesh(x,z,2)),"smooth lattice replay")
        u,v=rng.uniform(0,128,(2,4096))
        y=mesh_height(h,u,v)
        exact=s.evaluate(x*64+u/2,z*64+v/2)[0]
        error=float(np.max(np.abs(y-exact)))
        maxerror=max(maxerror,error);probes+=len(u)
        require(row["status"] in ("review","within-sampled-review-limits"),"smooth review status")
        cells[(x,z)]=h
    require(len(cells)==p["cells"],"smooth coverage")
    seams=0
    for (x,z),h in cells.items():
        if (x+1,z) in cells:
            require(np.array_equal(h[:,-1],cells[(x+1,z)][:,0]),"smooth X seam");seams+=1
        if (x,z+1) in cells:
            require(np.array_equal(h[-1,:],cells[(x,z+1)][0,:]),"smooth Z seam");seams+=1
    print(dict(result="PASS",cells=len(cells),exactSharedEdges=seams,independentMeshProbes=probes,
               independentMaximumMeshError=maxerror,
               note="sampled quality limits are review flags, not production admission"))
if __name__=="__main__":
    p=argparse.ArgumentParser()
    for n in ("base","root"):p.add_argument(n,type=Path)
    a=p.parse_args();run(a.base,a.root)
