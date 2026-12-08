"""Measure source-content omissions before a surveyed district can replace
the normal game world. This audit never authorizes publication.

Count original source records and candidate membership separately; subdivided
survey triangles are not a meaningful denominator for source fidelity.
"""
import argparse
from collections import Counter,defaultdict
import json
import math
from pathlib import Path
import struct

import numpy as np
from shapely.geometry import box

from v15_urban_sources import (
    STATIC_SHA,MASS_SHA,EPS,pack_rows,read_json,read_bytes,load_masses,protected_landmarks,sha
)
from v15_street_assets import NAMES,pilot_radius,district_shape
from verify_v15_urban_pilot import read_cell

GROUND_FAMILIES={"road-surface","sidewalk","curb","park-paving","park-lawn"}

def require(ok,label):
    if not ok:
        raise ValueError(label)

def scope_rows(row):
    result=[]
    for scope,count in row.get("scopeRuns",[]):
        require(isinstance(scope,str) and 0<count<=row["count"],"source scope run")
        result.extend([scope]*count)
    require(len(result)==row["count"],"source scope span")
    return result

def static_coverage(world,cells):
    index,raw=pack_rows(world,"world-static","nyc-native-static.v1",STATIC_SHA)
    proto=index["materialProtocol"]
    materials=read_bytes(world/"world-static.materials.bin",proto["bytes"],proto["sha256"])
    require(len(materials)==index["fragments"]*2,"source material span")
    table=proto["materials"]
    totals=Counter()
    results={k:Counter() for k in cells}
    missing_families=Counter()
    scope_totals=Counter()
    for row in index["chunks"]:
        k=(row["x"],row["z"])
        if k not in cells:
            continue
        first=row["offset"]//48
        v=np.frombuffer(raw,dtype="<f4",offset=row["offset"],count=row["count"]*12).reshape(-1,3,4)
        ids=np.frombuffer(materials,dtype="<u2",offset=first*2,count=row["count"])
        require(np.isfinite(v).all() and (ids<len(table)).all(),"source geometry")
        u=v[:,1,:3].astype(np.float64)-v[:,0,:3]
        w=v[:,2,:3].astype(np.float64)-v[:,0,:3]
        area=np.abs(u[:,0]*w[:,2]-u[:,2]*w[:,0])/2
        scopes=scope_rows(row)
        for i,scope in enumerate(scopes):
            family=table[int(ids[i])]["family"]
            if scope!="ground":
                reason="non-ground-scope-review"
            elif family not in GROUND_FAMILIES:
                reason="non-ground-family-review"
            elif np.min(v[i,:,1])<-.1 or np.max(v[i,:,1])>.5:
                reason="non-flat-source-height-review"
            elif area[i]<1e-9:
                reason="vertical-or-degenerate-review"
            else:
                reason="eligible-source-ground-family"
            results[k][reason]+=1
            totals[reason]+=1
            scope_totals[scope]+=1
            if reason!="eligible-source-ground-family":
                missing_families[family]+=1
    require(sum(totals.values())==sum(sum(v.values()) for v in results.values()),"static count conservation")
    return results,dict(totals),dict(missing_families),dict(scope_totals)

def building_coverage(world,root,region,cells):
    masses,_,_=load_masses(world)
    actual={}
    for r in read_json(root/"Urban"/"urban.json")["cells"]:
        _,_,_,air=read_cell(root/"Urban",r)
        actual[(r["x"],r["z"])]=set(air)
    present=set().union(*actual.values())
    expected={i for i,m in masses.items() if m.footprint().intersects(region)}
    require(present.issubset(expected),"candidate unknown building")
    missing=expected-present
    per={}
    for x,z in cells:
        p=box(x*64,z*64,(x+1)*64,(z+1)*64)
        ids={i for i in expected if masses[i].footprint().intersects(p)}
        per[(x,z)]=dict(source=len(ids),admitted=len(actual[(x,z)]),missing=len(ids-actual[(x,z)]))
    landmarks,digest=protected_landmarks(world)
    parts=[i for i,p in landmarks.intersections(region)]
    return per,dict(sourceComponents=len(expected),admittedComponents=len(present),missingComponents=len(missing),
                    omittedSourceIDs=sorted(missing),sourceLandmarkParts=len(parts),sourceLandmarkSHA256=digest)

