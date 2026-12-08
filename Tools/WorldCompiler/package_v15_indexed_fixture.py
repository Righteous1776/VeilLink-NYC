"""Package only the selected verified single-cell pages, not the whole city."""
import argparse
import json
from pathlib import Path
from v15_urban_sources import read_json,read_bytes,sha

def run(indexed,original,out):
    i=read_json(indexed/"indexed.json")
    raw=(original/"curve-roads.json").read_bytes()
    if i["sourceRoadSHA256"]!=sha(raw) or i["schema"]!="nyc-v15-indexed-curve-roads.v1":
        raise ValueError("fixture parent")
    candidates=[r for r in i["cells"] if r["status"]=="indexed-candidate"]
    row=min(candidates,key=lambda r:sum(p["bytes"] for p in r["pages"]))
    out.mkdir(parents=True,exist_ok=False)
    (out/"curve-roads.json").write_bytes(raw)
    (out/"indexed.json").write_bytes((indexed/"indexed.json").read_bytes())
    materials=(indexed/"materials.json").read_bytes()
    if sha(materials)!=i["materialTableSHA256"]:raise ValueError("fixture materials")
    (out/"materials.json").write_bytes(materials)
    total=0
    for p in row["pages"]:
        b=read_bytes(indexed/p["file"],p["bytes"],p["sha256"],2*1024*1024)
        (out/p["file"]).write_bytes(b);total+=len(b)
    fixture=dict(x=row["x"],z=row["z"],triangles=row["triangles"],pageBytes=total)
    (out/"fixture.json").write_text(json.dumps(fixture,separators=(",",":")))
    print(json.dumps(fixture))
if __name__=="__main__":
    p=argparse.ArgumentParser()
    for n in ("indexed","original","out"):p.add_argument(n,type=Path)
    a=p.parse_args();run(a.indexed,a.original,a.out)
