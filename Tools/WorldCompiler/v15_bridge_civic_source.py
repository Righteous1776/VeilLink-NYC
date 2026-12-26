#!/usr/bin/env python3
"""Bounded NYC Open Data corridor intake; never a runtime dependency.

OTI planimetric elevation point feature code 300020 is bridge elevation,
300000 is spot elevation. These are separate from NOAA bare-earth DEM.
Preserve raw pages and source metadata for independent replay. Geometry is
screened in the established NYC affine, not relabelled as physical contact.
"""
from __future__ import annotations
import argparse
from dataclasses import dataclass
from pathlib import Path
import math
import time
from urllib.parse import urlencode, urlparse
from urllib.request import Request, urlopen
from urllib.error import HTTPError, URLError
from v15_bridge_landing_source import (
    BRIDGE_PINS, IDS, CANDIDATE, load_landings, pin_read, parse_json, sha, need, out_json,
)
from v15_bridge_survey_fit import base_y, candidate_y, SCHEMA as FIT_SCHEMA
from v15_regional_page_storage import bounded

BASE="https://data.cityofnewyork.us"
CAPTURE_RULES="https://github.com/CityOfNewYork/nyc-planimetrics/blob/main/Capture_Rules.md"
BUILDING_RULES="https://github.com/CityOfNewYork/nyc-geo-metadata/blob/master/Metadata/Metadata_BuildingFootprints.md"
PAGE=250
MAX_ROWS=2500
MAX_RESPONSE=20*1024*1024
MAX_POINTS=2_000_000
MAX_RADIUS=64.
FT=1200/3937
M=(73845.537,-53872.251,-40967.61,-97106.601)
ANCHOR=(-73.98185,40.75318)
OFFSET=(-54.351,69.424)
SCHEMA="nyc-v15-bridge-civic-source.v2"
LEGACY_SCHEMA="nyc-v15-bridge-civic-source.v1"

@dataclass(frozen=True)
class Dataset:
    id: str
    key: str
    fields: tuple
    kind: str
    where: str=""

DATASETS={
    "elevation":Dataset("9uxf-ng6q",":id",("source_id","feat_code","sub_code","elevation","the_geom"),"point",
                        "sub_code in (300000,300020)"),
    "structure":Dataset("r9cu-9r7b",":id",("source_id","feat_code","sub_code","name","the_geom"),"polygon"),
    "roadbed":Dataset("i36f-5ih7",":id",("source_id","feat_code","sub_code","the_geom"),"polygon"),
    "sidewalk":Dataset("52n9-sdep",":id",("source_id","feat_code","sub_code","the_geom"),"polygon"),
    "building":Dataset("5zhs-2jue","objectid",("objectid","doitt_id","height_roof","ground_elevation","the_geom"),"polygon"),
    "centerline":Dataset("inkn-q76z","objectid",("objectid","physicalid","the_geom"),"line"),
}


def world_to_ll(x,z):
    a,b,c,d=M
    dx,dz=x-OFFSET[0],z-OFFSET[1]
    det=a*d-b*c
    return ANCHOR[0]+(d*dx-b*dz)/det,ANCHOR[1]+(-c*dx+a*dz)/det


def ll_to_world(lon,lat):
    a,b,c,d=M
    x,z=lon-ANCHOR[0],lat-ANCHOR[1]
    return a*x+b*z+OFFSET[0],c*x+d*z+OFFSET[1]


def valid_number(v):
    need(type(v) in (int,float,str) and not isinstance(v,bool),"numeric field type")
    f=float(v)
    need(math.isfinite(f),"nonfinite numeric field")
    return f


def integer(v):
    n=valid_number(v)
    need(n==int(n) and 0<=n<2**53,"source integer identity")
    return int(n)


def world_point(v):
    need(isinstance(v,list) and len(v) in (2,3),"GeoJSON coordinate")
    lon,lat=map(valid_number,v[:2])
    need(-75<=lon<=-72 and 39<=lat<=42,"NYC coordinate frame")
    return ll_to_world(lon,lat)


