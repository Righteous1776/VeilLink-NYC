"""Independently audit the street extension and its exact source pose coverage."""
from collections import Counter
from pathlib import Path
import argparse
import json
import math
import struct

import numpy as np
from shapely.geometry import MultiPoint, Point, box
from shapely.ops import unary_union

from v15_urban_sources import sha,read_json,read_bytes,finite,EPS,DISTRICT
from v15_street_assets import load_poses,group_props,original_support,revised_support,pilot_radius,district_shape
from v15_street_mesh import KINDS,HEADER,INSTANCE,SOLID,MAGIC,MAX_TRIANGLES,MAX_INSTANCES
from v15_street_support import match_support
from verify_v15_urban_pilot import read_cell

def require(ok,label):
    if not ok:
        raise ValueError(label)

def inspect_cell(directory,row):
    x,z=row["x"],row["z"]
    require(row["file"]==f"{x}_{z}.str","street file name")
    raw=read_bytes(directory/row["file"],row["bytes"],row["sha256"],8*1024*1024)
    magic,X,Z,n,k,s,reserved=HEADER.unpack_from(raw)
    require((magic,X,Z,reserved)==(MAGIC,x,z,0),"street header")
    require((n,k,s)==(row["triangles"],row["instances"],row["solids"]),"street manifest row")
    require(0<=n<=MAX_TRIANGLES and 0<=k<=MAX_INSTANCES and 0<=s<=MAX_INSTANCES,"street count")
    require(len(raw)==HEADER.size+n*48+k*INSTANCE.size+s*SOLID.size,"street binary length")
    vertices=np.frombuffer(raw,dtype="<f4",count=n*12,offset=HEADER.size).reshape(n,3,4)
    require(np.isfinite(vertices).all(),"street vertex finite")
    require((vertices[:,:,0]>=0).all() and (vertices[:,:,0]<=64).all() and
            (vertices[:,:,2]>=0).all() and (vertices[:,:,2]<=64).all(),"street cell bounds")
    require((np.abs(vertices[:,:,1])<=10000).all(),"street height bounds")
    rgb=vertices[:,:,3]
    require((rgb>=0).all() and (rgb<=16777215).all() and np.array_equal(rgb,np.floor(rgb)) and (rgb==rgb[:,0:1]).all(),"street render color")
    if n:
        a=vertices[:,1,:3].astype(np.float64)-vertices[:,0,:3]
        b=vertices[:,2,:3].astype(np.float64)-vertices[:,0,:3]
        require((np.linalg.norm(np.cross(a,b),axis=1)>2e-10).all(),"street degenerate triangles")
    offset=HEADER.size+n*48
    cursor=0
    instances={}
    kinds=Counter()
    last=-1
    names={v:k for k,v in KINDS.items()}
    for _ in range(k):
        ident,kind,count=INSTANCE.unpack_from(raw,offset)
        offset+=INSTANCE.size
        require(last<ident<1000000 and kind in names and 0<count<=n-cursor,"street instance span")
        last=ident
        instances[ident]=(names[kind],vertices[cursor:cursor+count])
        kinds[names[kind]]+=1
        cursor+=count
    require(cursor==n and dict(kinds)==row["kinds"],"street geometry coverage")
    solids={}
    last=-1
    for _ in range(s):
        ident,*q=SOLID.unpack_from(raw,offset)
        offset+=SOLID.size
        X,Z,hx,hz,yaw,low,high=q
        require(last<ident<1000000 and finite(q,10000),"street solid identity")
        require(0<hx<=.6 and 0<hz<=.6 and yaw==0 and low<high,"street solid bounds")
        require(box(X-hx,Z-hz,X+hx,Z+hz).distance(box(x*64,z*64,(x+1)*64,(z+1)*64))<=.001,"street solid membership")
        last=ident
        solids[ident]=tuple(q)
    require(offset==len(raw),"street trailing bytes")
    return instances,solids

