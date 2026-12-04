#!/usr/bin/env python3
"""Run the real V7 gate on Swift-generated *fixture* evidence."""
import json, pathlib, subprocess, sys
root=pathlib.Path(sys.argv[1])
m=json.loads((root/"fixture.json").read_text())
assert m["evidenceClass"]=="synthetic-fixture-with-real-native-io" and m["release_ready"] is False
args=[sys.executable,"Scripts/verify-v7-runtime.py",m["journal"],m["pixels"]]
for key in ("session","generation","epoch","viewport","width","height","backend"):
    args += ["--"+key,str(m[key])]
subprocess.run(args,check=True)
print("FIXTURE ONLY: native journal, persisted checkpoint and pixel artifact correlation passed; not simulator/device evidence")
