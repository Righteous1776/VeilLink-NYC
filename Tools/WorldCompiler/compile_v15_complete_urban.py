"""Compose a diagnostic complete-cell pack without flattening render layers.

Use the already verified 81-cell road and foundation artifacts. The
published source is one immutable parent revision per cell; no old
geometry can accidentally be combined with a new contact payload.
Roads remain lossless indexed pages with per-triangle material IDs.
Bare-earth context and foundations are separate render-only layers.
"""
import argparse
from collections import Counter
from dataclasses import dataclass
import hashlib
import json
import os
from pathlib import Path
import struct
import tempfile

import numpy as np
import shapely
from shapely.affinity import translate
from shapely.geometry import Polygon, box
from shapely.ops import unary_union

from assemble_v15_road_ground_authority import (
    HYBRID_SCHEMA, EXTENT, rows_by_cell, load_mesh,
)
from reconcile_v15_foundation_authority import (
    SCHEMA as FOUNDATION_SCHEMA, decode as decode_foundation,
)
from v15_complete_road_clipping import (
    Page, clip_page, concatenate, context_page, det,
)
from v15_indexed_road_pages import encode, decode
from v15_urban_sources import read_bytes, read_json, sha
from v15_urban_mesh import TERRAIN_RGB

SCHEMA="nyc-v15-complete-urban.v1"
ROAD_SCHEMA="nyc-v15-complete-curve-roads.v1"
CONTEXT_MAGIC=b"NYCCTX01"
CONTEXT_HEADER=struct.Struct("<8siiI")
VISUAL_LIMIT=262144
CONTACT_LIMIT=131072
CONTEXT_LIMIT=131072
PAGE_LIMIT=16000
HALO_BUDGET=128*1024*1024
REQUEST_BUDGET=20*1024*1024
ALLOWED={"road-surface","sidewalk","curb","park-paving","park-lawn"}


def require(ok,label):
    if not ok:
        raise ValueError(label)


def get_mask(records,ids,key):
    x,z=key
    extent=box(x*64,z*64,(x+1)*64,(z+1)*64)
    polys=[]
    for i in ids:
        row=records[i]
        require(row["status"]=="admitted-fixed-level","composition held building group")
        for p in row["footprint"]:
            shape=Polygon(p["exterior"],p["holes"])
            require(shape.is_valid and shape.area>0,"composition source footprint")
            polys.append(shape.intersection(extent))
    return translate(unary_union(polys),xoff=-x*64,yoff=-z*64)


def verify_mask(page,mask,label):
    if mask.is_empty or not len(page):
        return 0.
    q=page.geometry[:,:,[0,2]]
    lo,hi=q.min(axis=1),q.max(axis=1)
    a,b,c,d=mask.bounds
    selected=q[(lo[:,0]<=c)&(hi[:,0]>=a)&(lo[:,1]<=d)&(hi[:,1]>=b)]
    if not len(selected):return 0.
    residual=float(shapely.area(shapely.intersection(shapely.polygons(selected),mask)).sum())
    require(residual<=max(.02,mask.length*.0002),label+" building overlap")
    return residual


def source_pages(root,row,table):
    x,z=row["x"],row["z"]
    original_hash=hashlib.sha256()
    count=contact=0
    family=np.asarray([m["family"] for m in table])
    for i,p in enumerate(row["pages"]):
        n=p["triangles"]
        stem=f"{x}_{z}_p{i}"
        require(p["page"]==i and p["stem"]==stem and p["firstTriangle"]==count
                and 0<n<=PAGE_LIMIT,"composition source page")
        page=Page.read(
            read_bytes(root/(stem+".metal"),n*48,p["geometrySHA256"]),
            read_bytes(root/(stem+".uvn"),n*36,p["attributeSHA256"]),
            read_bytes(root/(stem+".mat"),n*2,p["materialSHA256"]),
        )
        page.validate(table)
        require(set(family[page.materials]).issubset(ALLOWED),"composition source family")
        original_hash.update(page.world_xyz(x,z).tobytes())
        count+=len(page)
        contact+=int(np.count_nonzero(family[page.materials]!="curb"))
        yield page
    require(count==row["triangles"] and contact==row["contactTriangles"] and
            original_hash.hexdigest()==row["geometrySHA256"],"composition source geometry digest")


@dataclass
class Prepared:
    parent:dict
    indexed:dict
    files:dict
    receipt:dict