def expected_vertices(prop,receipt):
    result=[]
    plane=receipt["plane"]
    x,z=prop.anchor
    for pose in prop.members:
        p=pose.world()
        p[:,1]+=receipt["offsetY"]
        if prop.plate:
            p[:,1]+=plane["dx"]*(p[:,0]-x)+plane["dz"]*(p[:,2]-z)+receipt["supportError"]
        result.append((pose.rgb,p.reshape(-1,3,3)))
    return result

def validate_geometry(prop,receipt,instances):
    # Reconstruct source world vertices. Compare total 3D triangle area and
    # bounding limits of the emitted clipped pieces. No generation or source
    # change; this independent check catches missing cells or wrong transforms.
    expected=expected_vertices(prop,receipt)
    expected_by_color={}
    for rgb,rows in expected:
        expected_by_color.setdefault(rgb,[]).append(rows)
    actual_by_color={}
    for (x,z),rows in instances:
        v=rows.astype(np.float64)
        v[:,:,0]+=x*64
        v[:,:,2]+=z*64
        for color in set(v[:,0,3]):
            actual_by_color.setdefault(int(color),[]).append(v[v[:,0,3]==color,:,:3])
    require(set(expected_by_color)==set(actual_by_color),"street source colors")
    for rgb,rows in expected_by_color.items():
        a=np.concatenate(rows)
        b=np.concatenate(actual_by_color[rgb])
        def measure(v):
            return float(np.linalg.norm(np.cross(v[:,1]-v[:,0],v[:,2]-v[:,0]),axis=1).sum()/2)
        area_a,area_b=measure(a),measure(b)
        # Quantization is 1/16384 m; repeated clipped face vertices may
        # introduce small perimeter-proportional changes.
        require(abs(area_a-area_b)<=max(.015,area_a*.002),"street 3D area identity")
        require(np.max(np.abs(a.min(axis=(0,1))-b.min(axis=(0,1))))<=.0002 and
                np.max(np.abs(a.max(axis=(0,1))-b.max(axis=(0,1))))<=.0002,"street geometry bounds")
        footprint=MultiPoint(a.reshape(-1,3)[:,[0,2]]).convex_hull.buffer(.0002)
        require(all(footprint.covers(Point(float(x),float(z))) for x,z in b.reshape(-1,3)[:,[0,2]]),"street footprint preservation")

