#!/usr/bin/env python3
"""Read-only, same-run RC delivery. No signing, release creation or gate override."""
import argparse, hashlib, json, os, re, shutil, subprocess, sys, tempfile
from pathlib import Path

REQUIRED_JOBS={"cpp","ios-source-check","world-compiler","ios-build","ios-device-rc","ios-ui-smoke","ios-visual-smoke","rc-acceptance"}
REQUIRED_TESTS={"testHUDMapRoundTripAndModeRequest","testCandidateHUDMapRoundTripAndModeRequest","testCandidateSimulationDuringRenderAdmissionHold","testRuntimeOptInColdLaunchAndRollback","testCandidateMapBackgroundAndCheckpointRestart"}

def load(path):
    return json.loads(path.read_text())

def digest(path):
    h=hashlib.sha256()
    with path.open("rb") as f:
        for block in iter(lambda:f.read(1024*1024),b""):h.update(block)
    return h.hexdigest()

def verify_run(run,jobs,sha,run_id):
    assert re.fullmatch(r"[0-9a-f]{40}",sha)
    assert str(run["id"])==str(run_id) and run["head_sha"]==sha
    assert run["head_branch"]=="main" and run["status"]=="completed" and run["conclusion"]=="success"
    assert run["path"]==".github/workflows/v8-native-core.yml"
    assert run["head_repository"]["full_name"]==os.environ["GITHUB_REPOSITORY"]
    rows=jobs["jobs"]
    assert len(rows)==len(REQUIRED_JOBS) and {x["name"] for x in rows}==REQUIRED_JOBS
    assert all(x["head_sha"]==sha and str(x["run_id"])==str(run_id) and x["status"]=="completed" and x["conclusion"]=="success" for x in rows)

def check_reports(rc,ui,sha):
    m=load(rc/"build-manifest.json")
    a=load(rc/"automated-acceptance.json")
    arch=load(rc/"architecture-acceptance.json")
    u=load(ui/"manifest.json")
    assert all(x["commit"]==sha for x in [m,a,arch,u])
    assert all(x["candidate"]=="V12-RC1" for x in [m,a,u])
    assert m["version"]==a["version"]=="0.12.0"
    assert m["runtimeDefault"]==a["runtimeDefault"]==u["runtimeDefault"]=="legacy"
    assert m["runtimeOptIn"] is a["runtimeOptIn"] is u["runtimeOptIn"] is True
    assert a["automatedGate"]=="PASS" and a["sameSourceCommit"] is True
    assert a["physicalDevice"]=="NOT TESTED" and a["signing"]=="UNSIGNED"
    assert set(u["requiredPassedTests"])==REQUIRED_TESTS and u["passedTests"]>=5 and u["failedTests"]==0
    assert a["uiTestsPassed"]==u["passedTests"] and a["uiSummarySHA256"]==u["summarySHA256"]
    assert digest(ui/"summary.json")==u["summarySHA256"] and digest(ui/"tests.json")==u["testsSHA256"]
    assert arch["activationAllowed"] is arch["releaseAllowed"] is False
    assert len(arch["rows"])==103 and len({x["id"] for x in arch["rows"]})==103
    assert sum(arch["counts"].values())==103
    for status,count in arch["counts"].items():assert sum(x["status"]==status for x in arch["rows"])==count
    ipa=rc/"NYC-V12-RC1-UNSIGNED.ipa"
    assert ipa.stat().st_size==m["ipaBytes"]==a["ipaBytes"]
    assert digest(ipa)==m["ipaSHA256"]==a["ipaSHA256"]
    return m,a,arch

def self_test():
    sha="a"*40;rid=123
    old=os.environ.get("GITHUB_REPOSITORY")
    os.environ["GITHUB_REPOSITORY"]="example/nyc"
    run={"id":rid,"head_sha":sha,"head_branch":"main","status":"completed","conclusion":"success","path":".github/workflows/v8-native-core.yml","head_repository":{"full_name":"example/nyc"}}
    jobs={"jobs":[{"name":name,"head_sha":sha,"run_id":rid,"status":"completed","conclusion":"success"} for name in REQUIRED_JOBS]}
    verify_run(run,jobs,sha,rid)
    def rejects(fn):
        try:fn()
        except (AssertionError,KeyError):return
        raise AssertionError("invalid input accepted")
    rejects(lambda:verify_run(dict(run,head_sha="b"*40),jobs,sha,rid))
    rejects(lambda:verify_run(dict(run,conclusion="failure"),jobs,sha,rid))
    rejects(lambda:verify_run(run,{"jobs":jobs["jobs"][:-1]},sha,rid))
    rejects(lambda:verify_run(run,{"jobs":[dict(x,conclusion="failure") if i==0 else x for i,x in enumerate(jobs["jobs"])]},sha,rid))
    if old is None:os.environ.pop("GITHUB_REPOSITORY")
    else:os.environ["GITHUB_REPOSITORY"]=old
    print("RC delivery run identity, exact job set, failed/missing jobs and stale SHA rejection PASS")

