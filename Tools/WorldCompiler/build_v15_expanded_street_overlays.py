"""Re-align and compile the original street assets over the actual 110 cells.

All outputs are a new candidate revision. Old frozen assets and default
runtime remain unchanged. No geometric or collision authority is granted
to a cell just because it has a street overlay.
"""
import argparse
from collections import Counter
import json
import os
from pathlib import Path
import tempfile

from shapely.geometry import box
from align_v15_primary_street import (
    ContactSurface,street_poses,vegetation,paint,breakdown,save)
from audit_v15_expanded_overlay_reuse import EXPANDED,PINS,WORLD,rows
from build_v15_primary_street_mesh import compile_records,validate_output
from build_v15_primary_trees import compile_rows
from build_v15_primary_lamps import compile_sites
from build_v15_trees import load_sources
from v15_street_assets import original_support,occupancy
from v15_urban_sources import read_bytes,sha,load_masses,protected_landmarks,lane_hazards

DOMAIN=box(-320,-320,384,320)
SPAWN=(5,50)

def require(ok,msg):
    if not ok:
        raise ValueError(msg)

def verified_json(path,pin,limit=8*1024*1024):
    n=path.stat().st_size
    raw=read_bytes(path,n,pin,limit)
    return json.loads(raw)

def write(path,value):
    data=json.dumps(value,separators=(",",":"),allow_nan=False).encode()
    path.write_bytes(data)
    return dict(file=path.name,bytes=len(data),sha256=sha(data))

def sources(expanded,ownership):
    m=verified_json(expanded/"expanded-world.json",WORLD)
    h=verified_json(expanded/"world-handoff.json",PINS["world-handoff.json"])
    o=verified_json(ownership,PINS["expanded-ownership.json"])
    require(h["worldRevision"]==o["worldRevision"]==WORLD and
            o["sourceHandoffSHA256"]==PINS["world-handoff.json"] and
            not h["canQualifyParking"] and not h["runtimeQualifiedCells"],
            "expanded authority")
    cells=rows(m["cells"],EXPANDED)
    own=rows(o["cells"],EXPANDED)
    hand=rows(h["cells"],EXPANDED)
    for k,r in cells.items():
        a,b=own[k],hand[k]
        require(r["status"]=="admitted" and b["geometryCandidate"] and
                r["terrainSHA256"]==a["terrainSHA256"]==b["terrainSHA256"] and
                r["roadGeometrySHA256"]==a["sourceRoadSHA256"]==b["roadGeometrySHA256"] and
                r["contactSHA256"]==a["sourceContactSHA256"]==b["contactSHA256"] and
                r["contactBytes"]==r["contactTriangles"]*36,
                "expanded contact identity")
    return cells,own

def compile_furniture(world,stage,manifest,records):
    cells,admitted,memberships,by_id,kinds=compile_records(
        world,manifest,records,domain=DOMAIN,extent=EXPANDED)
    folder=stage/"Street"
    folder.mkdir()
    result=[]
    for (x,z),cell in cells.items():
        data=cell.encode()
        name=f"{x}_{z}.str"
        (folder/name).write_bytes(data)
        row=dict(x=x,z=z,file=name,bytes=len(data),sha256=sha(data),
                 triangles=cell.triangles,instances=len(cell.records),
                 solids=len(cell.solids),kinds=dict(cell.counts))
        require(row["triangles"]*96+row["instances"]*32+row["solids"]*144<=8*1024*1024,
                "street cell allocation cap")
        result.append(row)
    n=validate_output(folder,result,admitted,memberships,by_id)
    return dict(cells=result,admittedProps=len(admitted),reviewedProps=len(records)-len(admitted),
                admittedSolids=n,kinds=dict(kinds),triangles=sum(r["triangles"] for r in result),
                instanceMemberships=sum(r["instances"] for r in result),
                solidMemberships=sum(r["solids"] for r in result))