def geometry(g,kind):
    need(isinstance(g,dict) and "type" in g and "coordinates" in g,"GeoJSON geometry")
    t,c=g["type"],g["coordinates"]
    if kind=="point":
        need(t=="Point","point geometry type")
        return world_point(c)
    if kind=="line":
        need(t in ("LineString","MultiLineString"),"line geometry type")
        lines=[c] if t=="LineString" else c
        need(0<len(lines)<=10000,"line count")
        out=[]
        for line in lines:
            need(2<=len(line)<=100000,"line vertex count")
            out.append([world_point(v) for v in line])
        return out
    need(kind=="polygon" and t in ("Polygon","MultiPolygon"),"polygon geometry type")
    polygons=[c] if t=="Polygon" else c
    need(0<len(polygons)<=10000,"polygon count")
    out=[]
    for rings in polygons:
        need(0<len(rings)<=10000,"ring count")
        p=[]
        for ring in rings:
            need(4<=len(ring)<=100000 and ring[0]==ring[-1],"closed ring")
            points=[world_point(v) for v in ring]
            area=sum(a[0]*b[1]-a[1]*b[0] for a,b in zip(points,points[1:]))/2
            need(abs(area)>1e-9,"degenerate ring")
            p.append(points)
        out.append(p)
    return out


def segment_distance(p,a,b):
    dx,dz=b[0]-a[0],b[1]-a[1]
    d2=dx*dx+dz*dz
    t=0 if d2==0 else max(0,min(1,((p[0]-a[0])*dx+(p[1]-a[1])*dz)/d2))
    return math.hypot(p[0]-a[0]-t*dx,p[1]-a[1]-t*dz)


def ring_contains(ring,p):
    inside=False
    for a,b in zip(ring,ring[1:]):
        if segment_distance(p,a,b)<=1e-6:
            return 2  # boundary explicit
        if (a[1]>p[1])!=(b[1]>p[1]):
            x=a[0]+(p[1]-a[1])*(b[0]-a[0])/(b[1]-a[1])
            if x>p[0]:
                inside=not inside
    return int(inside)


def polygon_contains(polygons,p):
    for rings in polygons:
        outer=ring_contains(rings[0],p)
        if not outer:continue
        holes=[ring_contains(r,p) for r in rings[1:]]
        # Boundary of any ring is an uncertain boundary hit, not a positive
        # interior classification. This prevents treating hole edges as road.
        if outer==1 and all(v==0 for v in holes):
            return True
    return False


def cross(a,b,c):
    return (b[0]-a[0])*(c[1]-a[1])-(b[1]-a[1])*(c[0]-a[0])


def segments_intersect(a,b,c,d):
    if any(segment_distance(p,x,y)<=1e-6 for p,x,y in ((a,c,d),(b,c,d),(c,a,b),(d,a,b))):
        return True
    return cross(a,b,c)*cross(a,b,d)<0 and cross(c,d,a)*cross(c,d,b)<0


def rect_polygon_intersection(poly,rect):
    if any(polygon_contains(poly,p) for p in rect[:-1]):
        return True
    for rings in poly:
        for ring in rings:
            if any(ring_contains(rect,p) for p in ring[:-1]):
                return True
            if any(segments_intersect(a,b,c,d) for a,b in zip(ring,ring[1:]) for c,d in zip(rect,rect[1:])):
                return True
    return False


def rect(x0,z0,x1,z1):
    return [(x0,z0),(x1,z0),(x1,z1),(x0,z1),(x0,z0)]


def bridge_rectangle(landing,length,half_width,outside=64.):
    return [landing.world(s,l) for s,l in ((-outside,-half_width),(length+outside,-half_width),
        (length+outside,half_width),(-outside,half_width),(-outside,-half_width))]


def wkt(points):
    need(len(points)==5 and points[0]==points[-1],"query polygon")
    return "POLYGON (("+", ".join(f"{lon:.12f} {lat:.12f}" for lon,lat in
                              (world_to_ll(*p) for p in points))+"))"


def queries(bridge_root):
    plan=parse_json(pin_read(bridge_root,"bridge-repair-plan.json",BRIDGE_PINS))
    landings=load_landings(bridge_root)
    out={}
    for p in plan["plan"]:
        name=p["id"];l=landings[name+"-start"]
        box=bridge_rectangle(l,p["candidateLength"],l.width/2+MAX_RADIUS)
        for dataset in ("elevation","structure"):
            out[name+"--"+dataset]=(dataset,wkt(box))
    for name in IDS:
        l=landings[name]
        x,z,nx,nz=l.window
        box=rect(x*64,z*64,(x+nx)*64,(z+nz)*64)
        for dataset in ("roadbed","sidewalk","building","centerline"):
            out[name+"--"+dataset]=(dataset,wkt(box))
    return plan,landings,out


