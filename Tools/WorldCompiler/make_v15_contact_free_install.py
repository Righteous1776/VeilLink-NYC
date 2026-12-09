"""Remove independently reconstructible contact storage from a verified install candidate.

This is a storage experiment, not runtime authorization. The reader derives
exact native bytes from the face pages and verifies the original contact hash.
The original standalone tree remains intact.
"""
import argparse
from collections import Counter
import json
import os
from pathlib import Path,PurePosixPath
import tempfile

from analyze_v15_complete_stream_residency import halo_analysis
from assemble_v15_road_ground_authority import rows_by_cell
from compile_v15_complete_urban import HALO_BUDGET,REQUEST_BUDGET
from package_v15_compact_install import (
    Tree,SCHEMA,EXPECTED,FACE_REVISION,FLAT_REVISION,CONTACT_REVISION,BUDGET_REVISION,
    pinned,require,
)
from v15_urban_sources import sha

CONTACT_PREFIX="V15CompactUrban/Contacts/"


def safe_path(value):
    require(isinstance(value,str) and value and "\\" not in value,"contact-free path")
    p=PurePosixPath(value)
    require(not p.is_absolute() and ".." not in p.parts and "." not in p.parts
            and p.as_posix()==value,"contact-free path normalization")
    return p


def audit_source(root):
    raw=(root/"compact-install.json").read_bytes()
    require(0<len(raw)<=8*1024*1024,"contact-free receipt extent")
    m=json.loads(raw)
    require(m["schema"]==SCHEMA and m["status"]=="candidate-not-active"
            and m["sourceCompleteSHA256"]==EXPECTED and m["sourceFaceSHA256"]==FACE_REVISION
            and m["sourceFlatSHA256"]==FLAT_REVISION and m["sourceContactStorageSHA256"]==CONTACT_REVISION
            and m["sourceBudgetSHA256"]==BUDGET_REVISION and m.get("contactStorageMode","stored")=="stored",
            "contact-free immutable source")
    require(1<=len(m["files"])<=2000,"contact-free file count")
    files={}
    categories=Counter()
    for e in m["files"]:
        name=safe_path(e["path"]).as_posix()
        require(name not in files and name!="compact-install.json","contact-free duplicate file")
        p=root/name
        require(p.is_file() and not p.is_symlink() and 0<e["bytes"]<=8*1024*1024,
                "contact-free source extent")
        data=p.read_bytes()
        require(len(data)==e["bytes"] and sha(data)==e["sha256"],"contact-free source digest")
        files[name]=e
        categories[e["category"]]+=e["bytes"]
    for p in root.rglob("*"):
        require(not p.is_symlink(),"contact-free source symlink")
    actual={p.relative_to(root).as_posix() for p in root.rglob("*") if p.is_file()}
    require(actual==set(files)|{"compact-install.json"} and dict(categories)==m["categoryBytes"]
            and sum(categories.values())==m["candidatePayloadBytes"],"contact-free source accounting")
    return raw,m,files


def fused_estimate(previous,source):
    n=source["contactBytes"]
    require(type(n) is int and 0<n<=131072*36 and n==source["contactTriangles"]*36,
            "contact-free model source extent")
    phases=("roadDecodePeak","legacyLayerPeak","nativeInstallPeak","flatDecodePeak")
    require(previous["finalBytes"]>0 and previous["requestBytes"]==max(
            previous["finalBytes"],*(previous[k] for k in phases)),"contact-free prior phases")
    # The old road decoder already charges a page-local contact buffer.
    # Retaining the reconstructed full cell adds one raw contact payload.
    # Keep every old phase; do not claim savings in RSS without measuring.
    fused=previous["roadDecodePeak"]+n
    return dict(finalBytes=previous["finalBytes"],
                requestBytes=max(previous["requestBytes"],fused),
                priorRequestBytes=previous["requestBytes"],
                additionalContactBytes=n,fusedRoadPeak=fused)


