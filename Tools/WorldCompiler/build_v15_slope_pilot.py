"""Incrementally add newly admitted slope groups to the verified urban lab.

All existing source inputs and unchanged urban cells remain byte-identical.
Only cells intersecting a new group are rebuilt from previously verified
ground pages and survey data. No street overlay is copied across a changed
ground version; it must be re-admitted separately.
"""
import argparse
from collections import Counter
import json
import math
import os
from pathlib import Path
import shutil
import tempfile

from shapely.geometry import Polygon
from shapely.ops import unary_union

from v15_urban_sources import (load_masses,read_json,sha,finite,Spatial,DISTRICT,STATIC_SHA,MASS_SHA,EPS)
from v15_urban_grade import GradedGroup
from v15_slope_grade import POLICY,partition_ground,section_shapes
from v15_slope_mesh import SlopeMesh
from v15_urban_mesh import CellMesh,TERRAIN_RGB
from build_v15_urban_pilot import reconstruct_groups,read_survey,read_road_cell,background_cell
from verify_v15_urban_pilot import read_cell

def recover_groups(world,prior,new,district=DISTRICT):
    if new["schema"]!=prior["schema"] or new["status"]!="candidate-not-active" or new["slopePolicy"]!=POLICY:
        raise ValueError("slope audit schema")
    if new["sourceStaticSHA256"]!=STATIC_SHA or new["sourceMassingSHA256"]!=MASS_SHA:
        raise ValueError("slope source identity")
    masses,_,_=load_masses(world)
    originals=reconstruct_groups(prior,masses,district)
    old={r["id"]:r for r in prior["records"]}
    result={}
    selected=[]
    for r in new["records"]:
        i=r["id"]
        if i in result or i not in old or r["members"]!=old[i]["members"]:
            raise ValueError("slope group identity")
        result[i]=r
        if old[i]["status"]=="level-group-candidate":
            if r!=old[i]:
                raise ValueError("prior accepted group mutated")
            continue
        if r["status"]!="level-group-candidate":
            continue
        if old[i]["status"]!="terrace-basement-review" or r.get("gradeMethod")!="stepped-source-base-v1":
            raise ValueError("unapproved slope group")
        members=[masses[j] for j in r["members"]]
        base,sections,footprint=partition_ground(members)
        full=unary_union([m.footprint() for m in members])
        if set(r["groundIDs"])!={m.id for m in base}:
            raise ValueError("slope original ground membership")
        expected=unary_union([Polygon(p["exterior"],p["holes"]) for p in r["footprint"]])
        if expected.symmetric_difference(footprint).area>1e-6 or abs(footprint.area-r["footprintArea"])>1e-6:
            raise ValueError("slope footprint identity")
        restored=section_shapes(r)
        if len(restored)!=len(sections):
            raise ValueError("slope section count")
        for (level,shape),section,row in zip(restored,sections,r["gradeSections"]):
            if shape.symmetric_difference(section.shape).area>1e-6 or row["componentIDs"]!=list(section.ids) or row["originalBase"]!=section.base:
                raise ValueError("slope section source identity")
        numeric=[r[k] for k in ("levelY","offsetY","terrainMin","terrainMax","maxCut","maxFill")]
        if not finite(numeric,10000) or not 0<=r["maxCut"]<=POLICY["maxCut"]+1e-6 or not 0<=r["maxFill"]<=POLICY["maxFill"]+1e-6 or not 0<=r["meanAbsoluteDisplacement"]<=POLICY["meanAbsoluteDisplacement"]:
            raise ValueError("slope policy")
        if not district.covers(full):
            continue
        g=GradedGroup(i,r["lot"],members,r["groundIDs"],footprint,full,*numeric)
        selected.append((g,SlopeMesh(g,r)))
    if set(result)!=set(old) or (district.equals(DISTRICT) and (len(selected)!=new["newDistrictGroups"] or len(originals)+len(selected)!=new["districtGroups"])):
        raise ValueError("slope district coverage")
    return originals,selected