def compile_vegetation(world,stage,records,source_hash,source_files):
    source,mesh,atlas,trees=load_sources(world,DOMAIN)
    require(source["sourceSitesSHA256"]==source_hash and source["files"]==source_files,
            "original tree identity")
    admitted,cells=compile_rows(trees,records,domain=DOMAIN,extent=EXPANDED,expected=None)
    folder=stage/"Trees"
    folder.mkdir()
    (folder/"trees-mesh.bin").write_bytes(mesh)
    (folder/"trees-atlas.bin").write_bytes(atlas)
    require(sha(mesh)==source["files"]["trees-mesh.bin"]["sha256"] and
            sha(atlas)==source["files"]["trees-atlas.bin"]["sha256"],"tree payload")
    receipt=write(folder/"admission.json",records)
    return dict(selected=len(records),admitted=len(admitted),reviewed=len(records)-len(admitted),
        sourceSitesSHA256=source_hash,sourceFiles=source_files,types=source["types"],
        mips=source["mips"],admission=receipt,
        cells=[dict(x=x,z=z,**c) for (x,z),c in sorted(cells.items())],
        lodTriangles=[sum(source["types"][r["pose"]["types"][lod]]["vertices"]//3
                          for r in admitted) for lod in range(3)],
        solidMemberships=sum(len(c["solids"]) for c in cells.values()))

def compile_lamps(world,records):
    source=json.loads((world/"world-street.index.json").read_bytes())
    file=world/"world-lamps.json"
    raw=read_bytes(file,file.stat().st_size,source["lampSitesSHA256"],32*1024*1024)
    sites=json.loads(raw)
    require(len(sites)==source["lampSites"],"original lamp inventory")
    admitted,held=compile_sites(records,sites,domain=DOMAIN,expected=None)
    require(all(tuple(s["cell"]) in EXPANDED for s in admitted),"light domain")
    return dict(sourceLampSHA256=sha(raw),sourceLampCount=len(sites),sites=admitted,held=held,
                admitted=len(admitted),reviewed=len(held))

