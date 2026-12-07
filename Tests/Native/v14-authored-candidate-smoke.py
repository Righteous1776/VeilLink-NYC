#!/usr/bin/env python3
"""Full installed candidate, no legacy or GPU-test override. No IPA."""
import json,os,plistlib,re,subprocess,time
from pathlib import Path
out=Path("Build/V8Visual");out.mkdir(parents=True,exist_ok=True)
def sim(*args,check=True,timeout=180):
    return subprocess.run(["xcrun","simctl",*args],check=check,timeout=timeout,text=True,stdout=subprocess.PIPE,stderr=subprocess.STDOUT).stdout
app=Path("Build/V8Simulator/VeilLinkNYC.app").resolve()
plist=plistlib.loads((app/"Info.plist").read_bytes())
assert plist["NYCBuildCommit"]==os.environ["GITHUB_SHA"]
bundle=plist["CFBundleIdentifier"]
devices=json.loads(sim("list","devices","available","-j"))["devices"]
choices=[d for k,ds in devices.items() if ".iOS-" in k for d in ds if d.get("isAvailable") and d["name"].startswith("iPhone")]
assert choices
dev=next((d for d in choices if d["state"]=="Booted"),choices[-1]);udid=dev["udid"]
def logs():
    return sim("spawn",udid,"log","show","--last","15m","--style","compact","--predicate",'subsystem == "com.zeostudio.VeilLinkNYC" AND category == "V8Native"',check=False)
def sessions(s):return re.findall(r"V8_RUNTIME_SESSION session=([A-Fa-f0-9-]+)",s)
try:
    if dev["state"]!="Booted":sim("boot",udid)
    sim("bootstatus",udid,"-b",timeout=300)
    sim("uninstall",udid,bundle,check=False)
    sim("install",udid,str(app))
    old=set(sessions(logs()))
    sim("launch","--terminate-running-process",udid,bundle,"--nyc-v8-native-preview","--nyc-v12-simulation-candidate")
    fields=["synchronizedSignals","traffic","player","hydrants","lamps","propReady","roadMaps","sourceSignalHeads","escapeGuards","escapePlatforms","escapeFlights","escapeLadders","subwayEntrances","surfaceProps","standingProps"]
    evidence={}
    for i in range(24):
        time.sleep(5)
        text=logs();(out/"candidate-gpu.log").write_text(text)
        session=next((s for s in reversed(sessions(text)) if s not in old),None)
        scoped=[l for l in text.splitlines() if session and "session="+session in l]
        frames=[l for l in scoped if "V14_STREET_GPU_COMPLETED" in l]
        maxima={k:max((int(m.group(1)) for l in frames if (m:=re.search(r"\b"+k+r"=(\d+)",l))),default=0) for k in fields}
        first=any("V8_RUNTIME_FIRST_FRAME" in l for l in scoped)
        faults=[l for l in scoped if "V8_RUNTIME_FAILURE" in l or "V14_GPU_ADMISSION_REJECTED" in l]
        failure=any("V8_RUNTIME_FAILURE" in l for l in faults)
        evidence=dict(commit=plist["NYCBuildCommit"],session=session,frames=len(frames),firstFrame=first,failure=failure,observed=maxima,scope="candidate with full installed offline asset roots; unvisited props and vehicles remain unverified")
        evidence["pass"]=bool(session and first and not failure and len(frames)>=3 and maxima["synchronizedSignals"]>0 and maxima["roadMaps"]==1 and maxima["propReady"]==2 and maxima["traffic"]>0)
        evidence["faults"]=faults[-10:]
        evidence["startupBlocks"]=[l for l in scoped if "V14_STARTUP_BLOCKED" in l or "V14_BOOTSTRAP_PENDING" in l][-20:]
        (out/"candidate-result.json").write_text(json.dumps(evidence,indent=2))
        sim("io",udid,"screenshot",str(out/"candidate-frame.png"),check=False)
        if evidence["pass"] or failure:break
    if not evidence.get("pass"):
        for line in evidence.get("startupBlocks",[]):print("V14_STARTUP_DIAGNOSTIC",line,flush=True)
    print("V14_AUTHORED_CANDIDATE",json.dumps(evidence),flush=True)
    assert evidence.get("pass"),"full asset candidate did not prove admission and authored traffic/road draw"
finally:
    sim("terminate",udid,bundle,check=False,timeout=30);sim("shutdown",udid,check=False,timeout=60)
