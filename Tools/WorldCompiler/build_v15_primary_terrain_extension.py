"""Extend the frozen terrain with measured source-plane boundary cells.

Keep all 81 authority payloads unchanged. New tiles use original 1m survey
planes, subdividing only where necessary to match the old outer edges.
The result is a terrain-only candidate, never a runtime ownership grant.
"""
import argparse
from collections import Counter
import json
import math
import os
from pathlib import Path
import shutil
import tempfile

import numpy as np
from shapely.geometry import box
from align_v15_massing import load_pilot
from assemble_v15_road_ground_authority import load_mesh, generic_topology
from recover_v15_source_bounded_terrain import encode, decode, seam_signature, check_seams, topology_certificate
from build_v15_primary_ownership import COMPLETE_SHA, EXTENT, require
from v15_urban_sources import sha, f32

WORKLIST_SHA="be3a74d5e5b81ffe1596b87e470f7483e6d221c647e534754f6dbe2a17047f31"
PILOT=box(-512,-512,512,512)
SIDES=(("left",(-1,0),"right"),("right",(1,0),"left"),
       ("bottom",(0,-1),"top"),("top",(0,1),"bottom"))

def read(path,digest):
    data=path.read_bytes()
    require(0<len(data)<=8*1024*1024 and sha(data)==digest,"expansion ancestry "+path.name)
    return json.loads(data)

def choose_extent(groups):
    # Minimal rectangular 64m-aligned cover of every fully surveyed held
    # group. A group beyond this source survey remains held in its entirety.
    bounds=[-256,-256,320,320]
    outside=[]
    for g in groups:
        p=box(*g["bounds"])
        require(p.area>0 and all(math.isfinite(v) for v in p.bounds),"group bounds")
        if not PILOT.covers(p):
            outside.append(g["id"]);continue
        a,b,c,d=p.bounds
        bounds=[min(bounds[0],a),min(bounds[1],b),max(bounds[2],c),max(bounds[3],d)]
    x0,z0=map(lambda v:math.floor(v/64),bounds[:2])
    x1,z1=map(lambda v:math.ceil(v/64)-1,bounds[2:])
    cells={(x,z) for x in range(x0,x1+1) for z in range(z0,z1+1)}
    require(EXTENT<=cells and len(cells)<=256 and all(-8<=x<=7 and -8<=z<=7 for x,z in cells),
            "extension survey extent")
    return cells,[x0,z0,x1,z1],outside

def source_height(nodes,x,z):
    a=min(511,math.floor(x));b=min(511,math.floor(z))
    u,v=x-a,z-b
    h0,h1,h2,h3=[nodes[k]/100 for k in ((a,b),(a+1,b),(a,b+1),(a+1,b+1))]
    return h0+(h1-h0)*u+(h3-h1)*v if u>=v else h0+(h3-h2)*u+(h2-h0)*v

def edge_point(side,t):
    return {"left":(0,t),"right":(64,t),"bottom":(t,0),"top":(t,64)}[side]

def inherited_edges(key,old):
    points={}
    for side,(dx,dz),opposite in SIDES:
        neighbor=key[0]+dx,key[1]+dz
        if neighbor not in old:continue
        edges,heights=old[neighbor]
        coords=np.unique(edges[opposite]).astype(float)
        require(set(range(65))<=set(coords),"frozen boundary omits measured node")
        for t in coords:
            p=edge_point(side,t)
            y=heights[edge_point(opposite,t)]
            require(p not in points or points[p]==y,"inherited corner mismatch")
            points[p]=y
    return points

def split_edge(tris,p):
    # Exact dyadic XZ arithmetic. Split the unique source triangle edge
    # containing the new boundary point. No interior vertex or diagonal
    # is moved. A point at a shared endpoint is already represented.
    if any(p in tri for tri in tris):return tris
    for i,t in enumerate(tris):
        for j in range(3):
            a,b,c=t[j],t[(j+1)%3],t[(j+2)%3]
            cross=(b[0]-a[0])*(p[1]-a[1])-(b[1]-a[1])*(p[0]-a[0])
            dot=(p[0]-a[0])*(p[0]-b[0])+(p[1]-a[1])*(p[1]-b[1])
            if cross==0 and dot<0:
                return tris[:i]+[(a,p,c),(p,b,c)]+tris[i+1:]
    raise ValueError("inherited point outside source edge")

