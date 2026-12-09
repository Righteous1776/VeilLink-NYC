"""Assemble one road projection authority from accepted immutable candidates.

The recovered terrain is the fallback for every cell.  Existing grade-safe
road meshes may be reused only if their exact terrain parent survives the
same continuous source displacement budget and boundary contract.  This
avoids recompiling unrelated 67 cells while never mixing road and ground
heights from different parents.
"""
import argparse
from collections import Counter
import json
import math
import os
from pathlib import Path
import tempfile

import numpy as np

from recover_v15_source_bounded_terrain import (
    SCHEMA, decode, seam_signature, check_seams, require,
)
from v15_urban_sources import read_json, read_bytes, sha

HYBRID_SCHEMA = "nyc-v15-road-ground-authority.v1"
NATIVE_SCHEMA = "nyc-v15-source-bounded-native.v1"
SOURCE_LIMIT = .12
GRADE_LIMIT = .008
DELTA_LIMIT = .005
NATIVE_TRIANGLES = 131072
EXTENT = {(x, z) for z in range(-4, 5) for x in range(-4, 5)}


def rows_by_cell(manifest, label):
    rows = manifest["cells"] if "cells" in manifest else manifest["rows"]
    cells = {(r["x"], r["z"]): r for r in rows}
    require(len(rows) == len(cells) == 81 and set(cells) == EXTENT,
            label + " coverage")
    return cells


def finite_nonnegative(value, label):
    require(isinstance(value, (int, float)) and not isinstance(value, bool) and
            math.isfinite(value) and value >= 0, label)
    return float(value)


def candidate_bound(recovered, grade):
    """Composition of two independent continuous piecewise-affine bounds.

    The grade-safe certificate compares all positive-area intersections
    against the exact refined predecessor. It is not a certificate against
    surveyed truth or a physical derivative continuity guarantee.
    """
    if recovered["classification"] != "approved-reused":
        return None, "recovered-parent-changed"
    if grade.get("status") != "within-analytic-mesh-bound" or not grade.get("file"):
        return None, "grade-parent-held"
    if grade.get("sourceRefinedCellSHA256") != recovered["sha256"]:
        return None, "grade-parent-digest"
    delta = finite_nonnegative(grade["maximumCertifiedDelta"], "grade delta")
    gradient = finite_nonnegative(grade["maximumCertifiedGrade"], "grade gradient")
    if delta > DELTA_LIMIT + 1e-10 or gradient > GRADE_LIMIT + 1e-10:
        return None, "grade-certificate-limit"
    # Keep the original strict source budget. Include float32 conversion
    # and numerical comparison margin in the composed bound.
    bound = finite_nonnegative(recovered["continuousSourceDisplacementBound"],
                               "source displacement") + delta + .00001
    if bound > SOURCE_LIMIT:
        return None, "composed-source-limit"
    if not 0 < grade["triangles"] <= NATIVE_TRIANGLES:
        return None, "grade-native-triangle-limit"
    return bound, None


def load_mesh(root, row):
    x, z = row["x"], row["z"]
    require(row["file"] == f"{x}_{z}.adp", "authority mesh filename")
    raw = read_bytes(root / row["file"], row["bytes"], row["sha256"], 8 * 1024 * 1024)
    vertices, triangles = decode(raw, x, z)
    require(len(vertices) == row["vertices"] and len(triangles) == row["triangles"],
            "authority mesh counts")
    return raw, vertices, triangles


def generic_topology(vertices, triangles):
    """Check coarsened faces without incorrectly requiring metre ownership."""
    uv = vertices[:, [0, 2]].astype(np.float64)
    require((uv >= 0).all() and (uv <= 64).all() and
            len(np.unique(uv, axis=0)) == len(uv), "authority vertex domain")
    q = uv[triangles]
    a, b = q[:, 1] - q[:, 0], q[:, 2] - q[:, 0]
    d = a[:, 0] * b[:, 1] - a[:, 1] * b[:, 0]
    require((d < 0).all() and abs(float(d.sum()) + 8192) < 1e-7,
            "authority triangle area")
    edges = np.sort(np.concatenate((triangles[:, [0, 1]],
                                    triangles[:, [1, 2]],
                                    triangles[:, [2, 0]])), axis=1)
    unique, counts = np.unique(edges, axis=0, return_counts=True)
    e = uv[unique]
    outer = np.any((e[:, 0] == e[:, 1]) &
                   ((e[:, 0] == 0) | (e[:, 0] == 64)), axis=1)
    require(np.array_equal(counts, np.where(outer, 1, 2)), "authority edge incidence")


def same_boundary(a, b):
    ea, ha = a
    eb, hb = b
    return ha == hb and set(ea) == set(eb) and all(
        np.array_equal(ea[k], eb[k]) for k in ea
    )


