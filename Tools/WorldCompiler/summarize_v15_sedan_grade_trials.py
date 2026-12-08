"""Summarize paired original/refined/grade-safe native game dynamics."""
import argparse
import csv
import json
import math
from pathlib import Path
from collections import defaultdict
import numpy as np
from v15_smooth_surface import stats
from v15_urban_sources import read_json
NAMES=("original","refined","gradeSafe")
METRICS=("verticalAccelerationRMS","verticalAccelerationPeak","heaveAccelerationRMS",
         "pitchAccelerationRMS","rollAccelerationRMS","heaveRMS","pitchRMS","rollRMS")

def summarize(fixture,rows):
    routes={r["id"]:r for r in fixture["routes"]}
    seen={}
    for r in rows:
        ident=int(r["id"]);name=r["variant"]
        if ident not in routes or name not in NAMES or (ident,name) in seen:raise ValueError("trial result identity")
        q={k:float(v) for k,v in r.items() if k not in ("id","variant")}
        if not all(math.isfinite(v) and v>=0 for v in q.values()):raise ValueError("invalid trial metric")
        if q["ticks"]!=routes[ident]["ticks"] or max(q["ready"],q["contacts"],q["blocked"],q["measured"])>q["ticks"]:raise ValueError("trial count")
        seen[(ident,name)]=q
    if len(seen)!=len(routes)*3:raise ValueError("trial coverage")
    accepted=[];held=[];invalid=defaultdict(int)
    for ident,r in routes.items():
        v=[seen[(ident,n)] for n in NAMES]
        reasons=[]
        for n,q in zip(NAMES,v):
            if q["ready"]!=q["ticks"] or q["blocked"]!=0 or q["contacts"]!=q["ticks"] or q["measured"]!=q["ticks"]-60:
                reasons.append(n+"-incomplete-contact");invalid[n]+=1
            if q["trajectoryDelta"]>1e-6 or not 12<=q["travel"]<=16:
                reasons.append(n+"-motion-mismatch")
        if reasons:held.append(dict(id=ident,reasons=reasons))
        else:accepted.append(ident)
    result=dict(schema="nyc-v15-sedan-grade-trials.v1",status="diagnostic-only",
                selectedRoutes=len(routes),pairedRoutes=len(accepted),heldRoutes=held,sourceHeldCells=fixture["heldCells"],
                invalidContacts=dict(invalid),metrics={},
                limitations=["virtual sedan on isolated road-only cells; not full gameplay or real-world driving",
                             "pitch/roll/heave are game spring outputs; no camera or device frame metrics",
                             "metrics compare identical positions and inputs only"])
    if accepted:
        for k in METRICS:
            result["metrics"][k]={n:stats([seen[(i,n)][k] for i in accepted]) for n in NAMES}
        result["maximumTrajectoryDelta"]=max(seen[(i,n)]["trajectoryDelta"] for i in accepted for n in NAMES)
        result["pairedMeasuredTicks"]=sum(int(seen[(i,"gradeSafe")]["measured"]) for i in accepted)
    return result

def main():
    p=argparse.ArgumentParser()
    for n in ("fixture","csv","output"):p.add_argument(n,type=Path)
    a=p.parse_args()
    with a.csv.open() as f:r=summarize(read_json(a.fixture),list(csv.DictReader(f)))
    a.output.write_text(json.dumps(r,separators=(",",":")))
    print(json.dumps({k:v for k,v in r.items() if k not in ("heldRoutes","sourceHeldCells")}))
    if not r["pairedRoutes"]:raise ValueError("no completed paired virtual trials")

if __name__=="__main__":main()
