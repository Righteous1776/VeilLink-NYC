"""Reuse the verified 81-cell urban/street package; add visual-only paint."""
import argparse
from collections import Counter,defaultdict
import json
import os
from pathlib import Path
import shutil
import struct
import tempfile

import numpy as np

from v15_urban_sources import read_json,pack_rows,sha
from v15_street_assets import original_support,revised_support,pilot_radius
from v15_paint_geometry import select_mark,project,MAX_FRAGMENTS,MAX_TRIANGLES,PALETTE,SOURCE_Y,SURFACE_CLEARANCE

HEADER=struct.Struct("<8sii2I")
RECORD=struct.Struct("<3I")
MAGIC=b"NYCPNT01"

def source_marks(world,root,*,extent=None):
    if extent is None:
        radius=pilot_radius(root)
        extent={(x,z) for x in range(-radius,radius+1) for z in range(-radius,radius+1)}
    if not extent or len(extent)>110:
        raise ValueError("paint source domain")
    index,raw=pack_rows(world,"world-street","nyc-native-static.v1")
    # Verify exact source scripts against source compiler provenance.
    provenance=index["sourceProvenance"]
    for name in ("road-paint.js","street-details.js"):
        p=Path("Engine/Scene/js")/name
        if sha(p.read_bytes())!=provenance[name]:
            raise ValueError("paint source provenance "+name)
    marks=defaultdict(list)
    census=Counter()
    for r in index["chunks"]:
        x,z=r["x"],r["z"]
        if (x,z) not in extent:
            continue
        a=np.frombuffer(raw,dtype="<f4",offset=r["offset"],count=r["count"]*12).reshape(-1,3,4)
        if not np.isfinite(a).all() or np.any(a[:,:,3]!=a[:,0:1,3]):
            raise ValueError("paint source vertices")
        for i,t in enumerate(a):
            census["sourceStreetFragments"]+=1
            rgb=int(t[0,3])
            if float(rgb)!=t[0,3]:
                raise ValueError("paint source color")
            tri=t[:,:3].astype(np.float64)
            tri[:,0]+=x*64
            tri[:,2]+=z*64
            ident=r["offset"]//48+i
            m=select_mark(ident,tri,rgb)
            if m is not None:
                marks[(x,z)].append(m)
                census["signatureSelected"]+=1
                if census["signatureSelected"]>MAX_FRAGMENTS:
                    raise ValueError("paint source selection budget")
            else:
                census["otherStreetFragments"]+=1
    if not census["signatureSelected"]:
        raise ValueError("no signature-selected road paint")
    return marks,index["binarySHA256"],dict(census)

def inventory(world,root):
    """Print exact omitted furniture type counts for future migrations."""
    i=read_json(world/"furniture.index.json")
    raw=(world/"furniture-poses.bin").read_bytes()
    if len(raw)!=i["poseBytes"] or sha(raw)!=i["poseSHA256"]:
        raise ValueError("furniture inventory digest")
    radius=pilot_radius(root)
    lo=-radius*64
    hi=(radius+1)*64
    types=defaultdict(lambda:dict(count=0,colors=Counter()))
    for g in i["groups"]:
        rows=np.frombuffer(raw,dtype="<f4",count=g["count"]*20,offset=g["offset"]).reshape(-1,20)
        inside=rows[(rows[:,12]>=lo)&(rows[:,12]<hi)&(rows[:,14]>=lo)&(rows[:,14]<hi)]
        if len(inside):
            t=types[g["type"]]
            t["count"]+=len(inside)
            t["colors"].update(int(c) for c in inside[:,16])
    return [dict(typeID=t,name=i["types"][t]["name"],vertices=i["types"][t]["vertices"],
                 count=r["count"],colors={f"{k:06x}":v for k,v in r["colors"].most_common(4)})
            for t,r in sorted(types.items())]

def run(base,world,out):
    radius=pilot_radius(base)
    marks,digest,census=source_marks(world,base)
    old=original_support(world,radius)
    revised,urban=revised_support(base)
    if out.exists():
        raise ValueError("output exists")
    out.parent.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out.parent) as td:
        stage=Path(td)/"V15PaintUrban"
        shutil.copytree(base,stage)
        folder=stage/"Paint"
        folder.mkdir()
        totals=Counter()
        reasons=Counter()
        reports=[]
        cells=[]
        for x in range(-radius,radius+1):
            for z in range(-radius,radius+1):
                geometry=bytearray()
                records=[]
                for m in marks.get((x,z),[]):
                    try:
                        rows,stats=project(m,old,revised,(x*64,z*64))
                    except ValueError as e:
                        reasons[str(e)]+=1
                        reports.append(dict(id=m.id,x=x,z=z,rgb=m.rgb,status="review",reason=str(e)))
                        continue
                    if len(geometry)//48+len(rows)>MAX_TRIANGLES:
                        raise ValueError("paint cell budget")
                    start=len(geometry)//48
                    for tri in rows:
                        for p in tri:
                            geometry.extend(struct.pack("<4f",*p,float(m.rgb)))
                    records.append((m.id,start,len(rows)))
                    reports.append(dict(id=m.id,x=x,z=z,rgb=m.rgb,status="admitted",triangles=len(rows),**stats))
                    totals["admitted"]+=1
                    totals["triangles"]+=len(rows)
                n=len(geometry)//48
                if len(records)>MAX_FRAGMENTS:
                    raise ValueError("paint fragment count")
                data=HEADER.pack(MAGIC,x,z,n,len(records))+geometry+b"".join(RECORD.pack(*r) for r in records)
                name=f"{x}_{z}.pnt"
                (folder/name).write_bytes(data)
                cells.append(dict(x=x,z=z,file=name,bytes=len(data),sha256=sha(data),
                                  triangles=n,fragments=len(records)))
        if totals["admitted"]+sum(reasons.values())!=census["signatureSelected"] or not totals["admitted"]:
            raise ValueError("paint source accounting")
        receipt=json.dumps(reports,separators=(",",":")).encode()
        (folder/"admission.json").write_bytes(receipt)
        manifest=dict(schema="nyc-v15-paint-overlay.v1",status="diagnostic-only",
                      urbanSHA256=sha((base/"Urban"/"urban.json").read_bytes()),
                      streetSHA256=sha((base/"Street"/"street.json").read_bytes()),
                      sourceStreetSHA256=digest,sourceSelection=census,
                      admittedFragments=totals["admitted"],reviewedFragments=sum(reasons.values()),
                      triangles=totals["triangles"],reviewReasons=dict(reasons),
                      admissionBytes=len(receipt),admissionSHA256=sha(receipt),
                      clearanceMeters=SURFACE_CLEARANCE,cells=cells,
                      limitations=["signature-selected source fragments, not explicit source paint labels",
                                   "visual only; no new collision","original XZ preserved within lattice tolerance"])
        (folder/"paint.json").write_text(json.dumps(manifest,separators=(",",":")))
        types=inventory(world,base)
        (folder/"source-furniture-inventory.json").write_text(json.dumps(types,separators=(",",":")))
        os.rename(stage,out)
    print(json.dumps({k:v for k,v in manifest.items() if k!="cells"}))
    print("FURNITURE_INVENTORY "+json.dumps(types,separators=(",",":")))

if __name__=="__main__":
    p=argparse.ArgumentParser()
    for name in ("base","world","output"):
        p.add_argument(name,type=Path)
    a=p.parse_args()
    run(a.base,a.world,a.output)