def model(root):
    _,complete=pinned(root/"V15CompleteUrban/complete.json",EXPECTED)
    _,prior=pinned(root/"V15CompactUrban/Budget/receipt.json",BUDGET_REVISION)
    rows=rows_by_cell(complete,"contact-free source cells")
    reports=[]
    seen=set()
    for s in prior["scenarios"]:
        identity=s["alignmentBytes"],s["keyAllowanceBytes"]
        require(identity not in seen,"contact-free duplicate model")
        seen.add(identity)
        old=rows_by_cell(s,"contact-free previous model")
        current={k:fused_estimate(old[k],r) for k,r in rows.items()}
        halos=halo_analysis(current)
        reports.append(dict(alignmentBytes=identity[0],keyAllowanceBytes=identity[1],
            cellsWithinRequestModel=sum(v["requestBytes"]<=REQUEST_BUDGET for v in current.values()),
            halosWithinModel=sum(h["status"]=="within-model" for h in halos),
            maximumRequest=max(v["requestBytes"] for v in current.values()),
            maximumHaloPeak=max(h["scheduledPeakBytes"] for h in halos),
            cells=[dict(x=k[0],z=k[1],**v) for k,v in sorted(current.items())],
            halos=halos))
    require(len(seen)==9,"contact-free scenario coverage")
    return dict(schema="nyc-v15-contact-free-staging-model.v1",status="diagnostic-only",
        sourceBudgetSHA256=BUDGET_REVISION,globalBudgetBytes=HALO_BUDGET,requestBudgetBytes=REQUEST_BUDGET,
        scenarios=reports,limitations=[
            "prior phases retained; fused road phase adds full expanded contact bytes",
            "modeled rather than measured Apple allocation, no runtime admission",
            "no collision or visual data change"])


def build(root,out,model_path):
    raw,m,files=audit_source(root)
    report=model(root)
    require(not out.exists() and not model_path.exists(),"contact-free output exists")
    removed={k:v for k,v in files.items() if k.startswith(CONTACT_PREFIX)}
    require(len(removed)==82 and CONTACT_PREFIX+"contacts.json" in removed,
            "contact-free source coverage")
    manifest_raw,contacts=pinned(root/CONTACT_PREFIX/"contacts.json",CONTACT_REVISION)
    entries=rows_by_cell(contacts,"contact-free contacts")
    require({CONTACT_PREFIX+r["file"] for r in entries.values()}==
            set(removed)-{CONTACT_PREFIX+"contacts.json"},"contact-free source contact filenames")
    for r in entries.values():
        e=removed[CONTACT_PREFIX+r["file"]]
        require(e["bytes"]==r["bytes"] and e["sha256"]==r["sha256"],
                "contact-free source contact identity")
    saved=sum(v["bytes"] for v in removed.values())
    out.parent.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out.parent) as tmp:
        stage=Path(tmp)/"NativeWorld"
        stage.mkdir()
        tree=Tree(stage)
        for name,row in sorted(files.items()):
            if name in removed:continue
            tree.write(name,(root/name).read_bytes(),row["category"])
        tree.finish()
        size=sum(tree.totals.values())
        require(size+saved==m["candidatePayloadBytes"],"contact-free saved bytes")
        result=dict(m,contactStorageMode="derived-from-road",sourceStandaloneSHA256=sha(raw),
            previousStandalonePayloadBytes=m["candidatePayloadBytes"],omittedStoredContactBytes=saved,
            candidatePayloadBytes=size,categoryBytes=dict(tree.totals),
            files=[tree.files[k] for k in sorted(tree.files)],
            limitations=["no stored collision files; exact contact reconstructed from authenticated road pages",
                         "runtime remains gated by separately validated staging and native ownership",
                         "source standalone resource tree unmodified",
                         "not an IPA or installed application size"])
        receipt=json.dumps(result,separators=(",",":"),allow_nan=False).encode()
        (stage/"compact-install.json").write_bytes(receipt)
        os.rename(stage,out)
    model_path.parent.mkdir(parents=True,exist_ok=True)
    model_path.write_text(json.dumps(report,separators=(",",":"),allow_nan=False))
    print(json.dumps({k:v for k,v in result.items() if k!="files"}))
    for s in report["scenarios"]:
        print(json.dumps({k:v for k,v in s.items() if k not in ("cells","halos")}))
    print("contact-free install SHA256 "+sha(receipt))


if __name__=="__main__":
    p=argparse.ArgumentParser()
    for name in ("root","output","model"):p.add_argument(name,type=Path)
    a=p.parse_args()
    build(a.root,a.output,a.model)
