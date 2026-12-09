"""Choose the smallest independently decodable representation per resource.

Use RFC1950 zlib streams for actual stored bytes, not a hypothetical ZIP
estimate. The outer envelope never changes decoded Metal/native ABI.
The source and column input trees stay immutable. Full original hashes
are independently checked before every storage choice.
"""
import argparse
from collections import Counter
import json
import os
from pathlib import Path
import tempfile
import zlib

from package_v15_column_install import read_tree,SOURCE_REVISION,SCHEMA as COLUMN_SCHEMA
from make_v15_contact_free_install import safe_path
from v15_column_storage_codec import decode as decode_column,MAX_FILE as MAX_COLUMN
from v15_urban_sources import sha

SCHEMA="nyc-v15-entropy-install.v1"
MAX_FILE=8*1024*1024
MODES=("raw","column","zlib-raw","zlib-column")
EXTENSIONS={"raw":"","column":".col","zlib-raw":".z","zlib-column":".col.z"}


def require(ok,label):
    if not ok:
        raise ValueError(label)


def valid_digest(value):
    return isinstance(value,str) and len(value)==64 and all(x in "0123456789abcdef" for x in value)


def strict_inflate(data,expected):
    require(type(expected) is int and 0<expected<=MAX_FILE and 0<len(data)<=MAX_FILE,
            "entropy inflate bounds")
    decoder=zlib.decompressobj(wbits=15)
    # Limit output *before* allocation can exceed the authenticated extent.
    output=decoder.decompress(data,expected+1)
    require(len(output)==expected and decoder.eof and not decoder.unused_data and
            not decoder.unconsumed_tail,"entropy inflate exact extent")
    require(not decoder.flush(),"entropy unexpected buffered data")
    return output


def compact_zlib(data):
    require(0<len(data)<=MAX_FILE,"entropy input extent")
    result=zlib.compress(data,level=9,wbits=15)
    return result


def decode_choice(mode,payload,source_size,intermediate_size):
    require(mode in MODES and 0<source_size<=MAX_FILE and 0<intermediate_size<=MAX_FILE,
            "entropy choice extent")
    if mode in ("zlib-raw","zlib-column"):
        intermediate=strict_inflate(payload,intermediate_size)
    else:
        intermediate=payload
        require(len(intermediate)==intermediate_size,"entropy intermediate extent")
    output=decode_column(intermediate) if mode in ("column","zlib-column") else intermediate
    require(len(output)==source_size,"entropy decoded extent")
    return output,intermediate


def choose(raw,column=None):
    candidates=[("raw",raw,raw),("zlib-raw",compact_zlib(raw),raw)]
    if column is not None:
        require(0<len(column)<len(raw) and decode_column(column)==raw,"entropy column source parity")
        candidates.extend((("column",column,column),("zlib-column",compact_zlib(column),column)))
    # Deterministic tie-break: raw, column, zlib-raw, zlib-column.
    mode,payload,intermediate=min(candidates,key=lambda row:(len(row[1]),MODES.index(row[0])))
    decoded,recovered=decode_choice(mode,payload,len(raw),len(intermediate))
    require(decoded==raw and recovered==intermediate,"entropy exact roundtrip")
    return mode,payload,intermediate,{m:len(p) for m,p,_ in candidates}


def load_column(root,source,entries):
    raw=(root/"column-install.json").read_bytes()
    require(0<len(raw)<=MAX_FILE,"entropy column manifest extent")
    m=json.loads(raw)
    require(m["schema"]==COLUMN_SCHEMA and m["status"]=="candidate-not-active" and
            m["sourceInstallSHA256"]==SOURCE_REVISION and m["sourceCompleteSHA256"]==source["sourceCompleteSHA256"]
            and m["contactStorageMode"]=="derived-from-road" and len(m["files"])==len(entries),
            "entropy column provenance")
    source_manifest=(root/"compact-install.json").read_bytes()
    require(sha(source_manifest)==SOURCE_REVISION,"entropy original manifest parity")
    result={}
    storage=set()
    totals=Counter()
    for r in m["files"]:
        path=safe_path(r["path"]).as_posix()
        name=safe_path(r["storage"]).as_posix()
        require(path in entries and path not in result and name not in storage,"entropy column duplicate")
        e=entries[path]
        require(r["category"]==e["category"] and r["sourceBytes"]==e["bytes"]
                and r["sourceSHA256"]==e["sha256"] and valid_digest(r["sha256"])
                and 0<r["bytes"]<=r["sourceBytes"],"entropy column identity")
        if r["mode"]=="column":
            require(name==path+".col" and r["bytes"]<r["sourceBytes"] and
                    r["category"] in ("compactRoad","compactFlat") and r["bytes"]<=MAX_COLUMN,
                    "entropy column format")
        else:
            require(r["mode"]=="raw" and name==path and r["bytes"]==r["sourceBytes"]
                    and r["sha256"]==r["sourceSHA256"],"entropy column raw identity")
        result[path]=r;storage.add(name)
        for key in ("sourceBytes","bytes","sourceDeflateBytes","storedDeflateBytes"):
            require(type(r[key]) is int and r[key]>0,"entropy column receipt")
            totals[key]+=r[key]
    actual=set()
    for p in root.rglob("*"):
        require(not p.is_symlink(),"entropy column symlink")
        if p.is_file():actual.add(p.relative_to(root).as_posix())
    require(actual==storage|{"column-install.json","compact-install.json"} and set(result)==set(entries)
            and all(m["totals"][k]==v for k,v in totals.items()),"entropy column coverage")
    return sha(raw),result