def street_coverage(world,root,region,cells):
    index=read_json(world/"furniture.index.json")
    require(index["schema"]=="nyc-native-furniture.v1","furniture schema")
    raw=read_bytes(world/"furniture-poses.bin",index["poseBytes"],index["poseSHA256"],128*1024*1024)
    admitted=set()
    review=set()
    if (root/"Street"/"admission.json").is_file():
        street=read_json(root/"Street"/"street.json")
        data=read_bytes(root/"Street"/"admission.json",street["admissionBytes"],street["admissionSHA256"],8*1024*1024)
        require(street["urbanSHA256"]==sha((root/"Urban"/"urban.json").read_bytes()),"street parent")
        for r in json.loads(data):
            target=admitted if r["status"]=="admitted" else review
            require(not target.intersection(r["sourcePoseIDs"]),"duplicate street pose")
            target.update(r["sourcePoseIDs"])
    per={k:Counter() for k in cells}
    totals=Counter()
    templates=Counter()
    known=set()
    cursor=0
    for g in index["groups"]:
        require(g["offset"]==cursor and 0<g["count"] and 0<=g["type"]<len(index["types"]),"furniture group")
        end=cursor+g["count"]*80
        require(end<=len(raw),"furniture span")
        name=index["types"][g["type"]]["name"]
        pose=np.frombuffer(raw,dtype="<f4",offset=cursor,count=g["count"]*20).reshape(-1,20)
        require(np.isfinite(pose).all(),"furniture pose")
        for i,row in enumerate(pose):
            x,z=float(row[12]),float(row[14])
            key=(math.floor(x/64),math.floor(z/64))
            if key not in cells:
                continue
            ident=cursor//80+i
            known.add(ident)
            if ident in admitted:
                reason="admitted"
            elif ident in review:
                reason="held-by-support-review"
            elif name in NAMES:
                reason="unmatched-selected-template"
            else:
                reason="unmigrated-template"
            totals[reason]+=1
            per[key][reason]+=1
            if reason!="admitted":
                templates[name]+=1
        cursor=end
    require(cursor==len(raw) and cursor//80==index["instanceCount"],"furniture coverage")
    require(admitted.isdisjoint(review),"street admission overlap")
    # A boundary anchor exactly on the maximum tile edge can belong to the
    # selected closed polygon but is not inside a half-open cell. Report it
    # separately rather than miscounting a neighboring cell.
    return per,dict(counts=dict(totals),unmigratedTemplates=dict(templates),
                    admittedOutsideHalfOpenCells=len(admitted-known),
                    reviewedOutsideHalfOpenCells=len(review-known),
                    sourcePoseSHA256=index["poseSHA256"])

def run(world,root,out):
    radius=pilot_radius(root)
    region=district_shape(radius)
    cells={(x,z) for x in range(-radius,radius+1) for z in range(-radius,radius+1)}
    urban=read_json(root/"Urban"/"urban.json")
    require(urban["sourceStaticSHA256"]==STATIC_SHA and urban["sourceMassingSHA256"]==MASS_SHA,"urban source binding")
    static,st,missing_families,scopes=static_coverage(world,cells)
    buildings,bu=building_coverage(world,root,region,cells)
    street,sr=street_coverage(world,root,region,cells)
    rows=[]
    for x,z in sorted(cells):
        key=(x,z)
        reasons=["production-material-and-actor-parity-unverified","full-world-boundary-unverified"]
        if buildings[key]["missing"]:
            reasons.append("missing-source-building-components")
        if sum(n for k,n in static[key].items() if k!="eligible-source-ground-family"):
            reasons.append("unmigrated-static-source-fragments")
        if sum(n for k,n in street[key].items() if k!="admitted"):
            reasons.append("unmigrated-street-source-poses")
        rows.append(dict(x=x,z=z,sourceStatic=dict(static[key]),buildings=buildings[key],
                         street=dict(street[key]),productionReady=False,reasons=reasons))
    result=dict(schema="nyc-v15-main-world-coverage.v1",status="diagnostic-audit-only",
                sourceStaticSHA256=STATIC_SHA,sourceMassingSHA256=MASS_SHA,
                urbanSHA256=sha((root/"Urban"/"urban.json").read_bytes()),
                cells=len(cells),productionReadyCells=0,staticSourceCounts=st,
                staticReviewFamilies=missing_families,staticScopes=scopes,buildings=bu,
                furniture=sr,rows=rows,
                limitations=["raw source fragments not expanded output triangles",
                             "eligible ground family is not proof of preserved geometry/material",
                             "furniture counts use source anchor cells, not rendered fragment memberships",
                             "other layers, traffic, interiors, actors, full material parity not certified"])
    out.parent.mkdir(parents=True,exist_ok=True)
    out.write_text(json.dumps(result,separators=(",",":")))
    print(json.dumps({k:v for k,v in result.items() if k not in ("rows","staticReviewFamilies","staticScopes","limitations","buildings","furniture")}))
    print(json.dumps(dict(buildings={k:v for k,v in bu.items() if k!="omittedSourceIDs"},
                          furniture=sr["counts"],templateCount=len(sr["unmigratedTemplates"]),
                          staticReviewFamilies=len(missing_families))))

if __name__=="__main__":
    p=argparse.ArgumentParser()
    for n in ("world","district","output"):
        p.add_argument(n,type=Path)
    a=p.parse_args()
    run(a.world,a.district,a.output)
