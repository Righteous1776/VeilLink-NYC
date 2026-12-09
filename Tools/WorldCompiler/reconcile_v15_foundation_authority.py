"""Re-admit existing authored building groups against the unified ground.

Retain original building translation, lot membership, footprint and
component identity. Generate actual foundation and building cell meshes
using the new terrain's exact plane intersections. A group outside its
existing cut/fill policy remains held in every intersecting cell.
"""
import argparse
from collections import Counter
from dataclasses import replace
import json
import math
import os
from pathlib import Path
import struct
import tempfile

import numpy as np
from shapely.geometry import box

from assemble_v15_road_ground_authority import EXTENT, rows_by_cell
from build_v15_slope_pilot import recover_groups
from verify_v15_urban_pilot import read_cell
from v15_authority_terrain_field import TerrainField
from v15_slope_grade import POLICY, section_shapes
from v15_slope_mesh import SlopeMesh, edge_segments
from v15_urban_mesh import CellMesh, PAD_RGB, GROUND_BOX, AIR_BOX, tessellate
from v15_urban_sources import Spatial, read_json, read_bytes, sha, STATIC_SHA, MASS_SHA

SCHEMA="nyc-v15-authority-foundations.v1"
MAGIC=b"NYCFND01"
HEADER=struct.Struct("<8sii5I")
DISTRICT=box(-256,-256,320,320)
EPS=1e-6
MAX_VISUAL=131072
MAX_OBSTACLES=8000


def require(ok,label):
    if not ok:
        raise ValueError(label)


def grade_sections(group,step):
    if step is None:
        return [(group.level,group.footprint)]
    return [(s.level,s.footprint) for s in step.sections]


def reconcile_group(field,group,step):
    section_stats=[]
    area=cut=fill=0.
    low,high=math.inf,-math.inf
    maximum_cut=maximum_fill=0.
    for level,shape in grade_sections(group,step):
        s=field.section(shape,level)
        # Original authored level is already a float32. Do not translate
        # building components independently or recenter the grade.
        volume=s.volumes(0.)
        section_stats.append(dict(levelY=level,area=shape.area,terrainMin=volume.low,
                                  terrainMax=volume.high,cutVolume=volume.cut,fillVolume=volume.fill,
                                  maxCut=volume.max_cut,maxFill=volume.max_fill,
                                  affinePieces=len(s.pieces)))
        area+=shape.area
        cut+=volume.cut
        fill+=volume.fill
        low=min(low,volume.low)
        high=max(high,volume.high)
        maximum_cut=max(maximum_cut,volume.max_cut)
        maximum_fill=max(maximum_fill,volume.max_fill)
    require(abs(area-group.footprint.area)<=max(1e-6,area*1e-8),"foundation section area")
    mean_displacement=(cut+fill)/area
    limit=1.5 if step is None else POLICY["maxCut"]
    fill_limit=1.5 if step is None else POLICY["maxFill"]
    mean_limit=None if step is None else POLICY["meanAbsoluteDisplacement"]
    failures=[]
    if maximum_cut>limit+EPS:failures.append("cut-limit")
    if maximum_fill>fill_limit+EPS:failures.append("fill-limit")
    if mean_limit is not None and mean_displacement>mean_limit+EPS:
        failures.append("mean-displacement-limit")
    record=dict(group.record(),gradeMethod="level-source-base-v1" if step is None else "stepped-source-base-v1",
                priorTerrainMin=group.low,priorTerrainMax=group.high,
                priorMaxCut=group.cut,priorMaxFill=group.fill,
                terrainMin=low,terrainMax=high,maxCut=maximum_cut,maxFill=maximum_fill,
                cutVolume=cut,fillVolume=fill,meanAbsoluteDisplacement=mean_displacement,
                gradeSections=section_stats,policy=dict(maxCut=limit,maxFill=fill_limit,
                                                        meanAbsoluteDisplacement=mean_limit),
                status="review" if failures else "admitted-fixed-level",reasons=failures)
    if failures:
        return None,record
    return replace(group,low=low,high=high,cut=maximum_cut,fill=maximum_fill),record


def emit_level(cell,group,field):
    """Use actual recovered triangle edge intersections, not old DEM edges."""
    mask=group.footprint.intersection(cell.cell_shape)
    for q in tessellate(mask):
        cell.add([(x,group.level,z) for x,z in q],PAD_RGB,"pad")
    boundary=group.footprint.boundary.intersection(cell.cell_shape)
    for a,b in edge_segments(boundary):
        chain=field.edge(a,b)
        for u,v in zip(chain,chain[1:]):
            SlopeMesh.quad(cell,(u[0],u[1]-.2,u[2]),(v[0],v[1]-.2,v[2]),
                           group.level,group.level)


