"""Independent terrain transport tests, including native cross-language inputs."""
from __future__ import annotations

import argparse
from collections import Counter
import json
from pathlib import Path
import random
import struct
import tempfile
import unittest

import v15_regional_page_storage as codec
from v15_regional_terrain_storage import (
    DOMAIN, INHERITED, PARENT_PIN, open_terrain,
)


def json_bytes(value):
    return json.dumps(value, sort_keys=True, separators=(",", ":")).encode()


def terrain_mesh(key, spacing=1, random_height=False):
    x, z = key
    width = 64//spacing+1
    points = bytearray()
    indices = bytearray()
    rng = random.Random((x+24)*48+z+24)
    for j in range(width):
        for i in range(width):
            y = rng.randrange(-1000, 1000)/100 if random_height else 20+(i+j)/128
            points.extend(struct.pack("<fff", i*spacing, y, j*spacing))
    for j in range(width-1):
        for i in range(width-1):
            a = j*width+i
            b = a+1
            c = a+width
            d = c+1
            indices.extend(struct.pack("<IIIIII", a,d,b,a,c,d))
    return (codec.TERRAIN_HEADER.pack(b"NYCADP01",x,z,width*width,
                                     2*(width-1)**2) +
            points + indices)


def fixture(root):
    root.mkdir(parents=True)
    keys = sorted(INHERITED | {(6,0),(6,1),(-6,0)})
    held = [dict(x=6,z=2,reason="no-complete-source-quad")]
    absent = [list(key) for key in sorted(DOMAIN-set(keys)-{(6,2)})]
    rows, raw_pages, offset = [], [], 0
    totals = Counter()
    for key in keys:
        raw = terrain_mesh(key, 8 if key in INHERITED else 1)
        _, x, z, vertices, triangles = codec.TERRAIN_HEADER.unpack_from(raw)
        inherited = key in INHERITED
        rows.append(dict(x=x,z=z,status="inherited" if inherited else "survey-plane",
                         offset=offset,bytes=len(raw),vertices=vertices,triangles=triangles,
                         sourceQuads=4096,sha256=codec.sha(raw),
                         sourceTileSHA256="c"*64,maximumInheritedDisplacement=0))
        totals.update(vertices=vertices,triangles=triangles)
        raw_pages.append(raw)
        offset += len(raw)
    totals.update(inherited=110,generated=3)
    manifest = dict(schema="nyc-v15-regional-terrain-mesh.v1",
                    status="terrain-candidate-not-active",verticalDatum="NAVD88",
                    sourceIndexSHA256="a"*64,sourceParentSHA256=PARENT_PIN,
                    cellMeters=64,sourceSpacingMeters=1,requestedCells=2304,
                    indexedSurveyCells=len(rows)+1,geometryCells=len(rows),
                    inheritedCells=110,byteCount=offset,rows=rows,held=held,absent=absent,
                    runtimeQualifiedCells=[],roadQualifiedCells=[],summary=dict(totals))
    manifest_data = json_bytes(manifest)
    proof = dict(schema="nyc-v15-regional-terrain-verification.v1",
                 status="terrain-only-verified",sourceMeshSHA256=codec.sha(manifest_data),
                 geometryCells=len(rows),heldCells=1,absentCells=len(absent),
                 verifiedSeams=0,maximumSourceDisplacement=0,
                 runtimeQualifiedCells=[],summary=dict(totals))
    proof_data = json_bytes(proof)
    (root/"regional-mesh.json").write_bytes(manifest_data)
    (root/"verification.json").write_bytes(proof_data)
    (root/"mesh.bin").write_bytes(b"".join(raw_pages))
    return open_terrain(root,(codec.sha(manifest_data),codec.sha(proof_data)))


def repin(root, manifest, proof):
    data = json_bytes(manifest)
    proof["sourceMeshSHA256"] = codec.sha(data)
    proof_data = json_bytes(proof)
    (root/"regional-mesh.json").write_bytes(data)
    (root/"verification.json").write_bytes(proof_data)
    return codec.sha(data),codec.sha(proof_data)


