"""Re-qualify street attachments against the final frozen road contact.

Reuse original source assets and the existing continuous support algorithms.
Emit source pose edits and a separate paint overlay, never a new copy of
the frozen terrain or a claim that unrecognized legacy assets are aligned.
"""
import argparse
from collections import Counter,defaultdict
import json
import math
import os
from pathlib import Path
import struct
import tempfile

import numpy as np
from shapely.geometry import box
from shapely.ops import unary_union

from build_v15_primary_ownership import COMPLETE_SHA,EXTENT,DOMAIN,require,ordered_cells
from v15_urban_sources import read_bytes,sha,load_masses,protected_landmarks,lane_hazards,Spatial,f32
from v15_street_assets import load_poses,group_props,original_support,occupancy
from v15_street_support import SurfaceIndex,TiledSurface,AREA_EPS,MAX_SUPPORT_PATCHES
from v15_street_mesh import admit
from build_v15_paint_overlay import source_marks,inventory,HEADER,RECORD,MAGIC
from v15_paint_geometry import project,MAX_TRIANGLES,MAX_FRAGMENTS,SURFACE_CLEARANCE
from build_v15_trees import load_sources
from v15_tree_support import select

SCHEMA="nyc-v15-primary-street-alignment.v1"
OWNERSHIP_SHA="d53a7cec22f464e7e531705e7cf49ce3ab91352e7b8cd0574df48ea924fde8f5"
FROZEN_SHA="be4a867239def01ba2ee4353de66fd6558c29f05c7000d9199e78f2c226dd264"

class ContactTile:
    """Do not construct millions of Shapely polygons at startup.

    The AABB shortlist is conservative. The existing continuous envelope
    solver still receives every triangle whose projected bounds overlap
    the query, and determines actual intersection/height ownership.
    """
    def __init__(self,root,row):
        self.root,self.row=root,row
        self.xyz=self.low=self.high=None

    def load(self):
        if self.xyz is not None:
            return
        r=self.row
        n=r["contactTriangles"]
        require(0<n<=131072 and r["contactBytes"]==36*n,"street final contact extent")
        data=read_bytes(self.root/"Contact"/r["contactFile"],r["contactBytes"],r["contactSHA256"],131072*36)
        xyz=np.frombuffer(data,dtype="<f4").reshape(n,3,3).astype(np.float64)
        require(np.isfinite(xyz).all(),"street final contact finite")
        self.xyz=xyz
        xz=xyz[:,:,[0,2]]
        self.low=xz.min(axis=1)
        self.high=xz.max(axis=1)

    def envelope(self,shape):
        self.load()
        lx,lz,hx,hz=shape.bounds
        keep=np.nonzero((self.high[:,0]>=lx)&(self.low[:,0]<=hx)&
                        (self.high[:,1]>=lz)&(self.low[:,1]<=hz))[0]
        require(0<len(keep)<=8192,"street contact shortlist")
        local=SurfaceIndex(self.xyz[keep],["revised-contact"]*len(keep),keep.tolist())
        return local.envelope(shape)

class ContactSurface(TiledSurface):
    def __init__(self,root,rows):
        super().__init__({key:ContactTile(root,row) for key,row in rows.items()})

def membership(shape,extent=EXTENT):
    return sorted(([x,z] for x,z in extent if shape.intersects(box(x*64,z*64,(x+1)*64,(z+1)*64))),
                  key=lambda q:(q[1],q[0]))

def solid_membership(solid,extent=EXTENT):
    x,z,hx,hz,*_=solid
    return membership(box(x-hx,z-hz,x+hx,z+hz),extent)

def pose_bytes(row):
    require(row.shape==(20,) and np.isfinite(row).all(),"street pose bytes")
    return row.astype("<f4").tobytes()

