"""Check exact parent identity, source area, poses and air-only membership."""
import argparse
from collections import defaultdict
import json
from pathlib import Path
import math

import numpy as np
from shapely.geometry import box

from v15_urban_sources import read_json,read_bytes,sha,finite
from v15_roof_ownership import SPECS
from build_v15_roof_render import authenticate
from v15_roof_render import HEADER,SPAN,AIR,MAGIC,MAX_TRIANGLES,MAX_SPANS,MAX_BOXES,assembly_box

def require(ok,label):
    if not ok:
        raise ValueError(label)

def read_cell(folder,r):
    x,z=r["x"],r["z"]
    require(r["file"]==f"{x}_{z}.rof","roof filename")
    data=read_bytes(folder/r["file"],r["bytes"],r["sha256"],8*1024*1024)
    magic,X,Z,n,k,s=HEADER.unpack_from(data)
    require((magic,X,Z)==(MAGIC,x,z) and (n,k,s)==(r["triangles"],r["poseMemberships"],r["airBoxes"]),"roof render header")
    require(0<=n<=MAX_TRIANGLES and 0<=k<=MAX_SPANS and 0<=s<=MAX_BOXES and len(data)==HEADER.size+n*48+k*SPAN.size+s*AIR.size,"roof render extent")
    v=np.frombuffer(data,dtype="<f4",count=n*12,offset=HEADER.size).reshape(n,3,4)
    require(np.isfinite(v).all() and (v[:,:,0]>=0).all() and (v[:,:,0]<=64).all() and
            (v[:,:,2]>=0).all() and (v[:,:,2]<=64).all() and (np.abs(v[:,:,1])<=10000).all(),"roof vertices")
    require((v[:,:,3]==v[:,0:1,3]).all() and set(v[:,0,3]).issubset({q[2] for q in SPECS.values()}),"roof colors")
    v=v.astype(np.float64)
    v[:,:,0]+=x*64
    v[:,:,2]+=z*64
    cursor=0
    previous=-1
    at=HEADER.size+n*48
    spans={}
    for _ in range(k):
        ident,start,count=SPAN.unpack_from(data,at)
        at+=SPAN.size
        require(previous<ident and start==cursor and 0<count<=n-cursor,"roof source span")
        spans[ident]=v[start:start+count]
        previous=ident
        cursor+=count
    require(cursor==n,"roof span coverage")
    previous=-1
    boxes={}
    for _ in range(s):
        ident,*q=AIR.unpack_from(data,at)
        at+=AIR.size
        require(previous<ident and finite(q,10000),"roof box ID")
        require(q[2]>0 and q[3]>0 and q[4]==0 and q[5]<q[6],"roof box bounds")
        boxes[ident]=tuple(q)
        previous=ident
    require(at==len(data),"roof trailing bytes")
    return spans,boxes

def area(v):
    return np.linalg.norm(np.cross(v[:,1]-v[:,0],v[:,2]-v[:,0]),axis=1).sum()/2

def run(base,world,audit,candidate,root):
    poses,admitted,_=authenticate(base,world,audit,candidate)
    for path in base.rglob("*"):
        if path.is_file():
            q=root/path.relative_to(base)
            require(q.is_file() and sha(q.read_bytes())==sha(path.read_bytes()),"roof altered parent")
    for path in candidate.rglob("*"):
        if path.is_file():
            q=root/"RoofSource"/path.relative_to(candidate)
            require(q.is_file() and sha(q.read_bytes())==sha(path.read_bytes()),"roof source UV/pose copy")
    folder=root/"Roof"
    i=read_json(folder/"roof-render.json")
    require(i["schema"]=="nyc-v15-roof-render.v1" and i["status"]=="diagnostic-only","roof render manifest")
    for path,key in (("Urban/urban.json","urbanSHA256"),("Street/street.json","streetSHA256"),("Paint/paint.json","paintSHA256"),("RoofSource/roof.json","sourceSHA256")):
        require(sha((root/path).read_bytes())==i[key],"roof render parent")
    index={p.id:p for p in poses}
    groups=defaultdict(list)
    for p in poses:
        groups[p.assembly].append(p)
    volumes={ident:assembly_box(rows) for ident,rows in groups.items()}
    cells={(r["x"],r["z"]) for r in read_json(base/"Urban"/"urban.json")["cells"]}
    seen=set()
    results=defaultdict(list)
    membership=0
    triangles=0
    air=0
    for r in i["cells"]:
        key=(r["x"],r["z"])
        require(key in cells and key not in seen,"roof cell")
        seen.add(key)
        spans,boxes=read_cell(folder,r)
        for ident,v in spans.items():
            require(ident in index and np.all(v[:,:,3]==index[ident].rgb),"roof source color/identity")
            results[ident].append(v[:,:,:3])
        x,z=key
        tile=box(x*64,z*64,(x+1)*64,(z+1)*64)
        expected={ident:v for ident,v in volumes.items() if box(v[0]-v[2],v[1]-v[3],v[0]+v[2],v[1]+v[3]).intersects(tile)}
        require(boxes==expected,"roof air-only membership")
        membership+=len(spans)
        triangles+=r["triangles"]
        air+=len(boxes)
    require(seen==cells and set(results)==set(index),"roof cell and pose coverage")
    require((membership,triangles,air)==(i["poseMemberships"],i["triangles"],i["airMemberships"]),"roof render totals")
    max_error=0
    total=0
    for ident,rows in results.items():
        a=index[ident].world().reshape(-1,3,3)
        b=np.concatenate(rows)
        source_area=float(area(a))
        error=abs(source_area-float(area(b)))
        require(error<=max(.025,source_area*.002),"roof source 3D surface area")
        max_error=max(max_error,error)
        require(np.max(np.abs(a.min(axis=(0,1))-b.min(axis=(0,1))))<=.0003 and np.max(np.abs(a.max(axis=(0,1))-b.max(axis=(0,1))))<=.0003,"roof source bounds")
        total+=source_area
    require(i["poses"]==len(index) and i["assemblies"]==len(groups),"roof source totals")
    print(json.dumps(dict(result="PASS",cells=len(cells),poses=len(index),assemblies=len(groups),triangles=triangles,airMemberships=air,sourceArea=total,maxAreaError=max_error)))

if __name__=="__main__":
    p=argparse.ArgumentParser()
    for n in ("base","world","audit","candidate","output"):
        p.add_argument(n,type=Path)
    a=p.parse_args()
    run(a.base,a.world,a.audit,a.candidate,a.output)
