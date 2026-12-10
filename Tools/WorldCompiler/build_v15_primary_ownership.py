"""Produce a lossless source ownership contract for primary-world migration.

This is an admission artifact, not a new terrain format. It binds original
triangle ordinals, source massing identities, original procedural facades,
and the already accepted frozen pad geometry. Unsupported original content
is enumerated rather than silently erased or lifted.
"""
import argparse
from collections import Counter, defaultdict
import json
import math
import os
from pathlib import Path
import struct
import tempfile
from types import SimpleNamespace

import numpy as np
from shapely.geometry import box

from v15_urban_sources import STATIC_SHA,MASS_SHA,load_masses,pack_rows,read_bytes,sha,f32
from v15_urban_mesh import CellMesh,PAD_RGB,FOUNDATION_RGB
from reconcile_v15_foundation_authority import decode,HEADER

SCHEMA="nyc-v15-primary-ownership.v1"
COMPLETE_SHA="bb35e394a71106fbab149810c341e348379b21506b9f53230c355f8c8f5e763d"
EXTENT={(x,z) for x in range(-4,5) for z in range(-4,5)}
FAMILIES={"road-surface","sidewalk","curb","park-paving","park-lawn"}
DOMAIN=box(-256,-256,320,320)

def require(condition,message):
    if not condition:
        raise ValueError(message)

def ordered_cells(manifest):
    rows=manifest["cells"]
    cells={(r["x"],r["z"]):r for r in rows}
    require(len(rows)==len(cells)==81 and set(cells)==EXTENT,"primary cell coverage")
    return cells

def runs(indices):
    result=[]
    for i in indices:
        require(type(i) is int and i>=0,"primary range index")
        if result:
            start,count=result[-1]
            require(i>=start+count,"primary range ordering")
            if i==start+count:
                result[-1][1]+=1
                continue
        result.append([i,1])
    return result

def expand_runs(rows,limit):
    result=[]
    end=0
    for start,count in rows:
        require(type(start) is int and type(count) is int and start>=end and
                count>0 and start<=limit-count,"primary range extent")
        result.extend(range(start,start+count))
        end=start+count
    return result

def raw_triangles(data,offset,count):
    return np.frombuffer(data,dtype="<f4",offset=offset,count=count*12).reshape(count,3,4)

def scopes_for(row):
    scopes=[]
    for label,n in row["scopeRuns"]:
        require(isinstance(label,str) and type(n) is int and n>0 and
                n<=row["count"]-len(scopes),"primary source scope")
        scopes.extend([label]*n)
    require(len(scopes)==row["count"],"primary source scope coverage")
    return scopes

def classify_static(row,geometry,materials,table):
    """Exactly mirror the source projection's at-grade selection predicate."""
    scopes=scopes_for(row)
    first=row["offset"]//48
    v=raw_triangles(geometry,row["offset"],row["count"])
    mids=np.frombuffer(materials,dtype="<u2",offset=first*2,count=row["count"])
    require(np.isfinite(v).all() and (mids<len(table)).all(),"primary source geometry")
    selected=[]
    retained=[]
    reasons=Counter()
    for i,(scope,t,mid) in enumerate(zip(scopes,v,mids)):
        m=table[int(mid)]
        require(np.all(t[:,3]==m["legacyRGB"]),"primary source RGB")
        family=m["family"]
        a,b,c=t[:,:3].astype(np.float64)
        area=abs((b[0]-a[0])*(c[2]-a[2])-(b[2]-a[2])*(c[0]-a[0]))*.5
        if scope=="ground" and family in FAMILIES and area>=1e-9 and np.all(t[:,1]>=-.1) and np.all(t[:,1]<=.5):
            selected.append(i)
        else:
            retained.append(i)
            reasons["ground:"+family if scope=="ground" else "scope:"+scope]+=1
    require(len(selected)+len(retained)==row["count"],"primary static accounting")
    return selected,retained,reasons

