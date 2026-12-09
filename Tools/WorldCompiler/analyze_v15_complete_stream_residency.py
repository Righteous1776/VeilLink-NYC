"""Explicit residency sensitivity analysis using actual native allocations.

This does not assert Metal allocation or process RSS. Keep the current
128 MiB global / 20 MiB per-request limits and all geometry untouched.
GPU buffer rounding and Swift page-decoder overhead are explicit inputs.
"""
import argparse
import json
from pathlib import Path
from itertools import product
import math

from assemble_v15_road_ground_authority import rows_by_cell, EXTENT
from compile_v15_complete_urban import SCHEMA, HALO_BUDGET, REQUEST_BUDGET
from verify_v15_complete_urban import CompleteNative, load_collision
from v15_urban_sources import read_json, sha

EXPECTED = "bb35e394a71106fbab149810c341e348379b21506b9f53230c355f8c8f5e763d"
ALIGNMENTS = (4096, 16384, 65536)
KEY_ALLOWANCES = (64, 96, 128)


def require(ok, label):
    if not ok:
        raise ValueError(label)


def rounded(size, alignment):
    require(isinstance(size, int) and size >= 0 and alignment > 0, "allocation size")
    return ((size + alignment - 1) // alignment) * alignment if size else 0


def gpu_bytes(row, pages, alignment):
    """Model the exact four Metal buffer lengths per road page."""
    n = 0
    for p in pages:
        v,t = p["vertices"],p["triangles"]
        n += sum(rounded(k,alignment) for k in (v*16,v*12,t*6,t*2))
    n += rounded(row["contextTriangles"]*48,alignment)
    n += rounded(row["foundationTriangles"]*48,alignment)
    return n


def page_scratch(page, key_allowance):
    """Conservative explicit byte model; not measured Swift allocator RSS.

    Include encoded input, decoded page, expanded geometry/attributes,
    world and filtered contact hashes, the uniqueness set and used flags.
    The fixed-width key itself is 28 bytes; hash-table allocation/metadata
    is modeled separately per vertex. Add fixed scratch and padding.
    """
    n,v=page["triangles"],page["vertices"]
    raw=page["bytes"]
    decoded=v*28+n*8
    expanded=n*84
    digests=n*72
    uniqueness=v*key_allowance
    usage=v*2
    return raw+decoded+expanded+digests+uniqueness+usage+65536


def estimate(row,pages,native,alignment,key_allowance):
    gpu=gpu_bytes(row,pages,alignment)
    contact=row["contactBytes"]
    body=row["contextBytes"]+row["foundationBytes"]
    obstacles=row["groundBoxes"]*64+row["airBoxes"]*80
    persistent=gpu+native
    # Three non-overlapping phases, with no CPU road page list retained.
    decode=gpu+max(page_scratch(p,key_allowance) for p in pages)
    layers=gpu+contact+body*2+obstacles+65536
    native_install=persistent+contact*2+obstacles+65536
    peak=max(decode,layers,native_install,persistent)
    return dict(gpuBufferModel=gpu,nativeMeasured=native,finalBytes=persistent,
                requestBytes=peak,decodePeak=decode,layerPeak=layers,nativeInstallPeak=native_install,
                dominantPhase=max((("decode",decode),("layers",layers),("native",native_install)),
                                  key=lambda p:p[1])[0])


def schedule_peak(items):
    """Minimum modeled peak for nonnegative final bytes and one request.

    For two adjacent loads i,j, placing the larger (request-final)
    first never increases max(prefix + request). Repeated adjacent
    exchanges yield the deterministic optimal order for this model.
    """
    ordered=sorted(items,key=lambda p:(-(p[1]["requestBytes"]-p[1]["finalBytes"]),p[0]))
    resident=peak=0
    for _,p in ordered:
        require(0<p["finalBytes"]<=p["requestBytes"],"allocation schedule receipt")
        peak=max(peak,resident+p["requestBytes"])
        resident+=p["finalBytes"]
    return resident,peak,[k for k,_ in ordered]


def halo_analysis(estimates):
    result=[]
    for z in range(-3,4):
        for x in range(-3,4):
            ids=[(i,j) for j in range(z-1,z+2) for i in range(x-1,x+2)]
            if not all(k in estimates for k in ids):
                result.append(dict(x=x,z=z,status="geometry-review"))
                continue
            items=[(k,estimates[k]) for k in ids]
            final,peak,order=schedule_peak(items)
            too_large=[list(k) for k,v in items if v["requestBytes"]>REQUEST_BUDGET]
            reasons=[]
            if too_large:reasons.append("per-request")
            if final>HALO_BUDGET:reasons.append("final-residency")
            elif peak>HALO_BUDGET:reasons.append("serial-staging")
            result.append(dict(x=x,z=z,status="review" if reasons else "within-model",
                               residentBytes=final,scheduledPeakBytes=peak,
                               loadOrder=[list(k) for k in order],requestHeldCells=too_large,
                               reasons=reasons))
    return result


def run(root,library,output):
    manifest_raw=(root/"complete.json").read_bytes()
    require(sha(manifest_raw)==EXPECTED,"residency immutable complete revision")
    manifest=json.loads(manifest_raw)
    require(manifest["schema"]==SCHEMA and manifest["status"]=="diagnostic-only" and
            manifest["residentBudgetBytes"]==HALO_BUDGET and
            manifest["requestBudgetBytes"]==REQUEST_BUDGET,"residency manifest")
    rows=rows_by_cell(manifest,"residency cells")
    indexed_raw=(root/"Roads"/"indexed.json").read_bytes()
    require(sha(indexed_raw)==manifest["roadIndexSHA256"],"residency index revision")
    indexed=rows_by_cell(json.loads(indexed_raw),"residency index")
    native={}
    with CompleteNative(library) as world:
        for key,row in sorted(rows.items()):
            if row["status"]!="admitted":continue
            idx=indexed[key]
            require(idx["status"]=="indexed-candidate" and
                    idx["triangles"]==row["roadTriangles"] and len(idx["pages"])==row["roadPages"],
                    "residency index cell identity")
            require(sum(p["vertices"] for p in idx["pages"])==row["roadVertices"] and
                    sum(p["bytes"]-32 for p in idx["pages"])==row["roadRenderBytes"],
                    "residency index byte receipt")
            cell,*_=load_collision(root,row)
            native[key]=world.install_complete(cell)
            world.remove(key)
    require(len(native)==manifest["totals"]["admittedCells"],"residency native coverage")
    scenarios=[]
    for alignment,key_allowance in product(ALIGNMENTS,KEY_ALLOWANCES):
        estimates={k:estimate(rows[k],indexed[k]["pages"],n,alignment,key_allowance)
                   for k,n in native.items()}
        halos=halo_analysis(estimates)
        eligible=sum(h["status"]=="within-model" for h in halos)
        per_request=sum(v["requestBytes"]<=REQUEST_BUDGET for v in estimates.values())
        result=dict(alignmentBytes=alignment,keyAllowanceBytes=key_allowance,
                    cellsWithinRequestModel=per_request,halosWithinModel=eligible,
                    maximumCellRequest=max(v["requestBytes"] for v in estimates.values()),
                    maximumCellFinal=max(v["finalBytes"] for v in estimates.values()),
                    maximumHaloFinal=max(h.get("residentBytes",0) for h in halos),
                    maximumHaloPeak=max(h.get("scheduledPeakBytes",0) for h in halos),
                    heldByRequest=sum("per-request" in h.get("reasons",[]) for h in halos),
                    heldByFinal=sum("final-residency" in h.get("reasons",[]) for h in halos),
                    heldByStaging=sum("serial-staging" in h.get("reasons",[]) for h in halos),
                    cells=[dict(x=k[0],z=k[1],**v) for k,v in sorted(estimates.items())],
                    halos=halos)
        scenarios.append(result)
    report=dict(schema="nyc-v15-complete-stream-residency-model.v1",status="diagnostic-only",
                sourceCompleteSHA256=sha(manifest_raw),nativeMeasuredCells=len(native),
                originalModeledReadyHalos=manifest["modeledReadyHalos"],
                budgetBytes=HALO_BUDGET,requestBudgetBytes=REQUEST_BUDGET,
                scenarios=scenarios,limitations=[
                    "native vector capacities are actually measured on Linux",
                    "GPU buffer alignment and Swift allocation overhead are modeled, not measured",
                    "only empty-to-halo serial load; transitions and retired Metal buffers must be charged independently",
                    "no runtime limit changes, no geometry reduction and no device memory acceptance"])
    output.parent.mkdir(parents=True,exist_ok=True)
    output.write_text(json.dumps(report,separators=(",",":"),allow_nan=False))
    print(json.dumps({k:v for k,v in report.items() if k!="scenarios"}))
    for s in scenarios:
        print(json.dumps({k:v for k,v in s.items() if k not in ("cells","halos")}))


if __name__=="__main__":
    p=argparse.ArgumentParser()
    for n in ("root","library","output"):p.add_argument(n,type=Path)
    a=p.parse_args();run(a.root,a.library,a.output)
