#!/usr/bin/env python3
"""Analytic regression for the aperture audit; separate from real asset evidence."""
import importlib.util
import pathlib
import struct
import tempfile
import tarfile
import io
import zlib

HERE = pathlib.Path(__file__).resolve().parent
SPEC = importlib.util.spec_from_file_location("audit", HERE / "audit-v15-interior-apertures.py")
audit = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(audit)


def check(ok, message):
    if not ok:
        raise AssertionError(message)


def near(a, b):
    return abs(a - b) < 1e-7


def rejects(call, label):
    try:
        call()
    except ValueError:
        return
    raise AssertionError(label)


def panel(lo, hi, y0, y1, z):
    a, b, c, d = (lo, y0, z), (hi, y0, z), (hi, y1, z), (lo, y1, z)
    return [(a, b, c), (a, c, d)]


def floor_tile(half_width, y=0.0):
    a, b, c, d = (-half_width, y, -half_width), (half_width, y, -half_width), \
        (half_width, y, half_width), (-half_width, y, half_width)
    return [(a, b, c), (a, c, d)]


def compact(data):
    block = 262144
    chunks = []
    for offset in range(0, len(data), block):
        raw = data[offset:offset + block]
        c = zlib.compressobj(level=6, wbits=-15)
        payload = c.compress(raw) + c.flush()
        chunks.append((payload if len(payload) < len(raw) else raw, len(raw)))
    cursor = 24 + len(chunks) * 16
    header = struct.pack("<8sQII", b"NYCBLK01", len(data), block, len(chunks))
    table, payloads = [], []
    for stored, plain in chunks:
        table.append(struct.pack("<QII", cursor, len(stored), plain))
        payloads.append(stored)
        cursor += len(stored)
    return header + b"".join(table + payloads)


# A one-metre exact opening, bounded by two jambs and a lintel.
wall = panel(-1.2, -0.5, 0.0, 2.5, 0) + panel(0.5, 1.2, 0.0, 2.5, 0)
wall += panel(-0.5, 0.5, 2.1, 2.5, 0)
floor = floor_tile(1.2)
result = audit.measurement(wall, floor, 1.2, "candidate", (0.30, 1.8, 0.4))
check(result["locallySupportedCandidates"] == 1, "one qualified source-local center")
candidate = result["candidates"][0]
check(near(candidate["freeCenterWidth"], 0.4), "one metre minus full footprint")
check(near(candidate["centerX"], 0), "centered opening")
check(candidate["floor"]["complete"], "matching floor seam")
check(candidate["floor"]["samples"] == 54, "both sides of seam included")
check(result["productionAdmitted"] is False, "no production admission")

# The door leaf blocks the whole path even with perfectly good floor support.
closed = wall + panel(-0.5, 0.5, 0, 2.1, 0)
check(audit.measurement(closed, floor, 1.2, "candidate",
                        (0.3, 1.8, 0.4))["candidates"] == [], "closed leaf")
check(audit.measurement(wall, floor, 1.2, "candidate",
                        (0.3, 2.2, 0.4))["candidates"] == [], "lintel clearance")
check(audit.measurement(wall, floor, 1.2, "candidate",
                        (0.51, 1.8, 0.4))["candidates"] == [], "too wide")
check(audit.measurement(wall, [], 1.2, "candidate",
                        (0.3, 1.8, 0.4))["locallySupportedCandidates"] == 0,
      "absent floor cannot be inferred")
check(audit.measurement(wall, floor_tile(1.2, 0.2), 1.2, "candidate",
                        (0.3, 1.8, 0.4))["locallySupportedCandidates"] == 0,
      "wrong floor height")
# A small obstacle behind the plane remains a blocker when the swept body reaches it.
obstacle = panel(-0.5, 0.5, 0.1, 1.9, -0.65)
check(audit.measurement(wall + obstacle, floor, 1.2, "candidate",
                        (0.3, 1.8, 0.2))["locallySupportedCandidates"] == 1,
      "obstacle outside short swept extent")
check(audit.measurement(wall + obstacle, floor, 1.2, "candidate",
                        (0.3, 1.8, 0.4))["candidates"] == [], "obstacle within long extent")
# Triangle bounds alone would block the entire opening; exact clipping removes
# the upper out-of-band portion rather than reducing the original geometry.
tri = ((-1, 0, 0), (-1, 1, 0), (1, 4, 0))
clipped = audit.clip_band(tri, 0.06, 1.8, -0.3, 0.3)
check(clipped and max(p[0] for p in clipped) < 0, "exact band clipping")
check(all(0.06 - 1e-7 <= p[1] <= 1.8 + 1e-7 for p in clipped), "bounded polygon")
check(audit.clip_band(((0, 3, 0), (1, 3, 0), (1, 4, 0)),
                      0.06, 1.8, -0.3, 0.3) == [], "high surface excluded")
