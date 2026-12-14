"""Compile final-surface street pose receipts into exact source mesh sidecars.

The original mesh is not regenerated. This consumer accepts only the pinned
final alignment and original source poses. It preserves source identities,
colors, horizontal transforms, collision extents and review exclusions.
"""
import argparse
from collections import Counter, defaultdict
import json
import math
import os
from pathlib import Path
import tempfile

import numpy as np
from shapely.geometry import box, Point

from align_v15_primary_street import membership, solid_membership, OWNERSHIP_SHA, FROZEN_SHA
from build_v15_primary_ownership import COMPLETE_SHA, EXTENT, DOMAIN
from v15_urban_sources import read_bytes, sha
from v15_street_assets import load_poses, group_props
from v15_street_mesh import Admitted, StreetCell, KINDS
from verify_v15_street_pilot import inspect_cell, validate_geometry

ALIGNMENT_SHA = "9c142bd920357e2caf712b8b6164d5872d36f6e19e3e82abe6da279de1740a30"
SCHEMA = "nyc-v15-primary-street-mesh.v1"
UNCHANGED = [0,2,3,4,6,7,8,10,11,12,14,15,16,17,18,19]
REVIEW_SPAWN = Point(5, 50)


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def authenticated_alignment(folder):
    raw = (folder / "alignment.json").read_bytes()
    require(len(raw) <= 1024*1024 and sha(raw) == ALIGNMENT_SHA,
            "final alignment revision")
    m = json.loads(raw)
    require(m["schema"] == "nyc-v15-primary-street-alignment.v1" and
            m["status"] == "candidate-not-active" and
            m["sourceCompleteSHA256"] == COMPLETE_SHA and
            m["sourceOwnershipSHA256"] == OWNERSHIP_SHA and
            m["sourceFrozenSHA256"] == FROZEN_SHA and
            m["streetSummary"]["admitted"] == 476 and
            m["streetSummary"]["review"] == 19, "final alignment ancestry")
    r = m["poseReceipts"]
    require(r["file"] == "furniture-edits.json", "final pose receipt filename")
    data = read_bytes(folder / r["file"], r["bytes"], r["sha256"], 2*1024*1024)
    records = json.loads(data)
    require(len(records) == 495 and len({r["id"] for r in records}) == 495,
            "final prop census")
    require(Counter(r["status"] for r in records) == {"admitted":476,"review":19},
            "final prop status census")
    return m, records


def replay_pose(member, raw, edit, receipt):
    """Check original and translated pose bytes, then replay source vertices."""
    require(len(raw) == 80 and edit["id"] == member.id and
            edit["template"] == member.template.id and
            edit["originalSHA256"] == sha(raw), "source pose ancestry")
    old = np.frombuffer(raw, dtype="<f4").astype(np.float64)
    matrix = np.asarray(edit["matrix"], dtype=np.float64)
    require(matrix.shape == (16,) and np.isfinite(matrix).all() and
            np.array_equal(old[:16], member.matrix.reshape(16,order="F")) and
            old[16] == edit["rgb"] == member.rgb, "source pose values")
    translated = old.copy()
    translated[:16] = matrix
    encoded = translated.astype("<f4").tobytes()
    actual = np.frombuffer(encoded,dtype="<f4").astype(np.float64)
    require(sha(encoded) == edit["translatedSHA256"] and
            np.array_equal(actual[UNCHANGED], old[UNCHANGED]) and
            np.array_equal(actual, translated), "translated pose identity")
    mat = actual[:16].reshape(4,4,order="F")
    require(np.array_equal(mat[3], [0,0,0,1]), "translated affine matrix")
    expected = member.world().copy()
    expected[:,1] += receipt["offsetY"]
    if receipt["plane"] is not None:
        p = receipt["plane"]
        expected[:,1] += (p["dx"]*(expected[:,0]-receipt["x"]) +
                          p["dz"]*(expected[:,2]-receipt["z"]) +
                          receipt["supportError"])
    result = member.template.vertices @ mat[:3,:3].T + mat[:3,3]
    error = float(np.max(np.abs(expected-result)))
    require(np.isfinite(result).all() and np.max(np.abs(result)) <= 10000 and
            error <= .0002 and 0 <= edit["maximumPositionError"] <= .0002,
            "translated mesh parity")
    require(np.max(np.abs(result[:,[0,2]]-member.world()[:,[0,2]])) <= 1e-9,
            "horizontal mesh change")
    return member.rgb, result.reshape(-1,3,3)