def fetch_json(path,params):
    need(path.startswith(("/resource/","/api/views/")) and ".." not in path,"source URL path")
    url=BASE+path+("?" + urlencode(params) if params else "")
    for retry in range(3):
        try:
            req=Request(url,headers={"Accept":"application/json","User-Agent":"NYC-V15-build-source-audit/1"})
            with urlopen(req,timeout=45) as stream:
                need(urlparse(stream.geturl()).scheme=="https" and
                     urlparse(stream.geturl()).hostname=="data.cityofnewyork.us","unexpected source redirect")
                data=stream.read(MAX_RESPONSE+1)
            need(0<len(data)<=MAX_RESPONSE,"source response size")
            parse_json(data)
            return data
        except HTTPError as error:
            if error.code not in (429,500,502,503,504) or retry==2:raise
        except (URLError,TimeoutError):
            if retry==2:raise
        time.sleep(2**retry)
    raise AssertionError("unreachable")


def metadata_fingerprint(raw,dataset):
    j=parse_json(raw)
    need(j["id"]==dataset.id and isinstance(j["name"],str),"metadata dataset identity")
    fields={c["fieldName"] for c in j["columns"]}
    need(set(dataset.fields)<=fields,"metadata columns changed")
    # Public metadata must provide a stable actual data revision.
    revision=j.get("rowsUpdatedAt") or j.get("dataUpdatedAt")
    need(type(revision) is int and revision>0,"metadata data revision missing")
    return dict(id=j["id"],name=j["name"],revision=revision,
                fields=sorted(dataset.fields),metadataSHA256=sha(raw))


def row_id(row,dataset):
    if dataset.key != ":id":
        return integer(row[dataset.key])
    key=row[":id"]
    need(isinstance(key,str) and 0<len(key)<=128 and key.isascii(),"Socrata system row identity")
    integer(row["source_id"]) # publisher identifier is provenance, not unique row identity
    return key


def query_params(dataset,polygon,count=False,offset=0):
    predicate="intersects(the_geom, '"+polygon+"')"
    if dataset.where:
        predicate+=" AND ("+dataset.where+")"
    result={"$where":predicate,"$select":"count(*) as count" if count else ",".join(((":id",)+dataset.fields) if dataset.key==":id" else dataset.fields)}
    if not count:
        result.update({"$order":dataset.key+" ASC","$limit":str(PAGE),"$offset":str(offset)})
    return result


def validate_rows(rows,dataset,previous):
    need(isinstance(rows,list) and len(rows)<=PAGE,"page census")
    vertices=0
    for r in rows:
        need(isinstance(r,dict) and dataset.key in r and "the_geom" in r,"source row fields")
        ident=row_id(r,dataset)
        if dataset.key==":id":
            # :id ordering is guaranteed by the server, but encoded opaque IDs
            # need not have the same lexical order as the internal row IDs.
            if previous is None:previous=set()
            need(ident not in previous,"source system row not unique")
            previous.add(ident)
        else:
            need(previous is None or ident>previous,"source row not unique and ordered")
            previous=ident
        geom=geometry(r["the_geom"],dataset.kind)
        if dataset.kind=="point":
            vertices+=1
            code=integer(r["sub_code"])
            need(integer(r["feat_code"])==3000 and code in (300000,300020) and -1000<=valid_number(r["elevation"])<=2000,"elevation class/value")
        elif dataset.kind=="line":
            vertices+=sum(len(line) for line in geom)
        else:
            vertices+=sum(len(ring) for poly in geom for ring in poly)
            if "feat_code" in dataset.fields:
                integer(r["feat_code"])
            if "sub_code" in dataset.fields:
                integer(r["sub_code"])
        need(vertices<=MAX_POINTS,"page vertex budget")
    return previous,vertices


