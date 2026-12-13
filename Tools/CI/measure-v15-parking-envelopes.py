#!/usr/bin/env python3
"""Measure full source-pinned display meshes for fictional game parking.

Output is an asset-space candidate only. No world locations, ground heights,
clearance proof, controller state or parking authorization is generated.
"""
import argparse
import hashlib
import json
import math
import os
import struct
import tempfile
from pathlib import Path
from importlib.machinery import SourceFileLoader
from importlib.util import spec_from_loader, module_from_spec

HERE = Path(__file__).resolve().parent
loader = SourceFileLoader("preview_verify", str(HERE / "verify-v15-aerospace-preview.py"))
spec = spec_from_loader(loader.name, loader)
verify_module = module_from_spec(spec)
loader.exec_module(verify_module)

FAMILIES = {"baggage-tractor", "narrowbody-airliner", "scifi-shuttle", "scifi-freighter"}
IDENTITY = (1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,0,1)
# Common schematic game-display extent, not physical vehicle dimensions.
GAME_SPAN = 9.0
MAX_POINTS = 3_000_000


def require(ok, message):
    if not ok:
        raise ValueError(message)


def sha(raw):
    return hashlib.sha256(raw).hexdigest()


def finite(values, count):
    return isinstance(values, (list, tuple)) and len(values) == count and all(
        type(v) in (int, float) and math.isfinite(v) and abs(v) <= 1e6 for v in values)


def multiply(a, b):
    return tuple(sum(a[k*4+r]*b[c*4+k] for k in range(4))
                 for c in range(4) for r in range(4))


def local(node):
    if node.get("matrix") is not None:
        m = node["matrix"]
        require(finite(m,16) and all(node.get(k) is None for k in
                ("translation","rotation","scale")), "matrix identity")
        require(all(abs(m[i]) < 1e-9 for i in (3,7,11)) and abs(m[15]-1)<1e-9,
                "affine matrix")
        return tuple(m)
    t = node.get("translation") or [0,0,0]
    q = node.get("rotation") or [0,0,0,1]
    s = node.get("scale") or [1,1,1]
    require(finite(t,3) and finite(q,4) and finite(s,3) and
            all(abs(a)>1e-9 for a in s), "TRS")
    norm = math.sqrt(sum(v*v for v in q))
    require(0.99 < norm < 1.01, "rotation")
    x,y,z,w = (v/norm for v in q)
    xx,yy,zz,xy,xz,yz = x*x,y*y,z*z,x*y,x*z,y*z
    wx,wy,wz = w*x,w*y,w*z
    return ((1-2*(yy+zz))*s[0],2*(xy+wz)*s[0],2*(xz-wy)*s[0],0,
            2*(xy-wz)*s[1],(1-2*(xx+zz))*s[1],2*(yz+wx)*s[1],0,
            2*(xz+wy)*s[2],2*(yz-wx)*s[2],(1-2*(xx+yy))*s[2],0,
            *t,1)


def point(m, p):
    return tuple((m[r]*p[0]+m[4+r]*p[1])+(m[8+r]*p[2]+m[12+r])
                 for r in range(3))


def integer(value, low, high, label):
    require(type(value) is int and low <= value <= high, label)
    return value


def position_stream(index, raw, primitive):
    streams = index["streams"]
    stream_id = integer(primitive["attributes"]["POSITION"],0,len(streams)-1,"position reference")
    s = streams[stream_id]
    count = integer(s["count"],1,MAX_POINTS,"vertex count")
    offset = integer(s["offset"],0,len(raw),"offset")
    require(s["format"] == "float32" and s["components"] == 3 and
            count == primitive["vertexCount"] and s["bytes"] == count*12 and
            offset % 4 == 0 and offset+count*12 <= len(raw), "position extent")
    return struct.iter_unpack("<fff", memoryview(raw)[offset:offset+count*12])


