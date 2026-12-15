#!/usr/bin/env python3
"""Source-emission semantic partition, bound to exact retained foundation bytes.

Pad top, skirt and building are recorded by the original generator, not
inferred from colour, winding or elevation. This sidecar is a candidate
classification only, never ground admission or a precedence rule.
"""
from collections import Counter
import argparse
import hashlib
import json
from pathlib import Path
import stat
import struct

SCHEMA = "nyc-v15-foundation-emission-semantics.v1"
PIN = "17d5e962d215919034c504683c9f6eca072f78d2c40721459255bc28f80297fd"
TAGS = ("pad", "skirt", "building")
MAX_JSON = 64 * 1024 * 1024
MAX_PAYLOAD = 8 * 1024 * 1024


def require(ok, message):
    if not ok:
        raise ValueError(message)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def canonical(value):
    return json.dumps(value, sort_keys=True, separators=(",", ":"), allow_nan=False).encode()


def read(path, maximum):
    path = Path(path)
    info = path.lstat()
    require(stat.S_ISREG(info.st_mode) and 0 < info.st_size <= maximum,
            "regular bounded input: "+path.name)
    data = path.read_bytes()
    require(len(data) == info.st_size, "changed input extent")
    return data


def unique(pairs):
    out = {}
    for key, value in pairs:
        require(key not in out, "duplicate key")
        out[key] = value
    return out


def load(data):
    def invalid(value):
        raise ValueError("nonfinite JSON")
    return json.loads(data, object_pairs_hook=unique, parse_constant=invalid)


def row_key(row):
    x,z = row["x"],row["z"]
    require(type(x) is int and type(z) is int and -24<=x<24 and -24<=z<24,
            "cell coordinate")
    return x,z


def manifest_rows(manifest):
    require(manifest["schema"]=="nyc-v15-regional-foundation-candidate.v1" and
            manifest["status"]=="candidate-not-active" and
            manifest["runtimeQualifiedCells"]==[], "foundation scope")
    rows = {row_key(r):r for r in manifest["cells"]}
    require(len(rows)==len(manifest["cells"])==manifest["summary"]["cells"] and
            0<len(rows)<=2304, "cell census")
    return rows


def verify_cell(row, raw, runs):
    x,z = row_key(row)
    n = row["triangles"]
    require(type(n) is int and 0<=n<=131072 and len(raw)==row["bytes"] and
            sha(raw)==row["sha256"], "original cell digest")
    magic,a,b,faces,g,air,building,pad=struct.unpack_from("<8sii5I",raw)
    require((magic,a,b,faces,building,pad)==
            (b"NYCFND01",x,z,n,row["buildingTriangles"],row["padTriangles"]) and
            g==len(row["groundIDs"]) and air==len(row["airIDs"]) and
            len(raw)==36+n*48+24*g+32*air and n==building+pad,
            "original header and extent")
    require(len(runs)<=n, "run extent")
    cursor=0
    counts=Counter()
    groups=set(row["groupIDs"])
    last_group=-1
    previous=None
    hashes={tag:hashlib.sha256() for tag in TAGS}
    for run in runs:
        require(type(run) in (list,tuple) and len(run)==4, "run record")
        group,tag,first,count=run
        require(type(group) is int and group in groups and group>=last_group and tag in TAGS and
                type(first) is int and type(count) is int and first==cursor and
                0<count<=n-cursor and previous!=(group,tag), "ordered semantic partition")
        payload=raw[36+first*48:36+(first+count)*48]
        hashes[tag].update(payload)
        counts[tag]+=count
        cursor+=count
        previous=(group,tag)
        last_group=group
    require(cursor==n and counts["building"]==building and
            counts["pad"]+counts["skirt"]==pad, "original class census")
    return dict(x=x,z=z,sourceCellSHA256=row["sha256"],
                sourceTerrainSHA256=row["sourceTerrainSHA256"],
                triangles=n,runs=[list(r) for r in runs],
                counts={tag:counts[tag] for tag in TAGS},
                classSHA256={tag:hashes[tag].hexdigest() for tag in TAGS})


