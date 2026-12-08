"""Source-bounded recovery for the held V15 surveyed ground tiles.

This is a new candidate surface, not a reinterpretation of the previous
C1 analytic certificate. The original piecewise planar measured lattice
is the displacement authority. Every emitted triangle lies inside one
original triangle, so vertex displacement bounds certify its interior.
Approved predecessor bytes are retained whenever no change is needed.
"""
import argparse
from collections import Counter
import json
from pathlib import Path
import os
import tempfile

import numpy as np

from build_v15_smooth_surface import source, CURVE_REVIEW
from build_v15_adaptive_smooth import HEADER, MAGIC
from v15_adaptive_smooth_mesh import (
    build_tile, boundaries, choose_levels, edge_rates, hessian_bound,
    CELL_TRIANGLE_LIMIT, LATTICE,
)
from v15_urban_sources import read_json, read_bytes, sha

SCHEMA = "nyc-v15-source-bounded-terrain.v1"
# Reserve margin for conversion to the float32 runtime vertex format.
DISPLACEMENT = .119
MAX_HELD_LEVEL = 2
MAX_PAYLOAD = 8 * 1024 * 1024


def require(condition, label):
    if not condition:
        raise ValueError(label)


def key(row):
    return int(row["x"]), int(row["z"])


def cell_slice(x, z, radius):
    i, j = (x + radius) * 64, (z + radius) * 64
    return slice(j, j + 64), slice(i, i + 64)


def load_parent(base, smooth, refined):
    pilot, radius, surface = source(base)
    old = read_json(refined / "adaptive.json")
    require(old["schema"] == "nyc-v15-adaptive-smooth.v2" and
            old["status"] == "candidate-not-active", "recovery parent")
    require(old["sourcePilotSHA256"] == sha((base / "pilot.json").read_bytes()) and
            old["sourceSmoothSHA256"] == sha((smooth / "smooth.json").read_bytes()),
            "recovery parent identity")
    for field, parent_field in (
        ("sourceElevationIndexSHA256", "elevationIndexSHA256"),
        ("sourceElevationBinarySHA256", "elevationBinarySHA256"),
    ):
        require(old[field] == pilot[parent_field], "recovery survey identity")
    require(old["triangleLimit"] == CELL_TRIANGLE_LIMIT and
            old["maximumSubdivision"] == 32, "recovery parent budget")
    rows = {}
    for row in old["cells"]:
        x, z = key(row)
        require(-radius <= x <= radius and -radius <= z <= radius and
                (x, z) not in rows, "recovery parent coverage")
        require(row["status"] in ("review", "within-analytic-mesh-bound"),
                "recovery parent row")
        rows[x, z] = row
    require(len(rows) == pilot["cells"], "recovery parent extent")
    levels = np.frombuffer(
        read_bytes(refined / "levels.bin", old["levelsBytes"],
                   old["levelsSHA256"], 1024 * 1024),
        dtype=np.uint8,
    ).reshape(old["levelsHeight"], old["levelsWidth"])
    require(np.array_equal(levels, choose_levels(hessian_bound(surface), maximum=32)),
            "recovery original topology identity")
    return pilot, radius, surface, old, rows, levels


def decode(raw, x, z):
    require(len(raw) >= HEADER.size, "recovery payload header")
    magic, px, pz, n, m = HEADER.unpack_from(raw)
    require((magic, px, pz) == (MAGIC, x, z), "recovery payload identity")
    require(0 < n <= 393216 and 0 < m <= CELL_TRIANGLE_LIMIT and
            len(raw) == HEADER.size + 12 * (n + m), "recovery payload extent")
    v = np.frombuffer(raw, dtype="<f4", offset=HEADER.size,
                      count=n * 3).reshape(n, 3)
    t = np.frombuffer(raw, dtype="<u4", offset=HEADER.size + 12 * n,
                      count=m * 3).reshape(m, 3)
    require(np.isfinite(v).all() and (t < n).all(), "recovery finite geometry")
    return v, t


