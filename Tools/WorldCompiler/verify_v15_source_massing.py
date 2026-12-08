"""Independently verify source bytes, group offset and collision parity."""
import argparse
from collections import Counter
import json
from pathlib import Path
import struct

from v15_urban_sources import Mass,MASS_SHA,sha,read_bytes,read_json,f32
from build_v15_source_massing import source_records,plans,validate_box
from verify_v15_urban_pilot import read_cell

def require(ok,label):
    if not ok:raise ValueError(label)

def run(base,world,audit,root):
    urban,offsets=plans(base,audit)
    original,raw=source_records(world)
    i=read_json(root/"massing.json")
    require(i["schema"]=="nyc-v15-source-massing.v1" and i["status"]=="candidate-not-active","massing manifest")
    require(i["cellMeters"]==64 and i["recordBytes"]==48 and i["sourceMassingSHA256"]==MASS_SHA,"massing ABI")
    require(i["sourceFrame"]==original["frame"] and i["sourceProvenance"]==original["sourceProvenance"],"massing source frame")
    require(i["urbanSHA256"]==sha((base/"Urban"/"urban.json").read_bytes()) and i["auditSHA256"]==sha(audit.read_bytes()),"massing parent")
    data=read_bytes(root/"massing.bin",i["bytes"],i["binarySHA256"],16*1024*1024)
    report=read_bytes(root/"components.json",i["componentReceiptBytes"],i["componentReceiptSHA256"],4*1024*1024)
    components={}
    counts=Counter()
    for r in json.loads(report):
        ident=r["id"]
        require(ident not in components and ident in offsets,"component identity")
        m=Mass.decode(raw[ident])
        group,offset,foundation=offsets[ident]
        require(r["sourceSHA256"]==sha(raw[ident]) and r["group"]==group and r["offsetY"]==offset and r["foundationSurveyMin"]==foundation,"component source")
        require((r["material"],r["faces"],r["tone"],r["seed"])==(m.material,m.faces,m.tone,m.seed),"component facade identity")
        counts[str(m.material)]+=1
        components[ident]=r
    require(set(components)==set(offsets) and len(components)==i["components"],"component coverage")
    require(dict(counts)==i["materialCounts"],"material counts")
    by_cell={(r["x"],r["z"]):r for r in urban["cells"]}
    seen=set()
    rendered={}
    cursor=0
    error=0.0
    for row in i["cells"]:
        key=(row["x"],row["z"])
        require(key in by_cell and key not in seen,"massing cell")
        seen.add(key)
        u=by_cell[key]
        require(row["sourceUrbanCellSHA256"]==u["sha256"],"massing collision parent")
        _,_,_,air=read_cell(base/"Urban",u)
        require(row["offset"]==cursor and row["count"]==len(air) and row["bytes"]==row["count"]*48,"massing cell extent")
        b=data[cursor:cursor+row["bytes"]]
        require(len(b)==row["bytes"] and sha(b)==row["sha256"],"massing cell digest")
        ids=[]
        for at in range(0,len(b),48):
            rec=b[at:at+48]
            m=Mass.decode(rec)
            ident=m.id
            require(ident in air and ident in components,"massing member")
            source=raw[ident]
            require(rec[:12]==source[:12] and rec[16:]==source[16:],"nonvertical source mutation")
            require(m.y==f32(Mass.decode(source).y+offsets[ident][1]),"massing offset")
            require(sha(rec)==components[ident]["translatedSHA256"],"massing component digest")
            require(ident not in rendered or rendered[ident]==rec,"massing repeated identity")
            rendered[ident]=rec
            ids.append(ident)
            error=max(error,validate_box(Mass.decode(source),air[ident],offsets[ident][1],offsets[ident][2]))
        require(ids==sorted(air),"massing member coverage/order")
        cursor+=len(b)
    require(seen==set(by_cell) and set(rendered)==set(components) and cursor==len(data)==i["memberships"]*48,"massing aggregate coverage")
    require(error==i["maxEndpointRoundoffMeters"],"massing endpoint receipt")
    print(json.dumps(dict(result="PASS",cells=len(seen),components=len(rendered),memberships=i["memberships"],materialCounts=dict(counts),maxEndpointRoundoffMeters=error)))

if __name__=="__main__":
    p=argparse.ArgumentParser()
    for n in ("base","world","audit","root"):p.add_argument(n,type=Path)
    a=p.parse_args();run(a.base,a.world,a.audit,a.root)
