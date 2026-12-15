#!/usr/bin/env python3
"""Measure original interior doorway geometry, without inventing openings.

Input: retained exact V14 simulator tar, whose enclosing Actions artifact
identity and archive digest are verified by CI. No old executable is extracted.
All results are asset-local diagnostic evidence, never production registration.
"""
import argparse
import hashlib
import json
import math
import pathlib
import struct
import tarfile
import zlib

HERE = pathlib.Path(__file__).resolve().parent
PINS = {
    "hotel-corridor-door-wall": ("82b4686228bd61ec2860e8f39ce715dd6738f98c2684d1626d2a651d6633822b", 4812),
    "hotel-corridor-wall": ("d5fb978b0d81ee5622b1f68bc0851a6c31c2c7e8def19047ff30a73bed48363b", 2058),
    "hotel-corridor-floor": ("1c55d0f2c27433124d5e5f51774f1d59f56271747598d2662a060466c7af9e72", 6),
    "empty-mall-shop-front": ("1a6b5918e19bf97e1ffa16bde3b7a100f243239eaa457ccf0e9cbc07dadc14c6", 1830),
    "empty-mall-wall": ("9edb27cb773d138a65153085724880e746d52e6985759a4e8e178681a8e5d80e", 348),
    "empty-mall-floor": ("b2a13a20404e7b4d46b1253b5147ae47b88cc3bac777fc21d1f3f895a69e754f", 210),
}
PAIRINGS = (
    ("hotel-corridor-door-wall", "hotel-corridor-floor", 1.2, "candidate"),
    ("hotel-corridor-wall", "hotel-corridor-floor", 1.2, "solid-control"),
    ("empty-mall-shop-front", "empty-mall-floor", 3.0, "candidate"),
    ("empty-mall-wall", "empty-mall-floor", 3.0, "solid-control"),
)
LIMIT = 4 * 1024 * 1024
EPS = 1e-8


def need(ok, message):
    if not ok:
        raise ValueError(message)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def read_source(archive):
    prefix = ("VeilLinkNYC.app", "NativeWorld", "V14Environment")
    wanted = {(model, name) for model in PINS
              for name in ("MODEL.json", "geometry.meshbin")}
    result = {}
    with tarfile.open(archive, "r:gz") as tar:
        for member in tar:
            path = pathlib.PurePosixPath(member.name)
            need(not path.is_absolute() and ".." not in path.parts, "archive path")
            parts = path.parts
            if len(parts) != 6 or parts[:3] != prefix or parts[4] != "lod0":
                continue
            key = parts[3], parts[5]
            if key not in wanted:
                continue
            need(member.isfile() and key not in result, "duplicate/non-file asset")
            need(0 < member.size <= LIMIT, "asset extent")
            with tar.extractfile(member) as stream:
                data = stream.read(LIMIT + 1)
            need(len(data) == member.size, "short asset read")
            result[key] = data
    need(set(result) == wanted, "exact six-model inventory")
    return result