def authenticate_base(base,prior_path,prior):
    manifest=read_json(base/"Urban"/"urban.json")
    if manifest["schema"]!="nyc-v15-urban-pilot.v1" or manifest["status"]!="diagnostic-only":
        raise ValueError("base urban schema")
    if manifest["sourceDomainAuditSHA256"]!=sha(prior_path.read_bytes()) or manifest["districtGroups"]!=prior["districtGroups"]:
        raise ValueError("base audit binding")
    if manifest["sourceStaticSHA256"]!=STATIC_SHA or manifest["sourceMassingSHA256"]!=MASS_SHA:
        raise ValueError("base world identity")
    pilot=read_json(base/"pilot.json")
    if manifest["sourceGroundManifestSHA256"]!=sha((base/"pilot.json").read_bytes()):
        raise ValueError("base ground identity")
    for path,key in ((base/"Ground"/"alignment-index.json","groundIndexSHA256"),
                     (base/"Ground"/"materials.json","materialsSHA256"),
                     (base/"Elevation"/"index.json","elevationIndexSHA256"),
                     (base/"Elevation"/"height.bin","elevationBinarySHA256")):
        if sha(path.read_bytes())!=pilot[key]:
            raise ValueError("base source digest")
    seen=set()
    for row in manifest["cells"]:
        x,z=row["x"],row["z"]
        if not -2<=x<=2 or not -2<=z<=2 or (x,z) in seen:
            raise ValueError("base cell identity")
        seen.add((x,z))
        read_cell(base/"Urban",row)
    if len(seen)!=25:
        raise ValueError("base coverage")
    return manifest

def compile_cell(base,row,ground_row,materials,survey,groups,steps):
    x,z=row["x"],row["z"]
    cell=CellMesh(x,z)
    mask=unary_union([g.footprint.intersection(cell.cell_shape) for g in groups])
    mesh,colors,contacts=read_road_cell(base/"Ground",ground_row,materials)
    cell.surface_batch(mesh,colors,contacts,mask,"road")
    background=background_cell(survey,x,z)
    cell.surface_batch(background,[TERRAIN_RGB]*len(background),[False]*len(background),mask,"context")
    for g in groups:
        if g.id in steps:
            steps[g.id].emit(cell,survey)
        else:
            cell.pad(g,survey)
        for m in g.members:
            if m.footprint().intersects(cell.cell_shape):
                cell.building(m,g)
    data=cell.finish()
    result=dict(x=x,z=z,file=row["file"],bytes=len(data),sha256=sha(data),
                visualTriangles=cell.triangles,contactTriangles=len(cell.contact),
                groundBoxes=len(cell.ground_boxes),airBoxes=len(cell.air_boxes),
                buildingTriangles=cell.counters["building"],padTriangles=cell.counters["pad"]+cell.counters["skirt"],
                sourceArea=cell.source_area,removedArea=cell.removed_area,
                retainedArea=cell.retained_area,quantizedArea=cell.quantized_area,
                groupIDs=[g.id for g in groups])
    return result,data,cell

