"""Extract reusable original rooftop templates and owner-bound poses.

Outputs only a candidate sidecar, not a game release. Existing 81-cell
city, road marking and street assets are never rebuilt or overwritten.
"""
import argparse
from collections import Counter
import json
import os
from pathlib import Path
import struct
import tempfile

import numpy as np

from v15_urban_sources import read_json,read_bytes,sha,load_masses,STATIC_SHA,MASS_SHA
from v15_street_assets import pilot_radius,district_shape
from v15_roof_ownership import SPECS,DetailPose,assemble,RoofOwners
from verify_v15_urban_pilot import read_cell

def source_poses(world,base):
    i=read_json(world/"furniture.index.json")
    if i["schema"]!="nyc-native-furniture.v1":
        raise ValueError("detail furniture schema")
    mesh=read_bytes(world/"furniture-mesh.bin",i["meshBytes"],i["meshSHA256"],64*1024*1024)
    raw=read_bytes(world/"furniture-poses.bin",i["poseBytes"],i["poseSHA256"],128*1024*1024)
    if len(i["types"])>512:
        raise ValueError("detail template count")
    templates={}
    at=0
    for ident,t in enumerate(i["types"]):
        n=t["vertices"]
        if t["offset"]!=at or not 0<n<=200000 or n%3 or at+n*16>len(mesh):
            raise ValueError("detail template span")
        b=mesh[at:at+n*16]
        at+=len(b)
        if t["name"] not in SPECS:
            continue
        v=np.frombuffer(b,dtype="<f4").reshape(n,4)
        uv=v[:,3]
        if not np.isfinite(v).all() or np.max(np.abs(v[:,:3]))>100 or (uv<0).any() or (uv>0xffffff).any() or not np.array_equal(uv,np.floor(uv)):
            raise ValueError("detail source UV")
        templates[ident]=(t,b,v.astype(np.float64))
    if at!=len(mesh) or set(t[0]["name"] for t in templates.values())!=set(SPECS):
        raise ValueError("detail source template coverage")
    radius=pilot_radius(base)
    district=district_shape(radius)
    lo,_,hi,_=district.bounds
    cursor=0
    poses=[]
    counts=Counter()
    for g in i["groups"]:
        if g["offset"]!=cursor or not 0<=g["type"]<len(i["types"]) or not 0<g["count"]<=1000000:
            raise ValueError("detail pose span")
        end=cursor+g["count"]*80
        if end>len(raw):
            raise ValueError("detail pose bytes")
        t=templates.get(g["type"])
        if t is not None:
            name=t[0]["name"]
            kind,material,rgb=SPECS[name]
            for offset in range(cursor,end,80):
                b=raw[offset:offset+80]
                p=np.frombuffer(b,dtype="<f4").astype(np.float64)
                if not np.isfinite(p).all():
                    raise ValueError("detail pose finite")
                x,z=p[12],p[14]
                if not lo<=x<hi or not lo<=z<hi:
                    continue
                if p[16]!=rgb or p[17]!=material or p[18]!=0 or p[19]!=0 or not np.array_equal(p[[3,7,11,15]],[0,0,0,1]):
                    raise ValueError("detail source material/affine ABI")
                matrix=p[:16].reshape(4,4,order="F")
                if not 0<matrix[1,1]<=1000 or any(abs(matrix[a,b])>1e-6 for a,b in ((0,1),(1,0),(1,2),(2,1))):
                    raise ValueError("detail upright source")
                if abs(np.linalg.det(matrix[:3,:3]))<1e-8 or abs(matrix[:3,:3]).max()>1000:
                    raise ValueError("detail pose dimensions")
                ident=offset//80
                poses.append(DetailPose(ident,g["type"],name,matrix,t[2],b))
                counts[name]+=1
        cursor=end
    if cursor!=len(raw) or cursor//80!=i["instanceCount"] or len(poses)>20000:
        raise ValueError("detail pose coverage")
    return templates,poses,dict(counts),dict(meshSHA256=i["meshSHA256"],poseSHA256=i["poseSHA256"])