class TerrainTests(unittest.TestCase):
    def test_exact_terrain_abi(self):
        for key in [(-24,-24),(-1,0),(0,0),(23,23)]:
            for spacing in [1,2,8,64]:
                for random_height in [False,True]:
                    raw = terrain_mesh(key,spacing,random_height)
                    converted = codec.transpose(raw)
                    header, arrays = codec.layout(raw)
                    self.assertEqual(header,24)
                    self.assertEqual(converted[:header],raw[:header])
                    for start,end,count,stride in arrays:
                        for field in range(stride):
                            for row in {0,count//2,count-1}:
                                self.assertEqual(converted[start+field*count+row],
                                                 raw[start+row*stride+field])
                    self.assertEqual(codec.untranspose(converted),raw)
                    mode,payload = codec.choose(raw)
                    self.assertEqual(codec.decode(mode,payload,len(raw)),raw)

    def test_retained_source_and_compact_replay(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp)
            source=fixture(root/"raw")
            self.assertEqual(len(source.pages),113)
            self.assertEqual(source.sector,"terrain")
            self.assertEqual(source.payload_name,"mesh.bin")
            self.assertEqual(len([p for p in source.pages if p.key in INHERITED]),110)
            original=(source.root/"mesh.bin").read_bytes()
            result=codec.build(source,root/"candidate")
            self.assertTrue(result["packed"])
            self.assertEqual(result["logicalSHA256"],codec.sha(original))
            self.assertEqual(result["pages"],113)
            self.assertEqual(result["reverseReads"],113)
            self.assertLess(result["storedBytes"],len(original))
            self.assertEqual(result["archiveSavingsBytes"],
                             result["oldZIPPayloadBytes"]-result["newZIPPayloadBytes"])
            self.assertEqual(result["runtimeQualifiedCells"],[])
            self.assertFalse(result["actualIPA"])
            for name,data in source.metadata:
                self.assertEqual((root/"candidate"/name).read_bytes(),data)
            self.assertEqual((source.root/"mesh.bin").read_bytes(),original)

    def test_independent_manifest_and_census_rejections(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp)/"source"
            source=fixture(root)
            manifest=codec.parse_json(source.manifest)
            proof=codec.parse_json(source.verification)
            mutations=[
                lambda m:m.update(verticalDatum="other"),
                lambda m:m.update(runtimeQualifiedCells=[{"x":0,"z":0}]),
                lambda m:m.update(roadQualifiedCells=[{"x":0,"z":0}]),
                lambda m:m.update(inheritedCells=109),
                lambda m:m["rows"][0].update(offset=1),
                lambda m:m["rows"][0].update(vertices=393217),
                lambda m:next(row for row in m["rows"] if row["status"]=="inherited").update(sourceQuads=1),
                lambda m:next(row for row in m["rows"] if row["status"]=="inherited").update(status="survey-plane"),
                lambda m:m["rows"][0].update(maximumInheritedDisplacement=.2),
                lambda m:m["rows"][0].update(sha256="z"*64),
                lambda m:m["absent"].append([0,0]),
                lambda m:m["held"][0].update(reason="unknown"),
                lambda m:m["held"][0].update(x=0,z=0),
                lambda m:m["summary"].update(triangles=1),
                lambda m:m.update(byteCount=source.size+1),
            ]
            for index,mutate in enumerate(mutations):
                m=codec.parse_json(source.manifest)
                v=codec.parse_json(source.verification)
                mutate(m)
                v["summary"]=m["summary"]
                pins=repin(root,m,v)
                with self.subTest(mutation=index):
                    with self.assertRaises(ValueError):
                        open_terrain(root,pins)
            repin(root,manifest,proof)
            self.assertEqual(open_terrain(root,(source.digest,codec.sha(source.verification))).size,
                             source.size)
            with self.assertRaises(ValueError):
                open_terrain(root) # fixture never qualifies actual source

    def test_corruption_and_bounds(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp)
            source=fixture(root/"raw")
            output=root/"candidate"
            codec.build(source,output)
            p=output/"mesh.bin"
            good=p.read_bytes()
            for at in (0,8,16,20,24,56,64,72,80,84,88,92):
                damaged=bytearray(good)
                damaged[at]^=1
                p.write_bytes(damaged)
                with self.assertRaises(ValueError):
                    codec.Reader(p,source)
            for damaged in (good[:-1],good+b"x"):
                p.write_bytes(damaged)
                with self.assertRaises(ValueError):
                    codec.Reader(p,source)
            p.write_bytes(good)
            raw=source.root/"mesh.bin"
            data=bytearray(raw.read_bytes())
            data[24]^=1
            raw.write_bytes(data)
            with self.assertRaises(ValueError):
                codec.verify(source,output)

    def test_geometry_header_rejected_without_quantization(self):
        raw=terrain_mesh((0,0),64)
        for at in (0,16,20):
            damaged=bytearray(raw)
            damaged[at]^=0x80
            with self.assertRaises(ValueError):
                codec.transpose(damaged)
        with self.assertRaises(ValueError):
            codec.untranspose(raw[:-1])
        page=terrain_mesh((0,0),1,True)
        self.assertEqual(codec.untranspose(codec.transpose(page)),page)


def write_native_fixture(root):
    root=Path(root)
    root.mkdir(parents=True)
    source=fixture(root/"raw")
    result=codec.build(source,root/"candidate")
    if not result["packed"]:
        raise ValueError("native terrain fixture must be compact")
    (root/"pins.json").write_text(json.dumps(dict(
        manifest=source.digest,verification=codec.sha(source.verification),
        logicalBytes=source.size,storedBytes=result["storedBytes"],
        cells=[dict(x=p.x,z=p.z,offset=p.offset,bytes=p.size) for p in source.pages])))
    print("V15_TERRAIN_FIXTURE",result["logicalSHA256"])


if __name__=="__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("--swift-fixture",type=Path)
    args=parser.parse_args()
    if args.swift_fixture:
        write_native_fixture(args.swift_fixture)
    else:
        unittest.main(argv=[__file__],verbosity=2)
