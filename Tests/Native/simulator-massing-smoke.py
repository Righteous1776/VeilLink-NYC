#!/usr/bin/env python3
"""Actual simulator screenshot plus native GPU completion log. Not A15 proof."""
import json, re, subprocess, time, sys, plistlib, os, hashlib
from pathlib import Path
from PIL import Image
require_static="--require-static" in sys.argv[1:]
require_runtime="--require-runtime" in sys.argv[1:]
out=Path("Build/V8Visual")
out.mkdir(parents=True,exist_ok=True)
def cmd(*args,check=True,timeout=180):
    return subprocess.run(args,check=check,timeout=timeout,text=True,stdout=subprocess.PIPE,stderr=subprocess.STDOUT).stdout
def sim(*args,**kw): return cmd("xcrun","simctl",*args,**kw)
def runtime_logs(udid):
    return sim("spawn",udid,"log","show","--last","15m","--style","compact","--predicate",
               'subsystem == "com.zeostudio.VeilLinkNYC" AND category == "V8Native"',check=False)
def sessions(logs):
    return re.findall(r"V8_RUNTIME_SESSION session=([A-Fa-f0-9-]+)",logs)
devices=json.loads(sim("list","devices","available","-j"))["devices"]
choices=[d for runtime,ds in devices.items() if ".iOS-" in runtime for d in ds if d.get("isAvailable") and d["name"].startswith("iPhone")]
if not choices: raise RuntimeError("No available iPhone simulator")
dev=next((d for d in choices if d["state"]=="Booted"),choices[-1])
udid=dev["udid"]
app=str(Path("Build/V8Simulator/VeilLinkNYC.app").resolve())
plist=plistlib.loads((Path(app)/"Info.plist").read_bytes())
bundle=plist["CFBundleIdentifier"]
commit=plist.get("NYCBuildCommit")
assert bundle=="com.zeostudio.VeilLinkNYC.nativeRC" and commit==os.environ["GITHUB_SHA"],"simulator is not same-commit NativeRC"
print("Declared orientations:",plist.get("UISupportedInterfaceOrientations"),flush=True)
print("Simulator:",dev["name"],udid,flush=True)
try:
    if dev["state"]!="Booted": sim("boot",udid)
    sim("bootstatus",udid,"-b",timeout=300)
    sim("status_bar",udid,"override","--time","9:41","--dataNetwork","wifi","--wifiMode","active",check=False)
    sim("install",udid,app)
    old_sessions=set(sessions(runtime_logs(udid))) if require_runtime else set()
    launch_args=["--nyc-v8-native-preview"]+(["--nyc-v8-gpu-test"] if require_runtime else [])
    sim("launch","--terminate-running-process",udid,bundle,*launch_args)
    evidence={}
    for attempt in range(16 if require_runtime else 8):
        time.sleep(5)
        path=out/f"frame-{attempt}.png"
        sim("io",udid,"screenshot",str(path))
        logs=runtime_logs(udid)
        (out/"gpu-log.txt").write_text(logs)
        image=Image.open(path).convert("RGB")
        raw_width,raw_height=image.size
        session=next((x for x in reversed(sessions(logs)) if x not in old_sessions),None)
        scoped=[line for line in logs.splitlines() if session and "session="+session in line]
        scoped_text="\n".join(scoped)
        layouts=re.findall(r"V8_LAYOUT session=[A-Fa-f0-9-]+ width=(\d+) height=(\d+) orientation=(\d+)",scoped_text)
        lw,lh,orientation=map(int,layouts[-1]) if layouts else (0,0,0)
        landscape=lw>lh and orientation in (3,4)
        # Normalize display-native portrait pixels only after independent
        # landscape UI evidence; always retain the unmodified screenshot.
        normalized=False
        if landscape and raw_width<raw_height:
            image=image.transpose(Image.Transpose.ROTATE_90 if orientation==3 else Image.Transpose.ROTATE_270)
            image.save(out/f"landscape-{attempt}.png")
            normalized=True
        width,height=image.size
        # Center region avoids the header, joystick, and status text. Detect
        # warm/masonry or cool glass pixels, rather than just non-black UI.
        crop=image.crop((int(width*.22),int(height*.20),int(width*.78),int(height*.77)))
        pixels=list(crop.getdata())
        colors=sum(1 for r,g,b in pixels if
                   (r>55 and r>g*1.15 and g>b*1.12) or
                   (b>55 and b>r*1.3 and g>r*1.15))
        ratio=colors/max(1,len(pixels))
        matches=re.findall(r"V8_MASSING_GPU_COMPLETED session=[A-Fa-f0-9-]+ instances=(\d+)",scoped_text)
        count=max(map(int,matches),default=0)
        static_count=max(map(int,re.findall(r"V8_STATIC_GPU_COMPLETED session=[A-Fa-f0-9-]+ triangles=(\d+)",scoped_text)),default=0)
        first=any(re.search(r"V8_RUNTIME_FIRST_FRAME .*massing=(\d+) static=(\d+)",line) and
                  all(int(v)>100 for v in re.search(r"massing=(\d+) static=(\d+)",line).groups()) for line in scoped)
        metrics=[m for line in scoped if "V8_FRAME_METRICS" in line for m in [re.search(r"candidates=(\d+) visible=(\d+)",line)] if m]
        counts_valid=all(0<=int(m[2])<=int(m[1]) for m in metrics)
        selftest=any("V8_RUNTIME_CULL_SELFTEST" in line and "pass=1" in line for line in scoped)
        failed=any("V8_RUNTIME_FAILURE" in line for line in scoped)
        runtime_ok=bool(session and first and len(metrics)>=5 and counts_valid and selftest and not failed)
        evidence={"device":dev["name"],"commit":commit,"bundleID":bundle,"configuration":"NativeRC","screenshot":path.name,"screenshotSHA256":hashlib.sha256(path.read_bytes()).hexdigest(),"width":width,"height":height,
                  "raw_width":raw_width,"raw_height":raw_height,"layout_width":lw,"layout_height":lh,"interface_orientation":orientation,
                  "normalized_from_display_native":normalized,"actual_landscape":landscape,
                  "central_color_ratio":ratio,"gpu_completed_instances":count,
                  "gpu_completed_static_triangles":static_count,"require_static":require_static,
                  "runtime_session":session,"same_command_first_frame":first,"metric_samples":len(metrics),
                  "gpu_counts_valid":counts_valid,"gpu_culling_selftest":selftest,"runtime_failure":failed,
                  "runtime_gate":runtime_ok,"require_runtime":require_runtime,
                  "pass":landscape and width>height and ratio>0.02 and count>100 and (not require_static or static_count>100) and (not require_runtime or runtime_ok),
                  "scope":"Simulator screenshot heuristic + native GPU completion, not fidelity or device certification"}
        (out/"result.json").write_text(json.dumps(evidence,indent=2))
        print(evidence,flush=True)
        if evidence["pass"]: break
    if not evidence.get("pass"): raise RuntimeError("Native geometry visual gate failed; inspect screenshot and log")
    if require_runtime:
        # Relaunch the same installed app with its persisted observer checkpoint.
        # A new session and a new first-frame event are required.
        previous_sessions=set(sessions(runtime_logs(udid)))
        sim("terminate",udid,bundle,check=False,timeout=30)
        sim("launch","--terminate-running-process",udid,bundle,*launch_args,"--nyc-v8-resume")
        restored={}
        for attempt in range(16):
            time.sleep(5)
            logs=runtime_logs(udid)
            (out/"resume-log.txt").write_text(logs)
            current=next((x for x in reversed(sessions(logs)) if x not in previous_sessions),None)
            scoped=[line for line in logs.splitlines() if current and "session="+current in line]
            restore=any("V8_RUNTIME_RESTORE" in line for line in scoped)
            first=any("V8_RUNTIME_FIRST_FRAME" in line for line in scoped)
            failure=any("V8_RUNTIME_FAILURE" in line for line in scoped)
            restored={"commit":commit,"bundleID":bundle,"session":current,"checkpoint_restored":restore,"new_first_frame":first,
                      "failure":failure,"pass":bool(current and restore and first and not failure)}
            (out/"resume-result.json").write_text(json.dumps(restored,indent=2))
            print("Resume:",restored,flush=True)
            if restored["pass"]: break
            if failure: break
        if not restored.get("pass"): raise RuntimeError("Native observer resume gate failed")
        sim("io",udid,"screenshot",str(out/"resume-frame.png"))
        restored["screenshotSHA256"]=hashlib.sha256((out/"resume-frame.png").read_bytes()).hexdigest()
        (out/"resume-result.json").write_text(json.dumps(restored,indent=2))
finally:
    sim("terminate",udid,bundle,check=False,timeout=30)
    sim("shutdown",udid,check=False,timeout=60)
