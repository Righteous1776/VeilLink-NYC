"""Compose the boundary foundation delta into affected OLD city cells.

Reproject from the original classified road authority, not from previously
clipped triangles. Unaffected complete cells retain their exact old payloads.
The result is an authenticated patch, not a new runtime manifest.
"""
import argparse
from collections import Counter
import json
from pathlib import Path
import os
import tempfile
from types import SimpleNamespace

from build_v15_primary_terrain_extension import read,WORKLIST_SHA
from build_v15_primary_foundation_delta import EXTENSION_SHA
from build_v15_primary_ownership import COMPLETE_SHA,EXTENT,foundation_ranges,group_map,require
from compile_v15_complete_urban import get_mask,prepare_cell
from reconcile_v15_foundation_authority import decode,encode
from v15_urban_mesh import CellMesh
from v15_urban_sources import sha,read_bytes,load_masses

DELTA_SHA="76b67a83436de00dbacd4d759e14ae929834e9e1baa017b2d4320a451e258899"

def rows(manifest,key="cells"):
    out={(r["x"],r["z"]):r for r in manifest[key]}
    require(len(out)==len(manifest[key]),"duplicate source cell")
    return out

def merge_foundations(key,original,delta):
    ov,og,oa,om=decode(original,key)
    dv,dg,da,dm=decode(delta,key)
    require(not set(oa)&set(da) and not set(og)&set(dg),"duplicate building ownership")
    cell=CellMesh(*key)
    cell.visual.extend(ov.tobytes());cell.visual.extend(dv.tobytes())
    cell.ground_boxes.update(og);cell.ground_boxes.update(dg)
    cell.air_boxes.update(oa);cell.air_boxes.update(da)
    cell.counters["building"]=om["buildingTriangles"]+dm["buildingTriangles"]
    cell.counters["pad"]=om["padTriangles"]+dm["padTriangles"]
    raw=encode(cell)
    v,g,a,m=decode(raw,key)
    require(v.tobytes()==ov.tobytes()+dv.tobytes() and
            g==og|dg and a==oa|da and m["buildingTriangles"]+m["padTriangles"]==len(v),
            "foundation byte preservation")
    return raw,v,g,a,m

def file(root,row):
    return read_bytes(root/row["file"],row["bytes"],row["sha256"],16*1024*1024)

