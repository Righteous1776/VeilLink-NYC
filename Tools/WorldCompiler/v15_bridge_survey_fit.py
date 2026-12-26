#!/usr/bin/env python3
"""Build-only conditional fit of R95 authored approaches to R96 measured anchors.

The R95 bridge's Y=0 terminal is an authored flat reference, not a surveyed
road surface. This candidate explicitly tests the identity metre/NAVD88
hypothesis; it is never a road authority or runtime/world admission.
The original suspension span, tower/anchorage footprints, source station
identities, width and horizontal geometry remain untouched.
"""
from __future__ import annotations
import argparse
import math
from pathlib import Path
from v15_bridge_landing_source import (
    BRIDGE_PINS, CANDIDATE, IDS, RETAINED_SURVEY_ARTIFACT, RETAINED_SURVEY_PINS,
    Survey, load_landings, pin_read, parse_json, sha, need, out_json,
    verify_retained_survey, survey_report, canonical,
)

GRADE_LIMIT = .20
ANCHOR_MARGIN = 12.
MIN_BLEND = 20.
EPS = 1e-7
SCHEMA = "nyc-v15-survey-bridge-fit.v1"
HYPOTHESIS = "conditional-source-Y-as-NAVD88-metres-not-certified"
BLOCKERS = [
    "official-deck-and-at-grade-road-elevation-association",
    "road-and-sidewalk-surface-ownership",
    "source-building-and-structure-clearance",
    "foundation-footing-and-cut-fill-integration",
    "runtime-road-to-bridge-transfer-and-device-render-parity",
]


def ease(t):
    return .55*t+.45*t*t*(3.-2.*t)


def base_y(length, first, last, deck, s):
    """Same authored profile used by R95, in global longitudinal metres."""
    if s<=0 or s>=length:
        return 0.
    ramp=deck*.84
    if s<first:
        return ramp*ease(s/first)
    if s>length-last:
        return ramp*ease((length-s)/last)
    return ramp+(deck-ramp)*math.sin(math.pi*(s-first)/(length-last-first))


def delta_at(s, rise, blend):
    if s>=blend:
        return 0.
    q=max(0.,s/blend)
    return rise*(1.-q*q*(3.-2.*q))


def correction_derivative(s,rise,blend):
    if s<=0 or s>=blend:
        return 0.
    q=s/blend
    return -6.*rise*q*(1.-q)/blend


def extremal_quadratic(a,b,c,lo,hi):
    """Exact continuous extrema of a+b*s+c*s² on a closed interval."""
    need(0<=lo<=hi,"grade interval")
    points=[lo,hi]
    if abs(c)>1e-20:
        root=-b/(2*c)
        if lo<root<hi:
            points.append(root)
    rows=[(a+b*s+c*s*s,s) for s in points]
    return min(rows),max(rows)


def grade_bound(ramp,approach,rise,blend):
    need(0<blend<approach and ramp>0 and math.isfinite(rise),"approach fit extent")
    # derivative of authored ease(s/A) and the cubic fade on each
    # interval. Check at both endpoints and any interior vertex.
    a=.55*ramp/approach
    b=2.7*ramp/approach**2
    c=-2.7*ramp/approach**3
    adjusted=extremal_quadratic(a,b-6*rise/blend**2,c+6*rise/blend**3,0.,blend)
    remainder=extremal_quadratic(a,b,c,blend,approach)
    minimum=min(adjusted[0],remainder[0])
    maximum=max(adjusted[1],remainder[1])
    worst=max(abs(minimum[0]),abs(maximum[0]))
    return dict(minimum=minimum[0],maximum=maximum[0],absoluteMaximum=worst,
                minStation=minimum[1],maxStation=maximum[1],
                gradeDiscontinuityAtFade=abs(correction_derivative(blend,rise,blend)))