def build(recovery, native, grade_root, prior_roads, out):
    rec_raw = (recovery / "recovery.json").read_bytes()
    rec = json.loads(rec_raw)
    native_raw = native.read_bytes()
    receipt = json.loads(native_raw)
    grade_raw = (grade_root / "adaptive.json").read_bytes()
    grade = json.loads(grade_raw)
    prior_raw = (prior_roads / "curve-roads.json").read_bytes()
    prior = json.loads(prior_raw)
    require(rec["schema"] == SCHEMA and rec["status"] == "candidate-not-active" and
            rec["sourceDisplacementLimit"] == SOURCE_LIMIT and rec["exactSeams"] == 144,
            "authority recovered manifest")
    require(receipt["schema"] == NATIVE_SCHEMA and receipt["status"] == "diagnostic-only" and
            receipt["sourceRecoverySHA256"] == sha(rec_raw) and
            receipt["nativeAcceptedCells"] == 81 and receipt["sourceSeams"] == 144,
            "authority native receipt")
    require(grade["schema"] == "nyc-v15-adaptive-smooth.v4" and
            grade["status"] == "candidate-not-active" and
            grade["sourceRefinedSHA256"] == rec["sourceAdaptiveSHA256"] and
            grade["incrementalErrorLimitMeters"] == DELTA_LIMIT and
            grade["incrementalGradientLimit"] == GRADE_LIMIT,
            "authority grade certificate parent")
    for k in ("sourcePilotSHA256", "sourceElevationIndexSHA256", "sourceElevationBinarySHA256"):
        require(grade[k] == rec[k], "authority survey " + k)
    require(prior["schema"] == "nyc-v15-curve-roads.v1" and
            prior["status"] == "candidate-not-active" and
            prior["sourceAdaptiveSHA256"] == sha(grade_raw) and
            prior["sourcePilotSHA256"] == rec["sourcePilotSHA256"] and
            prior["triangleLimit"] == NATIVE_TRIANGLES,
            "authority prior road parent")
    rr = rows_by_cell(rec, "recovered")
    nr = rows_by_cell(receipt, "native")
    gr = rows_by_cell(grade, "grade")
    pr = rows_by_cell(prior, "prior roads")
    require(not out.exists(), "authority output exists")
    out.parent.mkdir(parents=True, exist_ok=True)
    result, signatures, totals, reasons = [], {}, Counter(), Counter()
    with tempfile.TemporaryDirectory(dir=out.parent) as td:
        stage = Path(td) / "Authority"
        stage.mkdir()
        for cell in sorted(EXTENT, key=lambda p: (p[1], p[0])):
            source = rr[cell]
            check = nr[cell]
            previous = pr[cell]
            g = gr[cell]
            require(check["sourceSHA256"] == source["sha256"] and
                    check["groundCount"] == source["triangles"],
                    "authority native row receipt")
            raw, v, t = load_mesh(recovery, source)
            signature = seam_signature(v, t)
            selected = source
            bound = finite_nonnegative(source["continuousSourceDisplacementBound"],
                                       "authority recovered bound")
            require(bound <= SOURCE_LIMIT, "authority recovered source bound")
            classification = "source-bounded"
            grade_bound, reason = candidate_bound(source, g)
            if grade_bound is not None:
                # Only pay for the alternative geometry if a verified
                # classified road already exists on exactly that parent.
                if previous["status"] != "classified-candidate" or \
                        previous["sourceMeshSHA256"] != g["sha256"]:
                    reason = "no-matching-road"
                else:
                    candidate_raw, cv, ct = load_mesh(grade_root, g)
                    generic_topology(cv, ct)
                    candidate_signature = seam_signature(cv, ct)
                    if same_boundary(signature, candidate_signature):
                        selected, raw, signature = g, candidate_raw, candidate_signature
                        bound = grade_bound
                        classification = "grade-safe-reused"
                        reason = None
                    else:
                        reason = "grade-boundary-mismatch"
            if reason:
                reasons[reason] += 1
            x, z = cell
            name = f"{x}_{z}.adp"
            (stage / name).write_bytes(raw)
            signatures[cell] = signature
            row = dict(x=x, z=z, file=name, bytes=len(raw), sha256=sha(raw),
                       vertices=selected["vertices"], triangles=selected["triangles"],
                       status="source-bounded-admitted",
                       classification=classification,
                       continuousSourceDisplacementBound=bound,
                       sourceRecoveryCellSHA256=source["sha256"],
                       sourceGradeCellSHA256=g.get("sha256"),
                       priorRoadReusable=previous["status"]=="classified-candidate" and
                           previous["sourceMeshSHA256"]==sha(raw),
                       previousRoadMeshSHA256=previous.get("sourceMeshSHA256"),
                       fallbackReason=reason)
            result.append(row)
            totals[classification] += 1
            totals["triangles"] += row["triangles"]
            totals["bytes"] += row["bytes"]
            totals["priorRoadReusable"] += row["priorRoadReusable"]
        require(check_seams(signatures) == 144, "authority complete seams")
        report = dict(schema=HYBRID_SCHEMA, status="candidate-not-active",
                      sourcePilotSHA256=rec["sourcePilotSHA256"],
                      sourceElevationIndexSHA256=rec["sourceElevationIndexSHA256"],
                      sourceElevationBinarySHA256=rec["sourceElevationBinarySHA256"],
                      sourceRecoverySHA256=sha(rec_raw), sourceNativeSHA256=sha(native_raw),
                      sourceGradeSHA256=sha(grade_raw), sourcePriorRoadSHA256=sha(prior_raw),
                      verticalDatum="NAVD88", sourceDisplacementLimit=SOURCE_LIMIT,
                      exactSeams=144, totals=dict(totals), fallbackReasons=dict(reasons),
                      maximumContinuousDisplacement=max(r["continuousSourceDisplacementBound"] for r in result),
                      cells=result, limitations=[
                          "mixed certified terrain candidate; all cells share exact edge coordinates and heights",
                          "grade-safe cells retain their existing road parent; recovered cells require reprojection",
                          "native receipt authenticates recovered input, not the mixed output",
                          "not main-world activation or building foundation acceptance"])
        (stage / "adaptive.json").write_text(json.dumps(report, separators=(",", ":"), allow_nan=False))
        os.rename(stage, out)
    print(json.dumps({k:v for k,v in report.items() if k!="cells"}))


if __name__ == "__main__":
    p=argparse.ArgumentParser()
    for n in ("recovery","native","grade","prior_roads","output"):
        p.add_argument(n,type=Path)
    a=p.parse_args()
    build(a.recovery,a.native,a.grade,a.prior_roads,a.output)
