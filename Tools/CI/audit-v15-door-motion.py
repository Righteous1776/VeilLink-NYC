#!/usr/bin/env python3
"""Source-local rigid motion candidate review of actual separate door meshes.

No production admission, no vertex removal and no inferred hinge authority.
Evaluate only the two independently identified original source primitives.
All transformed triangles remain part of the aperture measurement.
"""
import argparse
import hashlib
import importlib.util
import json
import math
import pathlib

HERE = pathlib.Path(__file__).resolve().parent
SPEC = importlib.util.spec_from_file_location("apertures", HERE / "audit-v15-interior-apertures.py")
audit = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(audit)

SOURCES = (
    ("hotel-corridor-door-wall", "hotel-corridor-floor", 1.2,
     "door_wall_leaf_geo", 622, "hinge-review"),
    ("empty-mall-shop-front", "empty-mall-floor", 3.0,
     "shop_front_shutter_geo", 192, "vertical-review"),
)
PROFILE = (0.30, 1.80, 0.40)
EPS = 1e-7


def need(ok, message):
    if not ok:
        raise ValueError(message)


def extent(triangles):
    points = [p for triangle in triangles for p in triangle]
    need(bool(points), "empty moving object")
    return [[min(p[i] for p in points) for i in range(3)],
            [max(p[i] for p in points) for i in range(3)]]


def distance(a, b):
    return math.sqrt(sum((x-y)**2 for x,y in zip(a,b)))


def split(triangles, parts, name, count):
    """Require exact original range and node name, not material similarity."""
    matches = [part for part in parts if part["name"] == name]
    need(len(matches) == 1, "ambiguous source object")
    part = matches[0]
    start, size = part["firstTriangle"], part["triangles"]
    need(size == count and 0 <= start < start + size <= len(triangles), "source object range")
    return triangles[:start] + triangles[start+size:], triangles[start:start+size], start


def apply_point(p, transform):
    kind = transform["kind"]
    if kind == "vertical":
        return p[0], p[1] + transform["metres"], p[2]
    need(kind == "hinge", "unknown candidate transform")
    x, z = transform["pivotXZ"]
    theta = math.radians(transform["degrees"])
    c, s = math.cos(theta), math.sin(theta)
    dx, dz = p[0]-x, p[2]-z
    return x+c*dx+s*dz, p[1], z-s*dx+c*dz


def transform_mesh(triangles, transform):
    result = [tuple(apply_point(p, transform) for p in tri) for tri in triangles]
    error = 0.0
    for old, new in zip(triangles, result):
        for i,j in ((0,1),(1,2),(2,0)):
            error = max(error, abs(distance(old[i],old[j])-distance(new[i],new[j])))
    need(error <= EPS, "rigid motion changed edge length")
    need(len(result) == len(triangles), "source triangle lost")
    return result, error


def movement_candidates(moving, mode):
    bounds = extent(moving)
    lo, hi = bounds
    if mode == "vertical-review":
        # A rigid translation is only a diagnostic pose, not a rolling
        # mechanism. Report over-ceiling travel, never discard the leaf.
        return [
            {"kind":"vertical", "metres": round(i*0.1, 6)}
            for i in range(0, 46)
        ]
    need(mode == "hinge-review", "candidate mode")
    # The runtime source has flattened transforms. These are hypotheses
    # from the two edge extrema and observed depth, not authored pivots.
    pivots = []
    for x in (lo[0], hi[0]):
        for z in (lo[2], (lo[2]+hi[2])/2, hi[2], 0.0):
            candidate = [x,z]
            if candidate not in pivots:
                pivots.append(candidate)
    return [
        {"kind":"hinge", "pivotXZ":p, "degrees": angle}
        for p in pivots
        for angle in range(-110,111,10)
    ]


def evaluate(fixed, moving, floor, half_width, transform, original_bounds):
    moved, error = transform_mesh(moving, transform)
    all_triangles = fixed + moved
    row = audit.measurement(all_triangles, floor, half_width, "rigid-candidate", PROFILE)
    box = extent(moved)
    return {
        "transform":transform,
        "movingTriangles":len(moved),
        "totalTriangles":len(all_triangles),
        "maximumEdgeError":error,
        "bounds":box,
        "outsideOriginalVerticalEnvelope":
            box[0][1] < original_bounds[0][1]-EPS or box[1][1] > original_bounds[1][1]+EPS,
        "freeCenters":len(row["candidates"]),
        "supportedCenters":row["locallySupportedCandidates"],
        "centers":[{"x":v["centerX"],"width":v["freeCenterWidth"]}
                   for v in row["candidates"] if v["floor"]["complete"]],
        "fixedGeometryPreserved":True,
        "productionAdmitted":False,
    }


