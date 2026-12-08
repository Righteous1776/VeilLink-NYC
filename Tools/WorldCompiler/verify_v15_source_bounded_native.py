"""Actual native world admission and height parity for the source-bounded candidate.

Reads the immutable output of the recovery job.  No gameplay resources
are rewritten.  A failed native bin/ground check cannot publish a pass.
"""
import argparse
import ctypes as C
from collections import Counter
import json
from pathlib import Path
import time

import numpy as np

from recover_v15_source_bounded_terrain import (
    SCHEMA, decode, check_seams, seam_signature, triangle_domains
)
from v15_urban_sources import read_json, read_bytes, sha


def require(value, label):
    if not value:
        raise ValueError(label)


class MemoryReceipt(C.Structure):
    _fields_ = [(name, C.c_uint64) for name in
                ("groundBytes", "binBytes", "obstacleBytes", "airBytes", "cellBytes")]
    _fields_ += [(name, C.c_uint32) for name in
                 ("groundCount", "binMemberships", "present")]


class NativeWorld:
    def __init__(self, library):
        self.lib = C.CDLL(str(library.resolve()))
        ptr = C.c_void_p
        i32, u32, dbl = C.c_int32, C.c_uint32, C.c_double
        self.lib.nyc_world_create.argtypes = []
        self.lib.nyc_world_create.restype = ptr
        self.lib.nyc_world_destroy.argtypes = [ptr]
        self.lib.nyc_world_destroy.restype = None
        self.lib.nyc_world_set_surveyed_physics_cell.argtypes = [
            ptr, i32, i32, ptr, u32, ptr, u32
        ]
        self.lib.nyc_world_set_surveyed_physics_cell.restype = C.c_int
        self.lib.nyc_world_remove_physics_cell.argtypes = [ptr, i32, i32]
        self.lib.nyc_world_remove_physics_cell.restype = None
        self.lib.nyc_world_physics_memory.argtypes = [ptr, i32, i32]
        self.lib.nyc_world_physics_memory.restype = MemoryReceipt
        self.lib.nyc_world_actor_ground.argtypes = [ptr, dbl, dbl, C.POINTER(dbl)]
        self.lib.nyc_world_actor_ground.restype = u32
        self.handle = self.lib.nyc_world_create()
        require(self.handle, "native world allocation")
        self.installed = set()

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        self.lib.nyc_world_destroy(self.handle)
        self.handle = None

    def memory(self, key):
        return self.lib.nyc_world_physics_memory(self.handle, *key)

    def install(self, key, mesh):
        require(key not in self.installed, "duplicate native cell")
        xyz = mesh.vertices[mesh.triangles].copy()
        xyz[:, :, 0] += key[0] * 64
        xyz[:, :, 2] += key[1] * 64
        xyz = np.ascontiguousarray(xyz, dtype="<f4")
        require(xyz.nbytes == len(xyz) * 36, "native ABI stride")
        ok = self.lib.nyc_world_set_surveyed_physics_cell(
            self.handle, *key, None, 0, C.c_void_p(xyz.ctypes.data), len(xyz))
        require(ok == 1, f"native terrain admission rejected {key} ({len(xyz)} faces)")
        self.installed.add(key)
        r = self.memory(key)
        require(r.present == 1 and r.groundCount == len(xyz) and
                r.groundBytes >= len(xyz)*36 and r.binMemberships >= len(xyz),
                f"native receipt mismatch {key}")
        return {
            "groundCount": int(r.groundCount),
            "binMemberships": int(r.binMemberships),
            "groundBytes": int(r.groundBytes),
            "binBytes": int(r.binBytes),
            "cellBytes": int(r.cellBytes),
        }

    def remove(self, key):
        require(key in self.installed, "unknown native cell release")
        self.lib.nyc_world_remove_physics_cell(self.handle, *key)
        self.installed.remove(key)
        require(self.memory(key).present == 0, "native release still present")

    def height(self, x, z):
        h = C.c_double(-9999)
        code = self.lib.nyc_world_actor_ground(self.handle, x, z, C.byref(h))
        return int(code), float(h.value)


class Mesh:
    def __init__(self, root, row):
        self.key = int(row["x"]), int(row["z"])
        x, z = self.key
        require(row["file"] == f"{x}_{z}.adp", "native source filename")
        self.raw = read_bytes(root / row["file"], row["bytes"], row["sha256"],
                              8*1024*1024)
        self.vertices, self.triangles = decode(self.raw, x, z)
        require(len(self.vertices) == row["vertices"] and
                len(self.triangles) == row["triangles"], "native source counts")
        self.xyz = self.vertices[self.triangles].astype(np.float64)
        _, ij = triangle_domains(self.vertices[:, [0,2]], self.triangles)
        codes = ij[:,1]*64 + ij[:,0]
        self.order = np.argsort(codes, kind="stable")
        self.offsets = np.searchsorted(codes[self.order], np.arange(4097))
        require(np.all(np.diff(self.offsets) > 0), "native source uncovered square")

    def reference(self, u, v):
        require(0 <= u <= 64 and 0 <= v <= 64, "reference query extent")
        code = min(63, int(v))*64 + min(63,int(u))
        xyz = self.xyz[self.order[self.offsets[code]:self.offsets[code+1]]]
        a = xyz[:,1] - xyz[:,0]
        b = xyz[:,2] - xyz[:,0]
        x = u - xyz[:,0,0]
        z = v - xyz[:,0,2]
        det = a[:,0]*b[:,2]-a[:,2]*b[:,0]
        k = (x*b[:,2]-z*b[:,0])/det
        l = (a[:,0]*z-a[:,2]*x)/det
        inside = (k >= -1e-9) & (l >= -1e-9) & (k+l <= 1+1e-9)
        require(inside.any(), f"reference hole {self.key}:{u},{v}")
        heights = xyz[:,0,1]+a[:,1]*k+b[:,1]*l
        values = heights[inside]
        require(np.ptp(values) <= 1e-7, "reference overlapping surface")
        return float(values.max())