def run(world,expanded,ownership,out):
    cells,own=sources(expanded,ownership)
    masses,roads,_=load_masses(world)
    landmarks,landmark_sha=protected_landmarks(world)
    lanes,lane_sha=lane_hazards(world)
    blocked=occupancy(masses,landmarks,DOMAIN)
    original=original_support(world,extent=EXPANDED)
    revised=ContactSurface(expanded,cells)
    # The actual native candidate spawn must have surveyed support.
    anchor=box(SPAWN[0]-1.25,SPAWN[1]-1.25,SPAWN[0]+1.25,SPAWN[1]+1.25)
    lo,hi=revised.envelope(anchor).range()
    require(hi-lo<=.35 and not next(blocked.intersections(anchor,True),None),
            "native spawn support")
    props,selection,furniture_source,solids=street_poses(
        world,original,revised,blocked,lanes,roads,SPAWN,domain=DOMAIN,extent=EXPANDED)
    trees,site_sha,tree_files=vegetation(
        world,original,revised,blocked,lanes,roads,solids,SPAWN,domain=DOMAIN,extent=EXPANDED)
    require(not out.exists(),"expanded overlays already exist")
    out.parent.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out.parent) as temp:
        stage=Path(temp)/"ExpandedOverlays"
        stage.mkdir()
        paint_folder=stage/"Paint"
        paint_folder.mkdir()
        marks,paint_cells,street_sha,paint_selection=paint(
            world,None,original,revised,paint_folder,extent=EXPANDED)
        manifest=dict(schema="nyc-v15-expanded-overlay-alignment.v1",status="candidate-not-active",
            worldRevision=WORLD,sourceOwnershipSHA256=PINS["expanded-ownership.json"],
            sourceHandoffSHA256=PINS["world-handoff.json"],sourceStreetSHA256=street_sha,
            sourceFurniture=furniture_source,sourceLandmarkSHA256=landmark_sha,sourceLaneSHA256=lane_sha,
            streetSelection=selection,paintSelection=paint_selection,streetSummary=breakdown(props),
            treeSummary=breakdown(trees),paintSummary=breakdown(marks),
            spawn=list(SPAWN),paintClearanceMeters=.012,
            paintCells=paint_cells,paintTriangles=sum(r["triangles"] for r in paint_cells),
            poseReceipts=save(stage/"furniture-edits.json",props),
            treeReceipts=save(stage/"tree-edits.json",trees),
            paintReceipts=save(stage/"paint-admission.json",marks))
        alignment=write(stage/"alignment.json",manifest)
        furniture=compile_furniture(world,stage,manifest,props)
        tree_pack=compile_vegetation(world,stage,trees,site_sha,tree_files)
        lamp_pack=compile_lamps(world,props)
        for p,schema in ((furniture,"nyc-v15-expanded-street-mesh.v1"),
                         (tree_pack,"nyc-v15-expanded-tree-mesh.v1"),
                         (lamp_pack,"nyc-v15-expanded-lamps.v1")):
            p.update(schema=schema,status="candidate-not-active",worldRevision=WORLD,
                     sourceAlignmentSHA256=alignment["sha256"],sourceOwnershipSHA256=PINS["expanded-ownership.json"])
        street=write(stage/"street-mesh.json",furniture)
        tree=write(stage/"trees.json",tree_pack)
        lamp_pack["sourceStreetMeshSHA256"]=street["sha256"]
        lamp=write(stage/"lamps.json",lamp_pack)
        budget=[]
        pmap=rows(paint_cells,EXPANDED)
        fmap=rows(furniture["cells"],EXPANDED)
        tmap=rows(tree_pack["cells"],EXPANDED)
        for k in sorted(EXPANDED):
            p,f,t=pmap[k],fmap[k],tmap[k]
            # Only overlay request estimates; actual combined native/GPU
            # allocation must be independently measured before admission.
            request=p["triangles"]*96+p["fragments"]*32+f["triangles"]*96+f["instances"]*32+f["solids"]*144
            request+=len(t["poses"])*768+len(t["solids"])*144
            budget.append(dict(x=k[0],z=k[1],contactSHA256=cells[k]["contactSHA256"],
                terrainSHA256=cells[k]["terrainSHA256"],ownershipBlockers=own[k]["blockers"],
                paintTriangles=p["triangles"],streetTriangles=f["triangles"],treeSites=len(t["poses"]),
                overlayRequestEstimate=request))
        result=dict(schema="nyc-v15-expanded-overlay-candidate.v1",status="candidate-not-active",
            worldRevision=WORLD,sourceOwnershipSHA256=PINS["expanded-ownership.json"],
            alignment=alignment,street=street,trees=tree,lamps=lamp,cells=budget,
            runtimeQualifiedCells=[],canQualifyParking=False,
            summary=dict(paint=manifest["paintSummary"],furniture=manifest["streetSummary"],
                trees=manifest["treeSummary"],lamps=lamp_pack["admitted"],cells=len(budget),
                paintTriangles=manifest["paintTriangles"],streetTriangles=furniture["triangles"],
                maximumOverlayRequest=max(r["overlayRequestEstimate"] for r in budget)),
            limitations=["no runtime lease or default activation","only source-named supported overlays",
                         "held assets explicitly retained in receipts","combined GPU/native budget not validated"])
        index=write(stage/"expanded-overlays.json",result)
        os.rename(stage,out)
    print("EXPANDED OVERLAYS SHA256 "+index["sha256"])
    print(json.dumps(result["summary"],indent=2))

if __name__=="__main__":
    parser=argparse.ArgumentParser()
    for name in ("world","expanded","ownership","out"):
        parser.add_argument(name,type=Path)
    a=parser.parse_args()
    run(a.world,a.expanded,a.ownership,a.out)
