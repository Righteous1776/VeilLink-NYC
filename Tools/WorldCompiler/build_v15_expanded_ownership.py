"""Exact expanded migration ownership for original procedural facades.

This is a source/geometry contract, never a default world admission.
All retained legacy fragments and unresolved massing remain accounted for.
"""
import argparse
from collections import Counter,defaultdict
import json
import math
import os
from pathlib import Path
import tempfile
from types import SimpleNamespace
from shapely.geometry import box

from build_v15_primary_ownership import (COMPLETE_SHA,EXTENT,group_map,
    classify_static,verify_projected_source,foundation_ranges,runs,expand_runs,require)
from build_v15_primary_terrain_extension import read
from build_v15_primary_inner_patch import rows,DELTA_SHA
from build_v15_expanded_world_handoff import OUTER_SHA
from verify_v15_expanded_native import SECOND_REVISION,SECOND_HANDOFF,SECOND_DELTA
from v15_urban_sources import STATIC_SHA,MASS_SHA,load_masses,pack_rows,read_bytes,sha,f32

def admit_delta(delta,groups,owners,masses,count,components):
    additions=[g for g in delta["records"] if g["status"]=="candidate-delta"]
    require(len(additions)==count,"extended group count")
    admitted=set()
    for g in additions:
        ident=g["id"];ids=g["members"];ground=g["groundIDs"];offset=g["offsetY"]
        require(type(ident) is int and ident not in groups and ids and len(ids)==len(set(ids))
                and set(ids)<=set(masses) and not set(ids)&set(owners),"extended group identity")
        require(set(ground)<=set(ids) and len(ground)==len(set(ground)) and ground and
                math.isfinite(offset) and abs(offset)<=100 and f32(offset)==offset and
                math.isfinite(g["terrainMin"]),"extended group grade")
        group=SimpleNamespace(id=ident,members=[masses[i] for i in ids],ground_ids=ground,
                              offset=offset,low=g["terrainMin"])
        groups[ident]=group
        for i in ids:
            m=masses[i]
            owners[i]=dict(id=i,group=ident,offsetY=offset,sourceY=m.y,sourceSHA256=m.raw_hash,
                translatedY=f32(m.y+offset),sourceMaterial=m.material,center=[m.x,m.z],
                dimensions=[m.width,m.height,m.depth],yaw=m.yaw,tone=m.tone,
                faces=m.faces,seed=m.seed,ground=i in ground)
            admitted.add(i)
    require(len(admitted)==components,"extended component census")
    return admitted

def static_partition(source,selected,retained):
    replace,keep=runs(selected),runs(retained)
    require(expand_runs(replace,source["count"])==selected and
            expand_runs(keep,source["count"])==retained and
            sorted(selected+retained)==list(range(source["count"])),"exact static partition")
    return replace,keep

