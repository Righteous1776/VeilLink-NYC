"""Independent authentication and residency comparison of face-factored pages."""
import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path

import numpy as np

from package_v15_face_constant_roads import parents,SCHEMA,verify_render
from analyze_v15_complete_stream_residency import EXPECTED,rounded,halo_analysis,ALIGNMENTS,KEY_ALLOWANCES
from assemble_v15_road_ground_authority import rows_by_cell
from compile_v15_complete_urban import HALO_BUDGET,REQUEST_BUDGET
from v15_face_constant_road_pages import decode,HEADER
from v15_urban_sources import read_bytes,read_json,sha


def require(ok,label):
    if not ok:
        raise ValueError(label)


def validate(root,compact):
    m,i,p,mat=parents(root)
    raw=(compact/"face-roads.json").read_bytes()
    f=json.loads(raw)
    require(f["schema"]==SCHEMA and f["status"]=="candidate-not-active"
            and f["sourceCompleteSHA256"]==EXPECTED
            and f["sourceIndexedSHA256"]==m["roadIndexSHA256"]
            and f["sourceParentSHA256"]==m["roadParentSHA256"]
            and f["materialTableSHA256"]==sha(mat)
            and f["vertexBytes"]==20 and f["triangleSidecarBytes"]==16
            and (compact/"materials.json").read_bytes()==mat,"face verification identity")
    mr=rows_by_cell(m,"face verification complete")
    ir=rows_by_cell(i,"face verification indexed")
    pr=rows_by_cell(p,"face verification parent")
    fr=rows_by_cell(f,"face verification compact")
    table=json.loads(mat)
    expected_files=set()
    totals=Counter()
    for key,row in sorted(fr.items()):
        source=mr[key]
        if source["status"]=="review":
            require(row["status"]=="review" and row["reason"]==source["reason"],
                    "face verification held row")
            totals["reviewCells"]+=1
            continue
        require(row["status"]=="face-constant-candidate" and
                row["sourceRoadGeometrySHA256"]==source["roadGeometrySHA256"] and
                row["sourceContactSHA256"]==source["contactSHA256"],
                "face verification row revision")
        old=ir[key]
        parent=pr[key]
        require(len(row["pages"])==len(old["pages"])==len(parent["pages"]),
                "face verification page coverage")
        cursor=contacts=0
        cell=Counter()
        world_hash=hashlib.sha256()
        contact_hash=hashlib.sha256()
        for j,(q,idx,prior) in enumerate(zip(row["pages"],old["pages"],parent["pages"])):
            name=f"{key[0]}_{key[1]}_p{j}.fcr"
            n=q["triangles"]
            require(q["file"]==name and q["page"]==idx["page"]==prior["page"]==j
                    and q["firstTriangle"]==idx["firstTriangle"]==prior["firstTriangle"]==cursor
                    and n==idx["triangles"]==prior["triangles"]
                    and q["sourceIndexedSHA256"]==idx["sha256"]
                    and q["sourceIndexedBytes"]==idx["bytes"]
                    and q["sourceIndexedVertices"]==idx["vertices"],"face verification page parent")
            raw=read_bytes(compact/name,q["bytes"],q["sha256"],2*1024*1024)
            decoded=decode(raw,*key,j)
            require(decoded.triangle_count==n and decoded.vertex_count==q["vertices"]
                    and len(raw)==HEADER.size+q["vertices"]*20+n*16,
                    "face verification payload count")
            g,a,material=decoded.expand()
            require(sha(g)==q["sourceGeometrySHA256"]==idx["sourceGeometrySHA256"]==prior["geometrySHA256"]
                    and sha(a)==q["sourceAttributeSHA256"]==idx["sourceAttributeSHA256"]==prior["attributeSHA256"]
                    and sha(material)==q["sourceMaterialSHA256"]==idx["sourceMaterialSHA256"]==prior["materialSHA256"],
                    "face verification original expanded digest")
            verify_render(g,a,material,table)
            vertices=np.frombuffer(g,dtype="<f4").reshape(n,3,4)[:,:,:3].copy()
            vertices[:,:,0]+=key[0]*64
            vertices[:,:,2]+=key[1]*64
            world_hash.update(vertices.tobytes())
            ids=np.frombuffer(material,dtype="<u2")
            mask=np.asarray([table[int(x)]["family"]!="curb" for x in ids])
            contacts+=int(mask.sum())
            contact_hash.update(vertices[mask].tobytes())
            cursor+=n
            expected_files.add(name)
            cell.update(triangles=n,vertices=q["vertices"],oldVertices=idx["vertices"],
                        pages=1,bytes=len(raw),oldBytes=idx["bytes"],expandedPages=int(len(raw)>idx["bytes"]))
        require(cursor==row["triangles"]==source["roadTriangles"] and
                contacts==row["contactTriangles"]==source["contactTriangles"] and
                world_hash.hexdigest()==source["roadGeometrySHA256"] and
                contact_hash.hexdigest()==source["contactSHA256"],"face verification cell world parity")
        native=read_bytes(root/"Contact"/source["contactFile"],source["contactBytes"],
                          source["contactSHA256"],131072*36)
        require(len(native)==contacts*36,"face verification native independent span")
        require(row["bytes"]==cell["bytes"] and row["sourceIndexedBytes"]==cell["oldBytes"]
                and row["vertices"]==cell["vertices"],"face verification cell accounting")
        totals.update(cell)
        totals["admittedCells"]+=1
    require({p.name for p in compact.glob("*.fcr")}==expected_files,"face verification orphan pages")
    require(all(f["totals"].get(k,0)==v for k,v in totals.items())
            and totals["triangles"]==m["totals"]["roadTriangles"]
            and totals["admittedCells"]==m["totals"]["admittedCells"],"face verification totals")
    require(abs(f["aggregateReduction"]-(1-totals["bytes"]/totals["oldBytes"]))<1e-12,
            "face verification reduction")
    return m,fr,f,totals