def parse_solid(prop, receipt, vertices,*,extent=EXTENT):
    solid = receipt["obstacle"]
    if prop.plate:
        require(solid is None and receipt["plane"] is not None and
                not receipt["collisionCells"], "plate is visual only")
        return None
    require(receipt["plane"] is None and len(solid) == 7 and
            all(math.isfinite(v) for v in solid), "upright solid fields")
    x,z,hx,hz,yaw,low,high = solid
    require(0<hx<=.6 and 0<hz<=.6 and yaw==0 and low<high,
            "upright solid bounds")
    require(np.array_equal(np.asarray(solid,dtype=np.float32).astype(np.float64),solid),
            "solid source float32")
    a,b,c,d = prop.base_shape().bounds
    require(max(abs(x-(a+c)/2),abs(z-(b+d)/2),abs(hx-(c-a)/2),
                abs(hz-(d-b)/2)) <= .0002, "solid source footprint")
    body = np.concatenate([v.reshape(-1,3) for _,v in vertices])
    require(abs(high-body[:,1].max())<=.0002 and
            abs(low-min(body[:,1].min(),receipt["targetMin"]))<=.0002,
            "solid vertical extent")
    require(receipt["collisionCells"] == solid_membership(solid,extent),
            "solid cross-cell membership")
    require(box(x-hx,z-hz,x+hx,z+hz).distance(REVIEW_SPAWN)>1.49,
            "primary review spawn clearance")
    return tuple(solid)


def build_item(prop, receipt, raw,*,domain=DOMAIN,extent=EXTENT):
    require(receipt["kind"] == prop.kind and
            receipt["sourcePoseIDs"] == [m.id for m in prop.members] and
            receipt["sourceTemplateIDs"] == [m.template.id for m in prop.members] and
            (receipt["x"],receipt["z"]) == prop.anchor and
            len(receipt["edits"]) == len(prop.members), "final group identity")
    vertices = tuple(replay_pose(member,raw[member.id*80:(member.id+1)*80],edit,receipt)
                     for member,edit in zip(prop.members,receipt["edits"]))
    shape = prop.full_shape()
    require(domain.covers(shape) and receipt["visualCells"] == membership(shape,extent),
            "final visual membership")
    solid = parse_solid(prop,receipt,vertices,extent=extent)
    return Admitted(prop,vertices,prop.base_shape(),shape,{},solid)


def cell_order(key):
    return key[1], key[0]


def compile_cells(world, alignment):
    manifest, records = authenticated_alignment(alignment)
    result=compile_records(world,manifest,records,domain=DOMAIN,extent=EXTENT)
    require(len(result[1])==476,"admitted prop total")
    return (manifest,*result)


def compile_records(world,manifest,records,*,domain,extent):
    poses, selection, source = load_poses(world, domain)
    require(selection == manifest["streetSelection"] and source == manifest["sourceFurniture"],
            "original source inventory")
    props, held = group_props(poses)
    by_id = {p.id:p for p in props}
    all_sources = [i for r in records for i in r["sourcePoseIDs"]]
    require(len(all_sources)==len(set(all_sources))==len(poses) and
            set(all_sources)=={p.id for p in poses},"original selected pose partition")
    index=json.loads((world/"furniture.index.json").read_bytes())
    raw=read_bytes(world/"furniture-poses.bin",index["poseBytes"],index["poseSHA256"],128*1024*1024)
    cells={key:StreetCell(*key) for key in sorted(extent,key=cell_order)}
    admitted={}
    memberships={}
    kinds=Counter()
    for r in sorted(records,key=lambda r:r["id"]):
        ident=r["id"]
        if r["status"]=="review":
            require(bool(r["reason"]) and (ident in by_id or ident in held),
                    "unresolved prop identity")
            continue
        require(ident in by_id and ident not in admitted,"admitted prop identity")
        item=build_item(by_id[ident],r,raw,domain=domain,extent=extent)
        touched=[]
        candidates={tuple(k) for k in r["visualCells"]+r["collisionCells"]}
        for key in sorted(candidates,key=cell_order):
            require(key in cells,"prop domain")
            count=cells[key].add(item)
            if count:
                touched.append([*key,count])
        require(bool(touched),"admitted source mesh disappeared")
        admitted[ident]=r
        memberships[ident]=touched
        kinds[item.prop.kind]+=1
    require(len(admitted)==sum(r["status"]=="admitted" for r in records),"admitted prop total")
    return cells, admitted, memberships, by_id, kinds


