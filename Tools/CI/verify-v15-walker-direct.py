#!/usr/bin/env python3
"""Independently validate original simulator HDR readbacks, not screenshots.

The Swift GPU regression still checks every original vertex and normal against
the existing CPU reference. This verifier replays the 30 raw HDR images and
checks their exact identities and metrics against the emitted evidence.
No synthetic or missing file can be substituted by the workflow.
"""
import argparse
import hashlib
import json
import math
import stat
import struct
import uuid
from pathlib import Path

SIDE = 256
EXTENT = SIDE * SIDE * 8
CLIPS = ("idle", "walk", "look", "wave", "blend")
LIGHTS = ("day", "night")
FNV_OFFSET = 14695981039346656037
FNV_PRIME = 1099511628211
U64_MASK = (1 << 64) - 1
TRIANGLES = {0: 27997, 1: 8999, 2: 1799}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def regular(path, maximum, exact=None):
    info = path.lstat()
    require(stat.S_ISREG(info.st_mode), f"not a regular file: {path.name}")
    require(0 < info.st_size <= maximum, f"file extent: {path.name}")
    if exact is not None:
        require(info.st_size == exact, f"exact extent: {path.name}")
    data = path.read_bytes()
    require(len(data) == info.st_size, f"read extent: {path.name}")
    return data


def document(path, maximum=2 * 1024 * 1024):
    return json.loads(regular(path, maximum))


def fnv(value, item):
    return ((value ^ item) * FNV_PRIME) & U64_MASK


def nonnegative(value):
    return type(value) in (int, float) and math.isfinite(value) and value >= 0


def replay(data):
    require(len(data) == EXTENT, "raw HDR extent")
    coverage = 0
    colors = set()
    min_x = min_y = SIDE
    max_x = max_y = -1
    total = peak = 0.0
    fingerprint = mask = FNV_OFFSET
    for i, (r, g, b, a) in enumerate(struct.iter_unpack("<4H", data)):
        require(all((v & 0x7c00) != 0x7c00 for v in (r, g, b, a)),
                "nonfinite HDR component")
        x, y, z, alpha = struct.unpack_from("<4e", data, i * 8)
        require(min(x, y, z, alpha) >= 0, "negative HDR component")
        occupied = alpha > 0
        mask = fnv(mask, int(occupied))
        if not occupied:
            continue
        require(abs(alpha - 1) < 0.002, "invalid occupied alpha")
        coverage += 1
        col, row = i % SIDE, i // SIDE
        min_x, min_y = min(min_x, col), min(min_y, row)
        max_x, max_y = max(max_x, col), max(max_y, row)
        color = (r << 32) | (g << 16) | b
        colors.add(color)
        fingerprint = fnv(fingerprint, color)
        luminance = x * 0.2126 + y * 0.7152 + z * 0.0722
        total += luminance
        peak = max(peak, luminance)
    require(64 <= coverage < SIDE * SIDE, "empty/full silhouette")
    require(len(colors) >= 8 and peak > 0 and math.isfinite(total), "uniform lighting")
    return {
        "width": SIDE, "height": SIDE, "coverage": coverage,
        "distinctColors": len(colors),
        "bounds": {"minX": min_x, "minY": min_y, "maxX": max_x, "maxY": max_y},
        "meanLuminance": total / coverage, "peakLuminance": peak,
        "fingerprint": fingerprint, "maskFingerprint": mask,
    }


def compare(expected, actual):
    require(set(expected) == set(actual), "pixel evidence fields")
    for key, value in actual.items():
        if key in ("meanLuminance", "peakLuminance"):
            require(nonnegative(expected[key]) and
                    math.isclose(expected[key], value, rel_tol=1e-12, abs_tol=1e-12),
                    f"replayed metric differs: {key}")
        else:
            require(expected[key] == value, f"replayed metric differs: {key}")