def count_value(raw):
    rows=parse_json(raw)
    need(isinstance(rows,list) and len(rows)==1 and "count" in rows[0],"count response")
    count=integer(rows[0]["count"])
    need(count<=MAX_ROWS,"bounded source query exceeds row cap")
    return count


def save_bytes(path,raw):
    path.parent.mkdir(parents=True,exist_ok=True)
    with path.open("xb") as stream:stream.write(raw)
    return dict(file=path.name,bytes=len(raw),sha256=sha(raw))


def acquire_query(root,key,kind,polygon,fetch=fetch_json,*,dataset=None):
    ds=dataset or DATASETS[kind];out=root/key;out.mkdir()
    resource="/resource/"+ds.id+".json";meta="/api/views/"+ds.id+".json"
    before=fetch(meta,{})
    info=metadata_fingerprint(before,ds)
    m0=save_bytes(out/"metadata-before.json",before)
    c0=fetch(resource,query_params(ds,polygon,True));count=count_value(c0)
    count0=save_bytes(out/"count-before.json",c0)
    pages=[];previous=None;vertices=0
    for offset in range(0,count,PAGE):
        raw=fetch(resource,query_params(ds,polygon,offset=offset))
        pages.append(save_bytes(out/f"page-{offset:05}.json",raw)) # retain failed raw page for diagnostics
        rows=parse_json(raw)
        need(len(rows)==min(PAGE,count-offset),"page length changed")
        previous,n=validate_rows(rows,ds,previous);vertices+=n
        need(vertices<=MAX_POINTS,"query vertex budget")
    c1=fetch(resource,query_params(ds,polygon,True))
    need(count_value(c1)==count,"source count changed during query")
    count1=save_bytes(out/"count-after.json",c1)
    after=fetch(meta,{});after_info=metadata_fingerprint(after,ds)
    need(after_info["revision"]==info["revision"],"source revision changed during query")
    m1=save_bytes(out/"metadata-after.json",after)
    manifest=dict(schema=SCHEMA,query=key,dataset=kind,official=info,polygon=polygon,
        sourceURL=BASE+resource,rows=count,vertices=vertices,metadataBefore=m0,metadataAfter=m1,
        countBefore=count0,countAfter=count1,pages=pages)
    if dataset is not None:
        manifest["queryContract"]={"count":query_params(ds,polygon,True),"page":query_params(ds,polygon)}
    out_json(out/"manifest.json",manifest)
    return manifest


def replay_bytes(root,row,expected):
    need(row["file"]==expected and 0<row["bytes"]<=MAX_RESPONSE,"manifest filename/extent")
    path=root/expected
    need(path.is_file() and not path.is_symlink() and path.stat().st_size==row["bytes"],"source file extent")
    raw=path.read_bytes()
    need(sha(raw)==row["sha256"],"source page digest")
    return raw


def verify_query(root,key,kind,polygon,*,dataset=None):
    ds=dataset or DATASETS[kind];out=root/key
    raw=bounded(out/"manifest.json",1024*1024)
    j=parse_json(raw)
    need((j["schema"]==SCHEMA or (j["schema"]==LEGACY_SCHEMA and kind in ("building","centerline"))) and j["query"]==key and j["dataset"]==kind and j["polygon"]==polygon and
         j["sourceURL"]==BASE+"/resource/"+ds.id+".json","query manifest identity")
    if dataset is not None:
        need(j.get("queryContract")=={"count":query_params(ds,polygon,True),"page":query_params(ds,polygon)},"explicit source query contract mismatch")
    before=metadata_fingerprint(replay_bytes(out,j["metadataBefore"],"metadata-before.json"),ds)
    after=metadata_fingerprint(replay_bytes(out,j["metadataAfter"],"metadata-after.json"),ds)
    need(before==j["official"] and before["revision"]==after["revision"],"source revision join")
    c0=count_value(replay_bytes(out,j["countBefore"],"count-before.json"))
    c1=count_value(replay_bytes(out,j["countAfter"],"count-after.json"))
    need(c0==c1==j["rows"] and len(j["pages"])==math.ceil(c0/PAGE),"source count join")
    rows=[];previous=None;vertices=0
    for i,row in enumerate(j["pages"]):
        offset=i*PAGE
        p=parse_json(replay_bytes(out,row,f"page-{offset:05}.json"))
        need(len(p)==min(PAGE,c0-offset),"page replay extent")
        previous,n=validate_rows(p,ds,previous);vertices+=n
        need(vertices<=MAX_POINTS,"replay vertex budget")
        rows.extend(p)
    need(len(rows)==c0 and vertices==j["vertices"],"replay census")
    return rows,dict(manifestSHA256=sha(raw),rows=c0,sourceRevision=before["revision"],datasetID=ds.id)