def validate_output(folder, rows, admitted, memberships, by_id):
    """Read encoded bytes back through the independent existing street parser."""
    visual=defaultdict(list)
    solids=defaultdict(dict)
    for row in rows:
        key=row["x"],row["z"]
        instances,collision=inspect_cell(folder,row)
        for ident,(kind,v) in instances.items():
            require(ident in admitted and kind==admitted[ident]["kind"],
                    "output unadmitted visual")
            visual[ident].append((key,v))
        for ident,solid in collision.items():
            require(ident in admitted and tuple(admitted[ident]["obstacle"])==solid,
                    "output unadmitted collision")
            solids[ident][key]=solid
    require(set(visual)==set(admitted),"output visual coverage")
    require(set(solids)=={i for i,r in admitted.items() if r["obstacle"] is not None},
            "output solid coverage")
    for ident,r in admitted.items():
        actual=sorted([*key,len(v)] for key,v in visual[ident])
        require(actual==sorted(memberships[ident]),"output visual cell membership")
        require(set(solids.get(ident,{}))=={tuple(k) for k in r["collisionCells"]},
                "output collision cell membership")
        validate_geometry(by_id[ident],r,visual[ident])
    return len(solids)


def run(world, alignment, out):
    m,cells,admitted,memberships,by_id,kinds=compile_cells(world,alignment)
    require(not out.exists(),"street mesh output exists")
    out.parent.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out.parent) as td:
        stage=Path(td)/"PrimaryStreetMesh"
        folder=stage/"Street"
        folder.mkdir(parents=True)
        rows=[]
        for (x,z),cell in cells.items():
            data=cell.encode()
            name=f"{x}_{z}.str"
            (folder/name).write_bytes(data)
            row=dict(x=x,z=z,file=name,bytes=len(data),sha256=sha(data),
                     triangles=cell.triangles,instances=len(cell.records),solids=len(cell.solids),
                     kinds=dict(cell.counts))
            require(row["triangles"]*96+row["instances"]*32+row["solids"]*144<=8*1024*1024,
                    "street mesh cell memory model")
            rows.append(row)
        solid_count=validate_output(folder,rows,admitted,memberships,by_id)
        result=dict(schema=SCHEMA,status="candidate-not-active",
                    sourceAlignmentSHA256=ALIGNMENT_SHA,sourceCompleteSHA256=COMPLETE_SHA,
                    sourceOwnershipSHA256=OWNERSHIP_SHA,sourceFrozenSHA256=FROZEN_SHA,
                    sourceFurniture=m["sourceFurniture"],sourcePoseReceipt=m["poseReceipts"]["sha256"],
                    admittedProps=len(admitted),reviewedProps=19,kinds=dict(kinds),
                    admittedSolids=solid_count,triangles=sum(r["triangles"] for r in rows),
                    instanceMemberships=sum(r["instances"] for r in rows),
                    solidMemberships=sum(r["solids"] for r in rows),cells=rows,
                    limitations=["original source mesh and colors, no new light emission",
                                 "native runtime activation still requires exact manifest pin and budget",
                                 "no trees, default world switch or IPA"])
        payload=json.dumps(result,separators=(",",":"),allow_nan=False).encode()
        (stage/"street-mesh.json").write_bytes(payload)
        (stage/"street-mesh.sha256").write_text(sha(payload)+"\n")
        os.rename(stage,out)
    print(json.dumps({k:v for k,v in result.items() if k!="cells"}))
    print("V15 primary street mesh SHA256 "+sha(payload))


if __name__=="__main__":
    p=argparse.ArgumentParser()
    for n in ("world","alignment","output"):
        p.add_argument(n,type=Path)
    a=p.parse_args()
    run(a.world,a.alignment,a.output)