def triangulate(key,nodes,override):
    x,z=key
    # Classify inherited noninteger samples by the original unit square.
    extra={}
    for (u,v),h in override.items():
        require(0<=u<=64 and 0<=v<=64 and (u in (0,64) or v in (0,64)),
                "inherited point extent")
        require(abs(h-source_height(nodes,x*64+u,z*64+v))<=.120001,
                "inherited source displacement")
        if u==int(u) and v==int(v):continue
        at=(min(63,int(u)),min(63,int(v)))
        extra.setdefault(at,[]).append((u,v))
    lookup={};vertices=[];indices=[]
    def vertex(p):
        if p not in lookup:
            u,v=p
            y=override.get(p,f32(source_height(nodes,x*64+u,z*64+v)))
            lookup[p]=len(vertices);vertices.append((u,y,v))
        return lookup[p]
    for j in range(64):
        for i in range(64):
            a,b,c,d=(i,j),(i+1,j),(i,j+1),(i+1,j+1)
            tris=[(a,d,b),(a,c,d)]
            for p in sorted(extra.get((i,j),[])):tris=split_edge(tris,p)
            indices.extend(tuple(vertex(p) for p in t) for t in tris)
    v=np.asarray(vertices,dtype="<f4");t=np.asarray(indices,dtype="<u4")
    topology_certificate(v,t)
    require(len(v)<=393216 and len(t)<=131072,"expanded mesh budget")
    require(set(override)<=set(lookup),"inherited samples retained")
    displacement=max(abs(float(y)-source_height(nodes,x*64+float(u),z*64+float(w))) for u,y,w in v)
    require(displacement<=.120001,"expanded source plane limit")
    # Each new triangle is wholly within an original affine plane by
    # topology_certificate: vertex extrema bound the entire triangle.
    return v,t,displacement

def run(dem,authority,complete_path,worklist_path,out):
    complete=read(complete_path,COMPLETE_SHA)
    work=read(worklist_path,WORKLIST_SHA)
    require(work["sourcePins"]["complete"]==COMPLETE_SHA and work["unresolvedGroups"]==19,
            "recovery worklist identity")
    parent=read(authority/"adaptive.json",complete["sourceAuthoritySHA256"])
    require(parent["verticalDatum"]=="NAVD88" and parent["exactSeams"]==144,
            "frozen terrain identity")
    old_rows={(r["x"],r["z"]):r for r in parent["cells"]}
    require(len(old_rows)==81 and set(old_rows)==EXTENT,"frozen cell coverage")
    target,bounds,held=choose_extent(work["groups"])
    nodes=load_pilot(dem)
    require(not out.exists(),"expansion output exists")
    out.parent.mkdir(parents=True,exist_ok=True)
    old_signatures={};signatures={};rows=[]
    with tempfile.TemporaryDirectory(dir=out.parent) as tmp:
        stage=Path(tmp)/"ExpandedTerrain";stage.mkdir()
        for k,r in sorted(old_rows.items()):
            raw,v,t=load_mesh(authority,r)
            generic_topology(v,t)
            sig=seam_signature(v,t)
            old_signatures[k]=sig;signatures[k]=sig
            (stage/r["file"]).write_bytes(raw)
            rows.append(dict(r,expansion="byte-identical-reuse"))
        for k in sorted(target-EXTENT):
            override=inherited_edges(k,old_signatures)
            v,t,bound=triangulate(k,nodes,override)
            raw=encode(*k,v,t)
            a,b=decode(raw,*k)
            require(np.array_equal(a,v) and np.array_equal(b,t),"expansion roundtrip")
            name=f"{k[0]}_{k[1]}.adp"
            (stage/name).write_bytes(raw)
            signatures[k]=seam_signature(v,t)
            rows.append(dict(x=k[0],z=k[1],file=name,bytes=len(raw),sha256=sha(raw),
                vertices=len(v),triangles=len(t),continuousSourceDisplacementBound=bound,
                inheritedBoundaryVertices=len(override),expansion="survey-extension"))
        seams=check_seams(signatures)
        width,height=bounds[2]-bounds[0]+1,bounds[3]-bounds[1]+1
        require(seams==(width-1)*height+(height-1)*width,"expanded seam coverage")
        require(len(rows)==len(target),"expanded tile census")
        result=dict(schema="nyc-v15-primary-terrain-extension.v1",status="candidate-not-active",
            sourceCompleteSHA256=COMPLETE_SHA,sourceAuthoritySHA256=complete["sourceAuthoritySHA256"],
            sourceWorklistSHA256=WORKLIST_SHA,sourceElevationIndexSHA256=sha((dem/"index.json").read_bytes()),
            verticalDatum="NAVD88",bounds=bounds,widthMeters=width*64,heightMeters=height*64,
            cells=len(rows),reusedCells=81,newCells=len(target)-81,exactSeams=seams,
            sourceSurveyHeldGroups=held,containedWorklistGroups=19-len(held),
            triangles=sum(r["triangles"] for r in rows),bytes=sum(r["bytes"] for r in rows),
            maximumNewDisplacement=max((r["continuousSourceDisplacementBound"] for r in rows
                if r["expansion"]=="survey-extension"),default=0),
            rows=rows,limitations=["terrain-only, not road or foundation admission",
                                    "old geometry byte-identical, new source-plane interiors not smoothed",
                                    "no default activation or IPA"])
        data=json.dumps(result,separators=(",",":"),allow_nan=False).encode()
        (stage/"extension.json").write_bytes(data)
        (stage/"extension.sha256").write_text(sha(data)+"\n")
        os.rename(stage,out)
    print(json.dumps({k:v for k,v in result.items() if k!="rows"}))
    print("PRIMARY EXTENSION SHA256 "+sha(data))

if __name__=="__main__":
    p=argparse.ArgumentParser()
    for k in ("dem","authority","complete","worklist","output"):p.add_argument(k,type=Path)
    a=p.parse_args()
    run(a.dem,a.authority,a.complete,a.worklist,a.output)