def owners(world,base,audit_path):
    urban=read_json(base/"Urban"/"urban.json")
    if urban["sourceStaticSHA256"]!=STATIC_SHA or urban["sourceMassingSHA256"]!=MASS_SHA or urban["sourceDomainAuditSHA256"]!=sha(audit_path.read_bytes()):
        raise ValueError("roof urban/audit identity")
    audit=read_json(audit_path)
    masses,_,_=load_masses(world)
    admitted={}
    group_ids=set()
    for r in urban["cells"]:
        _,_,_,air=read_cell(base/"Urban",r)
        group_ids.update(r["groupIDs"])
        for i,b in air.items():
            if i in admitted and admitted[i]!=b:
                raise ValueError("roof owner cross-cell identity")
            admitted[i]=b
    offsets={}
    groups={r["id"]:r for r in audit["records"] if r["status"]=="level-group-candidate"}
    for i in group_ids:
        r=groups[i]
        offset=r["offsetY"]
        for ident in r["members"]:
            if ident in offsets or ident not in admitted or ident not in masses:
                raise ValueError("roof owner group completeness")
            offsets[ident]=(i,offset)
            m=masses[ident]
            b=admitted[ident]
            expected=(m.x,m.z,m.width/2,m.depth/2,m.yaw)
            if any(abs(u-v)>1e-5 for u,v in zip(expected,b[:5])) or abs(b[6]-(m.top+offset))>1e-4:
                raise ValueError("roof owner translated transform")
    if set(offsets)!=set(admitted) or len(admitted)!=urban["districtComponents"]:
        raise ValueError("roof owner coverage")
    return RoofOwners(masses,admitted,offsets,district_shape(pilot_radius(base))),urban

def run(base,world,audit,out):
    templates,poses,census,source=source_poses(world,base)
    owner,urban=owners(world,base,audit)
    assemblies,held=assemble(poses)
    records=[]
    accepted=[]
    reasons=Counter()
    kinds=Counter()
    for a in assemblies:
        try:
            ident,group,offset,shape,lo,hi=owner.choose(a)
        except ValueError as e:
            reasons[str(e)]+=1
            records.append(dict(id=a.id,kind=a.kind,sourcePoseIDs=[p.id for p in a.poses],status="review",reason=str(e)))
            continue
        accepted.append((a,ident,group,offset))
        kinds[a.kind]+=1
        records.append(dict(id=a.id,kind=a.kind,sourcePoseIDs=[p.id for p in a.poses],status="admitted",
                            owner=ident,group=group,offsetY=offset,originalRoof=a.roof,
                            originalMin=lo,originalMax=hi,footprintArea=shape.area))
    for ident in held:
        records.append(dict(id=ident,status="review",reason="incomplete water tower",sourcePoseIDs=[ident]))
    source_ids=[i for r in records for i in r["sourcePoseIDs"]]
    if set(source_ids)!={p.id for p in poses} or len(source_ids)!=len(set(source_ids)):
        raise ValueError("roof source accounting")
    if not accepted:
        raise ValueError("no admitted original roof details")
    if out.exists():
        raise ValueError("roof output exists")
    out.parent.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out.parent) as td:
        stage=Path(td)/"Roof"
        stage.mkdir()
        mesh=bytearray()
        rows=[]
        used={p.type_id for a,_,_,_ in accepted for p in a.poses}
        for type_id in sorted(used):
            t,b,_=templates[type_id]
            rows.append(dict(sourceType=type_id,name=t["name"],vertices=t["vertices"],offset=len(mesh),bytes=len(b),sha256=sha(b)))
            mesh.extend(b)
        payload=bytearray()
        instances=[]
        for a,ident,group,offset in accepted:
            for p in a.poses:
                b=p.translated(offset)
                if b[:52]!=p.raw[:52] or b[56:]!=p.raw[56:]:
                    raise ValueError("nonvertical roof mutation")
                instances.append(dict(sourcePose=p.id,sourceType=p.type_id,assembly=a.id,owner=ident,group=group,
                                      offset=len(payload),sha256=sha(b),originalSHA256=sha(p.raw)))
                payload.extend(b)
        receipts=json.dumps(records,separators=(",",":")).encode()
        (stage/"mesh.bin").write_bytes(mesh)
        (stage/"poses.bin").write_bytes(payload)
        (stage/"admission.json").write_bytes(receipts)
        manifest=dict(schema="nyc-v15-roof-details.v1",status="candidate-not-active",
                      urbanSHA256=sha((base/"Urban"/"urban.json").read_bytes()),auditSHA256=sha(audit.read_bytes()),
                      sourceFurniture=source,sourceCounts=census,selectedPoses=len(poses),
                      admittedAssemblies=len(accepted),admittedPoses=len(instances),
                      heldPoses=len(poses)-len(instances),admittedKinds=dict(kinds),reviewReasons=dict(reasons),
                      meshBytes=len(mesh),meshSHA256=sha(mesh),poseBytes=len(payload),poseSHA256=sha(payload),
                      admissionBytes=len(receipts),admissionSHA256=sha(receipts),
                      templates=rows,instances=instances,
                      limitations=["original UV and material lanes retained","owner-bound candidate only","no rooftop collision or renderer activation"])
        (stage/"roof.json").write_text(json.dumps(manifest,separators=(",",":")))
        os.rename(stage,out)
    print(json.dumps({k:v for k,v in manifest.items() if k not in ("templates","instances")}))

if __name__=="__main__":
    p=argparse.ArgumentParser()
    for n in ("base","world","audit","output"):
        p.add_argument(n,type=Path)
    a=p.parse_args()
    run(a.base,a.world,a.audit,a.output)
