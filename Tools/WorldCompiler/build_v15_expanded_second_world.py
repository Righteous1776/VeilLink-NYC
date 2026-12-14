"""Apply the verified second foundation delta to the expanded candidate.

Only the eleven affected outer cells are recomposed. All other geometry
and per-cell receipts are preserved, including unresolved source massing.
"""
import argparse
from collections import Counter
import json
import os
from pathlib import Path
import tempfile
from types import SimpleNamespace

from audit_v15_expanded_recovery import REVISION,HANDOFF_SHA
from build_v15_expanded_world_handoff import copy_composed,handoff_cell,OUTER_SHA,DELTA_SHA
from build_v15_primary_terrain_extension import read
from build_v15_primary_foundation_delta import EXTENSION_SHA
from build_v15_primary_inner_patch import merge_foundations,rows,file
from build_v15_primary_ownership import COMPLETE_SHA,EXTENT,foundation_ranges,group_map,require
from compile_v15_complete_urban import get_mask,prepare_cell
from v15_urban_sources import sha,read_bytes,load_masses,f32

SECOND_SHA="88f9660279f87d72390cfee5138d19797cbdbdad08792f7e43fd9f24054a2852"
FIELDS=("roadTriangles","contactTriangles","contextTriangles","foundationTriangles","groundBoxes","airBoxes")

def extend_groups(groups,owners,records,delta,masses,count):
    additions=[r for r in delta["records"] if r["status"]=="candidate-delta"]
    require(len(additions)==count,"delta group census")
    for r in additions:
        ident=r["id"];ids=r["members"]
        require(ident not in records and len(ids)==len(set(ids)) and
                set(ids)<=set(masses) and not set(ids)&set(owners),"delta identity")
        require(set(r["groundIDs"])<=set(ids) and f32(r["offsetY"])==r["offsetY"],"delta grade")
        groups[ident]=SimpleNamespace(id=ident,members=[masses[i] for i in ids],
            ground_ids=r["groundIDs"],offset=r["offsetY"],low=r["terrainMin"])
        records[ident]=dict(r,status="admitted-fixed-level")
        for i in ids:owners[i]=dict(id=i,group=ident,sourceSHA256=masses[i].raw_hash)
    return {i for r in additions for i in r["members"]}