def estimate_compact(row,pages,native,alignment,key_allowance):
    gpu=sum(sum(rounded(size,alignment) for size in
                (p["vertices"]*20,p["triangles"]*6,p["triangles"]*8,p["triangles"]*2))
            for p in pages)
    gpu+=rounded(row["contextTriangles"]*48,alignment)+rounded(row["foundationTriangles"]*48,alignment)
    def scratch(p):
        n,v=p["triangles"],p["vertices"]
        # Encoded bytes + four upload views + reconstructed original
        # geometry/attributes + independent world/contact hashes.
        return p["bytes"]+v*20+n*16+n*86+n*72+v*(key_allowance+2)+65536
    contact=row["contactBytes"]
    body=row["contextBytes"]+row["foundationBytes"]
    obstacles=row["groundBoxes"]*64+row["airBoxes"]*80
    final=gpu+native
    decode=gpu+max(scratch(p) for p in pages)
    layers=gpu+contact+body*2+obstacles+65536
    install=final+contact*2+obstacles+65536
    return dict(finalBytes=final,requestBytes=max(decode,layers,install,final),
                gpuBufferModel=gpu,nativeMeasured=native,decodePeak=decode,
                layerPeak=layers,nativeInstallPeak=install)


def compare(root,compact,prior,out):
    complete,face_rows,f,totals=validate(root,compact)
    baseline=read_json(prior)
    require(baseline["schema"]=="nyc-v15-complete-stream-residency-model.v1"
            and baseline["status"]=="diagnostic-only" and baseline["sourceCompleteSHA256"]==EXPECTED
            and baseline["nativeMeasuredCells"]==81 and baseline["budgetBytes"]==HALO_BUDGET
            and baseline["requestBudgetBytes"]==REQUEST_BUDGET,"face residency native receipt")
    rows=rows_by_cell(complete,"face residency source")
    scenarios=[]
    native_identity=None
    require(len(baseline["scenarios"])==len(ALIGNMENTS)*len(KEY_ALLOWANCES),"face residency scenario coverage")
    seen=set()
    for s in baseline["scenarios"]:
        alignment,key=s["alignmentBytes"],s["keyAllowanceBytes"]
        require(alignment in ALIGNMENTS and key in KEY_ALLOWANCES and (alignment,key) not in seen,
                "face residency scenario")
        seen.add((alignment,key))
        native={(r["x"],r["z"]):r["nativeMeasured"] for r in s["cells"]}
        require(set(native)==set(rows) and all(isinstance(n,int) and n>0 for n in native.values()),
                "face residency native cells")
        if native_identity is None:native_identity=native
        else:require(native_identity==native,"face residency native inconsistency")
        estimates={k:estimate_compact(rows[k],face_rows[k]["pages"],n,alignment,key)
                   for k,n in native.items()}
        halos=halo_analysis(estimates)
        ready=sum(h["status"]=="within-model" for h in halos)
        report=dict(alignmentBytes=alignment,keyAllowanceBytes=key,
                    previousStreamingHalos=s["halosWithinModel"],compactStreamingHalos=ready,
                    cellsWithinRequestModel=sum(v["requestBytes"]<=REQUEST_BUDGET for v in estimates.values()),
                    maximumCellFinal=max(v["finalBytes"] for v in estimates.values()),
                    maximumCellRequest=max(v["requestBytes"] for v in estimates.values()),
                    maximumHaloFinal=max(h.get("residentBytes",0) for h in halos),
                    maximumHaloPeak=max(h.get("scheduledPeakBytes",0) for h in halos),
                    heldByRequest=sum("per-request" in h.get("reasons",[]) for h in halos),
                    heldByFinal=sum("final-residency" in h.get("reasons",[]) for h in halos),
                    heldByStaging=sum("serial-staging" in h.get("reasons",[]) for h in halos),
                    cells=[dict(x=k[0],z=k[1],**v) for k,v in sorted(estimates.items())],halos=halos)
        scenarios.append(report)
    report=dict(schema="nyc-v15-face-constant-road-verification.v1",status="diagnostic-only",
                sourceCompleteSHA256=EXPECTED,sourceCompactSHA256=sha((compact/"face-roads.json").read_bytes()),
                sourcePriorResidencySHA256=sha(prior.read_bytes()),
                totals=dict(totals),aggregateReduction=f["aggregateReduction"],
                budgetBytes=HALO_BUDGET,requestBudgetBytes=REQUEST_BUDGET,
                scenarios=scenarios,limitations=[
                    "all original expanded geometry, material and attribute digests verified",
                    "native contact bytes unchanged, native capacities reused from successful measured job",
                    "GPU buffer and Swift staging sizes modeled; actual Metal frame timing and device RSS not verified",
                    "manual vertex gather may cost additional vertex invocations",
                    "not default game activation"])
    out.parent.mkdir(parents=True,exist_ok=True)
    out.write_text(json.dumps(report,separators=(",",":"),allow_nan=False))
    print(json.dumps({k:v for k,v in report.items() if k!="scenarios"}))
    for s in scenarios:print(json.dumps({k:v for k,v in s.items() if k not in ("cells","halos")}))


if __name__=="__main__":
    p=argparse.ArgumentParser()
    for n in ("root","compact","prior","output"):p.add_argument(n,type=Path)
    a=p.parse_args();compare(a.root,a.compact,a.prior,a.output)