def build(world,expanded,complete,foundation,first,second,roads,outer,out):
    m=read(expanded/"expanded-world.json",SECOND_REVISION)
    h=read(expanded/"world-handoff.json",SECOND_HANDOFF)
    c=read(complete/"complete.json",COMPLETE_SHA)
    f=read(foundation/"foundations.json",c["sourceFoundationSHA256"])
    d=read(first/"foundation-delta.json",DELTA_SHA)
    e=read(second/"foundation-delta.json",SECOND_DELTA)
    r=read(roads/"curve-roads.json",c["sourceRoadSHA256"])
    o=read(outer/"outer-roads.json",OUTER_SHA)
    require(h["worldRevision"]==SECOND_REVISION and not h["canQualifyParking"] and
            not h["runtimeQualifiedCells"] and not h["admittedSlots"] and
            m["sourcePins"]["secondFoundationDelta"]==SECOND_DELTA and
            m["sourcePins"]["foundationDelta"]==DELTA_SHA and
            e["sourceFirstDeltaSHA256"]==DELTA_SHA,"expanded ancestry")
    require(r["sourceStaticSHA256"]==o["sourceStaticSHA256"]==STATIC_SHA,"static source identity")
    a,b,k,l=m["sourcePins"],h["bounds"],rows(m),rows(h)
    require(b==[-5,-5,5,4],"expanded bounds")
    extent={(x,z) for x in range(-5,6) for z in range(-5,5)}
    require(set(k)==set(l)==extent and len(k)==110,"expanded cell domain")
    old,new=rows(r),rows(o)
    require(set(old)==EXTENT and set(new)==extent-EXTENT,"projected domain")
    masses,_,membership=load_masses(world)
    groups,owners=group_map(f,masses)
    admit_delta(d,groups,owners,masses,19,96)
    admit_delta(e,groups,owners,masses,17,43)
    require(len(groups)==131 and len(owners)==433,"combined facade census")
    si,geometry=pack_rows(world,"world-static","nyc-native-static.v1",STATIC_SHA)
    mp,ap=si["materialProtocol"],si["attributeProtocol"]
    materials=read_bytes(world/"world-static.materials.bin",mp["bytes"],mp["sha256"])
    attributes=read_bytes(world/"world-static.attributes.bin",ap["bytes"],ap["sha256"])
    require(sha(materials)==r["sourceMaterialSHA256"]==o["sourceMaterialSHA256"] and
            sha(attributes)==r["sourceAttributesSHA256"]==o["sourceAttributesSHA256"] and
            len(materials)==si["fragments"]*2 and len(attributes)==si["fragments"]*36,
            "original material and attribute ancestry")
    table=mp["materials"]
    source={(q["x"],q["z"]):q for q in si["chunks"] if (q["x"],q["z"]) in extent}
    require(set(source)==extent,"original static source domain")
    domain=box(-320,-320,384,320)
    pending=defaultdict(set);mass_ids=defaultdict(set)
    for i,body in masses.items():
        if not body.footprint().intersects(domain):continue
        for key in membership[i]&extent:
            mass_ids[key].add(i)
            if i not in owners:pending[key].add(i)
    require(len(set().union(*pending.values()))==28,"pending component census")
    totals=Counter();blockers=Counter();cells=[];represented=set()
    for key in sorted(extent,key=lambda k:(k[1],k[0])):
        row,hand,src=k[key],l[key],source[key]
        root,projection=(roads,old[key]) if key in EXTENT else (outer,new[key])
        require(row["status"]=="admitted" and row["terrainSHA256"]==projection["sourceMeshSHA256"]==hand["terrainSHA256"]
                and row["sourceRoadGeometrySHA256"]==projection["geometrySHA256"] and
                hand["roadGeometrySHA256"]==row["roadGeometrySHA256"] and hand["contactSHA256"]==row["contactSHA256"]
                and hand["foundationSHA256"]==row["foundationSHA256"] and hand["contextSHA256"]==row["contextSHA256"],
                "cell source lineage")
        require(set(hand["sourceMassingIDs"])==mass_ids[key] and set(hand["unresolvedMassingIDs"])==pending[key],
                "complete source mass census")
        selected,retained,reasons=classify_static(src,geometry,materials,table)
        verify_projected_source(root,projection,src,selected)
        replace,keep=static_partition(src,selected,retained)
        require(len(retained)==hand["retainedStaticTriangles"],"retained static census")
        raw=read_bytes(expanded/"Foundation"/row["foundationFile"],row["foundationBytes"],row["foundationSHA256"],16*1024*1024)
        part=foundation_ranges(raw,key,row,groups,masses)
        require(all(part[field]==row[field] for field in ("foundationTriangles","buildingTriangles","padTriangles")),
                "exact facade/ground partition")
        represented.update(part["airIDs"])
        require(set(part["airIDs"])<=set(owners) and set(part["groundIDs"])<=set(part["airIDs"]),"original obstacle membership")
        first_word=src["offset"]//48;end_word=first_word+src["count"]
        issues=["legacy-road-strips","street-scene-anchors","outside-domain-transition"]
        if retained:issues.append("unclassified-static")
        if pending[key]:issues.append("unresolved-massing")
        blockers.update(issues)
        cells.append(dict(x=key[0],z=key[1],status="migration-review",
            terrainSHA256=row["terrainSHA256"],sourceRoadSHA256=row["roadGeometrySHA256"],
            sourceContactSHA256=row["contactSHA256"],legacyStaticSHA256=src["sha256"],legacyStaticOffset=src["offset"],
            legacyStaticTriangles=src["count"],legacyMaterialSHA256=sha(materials[first_word*2:end_word*2]),
            legacyAttributeSHA256=sha(attributes[first_word*36:end_word*36]),
            replaceStaticRuns=replace,retainStaticRuns=keep,replaceStaticTriangles=len(selected),
            retainStaticTriangles=len(retained),retainedReasons=dict(reasons),sourceMassingIDs=sorted(mass_ids[key]),
            unresolvedMassingIDs=sorted(pending[key]),groupIDs=sorted(row["groupIDs"]),**part,blockers=issues))
        totals.update(legacyStaticTriangles=src["count"],replaceStaticTriangles=len(selected),
                      retainStaticTriangles=len(retained),buildingTriangles=part["buildingTriangles"],
                      padTriangles=part["padTriangles"],unresolvedMassingMemberships=len(pending[key]))
    require(represented==set(owners) and totals["legacyStaticTriangles"]==totals["replaceStaticTriangles"]+totals["retainStaticTriangles"]
            and totals["buildingTriangles"]+totals["padTriangles"]==m["totals"]["foundationTriangles"] and
            totals["retainStaticTriangles"]==m["totals"]["retainedStaticTriangles"] and
            totals["unresolvedMassingMemberships"]==m["totals"]["unresolvedMemberships"] and
            blockers["unresolved-massing"]==10,"expanded ownership totals")
    result=dict(schema="nyc-v15-expanded-ownership.v1",status="candidate-not-active",
        worldRevision=SECOND_REVISION,sourceHandoffSHA256=SECOND_HANDOFF,sourceCompleteSHA256=COMPLETE_SHA,
        sourceFoundationSHA256=c["sourceFoundationSHA256"],sourceRoadSHA256=c["sourceRoadSHA256"],
        sourceOuterRoadSHA256=OUTER_SHA,sourceFirstDeltaSHA256=DELTA_SHA,sourceSecondDeltaSHA256=SECOND_DELTA,
        sourceLegacyStaticSHA256=STATIC_SHA,sourceLegacyMassingSHA256=MASS_SHA,
        sourceLegacyMaterialSHA256=sha(materials),sourceLegacyAttributeSHA256=sha(attributes),
        groups=len(groups),components=[owners[i] for i in sorted(owners)],cells=cells,
        totals=dict(totals),blockerCells=dict(blockers),
        limitations=["original facade records and exact foundation visual spans only",
                     "unclassified static remains retained, not aligned","no production activation or parking lease"])
    require(not out.exists(),"expanded ownership output exists")
    out.parent.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out.parent) as td:
        stage=Path(td)/"Ownership";stage.mkdir()
        raw=json.dumps(result,separators=(",",":"),allow_nan=False).encode()
        (stage/"ownership.json").write_bytes(raw)
        (stage/"ownership.sha256").write_text(sha(raw)+"\n")
        os.rename(stage,out)
    print("EXPANDED OWNERSHIP "+json.dumps({k:v for k,v in result.items() if k not in ("cells","components")}))
    print("EXPANDED OWNERSHIP SHA256 "+sha(raw))

if __name__=="__main__":
    p=argparse.ArgumentParser()
    for n in ("world","expanded","complete","foundation","first","second","roads","outer","output"):p.add_argument(n,type=Path)
    a=p.parse_args();build(a.world,a.expanded,a.complete,a.foundation,a.first,a.second,a.roads,a.outer,a.output)
