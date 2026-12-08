"""Build the next isolated urban diagnostic from verified existing resources.

No production-city replacement. Original road, survey, massing and audit packs
stay immutable; omitted buildings are explicitly counted and remain review.
"""
import argparse
from collections import Counter
import json
import math
import os
from pathlib import Path
import shutil
import struct
import tempfile

import numpy as np
from shapely.geometry import Polygon, box
from shapely.ops import unary_union

from v15_urban_sources import (
    STATIC_SHA,MASS_SHA,DISTRICT,EPS,Spatial,sha,read_bytes,read_json,load_masses,parts,finite
)
from v15_urban_grade import Survey,GradedGroup
from v15_urban_mesh import CellMesh,TERRAIN_RGB
from pack_v15_elevation import HEADER as ELEV_HEADER

def read_survey(root,radius=2):
    if radius not in (2,4):
        raise ValueError('survey extent')
    count_cells=(radius*2+1)**2
    node_side=(radius*2+1)*64+1
    index=read_json(root/"index.json")
    if index["format"]!="NYCELEV-PACK1" or index["spacing"]!=1 or index["verticalDatum"]!="NAVD88" or len(index["tiles"])!=count_cells:
        raise ValueError("diagnostic survey format")
    raw=(root/"height.bin").read_bytes()
    if len(raw)!=index["byteCount"]:
        raise ValueError("diagnostic survey extent")
    nodes={}
    seen=set()
    offset=0
    for r in index["tiles"]:
        x,z=r["x"],r["z"]
        if not -radius<=x<=radius or not -radius<=z<=radius or (x,z) in seen or r["offset"]!=offset or r["length"]!=16924:
            raise ValueError("diagnostic survey cell")
        b=raw[offset:offset+r["length"]]
        offset+=len(b)
        seen.add((x,z))
        if sha(b)!=r["sha256"] or ELEV_HEADER.unpack_from(b)!=(b"NYCELEV1",x,z,1,65):
            raise ValueError("diagnostic survey checksum")
        h=struct.unpack_from("<4225i",b,24)
        for i,value in enumerate(h):
            if not -1000000<=value<=1000000:
                raise ValueError("diagnostic missing elevation")
            key=(x*64+i%65,z*64+i//65)
            if key in nodes and nodes[key]!=value:
                raise ValueError("diagnostic survey seam")
            nodes[key]=value
    if offset!=len(raw) or len(nodes)!=node_side**2:
        raise ValueError("diagnostic survey coverage")
    return Survey(nodes)

def reconstruct_groups(report,masses,district=DISTRICT):
    if report["schema"]!="nyc-v15-urban-domain-audit.v1" or report["status"]!="candidate-not-active" or report["sourceMassingSHA256"]!=MASS_SHA or report["sourceStaticSHA256"]!=STATIC_SHA:
        raise ValueError("domain audit identity")
    groups=[]
    seen=set()
    count=0
    for r in report["records"]:
        ids=r["members"]
        if not ids or len(set(ids))!=len(ids) or not set(ids).issubset(masses) or seen.intersection(ids):
            raise ValueError("domain membership")
        seen.update(ids)
        if r["status"]!="level-group-candidate":
            continue
        count+=1
        rows=[masses[i] for i in ids]
        full=unary_union([m.footprint() for m in rows])
        base=[m for m in rows if m.id in r["groundIDs"]]
        if not base or set(r["groundIDs"])!={m.id for m in base} or not all(-.1<=m.base<=.5 for m in base):
            raise ValueError("group ground support")
        footprint=unary_union([m.footprint() for m in base])
        expected=unary_union([Polygon(p["exterior"],p["holes"]) for p in r["footprint"]])
        if expected.symmetric_difference(footprint).area>1e-6 or abs(footprint.area-r["footprintArea"])>1e-6:
            raise ValueError("grade footprint mismatch")
        numbers=[r[k] for k in ("levelY","offsetY","terrainMin","terrainMax","maxCut","maxFill")]
        if not finite(numbers,10000) or not 0<=r["maxCut"]<=1.5 or not 0<=r["maxFill"]<=1.5 or r["terrainMin"]>r["terrainMax"]:
            raise ValueError("grade bounds")
        if not district.covers(full):
            continue
        groups.append(GradedGroup(r["id"],r["lot"],rows,r["groundIDs"],footprint,full,*numbers))
    if seen!=set(masses) or count!=report["acceptedGroups"] or (district.equals(DISTRICT) and len(groups)!=report["districtGroups"]):
        raise ValueError("audit coverage")
    return groups

def read_road_cell(root,row,materials):
    n=row["triangles"]
    ox,oz=row["x"]*64,row["z"]*64
    tri=read_bytes(root/f"{row['x']}_{row['z']}.tri",n*36,row["geometrySHA256"])
    world=np.frombuffer(tri,dtype="<f4").reshape(n,3,3)
    rows=[]
    colors=[]
    contact=[]
    cursor=0
    for i,p in enumerate(row["pages"]):
        if p["page"]!=i or p["firstTriangle"]!=cursor or p["stem"]!=f"{row['x']}_{row['z']}_p{i}":
            raise ValueError("road page sequence")
        k=p["triangles"]
        g=read_bytes(root/(p["stem"]+".metal"),k*48,p["geometrySHA256"])
        m=read_bytes(root/(p["stem"]+".mat"),k*2,p["materialSHA256"])
        read_bytes(root/(p["stem"]+".uvn"),k*36,p["attributeSHA256"])
        local=np.frombuffer(g,dtype="<f4").reshape(k,3,4)
        ids=np.frombuffer(m,dtype="<u2")
        if not np.isfinite(local).all() or (ids>=len(materials)).any():
            raise ValueError("road geometry/material")
        coords=local[:,:,:3].copy()
        coords[:,:,0]+=ox
        coords[:,:,2]+=oz
        if not np.array_equal(coords,world[cursor:cursor+k]):
            raise ValueError("road local-world identity")
        rgb=np.array([materials[int(i)]["legacyRGB"] for i in ids])
        if not np.array_equal(local[:,:,3],np.broadcast_to(rgb[:,None],(k,3))):
            raise ValueError("road RGB identity")
        families=[materials[int(i)]["family"] for i in ids]
        if any(s not in {"road-surface","sidewalk","curb","park-lawn","park-paving"} for s in families):
            raise ValueError("road family")
        rows.append(coords)
        colors.extend(rgb.tolist())
        contact.extend(s!="curb" for s in families)
        cursor+=k
    if cursor!=n:
        raise ValueError("road page coverage")
    return np.concatenate(rows),colors,contact

def background_cell(survey,x,z):
    rows=[]
    for j in range(z*64,(z+1)*64):
        for i in range(x*64,(x+1)*64):
            for t in survey.triangles(i,j):
                rows.append([(p[0],p[1]-.2,p[2]) for p in t])
    return rows

def run(base,world,audit_path,output):
    manifest=read_json(base/"pilot.json")
    if manifest["schema"]!="nyc-v15-ground-pilot.v1" or manifest["status"]!="diagnostic-only" or manifest["sourceStaticSHA256"]!=STATIC_SHA or manifest["cells"]!=25:
        raise ValueError("ground lab source")
    ground=base/"Ground"
    ground_index=read_json(ground/"alignment-index.json")
    for path,key in ((ground/"alignment-index.json","groundIndexSHA256"),(ground/"materials.json","materialsSHA256"),
                     (base/"Elevation"/"index.json","elevationIndexSHA256"),(base/"Elevation"/"height.bin","elevationBinarySHA256")):
        if sha(path.read_bytes())!=manifest[key]:
            raise ValueError("ground lab digest")
    materials=read_json(ground/"materials.json")
    if len(ground_index["tiles"])!=25 or ground_index["triangles"]!=manifest["triangles"] or ground_index["sourceStaticSHA256"]!=STATIC_SHA:
        raise ValueError("ground lab coverage")
    audit=read_json(audit_path)
    masses,_,_=load_masses(world)
    groups=reconstruct_groups(audit,masses)
    if not groups:
        raise ValueError("no admitted complete groups in district")
    group_index=Spatial((g.id,g.full_footprint) for g in groups)
    by_id={g.id:g for g in groups}
    survey=read_survey(base/"Elevation")
    # Include any shared-edge sample on the top/right limit without
    # extrapolation. Survey.sample accepts adjacent available quads.
    if output.exists():
        raise ValueError("output exists")
    output.parent.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=output.parent) as tmp:
        stage=Path(tmp)/"V15UrbanPilot"
        shutil.copytree(base,stage)
        urban=stage/"Urban"
        urban.mkdir()
        cells=[]
        spawn=None
        counts=Counter()
        for row in ground_index["tiles"]:
            x,z=row["x"],row["z"]
            cell=CellMesh(x,z)
            candidates=[by_id[i] for i,p in group_index.intersections(cell.cell_shape)]
            mask=unary_union([g.footprint.intersection(cell.cell_shape) for g in candidates])
            mesh,colors,contact=read_road_cell(ground,row,materials)
            cell.surface_batch(mesh,colors,contact,mask,"road")
            back=background_cell(survey,x,z)
            cell.surface_batch(back,[TERRAIN_RGB]*len(back),[False]*len(back),mask,"context")
            for g in candidates:
                cell.pad(g,survey)
                for m in g.members:
                    if m.footprint().intersects(cell.cell_shape):
                        cell.building(m,g)
            data=cell.finish()
            name=f"{x}_{z}.urb"
            (urban/name).write_bytes(data)
            if (x,z)==(0,0):
                spawn=cell.spawn()
            counts.update(cell.counters)
            cells.append(dict(x=x,z=z,file=name,bytes=len(data),sha256=sha(data),visualTriangles=cell.triangles,
                              contactTriangles=len(cell.contact),groundBoxes=len(cell.ground_boxes),airBoxes=len(cell.air_boxes),
                              buildingTriangles=cell.counters["building"],padTriangles=cell.counters["pad"]+cell.counters["skirt"],
                              sourceArea=cell.source_area,removedArea=cell.removed_area,retainedArea=cell.retained_area,quantizedArea=cell.quantized_area,
                              groupIDs=[g.id for g in candidates]))
        if len(cells)!=25 or len({(r["x"],r["z"]) for r in cells})!=25 or spawn is None or counts["building"]<=0 or counts["pad"]<=0:
            raise ValueError("urban pilot coverage")
        admitted=set(m.id for g in groups for m in g.members)
        report=dict(schema="nyc-v15-urban-pilot.v1",status="diagnostic-only",
                    sourceGroundManifestSHA256=sha((base/"pilot.json").read_bytes()),sourceDomainAuditSHA256=sha(audit_path.read_bytes()),
                    sourceStaticSHA256=STATIC_SHA,sourceMassingSHA256=MASS_SHA,
                    districtGroups=len(groups),districtComponents=len(admitted),
                    regionalUnresolvedGroups=audit["groupedBuildings"]-audit["acceptedGroups"],
                    spawn=spawn,cells=cells,counters=dict(counts),
                    visualTriangles=sum(r["visualTriangles"] for r in cells),
                    contactTriangles=sum(r["contactTriangles"] for r in cells),
                    groundBoxMemberships=sum(r["groundBoxes"] for r in cells),
                    airBoxMemberships=sum(r["airBoxes"] for r in cells),
                    gradedProjectedArea=sum(g.footprint.area for g in groups),
                    maxCut=max(g.cut for g in groups),maxFill=max(g.fill for g in groups),
                    limitations=["original authored game lot domains, not legal parcels","simplified diagnostic massing colors and foundation skirt",
                                 "unresolved structures omitted from this isolated lab","no production-city, entrances or full PBR activation"])
        (urban/"urban.json").write_text(json.dumps(report,separators=(",",":")))
        os.rename(stage,output)
    print(json.dumps({k:v for k,v in report.items() if k!="cells"}))

if __name__=="__main__":
    p=argparse.ArgumentParser()
    for name in ("base","world","audit","output"):
        p.add_argument(name,type=Path)
    a=p.parse_args()
    run(a.base,a.world,a.audit,a.output)