def run(world,terrain,outer,expanded,complete,foundation,first,second,out):
    m=read(expanded/"expanded-world.json",REVISION)
    hand=read(expanded/"world-handoff.json",HANDOFF_SHA)
    t=read(terrain/"extension.json",EXTENSION_SHA)
    o=read(outer/"outer-roads.json",OUTER_SHA)
    c=read(complete/"complete.json",COMPLETE_SHA)
    f=read(foundation/"foundations.json",c["sourceFoundationSHA256"])
    d=read(first/"foundation-delta.json",DELTA_SHA)
    s=read(second/"foundation-delta.json",SECOND_SHA)
    require(s["sourceWorldRevision"]==REVISION and s["sourceFirstDeltaSHA256"]==DELTA_SHA
            and s["sourceExtensionSHA256"]==EXTENSION_SHA and s["candidateComponents"]==43
            and hand["worldRevision"]==REVISION and m["sourcePins"]["terrain"]==EXTENSION_SHA,"delta ancestry")
    p=read(expanded/"Roads"/"expanded-parent.json",m["roadParentSHA256"])
    i=read(expanded/"Roads"/"expanded-indexed.json",m["roadIndexSHA256"])
    old,tr,orr,pr,ir,hr,sr=rows(m),rows(t,"rows"),rows(o),rows(p),rows(i),rows(hand),rows(s)
    affected=set(sr)
    require(set(old)==set(tr)==set(pr)==set(ir)==set(hr) and len(old)==110 and
            len(affected)==11 and not affected&EXTENT and affected<=set(orr),"second delta extent")
    masses,_,membership=load_masses(world)
    groups,owners=group_map(f,masses)
    records={r["id"]:r for r in f["records"]}
    first_ids=extend_groups(groups,owners,records,d,masses,19)
    second_ids=extend_groups(groups,owners,records,s,masses,17)
    require(len(first_ids)==96 and len(second_ids)==43 and len(groups)==131 and len(owners)==433,"combined identity")
    require(second_ids<=set().union(*(set(r["unresolvedMassingIDs"]) for r in hr.values())),"prior held identities")
    material=(expanded/"Roads"/"materials.json").read_bytes()
    require(sha(material)==i["materialTableSHA256"]==c["materialTableSHA256"],"materials lineage")
    table=json.loads(material)
    totals=Counter();diff=Counter();receipts=[];indexes=[];parents=[];catalog=[];changed=[]
    require(not out.exists(),"candidate exists")
    out.parent.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out.parent) as td:
        stage=Path(td)/"World";stage.mkdir()
        temp=Path(td)/"FoundationInput";temp.mkdir()
        for label in ("Roads","Contact","Context","Foundation"):(stage/label).mkdir()
        (stage/"Roads"/"materials.json").write_bytes(material)
        for key in sorted(old,key=lambda k:(k[1],k[0])):
            prev=old[key];terrain_row=tr[key];h=hr[key]
            require(prev["terrainSHA256"]==terrain_row["sha256"]==h["terrainSHA256"],"terrain parity")
            if key in affected:
                a=sr[key]
                require(a["sourceTerrainSHA256"]==prev["terrainSHA256"],"delta terrain")
                raw=read_bytes(expanded/"Foundation"/prev["foundationFile"],prev["foundationBytes"],prev["foundationSHA256"],16*1024*1024)
                raw,v,g,air,metrics=merge_foundations(key,raw,file(second,a))
                ids=prev["groupIDs"]+a["groupIDs"]
                require(len(ids)==len(set(ids)),"group identity")
                partition=foundation_ranges(raw,key,dict(groupIDs=ids),groups,masses)
                require(partition["foundationTriangles"]==len(v),"foundation replay")
                name=prev["foundationFile"];(temp/name).write_bytes(raw)
                base=dict(x=key[0],z=key[1],file=name,bytes=len(raw),sha256=sha(raw),
                    terrainSHA256=terrain_row["sha256"],sourceUrbanCellSHA256=prev["sourceOuterStaticSHA256"],
                    groupIDs=ids,visualTriangles=len(v),groundBoxes=len(g),airBoxes=len(air),**metrics)
                prepared,reason=prepare_cell(terrain,outer,temp,terrain_row,orr[key],base,get_mask(records,ids,key),table)
                require(prepared is not None,"recomposition: "+str(reason))
                for path,data in prepared.files.items():(stage/path).write_bytes(data)
                r,idx,par=prepared.receipt,prepared.indexed,prepared.parent
                r["sourceOuterStaticSHA256"]=prev["sourceOuterStaticSHA256"]
                changed.append(dict(x=key[0],z=key[1],previousFoundation=prev["foundationSHA256"],
                                    replacementFoundation=r["foundationSHA256"]))
                for k in FIELDS:diff[k]+=r[k]-prev[k]
            else:
                r,idx,par=prev,ir[key],pr[key]
                copy_composed(expanded,stage,r,idx,par)
            pending=set(h["unresolvedMassingIDs"])-second_ids
            source_ids=set(h["sourceMassingIDs"])
            # Ownership-only changes must be backed by the actual delta
            # cell coverage, not by deleting IDs from a catalog.
            require(not (set(h["unresolvedMassingIDs"])&second_ids) or key in affected,"unbacked ownership")
            catalog.append(handoff_cell(key,terrain_row,r,source_ids-pending,pending,h["retainedStaticTriangles"]))
            receipts.append(r);indexes.append(idx);parents.append(par)
            for k in FIELDS:totals[k]+=r[k]
            totals["unresolvedMemberships"]+=len(pending)
            totals["unresolvedCells"]+=bool(pending)
            totals["retainedStaticTriangles"]+=h["retainedStaticTriangles"]
        require(len(changed)==11 and len(receipts)==110,"candidate census")
        unresolved=set().union(*(set(r["unresolvedMassingIDs"]) for r in catalog))
        require(len(unresolved)==28 and not unresolved&second_ids,"remaining ownership census")
        totals.update(recomposedCells=11,reusedCells=99)
        pins=dict(m["sourcePins"],previousExpanded=REVISION,secondFoundationDelta=SECOND_SHA)
        parent_raw=json.dumps(dict(schema="nyc-v15-expanded-road-parent.v1",status="candidate-not-active",
            sourcePins=pins,cells=parents),separators=(",",":"),allow_nan=False).encode()
        (stage/"Roads"/"expanded-parent.json").write_bytes(parent_raw)
        index_raw=json.dumps(dict(schema="nyc-v15-expanded-indexed-roads.v1",status="candidate-not-active",
            parentSHA256=sha(parent_raw),materialTableSHA256=sha(material),cells=indexes),
            separators=(",",":"),allow_nan=False).encode()
        (stage/"Roads"/"expanded-indexed.json").write_bytes(index_raw)
        result=dict(m,sourcePins=pins,restoredGroups=36,combinedComponents=433,unresolvedComponents=28,
            roadParentSHA256=sha(parent_raw),roadIndexSHA256=sha(index_raw),totals=dict(totals),
            changes=dict(diff),cells=receipts)
        data=json.dumps(result,separators=(",",":"),allow_nan=False).encode()
        (stage/"expanded-world.json").write_bytes(data)
        revision=sha(data)
        contract=dict(hand,worldRevision=revision,cells=catalog)
        payload=json.dumps(contract,separators=(",",":"),allow_nan=False).encode()
        (stage/"world-handoff.json").write_bytes(payload)
        (stage/"world-handoff.sha256").write_text(sha(payload)+"\n")
        (stage/"second-patch.json").write_text(json.dumps(dict(previousRevision=REVISION,
            worldRevision=revision,changed=changed,changes=dict(diff)),separators=(",",":")))
        os.rename(stage,out)
    print("EXPANDED SECOND WORLD "+json.dumps({k:v for k,v in result.items() if k!="cells"}))
    print("EXPANDED SECOND WORLD REVISION "+revision)
    print("EXPANDED SECOND HANDOFF SHA256 "+sha(payload))

if __name__=="__main__":
    p=argparse.ArgumentParser()
    for n in ("world","terrain","outer","expanded","complete","foundation","first","second","output"):
        p.add_argument(n,type=Path)
    a=p.parse_args()
    run(a.world,a.terrain,a.outer,a.expanded,a.complete,a.foundation,a.first,a.second,a.output)
