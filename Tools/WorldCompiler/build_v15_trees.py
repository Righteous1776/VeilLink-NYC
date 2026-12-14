"""Create a source-authenticated vegetation candidate for the 81-cell city.
The shared original meshes and texture atlas are not regenerated."""
import argparse
from collections import Counter,defaultdict
import json
import math
import os
from pathlib import Path
import shutil
import tempfile
import numpy as np
from shapely.geometry import box
from v15_urban_sources import read_json,read_bytes,sha,load_masses,protected_landmarks,lane_hazards,Spatial,finite
from v15_street_assets import pilot_radius,district_shape,original_support,revised_support,occupancy
from v15_tree_support import Tree,select
from verify_v15_street_pilot import inspect_cell

def load_sources(world,district):
    i=read_json(world/"trees.index.json")
    street=read_json(world/"world-street.index.json")
    if i["schema"]!="nyc-native-trees.v1" or len(i["types"])!=15 or len(i["mips"])!=11 or not 0<i["count"]<=100000:
        raise ValueError("tree schema")
    sites_raw=(world/"world-tree-sites.json").read_bytes()
    if sha(sites_raw)!=i["sourceSitesSHA256"] or sha(sites_raw)!=street["treeSitesSHA256"]:
        raise ValueError("tree site identity")
    for name,digest in i["provenance"].items():
        if name not in ("trees.js","tsl-materials.js","street-details.js","city-grid.js") or sha((Path("Engine/Scene/js")/name).read_bytes())!=digest:
            raise ValueError("tree source script identity")
    if len(i["provenance"])!=4:
        raise ValueError("tree source script coverage")
    def data(name,limit):
        r=i["files"][name]
        return read_bytes(world/name,r["bytes"],r["sha256"],limit)
    mesh=data("trees-mesh.bin",64*1024*1024)
    atlas=data("trees-atlas.bin",8*1024*1024)
    poses_raw=data("trees-placements.json",64*1024*1024)
    sites=json.loads(sites_raw)
    poses=json.loads(poses_raw)
    if len(sites)!=len(poses) or len(sites)!=i["count"] or len(sites)!=street["treeSites"]:
        raise ValueError("tree source count")
    types=[]
    at=0
    for t in i["types"]:
        n=t["vertices"]
        if t["offset"]!=at or not 0<n<1000000 or n%3 or at+n*48>len(mesh):
            raise ValueError("tree mesh span")
        p=np.frombuffer(mesh,dtype="<f4",count=n*12,offset=at).reshape(n,12)
        if not np.isfinite(p).all() or np.max(np.abs(p[:,:3]))>100:
            raise ValueError("tree mesh finite")
        types.append(p.astype(np.float64))
        at+=n*48
    if at!=len(mesh):
        raise ValueError("tree mesh coverage")
    at=0
    for k,m in enumerate(i["mips"]):
        w=1024>>k
        if m!={"width":w,"offset":at,"bytes":w*w*4}:
            raise ValueError("tree atlas span")
        at+=m["bytes"]
    if at!=len(atlas):
        raise ValueError("tree atlas coverage")
    lo_x,lo_z,hi_x,hi_z=district.bounds
    selected=[]
    for ident,(s,p) in enumerate(zip(sites,poses)):
        if not finite([s["x"],s["z"],s.get("y",0)],1000000):
            raise ValueError("tree site coordinate")
        x,z=s["x"],s["z"]
        if not lo_x<=x<hi_x or not lo_z<=z<hi_z:
            continue
        if len(p["matrix"])!=16 or len(p["center"])!=3 or len(p["tint"])!=4 or len(p["types"])!=3 or not finite(p["matrix"]+p["center"]+p["tint"]):
            raise ValueError("tree placement")
        if p["tier"] not in (0,1,2) or any(not isinstance(t,int) or not 0<=t<15 for t in p["types"]):
            raise ValueError("tree LOD")
        m=np.asarray(p["matrix"],dtype=np.float64).reshape(4,4,order="F")
        if not np.array_equal(m[3],[0,0,0,1]) or abs(np.linalg.det(m[:3,:3]))<1e-8 or np.max(np.abs(m[:3,:3]))>20:
            raise ValueError("tree affine")
        if max(abs(m[0,3]-x),abs(m[2,3]-z),abs(m[1,3]-s.get("y",0)))>.002:
            raise ValueError("tree site/pose mismatch")
        selected.append(Tree(ident,s,p,m,types[p["types"][0]]))
    return i,mesh,atlas,selected

