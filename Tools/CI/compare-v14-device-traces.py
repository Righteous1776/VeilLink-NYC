#!/usr/bin/env python3
"""PREPACK-B: compare exported physical-device trace reports, not estimates.

A matching route/settings ID is a tester declaration, not geographic proof.
Sampled peak footprint is not an unsampled instantaneous process peak.
"""
import argparse,json,math,statistics,sys
from pathlib import Path

def need(ok,msg):
    if not ok:raise ValueError(msg)
def number(x):
    return type(x) in (float,int) and math.isfinite(x) and x>=0
def percentile(hist,p):
    bins=hist["bins"];count=hist["count"]
    need(len(bins)==501 and all(type(n)==int and n>=0 for n in bins) and sum(bins)==count and count>=100,"histogram")
    rank=math.ceil(count*p);total=0
    for i,n in enumerate(bins):
        total+=n
        if total>=rank:return i/2
    raise ValueError("empty histogram")
def inspect(doc):
    need(doc["schema"]==1 and doc["candidateRuntime"] is True,"native candidate export required")
    d=doc["device"];need(d["model"]=="iPhone14,2","physical iPhone 13 Pro required")
    need(len(d["commit"])==40 and all(c in "0123456789abcdef" for c in d["commit"]),"exact commit")
    trace=doc["deviceTrace"];need(trace["schema"]==1 and not trace["recording"] and not trace["capacityReached"],"stopped complete trace")
    samples=trace["samples"];need(120<=len(samples)<=7200,"sample count")
    active=[s for s in samples if s["active"] and s["continuous"] and s["duration"]>0]
    need(len(active)>=100 and sum(s["duration"] for s in active)>=120,"at least 120s continuous gameplay")
    need(all(number(s.get("footprint")) and s["footprint"]>0 and number(s.get("metalAllocated")) and number(s.get("headroom")) for s in active),"missing measured memory")
    need(all(s.get("perf10") and s["perf10"].get("memoryLedger") and s["perf10"].get("tuning") for s in active),"missing resource ledger/tuning")
    need(all(number(s.get("completedFPS")) for s in active),"missing completed frame rate")
    for s in active:
        m=s["perf10"]["memoryLedger"]
        need(all(number(m.get(k)) for k in ["allocationReservedBytes","trackedGPUResidentBytes","trackedGPUInFlightBytes","trackedGPURetiredBytes"]),"ledger samples")
        need(m["trackedGPURetiredBytes"]<=m["trackedGPUInFlightBytes"] and m["allocationReservedBytes"]<=256*1024*1024,"ledger invariant")
    pres=trace["presentation"];need(pres and pres["observed"]>=100,"physical presentation evidence")
    pcts=lambda h:{str(p):percentile(h,p/100) for p in [50,95,99]}
    duration=sum(s["duration"] for s in active)
    mode={}
    for s in active:mode[s["mode"]]=mode.get(s["mode"],0)+s["duration"]
    tuning={}
    for s in active:
        t=s["perf10"]["tuning"];k=(t["profile"],t["requestedFPS"],t["renderScale"],t["shadowSize"])
        tuning[k]=tuning.get(k,0)+s["duration"]
    return dict(commit=d["commit"],device=d["model"],os=d["systemVersion"],physicalMemory=d["physicalMemory"],maxFPS=d["maximumFramesPerSecond"],
        seconds=duration,peakFootprint=max(s["footprint"] for s in active),peakMetal=max(s["metalAllocated"] for s in active),
        minHeadroom=min(s["headroom"] for s in active),peakReserved=max(s["perf10"]["memoryLedger"]["allocationReservedBytes"] for s in active),
        peakRetired=max(s["perf10"]["memoryLedger"]["trackedGPURetiredBytes"] for s in active),
        cpu=pcts(trace["cpu"]),gpu=pcts(trace["gpu"]),presentation=pcts(pres["intervals"]),
        meanCompletedFPS=sum(s["completedFPS"]*s["duration"] for s in active)/duration,
        pressureSeconds=sum(s["duration"] for s in active if s.get("pressure",0) not in (0,None)),
        thermalMax=max(s["thermal"] for s in active),lowPower=sorted({s["perf10"]["lowPowerMode"] for s in active}),
        travel=active[-1]["travelMeters"],modeFractions={k:v/duration for k,v in mode.items()},
        tuningFractions={"|".join(map(str,k)):v/duration for k,v in tuning.items()})
