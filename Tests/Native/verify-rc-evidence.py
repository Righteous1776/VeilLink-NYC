#!/usr/bin/env python3
"""Automated RC artifact gate, not physical-device certification."""
import hashlib,json,os,plistlib,zipfile
from pathlib import Path
rc=Path("Build/V8RC");visual=Path("Build/V8Visual")
manifest=json.loads((rc/"build-manifest.json").read_text())
initial=json.loads((visual/"result.json").read_text())
resume=json.loads((visual/"resume-result.json").read_text())
sha=os.environ["GITHUB_SHA"]
assert manifest["commit"]==sha and initial["commit"]==sha and resume["commit"]==sha
assert initial["bundleID"]==resume["bundleID"]==manifest["bundleID"] and initial["configuration"]=="NativeRC"
assert manifest["architecture"]=="arm64" and manifest["platform"]=="iPhoneOS"
assert manifest["bundleID"]=="com.zeostudio.VeilLinkNYC.nativeRC" and manifest["version"]=="0.8.0"
ipa=rc/"NYC-V8-RC1-UNSIGNED.ipa"
def digest_stream(f):
    h=hashlib.sha256()
    for b in iter(lambda:f.read(1024*1024),b""):h.update(b)
    return h.hexdigest()
with ipa.open("rb") as f:assert digest_stream(f)==manifest["ipaSHA256"]
assert ipa.stat().st_size==manifest["ipaBytes"]
with zipfile.ZipFile(ipa) as z:
    names=set(z.namelist())
    plists=[n for n in names if n.startswith("Payload/") and n.count("/")==2 and n.endswith(".app/Info.plist")]
    assert len(plists)==1,"invalid Payload"
    prefix=plists[0].rsplit("/",1)[0]+"/"
    info=plistlib.loads(z.read(plists[0]))
    assert info["CFBundleIdentifier"]==manifest["bundleID"] and info["NYCBuildCommit"]==sha
    assert prefix+info["CFBundleExecutable"] in names
    assert any(n.startswith(prefix) and n.endswith(".metallib") for n in names)
    for a in manifest["nativeAssets"]:
        entry=prefix+"NativeWorld/"+a["name"]
        assert z.getinfo(entry).file_size==a["bytes"]
        with z.open(entry) as f:assert digest_stream(f)==a["sha256"]
    assert len(manifest["nativeAssets"])>=14
assert initial["pass"] and initial["actual_landscape"] and initial["runtime_gate"]
assert initial["same_command_first_frame"] and initial["gpu_culling_selftest"] and initial["metric_samples"]>=5
assert initial["gpu_completed_street_triangles"]>100 and initial["gpu_completed_furniture_instances"]>0 and initial["gpu_completed_tree_instances"]>0
assert initial["vehicle_counts_valid"]
assert initial["gpu_counts_valid"] and initial["gpu_shadow_selftest"] and initial["gpu_hdr_selftest"] and initial["gpu_screen_selftest"] and not initial["runtime_failure"]
assert resume["pass"] and resume["checkpoint_restored"] and resume["new_first_frame"] and not resume["failure"]
assert initial["runtime_session"] and resume["session"] and initial["runtime_session"]!=resume["session"]
with (visual/initial["screenshot"]).open("rb") as f:assert digest_stream(f)==initial["screenshotSHA256"]
with (visual/"resume-frame.png").open("rb") as f:assert digest_stream(f)==resume["screenshotSHA256"]
result={"schema":1,"commit":sha,"automatedGate":"PASS","ipaSHA256":manifest["ipaSHA256"],
        "ipaBytes":manifest["ipaBytes"],"simulator":initial["device"],
        "deviceBuildConfiguration":"NativeRC","simulatorBuildConfiguration":"NativeRC",
        "sameSourceCommit":True,"physicalDevice":"NOT TESTED","signing":"UNSIGNED",
        "scope":"source-matched simulator smoke and unsigned device package integrity; not release approval"}
(rc/"automated-acceptance.json").write_text(json.dumps(result,indent=2)+"\n")
print(json.dumps(result,indent=2))
