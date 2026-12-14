"""Exact compact visual encoding and residency comparison for 110 cells.

No topology, UV, color, primitive order or original contact changes.
Output is an independent candidate, not the legacy 81-cell runtime ABI
manifest and not a grant of world or slot authority.
"""
import argparse
from collections import Counter,deque
import hashlib
from itertools import product
import json
import os
from pathlib import Path
import tempfile

import numpy as np
from audit_v15_expanded_recovery import REVISION,HANDOFF_SHA,halo
from build_v15_primary_terrain_extension import read
from build_v15_primary_ownership import require
from build_v15_primary_inner_patch import rows
from analyze_v15_complete_stream_residency import ALIGNMENTS,KEY_ALLOWANCES,schedule_peak,estimate
from verify_v15_face_constant_roads import estimate_compact
from audit_v15_combined_visual_residency import combined_estimate
from make_v15_contact_free_install import fused_estimate
from package_v15_face_constant_roads import verify_render
from package_v15_flat_layers import source_layer
from v15_face_constant_road_pages import encode as road_encode,decode as road_decode
from v15_flat_layer_codec import CONTEXT,FOUNDATION,encode as flat_encode,decode as flat_decode
from v15_indexed_road_pages import decode as indexed_decode
from v15_urban_sources import sha,read_bytes
from compile_v15_complete_urban import HALO_BUDGET,REQUEST_BUDGET

NATIVE_SHA="e6d439bb9d29dce5b990fe6bc38ff766d94e60c9cad1ba4bfb7eb58ac7b2dcdd"
SECOND_NATIVE_SHA="d901b314a16f7e2953a29b90e1de1e06f049a202a4e32d99bfc289877949a928"
from verify_v15_expanded_native import SECOND_REVISION,SECOND_HANDOFF
# Deliberately separate from measured native allocations. Same planning
# allowance across both encodings, not a claim of complete street costs.
SHARED=12*1024*1024
STAGING=1024*1024
PRESENTATION=256*1024

def road_cell(root,target,key,row,index,parent,table):
    require(index["sourceGeometrySHA256"]==parent["geometrySHA256"]==row["roadGeometrySHA256"],"road ancestry")
    require(len(index["pages"])==len(parent["pages"])==row["roadPages"],"road page census")
    world=hashlib.sha256();contact=hashlib.sha256();cursor=0;count=0;pages=[]
    for j,(q,p) in enumerate(zip(index["pages"],parent["pages"])):
        require(q["page"]==p["page"]==j and q["firstTriangle"]==p["firstTriangle"]==cursor and q["triangles"]==p["triangles"],"road page order")
        name=f"{key[0]}_{key[1]}_p{j}.idx"
        require(q["file"]==name,"road source name")
        raw=read_bytes(root/"Roads"/name,q["bytes"],q["sha256"],2*1024*1024)
        g,a,material,n=indexed_decode(raw,*key,j)
        require(n==q["vertices"] and sha(g)==p["geometrySHA256"]==q["sourceGeometrySHA256"] and
                sha(a)==p["attributeSHA256"]==q["sourceAttributeSHA256"] and
                sha(material)==p["materialSHA256"]==q["sourceMaterialSHA256"],"road page source")
        verify_render(g,a,material,table)
        packed,vertices=road_encode(g,a,material,*key,j)
        decoded=road_decode(packed,*key,j)
        require(decoded.expand()==(g,a,material) and decoded.vertex_count==vertices,"road compact lossless replay")
        new_name=f"{key[0]}_{key[1]}_p{j}.fcr"
        (target/new_name).write_bytes(packed)
        ntri=q["triangles"]
        xyz=np.frombuffer(g,dtype="<f4").reshape(ntri,3,4)[:,:,:3].copy()
        xyz[:,:,0]+=key[0]*64;xyz[:,:,2]+=key[1]*64
        world.update(xyz.tobytes())
        mids=np.frombuffer(material,dtype="<u2")
        keep=np.asarray([table[int(k)]["family"]!="curb" for k in mids])
        contact.update(xyz[keep].tobytes());count+=int(keep.sum())
        pages.append(dict(page=j,file=new_name,triangles=ntri,vertices=vertices,firstTriangle=cursor,
            bytes=len(packed),sha256=sha(packed),sourceIndexedSHA256=q["sha256"],
            sourceIndexedBytes=len(raw),sourceIndexedVertices=n,
            sourceGeometrySHA256=sha(g),sourceAttributeSHA256=sha(a),sourceMaterialSHA256=sha(material)))
        cursor+=ntri
    require(cursor==row["roadTriangles"] and count==row["contactTriangles"] and
            world.hexdigest()==row["roadGeometrySHA256"] and contact.hexdigest()==row["contactSHA256"],"road/native exact identity")
    return pages

