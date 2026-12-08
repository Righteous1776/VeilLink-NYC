"""Select two feasible real nine-cell road halos for native/Metal ownership testing.

Copy authenticated indexed pages and exact original non-curb contact bytes.
No source geometry is rebuilt. The limited fixture is not a playable city.
"""
import argparse
import itertools
import json
from pathlib import Path
import numpy as np
from v15_urban_sources import read_json,read_bytes,sha
from verify_v15_curve_roads import pages,require

BUDGET=128*1024*1024

def run(near,index,lod,audit,catalog,out):
    c=read_json(catalog/"catalog.json")
    a=read_json(audit/"residency.json")
    ni=read_json(index/"indexed.json")
    fi=read_json(lod/"Far/indexed.json")
    require(c["schema"]=="nyc-v15-road-stream-catalog.v1" and c["status"]=="diagnostic-only","stream catalog")
    require(c["sourceNearSHA256"]==sha((index/"indexed.json").read_bytes()) and c["sourceFarSHA256"]==sha((lod/"Far/indexed.json").read_bytes()) and c["sourceNativeAuditSHA256"]==sha((audit/"native.txt").read_bytes()),"stream identity")
    require(ni["sourceRoadSHA256"]==sha((near/"curve-roads.json").read_bytes()),"stream road parent")
    specs={(r["x"],r["z"],r["kind"]):r for r in c["rows"]}
    feasible=[]
    for x,z in itertools.product(range(-3,4),repeat=2):
        halo={(x+i,z+j) for i,j in itertools.product((-1,0,1),repeat=2)}
        keys={(a,b,k) for a,b in halo for k in (0,1)}
        if not keys<=specs.keys():continue
        resident=sum(specs[k]["finalLimit"] for k in keys)
        staging=max(specs[k]["staging"] for k in keys)
        if resident+staging<=BUDGET:feasible.append(((x,z),halo,resident+staging))
    require(len(feasible)>=2,"stream two feasible halos")
    p,q=min(itertools.combinations(feasible,2),key=lambda pair:(len(pair[0][1]|pair[1][1]),max(pair[0][2],pair[1][2]),pair[0][0],pair[1][0]))
    selected=p[1]|q[1]
    rows=[v for v in c["rows"] if (v["x"],v["z"]) in selected]
    table=read_json(near/"materials.json")
    families=np.array([r["family"] for r in table])
    parent={(r["x"],r["z"]):r for r in read_json(near/"curve-roads.json")["cells"]}
    auditrows={(r["x"],r["z"]):r for r in a["cells"]}
    out.mkdir(parents=True,exist_ok=False)
    for root,source,manifest,name in ((index,near,ni,"Near"),(lod/"Far",lod/"Far",fi,"Far")):
        d=out/name;d.mkdir()
        for n in ("indexed.json","materials.json"):(d/n).write_bytes((root/n).read_bytes())
        (d/"curve-roads.json").write_bytes((source/"curve-roads.json").read_bytes())
        for r in manifest["cells"]:
            if (r["x"],r["z"]) not in selected or r["status"]!="indexed-candidate":continue
            for page in r["pages"]:
                raw=read_bytes(root/page["file"],page["bytes"],page["sha256"],2*1024*1024)
                (d/page["file"]).write_bytes(raw)
    contact=out/"Contact";contact.mkdir()
    contact_rows=[]
    for x,z in sorted(selected):
        r=parent[(x,z)]
        g,m,_=pages(near,r,table)
        raw=g[families[m]!="curb"].astype("<f4").tobytes()
        receipt=auditrows[(x,z)]
        require(len(raw)==receipt["contactBytes"] and sha(raw)==receipt["contactSHA256"],"stream contact identity")
        name=f"{x}_{z}.tri"
        (contact/name).write_bytes(raw)
        contact_rows.append(dict(x=x,z=z,file=name,bytes=len(raw),sha256=sha(raw),triangles=len(raw)//36))
    (out/"catalog.json").write_bytes((catalog/"catalog.json").read_bytes())
    result=dict(schema="nyc-v15-road-stream-fixture.v1",status="diagnostic-only",
                sourceCatalogSHA256=sha((catalog/"catalog.json").read_bytes()),
                centers=[dict(x=t[0][0],z=t[0][1],peakEstimate=t[2]) for t in (p,q)],
                rows=rows,contacts=contact_rows,selectedCells=len(selected),overlapCells=len(p[1]&q[1]))
    (out/"fixture.json").write_text(json.dumps(result,separators=(",",":")))
    print(json.dumps({k:v for k,v in result.items() if k not in ("rows","contacts")}))
if __name__=="__main__":
    p=argparse.ArgumentParser()
    for n in ("near","index","lod","audit","catalog","out"):p.add_argument(n,type=Path)
    a=p.parse_args();run(a.near,a.index,a.lod,a.audit,a.catalog,a.out)
