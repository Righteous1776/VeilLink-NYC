#!/usr/bin/env python3
"""Validate actual native journal/export files produced by the iOS simulator."""
import json
import sys
from pathlib import Path

def rows(path):
    values = [json.loads(line) for line in path.read_text().splitlines() if line.strip()]
    assert values, f"empty journal: {path.name}"
    return values

def events(values):
    return {value.get("event") for value in values}

mode, filename = sys.argv[1:]
p = Path(filename)
if mode == "export":
    values = rows(p)
    assert values[0].get("schema") == "NYCBlackBox/1", "invalid export header"
    assert {"launch", "webview-attached", "self-test-trigger", "startup-failure", "export-requested"} <= events(values), "missing native fault/export evidence"
    assert any(v.get("event") == "startup-failure" and "NYC_BLACKBOX_SELF_TEST" in v.get("fields", {}).get("detail", "") for v in values)
    print("Native fault injection and exported JSONL verified:", len(values), "records")
elif mode == "relaunch":
    journals = [rows(x) for x in p.glob("session-*.jsonl")]
    assert any("self-test-trigger" in events(v) for v in journals), "prior failed session was not preserved"
    current = [v for v in journals if "self-test-trigger" not in events(v)]
    assert any({"launch", "webview-attached", "offline-bundle"} <= events(v) for v in current), "normal app did not reach offline load"
    assert any("document-start" in events(v) for v in current), "real WebView did not reach document-start"
    print("Relaunch preserved native failure and started actual offline WebView")
    for v in current:
        stages = [x.get("fields", {}).get("stage") for x in v if x.get("event") == "stage"]
        print("Observed native stages:", stages)
        if "scene-ready" in stages:
            print("SCENE_READY: yes (simulator only)")
        else:
            print("SCENE_READY: not observed; screenshot is not gameplay proof")
    assert any(any(x.get("event") == "stage" and x.get("fields", {}).get("stage") == "scene-ready" for x in v) and not any(x.get("event") == "startup-failure" for x in v) for v in current), "normal game never reached scene-ready"
    evidence = [json.loads(x["fields"]["detail"]) for v in current for x in v
                if x.get("event") == "first-frame-complete"]
    assert any(x.get("quality") == "original" and x.get("direct") is False and
               (x.get("backend") != "WebGL 2" or x.get("verifiedPixels") is True) for x in evidence), "no full-quality frame evidence; compatibility fallback is not acceptance"
    print("Full-quality first-frame evidence verified")
else:
    raise ValueError("unknown verification mode")
