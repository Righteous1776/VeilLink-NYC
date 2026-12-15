#!/usr/bin/env python3
"""Compare complete same-host offscreen readback for two immutable transports.

This is a diagnostic renderer, not a production HDR or frame-rate test.
All isolated layers and composited frames must match, including exact
triangle counts. Never admit a world or change a source asset here.
"""
import argparse
import json
from pathlib import Path
import re
import unittest

PATTERN = re.compile(
    r"V15_METAL_FRAME label=(single|shared|cross-sector) "
    r"layer=(0|1|2|all) sha256=([0-9a-f]{64}) triangles=([1-9][0-9]*)"
)
EXPECTED = {(label, layer) for label in ("single", "shared", "cross-sector")
            for layer in ("0", "1", "2", "all")}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def frames(log):
    result = {}
    for line in log.splitlines():
        if not line.startswith("V15_METAL_FRAME"):
            continue
        match = PATTERN.fullmatch(line)
        require(match is not None, "malformed frame receipt")
        label, layer, digest, triangles = match.groups()
        key = (label, layer)
        require(key not in result, "duplicate frame receipt")
        result[key] = dict(sha256=digest, triangles=int(triangles))
    require(set(result) == EXPECTED, "complete 12-frame census required")
    require("V15_METAL_CROSS_SECTOR PASS " in log and
            "nativeActivation=false" in log, "cross-sector scope")
    for label in ("single", "shared", "cross-sector"):
        require(sum(result[label, layer]["triangles"] for layer in ("0","1","2")) ==
                result[label, "all"]["triangles"], "composited triangle census")
    return result


def compare(old, new):
    previous, current = frames(old), frames(new)
    for key in sorted(EXPECTED):
        require(previous[key] == current[key], "pixel or triangle mismatch: "+"/".join(key))
    return dict(schema="nyc-v15-regional-metal-transport-parity.v1",
                frames=[dict(scene=k[0],layer=k[1],**current[k]) for k in sorted(EXPECTED)],
                frameCount=len(current), exactPixelSHA256=True,
                exactTriangleCounts=True, sameHostDiagnostic=True,
                productionHDRQualified=False, physicalDeviceQualified=False,
                defaultActivation=False, actualIPA=False, releaseAccepted=False)


class Regression(unittest.TestCase):
    @staticmethod
    def log():
        result=[]
        for label in ("single","shared","cross-sector"):
            for layer in ("0","1","2","all"):
                result.append(f"V15_METAL_FRAME label={label} layer={layer} "
                              f"sha256={'a'*64} triangles={30 if layer=='all' else 10}")
        result.append("V15_METAL_CROSS_SECTOR PASS keys=fixture nativeActivation=false")
        return "\n".join(result)

    def test_equal(self):
        report=compare(self.log(),self.log())
        self.assertEqual(report["frameCount"],12)
        self.assertTrue(report["exactPixelSHA256"])
        self.assertFalse(report["productionHDRQualified"])
        self.assertFalse(report["defaultActivation"])

    def test_pixel_mismatch(self):
        with self.assertRaisesRegex(ValueError,"pixel or triangle mismatch"):
            compare(self.log(),self.log().replace("a"*64,"b"*64,1))

    def test_missing_duplicate_and_bad_census(self):
        old=self.log()
        for bad in ("\n".join(old.splitlines()[1:]),old+"\n"+old.splitlines()[0],
                    old.replace("triangles=30","triangles=31",1),
                    old.replace("nativeActivation=false","nativeActivation=true")):
            with self.assertRaises(ValueError):
                compare(old,bad)


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("old",type=Path,nargs="?")
    p.add_argument("new",type=Path,nargs="?")
    p.add_argument("--output",type=Path)
    p.add_argument("--self-test",action="store_true")
    a=p.parse_args()
    if a.self_test:
        raise SystemExit(0 if unittest.TextTestRunner(verbosity=2).run(
            unittest.defaultTestLoader.loadTestsFromTestCase(Regression)).wasSuccessful() else 1)
    require(a.old is not None and a.new is not None and a.output is not None,"arguments")
    report=compare(a.old.read_text(),a.new.read_text())
    with a.output.open("x",encoding="utf-8") as f:
        json.dump(report,f,sort_keys=True,indent=2)
        f.write("\n")
    print(json.dumps(report,sort_keys=True))


if __name__=="__main__":
    main()
