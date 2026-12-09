"""Build a contact-only storage sidecar against the pinned complete world."""
import argparse
from collections import Counter
import json
import os
from pathlib import Path
import tempfile
import zlib

from package_v15_flat_layers import parent
from v15_contact_storage_codec import (
    encode,decode,require,MAX_FILE,MAX_RAW,BLOCK_TRIANGLES,
)
from v15_urban_sources import read_bytes,sha

SCHEMA="nyc-v15-contact-storage.v1"
COMPLETE="bb35e394a71106fbab149810c341e348379b21506b9f53230c355f8c8f5e763d"


def compress_size(data):
    # Compare the exact raw-DEFLATE stream used by a standard ZIP member.
    # ZIP container overhead and other members are deliberately excluded.
    codec=zlib.compressobj(9,zlib.DEFLATED,-15)
    return len(codec.compress(data)+codec.flush())


def package(root,out):
    m,rows=parent(root)
    require(not out.exists(),"contact storage output exists")
    out.parent.mkdir(parents=True,exist_ok=True)
    totals=Counter()
    entries=[]
    with tempfile.TemporaryDirectory(dir=out.parent) as temp:
        stage=Path(temp)/"Contacts"
        stage.mkdir()
        for (x,z),row in sorted(rows.items(),key=lambda p:(p[0][1],p[0][0])):
            name=f"{x}_{z}.tri"
            require(row["contactFile"]==name and row["contactBytes"]==row["contactTriangles"]*36,
                    "contact source receipt")
            source=read_bytes(root/"Contact"/name,row["contactBytes"],row["contactSHA256"],MAX_RAW)
            encoded=encode(source,x,z)
            decoded,blocks=decode(encoded,x,z)
            require(decoded==source and sha(decoded)==row["contactSHA256"],
                    "contact exact roundtrip")
            raw_deflate=compress_size(source)
            packed_deflate=compress_size(encoded)
            # A small file may be better kept in the original representation.
            # Choose by uncompressed size; report ZIP comparison separately.
            use_encoded=len(encoded)<len(source)
            selected=encoded if use_encoded else source
            filename=f"{x}_{z}.ctp" if use_encoded else name
            (stage/filename).write_bytes(selected)
            counts=Counter(str(b.mode) for b in blocks)
            entry=dict(x=x,z=z,status="admitted",terrainSHA256=row["terrainSHA256"],
                sourceRoadGeometrySHA256=row["roadGeometrySHA256"],sourceContactSHA256=row["contactSHA256"],
                sourceContactBytes=len(source),triangles=row["contactTriangles"],
                file=filename,mode="blocked" if use_encoded else "raw",bytes=len(selected),
                sha256=sha(selected),blocks=len(blocks) if use_encoded else 0,
                blockModes=dict(counts) if use_encoded else {},
                candidateBytes=len(encoded),sourceDeflateBytes=raw_deflate,
                selectedDeflateBytes=packed_deflate if use_encoded else raw_deflate)
            entries.append(entry)
            for key in ("sourceContactBytes","triangles","bytes","sourceDeflateBytes","selectedDeflateBytes","blocks"):
                totals[key]+=entry[key]
            totals["cells"]+=1
            totals["blockedCells"]+=int(use_encoded)
            for mode,count in entry["blockModes"].items():
                totals["blocksMode"+mode]+=count
        require(totals["cells"]==81 and totals["triangles"]==m["totals"]["contactTriangles"] and
                totals["sourceContactBytes"]==totals["triangles"]*36 and
                totals["bytes"]<totals["sourceContactBytes"],"contact storage complete accounting")
        receipt=dict(schema=SCHEMA,status="candidate-not-active",
            sourceCompleteSHA256=COMPLETE,sourceAuthoritySHA256=m["sourceAuthoritySHA256"],
            blockTriangles=BLOCK_TRIANGLES,maxFileBytes=MAX_FILE,totals=dict(totals),cells=entries,
            limitations=["storage representation only; expanded native allocation unchanged",
                         "original triangle order and binary32 coordinates preserved",
                         "raw DEFLATE level 9 comparison excludes ZIP metadata",
                         "not production activation or measured iPhone memory"])
        (stage/"contacts.json").write_text(json.dumps(receipt,separators=(",",":"),allow_nan=False))
        os.rename(stage,out)
    print(json.dumps({k:v for k,v in receipt.items() if k!="cells"}))


if __name__=="__main__":
    p=argparse.ArgumentParser()
    p.add_argument("root",type=Path)
    p.add_argument("output",type=Path)
    a=p.parse_args()
    package(a.root,a.output)