check(audit.clip_band(((0, 1, 2), (1, 1, 2), (1, 2, 2)),
                      0.06, 1.8, -0.3, 0.3) == [], "deep surface excluded")
check(audit.support_height(((0, 0, 0), (0, 1, 0), (0, 2, 0)), 0, 0) is None,
      "vertical wall not a floor")
check(near(audit.support_height(((0, 0, 0), (1, 1, 0), (0, 0, 1)), .25, .25), .25),
      "barycentric sloped support")
check(audit.support_height(((0, 0, 0), (1, 1, 0), (0, 0, 1)), 1, 1) is None,
      "outside support triangle")
check(audit.merge_intervals([(0, 1), (-2, -1), (1, 2), (-1, -0.5)]) ==
      [[-2, -0.5], [0, 2]], "stable overlap merge")
check(audit.complement([[-5, -1], [1, 5]], -2, 2) == [[-1, 1]], "clipped complement")
rejects(lambda: audit.merge_intervals([(1, 0)]), "reversed interval")

# Verify the actual block ABI rejects malformed logical extents and trailers.
data = bytes(range(256)) * 1700
packed = compact(data)
check(audit.decode_mesh(data, len(data)) == data, "unpacked original")
check(audit.decode_mesh(packed, len(data)) == data, "packed exact source")
rejects(lambda: audit.decode_mesh(packed + b"x", len(data)), "trailer")
rejects(lambda: audit.decode_mesh(packed[:-1], len(data)), "truncation")
rejects(lambda: audit.decode_mesh(packed, len(data) + 1), "wrong extent")
bad = bytearray(packed)
bad[24:32] = struct.pack("<Q", 0)
rejects(lambda: audit.decode_mesh(bytes(bad), len(data)), "wrong block offset")

# Artifact source reader does not unpack executable or follow links.
with tempfile.TemporaryDirectory() as root:
    archive = pathlib.Path(root) / "source.tar.gz"
    prefix = "VeilLinkNYC.app/NativeWorld/V14Environment/"
    with tarfile.open(archive, "w:gz") as tar:
        for model in audit.PINS:
            for name in ("MODEL.json", "geometry.meshbin"):
                info = tarfile.TarInfo(prefix + model + "/lod0/" + name)
                info.size = 1
                tar.addfile(info, io.BytesIO(b"x"))
        executable = tarfile.TarInfo("VeilLinkNYC.app/VeilLinkNYC")
        executable.size = 1
        tar.addfile(executable, io.BytesIO(b"z"))
    check(len(audit.read_source(archive)) == 12, "only pinned asset inventory")
    with tarfile.open(archive, "w:gz") as tar:
        info = tarfile.TarInfo(prefix + next(iter(audit.PINS)) + "/lod0/MODEL.json")
        info.type = tarfile.SYMTYPE
        info.linkname = "/tmp/untrusted"
        tar.addfile(info)
    rejects(lambda: audit.read_source(archive), "symlink not an asset")
    with tarfile.open(archive, "w:gz") as tar:
        info = tarfile.TarInfo("../outside")
        info.size = 1
        tar.addfile(info, io.BytesIO(b"x"))
    rejects(lambda: audit.read_source(archive), "traversal rejected")

print("V15_INTERIOR_APERTURE_ANALYTIC_REGRESSION PASS")


# The counterfactual report diagnoses a primitive; it never grants permission
# to remove it. A named door mesh still requires object/animation review.
parts = [
    {"firstTriangle": 0, "triangles": len(wall), "name": "fixed-wall", "material": 0},
    {"firstTriangle": len(wall), "triangles": 2, "name": "door-leaf", "material": 1},
]
breakdown = audit.blocker_breakdown(closed, parts, floor, 1.2)
check(breakdown["allSourceFreeCenters"] == 0, "all original geometry retained")
check(breakdown["primitiveDiagnostics"][1]["supportedCountWithoutPrimitive"] == 1,
      "diagnose the separate blocking primitive")
check(all(not p["movableDoorVerified"] for p in breakdown["primitiveDiagnostics"]),
      "primitive separation alone is not movable-object qualification")
check(not breakdown["productionAdmitted"], "no production admission")
print("V15_INTERIOR_PRIMITIVE_BLOCKER_REGRESSION PASS")
