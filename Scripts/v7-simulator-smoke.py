#!/usr/bin/env python3
"""Governor-only simulator acceptance. Actual install/launch/readback; no fixture.
Never creates an IPA or touches a physical device. INT03 only; lifecycle and
fault/recovery tests must be separately executed before claiming INT04/05.
"""
import json,subprocess,sys,time,uuid,shutil
from pathlib import Path
from importlib.util import spec_from_file_location,module_from_spec
app=Path(sys.argv[1]).resolve()
out=Path("Build/Diagnostics/V7");out.mkdir(parents=True,exist_ok=True)
bundle="com.zeostudio.VeilLinkNYC"
def sim(*args,timeout=120):
    return subprocess.check_output(["xcrun","simctl",*map(str,args)],text=True,timeout=timeout).strip()
spec=spec_from_file_location("gate",Path("Scripts/verify-v7-runtime.py"))
gate=module_from_spec(spec);spec.loader.exec_module(gate)
runtime=next((r["identifier"] for r in json.loads(sim("list","-j","runtimes"))["runtimes"] if r.get("isAvailable") and r.get("name","").startswith("iOS 26")),None)
assert runtime,"iOS26 simulator unavailable"
device=sim("create","NYC-V7-acceptance","com.apple.CoreSimulator.SimDeviceType.iPhone-13-Pro",runtime)
source=None
def collect():
    if source and source.is_dir():
        for p in source.glob("v7-*.jsonl"):shutil.copy2(p,out/p.name)
        pixels=source/"pixels"
        if pixels.is_dir():shutil.copytree(pixels,out/"pixels",dirs_exist_ok=True)
    try:sim("io",device,"screenshot",out/"simulator.png",timeout=30)
    except Exception as exc:print("screenshot collection failed",exc)
try:
    sim("boot",device);sim("bootstatus",device,"-b",timeout=180)
    sim("install",device,app)
    data=Path(sim("get_app_container",device,bundle,"data"))
    root=data/"Library/Application Support/NYCV7Debug"
    sim("launch",device,bundle,"--nyc-v7-webgl2-integration")
    deadline=time.monotonic()+360;verdict=None
    while time.monotonic()<deadline:
        dirs=[]
        if root.is_dir():
            for p in root.iterdir():
                try:uuid.UUID(p.name)
                except ValueError:continue
                if p.is_dir():dirs.append(p)
        if dirs:
            assert len(dirs)==1,"unexpected preexisting session"
            source=dirs[0];journal=source/("v7-"+source.name+".jsonl")
            if journal.is_file():
                try:header,*rows=gate.read_jsonl(journal)
                except (OSError,ValueError):time.sleep(1);continue
                if any(r.get("code")=="fault" for r in rows):raise RuntimeError("native V7 fault before acceptance")
                live=[r for r in rows if r.get("code")=="heartbeat" and r.get("state")=="running"]
                transitions=[r for r in rows if r.get("code")=="transition" and r.get("state")=="running"]
                if live and transitions:
                    e=live[-1]["evidence"]
                    # Full logical drawable of iPhone 13 Pro in landscape,
                    # matching original renderer.setPixelRatio(1.0).
                    assert (e["width"],e["height"])==(844,390),"wrong full viewport"
                    verdict=gate.verify(journal,source/"pixels",source.name,0,0,e["viewportRevision"],844,390,"webgl2")
                    break
        time.sleep(1)
    assert verdict is not None,"V7 cold launch never supplied sustained original-quality running proof"
    collect()
    (out/"verdict.json").write_text(json.dumps({"verdict":"PASS","test":"INT03","proof":verdict,"scope":"iOS simulator only"},indent=2))
    print("INT03 actual iOS simulator proof PASS",verdict)
except Exception as exc:
    collect();(out/"verdict.json").write_text(json.dumps({"verdict":"FAIL","test":"INT03","reason":str(exc)},indent=2));raise
finally:
    for action in ("shutdown","delete"):
        try:sim(action,device,timeout=30)
        except Exception:pass
