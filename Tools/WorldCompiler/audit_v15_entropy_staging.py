"""Model bounded outer-storage decoding before native/Metal admission.

Consumes an accepted adaptive entropy tree and its immutable original
receipt. Preserve the prior conservative combined and fused-contact
phases; add outer decode lifetimes and native-sidecar reconstruction.
No allocation measurement or production runtime switch is implied.
"""
import argparse
from collections import Counter
import json
from pathlib import Path

from analyze_v15_complete_stream_residency import halo_analysis,ALIGNMENTS,KEY_ALLOWANCES
from audit_v15_complete_halo_transitions import pairs,CARDINAL,DIAGONAL,transition,connected_components
from assemble_v15_road_ground_authority import rows_by_cell
from compile_v15_complete_urban import HALO_BUDGET,REQUEST_BUDGET
from make_v15_contact_free_install import fused_estimate,safe_path
from package_v15_column_install import SOURCE_REVISION
from package_v15_compact_install import EXPECTED,BUDGET_REVISION,pinned
from package_v15_entropy_install import SCHEMA,MODES,EXTENSIONS,MAX_FILE,decode_choice
from v15_urban_sources import sha

MODEL="nyc-v15-entropy-staging-model.v1"
# Explicit conservative control/scratch assumptions, not RSS estimates.
# The Swift column decoder only handles 1024 words per block; it keeps
# the decoded UInt64 code array and UInt32 result plus palette/flags.
COLUMN_SCRATCH=128*1024
# zlib inflate window plus internal state/table/allocator allowance.
ZLIB_SCRATCH=256*1024
CONTROL=64*1024


def require(ok,label):
    if not ok:
        raise ValueError(label)


def bounded(value,maximum=MAX_FILE):
    require(type(value) is int and 0<value<=maximum,"entropy staging bounded size")
    return value


def decode_peak(row):
    """Conservative outer reader byte lifetime, per file.

    Stored Data may remain alive across both transforms. Raw and plain
    column do not create a second alias allocation; zlib-raw returns its
    intermediate directly. Zlib-column charges all three buffers when
    the column result is written. Original resource validation occurs
    after this method returns, not concurrently with its scratch arrays.
    """
    s=bounded(row["bytes"])
    i=bounded(row["intermediateBytes"])
    n=bounded(row["sourceBytes"])
    mode=row["mode"]
    require(mode in MODES and s<=n and i<=n,"entropy staging representation")
    if mode=="raw":
        require(s==i==n,"entropy staging raw extent")
        return dict(inflateBytes=0,columnBytes=0,peakBytes=n+CONTROL)
    if mode=="column":
        require(s==i<n,"entropy staging column extent")
        column=s+n+COLUMN_SCRATCH+CONTROL
        return dict(inflateBytes=0,columnBytes=column,peakBytes=column)
    if mode=="zlib-raw":
        require(i==n and s<=n,"entropy staging zlib raw extent")
        zlib=s+i+ZLIB_SCRATCH+CONTROL
        return dict(inflateBytes=zlib,columnBytes=0,peakBytes=zlib)
    require(i<n and s<=i,"entropy staging zlib column extent")
    zlib=s+i+ZLIB_SCRATCH+CONTROL
    column=s+i+n+COLUMN_SCRATCH+CONTROL
    return dict(inflateBytes=zlib,columnBytes=column,peakBytes=max(zlib,column))


def source_manifest(root):
    data=(root/"compact-install.json").read_bytes()
    require(sha(data)==SOURCE_REVISION,"entropy staging original revision")
    m=json.loads(data)
    require(m["schema"]=="nyc-v15-compact-install-candidate.v1" and
            m["status"]=="candidate-not-active" and m["contactStorageMode"]=="derived-from-road"
            and m["sourceCompleteSHA256"]==EXPECTED and len(m["files"])==612,
            "entropy staging original manifest")
    return m