def move_pose(member,source_raw,item):
    old=np.frombuffer(source_raw,dtype="<f4").astype(np.float64)
    require(len(source_raw)==80 and np.array_equal(old[:16],member.matrix.reshape(16,order="F")),
            "street original pose identity")
    matrix=member.matrix.copy()
    support=item.support
    matrix[1,3]+=support["offset"]
    plane=support["plane"]
    if plane is not None:
        x,z=item.prop.anchor
        matrix[1,:]+=plane.dx*matrix[0,:]+plane.dz*matrix[2,:]
        matrix[1,3]+=-plane.dx*x-plane.dz*z+support["error"]
    new=old.copy()
    new[:16]=matrix.reshape(16,order="F")
    data=pose_bytes(new)
    actual=np.frombuffer(data,dtype="<f4").astype(np.float64)
    require(np.array_equal(old[[0,2,3,4,6,7,8,10,11,12,14,15,16,17,18,19]],
                           actual[[0,2,3,4,6,7,8,10,11,12,14,15,16,17,18,19]]),
            "street changed nonvertical pose fields")
    moved=actual[:16].reshape(4,4,order="F")
    expected=member.world().copy()
    expected[:,1]+=support["offset"]
    if plane is not None:
        x,z=item.prop.anchor
        expected[:,1]+=plane.dx*(expected[:,0]-x)+plane.dz*(expected[:,2]-z)+support["error"]
    vertices=member.template.vertices@moved[:3,:3].T+moved[:3,3]
    error=float(np.max(np.abs(vertices-expected)))
    require(error<=.0002,"street source mesh transform parity")
    return dict(id=member.id,template=member.template.id,originalSHA256=sha(source_raw),
                translatedSHA256=sha(data),matrix=actual[:16].tolist(),rgb=int(actual[16]),
                maximumPositionError=error)

def verified_spawn(complete,blocked,road_rows):
    """Select only a temporary verification anchor, never a save/spawn migration."""
    r=road_rows[0,0]
    data=read_bytes(complete/"Contact"/r["contactFile"],r["contactBytes"],r["contactSHA256"],131072*36)
    t=np.frombuffer(data,dtype="<f4").reshape(-1,3,3).astype(np.float64)
    centers=t.mean(axis=1)
    # Preserve deterministic preference for the central surveyed district.
    for i in np.argsort(np.sum((centers[:,[0,2]]-32)**2,axis=1))[:5000]:
        x,_,z=centers[i]
        if not 4<x<60 or not 4<z<60:
            continue
        footprint=box(x-1.25,z-1.25,x+1.25,z+1.25)
        if next(blocked.intersections(footprint,True),None):
            continue
        try:
            tile=ContactTile(complete,r)
            e=tile.envelope(footprint)
            lo,hi=e.range()
        except ValueError:
            continue
        if hi-lo<=.35:
            return [float(x),float(z)]
    raise ValueError("no verified temporary verification anchor")

def street_poses(world,original,revised,blocked,lanes,roads,spawn,*,domain=DOMAIN,extent=EXTENT):
    poses,selection,source=load_poses(world,domain)
    props,held=group_props(poses)
    index=json.loads((world/"furniture.index.json").read_bytes())
    raw=read_bytes(world/"furniture-poses.bin",index["poseBytes"],index["poseSHA256"],128*1024*1024)
    records=[]
    prior=[]
    solids=[]
    for prop in props:
        try:
            item=admit(prop,original,revised,blocked,lanes,roads,spawn,prior,domain)
            edits=[move_pose(p,raw[p.id*80:(p.id+1)*80],item) for p in prop.members]
        except ValueError as error:
            records.append(dict(id=prop.id,kind=prop.kind,sourcePoseIDs=[m.id for m in prop.members],
                                status="review",reason=str(error)))
            continue
        prior.append(item.full)
        receipt=item.receipt()
        receipt.update(status="admitted",edits=edits,visualCells=membership(item.full,extent),
                       collisionCells=solid_membership(item.obstacle,extent) if item.obstacle else [])
        require(receipt["visualCells"],"street admitted visual membership")
        if item.obstacle:
            x,z,hx,hz,*_=item.obstacle
            solids.append((prop.id,box(x-hx,z-hz,x+hx,z+hz)))
            require(receipt["collisionCells"],"street admitted collision membership")
        records.append(receipt)
    for ident in held:
        records.append(dict(id=ident,sourcePoseIDs=[ident],status="review",reason="unpaired lamp source"))
    all_ids=[i for r in records for i in r["sourcePoseIDs"]]
    require(len(all_ids)==len(set(all_ids))==len(poses) and set(all_ids)=={p.id for p in poses},
            "street source pose accounting")
    records.sort(key=lambda r:r["id"])
    return records,selection,source,Spatial(solids)

