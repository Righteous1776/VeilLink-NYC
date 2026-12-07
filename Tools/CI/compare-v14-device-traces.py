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
def transition_report(active):
    # An outdoor plateau is qualified only after ten seconds of continuous
    # outdoor residency; use a five-second tail, not immediate unload spikes.
    groups=[];prior=None
    for s in active:
        if prior is not None and (s["epoch"]!=prior["epoch"] or abs(s["elapsed"]-s["duration"]-prior["elapsed"])>=.001):
            return dict(passGate=False,reason="interrupted transition recording")
        prior=s
        d=s.get("sceneDomain")
        if d not in ("indoor","outdoor"):
            return dict(passGate=False,reason="missing published scene domain")
        if not groups or groups[-1][0]!=d:groups.append((d,[]))
        groups[-1][1].append(s)
    plateaus=[];cycles=0
    for i,(domain,rows) in enumerate(groups):
        duration=sum(s["duration"] for s in rows)
        if domain!="outdoor" or duration<15:continue
        tail=[];elapsed=0
        for s in reversed(rows):
            tail.append(s);elapsed+=s["duration"]
            if elapsed>=5:break
        if i>0:
            if i<2 or groups[i-1][0]!="indoor" or sum(s["duration"] for s in groups[i-1][1])<5 or not plateaus:continue
            cycles+=1
        plateaus.append(dict(footprint=statistics.median(s["footprint"] for s in tail),
            metal=statistics.median(s["metalAllocated"] for s in tail),
            retired=max(s["perf10"]["memoryLedger"]["trackedGPURetiredBytes"] for s in tail),
            reserved=max(s["perf10"]["memoryLedger"]["allocationReservedBytes"] for s in tail)))
    if cycles<3 or len(plateaus)<4:return dict(passGate=False,cycles=cycles,plateaus=plateaus,reason="three complete indoor/outdoor cycles required")
    first=plateaus[0]
    # Absolute tolerance guards measurement noise; a small relative margin
    # avoids misclassifying ordinary cache warmup as a leak.
    footprintLimit=first["footprint"]+max(16*1024*1024,first["footprint"]*.05)
    metalLimit=first["metal"]+max(8*1024*1024,first["metal"]*.05)
    checks=dict(footprintBounded=all(p["footprint"]<=footprintLimit for p in plateaus[1:]),
                metalBounded=all(p["metal"]<=metalLimit for p in plateaus[1:]),
                settledRetirement=all(p["retired"]<=8*1024*1024 and p["reserved"]<=8*1024*1024 for p in plateaus))
    return dict(passGate=all(checks.values()),cycles=cycles,plateaus=plateaus,checks=checks,
                note="Published domain plus sampled settled plateaus; not GPU visual proof or a guarantee against every leak.")
def inspect(doc):
    need(doc["schema"]==1 and doc["candidateRuntime"] is True,"native candidate export required")
    d=doc["device"];need(d["model"]=="iPhone14,2","physical iPhone 13 Pro required")
    need(len(d["commit"])==40 and all(c in "0123456789abcdef" for c in d["commit"]),"exact commit")
    trace=doc["deviceTrace"];need(trace["schema"]==1 and not trace["recording"] and not trace["capacityReached"],"stopped complete trace")
    samples=trace["samples"];need(120<=len(samples)<=7200,"sample count")
    # A forged/invalid duration or a stitched recording must not inflate
    # active time. Match the Swift sampler's timestamp/epoch contract.
    prior=None;active=[]
    for s in samples:
        need(number(s["elapsed"]) and number(s["duration"]) and type(s["epoch"])==int and s["epoch"]>=0,"sample time")
        need(type(s["active"])==bool and type(s["continuous"])==bool,"sample flags")
        if prior is None:need(s["duration"]==0 and not s["continuous"],"first sample")
        else:
            delta=s["elapsed"]-prior["elapsed"]
            need(delta>0 and abs(delta-s["duration"])<.001 and s["epoch"]>=prior["epoch"],"sample timeline")
            continuous=s["active"] and prior["active"] and s["epoch"]==prior["epoch"] and 0<delta<=2.5
            need(s["continuous"]==continuous,"continuity contract")
            if continuous:
                need(type(s["completed"])==int and s["completed"]>=prior["completed"] and type(s["submitted"])==int and s["submitted"]>=s["completed"],"frame counters")
                need(number(s.get("completedFPS")) and abs(s["completedFPS"]-(s["completed"]-prior["completed"])/delta)<.01,"completed FPS consistency")
                active.append(s)
        prior=s
    need(len(active)>=100 and sum(s["duration"] for s in active)>=120,"at least 120s continuous gameplay")
    need(sum(s["duration"] for s in active)>=.90*(samples[-1]["elapsed"]-samples[0]["elapsed"]),"insufficient continuous coverage")
    need(all(number(s.get("footprint")) and s["footprint"]>0 and number(s.get("metalAllocated")) and number(s.get("headroom")) for s in active),"missing measured memory")
    need(all(s.get("perf10") and s["perf10"].get("memoryLedger") and s["perf10"].get("tuning") for s in active),"missing resource ledger/tuning")
    need(all(number(s.get("completedFPS")) and type(s.get("thermal"))==int and 0<=s["thermal"]<=3 and type(s.get("pressure"))==int and 0<=s["pressure"]<=2 for s in active),"missing measured frame/thermal/pressure data")
    for s in active:
        m=s["perf10"]["memoryLedger"]
        need(all(number(m.get(k)) for k in ["allocationReservedBytes","trackedGPUResidentBytes","trackedGPUInFlightBytes","trackedGPURetiredBytes"]),"ledger samples")
        need(m["trackedGPURetiredBytes"]<=m["trackedGPUInFlightBytes"] and m["allocationReservedBytes"]<=256*1024*1024,"ledger invariant")
        t=s["perf10"]["tuning"]
        need(t["requestedFPS"] in (30,60) and t["renderScale"] in (70,85,100) and t["shadowSize"] in (1024,2048),"tuning domain")
    pres=trace["presentation"];need(pres and pres["observed"]>=100 and pres["intervals"]["count"]<=pres["observed"] and pres["intervals"]["count"]>=.8*pres["observed"],"physical presentation evidence")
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
        travel=active[-1]["travelMeters"],transitionEvidence=transition_report(active),modeFractions={k:v/duration for k,v in mode.items()},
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
    if meta.get("requireTransitionEvidence",False):checks["repeatedTransitionPlateaus"]=b["transitionEvidence"]["passGate"]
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