def row_geometry(row,kind):
    ds=DATASETS[kind]
    return row_id(row,ds),geometry(row["the_geom"],ds.kind)


def named_bridge(name,key):
    s=" ".join(str(name or "").lower().replace("-"," ").split())
    return ("brooklyn" in s and "bridge" in s) if key=="brooklyn" else (
        ("verrazzano" in s or "verrazano" in s or "narrows" in s) and "bridge" in s)


def deck_screen(bridge,landing,fit,rows,structures):
    length=bridge["candidateLength"]
    a,b=bridge["newApproach"];deck=bridge["candidate"]["deckY"]
    structure_rows=[(row_id(r,DATASETS["structure"]),integer(r["feat_code"]),r.get("name"),
                      geometry(r["the_geom"],"polygon")) for r in structures]
    targets={ident for ident,code,name,g in structure_rows if code==2300 and named_bridge(name,bridge["id"])}
    points=[];spot=0;unassociated=0;overlap=0
    for r in rows:
        ident,g=row_geometry(r,"elevation")
        s,l=landing.local(*g)
        if not 0<=s<=length or abs(l)>landing.width/2+8:
            continue
        code=integer(r["sub_code"])
        if code==300000:spot+=1;continue
        memberships=[i for i,k,n,poly in structure_rows if polygon_contains(poly,g)]
        matched=sorted(set(memberships)&targets)
        if not matched:unassociated+=1;continue
        # Multiple bridge / tunnel / overpass polygon levels are intentionally
        # ambiguous; never infer which elevation was measured.
        if len(memberships)!=1 or len(matched)!=1:overlap+=1;continue
        y=valid_number(r["elevation"])*FT
        original=base_y(length,a,b,deck,s)
        proposed=candidate_y(length,a,b,deck,fit["terminalFits"],s)
        points.append(dict(sourceID=ident,publisherSourceID=integer(r["source_id"]),structureID=matched[0],station=s,lateral=l,
                           measuredNAVD88=y,rawOriginalDifference=original-y,
                           conditionalFitDifference=proposed-y))
    points.sort(key=lambda r:(r["station"],r["sourceID"]))
    conflicts=[]
    for i,p in enumerate(points):
        for q in points[i+1:]:
            if q["station"]-p["station"]>5.:break
            if abs(q["measuredNAVD88"]-p["measuredNAVD88"])>.5:
                conflicts.append([p["sourceID"],q["sourceID"]])
    stations=[0.]+[r["station"] for r in points]+[length]
    return dict(targetStructureIDs=sorted(targets),nearbySpotPoints=spot,
                rejectedUnassociated=unassociated,rejectedOverlappingStructure=overlap,
                acceptedUniquePolygonScreen=len(points),potentialMultipleLevelPairs=conflicts,
                maximumStationGap=max(b-a for a,b in zip(stations,stations[1:])),
                measuredPoints=points,status="held-geometric-association-not-road-level-authority")


