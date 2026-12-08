"""Revisit only the original audited slope-review groups, with exact receipts."""
import argparse
import collections
import json
import math
from pathlib import Path

from shapely.ops import unary_union
from shapely.geometry import Polygon

from align_v15_massing import load_pilot
from v15_urban_sources import (load_masses,load_domains,lane_hazards,protected_landmarks,
    protected_static_surfaces,Spatial,sha,read_json,STATIC_SHA,MASS_SHA,PILOT,DISTRICT,EPS)
from v15_urban_grade import Survey,connected_building_components
from v15_slope_grade import design,POLICY

def run(world,dem,domains,prior_path,output):
    prior=read_json(prior_path)
    if prior["schema"]!="nyc-v15-urban-domain-audit.v1" or prior["status"]!="candidate-not-active" or prior["sourceMassingSHA256"]!=MASS_SHA or prior["sourceStaticSHA256"]!=STATIC_SHA:
        raise ValueError("prior domain audit")
    if prior["sourceDomainsSHA256"]!=sha(domains.read_bytes()):
        raise ValueError("prior domain source")
    masses,roads,_=load_masses(world)
    lots=load_domains(world,domains)
    lanes,lane_hash=lane_hazards(world)
    landmarks,landmark_hash=protected_landmarks(world)
    protected=protected_static_surfaces(world)
    if lane_hash!=prior["sourceActorsSHA256"] or landmark_hash!=prior["sourceLandmarkSHA256"]:
        raise ValueError("prior protected source")
    actual,_=connected_building_components(masses)
    if len(actual)!=prior["groupedBuildings"]:
        raise ValueError("prior group count")
    survey=Survey(load_pilot(dem))
    seen=set()
    records=[]
    additions=[]
    prior_shapes=[]
    for r in prior["records"]:
        ident=r["id"]
        ids=r["members"]
        if ident in seen or actual.get(ident)!=ids:
            raise ValueError("prior group identity")
        seen.add(ident)
        if r["status"]=="level-group-candidate":
            shape=unary_union([Polygon(p["exterior"],p["holes"]) for p in r["footprint"]])
            prior_shapes.append((ident,shape))
    old=Spatial(prior_shapes)
    for r in prior["records"]:
        if r["status"]!="terrace-basement-review":
            records.append(r)
            continue
        ids=r["members"]
        members=[masses[i] for i in ids]
        full=unary_union([m.footprint() for m in members])
        lot=lots.owner(full)
        reason=None
        if not PILOT.covers(full) or lot is None:
            reason="source-domain-review"
        elif next(lots.park.intersections(full,True),None):
            reason="protected-park-review"
        elif next(lanes.intersections(full,True),None) or next(roads.intersections(full,True),None):
            reason="protected-travel-review"
        elif next(landmarks.intersections(full,True),None) or next(protected.intersections(full,True),None):
            reason="protected-structure-review"
        if reason is not None:
            records.append(dict(r,slopeReview=reason))
            continue
        g,detail=design(survey,members,lot)
        if g is None:
            records.append(dict(r,slopeReview=detail["reason"],slopeDetail=detail))
            continue
        if next(old.intersections(g.footprint,True),None):
            records.append(dict(r,slopeReview="existing-grade-overlap-review"))
            continue
        additions.append((g,detail,r))
    # No pair of independent groups may assign different levels to the same
    # footprint; retain both original review records on conflict.
    spatial=Spatial((g.id,g.footprint) for g,_,_ in additions)
    conflicts=set()
    for g,_,_ in additions:
        for i,_ in spatial.intersections(g.footprint,True):
            if i!=g.id:
                conflicts.update([g.id,i])
    new=[]
    for g,d,old_record in additions:
        if g.id in conflicts:
            records.append(dict(old_record,slopeReview="new-grade-overlap-review"))
        else:
            records.append(d)
            new.append((g,d))
    records.sort(key=lambda r:r["id"])
    if len(records)!=len(prior["records"]) or set(r["id"] for r in records)!=seen:
        raise ValueError("slope audit coverage")
    admitted=[r for r in records if r["status"]=="level-group-candidate"]
    district=[r for r in admitted if DISTRICT.covers(unary_union([masses[i].footprint() for i in r["members"]]))]
    regional_new=[r for _,r in new]
    local_new=[r for g,r in new if DISTRICT.covers(g.full_footprint)]
    counts=collections.Counter(r["status"] for r in records)
    result=dict(prior,records=records,counts=dict(counts),acceptedGroups=len(admitted),
                acceptedComponents=sum(len(r["members"]) for r in admitted),districtGroups=len(district),
                parentAuditSHA256=sha(prior_path.read_bytes()),slopePolicy=POLICY,
                reviewedSlopeGroups=sum(r["status"]=="terrace-basement-review" for r in prior["records"]),
                newSlopeGroups=len(new),newSlopeComponents=sum(len(r["members"]) for r in regional_new),
                newDistrictGroups=len(local_new),
                steppedGroups=sum(len(r["gradeSections"])>1 for r in regional_new),
                newProjectedArea=sum(r["footprintArea"] for r in regional_new),
                maxSlopeCut=max((r["maxCut"] for r in regional_new),default=0),
                maxSlopeFill=max((r["maxFill"] for r in regional_new),default=0),
                slopeReviewReasons=dict(collections.Counter(r.get("slopeReview","not-revisited") for r in records if r["status"]=="terrace-basement-review")))
    if result["acceptedGroups"]!=prior["acceptedGroups"]+len(new):
        raise ValueError("slope admission count")
    output.parent.mkdir(parents=True,exist_ok=True)
    output.write_text(json.dumps(result,separators=(",",":")))
    print(json.dumps({k:v for k,v in result.items() if k!="records"}))

if __name__=="__main__":
    p=argparse.ArgumentParser()
    for name in ("world","dem","domains","prior","output"):
        p.add_argument(name,type=Path)
    a=p.parse_args()
    run(a.world,a.dem,a.domains,a.prior,a.output)