def run(base,world,prior_path,new_path,out):
    prior=read_json(prior_path)
    new=read_json(new_path)
    if new["parentAuditSHA256"]!=sha(prior_path.read_bytes()):
        raise ValueError("slope parent audit")
    previous=authenticate_base(base,prior_path,prior)
    old,selected=recover_groups(world,prior,new)
    # Every unchanged resource is copied verbatim. New slope components
    # cannot overlap an earlier grade, even in a different cell.
    all_groups=old+[g for g,_ in selected]
    spatial=Spatial((g.id,g.full_footprint) for g in all_groups)
    by_id={g.id:g for g in all_groups}
    steps={g.id:s for g,s in selected}
    affected=Spatial((g.id,g.full_footprint) for g,_ in selected)
    survey=read_survey(base/"Elevation")
    ground=read_json(base/"Ground"/"alignment-index.json")
    rows={(r["x"],r["z"]):r for r in ground["tiles"]}
    materials=read_json(base/"Ground"/"materials.json")
    if len(rows)!=25:
        raise ValueError("ground coverage")
    if out.exists():
        raise ValueError("output exists")
    out.parent.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out.parent) as td:
        stage=Path(td)/"V15SlopePilot"
        shutil.copytree(base,stage)
        if (stage/"Street").exists():
            raise ValueError("stale street overlay cannot be carried")
        cells=[]
        rebuilt=[]
        reused=[]
        counts=Counter()
        spawn=previous["spawn"]
        for r in previous["cells"]:
            x,z=r["x"],r["z"]
            key=(x,z)
            shape=CellMesh(x,z).cell_shape
            new_ids=sorted(i for i,_ in affected.intersections(shape))
            if not new_ids:
                data=(stage/"Urban"/r["file"]).read_bytes()
                if sha(data)!=r["sha256"]:
                    raise ValueError("reused cell digest")
                cells.append(r)
                reused.append(dict(x=x,z=z,sha256=r["sha256"]))
                continue
            groups=sorted((by_id[i] for i,_ in spatial.intersections(shape)),key=lambda g:g.id)
            result,data,cell=compile_cell(base,r,rows[key],materials,survey,groups,steps)
            (stage/"Urban"/r["file"]).write_bytes(data)
            cells.append(result)
            counts.update(cell.counters)
            if key==(0,0):
                spawn=cell.spawn()
            rebuilt.append(dict(x=x,z=z,previousSHA256=r["sha256"],sha256=result["sha256"],newGroups=new_ids))
        if len(cells)!=25 or len(rebuilt)+len(reused)!=25 or (selected and not rebuilt):
            raise ValueError("incremental cell coverage")
        changed_ids={i for r in rebuilt for i in r["newGroups"]}
        if changed_ids!=set(steps):
            raise ValueError("new slope group coverage")
        manifest=dict(previous)
        manifest.update(sourceDomainAuditSHA256=sha(new_path.read_bytes()),
                        districtGroups=len(all_groups),
                        districtComponents=sum(len(g.members) for g in all_groups),
                        regionalUnresolvedGroups=new["groupedBuildings"]-new["acceptedGroups"],
                        spawn=spawn,cells=cells,
                        visualTriangles=sum(r["visualTriangles"] for r in cells),
                        contactTriangles=sum(r["contactTriangles"] for r in cells),
                        groundBoxMemberships=sum(r["groundBoxes"] for r in cells),
                        airBoxMemberships=sum(r["airBoxes"] for r in cells),
                        gradedProjectedArea=sum(g.footprint.area for g in all_groups),
                        maxCut=max(g.cut for g in all_groups),maxFill=max(g.fill for g in all_groups),
                        counters={"building":sum(r["buildingTriangles"] for r in cells),
                                  "foundation":sum(r["padTriangles"] for r in cells)},
                        recompiledCellCounters=dict(counts),
                        incrementalGrade=dict(parentUrbanSHA256=sha((base/"Urban"/"urban.json").read_bytes()),
                                              priorAuditSHA256=sha(prior_path.read_bytes()),
                                              newAuditSHA256=sha(new_path.read_bytes()),
                                              policy=POLICY,newDistrictGroups=len(selected),
                                              newDistrictComponents=sum(len(g.members) for g,_ in selected),
                                              rebuilt=rebuilt,reused=reused))
        manifest["limitations"]=[*previous["limitations"],
            "stepped virtual grade patches preserve common building group offsets",
            "street furniture must be re-admitted against the new urban version"]
        (stage/"Urban"/"urban.json").write_text(json.dumps(manifest,separators=(",",":")))
        os.rename(stage,out)
    print(json.dumps(dict(districtGroups=manifest["districtGroups"],districtComponents=manifest["districtComponents"],
                         visualTriangles=manifest["visualTriangles"],contactTriangles=manifest["contactTriangles"],
                         newGroups=len(selected),rebuiltCells=len(rebuilt),reusedCells=len(reused),
                         gradedProjectedArea=manifest["gradedProjectedArea"],maxCut=manifest["maxCut"],maxFill=manifest["maxFill"])))

if __name__=="__main__":
    p=argparse.ArgumentParser()
    for name in ("base","world","prior","new","output"):
        p.add_argument(name,type=Path)
    a=p.parse_args()
    run(a.base,a.world,a.prior,a.new,a.output)