def check(root, token, pack):
    require(str(uuid.UUID(token)) == token, "nonce syntax")
    require(root.is_dir() and not root.is_symlink(), "evidence directory")
    require(not (root / "failure.txt").exists(), "application reported failure")
    report = document(root / "report.json")
    require(report["schema"] == 1 and report["token"] == token, "report identity")
    require(type(report["totalBytes"]) is int and 0 < report["totalBytes"] <= 128 * 1024 * 1024,
            "reported residency bound")
    source = document(pack / "WALKER.json")
    records = {row["lod"]: row for row in source["records"]}
    require(set(records) == set(TRIANGLES), "source LOD identity")
    probes = report["probes"]
    require(len(probes) == 3 and {p["lod"] for p in probes} == set(TRIANGLES),
            "three exact source vertex probes required")
    for probe in probes:
        lod = probe["lod"]
        require(probe["samples"] == len(CLIPS) and
                probe["vertices"] == len(CLIPS) * records[lod]["vertices"],
                "original vertex count")
        require(nonnegative(probe["maximumPositionError"]) and
                nonnegative(probe["maximumNormalError"]), "vertex comparison metric")
    expected = {(lod, clip, light) for lod in TRIANGLES for clip in CLIPS for light in LIGHTS}
    rows = report["rows"]
    require(len(rows) == len(expected), "exact visual sample count")
    seen = {}
    digests = {}
    for row in rows:
        key = row["lod"], row["clip"], row["lighting"]
        require(key in expected and key not in seen, "duplicate or unexpected visual sample")
        lod, clip, light = key
        name = f"lod{lod}-{clip}-{light}.rgba16f"
        require(row["rawFile"] == name, "raw file identity")
        require(row["triangles"] == TRIANGLES[lod] == records[lod]["indices"] // 3,
                "original triangle count")
        require(nonnegative(row["gpuMilliseconds"]), "GPU timing")
        data = regular(root / name, EXTENT, EXTENT)
        actual = replay(data)
        compare(row["pixels"], actual)
        seen[key] = actual
        digests[name] = hashlib.sha256(data).hexdigest()
    require(set(seen) == expected, "incomplete sample set")
    require({p.name for p in root.iterdir()} == set(digests) | {"report.json"},
            "unexpected evidence file")
    for lod in TRIANGLES:
        masks = set()
        for clip in CLIPS:
            day, night = seen[lod, clip, "day"], seen[lod, clip, "night"]
            for key in ("width", "height", "coverage", "bounds", "maskFingerprint"):
                require(day[key] == night[key], f"lighting changed silhouette: {lod}/{clip}/{key}")
            require(day["fingerprint"] != night["fingerprint"] and
                    day["meanLuminance"] > night["meanLuminance"] > 0,
                    "day/night lighting comparison")
            masks.add(day["maskFingerprint"])
        require(len(masks) >= 3, f"pose silhouettes unchanged at LOD {lod}")
    return {
        "schema": 1, "token": token, "rawFiles": len(digests),
        "rawBytes": len(digests) * EXTENT,
        "vertices": sum(p["vertices"] for p in probes),
        "triangles": sum(r["triangles"] for r in rows),
        "maximumPositionError": max(p["maximumPositionError"] for p in probes),
        "maximumNormalError": max(p["maximumNormalError"] for p in probes),
        "sha256": dict(sorted(digests.items())),
        "reportSHA256": hashlib.sha256(regular(root / "report.json", 2 * 1024 * 1024)).hexdigest(),
    }


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("root", type=Path)
    parser.add_argument("token")
    parser.add_argument("pack", type=Path)
    parser.add_argument("receipt", type=Path)
    args = parser.parse_args()
    result = check(args.root, args.token, args.pack)
    args.receipt.write_text(json.dumps(result, sort_keys=True, indent=2) + "\n")
    print("V15_WALKER_DIRECT_GPU_READBACK PASS",
          json.dumps({k: v for k, v in result.items() if k != "sha256"}, sort_keys=True))


if __name__ == "__main__":
    main()