def verify_projected_source(root,row,source_row,selected):
    """Re-use exact original source ledgers instead of guessing which roads
    the frozen renderer owns. A complete projection is necessary but not
    sufficient for discarding any other legacy layer.
    """
    stem=f'{row["x"]}_{row["z"]}'
    payload=(root/(stem+".json")).read_bytes()
    require(sha(payload)==row["ledgerSHA256"],"primary road ledger digest")
    ledger=json.loads(payload)
    require(row["status"]=="classified-candidate" and len(ledger)==row["sourceTriangles"]==len(selected),
            "primary projected source count")
    first=source_row["offset"]//48
    offset=0
    for l,i in zip(ledger,selected):
        require(l["source"]==first+i and l["first"]==offset and
                type(l["count"]) is int and l["count"]>0 and
                l["sourceArea"]>0 and math.isfinite(l["outputArea"]) and
                abs(l["sourceArea"]-l["outputArea"])<=max(.002,l["sourceArea"]*.0001)+1e-10,
                "primary source ledger identity")
        offset+=l["count"]
    require(offset==row["triangles"],"primary road ledger coverage")

def foundation_ranges(raw,key,row,groups,masses):
    """Replay building-only source geometry byte-for-byte in original order.

    Pads and skirts have distinct authored colors, but color alone is not
    an identity. Authenticate replayed building spans, then prove the
    remaining ordered records are precisely the declared pad/skirt count.
    """
    v,ground,air,metrics=decode(raw,key)
    records=raw[HEADER.size:HEADER.size+len(v)*48]
    building=[]
    cursor=0
    emitted=CellMesh(*key)
    for ident in row["groupIDs"]:
        group=groups[ident]
        for m in group.members:
            if not m.footprint().intersects(emitted.cell_shape):
                continue
            single=CellMesh(*key)
            single.building(m,group)
            fragment=bytes(single.visual)
            if fragment:
                start=records.find(fragment,cursor*48)
                require(start>=cursor*48 and start%48==0,"primary exact building replay")
                a=start//48
                # Any gap must consist entirely of authenticated pad/skirt
                # colors. A lost building cannot be hidden in the gap.
                require(all(int(v[i,0,3]) in (PAD_RGB,FOUNDATION_RGB) for i in range(cursor,a)),
                        "primary non-pad gap")
                count=len(fragment)//48
                building.extend(range(a,a+count))
                cursor=a+count
            emitted.ground_boxes.update(single.ground_boxes)
            emitted.air_boxes.update(single.air_boxes)
    require(all(int(v[i,0,3]) in (PAD_RGB,FOUNDATION_RGB) for i in range(cursor,len(v))),
            "primary trailing non-pad geometry")
    owned=set(building)
    pads=[i for i in range(len(v)) if i not in owned]
    require(len(building)==metrics["buildingTriangles"] and len(pads)==metrics["padTriangles"],
            "primary foundation partition count")
    # Check source building body identity against actual encoded collision.
    # The lower support envelope is allowed to extend below the body.
    require(set(emitted.ground_boxes)==set(ground) and set(emitted.air_boxes)==set(air),
            "primary native obstacle membership")
    for ident,record in air.items():
        expected=emitted.air_boxes[ident]
        require(all(f32(a)==b for a,b in zip(expected,record)),"primary air body replay")
        if ident in ground:
            require(all(f32(a)==b for a,b in zip(emitted.ground_boxes[ident],ground[ident])),
                    "primary ground body replay")
    pad_bytes=b"".join(records[i*48:(i+1)*48] for i in pads)
    return dict(foundationTriangles=len(v),buildingTriangles=len(building),padTriangles=len(pads),
                foundationVisualSHA256=sha(records),padVisualSHA256=sha(pad_bytes),
                padRuns=runs(pads),buildingRuns=runs(building),
                groundIDs=sorted(ground),airIDs=sorted(air))