def verified_tree(root):
    source=source_manifest(root)
    raw=(root/"entropy-install.json").read_bytes()
    require(0<len(raw)<=MAX_FILE,"entropy staging manifest extent")
    m=json.loads(raw)
    require(m["schema"]==SCHEMA and m["status"]=="candidate-not-active"
            and m["sourceCompleteSHA256"]==EXPECTED and m["sourceInstallSHA256"]==SOURCE_REVISION
            and m["contactStorageMode"]=="derived-from-road" and len(m["files"])==612,
            "entropy staging manifest")
    originals={safe_path(e["path"]).as_posix():e for e in source["files"]}
    require(len(originals)==612,"entropy staging original file identity")
    entries={}
    files=set()
    total=0
    for r in m["files"]:
        name=safe_path(r["path"]).as_posix()
        storage=safe_path(r["storage"]).as_posix()
        require(name in originals and name not in entries and storage not in files and
                r["mode"] in MODES and storage==name+EXTENSIONS[r["mode"]],
                "entropy staging file identity")
        old=originals[name]
        require(r["category"]==old["category"] and r["sourceBytes"]==old["bytes"]
                and r["sourceSHA256"]==old["sha256"],"entropy staging source identity")
        path=root/storage
        require(path.is_file() and not path.is_symlink(),"entropy staging file regularity")
        payload=path.read_bytes()
        require(len(payload)==r["bytes"] and sha(payload)==r["sha256"],"entropy staging stored digest")
        decoded,intermediate=decode_choice(r["mode"],payload,r["sourceBytes"],r["intermediateBytes"])
        require(sha(decoded)==r["sourceSHA256"] and sha(intermediate)==r["intermediateSHA256"],
                "entropy staging exact source reconstruction")
        entries[name]=dict(r,decode=decode_peak(r))
        files.add(storage)
        total+=len(payload)
    actual=set()
    for p in root.rglob("*"):
        require(not p.is_symlink(),"entropy staging symlink")
        if p.is_file():actual.add(p.relative_to(root).as_posix())
    require(actual==files|{"compact-install.json","entropy-install.json"} and
            set(entries)==set(originals) and total==m["totals"]["bytes"],
            "entropy staging tree accounting")
    return sha(raw),entries


def reconstructed(root,entry):
    p=root/entry["storage"]
    raw=p.read_bytes()
    require(sha(raw)==entry["sha256"],"entropy staging metadata digest")
    data,_=decode_choice(entry["mode"],raw,entry["sourceBytes"],entry["intermediateBytes"])
    require(sha(data)==entry["sourceSHA256"],"entropy staging metadata identity")
    return data


def resource_map(root,entries):
    complete_path="V15CompleteUrban/complete.json"
    budget_path="V15CompactUrban/Budget/receipt.json"
    complete=reconstructed(root,entries[complete_path])
    budget=reconstructed(root,entries[budget_path])
    require(sha(complete)==EXPECTED and sha(budget)==BUDGET_REVISION,
            "entropy staging complete and budget revision")
    m,b=json.loads(complete),json.loads(budget)
    require(m["schema"]=="nyc-v15-complete-urban.v1" and m["status"]=="diagnostic-only"
            and b["schema"]=="nyc-v15-combined-visual-residency.v1" and b["status"]=="diagnostic-only"
            and b["sourceCompleteSHA256"]==EXPECTED and b["residentBudgetBytes"]==HALO_BUDGET
            and b["requestBudgetBytes"]==REQUEST_BUDGET,"entropy staging parents")
    cells=rows_by_cell(m,"entropy staging complete")
    result={}
    used=set()
    for (x,z),row in cells.items():
        require(row["status"]=="admitted","entropy staging cell admitted")
        stem=f"{x}_{z}"
        roads=[f"V15CompactUrban/FaceRoads/{stem}_p{i}.fcr" for i in range(row["roadPages"])]
        context=f"V15CompactUrban/FlatLayers/{stem}_context.flt"
        foundation=f"V15CompactUrban/FlatLayers/{stem}_foundation.flt"
        native=f"V15CompactUrban/Native/{stem}.obs"
        paths=roads+[context,foundation,native]
        require(all(p in entries and p not in used for p in paths),"entropy staging resources")
        used.update(paths)
        result[x,z]=dict(roads=[entries[p] for p in roads],context=entries[context],
                         foundation=entries[foundation],native=entries[native])
    require(len(used)==359+162+81 and len(result)==81,"entropy staging visual coverage")
    # Startup metadata is outside the cell ledger; report its retained
    # input and decode maxima separately rather than silently charge zero.
    metadata=[e for name,e in entries.items() if name not in used]
    require(len(metadata)==10,"entropy staging metadata count")
    metadata_receipt=dict(files=len(metadata),
        decodedBytes=sum(e["sourceBytes"] for e in metadata),
        maximumSingleDecode=max(e["decode"]["peakBytes"] for e in metadata),
        storedBytes=sum(e["bytes"] for e in metadata))
    return cells,b,result,metadata_receipt


