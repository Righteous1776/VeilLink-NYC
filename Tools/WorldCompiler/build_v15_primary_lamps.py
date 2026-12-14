"""Bind only original pedestrian point lights to admitted final lamp meshes.

The source generator exports a post and globe at the same XZ as a point
light. Retain the original color/range/intensity and transfer only the
vertical offset already certified by the frozen surface alignment.
"""
import argparse
from collections import Counter,defaultdict
import json
import math
import os
from pathlib import Path
import tempfile

from build_v15_primary_street_mesh import authenticated_alignment,ALIGNMENT_SHA,require
from build_v15_primary_ownership import COMPLETE_SHA,DOMAIN
from align_v15_primary_street import OWNERSHIP_SHA,FROZEN_SHA
from v15_urban_sources import read_bytes,sha,f32
from shapely.geometry import Point

SCHEMA="nyc-v15-primary-lamps.v1"
TOLERANCE=.0001
STREET_MESH_SHA="a3a56fb91dda28e426fc8dfababda95cb504de6713c46a6d1173619913fc9036"

def is_pedestrian(s):
    return (s.get("spot") is False and s.get("store") is not True and
            s["y"]==4.02 and s["color"]==0xffe0aa and
            (s["intensity"],s["range"]) in ((30,14.5),(28,14.0)) and
            s["tx"]==s["x"] and s["tz"]==s["z"])

def validate_source(s):
    require(all(isinstance(s[k],(int,float)) and math.isfinite(s[k])
                for k in ("x","y","z","tx","tz","intensity","range")),"lamp finite")
    require(max(abs(s[k]) for k in ("x","z","tx","tz"))<=1e6 and
            0<s["y"]<=100 and 0<s["range"]<=50 and 0<s["intensity"]<=1000 and
            isinstance(s["color"],int) and 0<=s["color"]<=0xffffff and
            isinstance(s["spot"],bool),"lamp source fields")

def bucket(x,z):
    return math.floor(x),math.floor(z)

def source_index(sites,domain=DOMAIN):
    buckets=defaultdict(list)
    for i,s in enumerate(sites):
        validate_source(s)
        if is_pedestrian(s) and domain.covers(Point(s["x"],s["z"])):
            buckets[bucket(s["x"],s["z"])].append((i,s))
    return buckets

def matches(record,buckets):
    x,z=record["x"],record["z"]
    a,b=bucket(x,z)
    return [(i,s) for dx in (-1,0,1) for dz in (-1,0,1)
            for i,s in buckets.get((a+dx,b+dz),[])
            if abs(x-s["x"])<=TOLERANCE and abs(z-s["z"])<=TOLERANCE]

def replay(record,ident,s):
    require(record["status"]=="admitted" and record["kind"]=="lamp" and
            len(record["edits"])==2 and record["plane"] is None and
            is_pedestrian(s),"lamp geometry admission")
    x,z=record["x"],record["z"]
    require(abs(x-s["x"])<=TOLERANCE and abs(z-s["z"])<=TOLERANCE,
            "lamp horizontal identity")
    offset=record["offsetY"]
    require(math.isfinite(offset) and abs(offset)<1000,"lamp vertical offset")
    for e in record["edits"]:
        require(len(e["matrix"])==16 and
                abs(e["matrix"][12]-x)<=TOLERANCE and abs(e["matrix"][14]-z)<=TOLERANCE and
                abs(e["matrix"][13]-(.18+offset))<=.0002,
                "lamp source mesh transform")
    y=f32(s["y"]+offset)
    require(math.isfinite(y) and abs(y)<10000 and
            3.5<=y-record["edits"][0]["matrix"][13]<=4.2,"lamp globe height")
    return dict(id=ident,propID=record["id"],x=f32(s["x"]),y=y,z=f32(s["z"]),
                originalY=s["y"],offsetY=offset,color=s["color"],
                intensity=s["intensity"],range=s["range"],
                cell=[math.floor(x/64),math.floor(z/64)])

def compile_sites(records,sites,*,domain=DOMAIN,expected=253):
    buckets=source_index(sites,domain)
    admitted=[r for r in records if r["status"]=="admitted" and r["kind"]=="lamp"]
    require(expected is None or len(admitted)==expected,"lamp parent geometry count")
    candidates={r["id"]:matches(r,buckets) for r in admitted}
    counts=Counter(i for m in candidates.values() for i,s in m)
    output=[];held=[]
    for r in admitted:
        m=candidates[r["id"]]
        if len(m)!=1 or counts[m[0][0]]!=1:
            held.append(dict(propID=r["id"],reason="unmatched or ambiguous original point light"))
            continue
        i,s=m[0]
        output.append(replay(r,i,s))
    require(output and len(output)+len(held)==len(admitted) and
            len({s["id"] for s in output})==len(output),"lamp identity partition")
    return sorted(output,key=lambda s:s["id"]),held

def run(world,alignment,output):
    m,records=authenticated_alignment(alignment)
    source=json.loads((world/"world-street.index.json").read_bytes())
    file=world/"world-lamps.json"
    require(100<=source["lampSites"]<=100000,"lamp source count")
    raw=read_bytes(file,file.stat().st_size,source["lampSitesSHA256"],32*1024*1024)
    sites=json.loads(raw)
    require(len(sites)==source["lampSites"],"lamp source count parity")
    admitted,held=compile_sites(records,sites)
    result=dict(schema=SCHEMA,status="candidate-not-active",
                sourceAlignmentSHA256=ALIGNMENT_SHA,sourceCompleteSHA256=COMPLETE_SHA,
                sourceOwnershipSHA256=OWNERSHIP_SHA,sourceFrozenSHA256=FROZEN_SHA,
                sourceStreetMeshSHA256=STREET_MESH_SHA,
                sourceLampSHA256=sha(raw),sourceLampCount=len(sites),
                sourcePoseReceipt=m["poseReceipts"]["sha256"],
                admitted=len(admitted),reviewed=len(held),sites=admitted,held=held,
                limitations=["original pedestrian point lights only",
                             "unmatched models remain unlit; no guessed light locations",
                             "no cobra, storefront or subway lamp admission",
                             "requires native and HDR acceptance"])
    require(not output.exists(),"lamp output exists")
    output.parent.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=output.parent) as td:
        p=Path(td)/"PrimaryLamps";p.mkdir()
        data=json.dumps(result,separators=(",",":"),allow_nan=False).encode()
        (p/"lamps.json").write_bytes(data)
        (p/"lamps.sha256").write_text(sha(data)+"\n")
        os.rename(p,output)
    print(json.dumps({k:v for k,v in result.items() if k not in ("sites","held")}))
    print("V15 primary lamps SHA256 "+sha(data))

if __name__=="__main__":
    p=argparse.ArgumentParser()
    for name in ("world","alignment","output"):p.add_argument(name,type=Path)
    a=p.parse_args();run(a.world,a.alignment,a.output)
