"""Independent binary and geometry verification of the urban diagnostic."""
import argparse
import collections
import json
import math
import struct
from pathlib import Path

import numpy as np
import shapely
from shapely.geometry import Polygon, Point, box
from shapely.ops import unary_union

from v15_urban_sources import sha,finite,EPS,STATIC_SHA,MASS_SHA
from v15_urban_mesh import HEADER,MAGIC,GROUND_BOX,AIR_BOX

def require(ok,label):
    if not ok:
        raise ValueError(label)

def read_cell(root,row):
    x,z=row["x"],row["z"]
    require(row["file"]==f"{x}_{z}.urb","file identity")
    data=(root/row["file"]).read_bytes()
    require(len(data)==row["bytes"] and sha(data)==row["sha256"],"cell digest")
    magic,X,Z,n,c,g,a,b,p=HEADER.unpack_from(data)
    require((magic,X,Z)==(MAGIC,x,z),"cell header")
    require((n,c,g,a,b,p)==tuple(row[k] for k in ("visualTriangles","contactTriangles","groundBoxes","airBoxes","buildingTriangles","padTriangles")),"cell index")
    require(0<c<=n<=131072 and g<=8000 and a<=8000 and b+p<=n,"cell limits")
    require(len(data)==HEADER.size+n*48+c*4+g*GROUND_BOX.size+a*AIR_BOX.size,"cell span")
    visual=np.frombuffer(data,dtype="<f4",count=n*12,offset=HEADER.size).reshape(n,3,4)
    require(np.isfinite(visual).all(),"finite visual")
    require((visual[:,:,0]>=0).all() and (visual[:,:,0]<=64).all() and (visual[:,:,2]>=0).all() and (visual[:,:,2]<=64).all(),"visual bounds")
    require((np.abs(visual[:,:,1])<=10000).all() and (visual[:,:,3]>=0).all() and (visual[:,:,3]<=16777215).all(),"vertex extent")
    require(np.array_equal(visual[:,:,3],np.floor(visual[:,:,3])) and (visual[:,:,3]==visual[:,0:1,3]).all(),"render color")
    offset=HEADER.size+n*48
    ids=np.frombuffer(data,dtype="<u4",count=c,offset=offset)
    require((ids<n).all() and (np.diff(ids.astype(np.int64))>0).all(),"contact references")
    contact=visual[ids,:,:3].astype(np.float64)
    contact[:,:,0]+=x*64
    contact[:,:,2]+=z*64
    u=contact[:,1,:]-contact[:,0,:]
    v=contact[:,2,:]-contact[:,0,:]
    det=u[:,0]*v[:,2]-u[:,2]*v[:,0]
    require((det< -1e-9).all(),"contact winding")
    offset+=c*4
    ground={}
    air={}
    for target,count,fmt in ((ground,g,GROUND_BOX),(air,a,AIR_BOX)):
        previous=-1
        for _ in range(count):
            ident,*values=fmt.unpack_from(data,offset)
            offset+=fmt.size
            require(previous<ident<1000000 and finite(values,10000),"obstacle identity")
            previous=ident
            X,Z,hx,hz,yaw=values[:5]
            require(0<hx<=5000 and 0<hz<=5000 and abs(yaw)<=7,"obstacle extent")
            cs,sn=math.cos(yaw),math.sin(yaw)
            p=Polygon([(X+u*cs+v*sn,Z-u*sn+v*cs) for u,v in ((-hx,-hz),(hx,-hz),(hx,hz),(-hx,hz))])
            require(p.distance(box(x*64,z*64,(x+1)*64,(z+1)*64))<=1e-5,"obstacle membership")
            if target is air:
                require(values[5]<values[6],"vertical obstacle")
            target[ident]=tuple(values)
    require(offset==len(data) and set(ground).issubset(air),"obstacle span")
    require(all(v==air[k][:5] for k,v in ground.items()),"ground/air transform")
    require(abs(row["sourceArea"]-row["removedArea"]-row["retainedArea"])<=max(.01,row["sourceArea"]*1e-7),"area ledger")
    require(abs(row["retainedArea"]-row["quantizedArea"])<=max(.08,row["retainedArea"]*2e-5),"area rounding")
    return visual,contact,ground,air

