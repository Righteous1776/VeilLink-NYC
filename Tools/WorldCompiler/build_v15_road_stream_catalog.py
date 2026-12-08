"""Build a small scheduler catalog from immutable actual resource receipts.

No geometry is rebuilt. Native capacity comes from the C++ receipt log.
GPU values are page-aligned estimates, not measured Metal allocations;
staging is a conservative provisional per-resource 32 MiB allowance.
"""
import argparse
import json
from pathlib import Path
from v15_urban_sources import read_json,sha
MIB=1048576

def align(v):return ((v+4095)//4096)*4096

def gpu(row):
    return sum(sum(align(k) for k in (p["vertices"]*16,p["vertices"]*12,p["triangles"]*6,p["triangles"]*2)) for p in row["pages"])

def run(near,lod,audit,out):
    a=read_json(near/"indexed.json")
    b=read_json(lod/"Far/indexed.json")
    r=read_json(lod/"lod.json")
    s=read_json(audit/"residency.json")
    if r["nearIndexSHA256"]!=sha((near/"indexed.json").read_bytes()) or r["farIndexSHA256"]!=sha((lod/"Far/indexed.json").read_bytes()) or s["sourceIndexedSHA256"]!=r["nearIndexSHA256"]:
        raise ValueError("stream catalog identity")
    native={}
    for line in (audit/"native.txt").read_text().splitlines():
        if not line.startswith("CELL "):continue
        x,z,g,bins,cell,membership=map(int,line.split()[1:])
        if (x,z) in native or min(g,bins,cell,membership)<0:raise ValueError("native receipt")
        native[(x,z)]=g+bins+cell
    audits={(q["x"],q["z"]):q for q in s["cells"]}
    A={(q["x"],q["z"]):q for q in a["cells"] if q["status"]=="indexed-candidate"}
    B={(q["x"],q["z"]):q for q in b["cells"] if q["status"]=="indexed-candidate"}
    pairs={(q["x"],q["z"]):q for q in r["cells"] if q["status"]=="paired"}
    if set(A)!=set(native) or set(A)!=set(audits) or set(B)!=set(pairs) or not set(B)<=set(A):
        raise ValueError("stream catalog coverage")
    rows=[]
    for key,q in sorted(A.items()):
        x,z=key;v=audits[key]
        if gpu(q)!=v["gpuPageEstimate"] or native[key]>v["nativeVectorEstimate"] or v["uniqueContacts"]!=v["oldContacts"]:
            raise ValueError("stream budget receipt parity")
        for kind,limit,triangles in ((0,native[key]+65536,v["oldContacts"]),(1,gpu(q)+65536,q["triangles"])):
            rows.append(dict(x=x,z=z,kind=kind,finalLimit=limit,staging=32*MIB,triangles=triangles))
        if key in B:
            t=B[key]
            if t["triangles"]!=pairs[key]["farTriangles"] or q["triangles"]!=pairs[key]["nearTriangles"]:raise ValueError("stream LOD counts")
            rows.append(dict(x=x,z=z,kind=2,finalLimit=gpu(t)+65536,staging=32*MIB,triangles=t["triangles"]))
    result=dict(schema="nyc-v15-road-stream-catalog.v1",status="diagnostic-only",nearCells=len(A),farCells=len(B),rows=rows,
                sourceNearSHA256=r["nearIndexSHA256"],sourceFarSHA256=r["farIndexSHA256"],
                sourceNativeAuditSHA256=sha((audit/"native.txt").read_bytes()),
                limitations=["GPU estimates, not device allocations","staging allowance provisional","road resources only"])
    out.parent.mkdir(parents=True,exist_ok=True);out.write_text(json.dumps(result,separators=(",",":")))
    print(json.dumps({k:v for k,v in result.items() if k!="rows"}))
if __name__=="__main__":
    p=argparse.ArgumentParser()
    for n in ("near","lod","audit","out"):p.add_argument(n,type=Path)
    a=p.parse_args();run(a.near,a.lod,a.audit,a.out)