def decode_mesh(data, extent):
    need(0 < extent <= LIMIT, "logical mesh extent")
    if len(data) == extent and not data.startswith(b"NYCBLK01"):
        return data
    need(len(data) >= 24, "packed mesh header")
    magic, size, block, count = struct.unpack_from("<8sQII", data)
    need(magic == b"NYCBLK01" and size == extent and block == 262144 and
         count == (size + block - 1) // block, "mesh block ABI")
    cursor = 24 + 16 * count
    need(cursor <= len(data), "mesh block table")
    chunks = []
    for index in range(count):
        offset, stored, plain = struct.unpack_from("<QII", data, 24 + index * 16)
        need(offset == cursor and plain == min(block, size - index * block) and
             0 < stored <= plain and cursor + stored <= len(data), "mesh block range")
        payload = data[cursor:cursor + stored]
        if stored == plain:
            decoded = payload
        else:
            decoder = zlib.decompressobj(-15)
            decoded = decoder.decompress(payload, plain + 1)
            need(decoder.eof and not decoder.unused_data and not decoder.unconsumed_tail,
                 "mesh compressed block")
        need(len(decoded) == plain, "mesh block size")
        chunks.append(decoded)
        cursor += stored
    need(cursor == len(data), "mesh trailing bytes")
    return b"".join(chunks)


def load_mesh(data, model, lock):
    manifest_bytes = data[model, "MODEL.json"]
    pin, count = PINS[model]
    need(sha(manifest_bytes) == pin, "runtime-pinned manifest " + model)
    manifest = json.loads(manifest_bytes)
    original = lock[model]
    source_sha = next(f["sha256"] for f in original["files"] if f["path"] == original["model"])
    need(manifest["id"] == model and manifest["lod"] == 0 and
         manifest["sourceSHA256"] == source_sha and manifest["license"] == original["license"],
         "source identity " + model)
    geometry = manifest["geometry"]
    need(geometry["path"] == "geometry.meshbin" and geometry["stride"] == 32 and
         geometry["vertices"] == count and count % 3 == 0 and
         geometry["bytes"] == count * 32 and geometry["triangles"] == count // 3,
         "mesh ABI " + model)
    raw = decode_mesh(data[model, "geometry.meshbin"], geometry["bytes"])
    need(sha(raw) == geometry["sha256"], "logical mesh digest " + model)
    vertices = []
    bounds = manifest["bounds"]
    for row in struct.iter_unpack("<8f", raw):
        need(all(math.isfinite(x) for x in row), "nonfinite vertex")
        need(all(bounds[0][i] - 1e-5 <= row[i] <= bounds[1][i] + 1e-5
                 for i in range(3)), "vertex bounds")
        vertices.append(row[:3])
    triangles = list(zip(vertices[::3], vertices[1::3], vertices[2::3]))
    cursor = 0
    parts = []
    for part in manifest["parts"]:
        start, length = part["firstVertex"], part["vertexCount"]
        need(start == cursor and length > 0 and length % 3 == 0 and
             start + length <= count, "primitive extent")
        material = part["material"]
        need(material is None or 0 <= material < len(manifest["materials"]),
             "primitive material")
        parts.append({"firstTriangle": start // 3, "triangles": length // 3,
                      "name": part.get("name"), "material": material})
        cursor += length
    need(cursor == count, "primitive coverage")
    return triangles, {"model": model, "manifestSHA256": pin,
                       "sourceSHA256": source_sha, "meshSHA256": sha(raw),
                       "triangles": len(triangles), "bounds": bounds, "parts": parts}


def clip_polygon(points, axis, limit, keep_above):
    """Clip a convex triangle/polygon against one axis-aligned half-space."""
    if not points:
        return []
    output = []
    prev = points[-1]
    def signed(p):
        return (p[axis] - limit) * (1 if keep_above else -1)
    prev_d = signed(prev)
    for cur in points:
        cur_d = signed(cur)
        if (prev_d >= 0) != (cur_d >= 0):
            t = prev_d / (prev_d - cur_d)
            output.append(tuple(a + (b - a) * t for a, b in zip(prev, cur)))
        if cur_d >= 0:
            output.append(cur)
        prev, prev_d = cur, cur_d
    return output


def clip_band(triangle, floor, height, depth_lo, depth_hi):
    """Keep original triangles inside the swept body-height/depth band."""
    result = list(triangle)
    for axis, limit, above in ((1, floor, True), (1, height, False),
                                (2, depth_lo, True), (2, depth_hi, False)):
        result = clip_polygon(result, axis, limit, above)
    return result


def merge_intervals(intervals):
    result = []
    for lo, hi in sorted(intervals):
        need(math.isfinite(lo) and math.isfinite(hi) and lo <= hi, "interval extent")
        if result and lo <= result[-1][1] + EPS:
            result[-1][1] = max(result[-1][1], hi)
        else:
            result.append([lo, hi])
    return result


def complement(intervals, lo, hi):
    need(lo < hi, "complement extent")
    result = []
    cursor = lo
    for start, end in intervals:
        if end <= lo or start >= hi:
            continue
        start, end = max(start, lo), min(end, hi)
        if start > cursor + EPS:
            result.append([cursor, start])
        cursor = max(cursor, end)
    if cursor < hi - EPS:
        result.append([cursor, hi])
    return result


def blocked_intervals(triangles, radius, height, depth_lo, depth_hi, floor=0.06):
    """Projection of actual clipped mesh surfaces, enlarged by body radius.

    Conservative square cross-section: it may reject a walkable aperture
    but never interprets glass, a door leaf or thin trim as absent geometry.
    No mesh triangles are removed, modified, or marked non-collidable.
    """
    intervals = []
    clipped = 0
    for tri in triangles:
        polygon = clip_band(tri, floor, height, depth_lo - radius, depth_hi + radius)
        if not polygon:
            continue
        clipped += 1
        xs = [p[0] for p in polygon]
        intervals.append((min(xs) - radius, max(xs) + radius))
    return merge_intervals(intervals), clipped


def support_height(triangle, x, z):
    """Barycentric vertical intersection; vertical faces are not floors."""
    a, b, c = triangle
    ax, az = b[0] - a[0], b[2] - a[2]
    bx, bz = c[0] - a[0], c[2] - a[2]
    determinant = ax * bz - az * bx
    if abs(determinant) < EPS:
        return None
    px, pz = x - a[0], z - a[2]
    u = (px * bz - pz * bx) / determinant
    v = (ax * pz - az * px) / determinant
    if u < -EPS or v < -EPS or u + v > 1 + EPS:
        return None
    return a[1] + u * (b[1] - a[1]) + v * (c[1] - a[1])


def floor_grid(triangles, x, half_depth, radius):
    """Diagnostic local floor support, not live world collision authority.

    Use the complete original floor tile on each side, at the existing tile
    scale, repeated edge to edge. No new floor or world placement is created.
    """
    samples = []
    for dz_index in range(17):
        z = -0.4 + dz_index * 0.05
        for dx in (-radius, 0.0, radius):
            px = x + dx
            # At a seam z=0, independently check both adjacent floor tiles.
            offsets = (-half_depth, half_depth) if abs(z) < EPS else (
                -half_depth if z < 0 else half_depth,)
            for offset in offsets:
                heights = [h for tri in triangles
                           if (h := support_height(tri, px, z - offset)) is not None
                           and abs(h) <= 0.06]
                if not heights:
                    return {"complete": False, "samples": len(samples),
                            "firstMissing": [px, z, offset]}
                samples.append(max(heights))
    return {"complete": True, "samples": len(samples),
            "minimumY": min(samples), "maximumY": max(samples),
            "maximumHeightRange": max(samples) - min(samples)}


def measurement(wall, floor, half_width, mode, profile):
    radius, height, depth = profile
    blockers, count = blocked_intervals(wall, radius, height, -depth, depth)
    # Keep away from tile edge; neighboring wall geometry is not inspected.
    spans = complement(blockers, -half_width + radius, half_width - radius)
    candidates = []
    for low, high in spans:
        if high - low < 0.04:
            continue
        center = (low + high) / 2
        support = floor_grid(floor, center, half_width, radius)
        candidates.append({"centerX": center, "freeCenterInterval": [low, high],
                           "freeCenterWidth": high - low, "floor": support})
    return {"mode": mode, "radius": radius, "height": height, "sweepHalfDepth": depth,
            "clippedTriangles": count, "blockedCenterIntervals": blockers,
            "candidates": candidates, "locallySupportedCandidates":
                sum(c["floor"]["complete"] for c in candidates),
            "productionAdmitted": False}


def blocker_breakdown(wall, parts, floor, half_width):
    """Counterfactual primitive diagnosis only. A material primitive is not
    a verified movable door object. Never use this to disable collision.
    """
    radius, height, depth = 0.30, 1.80, 0.40
    profile = (radius, height, depth)
    whole = measurement(wall, floor, half_width, "all-source-triangles", profile)
    rows = []
    for index, part in enumerate(parts):
        first = part["firstTriangle"]
        end = first + part["triangles"]
        single = wall[first:end]
        blocks, count = blocked_intervals(single, radius, height, -depth, depth)
        remaining = measurement(wall[:first] + wall[end:], floor, half_width,
                                "counterfactual-only", profile)
        rows.append({
            "primitive": index,
            "name": part["name"],
            "material": part["material"],
            "triangles": part["triangles"],
            "clippedTriangles": count,
            "blockedCenterIntervals": blocks,
            "candidateCountWithoutPrimitive": len(remaining["candidates"]),
            "supportedCountWithoutPrimitive": remaining["locallySupportedCandidates"],
            "movableDoorVerified": False,
        })
    return {"allSourceFreeCenters": len(whole["candidates"]),
            "allSourceSupportedCenters": whole["locallySupportedCandidates"],
            "primitiveDiagnostics": rows,
            "productionAdmitted": False}


def run(archive, output):
    lock = {row["id"]: row for row in json.loads(
        (HERE / "v14-environment-lock.json").read_text())["entries"] if row["lod"] == 0}
    source = read_source(archive)
    models = {model: load_mesh(source, model, lock) for model in PINS}
    analyses = []
    for wall, floor, half_width, mode in PAIRINGS:
        rows = []
        for radius in (0.25, 0.30, 0.35):
            for height in (1.65, 1.80, 1.95):
                for depth in (0.2, 0.4, 0.8):
                    rows.append(measurement(models[wall][0], models[floor][0],
                                            half_width, mode, (radius, height, depth)))
        analyses.append({"wall": wall, "floor": floor, "profiles": rows,
                         "geometricallyOpenProfiles": sum(bool(r["candidates"]) for r in rows),
                         "locallySupportedProfiles": sum(r["locallySupportedCandidates"] > 0 for r in rows),
                         "blockerBreakdown": blocker_breakdown(models[wall][0], models[wall][1]["parts"],
                                                               models[floor][0], half_width)})
    result = {"schema": 1, "scope": "source-local aperture and floor-tile review",
              "models": [models[k][1] for k in sorted(models)],
              "analyses": analyses, "productionAdmitted": 0,
              "limitations": [
                  "No geographic placement, shared city facade cutout or building contact is qualified.",
                  "All original wall surfaces, including movable or translucent parts, are treated as blockers.",
                  "Floor sample results are diagnostic, not continuous collision certification.",
                  "No asset or geometry bytes are altered. No source opening is a live doorway."
              ]}
    encoded = (json.dumps(result, sort_keys=True, indent=2, allow_nan=False) + "\n").encode()
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_bytes(encoded)
    print("V15_INTERIOR_SOURCE_APERTURES PASS", json.dumps({
        "models": len(models), "triangles": sum(len(v[0]) for v in models.values()),
        "profiles": sum(len(a["profiles"]) for a in analyses),
        "locallySupportedProfiles": {a["wall"]: a["locallySupportedProfiles"] for a in analyses},
        "geometricallyOpenProfiles": {a["wall"]: a["geometricallyOpenProfiles"] for a in analyses},
        "primitiveBreakdown": {a["wall"]: a["blockerBreakdown"] for a in analyses},
        "productionAdmitted": 0, "sha256": sha(encoded)}, sort_keys=True))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("archive", type=pathlib.Path)
    parser.add_argument("report", type=pathlib.Path)
    args = parser.parse_args()
    run(args.archive, args.report)