def flat_cell(root,target,key,row):
    result={}
    for label,kind in (("context",CONTEXT),("foundation",FOUNDATION)):
        visual,source,_=source_layer(root,row,kind)
        packed=flat_encode(visual,*key,kind)
        layer=flat_decode(packed,*key,kind)
        require(layer.expand()==visual and layer.triangles==row[label+"Triangles"],"flat compact exact replay")
        name=f"{key[0]}_{key[1]}_{label}.flt"
        (target/name).write_bytes(packed)
        result[label]=dict(file=name,kind=kind,mode=layer.mode,triangles=layer.triangles,
            vertices=layer.vertex_count,bytes=len(packed),sha256=sha(packed),
            vertexBytes=layer.vertices.nbytes,indexBytes=layer.indices.nbytes,
            renderBytes=layer.render_bytes,sourcePayloadSHA256=sha(source),
            sourceVisualSHA256=sha(visual),sourceVisualBytes=len(visual))
    return result

def analyze(costs,catalog):
    keys=set(costs)
    centers={k for k in keys if halo(k)<=keys}
    states={};graph={k:set() for k in centers}
    for k in sorted(centers):
        need=halo(k)
        final,peak,order=schedule_peak([(q,costs[q]) for q in need])
        ownership=not any(catalog[q]["unresolvedMassingIDs"] for q in need)
        within=peak+SHARED+STAGING+PRESENTATION<=HALO_BUDGET and all(costs[q]["requestBytes"]<=REQUEST_BUDGET for q in need)
        states[k]=dict(center=list(k),residentBytes=final,peak=peak+SHARED+STAGING+PRESENTATION,
                       ownership=ownership,withinModel=within)
    edges=[]
    for a in sorted(centers):
        for dx,dz in ((-1,0),(1,0),(0,-1),(0,1)):
            b=(a[0]+dx,a[1]+dz)
            if b not in centers:continue
            entering=halo(b)-halo(a)
            charge=sum(costs[k]["finalBytes"] for k in halo(a))+SHARED+STAGING+PRESENTATION
            peak=charge
            for key in sorted(entering,key=lambda k:(-(costs[k]["requestBytes"]-costs[k]["finalBytes"]),k)):
                peak=max(peak,charge+costs[key]["requestBytes"])
                charge+=costs[key]["finalBytes"]
            reason="modeled"
            if not states[a]["ownership"] or not states[b]["ownership"]:reason="ownership"
            elif not states[a]["withinModel"] or not states[b]["withinModel"] or peak>HALO_BUDGET:reason="budget"
            if reason=="modeled":graph[a].add(b)
            edges.append(dict(source=list(a),target=list(b),peak=peak,status=reason))
    seen=set()
    if states[(0,0)]["withinModel"] and states[(0,0)]["ownership"]:
        seen.add((0,0));queue=deque(seen)
        while queue:
            for n in sorted(graph[queue.popleft()]-seen):seen.add(n);queue.append(n)
    require(len(centers)==72 and len(edges)==254,"expanded model topology")
    return dict(steadyCenters=sum(v["withinModel"] for v in states.values()),
        eligibleSteadyCenters=sum(v["withinModel"] and v["ownership"] for v in states.values()),
        modeledDirections=sum(r["status"]=="modeled" for r in edges),reachableCenters=len(seen),
        spawnWithinModel=states[(0,0)]["withinModel"],
        maximumOverlap=max((r["peak"] for r in edges if r["status"]=="modeled"),default=0),
        centers=list(states.values()),directions=edges,reachable=[list(k) for k in sorted(seen)])