def verify_probe(world, mesh, u, v):
    x,z = mesh.key
    expected = mesh.reference(u,v)
    status, actual = world.height(x*64+u,z*64+v)
    require(status == 2, f"native ground unavailable {mesh.key}:{u},{v}")
    error = abs(actual-expected)
    require(np.isfinite(error) and error <= .00002,
            f"native/render height difference {mesh.key}:{u},{v} = {error}")
    return error


def run(root, library, output):
    started = time.monotonic()
    manifest = read_json(root/"recovery.json")
    require(manifest["schema"] == SCHEMA and
            manifest["status"] == "candidate-not-active", "native source manifest")
    rows = {(r["x"],r["z"]):r for r in manifest["cells"]}
    require(len(rows)==len(manifest["cells"])==81 and
            set(rows)=={(x,z) for x in range(-4,5) for z in range(-4,5)},
            "native full candidate extent")
    expected = {r["file"] for r in rows.values()}
    require({p.name for p in root.glob("*.adp")} == expected, "native source file coverage")
    results = []
    signatures = {}
    probe_count = 0
    max_error = 0.
    rng = np.random.default_rng(1515)
    with NativeWorld(library) as world:
        for key,row in sorted(rows.items()):
            mesh = Mesh(root,row)
            signatures[key] = seam_signature(mesh.vertices,mesh.triangles)
            begin = time.monotonic()
            receipt = world.install(key,mesh)
            elapsed = time.monotonic()-begin
            # All 64 spatial bins, plus seeded off-grid points and exact
            # integer points away from the upper boundary of the chunk.
            points = [(x*8+4,z*8+4) for x in range(8) for z in range(8)]
            points.extend(map(tuple,rng.uniform(.001,63.999,size=(64,2))))
            points.extend((float(x),float(z)) for x in (0,16,32,48,63)
                          for z in (0,16,32,48,63))
            err = max(verify_probe(world,mesh,u,v) for u,v in points)
            probe_count += len(points)
            max_error = max(max_error,err)
            world.remove(key)
            code,_ = world.height(key[0]*64+32,key[1]*64+32)
            require(code == 0, "unloaded native terrain falsely reports ground")
            results.append(dict(x=key[0],z=key[1],classification=row["classification"],
                                sourceSHA256=row["sha256"],heightProbes=len(points),
                                maximumHeightError=err,nativeInstallSeconds=elapsed,**receipt))
        seams = check_seams(signatures)
        require(seams == 144, "native full seam coverage")
        # Exercise the same physical border from two simultaneous native
        # cells, including exact boundary ownership and both nearby sides.
        # Choose held/approved and highest-density pairs in each direction.
        pairs = []
        for axis in (0,1):
            choices = []
            for key,row in rows.items():
                other = (key[0]+(axis==0),key[1]+(axis==1))
                if other not in rows:
                    continue
                a,b = row,rows[other]
                changed = a["classification"]!="approved-reused" or b["classification"]!="approved-reused"
                choices.append((changed,a["triangles"]+b["triangles"],key,other))
            choices.sort(reverse=True)
            pairs.extend((axis,k,n) for _,_,k,n in choices[:4])
        seam_probes = 0
        for axis,a,b in pairs:
            first,second = Mesh(root,rows[a]),Mesh(root,rows[b])
            world.install(a,first)
            world.install(b,second)
            for s in np.linspace(.25,63.75,65):
                p = (63.999,s) if axis==0 else (s,63.999)
                q = (.001,s) if axis==0 else (s,.001)
                exact = (0,s) if axis==0 else (s,0)
                max_error=max(max_error,verify_probe(world,first,*p),
                              verify_probe(world,second,*q),verify_probe(world,second,*exact))
                first_edge = (64,s) if axis==0 else (s,64)
                require(abs(first.reference(*first_edge)-second.reference(*exact))<=1e-7,
                        "paired native source boundary mismatch")
                seam_probes+=3
            world.remove(b)
            world.remove(a)
        require(not world.installed, "native test leaked cells")
    require(len(results)==81 and probe_count==81*153,"native probe coverage")
    report=dict(schema="nyc-v15-source-bounded-native.v1",status="diagnostic-only",
                sourceRecoverySHA256=sha((root/"recovery.json").read_bytes()),
                nativeAcceptedCells=len(results),sourceSeams=seams,
                pairedNativeSeams=len(pairs),heightProbes=probe_count,
                seamHeightProbes=seam_probes,maximumNativeMeshHeightError=max_error,
                peakGroundTriangles=max(r["groundCount"] for r in results),
                peakCellAllocation=max(r["groundBytes"]+r["binBytes"]+r["cellBytes"] for r in results),
                peakBinMemberships=max(r["binMemberships"] for r in results),
                elapsedSeconds=time.monotonic()-started,rows=results,
                limitations=["actual native contact installation; no obstacle or building layers",
                             "CPU fixture only; not an Apple simulator or A15 performance result",
                             "no main-world activation"])
    output.parent.mkdir(parents=True,exist_ok=True)
    output.write_text(json.dumps(report,separators=(",",":"),allow_nan=False))
    print(json.dumps({k:v for k,v in report.items() if k!="rows"}))


if __name__=="__main__":
    parser=argparse.ArgumentParser()
    for n in ("root","library","output"):
        parser.add_argument(n,type=Path)
    args=parser.parse_args()
    run(args.root,args.library,args.output)
