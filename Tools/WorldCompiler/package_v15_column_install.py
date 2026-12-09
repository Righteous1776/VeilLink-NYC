"""Wrap verified V15 install files in the smallest exact column representation.

Raw fallback is selected per file. Keep the original install manifest
as an authenticated description of the decoded virtual tree. No source
tree is modified. Ordinary ZIP member sizes are measured independently.
"""
import argparse
from collections import Counter
import json
import os
from pathlib import Path
import tempfile
import zlib

from make_v15_contact_free_install import safe_path
from package_v15_compact_install import EXPECTED,FACE_REVISION,FLAT_REVISION,BUDGET_REVISION
from v15_column_storage_codec import encode,decode,layout,require,MAX_FILE
from v15_urban_sources import sha

SCHEMA="nyc-v15-column-install.v1"
MAX_METADATA=8*1024*1024
SOURCE_REVISION="be4536735c726fb35229d8d414e399330a88488406cbb456c70df149f85db96a"
CATEGORIES={"compactRoad","compactFlat"}


def deflate_size(data):
    obj=zlib.compressobj(9,zlib.DEFLATED,-15)
    return len(obj.compress(data)+obj.flush())


def read_tree(root):
    raw=(root/"compact-install.json").read_bytes()
    require(0<len(raw)<=MAX_METADATA and sha(raw)==SOURCE_REVISION,"column install source manifest identity")
    m=json.loads(raw)
    require(m["schema"]=="nyc-v15-compact-install-candidate.v1"
            and m["status"]=="candidate-not-active"
            and m["sourceCompleteSHA256"]==EXPECTED
            and m["sourceFaceSHA256"]==FACE_REVISION
            and m["sourceFlatSHA256"]==FLAT_REVISION
            and m["sourceBudgetSHA256"]==BUDGET_REVISION
            and m.get("contactStorageMode")=="derived-from-road",
            "column install source identity")
    require(1<=len(m["files"])<=2000,"column install file count")
    entries={}
    categories=Counter()
    for entry in m["files"]:
        name=safe_path(entry["path"]).as_posix()
        require(name not in entries and name!="compact-install.json" and
                not name.endswith(".col") and 0<entry["bytes"]<=MAX_METADATA,
                "column install source entry")
        entries[name]=entry
        categories[entry["category"]]+=entry["bytes"]
    actual=set()
    for path in root.rglob("*"):
        require(not path.is_symlink(),"column install source symlink")
        if path.is_file():actual.add(path.relative_to(root).as_posix())
    require(actual==set(entries)|{"compact-install.json"} and
            dict(categories)==m["categoryBytes"] and sum(categories.values())==m["candidatePayloadBytes"],
            "column install source accounting")
    return raw,m,entries


def build(root,out):
    raw,source,entries=read_tree(root)
    require(not out.exists(),"column install output exists")
    out.parent.mkdir(parents=True,exist_ok=True)
    totals=Counter()
    category={}
    blocks=Counter()
    output=[]
    selected=Counter()
    with tempfile.TemporaryDirectory(dir=out.parent) as temporary:
        stage=Path(temporary)/"ColumnInstall"
        stage.mkdir()
        # Exact source manifest stays visible, allowing independent
        # existing readers to authenticate the expanded tree.
        (stage/"compact-install.json").write_bytes(raw)
        for name,entry in sorted(entries.items()):
            data=(root/name).read_bytes()
            require(len(data)==entry["bytes"] and sha(data)==entry["sha256"],"column source file digest")
            label=entry["category"]
            old_zip=deflate_size(data)
            mode="raw"
            packed=data
            stats={}
            if label in CATEGORIES:
                info=layout(data)
                require((label=="compactRoad" and info.kind==1 and name.endswith(".fcr")) or
                        (label=="compactFlat" and info.kind==2 and name.endswith(".flt")),"column visual source type")
                candidate,counts=encode(data)
                require(decode(candidate)==data,"column Python exact source roundtrip")
                blocks.update(counts)
                if len(candidate)<len(data):
                    mode="column"
                    packed=candidate
                    stats={k:v for k,v in counts.items() if v}
            storage=name+(".col" if mode=="column" else "")
            new_zip=deflate_size(packed) if mode=="column" else old_zip
            path=stage/storage
            path.parent.mkdir(parents=True,exist_ok=True)
            path.write_bytes(packed)
            row=dict(path=name,storage=storage,category=label,mode=mode,
                     sourceBytes=len(data),sourceSHA256=entry["sha256"],
                     bytes=len(packed),sha256=sha(packed),blockModes=stats,
                     sourceDeflateBytes=old_zip,storedDeflateBytes=new_zip)
            output.append(row)
            selected[mode]+=1
            for k in ("sourceBytes","bytes","sourceDeflateBytes","storedDeflateBytes"):
                totals[k]+=row[k]
                category.setdefault(label,Counter())[k]+=row[k]
            category[label]["files"]+=1
            category[label]["columnFiles"]+=int(mode=="column")
        require(totals["sourceBytes"]==source["candidatePayloadBytes"] and
                totals["bytes"]<totals["sourceBytes"] and selected["column"]>0,
                "column install reduction")
        require(category["compactRoad"]["files"]==359 and category["compactFlat"]["files"]==162,
                "column install visual coverage")
        actual={p.relative_to(stage).as_posix() for p in stage.rglob("*") if p.is_file()}
        require(actual=={r["storage"] for r in output}|{"compact-install.json"},"column install final coverage")
        for r in output:
            stored=(stage/r["storage"]).read_bytes()
            require(len(stored)==r["bytes"] and sha(stored)==r["sha256"],"column install stored digest")
        report=dict(schema=SCHEMA,status="candidate-not-active",sourceInstallSHA256=sha(raw),
            sourceCompleteSHA256=EXPECTED,contactStorageMode=source.get("contactStorageMode","stored"),
            maxDecodedFileBytes=max(r["sourceBytes"] for r in output),
            totals=dict(totals,files=len(output),columnFiles=selected["column"],rawFiles=selected["raw"]),
            categoryBytes={k:dict(v) for k,v in category.items()},evaluatedBlockModes=dict(blocks),
            files=output,limitations=[
                "outer storage only; decoded GPU and collision ABI unchanged",
                "DEFLATE estimates exclude ZIP metadata and outer manifest overhead",
                "compressed files need new bounded runtime reader before use",
                "no installed application or device memory claim"])
        receipt=json.dumps(report,separators=(",",":"),allow_nan=False).encode()
        (stage/"column-install.json").write_bytes(receipt)
        os.rename(stage,out)
    print(json.dumps({k:v for k,v in report.items() if k!="files"}))
    print("column install manifest SHA256 "+sha(receipt))


if __name__=="__main__":
    p=argparse.ArgumentParser()
    p.add_argument("root",type=Path)
    p.add_argument("output",type=Path)
    a=p.parse_args()
    build(a.root,a.output)