def estimate(old,source,resources):
    fused=fused_estimate(old,source)
    gpu=bounded(old["gpuBufferModel"],HALO_BUDGET)
    native=bounded(old["nativeMeasured"],HALO_BUDGET)
    final=gpu+native
    require(final==old["finalBytes"],"entropy staging resident identity")
    contact=bounded(source["contactBytes"],131072*36)
    # Full modeled GPU buffers and full derived contact are charged even
    # during early road/flat reads; this is stronger than incremental
    # allocation in the proposed serial path.
    base=gpu+contact
    road=base+max(e["decode"]["peakBytes"] for e in resources["roads"])
    context=base+resources["context"]["decode"]["peakBytes"]
    foundation=base+resources["foundation"]["decode"]["peakBytes"]
    obstacle=base+resources["native"]["decode"]["peakBytes"]
    original_foundation=bounded(source["foundationBytes"],16*1024*1024)
    # The original foundation hash is reconstructed from the compact
    # visual layer and raw native sidecar. Charge two expanded copies
    # plus the compact visual input and decoded native records.
    reconstruct=base+2*original_foundation+resources["foundation"]["sourceBytes"]+\
        resources["native"]["sourceBytes"]+source["groundBoxes"]*64+source["airBoxes"]*80+CONTROL
    phases=dict(priorFusedPeak=fused["requestBytes"],outerRoadPeak=road,outerContextPeak=context,
                outerFoundationPeak=foundation,outerNativePeak=obstacle,
                foundationReconstructionPeak=reconstruct)
    request=max(final,*phases.values())
    return dict(finalBytes=final,requestBytes=request,gpuBufferModel=gpu,nativeMeasured=native,
                originalRequestBytes=old["requestBytes"],fusedRequestBytes=fused["requestBytes"],
                additionalOuterCharge=request-fused["requestBytes"],**phases,
                dominantPhase=max(phases,key=phases.get))


def audit(root,out):
    revision,entries=verified_tree(root)
    cells,budget,resources,metadata=resource_map(root,entries)
    scenarios=[]
    seen=set()
    for s in budget["scenarios"]:
        alignment,key=s["alignmentBytes"],s["keyAllowanceBytes"]
        require(alignment in ALIGNMENTS and key in KEY_ALLOWANCES and (alignment,key) not in seen,
                "entropy staging scenario")
        seen.add((alignment,key))
        old=rows_by_cell(s,"entropy staging prior cells")
        estimates={k:estimate(old[k],row,resources[k]) for k,row in cells.items()}
        halos=halo_analysis(estimates)
        hm={(h["x"],h["z"]):h for h in halos}
        nodes={k for k,h in hm.items() if h["status"]=="within-model"}
        edges=[transition(a,b,estimates,hm) for a,b in pairs(CARDINAL)]
        diagonals=[transition(a,b,estimates,hm) for a,b in pairs(DIAGONAL)]
        components=connected_components(nodes,edges,"overlapWithinModel")
        report=dict(alignmentBytes=alignment,keyAllowanceBytes=key,
            cellsWithinRequestModel=sum(v["requestBytes"]<=REQUEST_BUDGET for v in estimates.values()),
            halosWithinModel=len(nodes),maximumCellRequest=max(v["requestBytes"] for v in estimates.values()),
            maximumHaloPeak=max(h["scheduledPeakBytes"] for h in halos),
            maximumAddedOuterBytes=max(v["additionalOuterCharge"] for v in estimates.values()),
            cardinalOverlapEdges=sum(e["overlapWithinModel"] for e in edges),
            diagonalOverlapEdges=sum(e["overlapWithinModel"] for e in diagonals),
            largestOverlapComponent=len(components[0]) if components else 0,
            dominantPhases=dict(Counter(v["dominantPhase"] for v in estimates.values())),
            cells=[dict(x=k[0],z=k[1],**v) for k,v in sorted(estimates.items())],halos=halos)
        scenarios.append(report)
    require(len(seen)==9,"entropy staging scenario coverage")
    result=dict(schema=MODEL,status="diagnostic-only",sourceEntropySHA256=revision,
        sourceCompleteSHA256=EXPECTED,sourceBudgetSHA256=BUDGET_REVISION,
        residentBudgetBytes=HALO_BUDGET,requestBudgetBytes=REQUEST_BUDGET,
        columnScratchBytes=COLUMN_SCRATCH,zlibScratchBytes=ZLIB_SCRATCH,controlBytes=CONTROL,
        startupMetadata=metadata,scenarios=scenarios,limitations=[
            "modeled serial lifetimes, not measured allocator or process RSS",
            "full GPU and contact retained during outer read; no cache or concurrent decode",
            "prior fused and original validation phases retained",
            "metadata object allocations and Apple driver overhead need separate measurement",
            "no automatic runtime admission or budget increase"])
    out.parent.mkdir(parents=True,exist_ok=True)
    out.write_text(json.dumps(result,separators=(",",":"),allow_nan=False))
    print(json.dumps({k:v for k,v in result.items() if k!="scenarios"}))
    for s in scenarios:
        print(json.dumps({k:v for k,v in s.items() if k not in ("cells","halos")}))


if __name__=="__main__":
    p=argparse.ArgumentParser()
    p.add_argument("root",type=Path)
    p.add_argument("output",type=Path)
    a=p.parse_args()
    audit(a.root,a.output)