def vegetation(world,original,revised,blocked,lanes,roads,street,spawn,*,domain=DOMAIN,extent=EXTENT):
    index,_,_,trees=load_sources(world,domain)
    records=[]
    prior=[]
    for tree in trees:
        try:
            result,shape=select(tree,original,revised,blocked,lanes,roads,street,prior,domain,spawn)
        except ValueError as error:
            records.append(dict(id=tree.id,status="review",reason=str(error)))
            continue
        before=tree.pose
        after=result["pose"]
        require(set(before)==set(after),"tree source fields")
        require(all(before[k]==after[k] for k in before if k not in ("matrix","center")),
                "tree source unchanged fields")
        require(all(before["matrix"][i]==after["matrix"][i] for i in range(16) if i!=13) and
                before["center"][0]==after["center"][0] and before["center"][2]==after["center"][2],
                "tree source horizontal transform")
        prior.append(shape)
        result.update(status="admitted",sourcePose=before,collisionCells=solid_membership(result["solid"],extent))
        records.append(result)
    require(len(records)==len(trees) and len({r["id"] for r in records})==len(records),"tree source coverage")
    return records,index["sourceSitesSHA256"],index["files"]

def paint(world,pilot,original,revised,out,*,extent=EXTENT):
    marks,digest,census=source_marks(world,pilot,extent=extent)
    records=[]
    cells=[]
    for x,z in sorted(extent,key=lambda q:(q[1],q[0])):
        geometry=bytearray()
        spans=[]
        for mark in marks.get((x,z),[]):
            try:
                rows,stats=project(mark,original,revised,(x*64,z*64))
            except ValueError as error:
                records.append(dict(id=mark.id,x=x,z=z,rgb=mark.rgb,status="review",reason=str(error)))
                continue
            first=len(geometry)//48
            require(first+len(rows)<=MAX_TRIANGLES,"paint final cell cap")
            for triangle in rows:
                for v in triangle:
                    geometry.extend(struct.pack("<4f",*v,float(mark.rgb)))
            spans.append((mark.id,first,len(rows)))
            records.append(dict(id=mark.id,x=x,z=z,rgb=mark.rgb,status="admitted",triangles=len(rows),**stats))
        require(len(spans)<=MAX_FRAGMENTS,"paint final span cap")
        n=len(geometry)//48
        payload=HEADER.pack(MAGIC,x,z,n,len(spans))+geometry+b"".join(RECORD.pack(*r) for r in spans)
        name=f"{x}_{z}.pnt"
        (out/name).write_bytes(payload)
        cells.append(dict(x=x,z=z,file=name,bytes=len(payload),sha256=sha(payload),
                          triangles=n,fragments=len(spans)))
    require(len(records)==census["signatureSelected"] and len({r["id"] for r in records})==len(records),
            "paint final source coverage")
    return records,cells,digest,census

def breakdown(records):
    result=Counter()
    for r in records:
        result[r["status"]]+=1
        if r["status"]=="review":
            result["review:"+r["reason"]]+=1
    return dict(result)

def save(path,records):
    raw=json.dumps(records,separators=(",",":"),allow_nan=False).encode()
    path.write_bytes(raw)
    return dict(file=path.name,bytes=len(raw),sha256=sha(raw))

