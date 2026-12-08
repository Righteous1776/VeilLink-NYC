"""Independent area, parent identity and contact-surface checks."""
import argparse
from collections import Counter
import json
from pathlib import Path
import math

import numpy as np
from shapely.geometry import Point,Polygon
from shapely.ops import unary_union
from shapely.strtree import STRtree

from v15_urban_sources import read_json,read_bytes,sha
from v15_paint_geometry import PALETTE,SURFACE_CLEARANCE,MAX_TRIANGLES,MAX_FRAGMENTS
from build_v15_paint_overlay import source_marks,HEADER,RECORD,MAGIC
from verify_v15_urban_pilot import read_cell

def require(ok,label):
    if not ok:
        raise ValueError(label)

class ContactProbe:
    def __init__(self,contact):
        self.tris=contact
        self.polys=[Polygon(t[:,[0,2]]) for t in contact]
        self.tree=STRtree(self.polys)

    def height(self,x,z):
        p=Point(x,z)
        top=None
        for i in self.tree.query(p.buffer(1e-5)):
            a,b,c=self.tris[int(i)]
            if self.polys[int(i)].distance(p)>1e-5:
                continue
            ux,uy,uz=b-a
            vx,vy,vz=c-a
            d=ux*vz-uz*vx
            if abs(d)<=1e-10:
                continue
            s=((x-a[0])*vz-(z-a[2])*vx)/d
            t=(ux*(z-a[2])-uz*(x-a[0]))/d
            if min(s,t,1-s-t)<-1e-4:
                continue
            y=a[1]+s*uy+t*vy
            top=y if top is None else max(top,y)
        return top

def decode(root,row):
    x,z=row["x"],row["z"]
    require(row["file"]==f"{x}_{z}.pnt","paint filename")
    data=read_bytes(root/row["file"],row["bytes"],row["sha256"],8*1024*1024)
    magic,X,Z,n,k=HEADER.unpack_from(data)
    require((magic,X,Z)==(MAGIC,x,z) and (n,k)==(row["triangles"],row["fragments"]),"paint header")
    require(0<=n<=MAX_TRIANGLES and 0<=k<=MAX_FRAGMENTS and k<=n,"paint bounds")
    require(len(data)==HEADER.size+n*48+k*RECORD.size,"paint binary length")
    vertices=np.frombuffer(data,dtype="<f4",count=n*12,offset=HEADER.size).reshape(n,3,4)
    require(np.isfinite(vertices).all(),"paint finite")
    require((vertices[:,:,0]>=0).all() and (vertices[:,:,0]<=64).all() and
            (vertices[:,:,2]>=0).all() and (vertices[:,:,2]<=64).all() and
            (np.abs(vertices[:,:,1])<=10000).all(),"paint position bounds")
    require((vertices[:,:,3]==vertices[:,0:1,3]).all() and set(vertices[:,0,3]).issubset(PALETTE),"paint color")
    v=vertices.astype(np.float64)
    v[:,:,0]+=x*64
    v[:,:,2]+=z*64
    a=v[:,1,:3]-v[:,0,:3]
    b=v[:,2,:3]-v[:,0,:3]
    area=(a[:,2]*b[:,0]-a[:,0]*b[:,2])/2
    require((area>0).all(),"paint triangle winding")
    first=0
    last=-1
    records={}
    at=HEADER.size+n*48
    for _ in range(k):
        ident,start,count=RECORD.unpack_from(data,at)
        at+=RECORD.size
        require(last<ident and start==first and 0<count<=n-first,"paint source span")
        records[ident]=v[first:first+count]
        last=ident
        first+=count
    require(first==n and at==len(data),"paint triangle accounting")
    return records