def modeled_cost(render_bytes,contact_count,context_bytes,foundation_bytes,ground,air,max_page):
    """Provisional model, not measured process RSS.

    Separate persistent residency and one transient preparation charge.
    Contact bin allowance is 24 bytes/triangle in addition to native
    ground copy. The native verifier later measures actual vector capacity.
    """
    native=contact_count*(36+24)+ground*64+air*80+4096
    resident=render_bytes*2+context_bytes*2+foundation_bytes*2+native
    scratch=max_page*86+contact_count*36
    return resident,resident+scratch


def halo_budget(rows):
    by={(r["x"],r["z"]):r for r in rows}
    result=[]
    for z in range(-3,4):
        for x in range(-3,4):
            halo=[by[a,b] for b in range(z-1,z+2) for a in range(x-1,x+2)]
            if any(r["status"]!="admitted" for r in halo):
                result.append(dict(x=x,z=z,status="geometry-review",resident=None,peak=None))
                continue
            resident=sum(r["residentModelBytes"] for r in halo)
            peak=max(resident+r["requestModelBytes"]-r["residentModelBytes"] for r in halo)
            allowed=peak<=HALO_BUDGET and all(r["requestModelBytes"]<=REQUEST_BUDGET for r in halo)
            result.append(dict(x=x,z=z,status="within-model" if allowed else "budget-review",
                               resident=resident,peak=peak))
    return result


def prepare_cell(authority,roads,foundation,terrain,road,base,mask,table):
    x,z=terrain["x"],terrain["z"]
    require(road["sourceMeshSHA256"]==terrain["sha256"]==base["terrainSHA256"],
            "composition per-cell terrain identity")
    require(base["sourceUrbanCellSHA256"] and base["file"]==f"{x}_{z}.fnd",
            "composition foundation row")
    foundation_raw=read_bytes(foundation/base["file"],base["bytes"],base["sha256"],16*1024*1024)
    fv,ground,air,metrics=decode_foundation(foundation_raw,(x,z))
    require(len(fv)==base["visualTriangles"] and len(ground)==base["groundBoxes"]
            and len(air)==base["airBoxes"] and metrics["buildingTriangles"]==base["buildingTriangles"]
            and metrics["padTriangles"]==base["padTriangles"],"composition foundation receipt")
    receipts=Counter()
    pieces=[]
    for source in source_pages(roads,road,table):
        result=clip_page(source,mask)
        pieces.append(result.page)
        for k in ("original_area","removed_area","retained_area","quantized_area",
                  "untouched","modified","slivers"):
            receipts[k]+=getattr(result,k)
    merged=concatenate(pieces)
    merged.validate(table)
    n=len(merged)
    if not 0<n<=VISUAL_LIMIT:
        return None,"road-render-capacity"
    overlap=verify_mask(merged,mask,"road")
    contact_ids=np.asarray([m["family"] for m in table])[merged.materials]!="curb"
    world_xyz=merged.world_xyz(x,z)
    contact=world_xyz[contact_ids]
    if not 0<len(contact)<=CONTACT_LIMIT:
        return None,"road-contact-capacity"
    contact_raw=contact.tobytes()
    parent_pages=[]
    index_pages=[]
    files={}
    vertex_count=render_bytes=encoded_bytes=0
    for i,start in enumerate(range(0,n,PAGE_LIMIT)):
        p=merged.slice(start,min(start+PAGE_LIMIT,n))
        g,a,m=p.bytes()
        raw,k=encode(g,a,m,x,z,i)
        require(decode(raw,x,z,i)==(g,a,m,k),"composition indexed lossless roundtrip")
        name=f"{x}_{z}_p{i}.idx"
        files["Roads/"+name]=raw
        parent_pages.append(dict(page=i,firstTriangle=start,triangles=len(p),
                                 geometrySHA256=sha(g),attributeSHA256=sha(a),materialSHA256=sha(m)))
        index_pages.append(dict(page=i,file=name,triangles=len(p),vertices=k,firstTriangle=start,
                                bytes=len(raw),sha256=sha(raw),sourceGeometrySHA256=sha(g),
                                sourceAttributeSHA256=sha(a),sourceMaterialSHA256=sha(m)))
        render_bytes+=k*28+len(p)*8
        encoded_bytes+=len(raw)
        vertex_count+=k
    require(len(index_pages)<=17,"composition page capacity")
    _,vertices,triangles=load_mesh(authority,terrain)
    context=clip_page(context_page(vertices,triangles,TERRAIN_RGB),mask)
    if len(context.page)>CONTEXT_LIMIT:
        return None,"context-render-capacity"
    context_overlap=verify_mask(context.page,mask,"context")
    context_raw=CONTEXT_HEADER.pack(CONTEXT_MAGIC,x,z,len(context.page))+context.page.geometry.tobytes()
    ctx_name=f"{x}_{z}.ctx"
    contact_name=f"{x}_{z}.tri"
    files["Context/"+ctx_name]=context_raw
    files["Contact/"+contact_name]=contact_raw
    files["Foundation/"+base["file"]]=foundation_raw
    resident,request=modeled_cost(render_bytes,len(contact),len(context_raw),len(foundation_raw),
                                   len(ground),len(air),max(p["triangles"] for p in index_pages))
    geometry_hash=sha(world_xyz.tobytes())
    parent=dict(x=x,z=z,status="classified-candidate",triangles=n,contactTriangles=len(contact),
                geometrySHA256=geometry_hash,pages=parent_pages,sourceMeshSHA256=terrain["sha256"],
                sourcePriorGeometrySHA256=road["geometrySHA256"])
    indexed=dict(x=x,z=z,status="indexed-candidate",triangles=n,
                 sourceGeometrySHA256=geometry_hash,pages=index_pages)
    receipt=dict(x=x,z=z,status="admitted",terrainSHA256=terrain["sha256"],
                 sourceRoadGeometrySHA256=road["geometrySHA256"],
                 groupIDs=base["groupIDs"],roadGeometrySHA256=geometry_hash,
                 roadTriangles=n,roadVertices=vertex_count,roadPages=len(index_pages),
                 roadRenderBytes=render_bytes,roadEncodedBytes=encoded_bytes,
                 contactTriangles=len(contact),contactFile=contact_name,contactBytes=len(contact_raw),
                 contactSHA256=sha(contact_raw),foundationFile=base["file"],
                 foundationBytes=len(foundation_raw),foundationSHA256=sha(foundation_raw),
                 foundationTriangles=len(fv),buildingTriangles=metrics["buildingTriangles"],
                 padTriangles=metrics["padTriangles"],groundBoxes=len(ground),airBoxes=len(air),
                 contextFile=ctx_name,contextBytes=len(context_raw),contextSHA256=sha(context_raw),
                 contextTriangles=len(context.page),residentModelBytes=resident,requestModelBytes=request,
                 sourceRoadArea=receipts["original_area"],removedRoadArea=receipts["removed_area"],
                 retainedRoadArea=receipts["retained_area"],quantizedRoadArea=receipts["quantized_area"],
                 untouchedRoadFaces=receipts["untouched"],clippedRoadFaces=receipts["modified"],
                 quantizedRoadSlivers=receipts["slivers"],roadMaskResidualArea=overlap,
                 contextMaskResidualArea=context_overlap)
    return Prepared(parent,indexed,files,receipt),None