def encode(x, z, v, t):
    return HEADER.pack(MAGIC, x, z, len(v), len(t)) + v.tobytes() + t.tobytes()


def read_parent(root, row):
    x, z = key(row)
    require(row["file"] == f"{x}_{z}.adp", "recovery parent filename")
    raw = read_bytes(root / row["file"], row["bytes"], row["sha256"], MAX_PAYLOAD)
    v, t = decode(raw, x, z)
    require(len(v) == row["vertices"] and len(t) == row["triangles"],
            "recovery parent counts")
    return raw, v, t


def recovered_topology(levels, held, radius, maximum):
    """Coarsen held interiors only; retain predecessor boundary topology.

    Keeping all 64 m edges means existing neighbouring cells can retain
    their exact topology even when both adjoining held interiors change.
    """
    require(maximum in (1, 2, 4, 8), "recovery interior level")
    original_edges = edge_rates(levels)
    chosen = levels.copy()
    for x, z in held:
        at = cell_slice(x, z, radius)
        chosen[at] = np.minimum(chosen[at], maximum)
    edges = edge_rates(chosen)
    for x, z in held:
        j, i = cell_slice(x, z, radius)
        # edge order: left, right, bottom, top
        edges[j, i.start, 0] = original_edges[j, i.start, 0]
        edges[j, i.stop - 1, 1] = original_edges[j, i.stop - 1, 1]
        edges[j.start, i, 2] = original_edges[j.start, i, 2]
        edges[j.stop - 1, i, 3] = original_edges[j.stop - 1, i, 3]
        # The shared edge belongs to both adjacent squares, including
        # an untouched neighbour. Restore both records of every seam.
        if i.start > 0:
            edges[j, i.start - 1, 1] = original_edges[j, i.start - 1, 1]
        if i.stop < levels.shape[1]:
            edges[j, i.stop, 0] = original_edges[j, i.stop, 0]
        if j.start > 0:
            edges[j.start - 1, i, 3] = original_edges[j.start - 1, i, 3]
        if j.stop < levels.shape[0]:
            edges[j.stop, i, 2] = original_edges[j.stop, i, 2]
    require(np.array_equal(edges[:, :-1, 1], edges[:, 1:, 0]) and
            np.array_equal(edges[:-1, :, 3], edges[1:, :, 2]),
            "recovery shared topology rates")
    return chosen, edges


def limit_vertices(surface, x, z, vertices):
    """Project to the source interval, retaining the measured lattice."""
    v = vertices.copy()
    u = v[:, 0].astype(np.float64)
    w = v[:, 2].astype(np.float64)
    linear = surface.linear(x * 64 + u, z * 64 + w)
    # Re-evaluate from the common source rather than trusting differing
    # floating point arithmetic in independently compiled adjacent cells.
    curve = surface.evaluate(x * 64 + u, z * 64 + w)[0]
    y = np.clip(curve, linear - DISPLACEMENT, linear + DISPLACEMENT)
    v[:, 1] = y.astype("<f4")
    measured = (u == np.floor(u)) & (w == np.floor(w))
    v[measured, 1] = linear[measured].astype("<f4")
    require(np.max(np.abs(v[:, 1].astype(np.float64) - linear)) <= CURVE_REVIEW,
            "recovery float32 margin")
    return v


def triangle_domains(uv, triangles):
    """Prove every triangle is contained in a single source plane."""
    q = uv[triangles]
    at = np.minimum(np.floor(q.mean(axis=1)).astype(np.int32), 63)
    local = q - at[:, None, :]
    require((local >= 0).all() and (local <= 1).all(),
            "recovery triangle crosses metre cell")
    diagonal = local[:, :, 0] - local[:, :, 1]
    require(np.all((diagonal >= 0).all(axis=1) | (diagonal <= 0).all(axis=1)),
            "recovery triangle crosses source diagonal")
    return q, at