def run(world,complete,ownership,out):
    raw=(complete/"complete.json").read_bytes()
    require(sha(raw)==COMPLETE_SHA,"street final parent")
    m=json.loads(raw)
    rows=ordered_cells(m)
    require(all(r["status"]=="admitted" for r in rows.values()),"street final cell status")
    ownership_raw=ownership.read_bytes()
    require(sha(ownership_raw)==OWNERSHIP_SHA,"street primary ownership pin")
    own=json.loads(ownership_raw)
    require(own["sourceCompleteSHA256"]==COMPLETE_SHA,"street ownership ancestry")
    masses,roads,_=load_masses(world)
    landmarks,landmark_sha=protected_landmarks(world)
    lanes,lane_sha=lane_hazards(world)
    blocked=occupancy(masses,landmarks,DOMAIN)
    original=original_support(world,4)
    revised=ContactSurface(complete,rows)
    spawn=verified_spawn(complete,blocked,rows)
    # These are new receipts against the final surface. They do not modify
    # the previous street/tree/paint pilot packages.
    street,selection,source,solids=street_poses(world,original,revised,blocked,lanes,roads,spawn)
    trees,sites_sha,tree_files=vegetation(world,original,revised,blocked,lanes,roads,solids,spawn)
    out.parent.mkdir(parents=True,exist_ok=True)
    require(not out.exists(),"street final output exists")
    with tempfile.TemporaryDirectory(dir=out.parent) as temp:
        stage=Path(temp)/"PrimaryStreet"
        stage.mkdir()
        pilot=Path(temp)/"InventoryPilot"
        pilot.mkdir()
        (pilot/"pilot.json").write_text(json.dumps(dict(maxCell=4,minCell=-4,cells=81)))
        folder=stage/"Paint"
        folder.mkdir()
        marks,cells,street_sha,census=paint(world,pilot,original,revised,folder)
        street_summary=breakdown(street)
        tree_summary=breakdown(trees)
        paint_summary=breakdown(marks)
        receipt=dict(schema=SCHEMA,status="candidate-not-active",sourceCompleteSHA256=COMPLETE_SHA,
            sourceOwnershipSHA256=OWNERSHIP_SHA,sourceFrozenSHA256=FROZEN_SHA,
            sourceFurniture=source,sourceLandmarkSHA256=landmark_sha,sourceLaneSHA256=lane_sha,
            sourceStreetSHA256=street_sha,sourceTreeSitesSHA256=sites_sha,sourceTreeFiles=tree_files,
            streetSelection=selection,paintSelection=census,streetSummary=street_summary,
            treeSummary=tree_summary,paintSummary=paint_summary,
            temporaryProbeAnchor=spawn,paintClearanceMeters=SURFACE_CLEARANCE,
            paintTriangles=sum(c["triangles"] for c in cells),
            poseReceipts=save(stage/"furniture-edits.json",street),
            treeReceipts=save(stage/"tree-edits.json",trees),
            paintReceipts=save(stage/"paint-admission.json",marks),
            furnitureInventory=save(stage/"furniture-inventory.json",inventory(world,pilot)),
            paintCells=cells,limitations=[
                "source-named supported furniture only; unclassified templates remain review",
                "tree roots and marking footprints tested against final contact; no canopy, signal or light-render parity claim",
                "original mesh, material and texture resources retained; no default renderer switch",
                "temporary verification anchor is not a production spawn or save migration",
                "additional collision and GPU budgets require combined main-world acceptance"])
        data=json.dumps(receipt,separators=(",",":"),allow_nan=False).encode()
        (stage/"alignment.json").write_bytes(data)
        (stage/"alignment.sha256").write_text(sha(data)+"\n")
        os.rename(stage,out)
    print(json.dumps({k:v for k,v in receipt.items() if k not in ("paintCells","sourceTreeFiles")}))
    print("V15 primary street alignment SHA256 "+sha(data))

if __name__=="__main__":
    p=argparse.ArgumentParser()
    for n in ("world","complete","ownership","out"):
        p.add_argument(n,type=Path)
    a=p.parse_args()
    run(a.world,a.complete,a.ownership,a.out)