def group_map(foundation,masses):
    groups={}
    owners={}
    for g in foundation["records"]:
        ident=g["id"]
        require(type(ident) is int and ident not in groups and g["status"]=="admitted-fixed-level",
                "primary group admission")
        ids=g["members"]
        require(ids and len(set(ids))==len(ids) and set(ids).issubset(masses) and
                set(g["groundIDs"]).issubset(ids) and len(set(g["groundIDs"]))==len(g["groundIDs"]),
                "primary group source identity")
        offset=g["offsetY"]
        require(math.isfinite(offset) and abs(offset)<=100 and f32(offset)==offset and
                math.isfinite(g["terrainMin"]),"primary group height")
        group=SimpleNamespace(id=ident,members=[masses[i] for i in ids],ground_ids=g["groundIDs"],
                              offset=offset,low=g["terrainMin"])
        groups[ident]=group
        for i in ids:
            require(i not in owners,"primary component duplicate")
            m=masses[i]
            owners[i]=dict(id=i,group=ident,offsetY=offset,sourceY=m.y,sourceSHA256=m.raw_hash,
                           translatedY=f32(m.y+offset),sourceMaterial=m.material,
                           center=[m.x,m.z],dimensions=[m.width,m.height,m.depth],
                           yaw=m.yaw,tone=m.tone,faces=m.faces,seed=m.seed,
                           ground=i in group.ground_ids)
    require(len(groups)==foundation["groups"]==foundation["admittedGroups"]==95 and
            len(owners)==foundation["originalComponents"]==294,"primary group total")
    return groups,owners