def measure(index, raw):
    nodes, meshes = index["nodes"], index["meshes"]
    require(0 < len(nodes) <= 1024 and 0 < len(meshes) <= 512, "table extent")
    lo, hi = [math.inf]*3, [-math.inf]*3
    visited, points, triangles = set(), 0, 0

    def visit(i, parent, depth):
        nonlocal points, triangles
        integer(i,0,len(nodes)-1,"node")
        require(depth <= 64 and i not in visited, "node cycle or duplicate")
        visited.add(i)
        n = nodes[i]
        world = multiply(parent,local(n))
        require(finite(world,16), "world matrix")
        if n.get("mesh") is not None:
            mesh = meshes[integer(n["mesh"],0,len(meshes)-1,"mesh")]
            for primitive in mesh["primitives"]:
                triangles += integer(primitive["triangles"],1,1_000_000,"triangles")
                for p in position_stream(index,raw,primitive):
                    points += 1
                    require(points <= MAX_POINTS and finite(p,3), "position budget")
                    value = point(world,p)
                    require(finite(value,3), "transformed position")
                    for axis in range(3):
                        lo[axis] = min(lo[axis],value[axis])
                        hi[axis] = max(hi[axis],value[axis])
        for child in n.get("children") or []:
            visit(child,world,depth+1)
    for root in index["sceneRoots"]:
        visit(root,IDENTITY,0)
    require(points > 0 and triangles == index["triangles"], "scene census")
    extents = [hi[i]-lo[i] for i in range(3)]
    require(all(0.001 < e < 1000 for e in extents), "source envelope")
    scale = GAME_SPAN/max(extents)
    require(0.0001 < scale < 100, "game fit")
    # Match existing preview fit: center X/Z, floor Y, yaw half-turn.
    half_x, height, half_z = extents[0]*scale/2, extents[1]*scale, extents[2]*scale/2
    # Four exterior approach hints only. They are not doors, boarding
    # sockets, or world-authorized positions.
    anchors = [
        {"id":"left","x":-half_x-1.0,"y":0,"z":0},
        {"id":"right","x":half_x+1.0,"y":0,"z":0},
        {"id":"front","x":0,"y":0,"z":-half_z-1.0},
        {"id":"rear","x":0,"y":0,"z":half_z+1.0},
    ]
    return {"gameMin":[-half_x,0,-half_z],"gameMax":[half_x,height,half_z],
            "uniformScale":scale,"vertexSamples":points,"triangles":triangles,
            "approachHints":anchors}


def build(root):
    root = Path(root)
    verify_module.verify(root,"rides")
    receipt_bytes = (root/"AEROSPACE_PREVIEW.json").read_bytes()
    receipt = json.loads(receipt_bytes)
    output = []
    for row in sorted(receipt["rows"],key=lambda r:r["id"]):
        index_raw = verify_module.read(root,row["index"],4*1024*1024)
        geometry = verify_module.read(root,row["geometry"],64*1024*1024)
        index = json.loads(index_raw)
        result = measure(index,geometry)
        output.append({"id":row["id"],"lod":0,"sourceSHA256":row["sourceSHA256"],
                       "indexSHA256":sha(index_raw),"geometrySHA256":sha(geometry),
                       **result})
    require({r["id"] for r in output}==FAMILIES and len(output)==4,"families")
    return {"schema":"nyc-v15-parking-asset-envelope.v1",
            "status":"asset-candidate-not-world-authority",
            "coordinateFrame":"fictional-game-display-local",
            "sourceCommit":receipt["sourceCommit"],"convertedRun":receipt["convertedRun"],
            "previewReceiptSHA256":sha(receipt_bytes),"gameSpan":GAME_SPAN,
            "canQualifyParking":False,"assets":output}


def write_atomic(path, payload):
    path = Path(path)
    require(not path.exists(),"new output required")
    path.parent.mkdir(parents=True,exist_ok=True)
    fd, name = tempfile.mkstemp(prefix=".parking-",dir=path.parent)
    try:
        with os.fdopen(fd,"w",encoding="utf-8") as stream:
            json.dump(payload,stream,sort_keys=True,indent=2,allow_nan=False)
            stream.write("\n")
        os.replace(name,path)
    finally:
        if os.path.exists(name):
            os.unlink(name)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("root")
    parser.add_argument("out")
    args = parser.parse_args()
    packet = build(args.root)
    write_atomic(args.out,packet)
    print("V15_PARKING_ASSET_ENVELOPE PASS",len(packet["assets"]),
          sum(row["triangles"] for row in packet["assets"]),
          sha(Path(args.out).read_bytes()))
