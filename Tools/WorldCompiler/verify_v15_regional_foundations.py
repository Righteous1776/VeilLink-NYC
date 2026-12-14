"""Independent original-component, grade, membership and mesh validation.

Check the actual emitted foundation and original translated massing
payloads, not just the candidate manifest. Existing native solid ABI
remains unchanged, and no runtime permission is inferred.
"""
import argparse
from collections import Counter,defaultdict
import json
import math
from pathlib import Path
import struct

import numpy as np
from shapely.geometry import Polygon,box
from shapely.ops import unary_union

from build_v15_regional_foundations import (
    RegionalField,SCHEMA,TERRAIN_PIN,VERIFICATION_PIN,DOMAIN,FROZEN,STEP,
    MAX_PAYLOAD,mass_records,require,
)
from v15_urban_sources import (
    MASS_SHA,STATIC_SHA,Mass,load_masses,load_domains,lane_hazards,
    protected_landmarks,protected_static_surfaces,Spatial,sha,read_bytes,
)
from v15_urban_grade import connected_building_components
from reconcile_v15_foundation_authority import decode


def check_group(record,masses,shapes,lots,roads,lanes,landmarks,protected,field):
    members=record["members"]
    rows=[masses[i] for i in members]
    ground=[m for m in rows if -.1<=m.base<=.5]
    require(ground and set(record["groundIDs"])=={m.id for m in ground},"ground component IDs")
    full=unary_union([shapes[m.id] for m in rows])
    foot=unary_union([shapes[m.id] for m in ground])
    require(DOMAIN.covers(full) and not full.intersects(FROZEN),"inherited or region boundary")
    require(lots.owner(full)==record["lot"],"original authored lot")
    for index in (roads,lanes,landmarks,protected,lots.park):
        require(next(index.intersections(full,True),None) is None,"protected ground overlap")
    claimed=unary_union([Polygon(p["exterior"],p["holes"]) for p in record["footprint"]])
    require(claimed.is_valid and foot.equals(claimed),"footprint identity")
    require(abs(foot.area-record["footprintArea"])<=1e-7,"footprint area")
    section=field.section(foot,record["levelY"])
    measured=section.volumes(0.)
    require(abs(measured.low-record["terrainMin"])<=1e-6 and
            abs(measured.high-record["terrainMax"])<=1e-6 and
            abs(measured.max_cut-record["maxCut"])<=1e-6 and
            abs(measured.max_fill-record["maxFill"])<=1e-6,"actual terrain grade")
    require(max(measured.max_cut,measured.max_fill)<=1.500001,"grade policy")
    require(abs(measured.cut-record["cutVolume"])<=1e-5 and abs(measured.fill-record["fillVolume"])<=1e-5,
            "grade volumes")
    require(abs(record["offsetY"]-section.integral/foot.area)<=.0002,"common measured translation")
    require(abs(record["levelY"]-record["offsetY"]-min(m.base for m in ground))<=.0002,
            "original base relation")
    return full,foot