def run(root,audit_path):
    manifest=json.loads((root/"Urban"/"urban.json").read_bytes())
    audit=json.loads(audit_path.read_bytes())
    require(manifest["schema"]=="nyc-v15-urban-pilot.v1" and manifest["status"]=="diagnostic-only","manifest")
    require(manifest["sourceGroundManifestSHA256"]==sha((root/"pilot.json").read_bytes()) and manifest["sourceDomainAuditSHA256"]==sha(audit_path.read_bytes()),"manifest provenance")
    require(manifest["sourceStaticSHA256"]==STATIC_SHA and manifest["sourceMassingSHA256"]==MASS_SHA,"source identity")
    pilot=json.loads((root/"pilot.json").read_bytes())
    radius=pilot["maxCell"]
    require(radius in (2,4) and pilot["minCell"]==-radius and pilot["cells"]==(2*radius+1)**2,"district manifest extent")
    groups={r["id"]:r for r in audit["records"] if r["status"]=="level-group-candidate"}
    masks={i:unary_union([Polygon(p["exterior"],p["holes"]) for p in r["footprint"]]) for i,r in groups.items()}
    seen=set()
    grounds={}
    airs={}
    all_groups=set()
    group_cells=collections.defaultdict(set)
    totals=collections.Counter()
    for row in manifest["cells"]:
        x,z=row["x"],row["z"]
        require(-radius<=x<=radius and -radius<=z<=radius and (x,z) not in seen,"cell coordinates")
        seen.add((x,z))
        _,contact,g,a=read_cell(root/"Urban",row)
        ids=row["groupIDs"]
        require(len(set(ids))==len(ids) and set(ids).issubset(groups),"cell group IDs")
        all_groups.update(ids)
        for i in ids:
            group_cells[i].add((x,z))
        for target,source in ((grounds,g),(airs,a)):
            for i,v in source.items():
                require(i not in target or target[i]==v,"cross-cell obstacle identity")
                target[i]=v
        # Contact references are real rendered triangles and must not retain
        # positive-area overlaps with any graded building base.
        mask=unary_union([masks[i] for i in ids])
        if not mask.is_empty:
            lx,lz,hx,hz=mask.bounds
            low=contact[:,:,[0,2]].min(axis=1)
            high=contact[:,:,[0,2]].max(axis=1)
            candidates=contact[(low[:,0]<=hx)&(high[:,0]>=lx)&(low[:,1]<=hz)&(high[:,1]>=lz)]
            if len(candidates):
                polys=shapely.polygons(candidates[:,:,[0,2]])
                area=shapely.area(shapely.intersection(polys,mask))
                # 1/16384 m horizontal quantization can move a clipped edge
                # by a fraction of a millimetre; allow that numerical fringe.
                require(float(area.sum())<=max(.02,mask.length*.0002),"contact beneath building pad")
        for k in ("visualTriangles","contactTriangles","groundBoxes","airBoxes","buildingTriangles","padTriangles"):
            totals[k]+=row[k]
    require(len(seen)==pilot['cells'] and len(all_groups)==manifest["districtGroups"],"district coverage")
    expected={i for k in all_groups for i in groups[k]["members"]}
    require(set(airs)==expected and len(airs)==manifest["districtComponents"],"building membership coverage")
    require(set(grounds)=={i for k in all_groups for i in groups[k]["groundIDs"]},"base membership coverage")
    for k in ("visualTriangles","contactTriangles"):
        require(totals[k]==manifest[k],"manifest totals")
    require(totals["groundBoxes"]==manifest["groundBoxMemberships"] and totals["airBoxes"]==manifest["airBoxMemberships"],"obstacle totals")
    spawn=manifest["spawn"]
    require(len(spawn)==2 and all(5<=x<=59 for x in spawn),"spawn bounds")
    print(json.dumps(dict(cells=len(seen),groups=len(all_groups),components=len(airs),totals=dict(totals),spawn=spawn,result="PASS")))

if __name__=="__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("root",type=Path)
    parser.add_argument("audit",type=Path)
    args=parser.parse_args()
    run(args.root,args.audit)