def build(world,foundation_root,roads,complete_root,out):
    complete_raw=(complete_root/"complete.json").read_bytes()
    require(sha(complete_raw)==COMPLETE_SHA,"primary complete pin")
    complete=json.loads(complete_raw)
    foundation_raw=(foundation_root/"foundations.json").read_bytes()
    road_raw=(roads/"curve-roads.json").read_bytes()
    require(sha(foundation_raw)==complete["sourceFoundationSHA256"] and
            sha(road_raw)==complete["sourceRoadSHA256"],"primary source parents")
    foundation,road=json.loads(foundation_raw),json.loads(road_raw)
    require(foundation["schema"]=="nyc-v15-authority-foundations.v1" and
            foundation["status"]=="diagnostic-only" and road["schema"]=="nyc-v15-curve-roads.v1" and
            road["sourceStaticSHA256"]==STATIC_SHA and road["sourceBoundedAuthority"] is True,
            "primary parent schemas")
    cr,fr,rr=map(ordered_cells,(complete,foundation,road))
    masses,_,membership=load_masses(world)
    groups,owners=group_map(foundation,masses)
    si,geometry=pack_rows(world,"world-static","nyc-native-static.v1",STATIC_SHA)
    mp,ap=si["materialProtocol"],si["attributeProtocol"]
    materials=read_bytes(world/"world-static.materials.bin",mp["bytes"],mp["sha256"])
    attributes=read_bytes(world/"world-static.attributes.bin",ap["bytes"],ap["sha256"])
    require(sha(materials)==road["sourceMaterialSHA256"] and sha(attributes)==road["sourceAttributesSHA256"] and
            len(materials)==si["fragments"]*2 and len(attributes)==si["fragments"]*36,
            "primary source attribute provenance")
    table=mp["materials"]
    src={(r["x"],r["z"]):r for r in si["chunks"] if (r["x"],r["z"]) in EXTENT}
    require(set(src)==EXTENT,"primary legacy static coverage")
    # Enumerate all intersecting original massing boxes, including unresolved
    # lot/landmark/elevated groups. No global source ID is discarded.
    unresolved=defaultdict(list)
    massIDs=defaultdict(list)
    for ident,m in masses.items():
        footprint=m.footprint()
        if not footprint.intersects(DOMAIN):
            continue
        for x,z in membership[ident]&EXTENT:
            massIDs[x,z].append(ident)
            if ident not in owners:
                unresolved[x,z].append(ident)
    cells=[]
    totals=Counter()
    blockers=Counter()
    for key in sorted(EXTENT,key=lambda p:(p[1],p[0])):
        c,f,r,s=cr[key],fr[key],rr[key],src[key]
        require(c["status"]==f["status"]=="admitted" and c["groupIDs"]==f["groupIDs"] and
                c["foundationSHA256"]==f["sha256"] and c["terrainSHA256"]==f["terrainSHA256"],
                "primary cell ancestry")
        selected,retained,reasons=classify_static(s,geometry,materials,table)
        verify_projected_source(roads,r,s,selected)
        fbytes=read_bytes(foundation_root/f["file"],f["bytes"],f["sha256"],16*1024*1024)
        partition=foundation_ranges(fbytes,key,f,groups,masses)
        require(partition["foundationTriangles"]==c["foundationTriangles"] and
                partition["buildingTriangles"]==c["buildingTriangles"] and
                partition["padTriangles"]==c["padTriangles"],"primary frozen foundation totals")
        first=s["offset"]//48
        keep=runs(retained);replace=runs(selected)
        require(expand_runs(keep,s["count"])==retained and expand_runs(replace,s["count"])==selected,
                "primary run roundtrip")
        pending=sorted(unresolved[key])
        # Road strips (massing family 6) and other legacy layers need their
        # own audited source ownership. Do not infer a safe release from
        # classified road fragments alone.
        issues=["legacy-road-strips","street-scene-anchors","outside-domain-transition"]
        if retained:issues.append("unclassified-static")
        if pending:issues.append("unresolved-massing")
        for issue in issues:blockers[issue]+=1
        cells.append(dict(x=key[0],z=key[1],terrainSHA256=c["terrainSHA256"],
                          sourceRoadSHA256=c["roadGeometrySHA256"],sourceContactSHA256=c["contactSHA256"],
                          legacyStaticSHA256=s["sha256"],legacyStaticOffset=s["offset"],
                          legacyStaticTriangles=s["count"],
                          legacyMaterialSHA256=sha(materials[first*2:(first+s["count"])*2]),
                          legacyAttributeSHA256=sha(attributes[first*36:(first+s["count"])*36]),
                          replaceStaticRuns=replace,retainStaticRuns=keep,
                          replaceStaticTriangles=len(selected),retainStaticTriangles=len(retained),
                          retainedReasons=dict(reasons),sourceMassingIDs=sorted(massIDs[key]),
                          unresolvedMassingIDs=pending,groupIDs=f["groupIDs"],**partition,
                          status="migration-review",blockers=issues))
        totals["legacyStaticTriangles"]+=s["count"]
        totals["replaceStaticTriangles"]+=len(selected)
        totals["retainStaticTriangles"]+=len(retained)
        totals["buildingTriangles"]+=partition["buildingTriangles"]
        totals["padTriangles"]+=partition["padTriangles"]
        totals["unresolvedMassingMemberships"]+=len(pending)
    require(totals["legacyStaticTriangles"]==totals["replaceStaticTriangles"]+totals["retainStaticTriangles"] and
            totals["padTriangles"]==81215,"primary totals")
    result=dict(schema=SCHEMA,status="candidate-not-active",sourceCompleteSHA256=COMPLETE_SHA,
                sourceFoundationSHA256=sha(foundation_raw),sourceRoadSHA256=sha(road_raw),
                sourceLegacyStaticSHA256=STATIC_SHA,sourceLegacyMassingSHA256=MASS_SHA,
                sourceLegacyMaterialSHA256=sha(materials),sourceLegacyAttributeSHA256=sha(attributes),
                groups=len(groups),components=[owners[k] for k in sorted(owners)],
                cells=cells,totals=dict(totals),blockerCells=dict(blockers),
                limitations=["preserve original procedural massing shader records; building-only diagnostic faces excluded by exact replay",
                             "unclassified source geometry is retained for review, not declared aligned",
                             "no default main-world publication, no IPA"])
    out.parent.mkdir(parents=True,exist_ok=True)
    require(not out.exists(),"primary output exists")
    with tempfile.TemporaryDirectory(dir=out.parent) as tmp:
        stage=Path(tmp)/"primary"
        stage.mkdir()
        raw=json.dumps(result,separators=(",",":"),allow_nan=False).encode()
        (stage/"ownership.json").write_bytes(raw)
        (stage/"ownership.sha256").write_text(sha(raw)+"\n")
        os.rename(stage,out)
    print(json.dumps({k:v for k,v in result.items() if k not in ("cells","components")}))
    print("V15 primary source ownership SHA256 "+sha(raw))

if __name__=="__main__":
    p=argparse.ArgumentParser()
    for n in ("world","foundation","roads","complete","out"):
        p.add_argument(n,type=Path)
    a=p.parse_args()
    build(a.world,a.foundation,a.roads,a.complete,a.out)
