"""Audit actual indexed road residency before selecting a Metal fixture.

Never weld near-equal contact faces. Only remove identical ordered 36-byte
records; cyclic permutations are intentionally retained because floating
point barycentric evaluation can differ. Existing resource bytes remain
immutable. The CPU transient model is an engineering allowance, not RSS.
"""
import argparse
import json
import math
from pathlib import Path
import numpy as np
from v15_urban_sources import read_json,read_bytes,sha
from verify_v15_curve_roads import pages,require
MIB=1024*1024
BUDGET=128*MIB
STAGING=32*MIB
GPU_ALIGNMENT=4096

def aligned(n):
    return (n+GPU_ALIGNMENT-1)//GPU_ALIGNMENT*GPU_ALIGNMENT

def exact_contact(data):
    a=np.ascontiguousarray(data,dtype="<f4").reshape(-1,9)
    if not len(a) or not np.isfinite(a).all():raise ValueError("contact extent")
    _,first=np.unique(a.view(np.dtype((np.void,36))).ravel(),return_index=True)
    return a[np.sort(first)].reshape(-1,3,3)

def bin_memberships(g,x,z):
    g=np.asarray(g,dtype=np.float64)
    low=np.floor((g[:,:,[0,2]].min(axis=1)-[x*64,z*64]-.001)/8).astype(int).clip(0,7)
    high=np.floor((g[:,:,[0,2]].max(axis=1)-[x*64,z*64]+.001)/8).astype(int).clip(0,7)
    counts=np.zeros(64,dtype=np.int64)
    for j in range(8):
        for i in range(8):
            counts[j*8+i]=((low[:,0]<=i)&(high[:,0]>=i)&(low[:,1]<=j)&(high[:,1]>=j)).sum()
    if counts.max()>8192 or counts.sum()>1048576:raise ValueError("native bin capacity")
    return counts

def budget_rows(rows):
    by_cell={(r["x"],r["z"]):r for r in rows}
    plans=[]
    for x in range(-3,4):
        for z in range(-3,4):
            keys=[(x+i,z+j) for i in (-1,0,1) for j in (-1,0,1)]
            missing=[list(k) for k in keys if k not in by_cell]
            if missing:
                plans.append(dict(x=x,z=z,status="missing-geometry",missing=missing));continue
            resident=sum(by_cell[k]["residentUpperEstimate"] for k in keys)
            peak=resident+STAGING
            plans.append(dict(x=x,z=z,status="within-estimate" if peak<=BUDGET else "over-estimate",
                              residentEstimate=resident,peakEstimate=peak))
    return plans

def run(original,indexed,out):
    a=read_json(original/"curve-roads.json");b=read_json(indexed/"indexed.json")
    require(a["schema"]=="nyc-v15-curve-roads.v1" and b["schema"]=="nyc-v15-indexed-curve-roads.v1","residency schema")
    require(b["sourceRoadSHA256"]==sha((original/"curve-roads.json").read_bytes()),"residency parent")
    table=read_json(original/"materials.json")
    require(sha((indexed/"materials.json").read_bytes())==b["materialTableSHA256"] and read_json(indexed/"materials.json")==table,"residency material")
    fam=np.array([t["family"] for t in table])
    indexed_rows={(r["x"],r["z"]):r for r in b["cells"]}
    out.mkdir(parents=True,exist_ok=False)
    contacts=out/"Contact";contacts.mkdir()
    rows=[]
    for r in a["cells"]:
        x,z=r["x"],r["z"];idx=indexed_rows[(x,z)]
        if r["status"]=="review":
            require(idx["status"]=="review","residency review parity");continue
        require(idx["status"]=="indexed-candidate" and idx["triangles"]==r["triangles"],"residency geometry parity")
        g,m,_=pages(original,r,table)
        old=np.ascontiguousarray(g[fam[m]!="curb"],dtype="<f4")
        unique=exact_contact(old)
        require(len(old)==r["contactTriangles"] and 0<len(unique)<=len(old),"residency contact count")
        raw=unique.tobytes()
        (contacts/f"{x}_{z}.tri").write_bytes(raw)
        counts=bin_memberships(unique,x,z)
        # Vector growth upper estimate for the tested libc++/libstdc++
        # allocation pattern. Actual native receipt is checked separately.
        caps=[0 if k==0 else 1<<(int(k)-1).bit_length() for k in counts]
        native=len(unique)*36+sum(caps)*4+4096
        gpu=0
        for p in idx["pages"]:
            raw_page=read_bytes(indexed/p["file"],p["bytes"],p["sha256"],2*MIB)
            require(len(raw_page)==32+p["vertices"]*28+p["triangles"]*8,"residency page size")
            # Four independently allocated GPU buffers. No long-lived CPU
            # copies after successful synchronous native install/upload.
            gpu+=sum(aligned(n) for n in (p["vertices"]*16,p["vertices"]*12,p["triangles"]*6,p["triangles"]*2))
        rows.append(dict(x=x,z=z,triangles=r["triangles"],oldContacts=len(old),uniqueContacts=len(unique),
                         contactSHA256=sha(raw),contactBytes=len(raw),gpuPageEstimate=gpu,
                         nativeVectorEstimate=native,binMemberships=int(counts.sum()),
                         residentUpperEstimate=gpu+native+65536))
    require(len(rows)==a["admittedCells"],"residency cell coverage")
    halos=budget_rows(rows)
    complete=[r for r in halos if r["status"]!="missing-geometry"]
    feasible=sorted((r for r in complete if r["status"]=="within-estimate"),key=lambda r:r["peakEstimate"])
    # GPU fixture uses the smallest actual single cell, independent of
    # whether a full halo fits. This is an isolated drawing test, not play.
    sample=min(rows,key=lambda r:r["residentUpperEstimate"])
    result=dict(schema="nyc-v15-road-residency-audit.v1",status="diagnostic-only",
                sourceRoadSHA256=sha((original/"curve-roads.json").read_bytes()),
                sourceIndexedSHA256=sha((indexed/"indexed.json").read_bytes()),cells=rows,halos=halos,
                budget=BUDGET,stagingAllowance=STAGING,oldContacts=sum(r["oldContacts"] for r in rows),
                uniqueContacts=sum(r["uniqueContacts"] for r in rows),completeGeometryHalos=len(complete),
                estimatedBudgetHalos=len(feasible),minimumCompletePeak=min((r["peakEstimate"] for r in complete),default=None),
                metalFixture=[sample["x"],sample["z"]],bestHalo=feasible[0] if feasible else None,
                limitations=["resource ownership estimate, not process RSS or GPU performance",
                    "CPU staging allowance is provisional and not a measured upper bound",
                    "no buildings, actors, trees, other city assets or in-flight retirement accounted"])
    (out/"residency.json").write_text(json.dumps(result,separators=(",",":")))
    print(json.dumps({k:v for k,v in result.items() if k not in ("cells","halos")}))
if __name__=="__main__":
    p=argparse.ArgumentParser()
    for n in ("original","indexed","out"):p.add_argument(n,type=Path)
    a=p.parse_args();run(a.original,a.indexed,a.out)
