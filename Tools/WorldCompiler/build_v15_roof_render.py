"""Independently authenticate candidate source bytes and compile only roofs."""
import argparse
from collections import defaultdict
import json
import math
import os
from pathlib import Path
import shutil
import struct
import tempfile

import numpy as np
from shapely.geometry import box

from v15_urban_sources import read_json,read_bytes,sha
from v15_street_assets import pilot_radius,district_shape
from v15_roof_ownership import assemble,SPECS
from build_v15_roof_details import source_poses,owners
from v15_roof_render import Cell,RenderPose,assembly_box

def authenticate(base,world,audit,candidate):
    i=read_json(candidate/"roof.json")
    if i["schema"]!="nyc-v15-roof-details.v1" or i["status"]!="candidate-not-active" or i["urbanSHA256"]!=sha((base/"Urban"/"urban.json").read_bytes()) or i["auditSHA256"]!=sha(audit.read_bytes()):
        raise ValueError("roof candidate parent")
    templates,source,census,hashes=source_poses(world,base)
    if i["sourceFurniture"]!=hashes or i["sourceCounts"]!=census or i["selectedPoses"]!=len(source):
        raise ValueError("roof source identity")
    source_by_id={p.id:p for p in source}
    ownership,_=owners(world,base,audit)
    groups,held=assemble(source)
    by_id={a.id:a for a in groups}
    receipt_raw=read_bytes(candidate/"admission.json",i["admissionBytes"],i["admissionSHA256"],8*1024*1024)
    receipts={}
    all_source=[]
    for r in json.loads(receipt_raw):
        if r["id"] in receipts:
            raise ValueError("duplicate roof receipt")
        receipts[r["id"]]=r
        all_source.extend(r["sourcePoseIDs"])
        if r["status"]=="admitted":
            a=by_id[r["id"]]
            ident,group,offset,shape,lo,hi=ownership.choose(a)
            if (ident,group,offset)!=(r["owner"],r["group"],r["offsetY"]) or [p.id for p in a.poses]!=r["sourcePoseIDs"] or abs(shape.area-r["footprintArea"])>1e-8:
                raise ValueError("roof owner receipt")
        elif r["status"]!="review" or not r["reason"]:
            raise ValueError("roof receipt status")
    if len(all_source)!=len(set(all_source)) or set(all_source)!=set(source_by_id):
        raise ValueError("roof source receipt coverage")
    admitted={i:r for i,r in receipts.items() if r["status"]=="admitted"}
    if len(admitted)!=i["admittedAssemblies"]:
        raise ValueError("roof admitted assemblies")
    mesh=read_bytes(candidate/"mesh.bin",i["meshBytes"],i["meshSHA256"],64*1024*1024)
    poses=read_bytes(candidate/"poses.bin",i["poseBytes"],i["poseSHA256"],128*1024*1024)
    selected={}
    cursor=0
    for r in i["templates"]:
        t,b,v=templates[r["sourceType"]]
        if r["sourceType"] in selected or r["offset"]!=cursor or r["name"]!=t["name"] or r["vertices"]!=t["vertices"] or r["bytes"]!=len(b):
            raise ValueError("roof template identity")
        data=mesh[cursor:cursor+len(b)]
        if data!=b or sha(data)!=r["sha256"]:
            raise ValueError("roof template bytes/UV")
        selected[r["sourceType"]]=v
        cursor+=len(b)
    if cursor!=len(mesh):
        raise ValueError("roof mesh coverage")
    output=[]
    used=set()
    cursor=0
    for r in i["instances"]:
        p=source_by_id[r["sourcePose"]]
        a=admitted[r["assembly"]]
        if p.id in used or p.id not in a["sourcePoseIDs"] or r["owner"]!=a["owner"] or r["group"]!=a["group"] or r["sourceType"]!=p.type_id or r["offset"]!=cursor:
            raise ValueError("roof instance identity")
        raw=poses[cursor:cursor+80]
        if len(raw)!=80 or sha(raw)!=r["sha256"] or sha(p.raw)!=r["originalSHA256"] or raw!=p.translated(a["offsetY"]):
            raise ValueError("roof translated pose bytes")
        v=np.frombuffer(raw,dtype="<f4").astype(np.float64)
        output.append(RenderPose(p.id,r["assembly"],p.type_id,v[:16].reshape(4,4,order="F"),selected[p.type_id],int(v[16])))
        used.add(p.id)
        cursor+=80
    if cursor!=len(poses) or len(used)!=i["admittedPoses"] or used!={p for r in admitted.values() for p in r["sourcePoseIDs"]}:
        raise ValueError("roof instance coverage")
    return sorted(output,key=lambda p:p.id),admitted,i