def verify(world,terrain,domains,root,receipt):
    world,terrain,domains,root=map(Path,(world,terrain,domains,root))
    raw=(root/"regional-foundations.json").read_bytes()
    require(0<len(raw)<=64*1024*1024 and (root/"regional-foundations.sha256").read_text().strip()==sha(raw),
            "foundation manifest digest")
    m=json.loads(raw)
    require(m["schema"]==SCHEMA and m["status"]=="candidate-not-active" and
            m["sourceTerrainSHA256"]==TERRAIN_PIN and m["sourceTerrainVerificationSHA256"]==VERIFICATION_PIN and
            m["sourceStaticSHA256"]==STATIC_SHA and m["sourceMassingSHA256"]==MASS_SHA and
            m["coordinateStep"]==STEP and m["gameCutFillLimitMeters"]==1.5 and not m["runtimeQualifiedCells"] and
            m["sourceDomainsSHA256"]==sha(domains.read_bytes()),"foundation lineage")
    masses,roads,_=load_masses(world,DOMAIN)
    lots=load_domains(world,domains)
    lanes,lane_hash=lane_hazards(world,DOMAIN)
    landmarks,landmark_hash=protected_landmarks(world,DOMAIN)
    protected=protected_static_surfaces(world,DOMAIN)
    require(lane_hash==m["sourceActorsSHA256"] and landmark_hash==m["sourceLandmarkSHA256"],"protected ancestry")
    groups,shapes=connected_building_components(masses)
    records={r["id"]:r for r in m["groups"]}
    require(len(records)==len(m["groups"])==len(groups) and set(records)==set(groups),"source group census")
    require(all(groups[i]==records[i]["members"] for i in groups),"connected component coverage")
    candidates={i:r for i,r in records.items() if r["status"]=="candidate-foundation"}
    owners={}
    footprints={}
    with RegionalField(terrain) as field:
        for ident,r in candidates.items():
            full,foot=check_group(r,masses,shapes,lots,roads,lanes,landmarks,protected,field)
            footprints[ident]=(full,foot)
            for component in r["members"]:
                require(component not in owners,"duplicate component ownership")
                owners[component]=ident
        spatial=Spatial((i,p[1]) for i,p in footprints.items())
        require(all(not any(j!=i for j,_ in spatial.intersections(p[1],True))
                    for i,p in footprints.items()),"overlapping foundation grades")
        # Verify exact original source bytes except for translated center Y.
        originals,_=mass_records(world)
        translated=(root/"massing.bin").read_bytes()
        require(len(translated)==m["translatedMassingBytes"]==len(owners)*48 and
                sha(translated)==m["translatedMassingSHA256"],"translated pack extent")
        ids=set();offset=0
        for r in m["translations"]:
            ident=r["id"];group=r["group"]
            require(ident in owners and owners[ident]==group and ident not in ids and
                    r["offset"]==offset and r["bytes"]==48,"translated record membership")
            source=originals[ident];data=translated[offset:offset+48]
            require(sha(source)==r["sourceSHA256"] and sha(data)==r["translatedSHA256"] and
                    data[:12]==source[:12] and data[16:]==source[16:],"original nonvertical bytes")
            old,new=Mass.decode(source),Mass.decode(data)
            require(abs(new.y-old.y-candidates[group]["offsetY"])<=.0002,"original common Y")
            offset+=48;ids.add(ident)
        require(ids==set(owners) and offset==len(translated),"translated membership census")
        # Independent geometry-based cell membership: compare every
        # original component footprint with every declared cell envelope.
        expected=defaultdict(set)
        for ident,r in candidates.items():
            for x,z in r["memberships"]:
                key=(x,z)
                require(key in field.rows and not (-5<=x<=5 and -5<=z<=4) and
                        footprints[ident][0].intersects(box(x*64,z*64,(x+1)*64,(z+1)*64)),
                        "group membership geometry")
                expected[key].add(ident)
            actual=set()
            x0,z0,x1,z1=footprints[ident][0].bounds
            for x in range(math.floor(x0/64)-1,math.floor(x1/64)+1):
                for z in range(math.floor(z0/64)-1,math.floor(z1/64)+1):
                    if (x,z) in field.rows and footprints[ident][0].intersects(box(x*64,z*64,(x+1)*64,(z+1)*64)):
                        actual.add((x,z))
            require(actual=={tuple(k) for k in r["memberships"]},"complete group cell coverage")
        cells=set();seen=set();counts=Counter()
        for r in m["cells"]:
            key=(r["x"],r["z"])
            require(key not in cells and key in expected and set(r["groupIDs"])==expected[key] and
                    r["sourceTerrainSHA256"]==field.rows[key]["sha256"] and r["file"]==f"{key[0]}_{key[1]}.fnd",
                    "foundation row identity")
            data=read_bytes(root/"Cells"/r["file"],r["bytes"],r["sha256"],MAX_PAYLOAD)
            visual,ground,air,detail=decode(data,key)
            require(len(visual)==r["triangles"] and all(r[n]==v for n,v in detail.items()),"foundation visual census")
            require(sorted(air)==r["airIDs"] and sorted(ground)==r["groundIDs"],"foundation obstacle receipt")
            envelope=box(key[0]*64,key[1]*64,(key[0]+1)*64,(key[1]+1)*64)
            expected_air={i for gid in expected[key] for i in candidates[gid]["members"] if shapes[i].intersects(envelope)}
            expected_ground={i for i in expected_air if i in candidates[owners[i]]["groundIDs"]}
            require(set(air)==expected_air and set(ground)==expected_ground,"original obstacle memberships")
            for i,b in air.items():
                old=masses[i];g=candidates[owners[i]]
                require(np.allclose(b[:5],[old.x,old.z,old.width/2,old.depth/2,old.yaw],rtol=0,atol=.0001),
                        "original oriented footprint")
                bottom=old.base+g["offsetY"];top=old.top+g["offsetY"]
                if i in expected_ground:bottom=min(bottom,g["terrainMin"]-.2)
                require(abs(b[5]-bottom)<=.0002 and abs(b[6]-top)<=.0002,"solid height envelope")
            require((visual[:,:,[0,2]]*STEP==np.rint(visual[:,:,[0,2]]*STEP)).all(),"regional lattice")
            seen.update(air);cells.add(key)
            counts.update(triangles=len(visual),groundMemberships=len(ground),airMemberships=len(air))
        require(cells==set(expected) and seen==set(owners),"complete cell and component coverage")
    totals=dict(counts,groups=len(candidates),components=len(owners),cells=len(cells),
        sourceComponents=len(masses),sourceGroups=len(groups),heldGroups=len(groups)-len(candidates))
    require(totals==m["summary"] and dict(Counter(r["status"] for r in records.values()))==m["reasons"],
            "regional foundation summary")
    result=dict(schema="nyc-v15-regional-foundation-verification.v1",status="foundation-candidate-verified",
        sourceFoundationSHA256=sha(raw),sourceTerrainSHA256=TERRAIN_PIN,totals=totals,
        runtimeQualifiedCells=[])
    receipt.write_text(json.dumps(result,separators=(",",":"))+"\n")
    print("REGIONAL FOUNDATION VERIFIED "+json.dumps(result),flush=True)


if __name__=="__main__":
    p=argparse.ArgumentParser()
    for name in ("world","terrain","domains","root","receipt"):
        p.add_argument(name,type=Path)
    a=p.parse_args();verify(a.world,a.terrain,a.domains,a.root,a.receipt)
