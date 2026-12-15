#!/usr/bin/env python3
"""Paired full-page host benchmark using identical real V2 inputs.

The two executables must be built with identical optimization flags.
Every invocation independently checks original page digests, forward and
reverse replay, and original whole-stream identity. Timing is evidence,
not a device frame-rate acceptance gate. Do not change the asset bytes.
"""
from __future__ import annotations

import argparse
import json
import math
from pathlib import Path
import re
import statistics
import subprocess
import unittest

SCHEMA = "nyc-v15-predictive-decoder-benchmark.v1"
PINS = {
    "nw": (1535, 532218216, 96606300, 73656378,
           "6b661cfa25694be1875b9c0193bed76e1ae21f342a7dd08244ce4ec80a8c447a"),
    "ne": (1381, 476860904, 93248087, 72453193,
           "d8e697378e6b7107ce358201cd401729ddaa6234cbcae3dfc9511035ab574c78"),
    "sw": (1591, 553206212, 102283274, 77867229,
           "163b24cce9b915f4c101cb7060ebc68278146a22289620798fb54d7b6aed037e"),
    "se": (1390, 474814612, 94789095, 73880459,
           "bba6650e7882479ff1e08bf2e132e1e6e5a6c060da1fe38e27cda0affa07a9eb"),
    "terrain": (2259, 357568872, 29056393, 19384320,
                "dc23b89dc45d58cc6ae80dc6760226eba1db1823c24a76016dc3d59a77355e95"),
}
FIELDS = {"sector", "fixture", "pages", "logical", "previous",
          "candidate", "reverse", "maxWorkspace", "oldReadSeconds",
          "newReadSeconds", "v2", "sha256", "defaultActivation"}
PREFIX = "V15_PREDICTIVE_NATIVE PASS "


def require(condition, message):
    if not condition:
        raise ValueError(message)


def parse(output, sector):
    rows = [s[len(PREFIX):] for s in output.splitlines() if s.startswith(PREFIX)]
    require(len(rows) == 1, "exactly one native complete replay receipt required")
    values = {}
    for item in rows[0].split():
        key, sep, value = item.partition("=")
        require(sep and key not in values, "malformed or repeated receipt field")
        values[key] = value
    require(set(values) == FIELDS, "native receipt fields")
    pages, logical, previous, candidate, digest = PINS[sector]
    require(values["sector"] == sector and values["fixture"] == "false" and
            values["v2"] == "true" and values["defaultActivation"] == "false" and
            values["sha256"] == digest, "receipt scope/source identity")
    for key, expected in (("pages", pages), ("reverse", pages), ("logical", logical),
                          ("previous", previous), ("candidate", candidate)):
        require(values[key] == str(expected), "source extent: " + key)
    workspace = int(values["maxWorkspace"])
    require(0 < workspace <= 32*1024*1024, "workspace model bound")
    times = {}
    for field in ("oldReadSeconds", "newReadSeconds"):
        value = float(values[field])
        require(math.isfinite(value) and value > 0, "invalid measured duration")
        times[field] = value
    return dict(pages=pages, logicalBytes=logical, previousBytes=previous,
                candidateBytes=candidate, logicalSHA256=digest,
                maxWorkspaceBytes=workspace, **times)


def run(executable, previous, predictive, sector):
    command = [str(executable), str(previous), str(predictive), sector]
    completed = subprocess.run(command, capture_output=True, text=True, timeout=180)
    if completed.stdout:
        print(completed.stdout, end="", flush=True)
    if completed.stderr:
        print(completed.stderr, end="", flush=True)
    completed.check_returncode()
    return parse(completed.stdout, sector)


def summarize(before, after, sector):
    require(len(before) == len(after) == 4, "four measured pairs required")
    pages, logical, previous, candidate, digest = PINS[sector]
    for item in before+after:
        require((item["pages"], item["logicalBytes"], item["previousBytes"],
                 item["candidateBytes"], item["logicalSHA256"]) ==
                (pages, logical, previous, candidate, digest), "paired identity")
    require(len({item["maxWorkspaceBytes"] for item in before+after}) == 1,
            "workspace model changed")
    ratio = [a["newReadSeconds"]/b["newReadSeconds"] for b, a in zip(before, after)]
    old = statistics.median(b["newReadSeconds"] for b in before)
    new = statistics.median(a["newReadSeconds"] for a in after)
    control_before = statistics.median(b["oldReadSeconds"] for b in before)
    control_after = statistics.median(a["oldReadSeconds"] for a in after)
    return dict(schema=SCHEMA, sector=sector, pages=pages,
                logicalSHA256=digest, logicalBytes=logical,
                candidateBytes=candidate,
                maxWorkspaceBytes=before[0]["maxWorkspaceBytes"],
                pairs=4, before=before, after=after,
                medianPreviousV2Seconds=old, medianCurrentV2Seconds=new,
                medianPairedRatio=statistics.median(ratio),
                medianPairedSavingFraction=1-statistics.median(ratio),
                medianV1ControlBeforeSeconds=control_before,
                medianV1ControlAfterSeconds=control_after,
                v1ControlRatio=control_after/control_before,
                allBytesVerified=True, hostTimingOnly=True,
                physicalDeviceQualified=False, defaultActivation=False,
                actualIPA=False, releaseAccepted=False)