def choose_blend(approach,anchor_length,ramp,rise,station_step):
    # A fixed structural buffer, not an unconstrained best-fit polynomial.
    # Select a real authored station before the anchorage body's outer face.
    available=approach-anchor_length/2-ANCHOR_MARGIN
    max_index=math.floor(available/station_step)
    min_index=math.ceil(MIN_BLEND/station_step)
    need(max_index>=min_index,"no protected approach blend span")
    for i in range(max_index,min_index-1,-1):
        blend=i*station_step
        bound=grade_bound(ramp,approach,rise,blend)
        # Monotone in the inward direction; no new artificial trough/hump.
        if bound["absoluteMaximum"]<=GRADE_LIMIT+EPS and bound["minimum"]>=-EPS:
            return blend,bound
    raise ValueError("held-no-monotone-grade-bounded-approach-before-anchorage")


def candidate_y(length,first,last,deck,ends,s):
    return (base_y(length,first,last,deck,s)+
            delta_at(s,ends["start"]["endpointRise"],ends["start"]["blendMeters"])+
            delta_at(length-s,ends["end"]["endpointRise"],ends["end"]["blendMeters"]))


def screen_ground(survey,landing,fit):
    """Compare exact candidate surface, not a fabricated road or a filler.
    Track missing terrain, below-ground and transverse discrepancies.
    No DEM-based cut/fill or street admission follows from this diagnostic.
    """
    summary=survey_report(survey,landing)
    rows=[]
    for r in summary["probeRows"]:
        if r["station"]<0:
            continue
        old=r["sourceDeckY"]
        measured=r["groundNAVD88"]
        new=None if old is None else old+delta_at(r["station"],fit["endpointRise"],fit["blendMeters"])
        rows.append(dict(station=r["station"],lateral=r["lateral"],groundNAVD88=measured,
                         before=old,conditionalAfter=new,
                         delta=None if measured is None or new is None else new-measured,
                         endpoint="endpoint" in r["roles"]))
    valid=[r for r in rows if r["delta"] is not None]
    need(len(valid)>0 and len(valid)<=4000,"ground screening census")
    endpoint=[r for r in valid if r["endpoint"]]
    need(len(endpoint)==5 and all(r["station"]==0 for r in endpoint),"endpoint ground census")
    center=next(r for r in endpoint if r["lateral"]==0)
    need(abs(center["delta"])<EPS,"conditional centerline does not fit survey")
    return dict(probes=len(rows),validProbes=len(valid),missingProbes=len(rows)-len(valid),
                centerResidualMeters=center["delta"],edgeResidualRangeMeters=[
                    min(r["delta"] for r in endpoint),max(r["delta"] for r in endpoint)],
                belowGroundMoreThan20cm=sum(r["delta"]<-.20 for r in valid),
                deckBottomBelowGround=sum(r["delta"]<2.2 for r in valid),
                extremeResidualRangeMeters=[min(r["delta"] for r in valid),max(r["delta"] for r in valid)],
                beyondSurveyBlendMeters=max(0.,fit["blendMeters"]-landing.inner),
                terrainStatus="raw-DEM-screen-only-cut-fill-not-authorized",probesDetail=rows)


