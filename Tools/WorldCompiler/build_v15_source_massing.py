"""Recover source-native facade data for the verified graded district.

The existing urban RGB mesh and collision are immutable. Output original
48-byte massing records with exactly one Float32 Y translation per admitted
connected group, preserving all facade/style bits and stable IDs. Do not
claim that the old default-world renderer has already switched to these.
"""
import argparse
from collections import Counter
import json
import math
import os
from pathlib import Path
import struct
import tempfile

from v15_urban_sources import MASS_SHA,STATIC_SHA,Mass,pack_rows,sha,read_json,f32
from verify_v15_urban_pilot import read_cell

def translate(record,offset):
    m=Mass.decode(record)
    if m.material>=6 or not math.isfinite(offset) or abs(offset)>1000:
        raise ValueError("source building translation")
    if any(((m.faces>>(i*3))&7)>4 for i in range(4)):
        raise ValueError("source facade fields")
    result=bytearray(record)
    struct.pack_into("<f",result,12,f32(m.y+offset))
    return bytes(result)

def source_records(world):
    index,raw=pack_rows(world,"world-massing","nyc-native-massing.v2",MASS_SHA)
    records={}
    for at in range(0,len(raw),48):
        r=raw[at:at+48]
        ident,material=struct.unpack_from("<II",r)
        if material>=6:
            continue
        if ident in records and records[ident]!=r:
            raise ValueError("source record identity")
        records[ident]=r
    return index,records

def plans(base,audit):
    urban=read_json(base/"Urban"/"urban.json")
    if urban["schema"]!="nyc-v15-urban-pilot.v1" or urban["status"]!="diagnostic-only" or urban["sourceMassingSHA256"]!=MASS_SHA or urban["sourceStaticSHA256"]!=STATIC_SHA or urban["sourceDomainAuditSHA256"]!=sha(audit.read_bytes()):
        raise ValueError("source massing parent")
    audit_data=read_json(audit)
    groups={r["id"]:r for r in audit_data["records"] if r["status"]=="level-group-candidate"}
    actual_groups={i for r in urban["cells"] for i in r["groupIDs"]}
    if len(actual_groups)!=urban["districtGroups"]:
        raise ValueError("source massing groups")
    offsets={}
    for g in actual_groups:
        r=groups[g]
        for i in r["members"]:
            if i in offsets:
                raise ValueError("duplicate massing group membership")
            offsets[i]=(g,r["offsetY"],r["terrainMin"] if i in r["groundIDs"] else None)
    if len(offsets)!=urban["districtComponents"]:
        raise ValueError("source massing component coverage")
    return urban,offsets

def validate_box(m,box,offset,foundation_low=None):
    a=(m.x,m.z,m.width/2,m.depth/2,m.yaw)
    if any(abs(u-v)>1e-5 for u,v in zip(a,box[:5])):
        raise ValueError("source facade footprint")
    body_bottom=f32(m.base+offset)
    body_top=f32(m.top+offset)
    expected_bottom=body_bottom if foundation_low is None else f32(min(body_bottom,foundation_low-.2))
    if abs(expected_bottom-box[5])>1e-5 or abs(body_top-box[6])>1e-5:
        raise ValueError(f"source facade height {m.id}: expected {expected_bottom},{body_top}; got {box[5]},{box[6]}")
    # The ABI contains a single translated center and original height.
    # Float32 round-off at the two endpoints is not exactly the same
    # as quantizing the upper/lower bounds independently.
    y=f32(m.y+offset)
    error=max(abs((y-m.height/2)-body_bottom),abs((y+m.height/2)-body_top))
    if error>.0001:
        raise ValueError("source render/collision height parity")
    return error

def run(base,world,audit,out):
    urban,offsets=plans(base,audit)
    original,raw=source_records(world)
    translated={i:translate(raw[i],offset) for i,(_,offset,_) in offsets.items()}
    components=[]
    counts=Counter()
    for i in sorted(offsets):
        group,offset,foundation=offsets[i]
        m=Mass.decode(raw[i])
        components.append(dict(id=i,group=group,offsetY=offset,sourceSHA256=sha(raw[i]),
                               translatedSHA256=sha(translated[i]),foundationSurveyMin=foundation,material=m.material,
                               faces=m.faces,seed=m.seed,tone=m.tone))
        counts[str(m.material)]+=1
    binary=bytearray()
    rows=[]
    seen=set()
    all_ids=set()
    error=0.0
    for row in urban["cells"]:
        x,z=row["x"],row["z"]
        if (x,z) in seen:
            raise ValueError("duplicate source massing cell")
        seen.add((x,z))
        _,_,_,air=read_cell(base/"Urban",row)
        members=sorted(air)
        for ident in members:
            if ident not in translated:
                raise ValueError("unknown source massing member")
            group,offset,foundation=offsets[ident]
            if group not in row["groupIDs"]:
                raise ValueError("source massing cell group")
            error=max(error,validate_box(Mass.decode(raw[ident]),air[ident],offset,foundation))
            all_ids.add(ident)
        data=b"".join(translated[i] for i in members)
        rows.append(dict(x=x,z=z,offset=len(binary),bytes=len(data),count=len(members),
                         sha256=sha(data),sourceUrbanCellSHA256=row["sha256"]))
        binary.extend(data)
    if all_ids!=set(offsets) or len(rows)!=len(urban["cells"]) or len(binary)>16*1024*1024:
        raise ValueError("source massing membership coverage")
    if out.exists():
        raise ValueError("source massing output exists")
    out.parent.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out.parent) as td:
        stage=Path(td)/"Massing"
        stage.mkdir()
        receipts=json.dumps(components,separators=(",",":")).encode()
        (stage/"massing.bin").write_bytes(binary)
        (stage/"components.json").write_bytes(receipts)
        manifest=dict(schema="nyc-v15-source-massing.v1",status="candidate-not-active",cellMeters=64,recordBytes=48,
                      sourceMassingSHA256=MASS_SHA,sourceFrame=original["frame"],sourceProvenance=original["sourceProvenance"],
                      urbanSHA256=sha((base/"Urban"/"urban.json").read_bytes()),auditSHA256=sha(audit.read_bytes()),
                      components=len(components),groups=urban["districtGroups"],materialCounts=dict(counts),
                      memberships=len(binary)//48,bytes=len(binary),binarySHA256=sha(binary),
                      componentReceiptBytes=len(receipts),componentReceiptSHA256=sha(receipts),
                      maxEndpointRoundoffMeters=error,cells=rows,
                      limitations=["original native source building records only","not the complete original city",
                                   "current urban visual/collision unchanged","facade renderer connection pending"])
        (stage/"massing.json").write_text(json.dumps(manifest,separators=(",",":")))
        os.rename(stage,out)
    print(json.dumps({k:v for k,v in manifest.items() if k not in ("cells","sourceFrame","sourceProvenance")}))

if __name__=="__main__":
    p=argparse.ArgumentParser()
    for n in ("base","world","audit","output"):p.add_argument(n,type=Path)
    a=p.parse_args();run(a.base,a.world,a.audit,a.output)
