#!/usr/bin/env python3
"""Record only a successful Xcode UI test summary from this run."""
import hashlib,json,os,plistlib
from pathlib import Path
root=Path("Build/V10UIEvidence")
data=(root/"summary.json").read_bytes()
summary=json.loads(data)
assert summary["passedTests"]>=10 and summary["failedTests"]==0,summary
tests=(root/"tests.json").read_bytes()
def walk(node):
    if isinstance(node,dict):
        yield node
        for value in node.values(): yield from walk(value)
    elif isinstance(node,list):
        for value in node: yield from walk(value)
records=list(walk(json.loads(tests)))
required=["testHUDMapRoundTripAndModeRequest","testCandidateHUDMapRoundTripAndModeRequest","testCandidateSimulationDuringRenderAdmissionHold","testRuntimeOptInColdLaunchAndRollback","testCandidateMapBackgroundAndCheckpointRestart","testV14SettingsLanguageAndAudioControls","testV14WeatherSelectionReachesRenderedFrame","testCandidatePhotoAndExplorerAtlas","testV14AllAuthoredInteriorGPU","testCandidatePavilionEntryAndReturn"]
for name in required:
    assert any(name in str(n.get("nodeIdentifier","")) and n.get("result")=="Passed" for n in records),f"Missing passing test: {name}"
app=Path(os.environ.get("NYC_UI_DERIVED","Build/V10UITestDerived"))/"Build/Products/NativeRC-iphonesimulator/VeilLinkNYC.app"
info=plistlib.loads((app/"Info.plist").read_bytes())
assert info["CFBundleIdentifier"]=="com.zeostudio.VeilLinkNYC.nativeRC"
assert info["CFBundleShortVersionString"]=="0.14.0" and info["NYCReleaseCandidate"]=="V14-RC1"
assert info["NYCBuildCommit"]==os.environ["GITHUB_SHA"]
assert info["NYCRuntimeDefault"]=="legacy" and info["NYCRuntimeOptIn"] is True
result={"schema":1,"commit":info["NYCBuildCommit"],"candidate":info["NYCReleaseCandidate"],"configuration":"NativeRC","runtimeDefault":"legacy","runtimeOptIn":True,
        "passedTests":summary["passedTests"],"failedTests":summary["failedTests"],"summarySHA256":hashlib.sha256(data).hexdigest(),
        "testsSHA256":hashlib.sha256(tests).hexdigest(),"requiredPassedTests":required,
        "scope":"ten required simulator UI cases including authored interior GPU, lifecycle, settings and weather; not physical device certification"}
(root/"manifest.json").write_text(json.dumps(result,indent=2)+"\n")
print(result)