def street_solids(base):
    i=read_json(base/"Street"/"street.json")
    seen={}
    for row in i["cells"]:
        _,solids=inspect_cell(base/"Street",row)
        for ident,b in solids.items():
            if ident in seen and seen[ident]!=b:
                raise ValueError("street solid identity")
            seen[ident]=b
    return Spatial((i,box(b[0]-b[2],b[1]-b[3],b[0]+b[2],b[1]+b[3])) for i,b in seen.items())

def admissions(base,world,trees):
    radius=pilot_radius(base)
    district=district_shape(radius)
    a=original_support(world,radius)
    b,urban=revised_support(base)
    masses,roads,_=load_masses(world)
    landmarks,landmark_sha=protected_landmarks(world)
    lanes,lane_sha=lane_hazards(world)
    blocked=occupancy(masses,landmarks,district)
    street=street_solids(base)
    prior=[]
    records=[]
    for tree in trees:
        try:
            r,shape=select(tree,a,b,blocked,lanes,roads,street,prior,district,urban["spawn"])
        except ValueError as e:
            records.append(dict(id=tree.id,status="review",reason=str(e)))
            continue
        prior.append(shape)
        records.append(dict(r,status="admitted"))
    return records,dict(landmarkSHA256=landmark_sha,laneSHA256=lane_sha)

def run(base,world,out):
    i,mesh,atlas,trees=load_sources(world,district_shape(pilot_radius(base)))
    records,provenance=admissions(base,world,trees)
    accepted=[r for r in records if r["status"]=="admitted"]
    if not accepted or len(records)!=len(trees):
        raise ValueError("tree admission coverage")
    radius=pilot_radius(base)
    cells={(x,z):dict(poses=[],solids=[]) for x in range(-radius,radius+1) for z in range(-radius,radius+1)}
    # Each pose belongs to its anchor cell. The original instancing renderer
    # may select it using a wider view bound; root collision spans all cells.
    for r in accepted:
        key=math.floor(r["x"]/64),math.floor(r["z"]/64)
        cells[key]["poses"].append(r["id"])
        x,z,hx,hz,*_=r["solid"]
        for a,b in cells:
            if box(x-hx,z-hz,x+hx,z+hz).intersects(box(a*64,b*64,(a+1)*64,(b+1)*64)):
                cells[(a,b)]["solids"].append(r["id"])
    if out.exists():
        raise ValueError("tree output exists")
    out.parent.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out.parent) as td:
        stage=Path(td)/"Trees"
        stage.mkdir()
        (stage/"trees-mesh.bin").write_bytes(mesh)
        (stage/"trees-atlas.bin").write_bytes(atlas)
        raw=json.dumps(records,separators=(",",":"),allow_nan=False).encode()
        (stage/"admission.json").write_bytes(raw)
        rows=[dict(x=x,z=z,**c) for (x,z),c in sorted(cells.items())]
        manifest=dict(schema="nyc-v15-tree-candidate.v1",status="candidate-not-active",
                      urbanSHA256=sha((base/"Urban"/"urban.json").read_bytes()),
                      streetSHA256=sha((base/"Street"/"street.json").read_bytes()),
                      sourceTreeIndexSHA256=sha((world/"trees.index.json").read_bytes()),
                      sourceSitesSHA256=i["sourceSitesSHA256"],
                      sourceFiles=i["files"],sourceProvenance=provenance,
                      types=i["types"],mips=i["mips"],selected=len(trees),admitted=len(accepted),
                      reviewed=len(trees)-len(accepted),
                      reviewReasons=dict(Counter(r["reason"] for r in records if r["status"]=="review")),
                      admissionBytes=len(raw),admissionSHA256=sha(raw),
                      solidMemberships=sum(len(r["solids"]) for r in rows),cells=rows,
                      limitations=["source tree root support only","canopy intersection and lighting not visually accepted",
                                   "original tree mesh and atlas retained byte-for-byte","no renderer or production activation"])
        (stage/"trees.json").write_text(json.dumps(manifest,separators=(",",":")))
        os.rename(stage,out)
    print(json.dumps({k:v for k,v in manifest.items() if k not in ("cells","types","mips","sourceFiles")}))

if __name__=="__main__":
    p=argparse.ArgumentParser()
    for name in ("base","world","output"):
        p.add_argument(name,type=Path)
    a=p.parse_args()
    run(a.base,a.world,a.output)
