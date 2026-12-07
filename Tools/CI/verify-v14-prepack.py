#!/usr/bin/env python3
"""Pre-package gate, requiring current source simulator evidence, never device certification."""
import argparse,hashlib,json,re,sys
from pathlib import Path
REQUIRED=set(["testHUDMapRoundTripAndModeRequest","testCandidateHUDMapRoundTripAndModeRequest","testCandidateSimulationDuringRenderAdmissionHold","testRuntimeOptInColdLaunchAndRollback","testCandidateMapBackgroundAndCheckpointRestart","testV14SettingsLanguageAndAudioControls","testV14WeatherSelectionReachesRenderedFrame","testCandidatePhotoAndExplorerAtlas","testV14AllAuthoredInteriorGPU","testCandidatePavilionEntryAndReturn"])
def require(ok,msg):
    if not ok:raise ValueError(msg)
def read(root,name):
    p=root/name
    require(p.is_file() and not p.is_symlink(),"missing "+name)
    require(p.stat().st_size<=64*1024*1024,"oversized evidence "+name)
    return json.loads(p.read_text())
def digest(root,name):
    require(isinstance(name,str) and Path(name).name==name,"invalid evidence path")
    p=root/name
    require(p.is_file() and not p.is_symlink(),"missing evidence "+name)
    with p.open("rb") as f:return hashlib.file_digest(f,"sha256").hexdigest()
def walk(x):
    if isinstance(x,dict):
        yield x
        for v in x.values():yield from walk(v)
    elif isinstance(x,list):
        for v in x:yield from walk(v)
def check(sha,visual,authored,ui,audit):
    require(re.fullmatch("[0-9a-f]{40}",sha),"invalid source SHA")
    initial=read(visual,"result.json");resume=read(visual,"resume-result.json")
    manifest=read(ui,"manifest.json");summary=read(ui,"summary.json");tests=read(ui,"tests.json")
    candidate=read(authored,"candidate-result.json")
    require(all(v.get("commit")==sha for v in (initial,resume,manifest,candidate)),"mixed source commits")
    require(initial["configuration"]==manifest["configuration"]=="NativeRC" and initial["candidate"]==resume["candidate"]==manifest["candidate"]=="V14-RC1","candidate identity")
    require(initial["bundleID"]==resume["bundleID"]=="com.zeostudio.VeilLinkNYC.nativeRC" and initial["version"]==resume["version"]=="0.14.0","app identity")
    require(manifest["runtimeDefault"]=="legacy" and manifest["runtimeOptIn"] is True,"runtime activation changed")
    require(all(initial[k] is True for k in ("pass","actual_landscape","runtime_gate","same_command_first_frame","gpu_culling_selftest","gpu_counts_valid","gpu_shadow_selftest","gpu_hdr_selftest","gpu_screen_selftest","vehicle_counts_valid")) and initial["runtime_failure"] is False,"street GPU regression")
    require(initial["metric_samples"]>=5 and initial["gpu_completed_street_triangles"]>100 and initial["gpu_completed_furniture_instances"]>0 and initial["gpu_completed_tree_instances"]>0,"missing rendered world")
    require(all(resume[k] is True for k in ("pass","checkpoint_restored","new_first_frame")) and resume["failure"] is False,"checkpoint resume")
    require(initial["runtime_session"] and resume["session"] and initial["runtime_session"]!=resume["session"],"no independent restart")
    require(digest(visual,initial["screenshot"])==initial["screenshotSHA256"] and digest(visual,"resume-frame.png")==resume["screenshotSHA256"],"visual hash")
    for file in ("facade-ab.json","liberty-ab.json"):
        ab=read(visual,file);require(ab["commit"]==sha and ab["pass"] is True,"A/B failure "+file)
        for cap in ab["captures"].values():require(digest(visual,cap["image"])==cap["sha256"],"A/B image hash")
        if file=="liberty-ab.json":require(ab["captures"]["legacy"]["geometry"]==ab["captures"]["native"]["geometry"] and ab["captures"]["legacy"]["session"]!=ab["captures"]["native"]["session"],"Liberty parity")
    require(candidate["pass"] is True and candidate["firstFrame"] is True and candidate["failure"] is False and candidate["session"] and candidate["frames"]>=3,"authored candidate GPU")
    observed=candidate["observed"]
    require(observed["synchronizedSignals"]>0 and observed["roadMaps"]==1 and observed["propReady"]==2 and observed["traffic"]>0,"authored street scope")
    require((authored/"candidate-frame.png").is_file() and (authored/"candidate-frame.png").stat().st_size>1000,"candidate screenshot missing")
    require(digest(ui,"summary.json")==manifest["summarySHA256"] and digest(ui,"tests.json")==manifest["testsSHA256"],"UI evidence hash")
    require(summary["passedTests"]>=len(REQUIRED) and summary["failedTests"]==0 and summary["passedTests"]==manifest["passedTests"] and manifest["failedTests"]==0,"UI summary")
    require(set(manifest["requiredPassedTests"])==REQUIRED,"incomplete UI contract")
    passed={str(r.get("nodeIdentifier","")).split("/")[-1].removesuffix("()") for r in walk(tests) if r.get("result")=="Passed"}
    require(REQUIRED<=passed,"missing exact UI cases: "+str(sorted(REQUIRED-passed)))
    repair=audit["timesSquare"]["targetedRepair"]
    require(repair["pass"] is True and repair["centerSamples"]>0 and repair["nonRoadCenterSamples"]==0,"road repair failed")
    return dict(schema=1,commit=sha,prepackAutomatedPass=True,physicalDevice="NOT TESTED",releaseAllowed=False,
        uiCases=sorted(REQUIRED),authoredFrames=candidate["frames"],candidateScreenshotSHA256=digest(authored,"candidate-frame.png"),
        evidenceSHA256={"initial":digest(visual,"result.json"),"resume":digest(visual,"resume-result.json"),"ui":digest(ui,"manifest.json"),"authored":digest(authored,"candidate-result.json")},
        scope="same-run, same-source simulator and world evidence; unsigned candidate packaging only with separate explicit Owner authorization; physical A15 and release certification remain open")
def main():
    p=argparse.ArgumentParser();p.add_argument("sha");p.add_argument("visual",type=Path);p.add_argument("authored",type=Path);p.add_argument("ui",type=Path);p.add_argument("world",type=Path);p.add_argument("report",type=Path);a=p.parse_args()
    try:r=check(a.sha,a.visual,a.authored,a.ui,json.loads(a.world.read_text()))
    except (ValueError,KeyError,TypeError,OSError,IndexError) as e:r=dict(schema=1,commit=a.sha,prepackAutomatedPass=False,releaseAllowed=False,error=str(e))
    a.report.parent.mkdir(parents=True,exist_ok=True);a.report.write_text(json.dumps(r,indent=2)+"\n")
    print("V14_PREPACK_GATE",json.dumps(r))
    return 0 if r["prepackAutomatedPass"] else 1
if __name__=="__main__":sys.exit(main())
