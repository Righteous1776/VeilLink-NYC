"""Resolve source ownership and produce grouped, level building candidates."""
import argparse
import json
from collections import Counter
from pathlib import Path

from align_v15_massing import load_pilot
from v15_urban_sources import load_masses, load_domains, lane_hazards, protected_landmarks, protected_static_surfaces, sha, MASS_SHA, STATIC_SHA
from v15_urban_grade import Survey, classify, district_groups

def run(world,dem,domains):
    masses,roads,memberships=load_masses(world)
    lots=load_domains(world,domains)
    lanes,lane_hash=lane_hazards(world)
    landmarks,landmark_hash=protected_landmarks(world)
    protected=protected_static_surfaces(world)
    survey=Survey(load_pilot(dem))
    groups,records=classify(masses,lots,roads,lanes,landmarks,protected,survey)
    return masses,survey,groups,dict(
        schema="nyc-v15-urban-domain-audit.v1",status="candidate-not-active",
        sourceMassingSHA256=MASS_SHA,sourceStaticSHA256=STATIC_SHA,
        sourceDomainsSHA256=sha(domains.read_bytes()),sourceActorsSHA256=lane_hash,
        sourceLandmarkSHA256=landmark_hash,sourceElevationArtifact=16134910032,
        gameCutFillLimitMeters=1.5,sourceComponents=len(masses),
        groupedBuildings=len(records),acceptedGroups=len(groups),
        acceptedComponents=sum(len(g.members) for g in groups),
        districtGroups=len(district_groups(groups)),counts=dict(Counter(r["status"] for r in records)),
        records=records
    )

if __name__=="__main__":
    p=argparse.ArgumentParser()
    for arg in ("world","dem","domains","output"):
        p.add_argument(arg,type=Path)
    a=p.parse_args()
    _,_,_,report=run(a.world,a.dem,a.domains)
    a.output.parent.mkdir(parents=True,exist_ok=True)
    a.output.write_text(json.dumps(report,separators=(",",":")))
    print(json.dumps({k:v for k,v in report.items() if k!="records"}))