def main():
    p=argparse.ArgumentParser()
    p.add_argument("--self-test",action="store_true")
    p.add_argument("--sha");p.add_argument("--run-id");p.add_argument("--check-run",action="store_true")
    args=p.parse_args()
    if args.self_test:self_test();return
    sha,run_id=args.sha,args.run_id
    assert sha and run_id and re.fullmatch(r"[0-9]+",run_id)
    verify_run(load(Path("Build/delivery-run.json")),load(Path("Build/delivery-jobs.json")),sha,run_id)
    if args.check_run:return
    assert os.environ["GITHUB_SHA"]==sha
    rc=Path("Build/V8RC");ui=Path("Build/V10UIEvidence")
    # Re-run exact production-source automated verifier on downloaded bytes.
    # It regenerates the report; compare to downloaded historical result.
    previous=load(rc/"automated-acceptance.json")
    subprocess.run([sys.executable,"Tests/Native/verify-rc-evidence.py"],check=True)
    assert load(rc/"automated-acceptance.json")==previous
    previous_arch=load(rc/"architecture-acceptance.json")
    subprocess.run([sys.executable,"Tests/Native/architecture-acceptance.py","--report",str(rc/"architecture-acceptance.json")],check=True)
    assert load(rc/"architecture-acceptance.json")==previous_arch
    m,a,arch=check_reports(rc,ui,sha)
    out=Path("Build/V12Delivery")
    assert not out.exists(),"clean delivery directory required"
    out.mkdir(parents=True)
    for name in ["NYC-V12-RC1-UNSIGNED.ipa","build-manifest.json","automated-acceptance.json","architecture-acceptance.json"]:
        shutil.copy2(rc/name,out/name)
    shutil.copytree(ui,out/"ui-evidence")
    shutil.copytree("Build/V8Visual",out/"visual-evidence")
    shutil.copy2("Build/delivery-run.json",out/"source-run.json")
    shutil.copy2("Build/delivery-jobs.json",out/"source-jobs.json")
    shutil.copy2("Docs/V12_PHASE09_DEVICE_QA.md",out/"DEVICE-QA.md")
    shutil.copy2("Tools/Release/analyze-v12-device.mjs",out/"analyze-v12-device.mjs")
    shutil.copy2("Config/NativeRC-SpatialAudio.entitlements",out/"requested-spatial-audio.entitlements")
    result={"schema":1,"commit":sha,"sourceRun":int(run_id),"candidate":"V12-RC1","version":"0.12.0","automatedTestCandidateReady":True,
        "physicalDevice":"NOT TESTED","signing":"UNSIGNED","runtimeDefault":"legacy","runtimeOptIn":True,
        "activationAllowed":False,"releaseAllowed":False,"ipaBytes":m["ipaBytes"],"ipaSHA256":m["ipaSHA256"],"matrixCounts":arch["counts"]}
    (out/"delivery.json").write_text(json.dumps(result,indent=2)+"\n")
    (out/"READ-ME.txt").write_text("VeilLink NYC V12-RC1 0.12.0 — UNSIGNED TEST CANDIDATE\nSource: "+sha+"\nCI run: "+run_id+"\nVerify SHA256SUMS before use. Requires authorized signing. Actual physical device, AirPods and full system acceptance not established. No default promotion or official release. See DEVICE-QA.md.\n")
    files=sorted(p for p in out.rglob("*") if p.is_file())
    (out/"SHA256SUMS").write_text("".join(digest(p)+"  "+p.relative_to(out).as_posix()+"\n" for p in files))
    print(json.dumps(result,indent=2))
if __name__=="__main__":main()