def plan_fit(bridge_root,survey_root):
    plan_raw=pin_read(bridge_root,"bridge-repair-plan.json",BRIDGE_PINS)
    plan=parse_json(plan_raw)
    landings=load_landings(bridge_root)
    results=[]
    for p in plan["plan"]:
        name=p["id"];spec=p["candidate"];length=p["candidateLength"]
        a,b=p["newApproach"]
        need(a>0 and b>0 and a+b<length and spec["deckY"]>0,"source frame")
        n=max(12,math.ceil(length/5.))
        ds=length/n
        ramp=spec["deckY"]*.84
        ends={}
        for side,approach in (("start",a),("end",b)):
            key=name+"-"+side;landing=landings[key]
            survey=Survey(Path(survey_root)/key/"Elevation",landing)
            verify_retained_survey(survey,landing)
            endpoint=survey.height(*landing.world(0.,0.))
            need(endpoint is not None and math.isfinite(endpoint),"missing measured landing center")
            # Candidate hypothesis: use raw NAVD88 centreline as a terminal
            # coordinate, never identify it as an actual surveyed deck.
            blend,bound=choose_blend(approach,spec["anchorage"][0],ramp,endpoint,ds)
            fit=dict(landing=key,endpointRise=endpoint,blendMeters=blend,approachMeters=approach,
                     protectedAnchorBufferMeters=approach-blend,grade=bound,
                     sourceMosaicSHA256=survey.summary["mosaicSHA256"])
            fit["groundScreen"]=screen_ground(survey,landing,fit)
            ends[side]=fit
        need(ends["start"]["blendMeters"]+ends["end"]["blendMeters"]<length,"overlapping fits")
        # Preserve all source points beyond each finite fade.
        points=[]
        for i in range(n+1):
            s=length*i/n
            y0=base_y(length,a,b,spec["deckY"],s)
            y=candidate_y(length,a,b,spec["deckY"],ends,s)
            points.append([s,y0,y])
        maximum=max(abs(q[2]-r[2])/(q[0]-r[0]) for r,q in zip(points,points[1:]))
        suspended_grade=math.pi*(spec["deckY"]-ramp)/(length-a-b)
        analytic=max(suspended_grade,*(f["grade"]["absoluteMaximum"] for f in ends.values()))
        need(maximum<=GRADE_LIMIT+EPS and analytic<=GRADE_LIMIT+EPS,
             "candidate violates grade budget")
        need(abs(points[0][2]-ends["start"]["endpointRise"])<EPS and
             abs(points[-1][2]-ends["end"]["endpointRise"])<EPS,"terminal candidate")
        changed=sum(abs(y1-y0)>EPS for s,y0,y1 in points)
        unchanged=len(points)-changed
        need(unchanged>n//3 and changed>0,"source span preservation")
        # Explicit sample at both anchorage centres and both towers.
        fixed=[a,length-b,*[t*length for t in spec["towers"]]]
        need(all(candidate_y(length,a,b,spec["deckY"],ends,s)==base_y(length,a,b,spec["deckY"],s)
                 for s in fixed),"fixed structural vertical drift")
        results.append(dict(id=name,segments=n,stationStep=ds,length=length,width=spec["width"],
                            deckY=spec["deckY"],anchorStations=[a,length-b],
                            anchorBodyLength=spec["anchorage"][0],towerStations=fixed[2:],
                            terminalFits=ends,analyticMaxGrade=analytic,sampledMaxGrade=maximum,
                            changedStations=changed,unchangedStations=unchanged,stationHeights=points))
    need({r["id"] for r in results}=={"brooklyn","verrazzano"},"target fit census")
    return dict(schema=SCHEMA,admission="held-not-shipping",datumHypothesis=HYPOTHESIS,
                candidateSourceSHA256=CANDIDATE,bridgePlanSHA256=sha(plan_raw),
                bridgeEvidenceSHA256=BRIDGE_PINS["bridge-contact-evidence.json"],
                surveyArtifact=RETAINED_SURVEY_ARTIFACT,surveyPins=RETAINED_SURVEY_PINS,
                approachGradeLimit=GRADE_LIMIT,bridges=results,blockers=BLOCKERS)


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("bridge_root",type=Path)
    parser.add_argument("survey_root",type=Path)
    parser.add_argument("output",type=Path)
    a=parser.parse_args()
    plan=plan_fit(a.bridge_root,a.survey_root)
    out_json(a.output,plan)
    for b in plan["bridges"]:
        print("BRIDGE_SURVEY_FIT",b["id"],"grade",b["analyticMaxGrade"],"stations",b["changedStations"],
              "unchanged",b["unchangedStations"])
        for side,f in b["terminalFits"].items():
            print(side,"rise",f["endpointRise"],"blend",f["blendMeters"],
                  "screen", {k:v for k,v in f["groundScreen"].items() if k!="probesDetail"})


if __name__=="__main__":
    main()