def run(base,world,root):
    folder=root/"Paint"
    p=read_json(folder/"paint.json")
    require(p["schema"]=="nyc-v15-paint-overlay.v1" and p["status"]=="diagnostic-only","paint manifest")
    require(p["urbanSHA256"]==sha((base/"Urban"/"urban.json").read_bytes()) and p["streetSHA256"]==sha((base/"Street"/"street.json").read_bytes()),"paint parent identity")
    for path in base.rglob("*"):
        if path.is_file():
            q=root/path.relative_to(base)
            require(q.is_file() and sha(q.read_bytes())==sha(path.read_bytes()),"paint altered parent")
    marks,digest,census=source_marks(world,base)
    require(digest==p["sourceStreetSHA256"] and census==p["sourceSelection"],"paint source identity")
    all_marks={m.id:(coord,m) for coord,rows in marks.items() for m in rows}
    data=read_bytes(folder/"admission.json",p["admissionBytes"],p["admissionSHA256"],8*1024*1024)
    receipts={}
    for r in json.loads(data):
        ident=r["id"]
        require(ident in all_marks and ident not in receipts,"paint receipt id")
        coord,m=all_marks[ident]
        require(coord==(r["x"],r["z"]) and m.rgb==r["rgb"],"paint source receipt")
        require(r["status"] in ("admitted","review"),"paint status")
        receipts[ident]=r
    require(set(receipts)==set(all_marks),"paint receipt coverage")
    admitted={i for i,r in receipts.items() if r["status"]=="admitted"}
    require(len(admitted)==p["admittedFragments"] and len(receipts)-len(admitted)==p["reviewedFragments"],"paint receipt count")
    urban=read_json(base/"Urban"/"urban.json")
    by_cell={(r["x"],r["z"]):r for r in urban["cells"]}
    seen=set()
    rendered=set()
    count=0
    probes=0
    total_area=0.0
    max_error=0.0
    for row in p["cells"]:
        key=(row["x"],row["z"])
        require(key in by_cell and key not in seen,"paint cell identity")
        seen.add(key)
        records=decode(folder,row)
        if records:
            _,contact,_,_=read_cell(base/"Urban",by_cell[key])
            support=ContactProbe(contact)
        for ident,triangles in records.items():
            require(ident in admitted and ident not in rendered,"paint record provenance")
            coord,m=all_marks[ident]
            require(coord==key and len(triangles)==receipts[ident]["triangles"],"paint record count")
            require(np.all(triangles[:,:,3]==m.rgb),"paint source color preserved")
            polys=[Polygon(t[:,[0,2]]) for t in triangles]
            union=unary_union(polys)
            area=sum(s.area for s in polys)
            tol=max(.002,m.footprint.length*.0002)
            require(abs(area-m.area)<=tol and abs(union.area-area)<=tol,"paint source area")
            require(m.footprint.symmetric_difference(union).area<=tol,"paint XZ identity")
            total_area+=union.area
            for t in triangles:
                # Evaluate interior points, not a shared edge where two
                # source contact triangles can have a discontinuity.
                for weights in ((1/3,1/3,1/3),(.6,.2,.2),(.2,.6,.2),(.2,.2,.6)):
                    x,y,z=np.asarray(weights)@t[:,:3]
                    h=support.height(x,z)
                    require(h is not None,"paint contact probe missing")
                    error=abs(float(y)-h-SURFACE_CLEARANCE)
                    max_error=max(max_error,error)
                    require(error<=.003,"paint contact height")
                    probes+=1
            count+=len(triangles)
            rendered.add(ident)
    require(seen==set(by_cell) and rendered==admitted and count==p["triangles"],"paint aggregate coverage")
    print(json.dumps(dict(result="PASS",cells=len(seen),sourceFragments=len(receipts),admitted=len(rendered),triangles=count,
                          projectedArea=total_area,contactProbes=probes,maxHeightError=max_error)))

if __name__=="__main__":
    p=argparse.ArgumentParser()
    for n in ("base","world","root"):
        p.add_argument(n,type=Path)
    a=p.parse_args()
    run(a.base,a.world,a.root)
