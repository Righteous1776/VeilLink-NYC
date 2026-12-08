"""Independent admission replay, exact source identity and cell ownership."""
import argparse
from pathlib import Path
import json
import math
from shapely.geometry import box
from v15_urban_sources import sha,read_json,read_bytes
from v15_street_assets import district_shape,pilot_radius
from build_v15_trees import load_sources,admissions

def require(ok,label):
    if not ok:raise ValueError(label)

def run(base,world,root):
    radius=pilot_radius(base)
    i,mesh,atlas,trees=load_sources(world,district_shape(radius))
    j=read_json(root/"trees.json")
    require(j["schema"]=="nyc-v15-tree-candidate.v1" and j["status"]=="candidate-not-active","tree manifest")
    require(j["urbanSHA256"]==sha((base/"Urban"/"urban.json").read_bytes()) and j["streetSHA256"]==sha((base/"Street"/"street.json").read_bytes()),"tree parent")
    require(j["sourceTreeIndexSHA256"]==sha((world/"trees.index.json").read_bytes()) and j["sourceFiles"]==i["files"] and j["sourceSitesSHA256"]==i["sourceSitesSHA256"],"tree source index")
    require(j["types"]==i["types"] and j["mips"]==i["mips"],"tree original LOD atlas")
    require((root/"trees-mesh.bin").read_bytes()==mesh and (root/"trees-atlas.bin").read_bytes()==atlas,"tree original mesh and atlas")
    raw=read_bytes(root/"admission.json",j["admissionBytes"],j["admissionSHA256"],8*1024*1024)
    rows=json.loads(raw)
    expected,provenance=admissions(base,world,trees)
    require(len(rows)==len(expected)==j["selected"] and j["sourceProvenance"]==provenance,"tree replay coverage")
    source={t.id:t for t in trees}
    admitted={}
    for r,e in zip(rows,expected):
        require(r["id"]==e["id"] and r["status"]==e["status"],"tree replay")
        if r["status"]=="review":
            require(r["reason"]==e["reason"],"tree held receipt")
            continue
        require(r==e or (r["pose"]==e["pose"] and tuple(r["solid"])==e["solid"] and all(abs(r[k]-e[k])<=1e-8 for k in ("offsetY","sourceTop","targetMin","targetMax","rootArea"))),"tree support replay")
        original=source[r["id"]].pose
        p=r["pose"]
        require(p["matrix"][:13]==original["matrix"][:13] and p["matrix"][14:]==original["matrix"][14:],"tree horizontal transform")
        require(p["center"][0]==original["center"][0] and p["center"][2]==original["center"][2] and p["types"]==original["types"] and p["tint"]==original["tint"] and p["tier"]==original["tier"],"tree appearance identity")
        admitted[r["id"]]=r
    require(len(admitted)==j["admitted"] and len(rows)-len(admitted)==j["reviewed"],"tree counts")
    seen=set();poses=set();memberships=0
    for r in j["cells"]:
        x,z=r["x"],r["z"]
        require(-radius<=x<=radius and -radius<=z<=radius and (x,z) not in seen,"tree cell")
        seen.add((x,z))
        expected_poses=[k for k,v in admitted.items() if (math.floor(v["x"]/64),math.floor(v["z"]/64))==(x,z)]
        expected_solids=[]
        tile=box(x*64,z*64,(x+1)*64,(z+1)*64)
        for k,v in admitted.items():
            a,b,hx,hz,*_=v["solid"]
            if box(a-hx,b-hz,a+hx,b+hz).intersects(tile):
                expected_solids.append(k)
        require(r["poses"]==expected_poses and r["solids"]==expected_solids,"tree cell ownership")
        require(not poses.intersection(r["poses"]),"duplicate tree pose")
        poses.update(r["poses"]);memberships+=len(r["solids"])
    require(len(seen)==(2*radius+1)**2 and poses==set(admitted) and memberships==j["solidMemberships"],"tree total ownership")
    print(json.dumps(dict(result="PASS",cells=len(seen),trees=len(poses),solidMemberships=memberships,originalMeshBytes=len(mesh),originalAtlasBytes=len(atlas))))

if __name__=="__main__":
    p=argparse.ArgumentParser()
    for n in ("base","world","root"):p.add_argument(n,type=Path)
    a=p.parse_args();run(a.base,a.world,a.root)