def run(world,terrain,roads,foundation,complete,delta,out):
    c=read(complete/"complete.json",COMPLETE_SHA)
    t=read(terrain/"extension.json",EXTENSION_SHA)
    d=read(delta/"foundation-delta.json",DELTA_SHA)
    f=read(foundation/"foundations.json",c["sourceFoundationSHA256"])
    r=read(roads/"curve-roads.json",c["sourceRoadSHA256"])
    require(d["sourceExtensionSHA256"]==EXTENSION_SHA and d["sourceCompleteSHA256"]==COMPLETE_SHA
            and d["sourceWorklistSHA256"]==WORKLIST_SHA and d["candidateGroups"]==19 and d["heldGroups"]==0
            and t["sourceAuthoritySHA256"]==c["sourceAuthoritySHA256"]==r["sourceAdaptiveSHA256"],
            "patch ancestry")
    old,terrain_rows,road_rows,base,added=rows(c),rows(t,"rows"),rows(r),rows(f),rows(d)
    require(set(old)==set(road_rows)==set(base)==EXTENT and len(terrain_rows)==110 and len(added)==37,
            "patch domain")
    affected=set(added)&EXTENT
    require(len(affected)==18,"patch old affected census")
    records={x["id"]:x for x in f["records"]}
    require(len(records)==95,"original group count")
    new_records={x["id"]:dict(x,status="admitted-fixed-level") for x in d["records"] if x["status"]=="candidate-delta"}
    require(len(new_records)==19 and not set(records)&set(new_records),"new group partition")
    masses,_,_=load_masses(world)
    groups,owners=group_map(f,masses)
    # The legacy group_map deliberately pins exactly 95 groups. Preserve
    # that validation; extend its replay objects only from the pinned delta.
    from v15_urban_sources import f32
    for ident,record in sorted(new_records.items()):
        ids=record["members"]
        require(len(ids)==len(set(ids)) and set(ids)<=set(masses) and not set(ids)&set(owners),
                "delta component identity")
        require(set(record["groundIDs"])<=set(ids) and f32(record["offsetY"])==record["offsetY"],
                "delta ground and grade identity")
        groups[ident]=SimpleNamespace(id=ident,members=[masses[i] for i in ids],
            ground_ids=record["groundIDs"],offset=record["offsetY"],low=record["terrainMin"])
        for i in ids:owners[i]=dict(id=i,group=ident,sourceSHA256=masses[i].raw_hash)
    records.update(new_records)
    require(len(groups)==114 and len(owners)==390,"combined source identities")
    material=(roads/"materials.json").read_bytes()
    require(sha(material)==c["materialTableSHA256"],"patch original material table")
    table=json.loads(material)
    require(not out.exists(),"patch output exists")
    out.parent.mkdir(parents=True,exist_ok=True)
    changed=[];totals=Counter()
    with tempfile.TemporaryDirectory(dir=out.parent) as td:
        stage=Path(td)/"Patch";stage.mkdir()
        temp=Path(td)/"MergedFoundation";temp.mkdir()
        for name in ("Roads","Contact","Context","Foundation"):(stage/name).mkdir()
        (stage/"Roads"/"materials.json").write_bytes(material)
        for key in sorted(affected):
            previous=old[key];a,b=base[key],added[key];tr=terrain_rows[key];road=road_rows[key]
            require(previous["terrainSHA256"]==tr["sha256"]==a["terrainSHA256"]==b["sourceTerrainSHA256"],
                    "patch exact terrain parent")
            original=file(foundation,a);addition=file(delta,b)
            require(sha(original)==previous["foundationSHA256"],"patch original foundation payload")
            raw,v,g,air,metrics=merge_foundations(key,original,addition)
            ids=a["groupIDs"]+b["groupIDs"]
            require(len(ids)==len(set(ids)),"patch group membership")
            # The old group order followed by the new group order is the
            # actual authenticated binary layout. No inferred color spans.
            partition=foundation_ranges(raw,key,dict(groupIDs=ids),groups,masses)
            require(partition["foundationTriangles"]==len(v),"patch replay")
            name=a["file"];(temp/name).write_bytes(raw)
            merged=dict(a,groupIDs=ids,bytes=len(raw),sha256=sha(raw),visualTriangles=len(v),
                        groundBoxes=len(g),airBoxes=len(air),**metrics)
            mask=get_mask(records,ids,key)
            prepared,reason=prepare_cell(terrain,roads,temp,tr,road,merged,mask,table)
            require(prepared is not None,"patch composition "+str(reason))
            for path,data in prepared.files.items():(stage/path).write_bytes(data)
            receipt=prepared.receipt
            changed.append(dict(x=key[0],z=key[1],previous=previous,
                                replacement=receipt,roadParent=prepared.parent,
                                roadIndex=prepared.indexed,foundationPartition=partition))
            for field in ("roadTriangles","contactTriangles","contextTriangles","foundationTriangles","groundBoxes","airBoxes"):
                totals[field+"Delta"]+=receipt[field]-previous[field]
        require(len(changed)==18,"patch changed cells")
        result=dict(schema="nyc-v15-primary-inner-boundary-patch.v1",status="candidate-not-active",
                    sourceCompleteSHA256=COMPLETE_SHA,sourceExtensionSHA256=EXTENSION_SHA,
                    sourceDeltaSHA256=DELTA_SHA,sourceRoadSHA256=c["sourceRoadSHA256"],
                    sourceFoundationSHA256=c["sourceFoundationSHA256"],
                    changedOldCells=18,unchangedOldCells=63,combinedGroups=114,combinedComponents=390,
                    totals=dict(totals),cells=changed,
                    unchanged=[dict(x=k[0],z=k[1],receipt=old[k]) for k in sorted(EXTENT-affected)],
                    limitations=["patch only, not a runtime manifest","original 63 untouched cells remain in parent",
                                 "outer 29 cells require roads and full source ownership",
                                 "street/paint/tree/lamp readmission required","no IPA"])
        data=json.dumps(result,separators=(",",":"),allow_nan=False).encode()
        (stage/"patch.json").write_bytes(data)
        (stage/"patch.sha256").write_text(sha(data)+"\n")
        os.rename(stage,out)
    print(json.dumps({k:v for k,v in result.items() if k not in ("cells","unchanged")}))
    print("PRIMARY INNER PATCH SHA256 "+sha(data))

if __name__=="__main__":
    p=argparse.ArgumentParser()
    for k in ("world","terrain","roads","foundation","complete","delta","output"):p.add_argument(k,type=Path)
    a=p.parse_args()
    run(a.world,a.terrain,a.roads,a.foundation,a.complete,a.delta,a.output)
