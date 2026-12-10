#!/usr/bin/env python3
"""Measure the actual staged city-life assets, without inventing interiors."""
import hashlib
import importlib.util
import json
import math
import struct
import sys
from pathlib import Path

spec=importlib.util.spec_from_file_location("care_navigation",Path(__file__).with_name("analyze-v15-care-navigation.py"))
nav=importlib.util.module_from_spec(spec)
spec.loader.exec_module(nav)
IDS=("basketball-court","roadside-diner")
def check(ok,message):
    if not ok:
        raise ValueError(message)
def read_geometry(root,row):
    raw=(root/row["path"]).read_bytes()
    check(len(raw)==row["bytes"]==row["vertices"]*32 and len(raw)%96==0,"geometry extent")
    check(hashlib.sha256(raw).hexdigest()==row["sha256"],"geometry digest")
    return raw
def measure(root,row):
    raw=read_geometry(root,row)
    low=row["min"];high=row["max"]
    check(all(math.isfinite(x) for x in low+high),"bounds finite")
    # All floor candidates retain the original horizontal coordinate system.
    # Normalize only the global ground height, to handle court foundations.
    # The reported offset must also be used by any eventual scene renderer.
    base=low[1]
    nav.STEP=0.25
    width=math.ceil((high[0]-math.floor(low[0]/nav.STEP)*nav.STEP)/nav.STEP)
    height=math.ceil((high[2]-math.floor(low[2]/nav.STEP)*nav.STEP)/nav.STEP)
    if width>160 or height>160 or width*height>16000:
        nav.STEP=0.5
    grid=nav.Grid(low,high)
    floor_area=0.0
    node_bounds={}
    for part in row["parts"]:
        lo=[math.inf]*3;hi=[-math.inf]*3
        for v in range(part["first"],part["first"]+part["count"]):
            p=struct.unpack_from("<3f",raw,v*32)
            for k in range(3):
                lo[k]=min(lo[k],p[k]);hi[k]=max(hi[k],p[k])
        name=part.get("node","")
        key=name or "unnamed"
        if key in node_bounds:
            before=node_bounds[key]
            lo=[min(a,b) for a,b in zip(before["min"],lo)]
            hi=[max(a,b) for a,b in zip(before["max"],hi)]
        node_bounds[key]={"min":lo,"max":hi}
    for offset in range(0,len(raw),96):
        p=[struct.unpack_from("<3f",raw,offset+k*32) for k in range(3)]
        check(all(math.isfinite(v) for q in p for v in q),"triangle finite")
        q=[(a,b-base,c) for a,b,c in p]
        if max(abs(x[1]) for x in q)<=0.10:
            floor_area+=abs(nav.orient((q[0][0],q[0][2]),(q[1][0],q[1][2]),(q[2][0],q[2][2])))/2
        grid.add_triangle(q)
    walkable=grid.walkable()
    groups=grid.components(walkable)
    largest=set(groups[0]) if groups else set()
    # No arbitrary real-world doorway: choose two demonstrably connected
    # grid samples for subsequent visual placement and collision review.
    anchors=[]
    if largest:
        first=min(largest,key=lambda i:(grid.center(i)[1],abs(grid.center(i)[0]),i))
        second=max(largest,key=lambda i:(math.dist(grid.center(i),grid.center(first)),-i))
        anchors=[list(grid.center(first)),list(grid.center(second))]
    rows=grid.rows(largest)
    check(sum(x.count("1") for x in rows)==len(largest),"row parity")
    return {"id":row["id"],"sourceSHA256":row["sourceSHA256"],"geometrySHA256":row["sha256"],
            "triangles":row["vertices"]//3,"bounds":[low,high],"groundOffset":base,
            "origin":[grid.x,grid.z],"step":nav.STEP,"width":grid.w,"height":grid.h,
            "radius":nav.RADIUS,"floorArea":floor_area,"supportCells":len(grid.support),
            "obstacleCells":len(grid.blocked),"walkableCells":len(walkable),
            "components":[len(g) for g in groups],"anchors":anchors,"rows":rows,
            "nodes":node_bounds,"renderBudgetCompatible":row["vertices"]//3<=32768,
            "runtimeIntegrated":False}
def run(root):
    nav.self_test()
    m=json.loads((root/"PROPS.json").read_text())
    check(m["schema"]==1,"source schema")
    lookup={row["id"]:row for row in m["rows"]}
    check(set(lookup)==set(IDS),"civic source membership")
    records=[measure(root,lookup[name]) for name in IDS]
    (root/"CIVIC_GEOMETRY.json").write_text(json.dumps({"schema":1,"records":records},indent=2)+"\n")
    for row in records:
        print("V15_CIVIC_GEOMETRY",row["id"],"triangles",row["triangles"],
              "bounds",row["bounds"],"walkable",row["walkableCells"],
              "components",row["components"],"anchors",row["anchors"],flush=True)
if __name__=="__main__":
    run(Path(sys.argv[1]))
