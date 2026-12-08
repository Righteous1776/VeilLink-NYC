"""Compact the admitted render pages with exact reconstruction receipts."""
import argparse
import json
import os
import tempfile
from pathlib import Path
from v15_urban_sources import read_json,read_bytes,sha
from v15_indexed_road_pages import encode,decode

def run(root,out):
    original=read_json(root/"curve-roads.json")
    if original["schema"]!="nyc-v15-curve-roads.v1" or original["status"]!="candidate-not-active":
        raise ValueError("indexed road parent")
    table=(root/"materials.json").read_bytes()
    if out.exists():raise ValueError("indexed output exists")
    out.parent.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out.parent) as td:
        stage=Path(td)/"Indexed";stage.mkdir()
        (stage/"materials.json").write_bytes(table)
        rows=[];seen=set();old_bytes=new_bytes=vertices=triangles=page_count=0
        for r in original["cells"]:
            x,z=r["x"],r["z"]
            if (x,z) in seen or not -4<=x<=4 or not -4<=z<=4:raise ValueError("indexed cell")
            seen.add((x,z))
            if r["status"]=="review":
                rows.append(dict(x=x,z=z,status="review",reason=r["reason"]));continue
            if r["status"]!="classified-candidate":raise ValueError("indexed admission")
            pages=[];cursor=0
            for i,p in enumerate(r["pages"]):
                n=p["triangles"];stem=f"{x}_{z}_p{i}"
                if p["page"]!=i or p["stem"]!=stem or p["firstTriangle"]!=cursor or not 0<n<=16000:
                    raise ValueError("indexed source page")
                g=read_bytes(root/(stem+".metal"),n*48,p["geometrySHA256"])
                a=read_bytes(root/(stem+".uvn"),n*36,p["attributeSHA256"])
                m=read_bytes(root/(stem+".mat"),n*2,p["materialSHA256"])
                raw,k=encode(g,a,m,x,z,i)
                if decode(raw,x,z,i)!=(g,a,m,k):raise ValueError("indexed roundtrip")
                name=stem+".idx"
                (stage/name).write_bytes(raw)
                pages.append(dict(page=i,file=name,triangles=n,vertices=k,firstTriangle=cursor,
                                  bytes=len(raw),sha256=sha(raw),sourceGeometrySHA256=p["geometrySHA256"],
                                  sourceAttributeSHA256=p["attributeSHA256"],sourceMaterialSHA256=p["materialSHA256"]))
                old_bytes+=len(g)+len(a)+len(m);new_bytes+=len(raw);vertices+=k;page_count+=1;cursor+=n
            if cursor!=r["triangles"]:raise ValueError("indexed triangle coverage")
            triangles+=cursor
            rows.append(dict(x=x,z=z,status="indexed-candidate",triangles=cursor,sourceGeometrySHA256=r["geometrySHA256"],pages=pages))
        if len(seen)!=81 or triangles!=original["triangles"] or not new_bytes<old_bytes:
            raise ValueError("indexed aggregate")
        report=dict(schema="nyc-v15-indexed-curve-roads.v1",status="candidate-not-active",
                    sourceRoadSHA256=sha((root/"curve-roads.json").read_bytes()),materialTableSHA256=sha(table),
                    cells=rows,triangles=triangles,vertices=vertices,pages=page_count,
                    originalRenderBytes=old_bytes,indexedRenderBytes=new_bytes,reduction=1-new_bytes/old_bytes,
                    limitations=["render pages only; collision payload remains authoritative",
                                 "triangle count and draw order unchanged","Metal indexed renderer pending"])
        (stage/"indexed.json").write_text(json.dumps(report,separators=(",",":")))
        os.rename(stage,out)
    print(json.dumps({k:v for k,v in report.items() if k!="cells"}))
if __name__=="__main__":
    p=argparse.ArgumentParser()
    p.add_argument("root",type=Path);p.add_argument("out",type=Path)
    a=p.parse_args();run(a.root,a.out)