def compare(before,after,meta):
    need(meta["baseline"]["route"]==meta["candidate"]["route"] and meta["baseline"]["route"],"same declared route")
    need(meta["baseline"]["settings"]==meta["candidate"]["settings"] and meta["baseline"]["settings"],"same declared settings")
    a,b=inspect(before),inspect(after)
    need(a["commit"]!=b["commit"],"distinct source commits")
    for k in ["device","os","physicalMemory","maxFPS","lowPower"]:need(a[k]==b[k],"mismatched "+k)
    need(abs(b["seconds"]/a["seconds"]-1)<=.10,"duration mismatch")
    for key in set(a["modeFractions"])|set(b["modeFractions"]):
        need(abs(a["modeFractions"].get(key,0)-b["modeFractions"].get(key,0))<=.10,"mode mix mismatch")
    for key in set(a["travel"])|set(b["travel"]):
        x=a["travel"].get(key,0);y=b["travel"].get(key,0)
        need(number(x) and number(y) and abs(x-y)<=max(5,x*.10),"travel mismatch")
    # Require identical exercised quality/cadence settings, not merely a
    # faster trace obtained by silently dropping rendering resolution.
    for key in set(a["tuningFractions"])|set(b["tuningFractions"]):
        need(abs(a["tuningFractions"].get(key,0)-b["tuningFractions"].get(key,0))<=.05,"quality/cadence mix mismatch")
    reduction=1-b["peakFootprint"]/a["peakFootprint"]
    checks={"sampledPeakFootprintReduction15Percent":reduction>=.15,
      "cpuP95NoMaterialRegression":b["cpu"]["95"]<=a["cpu"]["95"]*1.05+.5,
      "gpuP95NoMaterialRegression":b["gpu"]["95"]<=a["gpu"]["95"]*1.05+.5,
      "presentationP95NoMaterialRegression":b["presentation"]["95"]<=a["presentation"]["95"]*1.05+.5,
      "completedFPSNoMaterialRegression":b["meanCompletedFPS"]>=a["meanCompletedFPS"]*.95,
      "pressureNotIncreased":b["pressureSeconds"]<=a["pressureSeconds"]+2.5,
      "thermalNotWorse":b["thermalMax"]<=a["thermalMax"]}
    return dict(schema=1,baseline=a,candidate=b,peakFootprintReduction=reduction,checks=checks,comparisonPass=all(checks.values()),
       releaseCertified=False,note="Comparison of measured samples only. Route/setting identity is declared. Visual regression, repeated transition leak and release checks remain independent.")
def main():
    p=argparse.ArgumentParser();p.add_argument("baseline",type=Path);p.add_argument("candidate",type=Path);p.add_argument("protocol",type=Path);p.add_argument("out",type=Path);a=p.parse_args()
    try:
        r=compare(*(json.loads(x.read_text()) for x in (a.baseline,a.candidate,a.protocol)))
    except (ValueError,KeyError,TypeError,ZeroDivisionError,IndexError) as e:
        r=dict(schema=1,comparisonPass=False,releaseCertified=False,error=str(e))
    a.out.parent.mkdir(parents=True,exist_ok=True);a.out.write_text(json.dumps(r,indent=2)+"\n")
    print("V14_DEVICE_COMPARISON",json.dumps({"pass":r["comparisonPass"],"error":r.get("error"),"reduction":r.get("peakFootprintReduction")}))
    return 0 if r["comparisonPass"] else 1
if __name__=="__main__":sys.exit(main())