def topology_certificate(v, t):
    uv = v[:, [0, 2]].astype(np.float64)
    require((uv >= 0).all() and (uv <= 64).all() and
            np.array_equal(uv * LATTICE, np.round(uv * LATTICE)) and
            len(np.unique(uv, axis=0)) == len(uv), "recovery lattice")
    q, _ = triangle_domains(uv, t)
    ab, ac = q[:, 1] - q[:, 0], q[:, 2] - q[:, 0]
    det = ab[:, 0] * ac[:, 1] - ab[:, 1] * ac[:, 0]
    require((det < 0).all() and -det.sum() == 8192, "recovery area and winding")
    edges = np.sort(np.concatenate((t[:, [0, 1]], t[:, [1, 2]], t[:, [2, 0]])),
                    axis=1)
    unique, counts = np.unique(edges, axis=0, return_counts=True)
    ends = uv[unique]
    outside = np.any((ends[:, 0] == ends[:, 1]) &
                     ((ends[:, 0] == 0) | (ends[:, 0] == 64)), axis=1)
    require(np.array_equal(counts, np.where(outside, 1, 2)), "recovery edge incidence")
    return uv, q


def measure(surface, x, z, v, t):
    uv, q = topology_certificate(v, t)
    linear = surface.linear(x * 64 + uv[:, 0], z * 64 + uv[:, 1])
    curve = surface.evaluate(x * 64 + uv[:, 0], z * 64 + uv[:, 1])[0]
    height = v[:, 1].astype(np.float64)
    displacement = np.abs(height - linear)
    # Both emitted and source triangles are affine on the certified
    # triangle domain. The vertex maximum is a continuous bound.
    maximum = float(displacement.max())
    require(maximum <= CURVE_REVIEW, "recovery continuous source displacement")
    whole = np.all(uv == np.floor(uv), axis=1)
    require(int(whole.sum()) == 4225 and
            np.array_equal(v[whole, 1], linear[whole].astype("<f4")),
            "recovery original measured nodes")
    # Independent interior probes detect mistakes in the containment proof
    # and report smooth-curve deviation, which is no longer a guarantee.
    probes = np.asarray((1/3, 1/3, 1/3)) @ v[t].astype(np.float64)
    origin_y = surface.linear(x * 64 + probes[:, 0], z * 64 + probes[:, 2])
    sample_maximum = float(np.max(np.abs(probes[:, 1] - origin_y)))
    require(sample_maximum <= maximum + 1e-8, "recovery interior displacement")
    a, b = v[t[:, 1]].astype(np.float64) - v[t[:, 0]], \
           v[t[:, 2]].astype(np.float64) - v[t[:, 0]]
    normal = np.cross(a, b)
    require((normal[:, 1] > 0).all(), "recovery normal orientation")
    grade = np.hypot(normal[:, 0], normal[:, 2]) / normal[:, 1]
    return {
        "continuousSourceDisplacementBound": maximum,
        "sampledInteriorDisplacement": sample_maximum,
        "maximumVertexCurveDeviation": float(np.max(np.abs(height - curve))),
        "maximumGrade": float(grade.max()),
        "p95Grade": float(np.percentile(grade, 95)),
        "measuredNodes": int(whole.sum()),
        "nativeTriangles": len(t),
    }


def seam_signature(v, t):
    parts = boundaries(v, t)
    uv = v[:, [0, 2]]
    heights = {tuple(p): float(y) for p, y in zip(uv, v[:, 1])
               if p[0] in (0, 64) or p[1] in (0, 64)}
    return parts, heights


def check_seams(signatures):
    count = 0
    for (x, z), (edge, heights) in signatures.items():
        for neighbor, a, b, axis in (
            ((x + 1, z), "right", "left", 0),
            ((x, z + 1), "top", "bottom", 1),
        ):
            if neighbor not in signatures:
                continue
            other, other_heights = signatures[neighbor]
            require(np.array_equal(edge[a], other[b]), "recovery seam segmentation")
            for coord in np.unique(edge[a]):
                first = (64, coord) if axis == 0 else (coord, 64)
                second = (0, coord) if axis == 0 else (coord, 0)
                require(heights[first] == other_heights[second], "recovery seam height")
            count += 1
    return count


