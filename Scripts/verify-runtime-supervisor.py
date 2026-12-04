#!/usr/bin/env python3
"""Post-ready acceptance gate: real native liveness, not synthetic heartbeat text."""
import json,sys
from pathlib import Path
journals=[]
for path in Path(sys.argv[1]).glob("session-*.jsonl"):
    rows=[json.loads(line) for line in path.read_text().splitlines() if line.strip()]
    if not any(r.get("event")=="self-test-trigger" for r in rows):
        journals.append(rows)
def accepted(rows):
    starts=[r for r in rows if r.get("event")=="runtime-supervisor-start"]
    if not starts:return False
    start=starts[-1];generation=start["fields"]["generation"]
    tail=[r for r in rows if r["sequence"]>=start["sequence"]]
    if any(r["event"] in ("runtime-failure","startup-failure","runtime-watchdog-failure") for r in tail):return False
    beats=[r for r in tail if r["event"]=="runtime-heartbeat" and r["fields"]["generation"]==generation]
    full=[r for r in beats if r["fields"]["quality"]=="original" and r["fields"]["completionKind"]=="gpu-completed" and r["fields"]["phase"]=="running"]
    if len(full)<3:return False
    if full[-1]["elapsedMs"]-full[0]["elapsedMs"]<8000:return False
    if not all(b["fields"]["frames"]>a["fields"]["frames"] for a,b in zip(full,full[1:])):return False
    if not any(r["event"]=="runtime-checkpoint-saved" for r in tail):return False
    print("Runtime proof:",generation,"heartbeats",len(full),"completed frames",full[0]["fields"]["frames"],"->",full[-1]["fields"]["frames"])
    return True
assert any(accepted(rows) for rows in journals),"No verified sustained full-quality GPU progress and native checkpoint after scene-ready"
