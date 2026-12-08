"""Reuse verified near/far indexed pages for one actual GPU LOD fixture."""
import argparse
import json
from pathlib import Path
from v15_urban_sources import read_json,read_bytes,sha

def run(near,near_index,lod,out):
    r=read_json(lod/"lod.json")
    far=lod/"Far"
    for path,key in ((near/"curve-roads.json","nearParentSHA256"),(near_index/"indexed.json","nearIndexSHA256"),
                     (far/"curve-roads.json","farParentSHA256"),(far/"indexed.json","farIndexSHA256")):
        if sha(path.read_bytes())!=r[key]:raise ValueError("LOD fixture identity")
    a=read_json(near_index/"indexed.json");b=read_json(far/"indexed.json")
    A={(v["x"],v["z"]):v for v in a["cells"]};B={(v["x"],v["z"]):v for v in b["cells"]}
    pairs=[p for p in r["cells"] if p["status"]=="paired"]
    if not pairs:raise ValueError("no LOD fixture")
    selected=max(pairs,key=lambda p:p["nearTriangles"]-p["farTriangles"])
    key=selected["x"],selected["z"]
    out.mkdir(parents=True,exist_ok=False)
    (out/"lod.json").write_bytes((lod/"lod.json").read_bytes())
    for directory,original,index,row in ((out/"Near",near,near_index,A[key]),(out/"Far",far,far,B[key])):
        directory.mkdir()
        for name in ("curve-roads.json",):
            (directory/name).write_bytes((original/name).read_bytes())
        for name in ("indexed.json","materials.json"):
            (directory/name).write_bytes((index/name).read_bytes())
        for page in row["pages"]:
            raw=read_bytes(index/page["file"],page["bytes"],page["sha256"],2*1024*1024)
            (directory/page["file"]).write_bytes(raw)
    fixture=dict(x=key[0],z=key[1],triangles=selected["nearTriangles"],farTriangles=selected["farTriangles"])
    (out/"Near"/"fixture.json").write_text(json.dumps(fixture,separators=(",",":")))
    print(json.dumps(fixture|dict(reduction=selected["reduction"])))
if __name__=="__main__":
    p=argparse.ArgumentParser()
    for n in ("near","near_index","lod","out"):p.add_argument(n,type=Path)
    a=p.parse_args();run(a.near,a.near_index,a.lod,a.out)