def build(base, smooth, refined, out):
    pilot, radius, surface, old, rows, levels = load_parent(base, smooth, refined)
    held = {k for k, row in rows.items() if row["status"] == "review"}
    require(held and len(held) == old["reviewCells"], "recovery held scope")
    selected, edges = recovered_topology(levels, held, radius, MAX_HELD_LEVEL)
    require(not out.exists(), "recovery output already exists")
    out.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out.parent) as td:
        stage = Path(td) / "Recovery"
        stage.mkdir()
        result = []
        signatures = {}
        totals = Counter()
        for (x, z), parent in sorted(rows.items(), key=lambda item: (item[0][1], item[0][0])):
            if (x, z) in held:
                mesh, count = build_tile(surface, selected, edges, x, z)
                require(mesh is not None and count <= CELL_TRIANGLE_LIMIT,
                        f"recovery held cell capacity {x},{z}")
                vertices, triangles = mesh
                parent_bytes = None
                classification = "held-rebuilt"
            else:
                parent_bytes, vertices, triangles = read_parent(refined, parent)
                classification = "approved-reused"
            adjusted = limit_vertices(surface, x, z, vertices)
            changed = int(np.count_nonzero(vertices[:, 1] != adjusted[:, 1]))
            if parent_bytes is not None and changed == 0:
                raw = parent_bytes
            else:
                raw = encode(x, z, adjusted, triangles)
                if classification == "approved-reused":
                    classification = "approved-boundary-or-source-corrected"
            metric = measure(surface, x, z, adjusted, triangles)
            name = f"{x}_{z}.adp"
            (stage / name).write_bytes(raw)
            signatures[x, z] = seam_signature(adjusted, triangles)
            result.append(dict(x=x, z=z, file=name, bytes=len(raw), sha256=sha(raw),
                               vertices=len(adjusted), triangles=len(triangles),
                               classification=classification, adjustedVertices=changed,
                               parentSHA256=parent.get("sha256"), **metric))
            totals[classification] += 1
            totals["triangles"] += len(triangles)
            totals["vertices"] += len(adjusted)
            totals["bytes"] += len(raw)
        seams = check_seams(signatures)
        require(seams == 2 * (2 * radius + 1) * (2 * radius), "recovery full seam coverage")
        report = dict(schema=SCHEMA, status="candidate-not-active",
                      sourceAdaptiveSHA256=sha((refined / "adaptive.json").read_bytes()),
                      sourcePilotSHA256=old["sourcePilotSHA256"],
                      sourceElevationIndexSHA256=pilot["elevationIndexSHA256"],
                      sourceElevationBinarySHA256=pilot["elevationBinarySHA256"],
                      verticalDatum="NAVD88", sourceDisplacementLimit=CURVE_REVIEW,
                      heldInteriorMaximum=MAX_HELD_LEVEL,
                      sourceHeldCells=len(held), cells=result, totals=dict(totals),
                      exactSeams=seams, maximumContinuousDisplacement=max(
                          row["continuousSourceDisplacementBound"] for row in result),
                      limitations=[
                          "candidate ordinary terrain only",
                          "recovery relaxes the predecessor C1 curve-approximation target, not the measured-source displacement limit",
                          "grade continuity and road/sidewalk reprojection need separate acceptance",
                          "native triangle count is not proof of bin-capacity or memory acceptance",
                          "no default main-world activation",
                      ])
        (stage / "recovery.json").write_text(
            json.dumps(report, separators=(",", ":"), allow_nan=False))
        os.rename(stage, out)
    print(json.dumps({k: v for k, v in report.items() if k != "cells"}))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    for name in ("base", "smooth", "refined", "output"):
        parser.add_argument(name, type=Path)
    args = parser.parse_args()
    build(args.base, args.smooth, args.refined, args.output)
