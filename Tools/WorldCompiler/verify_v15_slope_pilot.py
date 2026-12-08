"""Independent incremental delta and stepped pad verification."""
import argparse
from collections import Counter
import json
import math
from pathlib import Path

import numpy as np
from shapely.geometry import Polygon,box
from shapely.ops import unary_union

from v15_urban_sources import sha,read_json,EPS,DISTRICT
from v15_slope_grade import section_shapes,POLICY
from v15_urban_mesh import PAD_RGB
from verify_v15_urban_pilot import read_cell,run as verify_urban

def require(ok,label):
    if not ok:
        raise ValueError(label)

def run(base,result,prior_path,new_path):
    old=read_json(base/"Urban"/"urban.json")
    new=read_json(result/"Urban"/"urban.json")
    audit=read_json(new_path)
    prior=read_json(prior_path)
    delta=new["incrementalGrade"]
    require(delta["parentUrbanSHA256"]==sha((base/"Urban"/"urban.json").read_bytes()),"incremental parent")
    require(delta["priorAuditSHA256"]==sha(prior_path.read_bytes()) and delta["newAuditSHA256"]==sha(new_path.read_bytes()),"incremental audit binding")
    require(delta["policy"]==POLICY and audit["slopePolicy"]==POLICY,"incremental policy")
    require(not (result/"Street").exists(),"stale street overlay")
    for name in ("pilot.json","Ground","Elevation"):
        path=base/name
        files=[path] if path.is_file() else [p for p in path.rglob("*") if p.is_file()]
        for p in files:
            target=result/p.relative_to(base)
            require(target.is_file() and sha(p.read_bytes())==sha(target.read_bytes()),"immutable source file")
    prev={(r["x"],r["z"]):r for r in old["cells"]}
    next_rows={(r["x"],r["z"]):r for r in new["cells"]}
    require(set(prev)==set(next_rows) and len(prev)==25,"incremental cell map")
    rebuilt={(r["x"],r["z"]):r for r in delta["rebuilt"]}
    reused={(r["x"],r["z"]):r for r in delta["reused"]}
    require(not set(rebuilt).intersection(reused) and set(rebuilt)|set(reused)==set(prev),"incremental partition")
    require(len(rebuilt)==len(delta["rebuilt"]) and len(reused)==len(delta["reused"]),"duplicate delta")
    for key,r in reused.items():
        a,b=prev[key],next_rows[key]
        require(a==b and a["sha256"]==r["sha256"],"reused metadata mutation")
        require(sha((base/"Urban"/a["file"]).read_bytes())==sha((result/"Urban"/b["file"]).read_bytes()),"reused binary mutation")
    old_groups={i for r in old["cells"] for i in r["groupIDs"]}
    new_groups={i for r in new["cells"] for i in r["groupIDs"]}
    additions=new_groups-old_groups
    require(old_groups.issubset(new_groups) and len(additions)==delta["newDistrictGroups"]==audit["newDistrictGroups"],"incremental group coverage")
    require({i for r in rebuilt.values() for i in r["newGroups"]}==additions,"incremental changed groups")
    by_id={r["id"]:r for r in audit["records"]}
    sections={i:section_shapes(by_id[i]) for i in additions}
    total_expected=0
    total_seen=0
    for key,r in rebuilt.items():
        x,z=key
        previous=prev[key]
        row=next_rows[key]
        require(r["previousSHA256"]==previous["sha256"] and r["sha256"]==row["sha256"],"rebuilt cell receipt")
        require(set(r["newGroups"]).issubset(row["groupIDs"]),"rebuilt group membership")
        visual,_,_,_=read_cell(result/"Urban",row)
        local=visual.astype(np.float64)
        local[:,:,0]+=x*64
        local[:,:,2]+=z*64
        pad=local[(local[:,0,3]==PAD_RGB)&(np.max(local[:,:,1],axis=1)-np.min(local[:,:,1],axis=1)<1e-6)]
        tile=box(x*64,z*64,(x+1)*64,(z+1)*64)
        for i in r["newGroups"]:
            for level,shape in sections[i]:
                expected=shape.intersection(tile)
                if expected.area<=EPS:
                    continue
                total_expected+=expected.area
                pieces=[]
                for tri in pad:
                    if abs(tri[0,1]-level)>1e-5:
                        continue
                    p=Polygon(tri[:,[0,2]])
                    if p.is_valid and p.area>EPS and p.intersects(expected):
                        pieces.append(p.intersection(expected))
                union=unary_union(pieces)
                total_seen+=union.area
                require(expected.difference(union).area<=max(.02,expected.length*.0002),"missing horizontal step pad")
    require(abs(total_expected-total_seen)<=max(.1,total_expected*1e-5),"incremental pad coverage")
    # Reuse the prior independent full urban ABI check for combined contact
    # masks, cross-cell obstacle identities and manifest totals.
    verify_urban(result,new_path)
    print(json.dumps(dict(result="PASS",rebuiltCells=len(rebuilt),reusedCells=len(reused),
                         additionalGroups=len(additions),expectedPadArea=total_expected,verifiedPadArea=total_seen)))

if __name__=="__main__":
    p=argparse.ArgumentParser()
    for name in ("base","result","prior","new"):
        p.add_argument(name,type=Path)
    a=p.parse_args()
    run(a.base,a.result,a.prior,a.new)