def sweep(fixed, moving, floor, half_width, transform, original_bounds):
    """Sample the entire pose sequence, including the closed configuration.
    Does not certify door-vs-wall collision or dynamic entity clearance.
    """
    if transform["kind"] == "hinge":
        length = abs(transform["degrees"])
        steps = max(1, math.ceil(length/5))
        frames = [{"kind":"hinge", "pivotXZ":transform["pivotXZ"],
                   "degrees":transform["degrees"]*i/steps}
                  for i in range(steps+1)]
    else:
        steps = max(1, math.ceil(abs(transform["metres"])/0.05))
        frames = [{"kind":"vertical", "metres":transform["metres"]*i/steps}
                  for i in range(steps+1)]
    rows = [evaluate(fixed,moving,floor,half_width,frame,original_bounds) for frame in frames]
    max_error = max(r["maximumEdgeError"] for r in rows)
    return {"frames":len(rows), "maximumEdgeError":max_error,
            "openFrames":sum(r["supportedCenters"]>0 for r in rows),
            "firstSupportedFrame":next((i for i,r in enumerate(rows) if r["supportedCenters"]>0),None),
            "maximumTriangleCount":max(r["totalTriangles"] for r in rows),
            "framesOutsideVerticalEnvelope":sum(r["outsideOriginalVerticalEnvelope"] for r in rows),
            "physicalSweepCertified":False}


def inspect(source, models):
    wall,floor,half_width,name,count,mode = source
    triangles, metadata = models[wall]
    fixed,moving,first = split(triangles,metadata["parts"],name,count)
    floor_triangles = models[floor][0]
    source_bounds = extent(triangles)
    moving_bounds = extent(moving)
    candidates = movement_candidates(moving,mode)
    rows = [evaluate(fixed,moving,floor_triangles,half_width,candidate,source_bounds)
            for candidate in candidates]
    need(all(row["totalTriangles"] == len(triangles) for row in rows),
         "full source triangle inventory")
    supported = [row for row in rows if row["supportedCenters"]]
    # Rank review poses by source envelope first, then open center width,
    # then magnitude of motion. No choice is automatically admitted.
    def rank(row):
        transform = row["transform"]
        size = abs(transform.get("degrees",transform.get("metres",0)))
        width = max((c["width"] for c in row["centers"]),default=0)
        return row["outsideOriginalVerticalEnvelope"], -width, size
    best = sorted(supported,key=rank)[:3]
    for row in best:
        row["sampledMotion"] = sweep(fixed,moving,floor_triangles,half_width,
                                     row["transform"],source_bounds)
    return {"model":wall,"floor":floor,"primitive":name,"firstTriangle":first,
            "sourceManifestSHA256":metadata["manifestSHA256"],
            "sourceMeshSHA256":metadata["meshSHA256"],
            "fixedTriangles":len(fixed),"movingTriangles":len(moving),
            "totalTriangles":len(triangles),"sourceBounds":source_bounds,
            "movingBounds":moving_bounds,"candidateCount":len(rows),
            "supportedCandidateCount":len(supported),
            "supportedInsideVerticalEnvelope":sum(not v["outsideOriginalVerticalEnvelope"] for v in supported),
            "topReviewPoses":best,"candidates":rows,
            "authoredPivotVerified":False,"physicalSweepCertified":False,
            "productionAdmitted":False}


def run(archive, output):
    lock = {r["id"]:r for r in json.loads(
        (HERE/"v14-environment-lock.json").read_text())["entries"] if r["lod"]==0}
    data = audit.read_source(archive)
    models = {model:audit.load_mesh(data,model,lock) for model in audit.PINS}
    results = [inspect(source,models) for source in SOURCES]
    report = {"schema":1,"scope":"source-local rigid object motion review",
              "models":results,"productionAdmitted":0,
              "limitations":[
                  "Candidate pivots inferred from bounds are not verified authored hinges.",
                  "Rigid shutter translation is not a verified roll-up mechanism.",
                  "Door motion may overlap other geometry; full physical sweep is unqualified.",
                  "The source assets remain unchanged; all triangles are evaluated.",
                  "Geographic placement, actual facade opening, shared contact and GPU readiness remain required."
              ]}
    payload = (json.dumps(report,sort_keys=True,indent=2,allow_nan=False)+"\n").encode()
    output.parent.mkdir(parents=True,exist_ok=True)
    output.write_bytes(payload)
    print("V15_DOOR_MOTION_SOURCE_REVIEW PASS",json.dumps({
        "models":[{k:v[k] for k in ("model","primitive","fixedTriangles","movingTriangles",
                    "totalTriangles","movingBounds","candidateCount","supportedCandidateCount",
                    "supportedInsideVerticalEnvelope","topReviewPoses")}
                  for v in results],
        "productionAdmitted":0,"sha256":hashlib.sha256(payload).hexdigest()},sort_keys=True))


if __name__=="__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("archive",type=pathlib.Path)
    parser.add_argument("output",type=pathlib.Path)
    args=parser.parse_args()
    run(args.archive,args.output)