def run(root,world,base=None):
    directory=root/"Street"
    manifest=read_json(directory/"street.json")
    urban=read_json(root/"Urban"/"urban.json")
    require(manifest["schema"]=="nyc-v15-street-pilot.v1" and manifest["status"]=="diagnostic-only","street manifest")
    require(manifest["urbanSHA256"]==sha((root/"Urban"/"urban.json").read_bytes()),"street urban binding")
    if base is not None:
        # All previously verified files must remain identical.
        for path in base.rglob("*"):
            if path.is_file():
                other=root/path.relative_to(base)
                require(other.is_file() and sha(path.read_bytes())==sha(other.read_bytes()),"base urban mutated")
    raw=read_bytes(directory/"admission.json",manifest["admissionBytes"],manifest["admissionSHA256"],8*1024*1024)
    admission=json.loads(raw)
    radius=pilot_radius(root)
    poses,selection,hashes=load_poses(world,district_shape(radius))
    require(hashes==manifest["sourceFurniture"] and selection==manifest["sourceSelection"],"street source provenance")
    props,held=group_props(poses)
    by_id={p.id:p for p in props}
    all_sources=[i for r in admission for i in r["sourcePoseIDs"]]
    require(len(all_sources)==len(set(all_sources))==len(poses)==manifest["selectedPoses"] and set(all_sources)=={p.id for p in poses},"street source coverage")
    accepted={}
    reviewed=0
    for r in admission:
        ident=r["id"]
        if r["status"]=="review":
            reviewed+=len(r["sourcePoseIDs"])
            require(bool(r["reason"]),"street review reason")
            continue
        require(r["status"]=="admitted" and ident in by_id and ident not in accepted,"street admission identity")
        p=by_id[ident]
        require(r["kind"]==p.kind and r["sourcePoseIDs"]==[m.id for m in p.members] and r["sourceTemplateIDs"]==[m.template.id for m in p.members],"street source instance")
        require((r["x"],r["z"])==p.anchor,"street horizontal anchor")
        accepted[ident]=r
    require(len(accepted)==manifest["admittedProps"] and reviewed==manifest["reviewedPoses"] and reviewed+manifest["admittedPoses"]==len(poses),"street admission counts")
    require(sum(len(r["sourcePoseIDs"]) for r in accepted.values())==manifest["admittedPoses"],"street pose admission total")
    original=original_support(world,radius)
    revised,_=revised_support(root)
    for i,r in accepted.items():
        p=by_id[i]
        allowed={"road-surface"} if p.plate else {"sidewalk","park-paving","park-lawn"}
        support=match_support(original,revised,p.base_shape(),p.anchor,allowed,p.plate)
        for source,target in (("offset","offsetY"),("sourceTop","sourceTop"),("targetMin","targetMin"),("targetMax","targetMax"),("error","supportError")):
            require(abs(support[source]-r[target])<=1e-8,"street support receipt")
        if p.plate:
            plane=r["plane"]
            expected=vars(support["plane"])
            require(r["obstacle"] is None and isinstance(plane,dict) and set(plane)==set(expected)
                    and all(math.isfinite(plane[k]) and abs(plane[k]-expected[k])<=1e-8 for k in expected),"street plate collision policy")
        else:
            require(r["plane"] is None and len(r["obstacle"])==7,"street upright collision policy")
    seen=set()
    all_instances={}
    all_solids={}
    totals=Counter()
    for row in manifest["cells"]:
        x,z=row["x"],row["z"]
        require(-radius<=x<=radius and -radius<=z<=radius and (x,z) not in seen,"street cell identity")
        seen.add((x,z))
        instances,solids=inspect_cell(directory,row)
        for i,(kind,v) in instances.items():
            require(i in accepted and kind==accepted[i]["kind"],"street unadmitted geometry")
            all_instances.setdefault(i,[]).append(((x,z),v))
        for i,solid in solids.items():
            require(i in accepted and tuple(accepted[i]["obstacle"])==solid,"street obstacle receipt")
            if i in all_solids:
                require(all_solids[i]==solid,"street obstacle cross-cell identity")
            all_solids[i]=solid
        totals["triangles"]+=row["triangles"]
        totals["instances"]+=row["instances"]
        totals["solids"]+=row["solids"]
    require(len(seen)==(2*radius+1)**2 and set(all_instances)==set(accepted),"street cell/instance coverage")
    require(set(all_solids)=={i for i,r in accepted.items() if r["obstacle"] is not None},"street solid coverage")
    require(totals["triangles"]==manifest["triangles"] and totals["instances"]==manifest["instanceMemberships"] and totals["solids"]==manifest["solidMemberships"],"street aggregate totals")
    for i,r in accepted.items():
        actual=sorted([x,z,len(v)] for (x,z),v in all_instances[i])
        require(actual==sorted(r["cells"]),"street instance cell receipt")
        validate_geometry(by_id[i],r,all_instances[i])
    spawn=Point(*urban["spawn"])
    for s in all_solids.values():
        x,z,hx,hz,*_=s
        require(box(x-hx,z-hz,x+hx,z+hz).distance(spawn)>1.5,"street spawn clearance")
    print(json.dumps(dict(result="PASS",cells=len(seen),props=len(accepted),solids=len(all_solids),reviewedPoses=reviewed,totals=dict(totals))))

if __name__=="__main__":
    p=argparse.ArgumentParser()
    p.add_argument("root",type=Path)
    p.add_argument("world",type=Path)
    p.add_argument("--base",type=Path)
    a=p.parse_args()
    run(a.root,a.world,a.base)
