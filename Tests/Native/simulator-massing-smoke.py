#!/usr/bin/env python3
"""Actual simulator screenshot plus native GPU completion log. Not A15 proof."""
import json, re, subprocess, time, sys, plistlib
from pathlib import Path
from PIL import Image
require_static="--require-static" in sys.argv[1:]
out=Path("Build/V8Visual")
out.mkdir(parents=True,exist_ok=True)
def cmd(*args,check=True,timeout=180):
    return subprocess.run(args,check=check,timeout=timeout,text=True,stdout=subprocess.PIPE,stderr=subprocess.STDOUT).stdout
def sim(*args,**kw): return cmd("xcrun","simctl",*args,**kw)
devices=json.loads(sim("list","devices","available","-j"))["devices"]
choices=[d for runtime,ds in devices.items() if ".iOS-" in runtime for d in ds if d.get("isAvailable") and d["name"].startswith("iPhone")]
if not choices: raise RuntimeError("No available iPhone simulator")
dev=next((d for d in choices if d["state"]=="Booted"),choices[-1])
udid=dev["udid"]
bundle="com.zeostudio.VeilLinkNYC"
app=str(Path("Build/V8Simulator/VeilLinkNYC.app").resolve())
plist=plistlib.loads((Path(app)/"Info.plist").read_bytes())
print("Declared orientations:",plist.get("UISupportedInterfaceOrientations"),flush=True)
print("Simulator:",dev["name"],udid,flush=True)
try:
    if dev["state"]!="Booted": sim("boot",udid)
    sim("bootstatus",udid,"-b",timeout=300)
    sim("status_bar",udid,"override","--time","9:41","--dataNetwork","wifi","--wifiMode","active",check=False)
    sim("install",udid,app)
    sim("launch","--terminate-running-process",udid,bundle,"--nyc-v8-native-preview")
    evidence={}
    for attempt in range(8):
        time.sleep(5)
        path=out/f"frame-{attempt}.png"
        sim("io",udid,"screenshot",str(path))
        logs=sim("spawn",udid,"log","show","--last","15m","--style","compact","--predicate",
                 'subsystem == "com.zeostudio.VeilLinkNYC" AND category == "V8Native"',check=False)
        (out/"gpu-log.txt").write_text(logs)
        image=Image.open(path).convert("RGB")
        raw_width,raw_height=image.size
        layouts=re.findall(r"V8_LAYOUT width=(\d+) height=(\d+) orientation=(\d+)",logs)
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
        matches=re.findall(r"V8_MASSING_GPU_COMPLETED instances=(\d+)",logs)
        count=max(map(int,matches),default=0)
        static_count=max(map(int,re.findall(r"V8_STATIC_GPU_COMPLETED triangles=(\d+)",logs)),default=0)
        evidence={"device":dev["name"],"screenshot":path.name,"width":width,"height":height,
                  "raw_width":raw_width,"raw_height":raw_height,"layout_width":lw,"layout_height":lh,"interface_orientation":orientation,
                  "normalized_from_display_native":normalized,"actual_landscape":landscape,
                  "central_color_ratio":ratio,"gpu_completed_instances":count,
                  "gpu_completed_static_triangles":static_count,"require_static":require_static,
                  "pass":landscape and width>height and ratio>0.02 and count>100 and (not require_static or static_count>100),
                  "scope":"Simulator screenshot heuristic + native GPU completion, not fidelity or device certification"}
        (out/"result.json").write_text(json.dumps(evidence,indent=2))
        print(evidence,flush=True)
        if evidence["pass"]: break
    if not evidence.get("pass"): raise RuntimeError("Native geometry visual gate failed; inspect screenshot and log")
finally:
    sim("terminate",udid,bundle,check=False,timeout=30)
    sim("shutdown",udid,check=False,timeout=60)
