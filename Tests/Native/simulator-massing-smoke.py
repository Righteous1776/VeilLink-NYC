#!/usr/bin/env python3
"""Actual simulator screenshot plus native GPU completion log. Not A15 proof."""
import json, re, subprocess, time, sys, plistlib, os, hashlib
from pathlib import Path
from PIL import Image, ImageChops, ImageStat
require_static="--require-static" in sys.argv[1:]
require_runtime="--require-runtime" in sys.argv[1:]
facade_ab="--facade-ab" in sys.argv[1:]
require_signals="--require-signals" in sys.argv[1:]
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
version=plist["CFBundleShortVersionString"]
candidate=plist["NYCReleaseCandidate"]
assert version=="0.14.0" and candidate=="V14-RC1","wrong candidate"
print("Declared orientations:",plist.get("UISupportedInterfaceOrientations"),flush=True)
print("Simulator:",dev["name"],udid,flush=True)
try:
    if dev["state"]!="Booted": sim("boot",udid)
    sim("bootstatus",udid,"-b",timeout=300)
    sim("status_bar",udid,"override","--time","9:41","--dataNetwork","wifi","--wifiMode","active",check=False)
    sim("install",udid,app)
    old_sessions=set(sessions(runtime_logs(udid))) if require_runtime else set()
    launch_args=["--nyc-v8-native-preview","--nyc-v12-legacy-runtime"]+(["--nyc-v8-gpu-test"] if require_runtime else [])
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
        street_counts=[int(m.group(1)) for line in scoped for m in [re.search(r"V9_STREET_COMPLETED .*triangles=(\d+)",line)] if m]
        street_count=max(street_counts,default=0)
        furniture_counts=[int(m.group(1)) for line in scoped for m in [re.search(r"V9_FURNITURE_COMPLETED .*instances=(\d+) triangles=(\d+)",line)] if m and int(m.group(2))>0]
        furniture_count=max(furniture_counts,default=0)
        synchronized_signals=max((int(v) for v in re.findall(r"V14_STREET_GPU_COMPLETED .*synchronizedSignals=(\d+)",scoped_text)),default=0)
        tree_counts=[int(m.group(1)) for line in scoped for m in [re.search(r"V9_TREES_COMPLETED .*instances=(\d+) triangles=(\d+)",line)] if m and int(m.group(2))>0]
        tree_count=max(tree_counts,default=0)
        vehicle_counts=[tuple(map(int,m.groups())) for line in scoped for m in [re.search(r"V9_VEHICLES_COMPLETED .*actors=(\d+) taxis=(\d+) brakes=(\d+)",line)] if m]
        vehicles=max((x[0] for x in vehicle_counts),default=0)
        taxis=max((x[1] for x in vehicle_counts),default=0)
        brakes=max((x[2] for x in vehicle_counts),default=0)
        vehicle_counts_valid=bool(vehicle_counts) and all(0<=t<=a and 0<=b<=a for a,t,b in vehicle_counts)
        screen_test=any("V9_SCREEN_SELFTEST" in line and "pass=1" in line for line in scoped)
        hdr_test=any("V9_HDR_SELFTEST" in line and "pass=1" in line for line in scoped)
        shadow_test=any("V9_SHADOW_SELFTEST" in line and "pass=1" in line for line in scoped)
        failed=any("V8_RUNTIME_FAILURE" in line for line in scoped)
        runtime_ok=bool(session and first and len(metrics)>=5 and counts_valid and selftest and shadow_test and hdr_test and screen_test and street_count>100 and furniture_count>0 and tree_count>0 and vehicle_counts_valid and not failed)
        evidence={"device":dev["name"],"commit":commit,"bundleID":bundle,"version":version,"candidate":candidate,"configuration":"NativeRC","screenshot":path.name,"screenshotSHA256":hashlib.sha256(path.read_bytes()).hexdigest(),"width":width,"height":height,
                  "raw_width":raw_width,"raw_height":raw_height,"layout_width":lw,"layout_height":lh,"interface_orientation":orientation,
                  "normalized_from_display_native":normalized,"actual_landscape":landscape,
                  "central_color_ratio":ratio,"gpu_completed_instances":count,
                  "gpu_completed_static_triangles":static_count,"require_static":require_static,
                  "runtime_session":session,"same_command_first_frame":first,"metric_samples":len(metrics),
                  "gpu_counts_valid":counts_valid,"gpu_culling_selftest":selftest,"gpu_shadow_selftest":shadow_test,"gpu_hdr_selftest":hdr_test,"gpu_screen_selftest":screen_test,"gpu_completed_street_triangles":street_count,"gpu_completed_furniture_instances":furniture_count,"gpu_completed_tree_instances":tree_count,"gpu_completed_vehicles":vehicles,"gpu_completed_taxis":taxis,"gpu_completed_brakes":brakes,"vehicle_counts_valid":vehicle_counts_valid,"runtime_failure":failed,
                  "runtime_gate":runtime_ok,"require_runtime":require_runtime,"synchronized_signals":synchronized_signals,"require_signals":require_signals,
                  "pass":landscape and width>height and ratio>0.02 and count>100 and (not require_static or static_count>100) and (not require_runtime or runtime_ok) and (not require_signals or synchronized_signals>0),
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
            restored={"commit":commit,"bundleID":bundle,"version":version,"candidate":candidate,"session":current,"checkpoint_restored":restore,"new_first_frame":first,
                      "failure":failure,"pass":bool(current and restore and first and not failure)}
            (out/"resume-result.json").write_text(json.dumps(restored,indent=2))
            print("Resume:",restored,flush=True)
            if restored["pass"]: break
            if failure: break
        if not restored.get("pass"):
            # Keep the strict gate, but collect process/OS evidence even if
            # the app died before its next session-scoped log message.
            try:
                sim("io",udid,"screenshot",str(out/"resume-failed-frame.png"),check=False,timeout=20)
                (out/"resume-processes.txt").write_text(sim("spawn",udid,"launchctl","list",check=False,timeout=20))
                (out/"resume-os-log.txt").write_text(sim("spawn",udid,"log","show","--last","5m","--style","compact","--predicate",
                    'process == "VeilLinkNYC" OR (eventMessage CONTAINS[c] "VeilLinkNYC" AND (process == "SpringBoard" OR process == "runningboardd" OR process == "ReportCrash" OR process == "launchd"))',
                    check=False,timeout=45))
                diag=Path.home()/"Library/Logs/DiagnosticReports"
                for report in sorted(diag.glob("VeilLinkNYC*"),key=lambda p:p.stat().st_mtime,reverse=True)[:3]:
                    if report.is_file() and time.time()-report.stat().st_mtime<600 and report.stat().st_size<=8*1024*1024:
                        (out/("resume-"+report.name)).write_bytes(report.read_bytes())
            except Exception as fault:
                print("Resume diagnostics collection failed:",repr(fault),flush=True)
            raise RuntimeError("Native observer resume gate failed")
        sim("io",udid,"screenshot",str(out/"resume-frame.png"))
        restored["screenshotSHA256"]=hashlib.sha256((out/"resume-frame.png").read_bytes()).hexdigest()
        (out/"resume-result.json").write_text(json.dumps(restored,indent=2))
    if facade_ab:
        # Same executable, same fresh origin and camera, no actor advancement.
        # Capture only after matching geometry counts and quiescent I/O.
        captures={}
        for legacy in (1,0):
            previous=set(sessions(runtime_logs(udid)))
            sim("terminate",udid,bundle,check=False,timeout=30)
            args=["--nyc-v8-native-preview","--nyc-v9-facade-comparison"]
            if legacy: args.append("--nyc-v8-legacy-facade")
            sim("launch","--terminate-running-process",udid,bundle,*args)
            key="v8" if legacy else "v9"
            for attempt in range(16):
                time.sleep(5)
                logs=runtime_logs(udid)
                (out/f"facade-{key}-log.txt").write_text(logs)
                session=next((x for x in reversed(sessions(logs)) if x not in previous),None)
                scoped="\n".join(l for l in logs.splitlines() if session and "session="+session in l)
                if "V8_RUNTIME_FAILURE" in scoped:raise RuntimeError(f"{key} facade capture failed")
                records=re.findall(r"V9_FACADE_CAPTURE session=[A-Fa-f0-9-]+ legacy=(\d+) x=([-\d.]+) z=([-\d.]+) yaw=([-\d.]+) mass=(\d+) static=(\d+) borough=(\d+) scenery=(\d+) terrain=(\d+) actors=(\d+) io=(\d+) pressure=(\d+)",scoped)
                layouts=re.findall(r"V8_LAYOUT session=[A-Fa-f0-9-]+ width=(\d+) height=(\d+) orientation=(\d+)",scoped)
                if len(records)<3 or not layouts or len(set(records[-3:]))!=1:continue
                row=records[-1]
                if int(row[0])!=legacy or any(abs(float(x))>1e-5 for x in row[1:4]) or int(row[4])<=100 or int(row[5])<=100 or any(int(x)!=0 for x in row[9:]):continue
                lw,lh,orientation=map(int,layouts[-1])
                if lw<=lh or orientation not in (3,4):continue
                raw=out/f"facade-{key}-raw.png"
                sim("io",udid,"screenshot",str(raw))
                image=Image.open(raw).convert("RGB")
                if image.width<image.height:image=image.transpose(Image.Transpose.ROTATE_90 if orientation==3 else Image.Transpose.ROTATE_270)
                path=out/f"facade-{key}.png";image.save(path)
                captures[key]={"session":session,"geometry":list(row[1:10]),"image":path.name,"sha256":hashlib.sha256(path.read_bytes()).hexdigest()}
                break
            if key not in captures:raise RuntimeError(f"{key} stable facade capture missing")
        assert captures["v8"]["geometry"]==captures["v9"]["geometry"],"geometry changed during facade comparison"
        old,new=[Image.open(out/captures[k]["image"]).convert("RGB") for k in ("v8","v9")]
        assert old.size==new.size
        box=(int(old.width*.26),int(old.height*.32),int(old.width*.74),int(old.height*.75))
        diff=ImageChops.difference(old.crop(box),new.crop(box))
        mean=sum(ImageStat.Stat(diff).mean)/3
        result={"commit":commit,"captures":captures,"centralMeanAbsoluteRGBDifference":mean,"pass":mean>0.25,
                "scope":"native V8/V9 shader A/B only; not original web renderer parity or perceptual score"}
        (out/"facade-ab.json").write_text(json.dumps(result,indent=2))
        print("Facade A/B:",result,flush=True)
        assert result["pass"],"facade modes produced indistinguishable central crop"

    # Deterministic same-commit landmark material A/B. Geometry is HD in
    # both passes; this compares native shader paths, NOT original web parity.
    landmark={}
    for legacy in (1,0):
        key="legacy" if legacy else "native"
        previous=set(sessions(runtime_logs(udid)))
        sim("terminate",udid,bundle,check=False,timeout=30)
        args=["--nyc-v8-native-preview","--nyc-v11-liberty-capture"]
        if legacy:args.append("--nyc-v8-legacy-facade")
        sim("launch","--terminate-running-process",udid,bundle,*args)
        for attempt in range(20):
            time.sleep(5)
            logs=runtime_logs(udid)
            (out/f"liberty-{key}-log.txt").write_text(logs)
            session=next((x for x in reversed(sessions(logs)) if x not in previous),None)
            scoped="\n".join(l for l in logs.splitlines() if session and "session="+session in l)
            if "V8_RUNTIME_FAILURE" in scoped:raise RuntimeError(f"Liberty {key} runtime failed")
            records=re.findall(r"V11_LIBERTY_CAPTURE session=[A-Fa-f0-9-]+ legacy=(\d+) x=([-\d.]+) z=([-\d.]+) yaw=([-\d.]+) terrain=(\d+) liberty=(\d+) io=(\d+) pressure=(\d+)",scoped)
            layouts=re.findall(r"V8_LAYOUT session=[A-Fa-f0-9-]+ width=(\d+) height=(\d+) orientation=(\d+)",scoped)
            if len(records)<3 or not layouts or len(set(records[-3:]))!=1:continue
            row=records[-1]
            if int(row[0])!=legacy or abs(float(row[1])+1236.689)>.01 or abs(float(row[2])-8843.564)>.01 or abs(float(row[3])-1.291)>.001 or int(row[5])<=1806 or any(int(x)!=0 for x in row[6:]):continue
            lw,lh,orientation=map(int,layouts[-1])
            if lw<=lh or orientation not in (3,4):continue
            raw=out/f"liberty-{key}-raw.png"
            sim("io",udid,"screenshot",str(raw))
            image=Image.open(raw).convert("RGB")
            if image.width<image.height:image=image.transpose(Image.Transpose.ROTATE_90 if orientation==3 else Image.Transpose.ROTATE_270)
            path=out/f"liberty-{key}.png";image.save(path)
            landmark[key]={"session":session,"geometry":list(row[1:6]),"image":path.name,"sha256":hashlib.sha256(path.read_bytes()).hexdigest()}
            break
        if key not in landmark:raise RuntimeError(f"Liberty {key} stable frame missing")
    assert landmark["legacy"]["geometry"]==landmark["native"]["geometry"],"Liberty camera or geometry changed"
    old,new=[Image.open(out/landmark[k]["image"]).convert("RGB") for k in ("legacy","native")]
    assert old.size==new.size
    box=(int(old.width*.36),int(old.height*.19),int(old.width*.64),int(old.height*.75))
    crop=new.crop(box)
    mean=sum(ImageStat.Stat(ImageChops.difference(old.crop(box),crop)).mean)/3
    contrast=sum(ImageStat.Stat(crop).stddev)/3
    result={"commit":commit,"candidate":candidate,"captures":landmark,"centralMeanAbsoluteRGBDifference":mean,"nativeContrast":contrast,"pass":mean>.25 and contrast>3,
            "scope":"same HD geometry and camera, native legacy/current shader comparison; not web pixel parity or device certification"}
    (out/"liberty-ab.json").write_text(json.dumps(result,indent=2))
    print("Liberty A/B:",result,flush=True)
    assert result["pass"],"Liberty visual smoke gate failed"

finally:
    sim("terminate",udid,bundle,check=False,timeout=30)
    sim("shutdown",udid,check=False,timeout=60)
