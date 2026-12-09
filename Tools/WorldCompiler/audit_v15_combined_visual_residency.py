"""Combine independently validated flat and face-factored visual receipts.

The reference source, face verification and native allocation model are
immutable. This is a model for serial page/layer preparation: it retains
the old layer validation phase as a conservative charge and separately
accounts for compact-layer decoding. It never changes runtime limits.
"""
import argparse
from collections import Counter
import json
from pathlib import Path

from analyze_v15_complete_stream_residency import (
    EXPECTED, ALIGNMENTS, KEY_ALLOWANCES, rounded, halo_analysis,
)
from assemble_v15_road_ground_authority import rows_by_cell
from compile_v15_complete_urban import HALO_BUDGET, REQUEST_BUDGET
from audit_v15_complete_halo_transitions import (
    pairs, CARDINAL, DIAGONAL, transition, connected_components,
)
from package_v15_flat_layers import SCHEMA as FLAT_SCHEMA, parent, source_layer
from v15_flat_layer_codec import CONTEXT, FOUNDATION, decode
from v15_urban_sources import read_bytes, sha

SCHEMA="nyc-v15-combined-visual-residency.v1"
FACE_REVISION="ba0850c2aaa28836f53df7466ef1371364b88eb8d7edc473d0b76acbdeec5377"
NATIVE_REVISION="53acc6e25ef0afa56ff409535b913ca95107b1083c993d56b5fbac0a9165651f"


def require(ok,label):
    if not ok:
        raise ValueError(label)


def integer(value,minimum=0,maximum=128*1024*1024):
    require(type(value) is int and minimum<=value<=maximum,"combined byte range")
    return value


def inspect_flat(root,flat):
    m,rows=parent(root)
    raw=(flat/"flat-layers.json").read_bytes()
    manifest=json.loads(raw)
    require(manifest["schema"]==FLAT_SCHEMA and manifest["status"]=="candidate-not-active" and
            manifest["sourceCompleteSHA256"]==EXPECTED and
            manifest["sourceAuthoritySHA256"]==m["sourceAuthoritySHA256"],"combined flat ancestry")
    fr=rows_by_cell(manifest,"combined flat cells")
    expected=set()
    original=packed=triangles=0
    for (x,z),row in sorted(fr.items()):
        old=rows[x,z]
        require(row["status"]=="admitted" and row["terrainSHA256"]==old["terrainSHA256"],
                "combined flat terrain identity")
        for label,kind in (("context",CONTEXT),("foundation",FOUNDATION)):
            entry=row[label]
            name=f"{x}_{z}_{label}.flt"
            require(entry["file"]==name and entry["kind"]==kind,"combined flat name")
            source,payload,_=source_layer(root,old,kind)
            data=read_bytes(flat/name,entry["bytes"],entry["sha256"],8*1024*1024)
            layer=decode(data,x,z,kind)
            require(layer.expand()==source and entry["sourceVisualSHA256"]==sha(source) and
                    entry["sourcePayloadSHA256"]==sha(payload) and
                    entry["sourceVisualBytes"]==len(source) and
                    entry["triangles"]==layer.triangles and entry["mode"]==layer.mode and
                    entry["vertices"]==layer.vertex_count and
                    entry["vertexBytes"]==layer.vertices.nbytes and
                    entry["indexBytes"]==layer.indices.nbytes and
                    entry["renderBytes"]==layer.render_bytes,
                    "combined flat exact source parity")
            expected.add(name)
            original+=len(source)
            packed+=layer.render_bytes
            triangles+=layer.triangles
    require({p.name for p in flat.glob("*.flt")}==expected and len(expected)==162 and
            manifest["totals"]["sourceVisualBytes"]==original and
            manifest["totals"]["renderBytes"]==packed and
            triangles==m["totals"]["contextTriangles"]+m["totals"]["foundationTriangles"],
            "combined flat aggregate")
    return m,rows,fr,sha(raw)


def compact_layer_allocation(entry,alignment):
    return rounded(integer(entry["vertexBytes"]),alignment)+rounded(integer(entry["indexBytes"]),alignment)


def flat_decode_scratch(entry,key_allowance):
    # Raw payload, decoded upload views, exact uniqueness table/used flags,
    # 64 KiB incremental hash page, and fixed control allocations. For
    # non-indexed input no uniqueness set is allocated.
    vertices=integer(entry["vertices"],maximum=393216)
    keys=vertices*(key_allowance+2) if entry["mode"] else 0
    return integer(entry["bytes"])+integer(entry["renderBytes"])+keys+131072


def combined_estimate(source,flat,face,alignment,key_allowance):
    original_flat=rounded(source["contextTriangles"]*48,alignment)+rounded(source["foundationTriangles"]*48,alignment)
    compact_flat=sum(compact_layer_allocation(flat[name],alignment) for name in ("context","foundation"))
    prior_gpu=integer(face["gpuBufferModel"],1)
    native=integer(face["nativeMeasured"],1)
    require(prior_gpu>=original_flat and face["finalBytes"]==prior_gpu+native,"combined face allocation identity")
    gpu=prior_gpu-original_flat+compact_flat
    delta=gpu-prior_gpu
    final=gpu+native
    # Preserve the old face model's phases and add a distinct compact
    # layer validation charge. No assumption that old layer reads vanished.
    decode_peak=integer(face["decodePeak"],1)+delta
    legacy_layer_peak=integer(face["layerPeak"],1)+delta
    native_peak=integer(face["nativeInstallPeak"],1)+delta
    flat_peak=gpu+source["contactBytes"]+source["groundBoxes"]*64+source["airBoxes"]*80+max(
        flat_decode_scratch(flat[name],key_allowance) for name in ("context","foundation"))
    request=max(final,decode_peak,legacy_layer_peak,native_peak,flat_peak)
    require(final>0 and request>=final,"combined estimate accounting")
    return dict(finalBytes=final,requestBytes=request,gpuBufferModel=gpu,
                nativeMeasured=native,flatBufferModel=compact_flat,oldFlatBufferModel=original_flat,
                gpuDifferenceBytes=delta,roadDecodePeak=decode_peak,legacyLayerPeak=legacy_layer_peak,
                nativeInstallPeak=native_peak,flatDecodePeak=flat_peak,
                dominantPhase=max((("road",decode_peak),("original-layers",legacy_layer_peak),
                                   ("native",native_peak),("flat",flat_peak),("resident",final)),
                                   key=lambda p:p[1])[0])