def encode(cell):
    n=cell.triangles
    p=cell.counters["pad"]+cell.counters["skirt"]
    b=cell.counters["building"]
    require(n==p+b and 0<=n<=MAX_VISUAL and not cell.contact,
            "foundation visual span")
    require(len(cell.ground_boxes)<=MAX_OBSTACLES and
            len(cell.air_boxes)<=MAX_OBSTACLES,"foundation obstacle budget")
    out=bytearray(HEADER.pack(MAGIC,cell.x,cell.z,n,len(cell.ground_boxes),
                              len(cell.air_boxes),b,p))
    out.extend(cell.visual)
    for ident,row in sorted(cell.ground_boxes.items()):
        out.extend(GROUND_BOX.pack(ident,*row))
    for ident,row in sorted(cell.air_boxes.items()):
        out.extend(AIR_BOX.pack(ident,*row))
    return bytes(out)


def decode(raw,cell):
    require(len(raw)>=HEADER.size,"foundation header")
    magic,x,z,n,g,a,b,p=HEADER.unpack_from(raw)
    require(magic==MAGIC and (x,z)==cell,"foundation header identity")
    require(0<=n<=MAX_VISUAL and n==b+p and 0<=g<=a<=MAX_OBSTACLES,
            "foundation counts")
    require(len(raw)==HEADER.size+n*48+g*GROUND_BOX.size+a*AIR_BOX.size,
            "foundation binary span")
    visual=np.frombuffer(raw,dtype="<f4",offset=HEADER.size,count=n*12).reshape(n,3,4)
    require(np.isfinite(visual).all() and
            (visual[:,:,[0,2]]>=0).all() and (visual[:,:,[0,2]]<=64).all() and
            (np.abs(visual[:,:,1])<=10000).all(),"foundation vertex domain")
    rgb=visual[:,:,3]
    require((rgb>=0).all() and (rgb<=16777215).all() and
            (rgb==np.floor(rgb)).all() and (rgb==rgb[:,:1]).all(),
            "foundation color parity")
    if n:
        xyz=visual[:,:,:3].astype(np.float64)
        cross=np.cross(xyz[:,1]-xyz[:,0],xyz[:,2]-xyz[:,0])
        require((np.linalg.norm(cross,axis=1)>2e-10).all(),"foundation face area")
    cursor=HEADER.size+n*48
    boxes,air={},{}
    for count,fmt,target in ((g,GROUND_BOX,boxes),(a,AIR_BOX,air)):
        previous=-1
        for _ in range(count):
            ident,*values=fmt.unpack_from(raw,cursor)
            cursor+=fmt.size
            require(previous<ident<1000000 and all(math.isfinite(v) for v in values)
                    and 0<values[2]<=5000 and 0<values[3]<=5000,
                    "foundation obstacle extent")
            if target is air:require(values[5]<values[6],"foundation air range")
            target[ident]=tuple(values)
            previous=ident
    require(cursor==len(raw) and set(boxes).issubset(air) and
            all(air[k][:5]==v for k,v in boxes.items()),"foundation obstacle parity")
    return visual,boxes,air,dict(buildingTriangles=b,padTriangles=p)


def compare_obstacles(old_ground,old_air,ground,air):
    require(ground==old_ground and set(air)==set(old_air),
            "foundation original obstacle membership")
    changes=0
    maximum=0.
    for ident,row in air.items():
        before=old_air[ident]
        require(row[:5]==before[:5] and row[6]==before[6],
                "foundation changed original body transform")
        delta=abs(row[5]-before[5])
        require(delta<=.12001,"foundation unexpected lower support change")
        if delta>1e-6:changes+=1
        maximum=max(maximum,delta)
    return changes,maximum


