"""Independent fixtures for the regional page transport.

Run with Python stdlib only. --swift-fixture writes a tiny cross-language
candidate and expected original bytes for the Apple decoder harness.
No real world activation and no game package are produced.
"""
from __future__ import annotations

import argparse
from collections import Counter
import json
from pathlib import Path
import random
import struct
import tempfile
import unittest
import zlib

import v15_regional_page_storage as codec


def encoded_json(value):
    return json.dumps(value, sort_keys=True, separators=(",", ":")).encode()


def make_page(x=2, z=3, ordinal=0, triangles=400, vertices=600,
              seed=0, random_records=False):
    rng = random.Random(seed)
    header = codec.PAGE.pack(b"NYCFC001", x, z, ordinal, triangles, vertices, 0)
    # This tests byte transport, not geometry admission. Include signed zero
    # and varied low/high words, so lossy quantization cannot pass replay.
    if random_records:
        body = rng.randbytes(20*vertices + 16*triangles)
    else:
        v = b"".join(struct.pack("<IIIII", i*17, 0x80000000 if i % 2 else 0,
                                 i//4, 0x3F800000, i*3)
                     for i in range(vertices))
        indices = b"".join(struct.pack("<HHH", (i*3) % vertices,
                                        (i*3+1) % vertices, (i*3+2) % vertices)
                           for i in range(triangles))
        faces = b"".join(struct.pack("<II", 0x42F60000+i % 3, 0xC007FC00)
                         for i in range(triangles))
        materials = b"".join(struct.pack("<H", i % 4) for i in range(triangles))
        body = v + indices + faces + materials
    return header + body


def fake_source(root, raw_pages):
    """Create a manifest with real SHA pins, full 576-cell census."""
    root.mkdir()
    raw_path = root / "pages.bin"
    materials = b'["transport fixture only"]'
    (root / "materials.json").write_bytes(materials)
    groups = {}
    for raw in raw_pages:
        _, x, z, ordinal, n, k, _ = codec.PAGE.unpack_from(raw)
        groups.setdefault((x, z), []).append((ordinal, n, k, raw))
    totals = Counter()
    cells = []
    offset = 0
    with raw_path.open("wb") as stream:
        for x in range(24):
            for z in range(24):
                group = groups.get((x, z))
                if not group:
                    cells.append(dict(x=x, z=z, status="review", reason="fixture held"))
                    totals["reviewCells"] += 1
                    continue
                cursor = vertices = cell_bytes = 0
                pages = []
                for ordinal, n, k, raw in sorted(group):
                    pages.append(dict(page=ordinal, firstTriangle=cursor,
                                      triangles=n, vertices=k, bytes=len(raw),
                                      offset=offset, sha256=codec.sha(raw)))
                    stream.write(raw)
                    offset += len(raw)
                    cursor += n
                    vertices += k
                    cell_bytes += len(raw)
                cells.append(dict(x=x, z=z, status="classified-candidate",
                                  triangles=cursor, vertices=vertices, bytes=cell_bytes,
                                  sourceBytes=cursor*86, contactCandidates=cursor, pages=pages))
                totals.update(cells=1, triangles=cursor, vertices=vertices,
                              bytes=cell_bytes, sourceBytes=cursor*86,
                              contactCandidates=cursor, pages=len(pages))
    manifest = dict(schema="nyc-v15-regional-face-pages.v1",
                    status="render-candidate-not-active", sector="se",
                    runtimeQualifiedCells=[], sourceRoadSHA256="a"*64,
                    sourceTerrainSHA256="b"*64, vertexBytes=20, faceBytes=8,
                    indexBytes=2, materialBytes=2, cellMeters=64,
                    materialTableSHA256=codec.sha(materials), cells=cells,
                    totals=dict(totals), byteCount=offset)
    raw_manifest = encoded_json(manifest)
    proof = dict(schema="nyc-v15-regional-face-verification.v1",
                 status="exact-render-bytes-verified", sector="se",
                 runtimeQualifiedCells=[], sourceFaceSHA256=codec.sha(raw_manifest),
                 sourceRoadSHA256="a"*64, sourceTerrainSHA256="b"*64,
                 totals=dict(totals))
    raw_proof = encoded_json(proof)
    (root / "regional-face-pages.json").write_bytes(raw_manifest)
    (root / "verification.json").write_bytes(raw_proof)
    pin = (codec.sha(raw_manifest), codec.sha(raw_proof), len(raw_pages), offset)
    return codec.open_source(root, "se", pin=pin)


def fixture_pages():
    return [make_page(2, 3, 0), make_page(2, 3, 1, 32, 36, 17, True),
            make_page(8, 9, 0, 16000, 48000),
            make_page(8, 9, 1, 1, 3, 31, True)]


class StorageTests(unittest.TestCase):
    def test_transpose_inverse_and_exact_record_layout(self):
        for n, k in [(1, 1), (1, 3), (10, 30), (257, 511), (16000, 48000)]:
            for random_records in (False, True):
                data = make_page(triangles=n, vertices=k,
                                 seed=n, random_records=random_records)
                transposed = codec.transpose(data)
                self.assertEqual(transposed[:32], data[:32])
                self.assertEqual(len(transposed), len(data))
                # Independent direct indexing verifies the forward layout.
                for start, end, count, stride in codec.regions(n, k):
                    for field in range(stride):
                        for row in {0, count//2, count-1}:
                            self.assertEqual(transposed[start+field*count+row],
                                             data[start+row*stride+field])
                self.assertEqual(codec.untranspose(transposed), data)

    def test_all_modes_and_size_fallback(self):
        raw = make_page()
        for mode, payload in [(codec.RAW, raw), (codec.DEFLATE, codec.deflate(raw)),
                              (codec.TRANSPOSE, codec.deflate(codec.transpose(raw)))]:
            self.assertEqual(codec.decode(mode, payload, len(raw)), raw)
        mode, stored = codec.choose(raw)
        self.assertLess(len(stored), len(raw))
        self.assertEqual(len(stored), min(len(raw), len(codec.deflate(raw)),
                                         len(codec.deflate(codec.transpose(raw)))))
        random_page = make_page(triangles=1, vertices=3, seed=2026, random_records=True)
        mode, stored = codec.choose(random_page)
        self.assertEqual(codec.decode(mode, stored, len(random_page)), random_page)

    def test_invalid_deflate_and_page_identity(self):
        raw = make_page()
        encoded = codec.deflate(raw)
        for bad in (encoded[:-1], encoded + b"junk", b"\x00", b""):
            with self.assertRaises(ValueError):
                codec.decode(codec.DEFLATE, bad, len(raw))
        for size in (len(raw)-1, len(raw)+1, codec.MAX_PAGE+1):
            with self.assertRaises(ValueError):
                codec.decode(codec.DEFLATE, encoded, size)
        with self.assertRaises(ValueError):
            codec.decode(99, encoded, len(raw))
        with self.assertRaises(ValueError):
            codec.untranspose(raw[:-1])
        corrupted = bytearray(raw)
        corrupted[28] = 1
        with self.assertRaises(ValueError):
            codec.transpose(corrupted)

    def test_full_candidate_and_reverse_replay(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            source = fake_source(root / "raw", fixture_pages())
            output = root / "candidate"
            result = codec.build(source, output)
            self.assertTrue(result["packed"])
            self.assertEqual(result["pages"], 4)
            self.assertEqual(result["reverseReads"], 4)
            self.assertEqual(result["logicalSHA256"],
                             codec.sha((source.root/"pages.bin").read_bytes()))
            self.assertEqual(result["storedBytes"], (output/"pages.bin").stat().st_size)
            self.assertGreater(result["storedSavingsBytes"], 0)
            self.assertEqual(result["archiveSavingsBytes"],
                             result["oldZIPPayloadBytes"]-result["newZIPPayloadBytes"])
            self.assertFalse(result["actualIPA"])
            self.assertEqual(result["runtimeQualifiedCells"], [])
            self.assertEqual(codec.verify(source, output)["logicalSHA256"], result["logicalSHA256"])
            with self.assertRaises(ValueError):
                codec.build(source, output)
            self.assertFalse((source.root/"storage-receipt.json").exists())

    def test_whole_file_raw_fallback(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            source = fake_source(root/"raw", [make_page(triangles=1, vertices=1,
                                                        seed=21, random_records=True)])
            result = codec.build(source, root/"candidate")
            self.assertFalse(result["packed"])
            self.assertEqual(result["storedBytes"], result["logicalBytes"])
            self.assertEqual((root/"candidate"/"pages.bin").read_bytes(),
                             (root/"raw"/"pages.bin").read_bytes())

    def test_bad_container_header_table_and_payload(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            source = fake_source(root/"raw", fixture_pages())
            output = root/"candidate"
            codec.build(source, output)
            good = (output/"pages.bin").read_bytes()
            path = output/"pages.bin"
            for offset in (0, 8, 16, 20, 24, 56, 64, 72, 80, 84, 88, 92):
                damaged = bytearray(good)
                damaged[offset] ^= 1
                path.write_bytes(damaged)
                with self.assertRaises(ValueError, msg=f"corruption at {offset}"):
                    codec.Reader(path, source)
            for bad in (good[:-1], good+b"x"):
                path.write_bytes(bad)
                with self.assertRaises(ValueError):
                    codec.Reader(path, source)
            path.write_bytes(good)
            reader = codec.Reader(path, source)
            first = reader.rows[source.pages[0].offset]
            damaged = bytearray(good)
            damaged[first.stored_offset+first.stored_size//2] ^= 0x80
            path.write_bytes(damaged)
            with self.assertRaises((ValueError, zlib.error)):
                codec.verify(source, output)
            path.write_bytes(good)
            self.assertEqual(codec.verify(source, output)["pages"], 4)

    def test_metadata_integrity_and_source_unchanged(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            source = fake_source(root/"raw", fixture_pages())
            prior = {p.name: codec.sha(p.read_bytes()) for p in source.root.iterdir()}
            output = root/"candidate"
            codec.build(source, output)
            self.assertEqual(prior, {p.name: codec.sha(p.read_bytes())
                                    for p in source.root.iterdir()})
            for name in ("regional-face-pages.json", "verification.json", "materials.json"):
                path = output/name
                original = path.read_bytes()
                path.write_bytes(original+b" ")
                with self.assertRaises(ValueError):
                    codec.verify(source, output)
                path.write_bytes(original)
            with self.assertRaises(ValueError):
                codec.build(source, source.root/"nested")
            with self.assertRaises(ValueError):
                codec.open_source(source.root, "se",
                                  ("0"*64, "0"*64, 4, source.size))

    def test_independent_read_order_and_missing_span(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            source = fake_source(root/"raw", fixture_pages())
            output = root/"candidate"
            codec.build(source, output)
            reader = codec.Reader(output/"pages.bin", source)
            with reader.path.open("rb") as stream:
                for page in [source.pages[2], source.pages[0], source.pages[3],
                             source.pages[1], source.pages[0]]:
                    self.assertEqual(codec.sha(reader.read(stream, page)), page.digest)
                p = source.pages[0]
                bad = codec.PageIdentity(p.x, p.z, p.ordinal, p.triangles,
                                         p.vertices, p.offset+1, p.size, p.digest)
                with self.assertRaises(ValueError):
                    reader.read(stream, bad)

    def test_maximum_extent_and_duplicate_json_rejection(self):
        self.assertEqual(len(make_page(triangles=16000, vertices=48000)),
                         codec.MAX_PAGE)
        with self.assertRaises(ValueError):
            codec.parse_json(b'{"a":1,"a":2}')
        with self.assertRaises(ValueError):
            codec.parse_json(b'{"a":NaN}')
        with self.assertRaises(ValueError):
            codec.integer(True, 0, 1, "bool not integer")


def swift_fixture(root):
    root = Path(root)
    root.mkdir(parents=True)
    source = fake_source(root/"raw", fixture_pages())
    result = codec.build(source, root/"candidate")
    if not result["packed"]:
        raise ValueError("cross-language fixture must exercise compressed container")
    # Separate explicit mode fixtures exercise both codecs even if the
    # producer's minimum-size choice happens to prefer only one.
    raw = fixture_pages()[0]
    (root/"mode-original.bin").write_bytes(raw)
    (root/"mode-transposed.bin").write_bytes(codec.transpose(raw))
    (root/"mode-deflate.bin").write_bytes(codec.deflate(raw))
    (root/"mode-transpose-deflate.bin").write_bytes(codec.deflate(codec.transpose(raw)))
    (root/"spans.json").write_text(json.dumps(dict(
        digest=source.digest, logicalBytes=source.size,
        spans=[dict(offset=p.offset, bytes=p.size) for p in source.pages])))
    print("SWIFT_PAGE_STORAGE_FIXTURE", result["logicalSHA256"])


if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("--swift-fixture", type=Path)
    args = p.parse_args()
    if args.swift_fixture:
        swift_fixture(args.swift_fixture)
    else:
        unittest.main(argv=[__file__], verbosity=2)