def build(authority,roads,foundation,out):
    authority_raw=(authority/"adaptive.json").read_bytes()
    road_raw=(roads/"curve-roads.json").read_bytes()
    foundation_raw=(foundation/"foundations.json").read_bytes()
    a,r,f=map(json.loads,(authority_raw,road_raw,foundation_raw))
    require(a["schema"]==HYBRID_SCHEMA and a["status"]=="candidate-not-active"
            and a["exactSeams"]==144 and a["maximumContinuousDisplacement"]<=.12,
            "composition authority identity")
    require(r["schema"]=="nyc-v15-curve-roads.v1" and r["status"]=="candidate-not-active"
            and r["sourceBoundedAuthority"] is True and r["sourceAdaptiveSHA256"]==sha(authority_raw)
            and r["admittedCells"]==81 and r["reviewCells"]==0,"composition road authority")
    require(f["schema"]==FOUNDATION_SCHEMA and f["status"]=="diagnostic-only"
            and f["sourceAuthoritySHA256"]==sha(authority_raw)
            and f["sourceUrbanSHA256"]==r["sourceUrbanSHA256"],"composition foundation authority")
    terrain_rows=rows_by_cell(a,"composition terrain")
    road_rows=rows_by_cell(r,"composition road")
    foundation_rows=rows_by_cell(f,"composition foundation")
    groups={q["id"]:q for q in f["records"]}
    require(len(groups)==f["groups"],"composition group accounting")
    material_raw=(roads/"materials.json").read_bytes()
    table=json.loads(material_raw)
    require(0<len(table)<=65535,"composition material table")
    require(not out.exists(),"composition output exists")
    out.parent.mkdir(parents=True,exist_ok=True)
    parents,indexes,rows=[],[],[]
    totals=Counter()
    with tempfile.TemporaryDirectory(dir=out.parent) as td:
        stage=Path(td)/"Complete"
        for d in ("Roads","Contact","Context","Foundation"):
            (stage/d).mkdir(parents=True,exist_ok=False)
        (stage/"Roads"/"materials.json").write_bytes(material_raw)
        for key in sorted(EXTENT,key=lambda p:(p[1],p[0])):
            terrain,road,base=terrain_rows[key],road_rows[key],foundation_rows[key]
            if base["status"]!="admitted":
                result,reason=None,"foundation-review"
            else:
                mask=get_mask(groups,base["groupIDs"],key)
                result,reason=prepare_cell(authority,roads,foundation,terrain,road,base,mask,table)
            if result is None:
                held=dict(x=key[0],z=key[1],status="review",reason=reason)
                parents.append(held)
                indexes.append(held)
                rows.append(held)
                totals["reviewCells"]+=1
                continue
            for name,raw in result.files.items():
                (stage/name).write_bytes(raw)
            parents.append(result.parent)
            indexes.append(result.indexed)
            rows.append(result.receipt)
            totals["admittedCells"]+=1
            for k in ("roadTriangles","roadVertices","roadPages","roadEncodedBytes","contactTriangles",
                      "contactBytes","contextTriangles","contextBytes","foundationTriangles","foundationBytes",
                      "groundBoxes","airBoxes","untouchedRoadFaces","clippedRoadFaces"):
                totals[k]+=result.receipt[k]
        require(len(rows)==81 and totals["admittedCells"]+totals["reviewCells"]==81,
                "composition full cell accounting")
        require(totals["admittedCells"]>0,"composition all cells held")
        parent=dict(schema=ROAD_SCHEMA,status="candidate-not-active",
                    sourceRoadSHA256=sha(road_raw),sourceAuthoritySHA256=sha(authority_raw),
                    sourceFoundationSHA256=sha(foundation_raw),triangleLimit=CONTACT_LIMIT,
                    visualTriangleLimit=VISUAL_LIMIT,triangles=totals["roadTriangles"],
                    admittedCells=totals["admittedCells"],cells=parents)
        parent_raw=json.dumps(parent,separators=(",",":"),allow_nan=False).encode()
        (stage/"Roads"/"curve-roads.json").write_bytes(parent_raw)
        index=dict(schema="nyc-v15-indexed-curve-roads.v1",status="candidate-not-active",
                   sourceRoadSHA256=sha(parent_raw),materialTableSHA256=sha(material_raw),
                   triangles=totals["roadTriangles"],vertices=totals["roadVertices"],
                   pages=totals["roadPages"],originalRenderBytes=totals["roadTriangles"]*86,
                   indexedRenderBytes=totals["roadEncodedBytes"],cells=indexes)
        index_raw=json.dumps(index,separators=(",",":"),allow_nan=False).encode()
        (stage/"Roads"/"indexed.json").write_bytes(index_raw)
        halos=halo_budget(rows)
        manifest=dict(schema=SCHEMA,status="diagnostic-only",
                      sourceAuthoritySHA256=sha(authority_raw),sourceRoadSHA256=sha(road_raw),
                      sourceFoundationSHA256=sha(foundation_raw),roadParentSHA256=sha(parent_raw),
                      roadIndexSHA256=sha(index_raw),materialTableSHA256=sha(material_raw),
                      totals=dict(totals),cells=rows,halos=halos,
                      residentBudgetBytes=HALO_BUDGET,requestBudgetBytes=REQUEST_BUDGET,
                      modeledReadyHalos=sum(h["status"]=="within-model" for h in halos),
                      limitations=[
                          "diagnostic geometry only, no production world activation",
                          "road attributes retained, clipped UVs interpolated from exact source planes",
                          "context and building foundation render-only; native ground derives from road pages",
                          "separate source street furniture, markings, roof and vegetation still require readmission",
                          "modeled budget is not device RSS, actual GPU allocation or frame timing"])
        (stage/"complete.json").write_text(json.dumps(manifest,separators=(",",":"),allow_nan=False))
        os.rename(stage,out)
    print(json.dumps({k:v for k,v in manifest.items() if k not in ("cells","halos")}))


if __name__=="__main__":
    p=argparse.ArgumentParser()
    for n in ("authority","roads","foundation","output"):
        p.add_argument(n,type=Path)
    a=p.parse_args()
    build(a.authority,a.roads,a.foundation,a.output)
