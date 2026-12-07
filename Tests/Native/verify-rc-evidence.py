#!/usr/bin/env python3
"""Automated RC artifact gate, not physical-device certification."""
import hashlib,json,os,plistlib,zipfile,struct,zlib
from pathlib import Path
rc=Path("Build/V8RC");visual=Path("Build/V8Visual")
manifest=json.loads((rc/"build-manifest.json").read_text())
initial=json.loads((visual/"result.json").read_text())
resume=json.loads((visual/"resume-result.json").read_text())
sha=os.environ["GITHUB_SHA"]
assert manifest["commit"]==sha and initial["commit"]==sha and resume["commit"]==sha
assert initial["bundleID"]==resume["bundleID"]==manifest["bundleID"] and initial["configuration"]=="NativeRC"
assert manifest["architecture"]=="arm64" and manifest["platform"]=="iPhoneOS"
assert manifest["runtimeDefault"]=="legacy" and manifest["runtimeOptIn"] is True
assert manifest["bundleID"]=="com.zeostudio.VeilLinkNYC.nativeRC" and manifest["version"]=="0.14.0" and manifest["candidate"]=="V14-RC1"
assert initial["version"]==resume["version"]==manifest["version"]
assert initial["candidate"]==resume["candidate"]==manifest["candidate"]
ipa=rc/"NYC-V14-RC1-UNSIGNED.ipa"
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
    assert info["NYCRuntimeDefault"]=="legacy" and info["NYCRuntimeOptIn"] is True
    assert info["CFBundleShortVersionString"]==manifest["version"] and info["NYCReleaseCandidate"]==manifest["candidate"]
    assert info["CFBundleDisplayName"]=="NYC V14 RC"
    assert prefix+info["CFBundleExecutable"] in names
    assert any(n.startswith(prefix) and n.endswith(".metallib") for n in names)
    # Verify exact recursive inventory, including all five authored packs.
    declared={a["name"] for a in manifest["nativeAssets"]}
    actual={n[len(prefix+"NativeWorld/"):] for n in names if n.startswith(prefix+"NativeWorld/") and not n.endswith("/")}
    assert len(declared)==len(manifest["nativeAssets"]) and actual==declared
    assert {"landmark-collision-manhattan.json","landmark-collision-outer.json","street-fixture-collision.json","wall-fixture-collision.json","wall-fixture-sites.json"}<=declared
    for required in ("audio/rain-loop.pcm","audio/bgm/synth-wave.m4a","audio/bgm/eat.m4a","audio/subway/r160-approach-and-stop.m4a","audio/subway/nyc-subway-field-recording.m4a","materials/road-patched/color.jpg","materials/sidewalk/color.jpg","PROVENANCE.json"):
        assert "V14StreetAudio/"+required in declared,required
    assert {"V14Infrastructure/INFRASTRUCTURE.json","V14Infrastructure/fire-hydrant.meshbin","V14Infrastructure/street_lamp_01.meshbin"}<=declared
    assert {"V14Environment/CATALOG.json","V14Environment/bollard/lod0/geometry.meshbin","V14Environment/coffee-bar-counter/lod0/MODEL.json"}<=declared
    assert sum(n.startswith("V14Environment/") and n.endswith("/MODEL.json") for n in declared)==38
    assert {"V14Motion/GAIT.json","V14Motion/GAIT.sha256","V14Motion/SOURCE-TERMS.txt","V14Motion/TURNS.json","V14Motion/TURNS.sha256"}<=declared
    for pack in ("V14SedanPilot","V14MobilityPilot","V14VehicleLOD2","V14TrafficLOD2","V14SUVLOD2"):
        assert any(n.startswith(pack+"/") and n.endswith(".meshbin") for n in declared),pack
    for a in manifest["nativeAssets"]:
        entry=prefix+"NativeWorld/"+a["name"]
        assert z.getinfo(entry).file_size==a["bytes"]
        with z.open(entry) as f:assert digest_stream(f)==a["sha256"]
    assert len(manifest["nativeAssets"])>=14
    assert prefix+"Assets.car" in names,"compiled app icon catalog missing"
    icon=info.get("CFBundleIcons",{}).get("CFBundlePrimaryIcon",{})
    assert icon.get("CFBundleIconName")=="AppIcon" or icon.get("CFBundleIconFiles")
    assets={a["name"] for a in manifest["nativeAssets"]}
    for stem in ("static","terrain","scenery"):
        assert {f"world-{stem}.materials.bin",f"world-{stem}.attributes.bin"}<=assets
    assert {"world-land-use.rgba","world-land-use.index.json"}<=assets
    # Decode the exact installed index bytes rather than weakening Liberty
    # geometry acceptance when the index uses the new container.
    name="world-terrain.index.json"
    payload=z.read(prefix+"NativeWorld/"+name)
    if payload.startswith(b"NYCBLK01"):
        report=json.loads((rc/"asset-compression.json").read_text())
        row=next(r for r in report["files"] if r["name"]==name)
        magic,n,block,count=struct.unpack_from("<8sQII",payload)
        assert magic==b"NYCBLK01" and 0<n<=32*1024*1024 and block==256*1024
        assert count==(n+block-1)//block and 24+16*count<=len(payload)
        assert row["packed"] and row["raw"]==n and row["stored"]==len(payload)
        cursor=24+16*count
        raw=bytearray()
        for i in range(count):
            offset,stored,plain=struct.unpack_from("<QII",payload,24+16*i)
            assert offset==cursor and plain==min(block,n-len(raw)) and 0<stored<=plain
            assert cursor+stored<=len(payload)
            b=payload[cursor:cursor+stored];cursor+=stored
            if stored!=plain:
                decoder=zlib.decompressobj(-15)
                b=decoder.decompress(b,plain+1)
                assert decoder.eof and not decoder.unused_data and not decoder.unconsumed_tail
            assert len(b)==plain
            raw.extend(b)
        assert cursor==len(payload) and len(raw)==n
        assert hashlib.sha256(raw).hexdigest()==row["sha256"]
        payload=raw
    terrain=json.loads(payload)
    hd=terrain["libertyEnhancement"]
    assert hd["enhanced"]["triangles"]>=hd["baseline"]["triangles"]*2
    assert hd["enhanced"]["triangles"]<=18000