def build(source_root,column_root,out):
    source_raw,source,entries=read_tree(source_root)
    column_sha,columns=load_column(column_root,source,entries)
    require(not out.exists(),"entropy output exists")
    out.parent.mkdir(parents=True,exist_ok=True)
    totals=Counter()
    category={}
    modes=Counter()
    rows=[]
    with tempfile.TemporaryDirectory(dir=out.parent) as temporary:
        stage=Path(temporary)/"EntropyInstall"
        stage.mkdir()
        (stage/"compact-install.json").write_bytes(source_raw)
        for path,entry in sorted(entries.items()):
            raw=(source_root/path).read_bytes()
            require(len(raw)==entry["bytes"] and sha(raw)==entry["sha256"],"entropy original file digest")
            column_row=columns[path]
            prior=(column_root/column_row["storage"]).read_bytes()
            require(len(prior)==column_row["bytes"] and sha(prior)==column_row["sha256"],"entropy column file digest")
            if column_row["mode"]=="raw":
                require(prior==raw,"entropy column raw parity")
                column=None
            else:
                require(decode_column(prior)==raw,"entropy column exact parity")
                column=prior
            mode,payload,intermediate,sizes=choose(raw,column)
            require(len(payload)<=len(prior) and len(payload)<=len(raw),"entropy choice expands")
            name=path+EXTENSIONS[mode]
            target=stage/name
            target.parent.mkdir(parents=True,exist_ok=True)
            target.write_bytes(payload)
            row=dict(path=path,storage=name,category=entry["category"],mode=mode,
                     sourceBytes=len(raw),sourceSHA256=entry["sha256"],columnCandidateBytes=len(prior),
                     intermediateBytes=len(intermediate),intermediateSHA256=sha(intermediate),
                     bytes=len(payload),sha256=sha(payload),candidateBytes=sizes)
            rows.append(row)
            modes[mode]+=1
            for key in ("sourceBytes","columnCandidateBytes","bytes"):
                totals[key]+=row[key]
                category.setdefault(entry["category"],Counter())[key]+=row[key]
            category[entry["category"]]["files"]+=1
        require(len(rows)==612 and totals["sourceBytes"]==source["candidatePayloadBytes"]
                and totals["bytes"]<totals["columnCandidateBytes"]<=totals["sourceBytes"],
                "entropy total reduction")
        actual={p.relative_to(stage).as_posix() for p in stage.rglob("*") if p.is_file()}
        require(actual=={r["storage"] for r in rows}|{"compact-install.json"},"entropy output coverage")
        for r in rows:
            data=(stage/r["storage"]).read_bytes()
            require(len(data)==r["bytes"] and sha(data)==r["sha256"],"entropy output digest")
        receipt=dict(schema=SCHEMA,status="candidate-not-active",sourceInstallSHA256=SOURCE_REVISION,
            sourceColumnSHA256=column_sha,sourceCompleteSHA256=source["sourceCompleteSHA256"],
            contactStorageMode="derived-from-road",totals=dict(totals,files=len(rows)),
            categoryBytes={k:dict(v) for k,v in category.items()},modeCounts=dict(modes),
            maximumIntermediateBytes=max(r["intermediateBytes"] for r in rows),
            maximumDecodedBytes=max(r["sourceBytes"] for r in rows),files=rows,
            limitations=["actual per-file zlib storage, not an IPA or installed app measurement",
                         "decoded original resource ABI unchanged",
                         "strict extent and stored/intermediate/source SHA256 checks required",
                         "runtime staging and device acceptance required before selection"])
        report=json.dumps(receipt,separators=(",",":"),allow_nan=False).encode()
        (stage/"entropy-install.json").write_bytes(report)
        os.rename(stage,out)
    print(json.dumps({k:v for k,v in receipt.items() if k!="files"}))
    print("entropy install SHA256 "+sha(report))


if __name__=="__main__":
    p=argparse.ArgumentParser()
    for name in ("source","column","output"):p.add_argument(name,type=Path)
    a=p.parse_args()
    build(a.source,a.column,a.output)