def civic_landing_screen(landing,inputs,structures):
    road=[(i,integer(r["sub_code"]),g) for r in inputs["roadbed"] for i,g in [row_geometry(r,"roadbed")]]
    walks=[(i,g) for r in inputs["sidewalk"] for i,g in [row_geometry(r,"sidewalk")]]
    buildings=[(i,g) for r in inputs["building"] for i,g in [row_geometry(r,"building")]]
    structure=[row_geometry(r,"structure") for r in structures]
    rows=[]
    for s in (-24.,-16.,-8.,-2.,0.):
        for f in (-.45,-.25,0.,.25,.45):
            pos=landing.world(s,landing.width*f)
            rows.append(dict(station=s,lateral=landing.width*f,
                roadIDs=[i for i,code,g in road if code in (350000,350010) and polygon_contains(g,pos)],
                sidewalkIDs=[i for i,g in walks if polygon_contains(g,pos)],
                structureIDs=[i for i,g in structure if polygon_contains(g,pos)]))
    corridor=bridge_rectangle(landing,landing.inner,landing.width/2,outside=32)
    overlaps=[i for i,g in buildings if rect_polygon_intersection(g,corridor)]
    # Centreline only supplies evidence that a source route is near the
    # terminal; width, level and drivability still require other sources.
    lines=[]
    for r in inputs["centerline"]:
        ident,g=row_geometry(r,"centerline")
        d=min(segment_distance(landing.origin,a,b) for line in g for a,b in zip(line,line[1:]))
        if d<=128:lines.append([ident,d])
    return dict(roadProbes=sum(bool(r["roadIDs"]) for r in rows),
                sidewalkProbes=sum(bool(r["sidewalkIDs"]) for r in rows),
                overlapLevelProbes=sum(bool(r["structureIDs"]) for r in rows),
                footprintOverlapIDs=overlaps,nearbyCenterlines=sorted(lines,key=lambda p:p[1])[:16],
                probes=rows,status="held-horizontal-source-only-not-collision-clearance")


def verify_all(bridge_root,fit_path,root):
    plan,landings,q=queries(bridge_root)
    fit_raw=bounded(Path(fit_path),4*1024*1024);fit=parse_json(fit_raw)
    need(fit["schema"]==FIT_SCHEMA and fit["candidateSourceSHA256"]==CANDIDATE and
         fit["admission"]=="held-not-shipping","conditional fit source identity")
    records={};receipts={}
    for key,(kind,poly) in q.items():
        records[key],receipts[key]=verify_query(root,key,kind,poly)
    # Across independent windows a changing dataset revision cannot silently
    # become an apparently consistent city-wide snapshot.
    for kind in DATASETS:
        need(len({receipts[k]["sourceRevision"] for k,(d,p) in q.items() if d==kind})==1,
             "dataset revision changed across windows")
    reports={}
    for p in plan["plan"]:
        key=p["id"];f=next(b for b in fit["bridges"] if b["id"]==key)
        structures=records[key+"--structure"]
        reports[key]=dict(deck=deck_screen(p,landings[key+"-start"],f,records[key+"--elevation"],structures),
                          landings={})
        for side in ("start","end"):
            name=key+"-"+side
            reports[key]["landings"][side]=civic_landing_screen(landings[name],
              {kind:records[name+"--"+kind] for kind in ("roadbed","sidewalk","building","centerline")},structures)
    return dict(schema=SCHEMA,admission="held-not-runtime-authority",fitPlanSHA256=sha(fit_raw),
                sourceRules=[CAPTURE_RULES,BUILDING_RULES],verticalDatum="NAVD88",sourceUnits="US-survey-foot",
                receipts=receipts,bridges=reports)


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("bridge_root",type=Path)
    parser.add_argument("fit",type=Path)
    parser.add_argument("root",type=Path)
    parser.add_argument("out",type=Path)
    parser.add_argument("--acquire",action="store_true")
    parser.add_argument("--reuse-root",type=Path,help="verified previous building/centerline queries only")
    a=parser.parse_args()
    _,_,q=queries(a.bridge_root)
    if a.acquire:
        a.root.mkdir(parents=True,exist_ok=True)
        failures=[]
        for key,(kind,poly) in q.items():
            try:
                if a.reuse_root and kind in ("building","centerline"):
                    import shutil
                    rows,_=verify_query(a.reuse_root,key,kind,poly)
                    shutil.copytree(a.reuse_root/key,a.root/key)
                    verify_query(a.root,key,kind,poly)
                    r={"rows":len(rows)}
                else:
                    r=acquire_query(a.root,key,kind,poly)
                print("CIVIC_SOURCE",key,"rows",r["rows"],flush=True)
            except Exception as e:
                print("CIVIC_SOURCE_HELD",key,type(e).__name__,str(e),flush=True)
                failures.append(key)
        need(not failures,"source acquisition failed: "+",".join(failures))
    report=verify_all(a.bridge_root,a.fit,a.root)
    out_json(a.out,report)
    print("CIVIC_SOURCE_REPLAY",len(report["receipts"]),"queries",sum(r["rows"] for r in report["receipts"].values()),"rows")


if __name__=="__main__":
    main()