def build(root,native_path,out,second=False):
    revision,handoff_sha,native_sha=(SECOND_REVISION,SECOND_HANDOFF,SECOND_NATIVE_SHA) if second else (REVISION,HANDOFF_SHA,NATIVE_SHA)
    m=read(root/"expanded-world.json",revision)
    hand=read(root/"world-handoff.json",handoff_sha)
    native=read(native_path,native_sha)
    require(native["worldRevision"]==revision and native["nativeAcceptedCells"]==110
            and native["sourceHandoffSHA256"]==handoff_sha and hand["worldRevision"]==revision,
            "native capacity ancestry")
    i=read(root/"Roads"/"expanded-indexed.json",m["roadIndexSHA256"])
    p=read(root/"Roads"/"expanded-parent.json",m["roadParentSHA256"])
    table_raw=(root/"Roads"/"materials.json").read_bytes()
    require(sha(table_raw)==i["materialTableSHA256"],"materials ancestry")
    table=json.loads(table_raw)
    mr,ir,pr,hr=rows(m),rows(i),rows(p),rows(hand)
    alloc={(r["x"],r["z"]):r["nativeBytes"] for r in native["allocations"]}
    require(set(mr)==set(ir)==set(pr)==set(hr)==set(alloc) and len(alloc)==110,"compact cell census")
    require(not out.exists(),"compact output exists")
    out.parent.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out.parent) as td:
        stage=Path(td)/"Compact";stage.mkdir()
        road=stage/"FaceRoads";road.mkdir();flat=stage/"FlatLayers";flat.mkdir()
        (road/"materials.json").write_bytes(table_raw)
        records=[];cost_data={};totals=Counter()
        for key,row in sorted(mr.items()):
            pages=road_cell(root,road,key,row,ir[key],pr[key],table)
            layers=flat_cell(root,flat,key,row)
            cost_data[key]=(pages,layers)
            records.append(dict(x=key[0],z=key[1],sourceRoadSHA256=row["roadGeometrySHA256"],
                sourceContactSHA256=row["contactSHA256"],sourceFoundationSHA256=row["foundationSHA256"],
                sourceContextSHA256=row["contextSHA256"],roads=pages,**layers))
            totals["roadFaces"]+=sum(q["triangles"] for q in pages)
            totals["roadPages"]+=len(pages)
            totals["roadSourceBytes"]+=sum(q["sourceIndexedBytes"] for q in pages)
            totals["roadCompactBytes"]+=sum(q["bytes"] for q in pages)
            for v in layers.values():
                totals["flatFaces"]+=v["triangles"];totals["flatSourceBytes"]+=v["sourceVisualBytes"]
                totals["flatRenderBytes"]+=v["renderBytes"];totals["flatCompactBytes"]+=v["bytes"]
        require(totals["roadFaces"]==m["totals"]["roadTriangles"] and
                totals["flatFaces"]==m["totals"]["contextTriangles"]+m["totals"]["foundationTriangles"],"compact total face parity")
        scenarios=[]
        for alignment,key_allowance in product(ALIGNMENTS,KEY_ALLOWANCES):
            baseline={};compact={}
            for k,row in mr.items():
                pages,layers=cost_data[k]
                a=estimate(row,ir[k]["pages"],alloc[k],alignment,key_allowance)
                baseline[k]=a
                f=estimate_compact(row,pages,alloc[k],alignment,key_allowance)
                b=combined_estimate(row,layers,f,alignment,key_allowance)
                # Retain the full contact reconstruction phase in the
                # proposed contact-free staging path; no outer entropy
                # codec assumed in this experiment.
                fused=fused_estimate(b,row)
                compact[k]=dict(b,requestBytes=fused["requestBytes"])
            before,after=analyze(baseline,hr),analyze(compact,hr)
            scenarios.append(dict(alignmentBytes=alignment,keyAllowanceBytes=key_allowance,
                gpuModelBefore=sum(v["gpuBufferModel"] for v in baseline.values()),
                gpuModelAfter=sum(v["gpuBufferModel"] for v in compact.values()),
                maximumRequestBefore=max(v["requestBytes"] for v in baseline.values()),
                maximumRequestAfter=max(v["requestBytes"] for v in compact.values()),
                before=before,after=after,
                cells=[dict(x=k[0],z=k[1],baseline=baseline[k],compact=compact[k]) for k in sorted(mr)]))
        manifest=dict(schema="nyc-v15-expanded-compact-visual.v1",status="candidate-not-active",
            sourceWorldRevision=revision,sourceHandoffSHA256=handoff_sha,sourceNativeSHA256=native_sha,
            sourceMaterialSHA256=sha(table_raw),totals=dict(totals),cells=records,
            limitations=["identical geometry and attributes","not an install or runtime manifest"])
        raw=json.dumps(manifest,separators=(",",":"),allow_nan=False).encode()
        (stage/"compact-visual.json").write_bytes(raw)
        report=dict(schema="nyc-v15-expanded-compact-residency.v1",status="diagnostic-only",
            sourceWorldRevision=revision,sourceCompactSHA256=sha(raw),sourceNativeSHA256=native_sha,
            globalBudget=HALO_BUDGET,requestBudget=REQUEST_BUDGET,sharedAllowance=SHARED,
            stagingAllowance=STAGING,presentationAllowance=PRESENTATION,scenarios=scenarios,
            limitations=["actual native capacities, modeled GPU buffers","street overlays and actual driver allocations not measured",
                         "no outer entropy decode","no world admission or IPA"])
        data=json.dumps(report,separators=(",",":"),allow_nan=False).encode()
        (stage/"residency.json").write_bytes(data)
        os.rename(stage,out)
    print("EXPANDED COMPACT "+json.dumps(dict(totals)))
    for s in scenarios:
        print("EXPANDED COMPACT MODEL "+json.dumps({k:({j:v for j,v in s[k].items() if j not in ("centers","directions","reachable")} if k in ("before","after") else s[k]) for k in s if k!="cells"}))
    print("EXPANDED COMPACT SHA256 "+sha(raw))
    print("EXPANDED COMPACT RESIDENCY SHA256 "+sha(data))

if __name__=="__main__":
    p=argparse.ArgumentParser()
    for n in ("root","native","output"):p.add_argument(n,type=Path)
    p.add_argument("--second",action="store_true")
    a=p.parse_args();build(a.root,a.native,a.output,a.second)