def benchmark(before, after, previous, predictive, sector):
    # Warm both executables and their common filesystem inputs without
    # recording timing. Then alternate AB/BA on the same host. No parallel
    # child processes compete for CPU or disk within a measured pair.
    run(before, previous, predictive, sector)
    run(after, previous, predictive, sector)
    left, right = [], []
    for pair in range(4):
        if pair % 2 == 0:
            a = run(before, previous, predictive, sector)
            b = run(after, previous, predictive, sector)
        else:
            b = run(after, previous, predictive, sector)
            a = run(before, previous, predictive, sector)
        left.append(a)
        right.append(b)
    return summarize(left, right, sector)


class Fixtures(unittest.TestCase):
    def receipt(self):
        n, logical, old, new, digest = PINS["nw"]
        return (f"{PREFIX}sector=nw fixture=false pages={n} logical={logical} "
                f"previous={old} candidate={new} reverse={n} maxWorkspace=1369552 "
                f"oldReadSeconds=1.3 newReadSeconds=2.2 v2=true sha256={digest} "
                "defaultActivation=false")

    def test_receipt_identity_and_scope(self):
        row = self.receipt()
        report = parse(row, "nw")
        self.assertEqual(report["pages"],1535)
        for bad in (row+"\n"+row, row.replace("fixture=false","fixture=true"),
                    row.replace("reverse=1535","reverse=1534"),
                    row.replace("newReadSeconds=2.2","newReadSeconds=nan"),
                    row.replace("newReadSeconds=2.2","newReadSeconds=0"),
                    row.replace("defaultActivation=false","defaultActivation=true"),
                    row+" sector=nw"):
            with self.assertRaises(ValueError):
                parse(bad,"nw")
        with self.assertRaises(ValueError):
            parse(row,"ne")

    def test_paired_metrics_do_not_claim_device_pass(self):
        base = parse(self.receipt(),"nw")
        a = [dict(base,newReadSeconds=t) for t in (2.0,2.2,2.1,2.4)]
        b = [dict(base,newReadSeconds=t) for t in (1.5,1.6,1.5,1.8)]
        report = summarize(a,b,"nw")
        self.assertEqual(report["pairs"],4)
        self.assertGreater(report["medianPairedSavingFraction"],0)
        self.assertFalse(report["physicalDeviceQualified"])
        self.assertFalse(report["actualIPA"])
        self.assertFalse(report["defaultActivation"])
        with self.assertRaises(ValueError):
            summarize(a[:3],b,"nw")
        b[0]["maxWorkspaceBytes"]+=1
        with self.assertRaises(ValueError):
            summarize(a,b,"nw")


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("before",type=Path,nargs="?")
    parser.add_argument("after",type=Path,nargs="?")
    parser.add_argument("previous",type=Path,nargs="?")
    parser.add_argument("predictive",type=Path,nargs="?")
    parser.add_argument("sector",choices=sorted(PINS),nargs="?")
    parser.add_argument("--output",type=Path)
    parser.add_argument("--self-test",action="store_true")
    a=parser.parse_args()
    if a.self_test:
        suite=unittest.defaultTestLoader.loadTestsFromTestCase(Fixtures)
        raise SystemExit(0 if unittest.TextTestRunner(verbosity=2).run(suite).wasSuccessful() else 1)
    require(all(v is not None for v in (a.before,a.after,a.previous,a.predictive,a.sector,a.output)),
            "benchmark arguments")
    require(not a.output.exists(),"external fresh report required")
    result=benchmark(a.before,a.after,a.previous,a.predictive,a.sector)
    with a.output.open("x",encoding="utf-8") as stream:
        json.dump(result,stream,sort_keys=True,indent=2,allow_nan=False)
        stream.write("\n")
    print(json.dumps(result,sort_keys=True),flush=True)


if __name__=="__main__":
    main()
