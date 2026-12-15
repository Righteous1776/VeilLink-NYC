#!/usr/bin/env python3
"""Stage the exact compact regional visual candidate for native consumers.

The source-road ancestry manifests are required; their original per-page
visual files are NOT copied into the candidate. They remain in the existing
immutable producer artifacts. This directory is not the default world,
an app bundle, an IPA, or a license/dependency closure certificate.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import stat
import struct
import tempfile

import v15_regional_page_storage as codec
from v15_regional_terrain_storage import (
    MANIFEST_PIN, VERIFICATION_PIN, PARENT_PIN, DOMAIN,
)
from v15_regional_terrain_storage import open_terrain
from v15_regional_page_storage import open_source

SCHEMA = "nyc-v15-regional-compact-candidate.v1"
ROAD_PINS = {
    "nw": "0887a24dd88dec77ad9607b43e2c7853d51dd69b9f5c85bc5f455df30567682d",
    "ne": "ee7eec3c31b730f539c877b6496f1fe55bc7423472eceee78f1408cf35511ce2",
    "sw": "f202768a8d9d369d65a011c2a30e729e66a472ff651d1ff226da85954ce256d0",
    "se": "0c5cc64bcd2771345bde14830e6d2e6488becaae64c7970794742f875ce7a3da",
}
FOUNDATION_PIN = "17d5e962d215919034c504683c9f6eca072f78d2c40721459255bc28f80297fd"
STATIC_PIN = "9e250ad9df8f09d21c7c22cbdb5fc83332cd85ff83a4140b9b8491c34c2218b6"
FOUNDATION_TOTALS = {
    "triangles": 1889963, "groundMemberships": 17173, "airMemberships": 19918,
    "groups": 5385, "components": 13133, "cells": 1771, "sourceComponents": 21448,
    "sourceGroups": 7511, "heldGroups": 2126,
}
MAX_JSON = 64 * 1024 * 1024
CHUNK = 1024 * 1024
FND_HEADER = struct.Struct("<8siiIIIII")
PRIMARY = {(x, z) for x in range(-5, 6) for z in range(-5, 5)}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def canonical(value):
    return json.dumps(value, sort_keys=True, separators=(",", ":"),
                      ensure_ascii=False, allow_nan=False).encode()


def root_dir(path):
    path = Path(path)
    require(stat.S_ISDIR(path.lstat().st_mode), "real directory required: "+str(path))
    return path


def hash_file(path):
    path = Path(path)
    info = path.lstat()
    require(stat.S_ISREG(info.st_mode), "regular file required: "+path.name)
    result = hashlib.sha256()
    count = 0
    with path.open("rb") as stream:
        before = os.fstat(stream.fileno())
        require((before.st_dev,before.st_ino,before.st_size)==
                (info.st_dev,info.st_ino,info.st_size),"file changed before read")
        while data := stream.read(CHUNK):
            result.update(data)
            count += len(data)
        after = os.fstat(stream.fileno())
        require((after.st_size,after.st_mtime_ns,after.st_ctime_ns)==
                (before.st_size,before.st_mtime_ns,before.st_ctime_ns),
                "file changed during read")
    require(count == info.st_size, "file extent")
    return count, result.hexdigest()


def json_file(path, pin=None, limit=MAX_JSON):
    raw = codec.bounded(path, limit, pin)
    return raw, codec.parse_json(raw)


def copy_file(source, dest, expected_size=None, expected_sha=None):
    size, sha = hash_file(source)
    require(expected_size is None or size == expected_size, "copy source extent")
    require(expected_sha is None or sha == expected_sha, "copy source pin")
    dest.parent.mkdir(parents=True, exist_ok=True)
    require(not dest.exists(), "duplicate candidate destination")
    with source.open("rb") as src, dest.open("xb") as dst:
        shutil.copyfileobj(src, dst, CHUNK)
    require(hash_file(dest) == (size, sha), "copy byte parity")
    return size


def compact_replay(source, directory, *, allow_predictive=False):
    """Authenticate every logical page through the original manifest pin."""
    if allow_predictive:
        from v15_predictive_page_storage import Reader
        reader = Reader(directory/source.payload_name, source)
    else:
        reader = codec.Reader(directory/source.payload_name, source)
    result = hashlib.sha256()
    count = 0
    with reader.path.open("rb") as stream:
        for page in source.pages:
            data = reader.read(stream, page)
            result.update(data)
            count += 1
    require(count == len(source.pages), "all pages replayed")
    return dict(logicalBytes=source.size, storedBytes=reader.size, pages=count,
                logicalSHA256=result.hexdigest(), packed=bool(reader.rows))


def copy_transport(source, directory, target, *, allow_predictive=False):
    # Verify from the final staged bytes, not from a producer receipt.
    for name, data in source.metadata:
        copy_file(directory/name, target/name, len(data), codec.sha(data))
    copy_file(directory/source.payload_name, target/source.payload_name)
    return compact_replay(source, target, allow_predictive=allow_predictive)


def verify_road_ancestry(raw, sector, terrain, faces, original):
    expected_sha = ROAD_PINS[sector]
    require(codec.sha(raw) == expected_sha, "source road manifest pin")
    m = codec.parse_json(raw)
    require(m["schema"] == "nyc-v15-regional-classified-roads.v1" and
            m["status"] == "candidate-not-active" and m["sector"] == sector and
            m["sourceTerrainSHA256"] == MANIFEST_PIN and
            m["sourceTerrainVerificationSHA256"] == VERIFICATION_PIN and
            m["sourceStaticSHA256"] == STATIC_PIN and
            m["runtimeQualifiedCells"] == [], "road ancestry")
    require(m["sourceStaticIndexSHA256"] == codec.sha(original), "static index pin")
    index = codec.parse_json(original)
    require(index["schema"] == "nyc-native-static.v1" and
            index["binarySHA256"] == STATIC_PIN and
            index["materialProtocol"]["sha256"] == m["sourceMaterialSHA256"] and
            index["attributeProtocol"]["sha256"] == m["sourceAttributesSHA256"],
            "original static material ancestry")
    fm = codec.parse_json(faces.manifest)
    require(fm["sourceRoadSHA256"] == expected_sha and
            fm["sourceTerrainSHA256"] == MANIFEST_PIN,
            "face manifest source link")
    require(codec.parse_json(faces.materials)==index["materialProtocol"]["materials"],
            "exact original material table")
    a = {(r["x"],r["z"]):r for r in m["cells"]}
    b = {(r["x"],r["z"]):r for r in fm["cells"]}
    require(len(a)==len(b)==len(m["cells"])==len(fm["cells"])==576 and
            a.keys()==b.keys(), "complete road and face census")
    admitted=set()
    for key,row in a.items():
        face=b[key]
        require(key in DOMAIN and row["status"]==face["status"] and
                row.get("sourceMeshSHA256")==face.get("sourceMeshSHA256")==terrain.get(key) and
                row.get("sourceCellSHA256")==face.get("sourceCellSHA256"),
                "cell ancestry")
        if row["status"]=="review":
            require(row.get("reason")==face.get("reason") and
                    "pages" not in row and "pages" not in face,"held source cell")
            continue
        require(row["status"]=="classified-candidate" and key not in PRIMARY and
                row["triangles"]==face["triangles"] and
                row["contactTriangles"]==face["contactCandidates"] and
                row["geometrySHA256"]==face["sourceWorldGeometrySHA256"] and
                len(row["pages"])==len(face["pages"]),"classified road receipt")
        for old,new in zip(row["pages"],face["pages"]):
            require(all(old[k]==new[k] for k in ("page","firstTriangle","triangles")) and
                    old["geometrySHA256"]==new["sourceGeometrySHA256"] and
                    old["materialSHA256"]==new["sourceMaterialSHA256"] and
                    old["attributeSHA256"]==new["sourceAttributeSHA256"],
                    "original page receipt")
        admitted.add(key)
    require(len(admitted)==m["admittedCells"]==fm["totals"]["cells"], "road count")
    return admitted


def sorted_ids(values):
    return (isinstance(values,list) and len(values)<=8000 and
            all(type(x) is int and 0<=x<1000000 for x in values) and
            all(a<b for a,b in zip(values,values[1:])))


def foundation_inventory(source, target, terrain):
    """Preserve every original foundation file, including nonvisual suffixes."""
    raw,m=json_file(source/"regional-foundations.json",FOUNDATION_PIN)
    proof,v=json_file(source/"verification.json",limit=65536)
    require(m["schema"]=="nyc-v15-regional-foundation-candidate.v1" and
            m["status"]=="candidate-not-active" and
            m["sourceTerrainSHA256"]==MANIFEST_PIN and
            m["sourceTerrainVerificationSHA256"]==VERIFICATION_PIN and
            m["sourceStaticSHA256"]==STATIC_PIN and m["summary"]==FOUNDATION_TOTALS and
            m["runtimeQualifiedCells"]==[],"foundation source identity")
    require(v["schema"]=="nyc-v15-regional-foundation-verification.v1" and
            v["status"]=="foundation-candidate-verified" and
            v["sourceFoundationSHA256"]==FOUNDATION_PIN and
            v["sourceTerrainSHA256"]==MANIFEST_PIN and v["totals"]==FOUNDATION_TOTALS and
            v["runtimeQualifiedCells"]==[],"foundation proof")
    copy_file(source/"regional-foundations.json",target/"regional-foundations.json",
              len(raw),FOUNDATION_PIN)
    copy_file(source/"verification.json",target/"verification.json",len(proof),codec.sha(proof))
    seen,components,groups=set(),set(),set()
    names=set()
    faces=ground=air=0
    for row in m["cells"]:
        x,z=row["x"],row["z"]
        key=(x,z)
        require(key in DOMAIN and key not in PRIMARY and key not in seen and
                row["sourceTerrainSHA256"]==terrain.get(key),"foundation terrain join")
        seen.add(key)
        name=f"{x}_{z}.fnd"
        require(row["file"]==name and name not in names,"foundation filename")
        names.add(name)
        n,b,p=(row[k] for k in ("triangles","buildingTriangles","padTriangles"))
        g,a,ids=(row[k] for k in ("groundIDs","airIDs","groupIDs"))
        require(type(n) is int and type(b) is int and type(p) is int and
                0<=b<=n<=131072 and p==n-b and sorted_ids(g) and sorted_ids(a) and
                sorted_ids(ids) and ids and set(g).issubset(a),"foundation receipt")
        expected=36+n*48+len(g)*24+len(a)*32
        require(row["bytes"]==expected<=8*1024*1024 and codec.valid_digest(row["sha256"]),
                "foundation extent")
        src=source/"Cells"/name
        dst=target/"Cells"/name
        copy_file(src,dst,expected,row["sha256"])
        with dst.open("rb") as stream:
            require(FND_HEADER.unpack(stream.read(FND_HEADER.size))==
                    (b"NYCFND01",x,z,n,len(g),len(a),b,p),"foundation binary identity")
        faces+=n;ground+=len(g);air+=len(a);components.update(a);groups.update(ids)
    require(len(seen)==FOUNDATION_TOTALS["cells"] and faces==FOUNDATION_TOTALS["triangles"] and
            ground==FOUNDATION_TOTALS["groundMemberships"] and
            air==FOUNDATION_TOTALS["airMemberships"] and
            len(components)==FOUNDATION_TOTALS["components"] and
            len(groups)==FOUNDATION_TOTALS["groups"],"complete foundation census")
    require({p.name for p in root_dir(source/"Cells").iterdir()}==names,
            "unexpected foundation payload")
    return seen


def inventory(root):
    members=[]
    for directory,dirs,files in os.walk(root,followlinks=False):
        dirs.sort();files.sort()
        for name in dirs:
            root_dir(Path(directory)/name)
        for name in files:
            path=Path(directory)/name
            count,sha=hash_file(path)
            members.append(dict(path=path.relative_to(root).as_posix(),bytes=count,sha256=sha))
    return sorted(members,key=lambda x:x["path"])


def stage(inputs,destination,*,allow_predictive=False):
    """Required input subdirectories: Terrain, RoadAncestry/{sector},
    RoadVisual/{sector}, Foundations and world-static.index.json.
    Producer source directories may contain original pages; do not copy them.
    """
    inputs=root_dir(inputs)
    destination=Path(destination)
    require(not destination.exists() and not destination.is_symlink(),"candidate output exists")
    require(not destination.resolve().is_relative_to(inputs.resolve()),"candidate nested in source")
    destination.parent.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=destination.parent) as tmp:
        out=Path(tmp)/"candidate"
        out.mkdir()
        terrain_source=open_terrain(root_dir(inputs/"Terrain"),raw_payload=False)
        terrain={page.key:page.digest for page in terrain_source.pages}
        reports={"terrain":copy_transport(terrain_source,inputs/"Terrain",out/"Terrain",allow_predictive=allow_predictive)}
        original,_=json_file(inputs/"world-static.index.json")
        copy_file(inputs/"world-static.index.json",out/"world-static.index.json",
                  len(original),codec.sha(original))
        road_cells=set()
        source_payload=0
        for sector in sorted(ROAD_PINS):
            face_dir=root_dir(inputs/"RoadVisual"/sector)
            ancestry=root_dir(inputs/"RoadAncestry"/sector)
            faces=open_source(face_dir,sector,raw_payload=False)
            raw,_=json_file(ancestry/"regional-roads.json",ROAD_PINS[sector])
            admitted=verify_road_ancestry(raw,sector,terrain,faces,original)
            require(not road_cells.intersection(admitted),"overlapping road sectors")
            road_cells.update(admitted)
            source_payload+=codec.parse_json(faces.manifest)["totals"]["sourceBytes"]
            copy_file(ancestry/"regional-roads.json",
                      out/"RoadAncestry"/sector/"regional-roads.json",len(raw),ROAD_PINS[sector])
            reports[sector]=copy_transport(faces,face_dir,out/"RoadVisual"/sector,allow_predictive=allow_predictive)
        foundations=foundation_inventory(root_dir(inputs/"Foundations"),out/"Foundations",terrain)
        require(len(road_cells)==2063,"road domain")
        # The exact overlap is observable, but NOT a proof of contact,
        # connected traversability or sufficient frame budget.
        joint=road_cells.intersection(foundations)
        files=inventory(out)
        receipt=dict(schema=SCHEMA,status="visual-candidate-not-active",
            terrainCells=len(terrain),primaryCells=len(PRIMARY),roadCells=len(road_cells),
            foundationCells=len(foundations),jointVisualCandidates=len(joint),
            sourceRoadPageBytesNotDuplicated=source_payload,transports=reports,
            memberCount=len(files),candidateBytes=sum(r["bytes"] for r in files),
            inventorySHA256=hashlib.sha256(canonical(files)).hexdigest(),
            members=files,runtimeQualifiedCells=[],actualIPA=False,
            releaseAccepted=False,dependencyClosureAccepted=False)
        os.rename(out,destination)
    return receipt


def verify_inventory(root,receipt):
    require(receipt["schema"]==SCHEMA and receipt["status"]=="visual-candidate-not-active" and
            receipt["runtimeQualifiedCells"]==[] and receipt["actualIPA"] is False,
            "receipt scope")
    rows=inventory(root_dir(root))
    require(rows==receipt["members"] and len(rows)==receipt["memberCount"] and
            sum(r["bytes"] for r in rows)==receipt["candidateBytes"] and
            hashlib.sha256(canonical(rows)).hexdigest()==receipt["inventorySHA256"],
            "staged candidate member identity")
    return True


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("inputs",type=Path)
    p.add_argument("destination",type=Path)
    p.add_argument("--receipt",required=True,type=Path)
    p.add_argument("--allow-predictive",action="store_true",help="explicit candidate-only V2 transport admission")
    a=p.parse_args()
    require(not a.receipt.resolve().is_relative_to(a.destination.resolve()),"external receipt")
    require(not a.receipt.exists(),"receipt already exists")
    result=stage(a.inputs,a.destination,allow_predictive=a.allow_predictive)
    verify_inventory(a.destination,result)
    with a.receipt.open("x",encoding="utf-8") as stream:
        json.dump(result,stream,sort_keys=True,indent=2)
        stream.write("\n")
    print(json.dumps({k:v for k,v in result.items() if k!="members"},sort_keys=True))


if __name__=="__main__":
    main()
