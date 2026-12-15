#!/usr/bin/env python3
"""Independent abstract fixtures for the combined terrain/road native ABI diagnostic."""
import argparse
from pathlib import Path
import struct
import subprocess
import tempfile
import unittest

BINARY = None


def cell(x, z, *, degenerate=False, bad_coordinate=False,
         nonfinite=False, shared_height=10, road_height=10,
         base_height=9, base_width=32, road_width=32, road_offset=0):
    # Abstract half-open cells. Every layer preserves its exact authored
    # coverage; the reference must not invent the uncovered remainder.
    ox, oz = x*64, z*64

    def surface(y, offset, width, corrupt=False):
        a = (ox+offset, y, oz)
        b = (ox+offset, y, oz+64)
        c = (ox+offset+width, y, oz+64)
        d = (ox+offset+width, y, oz)
        if corrupt:
            if degenerate:
                c = b
            if bad_coordinate:
                a = (ox-1, y, oz)
            if nonfinite:
                a = (ox, float("nan"), oz)
        return struct.pack("<18f", *(a+b+c+a+c+d))

    terrain = surface(base_height, 0, base_width, True)
    road = surface(road_height, road_offset, road_width)
    ground = struct.pack("<I5f", 42, 64, 32, 2, 2, 0)
    air = ground + struct.pack("<2f", shared_height, 20)
    return struct.pack("<iiIIII", x, z, 2, 2, 1, 1)+terrain+road+ground+air


def payload(*cells):
    return b"NYCRCD02"+struct.pack("<I", len(cells))+b"".join(cells)


class NativeDiagnosticTests(unittest.TestCase):
    def run_case(self, data, expected, marker):
        with tempfile.TemporaryDirectory() as tmp:
            file = Path(tmp)/"input.bin"
            file.write_bytes(data)
            result = subprocess.run([str(BINARY), str(file)], capture_output=True,
                                    text=True, timeout=30, check=False)
        self.assertEqual(result.returncode, expected, result.stdout+result.stderr)
        self.assertIn(marker, result.stdout+result.stderr)
        if expected:
            self.assertNotIn("V15_REGIONAL_NATIVE_DIAGNOSTIC PASS",result.stdout)
        return result.stdout

    def test_actual_native_height_and_atomic_transfer(self):
        result = self.run_case(payload(cell(0,0),cell(1,0)),0,"PASS cells=2 terrainTriangles=4 roadTriangles=4 totalGroundTriangles=8")
        self.assertIn("maxHeightDelta=0",result)
        self.assertIn("terrainAndRoad=true padPrecedence=false defaultActivation=false",result)
        # Uncovered half-cells stay unknown, not flat filler.
        self.assertIn("missingProbes=256",result)

    def test_layer_overlap_and_partial_coverage(self):
        # Legacy highest-surface semantics are exercised in both orders;
        # neither case qualifies authored pad/road precedence.
        for base, road in ((9, 10), (12, 10), (10, 10)):
            with self.subTest(base=base, road=road):
                result = self.run_case(payload(
                    cell(0,0,base_height=base,road_height=road),
                    cell(1,0,base_height=base,road_height=road)),0,"PASS")
                self.assertIn("maxHeightDelta=0",result)
                self.assertIn("missingProbes=256",result)
                metrics = dict(word.split("=",1) for word in result.split() if "=" in word)
                overlap = int(metrics["overlapProbes"])
                self.assertGreater(overlap,0)
                self.assertEqual(int(metrics["terrainOnlyProbes"]),0)
                self.assertEqual(int(metrics["roadOnlyProbes"]),0)
                self.assertEqual(int(metrics["terrainHigherProbes"]),overlap if base>road else 0)
                self.assertEqual(int(metrics["roadHigherProbes"]),overlap if road>base else 0)
                self.assertEqual(int(metrics["coincidentProbes"]),overlap if base==road else 0)
                self.assertAlmostEqual(float(metrics["maxLayerSeparation"]),abs(base-road))
        result = self.run_case(payload(
            cell(0,0,base_width=32,road_offset=32),
            cell(1,0,base_width=32,road_offset=32)),0,"PASS")
        self.assertIn("missingProbes=0",result)
        metrics = dict(word.split("=",1) for word in result.split() if "=" in word)
        self.assertGreater(int(metrics["terrainOnlyProbes"]),0)
        self.assertGreater(int(metrics["roadOnlyProbes"]),0)
        self.assertEqual(int(metrics["overlapProbes"]),0)

    def test_layer_header_bounds(self):
        good=payload(cell(0,0),cell(1,0))
        for offset, value in ((20,0),(24,0),(20,131072),(24,0xffffffff)):
            with self.subTest(offset=offset,value=value):
                bad=bytearray(good)
                struct.pack_into("<I",bad,offset,value)
                self.run_case(bad,1,"native terrain/road cell bounds")
        self.run_case(b"NYCRCD01"+good[8:],1,"input ABI")

    def test_bad_geometry_is_hold_not_success(self):
        self.run_case(payload(cell(0,0,degenerate=True),cell(1,0)),2,"HOLD")

    def test_bad_coordinates_and_nonfinite(self):
        self.run_case(payload(cell(0,0,bad_coordinate=True),cell(1,0)),1,"coordinate bounds")
        self.run_case(payload(cell(0,0,nonfinite=True),cell(1,0)),1,"finite word")

    def test_component_identity_conflict(self):
        self.run_case(payload(cell(0,0),cell(1,0,shared_height=11)),1,"component identity")

    def test_bad_cell_identity(self):
        self.run_case(payload(cell(0,0),cell(0,0)),1,"cell identity")
        self.run_case(payload(cell(0,0),cell(2,0)),1,"cardinal cells")
        self.run_case(payload(cell(0,0)),1,"two-cell diagnostic")

    def test_malformed_binary(self):
        good=payload(cell(0,0),cell(1,0))
        for bad in (b"bad",b"12345678"+good[8:],good[:-1],good+b"x"):
            with self.subTest(size=len(bad)):
                self.run_case(bad,1,"FAIL")


if __name__=="__main__":
    p=argparse.ArgumentParser()
    p.add_argument("binary",type=Path)
    args=p.parse_args()
    BINARY=args.binary.resolve()
    unittest.main(argv=[__file__],verbosity=2)
