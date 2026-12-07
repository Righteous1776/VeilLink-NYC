#!/usr/bin/env python3
"""A8 evidence inventory. Exact pack row IDs, no automatic release authorization.
A CI success is not a blanket PASS; each full row requires separately reviewed proof.
"""
import argparse, hashlib, json, os, re
from pathlib import Path
MATRIX_SHA="f4a357d01b0a865717a7aaa28e4a803f1294753101a21d9bbb034a2f41007122"
IDS=[f"QA-{i:03}" for i in range(1,70)]+[f"V12-{i:03}" for i in range(1,35)]
DEVICE={f"QA-{i:03}" for i in range(63,70)}|{"V12-025","V12-026","V12-032","V12-033","V12-034"}
def digest(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def inventory(sha,ui_root=None):
    assert re.fullmatch("[0-9a-f]{40}",sha),"exact commit required"
    rows={i:{"id":i,"status":"NOT_RUN","evidence":[],"reason":"full row not verified"} for i in IDS}
    for i in DEVICE:
        rows[i].update(status="BLOCKED",reason="requires physical device evidence and/or Owner approval")
    observations=[]
    if ui_root:
        root=Path(ui_root)
        m=json.loads((root/"manifest.json").read_text())
        assert m["commit"]==sha and m["configuration"]=="NativeRC"
        assert m["runtimeDefault"]=="legacy" and m["runtimeOptIn"] is True
        assert m["summarySHA256"]==digest(root/"summary.json")
        assert m["testsSHA256"]==digest(root/"tests.json")
        summary=json.loads((root/"summary.json").read_text())
        assert summary["passedTests"]>=10 and summary["failedTests"]==0
        required={"testHUDMapRoundTripAndModeRequest","testCandidateHUDMapRoundTripAndModeRequest","testCandidateSimulationDuringRenderAdmissionHold","testRuntimeOptInColdLaunchAndRollback","testCandidateMapBackgroundAndCheckpointRestart","testV14SettingsLanguageAndAudioControls","testV14WeatherSelectionReachesRenderedFrame","testCandidatePhotoAndExplorerAtlas","testV14AllAuthoredInteriorGPU","testCandidatePavilionEntryAndReturn"}
        assert required==set(m["requiredPassedTests"])
        def walk(node):
            if isinstance(node,dict):
                yield node
                for value in node.values():yield from walk(value)
            elif isinstance(node,list):
                for value in node:yield from walk(value)
        records=list(walk(json.loads((root/"tests.json").read_text())))
        for name in required:
            assert any(name in str(n.get("nodeIdentifier","")) and n.get("result")=="Passed" for n in records),name
        proof={"commit":sha,"artifact":"NYC-V14-UI-XCResult / NYC-V14-UI-Evidence","testsSHA256":m["testsSHA256"],"summarySHA256":m["summarySHA256"]}
        observations.append({"scope":"legacy/candidate HUD and deliberate no-new-admission probe","evidence":proof})
        for i in ["QA-009","QA-010","QA-055","QA-056","QA-059","V12-002","V12-029","V12-031"]:
            rows[i]["evidence"].append(proof)
            rows[i]["reason"]="partial same-SHA UI evidence; remaining full-row assertions not certified"
    return {"schema":1,"commit":sha,"configuration":"NativeRC","packMatrixSHA256":MATRIX_SHA,
            "observations":observations,"rows":list(rows.values()),"counts":{s:sum(r["status"]==s for r in rows.values()) for s in ["PASS","FAIL","NOT_RUN","BLOCKED"]},
            "activationAllowed":False,"releaseAllowed":False,
            "blockingGates":["G0 current asset parity audit","G1 all contract assertions","G2 full build evidence","G3 complete candidate/legacy parity + fault injection","G4 long-run/recovery","G5 signed A15 and AirPods","G6 Owner approval"]}
def self_test():
    x=inventory("a"*40)
    assert len(x["rows"])==103 and len(set(r["id"] for r in x["rows"]))==103
    assert x["counts"]=={"PASS":0,"FAIL":0,"NOT_RUN":91,"BLOCKED":12}
    assert not x["activationAllowed"] and not x["releaseAllowed"]
    try:inventory("bad")
    except AssertionError:pass
    else:raise AssertionError("invalid SHA accepted")
    print("A8 acceptance inventory: 103 exact IDs; no blanket pass; activation closed")
def main():
    parser=argparse.ArgumentParser()
    parser.add_argument("--self-test",action="store_true")
    parser.add_argument("--report",type=Path)
    parser.add_argument("--require-activation",action="store_true")
    args=parser.parse_args()
    if args.self_test:self_test()
    if args.report or args.require_activation:
        result=inventory(os.environ["GITHUB_SHA"],"Build/V10UIEvidence" if args.report else None)
        if args.report:
            args.report.parent.mkdir(parents=True,exist_ok=True)
            args.report.write_text(json.dumps(result,indent=2)+"\n")
            print(result["counts"])
        if args.require_activation:raise SystemExit("A8 activation BLOCKED: full matrix + signed physical evidence + Owner approval not established")
if __name__=="__main__":main()