def build(authority,urban,world,prior_path,slope_path,out):
    field=TerrainField(authority)
    old=read_json(urban/"Urban"/"urban.json")
    prior=read_json(prior_path)
    slope=read_json(slope_path)
    require(slope["parentAuditSHA256"]==sha(prior_path.read_bytes()),
            "foundation audit ancestry")
    require(old["schema"]=="nyc-v15-urban-pilot.v1" and old["status"]=="diagnostic-only"
            and old["sourceStaticSHA256"]==STATIC_SHA and old["sourceMassingSHA256"]==MASS_SHA
            and old["sourceDomainAuditSHA256"]==sha(slope_path.read_bytes())
            and old["sourceGroundManifestSHA256"]==field.manifest["sourcePilotSHA256"]
            and sha((urban/"pilot.json").read_bytes())==field.manifest["sourcePilotSHA256"],
            "foundation original urban identity")
    previous=rows_by_cell(old,"foundation old urban")
    originals,stepped=recover_groups(world,prior,slope,DISTRICT)
    groups=originals+[g for g,_ in stepped]
    step_map={g.id:step for g,step in stepped}
    source_groups={g.id:g for g in groups}
    require(len(source_groups)==old["districtGroups"] and
            sum(len(g.members) for g in groups)==old["districtComponents"],
            "foundation old group coverage")
    spatial=Spatial((g.id,g.full_footprint) for g in groups)
    records=[]
    admitted={}
    for g in sorted(groups,key=lambda g:g.id):
        revision,row=reconcile_group(field,g,step_map.get(g.id))
        if revision is not None:admitted[g.id]=revision
        records.append(row)
    require(not out.exists(),"foundation output exists")
    out.parent.mkdir(parents=True,exist_ok=True)
    totals=Counter()
    cell_rows=[]
    max_bottom_delta=0.
    with tempfile.TemporaryDirectory(dir=out.parent) as td:
        stage=Path(td)/"Foundations"
        stage.mkdir()
        for key in sorted(EXTENT,key=lambda k:(k[1],k[0])):
            x,z=key
            row=previous[key]
            c=CellMesh(x,z)
            ids=sorted(i for i,_ in spatial.intersections(c.cell_shape))
            require(set(ids)==set(row["groupIDs"]),"foundation original cell group identity")
            receipt=dict(x=x,z=z,sourceUrbanCellSHA256=row["sha256"],
                         terrainSHA256=field.rows[key]["sha256"],groupIDs=ids)
            held=[i for i in ids if i not in admitted]
            if held:
                cell_rows.append(dict(receipt,status="review",reason="held-group",
                                      heldGroupIDs=held))
                totals["heldCells"]+=1
                continue
            for i in ids:
                g=admitted[i]
                step=step_map.get(i)
                if step is not None:
                    # Step geometry's horizontal sections and levels are
                    # immutable; only its external terrain edge source changes.
                    step.emit(c,field)
                else:
                    emit_level(c,g,field)
                for m in g.members:
                    if m.footprint().intersects(c.cell_shape):
                        c.building(m,g)
            raw=encode(c)
            v,ground,air,metrics=decode(raw,key)
            _,_,old_ground,old_air=read_cell(urban/"Urban",row)
            changes,delta=compare_obstacles(old_ground,old_air,ground,air)
            max_bottom_delta=max(max_bottom_delta,delta)
            name=f"{x}_{z}.fnd"
            (stage/name).write_bytes(raw)
            cell_rows.append(dict(receipt,status="admitted",file=name,bytes=len(raw),
                                  sha256=sha(raw),visualTriangles=len(v),groundBoxes=len(ground),
                                  airBoxes=len(air),adjustedAirBottoms=changes,**metrics))
            totals["admittedCells"]+=1
            totals["buildingTriangles"]+=metrics["buildingTriangles"]
            totals["padTriangles"]+=metrics["padTriangles"]
            totals["groundMemberships"]+=len(ground)
            totals["airMemberships"]+=len(air)
            totals["adjustedAirBottoms"]+=changes
            totals["bytes"]+=len(raw)
        require(len(cell_rows)==81 and totals["admittedCells"]+totals["heldCells"]==81,
                "foundation cell accounting")
        report=dict(schema=SCHEMA,status="diagnostic-only",
                    sourceAuthoritySHA256=sha((authority/"adaptive.json").read_bytes()),
                    sourceUrbanSHA256=sha((urban/"Urban"/"urban.json").read_bytes()),
                    sourcePriorAuditSHA256=sha(prior_path.read_bytes()),
                    sourceSlopeAuditSHA256=sha(slope_path.read_bytes()),
                    groups=len(groups),admittedGroups=len(admitted),heldGroups=len(groups)-len(admitted),
                    originalComponents=old["districtComponents"],
                    maximumAirBottomChange=max_bottom_delta,totals=dict(totals),
                    records=records,cells=cell_rows,limitations=[
                        "source building positions and group translations unchanged",
                        "game foundations, not verified real building basements or entrances",
                        "only admitted cells emitted; a held group blocks every touched cell",
                        "foundation meshes are separate from classified street pages",
                        "no production publication or complete cell activation"])
        (stage/"foundations.json").write_text(json.dumps(report,separators=(",",":"),allow_nan=False))
        os.rename(stage,out)
    print(json.dumps({k:v for k,v in report.items() if k not in ("records","cells")}))


if __name__=="__main__":
    p=argparse.ArgumentParser()
    for n in ("authority","urban","world","prior","slope","output"):
        p.add_argument(n,type=Path)
    a=p.parse_args()
    build(a.authority,a.urban,a.world,a.prior,a.slope,a.output)