assert initial["pass"] and initial["actual_landscape"] and initial["runtime_gate"]
assert initial["same_command_first_frame"] and initial["gpu_culling_selftest"] and initial["metric_samples"]>=5
assert initial["gpu_completed_street_triangles"]>100 and initial["gpu_completed_furniture_instances"]>0 and initial["gpu_completed_tree_instances"]>0
assert initial["vehicle_counts_valid"]
assert initial["gpu_counts_valid"] and initial["gpu_shadow_selftest"] and initial["gpu_hdr_selftest"] and initial["gpu_screen_selftest"] and not initial["runtime_failure"]
assert resume["pass"] and resume["checkpoint_restored"] and resume["new_first_frame"] and not resume["failure"]
assert initial["runtime_session"] and resume["session"] and initial["runtime_session"]!=resume["session"]
with (visual/initial["screenshot"]).open("rb") as f:assert digest_stream(f)==initial["screenshotSHA256"]
with (visual/"resume-frame.png").open("rb") as f:assert digest_stream(f)==resume["screenshotSHA256"]
ui_root=Path("Build/V10UIEvidence")
ui=json.loads((ui_root/"manifest.json").read_text())
summary_path=ui_root/"summary.json"
with summary_path.open("rb") as f:assert digest_stream(f)==ui["summarySHA256"]
summary=json.loads(summary_path.read_text())
assert ui["commit"]==sha and ui["candidate"]==manifest["candidate"] and ui["configuration"]=="NativeRC"
assert summary["passedTests"]>=10 and summary["failedTests"]==0
assert set(ui["requiredPassedTests"])=={"testHUDMapRoundTripAndModeRequest","testCandidateHUDMapRoundTripAndModeRequest","testCandidateSimulationDuringRenderAdmissionHold","testRuntimeOptInColdLaunchAndRollback","testCandidateMapBackgroundAndCheckpointRestart","testV14SettingsLanguageAndAudioControls","testV14WeatherSelectionReachesRenderedFrame","testCandidatePhotoAndExplorerAtlas","testV14AllAuthoredInteriorGPU","testCandidatePavilionEntryAndReturn"}
with (ui_root/"tests.json").open("rb") as f:assert digest_stream(f)==ui["testsSHA256"]
assert ui["runtimeDefault"]=="legacy" and ui["runtimeOptIn"] is True
assert ui["passedTests"]==summary["passedTests"] and ui["failedTests"]==summary["failedTests"]
facade=json.loads((visual/"facade-ab.json").read_text())
assert facade["commit"]==sha and facade["pass"]
liberty=json.loads((visual/"liberty-ab.json").read_text())
assert liberty["commit"]==sha and liberty["candidate"]==manifest["candidate"] and liberty["pass"]
assert liberty["captures"]["legacy"]["geometry"]==liberty["captures"]["native"]["geometry"]
assert liberty["captures"]["legacy"]["session"]!=liberty["captures"]["native"]["session"]
for cap in [*facade["captures"].values(),*liberty["captures"].values()]:
    with (visual/cap["image"]).open("rb") as f:assert digest_stream(f)==cap["sha256"]
result={"schema":3,"libertyComparison":"PASS","libertyGeometry":hd,"ownerAppIcon":"COMPILED","commit":sha,"candidate":manifest["candidate"],"version":manifest["version"],"automatedGate":"PASS",
        "simulatorUISmoke":"PASS","uiTestsPassed":ui["passedTests"],"uiSummarySHA256":ui["summarySHA256"],"facadeComparison":"PASS","ipaSHA256":manifest["ipaSHA256"],
        "ipaBytes":manifest["ipaBytes"],"simulator":initial["device"],
        "deviceBuildConfiguration":"NativeRC","simulatorBuildConfiguration":"NativeRC",
        "sameSourceCommit":True,"runtimeDefault":"legacy","runtimeOptIn":True,"physicalDevice":"NOT TESTED","signing":"UNSIGNED",
        "scope":"source-matched simulator visual and UI smoke, facade and Liberty native shader comparisons and unsigned device package integrity; not web parity or release approval"}
(rc/"automated-acceptance.json").write_text(json.dumps(result,indent=2)+"\n")
print(json.dumps(result,indent=2))