def run(base,world,audit,candidate,out):
    poses,admitted,source=authenticate(base,world,audit,candidate)
    radius=pilot_radius(base)
    district=district_shape(radius)
    cells={(x,z):Cell(x,z,radius) for x in range(-radius,radius+1) for z in range(-radius,radius+1)}
    groups=defaultdict(list)
    for p in poses:
        groups[p.assembly].append(p)
        v=p.world()
        a,b=v.min(axis=0),v.max(axis=0)
        bounds=box(a[0],a[2],b[0],b[2])
        if not district.buffer(.0002).covers(bounds):
            raise ValueError("roof pose outside district")
        n=0
        for key,c in cells.items():
            if c.shape.intersects(bounds):
                n+=c.add(p)
        if n==0:
            raise ValueError("roof pose invisible")
    for ident,rows in groups.items():
        value=assembly_box(rows)
        x,z,hx,hz,_,_,_=value
        shape=box(x-hx,z-hz,x+hx,z+hz)
        for c in cells.values():
            if c.shape.intersects(shape):
                c.boxes[ident]=value
    if set(groups)!=set(admitted):
        raise ValueError("roof render assembly coverage")
    if out.exists():
        raise ValueError("roof render output exists")
    out.parent.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out.parent) as td:
        stage=Path(td)/"V15DetailedUrban"
        shutil.copytree(base,stage)
        shutil.copytree(candidate,stage/"RoofSource")
        folder=stage/"Roof"
        folder.mkdir()
        entries=[]
        for (x,z),cell in cells.items():
            data=cell.finish()
            name=f"{x}_{z}.rof"
            (folder/name).write_bytes(data)
            entries.append(dict(x=x,z=z,file=name,bytes=len(data),sha256=sha(data),triangles=cell.count,
                                poseMemberships=len(cell.spans),airBoxes=len(cell.boxes)))
        manifest=dict(schema="nyc-v15-roof-render.v1",status="diagnostic-only",
                      urbanSHA256=sha((base/"Urban"/"urban.json").read_bytes()),
                      streetSHA256=sha((base/"Street"/"street.json").read_bytes()),
                      paintSHA256=sha((base/"Paint"/"paint.json").read_bytes()),
                      sourceSHA256=sha((candidate/"roof.json").read_bytes()),
                      poses=len(poses),assemblies=len(groups),
                      triangles=sum(r["triangles"] for r in entries),
                      poseMemberships=sum(r["poseMemberships"] for r in entries),
                      airMemberships=sum(r["airBoxes"] for r in entries),cells=entries,
                      limitations=["RGB diagnostic rendering; original material and UV retained separately",
                                   "conservative air-only boxes; no ground collision changes"])
        (folder/"roof-render.json").write_text(json.dumps(manifest,separators=(",",":")))
        os.rename(stage,out)
    print(json.dumps({k:v for k,v in manifest.items() if k!="cells"}))

if __name__=="__main__":
    p=argparse.ArgumentParser()
    for n in ("base","world","audit","candidate","output"):
        p.add_argument(n,type=Path)
    a=p.parse_args()
    run(a.base,a.world,a.audit,a.candidate,a.output)