def capture(root,manifest,cells,output):
    """Called only by the generator after original payloads are emitted."""
    root=Path(root)
    raw=read(root/"regional-foundations.json",MAX_JSON)
    # JSON normalizes generator tuples to arrays. Compare canonical JSON
    # rather than Python container types; the original manifest digest and
    # full retained file equality remain independently required.
    require(canonical(load(raw))==canonical(manifest),"emission manifest mismatch")
    rows=manifest_rows(manifest)
    require(set(cells)==set(rows),"emission cell census")
    entries=[]
    totals=Counter()
    for key,row in sorted(rows.items()):
        cell=cells[key]
        original=read(root/"Cells"/row["file"],MAX_PAYLOAD)
        require(bytes(cell.visual)==original[36:36+row["triangles"]*48],
                "emitted visual byte mismatch")
        entry=verify_cell(row,original,cell.semantic_runs)
        require(all(entry["counts"][tag]==cell.counters[tag] for tag in TAGS),
                "emission counters disagree")
        entries.append(entry)
        totals.update(entry["counts"])
    result=dict(schema=SCHEMA,sourceFoundationSHA256=sha(raw),
                sourceTerrainSHA256=manifest["sourceTerrainSHA256"],
                sourceDomainsSHA256=manifest["sourceDomainsSHA256"],
                cells=entries,totals={tag:totals[tag] for tag in TAGS},
                sourceEmissionCaptured=True,retainedReplayVerified=False,
                padPrecedenceQualified=False,runtimeQualifiedCells=[],
                defaultActivation=False,actualIPA=False,releaseAccepted=False)
    with Path(output).open("xb") as f:
        f.write(canonical(result))
    return result


def verify_retained(retained,regenerated,sidecar,*,expected_pin=PIN):
    """Exact original manifest + every original payload must match.

    A changed compiler/geometry dependency may fail the reproduction.
    Do not re-pin or accept a merely similar output.
    """
    retained,regenerated=Path(retained),Path(regenerated)
    old=read(retained/"regional-foundations.json",MAX_JSON)
    fresh=read(regenerated/"regional-foundations.json",MAX_JSON)
    require(sha(old)==expected_pin and old==fresh, "retained manifest reproduction")
    manifest=load(old)
    rows=manifest_rows(manifest)
    report=load(read(sidecar,MAX_JSON))
    require(report["schema"]==SCHEMA and report["sourceFoundationSHA256"]==expected_pin and
            report["sourceTerrainSHA256"]==manifest["sourceTerrainSHA256"] and
            report["sourceDomainsSHA256"]==manifest["sourceDomainsSHA256"] and
            report["sourceEmissionCaptured"] is True and report["retainedReplayVerified"] is False and
            report["padPrecedenceQualified"] is False and report["runtimeQualifiedCells"]==[] and
            report["defaultActivation"] is False and report["actualIPA"] is False and
            report["releaseAccepted"] is False, "semantic sidecar scope")
    entries={row_key(row):row for row in report["cells"]}
    require(len(entries)==len(report["cells"]) and set(entries)==set(rows),"sidecar cell census")
    mass=read(retained/"massing.bin",MAX_PAYLOAD)
    require(mass==read(regenerated/"massing.bin",MAX_PAYLOAD) and
            sha(mass)==manifest["translatedMassingSHA256"],"original massing replay")
    totals=Counter()
    for key,row in sorted(rows.items()):
        require(row["file"]==f"{key[0]}_{key[1]}.fnd","cell filename")
        a=read(retained/"Cells"/row["file"],MAX_PAYLOAD)
        b=read(regenerated/"Cells"/row["file"],MAX_PAYLOAD)
        require(a==b,"exact cell reproduction")
        expected=verify_cell(row,a,entries[key]["runs"])
        require(expected==entries[key],"sidecar cell identity")
        totals.update(expected["counts"])
    require(dict(totals)==report["totals"] and
            sum(totals.values())==manifest["summary"]["triangles"],"semantic totals")
    return dict(schema=SCHEMA,sourceFoundationSHA256=expected_pin,
                sidecarSHA256=sha(read(sidecar,MAX_JSON)),cells=len(rows),
                totals=dict(totals),originalPayloadsIdentical=True,
                sourceEmissionCaptured=True,retainedReplayVerified=True,
                padPrecedenceQualified=False,runtimeQualifiedCells=[],
                defaultActivation=False,actualIPA=False,releaseAccepted=False)


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("retained",type=Path)
    p.add_argument("regenerated",type=Path)
    p.add_argument("sidecar",type=Path)
    p.add_argument("--output",required=True,type=Path)
    a=p.parse_args()
    result=verify_retained(a.retained,a.regenerated,a.sidecar)
    with a.output.open("xb") as f:
        f.write(canonical(result))
    print(json.dumps(result,sort_keys=True),flush=True)


if __name__=="__main__":
    main()
