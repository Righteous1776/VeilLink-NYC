#!/usr/bin/env python3
"""Independent abstract fixtures for the road-only native ABI diagnostic."""
import argparse
from pathlib import Path
import struct
import subprocess
import tempfile
import unittest

BINARY = None


def cell(x, z, *, degenerate=False, bad_coordinate=False,
         nonfinite=False, shared_height=10):
    # Abstract two adjacent cells with a deliberately missing half-cell.
    # These fixtures are not NYC resource or traversal evidence.
    ox, oz = x*64, z*64
    a = (ox, 10.0, oz)
    b = (ox, 10.0, oz+64)
    c = (ox+32, 10.0, oz+64)
    d = (ox+32, 10.0, oz)
    if degenerate:
        c = b
    if bad_coordinate:
        a = (ox-1, 10.0, oz)
    if nonfinite:
        a = (ox, float("nan"), oz)
    first = struct.pack("<9f", *(a+b+c))
    second = struct.pack("<9f", *(a+c+d))
    # Shared synthetic component on the boundary of the adjacent cells.
    ground = struct.pack("<I5f", 42, 64, 32, 2, 2, 0)
    air = ground + struct.pack("<2f", shared_height, 20)
    return struct.pack("<iiIII", x, z, 2, 1, 1)+first+second+ground+air


def payload(*cells):
    return b"NYCRCD01"+struct.pack("<I", len(cells))+b"".join(cells)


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
        result = self.run_case(payload(cell(0,0),cell(1,0)),0,"PASS cells=2 triangles=4")
        self.assertIn("maxHeightDelta=0",result)
        self.assertIn("roadOnly=true defaultActivation=false",result)
        # Uncovered half-cells stay unknown, not flat filler.
        self.assertIn("missingProbes=256",result)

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