def compare(root,flat,face_receipt,out):
    m,rows,flat_rows,flat_revision=inspect_flat(root,flat)
    raw=face_receipt.read_bytes()
    f=json.loads(raw)
    require(f["schema"]=="nyc-v15-face-constant-road-verification.v1" and f["status"]=="diagnostic-only" and
            f["sourceCompleteSHA256"]==EXPECTED and f["sourceCompactSHA256"]==FACE_REVISION and
            f["sourcePriorResidencySHA256"]==NATIVE_REVISION and
            f["budgetBytes"]==HALO_BUDGET and f["requestBudgetBytes"]==REQUEST_BUDGET and
            f["totals"]["admittedCells"]==81 and f["totals"]["triangles"]==m["totals"]["roadTriangles"],
            "combined face receipt ancestry")
    require(len(f["scenarios"])==9,"combined scenario count")
    reports=[]
    seen=set()
    native_identity=None
    for prior in f["scenarios"]:
        alignment,key=prior["alignmentBytes"],prior["keyAllowanceBytes"]
        require(alignment in ALIGNMENTS and key in KEY_ALLOWANCES and (alignment,key) not in seen,
                "combined scenario identity")
        seen.add((alignment,key))
        face=rows_by_cell(prior,"combined face model")
        identities={k:c["nativeMeasured"] for k,c in face.items()}
        if native_identity is None:native_identity=identities
        else:require(native_identity==identities,"combined native identity")
        old_halos=halo_analysis(face)
        require(sum(h["status"]=="within-model" for h in old_halos)==prior["compactStreamingHalos"],
                "combined previous halo receipt")
        estimates={k:combined_estimate(row,flat_rows[k],face[k],alignment,key) for k,row in rows.items()}
        halos=halo_analysis(estimates)
        hm={(h["x"],h["z"]):h for h in halos}
        nodes={k for k,h in hm.items() if h["status"]=="within-model"}
        edges=[transition(a,b,estimates,hm) for a,b in pairs(CARDINAL)]
        diagonal=[transition(a,b,estimates,hm) for a,b in pairs(DIAGONAL)]
        graph=connected_components(nodes,edges,"overlapWithinModel")
        phases=Counter(v["dominantPhase"] for v in estimates.values())
        report=dict(alignmentBytes=alignment,keyAllowanceBytes=key,
            faceOnlyHalos=prior["compactStreamingHalos"],combinedHalos=len(nodes),
            cellsWithinRequestModel=sum(v["requestBytes"]<=REQUEST_BUDGET for v in estimates.values()),
            maximumCellFinal=max(v["finalBytes"] for v in estimates.values()),
            maximumCellRequest=max(v["requestBytes"] for v in estimates.values()),
            maximumHaloFinal=max(h["residentBytes"] for h in halos),
            maximumHaloPeak=max(h["scheduledPeakBytes"] for h in halos),
            largestOverlapComponent=len(graph[0]) if graph else 0,
            cardinalOverlapEdges=sum(e["overlapWithinModel"] for e in edges),
            diagonalOverlapEdges=sum(e["overlapWithinModel"] for e in diagonal),
            dominantPhases=dict(phases),
            aggregateModeledGPUSaving=-sum(v["gpuDifferenceBytes"] for v in estimates.values()),
            cells=[dict(x=k[0],z=k[1],**v) for k,v in sorted(estimates.items())],
            halos=halos,edges=edges+diagonal)
        reports.append(report)
    result=dict(schema=SCHEMA,status="diagnostic-only",sourceCompleteSHA256=EXPECTED,
                sourceFlatSHA256=flat_revision,sourceFaceReceiptSHA256=sha(raw),
                sourceFaceSHA256=FACE_REVISION,sourceNativeReceiptSHA256=NATIVE_REVISION,
                residentBudgetBytes=HALO_BUDGET,requestBudgetBytes=REQUEST_BUDGET,scenarios=reports,
                limitations=["model of serial staging, not actual Metal or device RSS",
                             "native collision bytes and measured native allocation receipts unchanged",
                             "old layer validation retained as an explicit conservative phase",
                             "both compact formats require integrated renderer acceptance",
                             "no production activation"])
    out.parent.mkdir(parents=True,exist_ok=True)
    out.write_text(json.dumps(result,separators=(",",":"),allow_nan=False))
    print(json.dumps({k:v for k,v in result.items() if k!="scenarios"}))
    for s in reports:
        print(json.dumps({k:v for k,v in s.items() if k not in ("cells","halos","edges")}))


if __name__=="__main__":
    p=argparse.ArgumentParser()
    for n in ("root","flat","face_receipt","output"):p.add_argument(n,type=Path)
    a=p.parse_args()
    compare(a.root,a.flat,a.face_receipt,a.output)
