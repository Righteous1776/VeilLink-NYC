#!/usr/bin/env python3
"""Lossless, page-addressed transport for retained V15 road visual packs.

The authenticated NYCFC001 page manifest and every decoded page stay
unchanged. This candidate changes disk representation only. It is not a
world admission, a game IPA, or a release acceptance receipt.

NYCRPG01, little endian:
  header <8sQII32sQ> (64 bytes):
    magic, original byte count, page count, table stride, manifest SHA256, 0
  rows <QQIIII> (32 bytes):
    logical offset, stored offset, logical length, stored length, mode, 0
  contiguous payloads, no padding or trailing data
Modes 0 = raw; 1 = raw DEFLATE; 2 = field-byte transpose + raw DEFLATE.
The entire original file remains the fallback when container overhead
would not yield a smaller file. No external decoder at runtime.
"""
from __future__ import annotations

import argparse
from collections import Counter
from dataclasses import dataclass
import hashlib
import json
import os
from pathlib import Path
import shutil
import stat
import struct
import tempfile
import zlib

MAGIC = b"NYCRPG01"
HEADER = struct.Struct("<8sQII32sQ")
ENTRY = struct.Struct("<QQIIII")
PAGE = struct.Struct("<8siiIIII")
RAW, DEFLATE, TRANSPOSE = range(3)
MAX_PAGE = 32 + 16000 * 76
MAX_TERRAIN_PAGE = 8 * 1024 * 1024
TERRAIN_HEADER = struct.Struct("<8siiII")
MAX_PAGES = 576 * 17
MAX_LOGICAL = 640 * 1024 * 1024
MAX_MANIFEST = 16 * 1024 * 1024
MAX_MATERIAL = 8 * 1024 * 1024
CHUNK = 1024 * 1024
PINS = {
    "nw": ("979aa4963443ec251aef49423d9b5126a8fc8a5b601e7855b14e62f42e682a08",
           "97d4568e3a09401262ce729139709cf25afc183967c41386979ce0fcd36e5df3",
           1535, 532218216),
    "ne": ("4729b66375aff4abbf89b8f9a37a0c5787099736cd2666edacd65619d44741c3",
           "2a3819be8a79a93c1578bbbbd57ec68a28f56f845181695251a456a839328d20",
           1381, 476860904),
    "sw": ("354e78fb23d1c4ccdeb0601ed60f29a15afa60f6c30e604e92b3d7d1406dcc91",
           "26bd215b0792949e1a88c7b2b5560a0bc48df9595c8d9851f4de5684f4e48e6a",
           1591, 553206212),
    "se": ("d2f3b27a1972f85f948ec8eb03568a3601883da2e08813cd05d742ca5156b526",
           "3b629b10b08ff0ab388615b4d194636ed2cb94bea7dd2071a3a9fb10c8a48144",
           1390, 474814612),
}


def need(condition, message):
    if not condition:
        raise ValueError(message)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def valid_digest(value):
    return isinstance(value, str) and len(value) == 64 and all(
        char in "0123456789abcdef" for char in value)


def regular(path, maximum, exact=None):
    info = path.lstat()
    need(stat.S_ISREG(info.st_mode), f"not a regular file: {path.name}")
    need(0 < info.st_size <= maximum, f"file extent: {path.name}")
    need(exact is None or info.st_size == exact, f"unexpected extent: {path.name}")
    return info.st_size


def bounded(path, maximum, digest=None):
    size = regular(path, maximum)
    data = path.read_bytes()
    need(len(data) == size, f"short file: {path.name}")
    need(digest is None or sha(data) == digest, f"digest: {path.name}")
    return data


def unique_pairs(pairs):
    result = {}
    for key, value in pairs:
        need(key not in result, "duplicate JSON key")
        result[key] = value
    return result


def parse_json(data):
    def invalid_constant(value):
        raise ValueError("non-finite JSON constant: " + value)
    return json.loads(data, object_pairs_hook=unique_pairs,
                      parse_constant=invalid_constant)


def integer(value, low, high, label):
    need(type(value) is int and low <= value <= high, label)
    return value


def read_exact(stream, count):
    need(0 < count <= max(MAX_TERRAIN_PAGE, MAX_PAGES * ENTRY.size, HEADER.size),
         "bounded read")
    data = stream.read(count)
    need(len(data) == count, "truncated read")
    return data


def deflate(data):
    encoder = zlib.compressobj(6, zlib.DEFLATED, -15)
    return encoder.compress(data) + encoder.flush()


def inflate(data, expected):
    need(0 < len(data) < expected <= MAX_TERRAIN_PAGE, "compressed extent")
    decoder = zlib.decompressobj(-15)
    output = decoder.decompress(data, expected + 1)
    need(len(output) == expected and decoder.eof and
         not decoder.unused_data and not decoder.unconsumed_tail,
         "DEFLATE exact frame")
    return output


@dataclass(frozen=True)
class PageIdentity:
    x: int
    z: int
    ordinal: int
    triangles: int
    vertices: int
    offset: int
    size: int
    digest: str

    def validate(self, data):
        need(len(data) == self.size, "logical page extent")
        need(sha(data) == self.digest, "logical page SHA256")
        header = PAGE.unpack_from(data)
        need(header == (b"NYCFC001", self.x, self.z, self.ordinal,
                        self.triangles, self.vertices, 0), "page identity")


@dataclass(frozen=True)
class Source:
    root: Path
    sector: str
    manifest: bytes
    verification: bytes
    materials: bytes
    pages: tuple[PageIdentity, ...]
    size: int

    @property
    def digest(self):
        return sha(self.manifest)

    @property
    def payload_name(self):
        return "pages.bin"

    @property
    def metadata(self):
        return (("regional-face-pages.json", self.manifest),
                ("verification.json", self.verification),
                ("materials.json", self.materials))

    @property
    def checksum_name(self):
        return "regional-face-pages.sha256"


def open_source(root, sector, pin=None, *, raw_payload=True):
    root = Path(root)
    need(root.is_dir() and not root.is_symlink(), "source directory")
    expected_manifest, expected_proof, expected_pages, expected_bytes = (
        PINS[sector] if pin is None else pin)
    manifest = bounded(root / "regional-face-pages.json", MAX_MANIFEST,
                       expected_manifest)
    proof = bounded(root / "verification.json", 65536, expected_proof)
    m, v = parse_json(manifest), parse_json(proof)
    need(m["schema"] == "nyc-v15-regional-face-pages.v1" and
         m["status"] == "render-candidate-not-active" and m["sector"] == sector and
         m["runtimeQualifiedCells"] == [], "source manifest identity")
    need((m["vertexBytes"], m["faceBytes"], m["indexBytes"],
          m["materialBytes"], m["cellMeters"]) == (20, 8, 2, 2, 64),
         "page ABI")
    need(v["schema"] == "nyc-v15-regional-face-verification.v1" and
         v["status"] == "exact-render-bytes-verified" and v["sector"] == sector and
         v["sourceFaceSHA256"] == expected_manifest and
         v["sourceRoadSHA256"] == m["sourceRoadSHA256"] and
         v["sourceTerrainSHA256"] == m["sourceTerrainSHA256"] and
         v["totals"] == m["totals"] and v["runtimeQualifiedCells"] == [],
         "source verifier identity")
    need(valid_digest(m["materialTableSHA256"]), "material digest")
    materials = bounded(root / "materials.json", MAX_MATERIAL,
                        m["materialTableSHA256"])
    need(type(m["cells"]) is list and len(m["cells"]) == 576, "sector coverage")
    seen, pages, logical = set(), [], 0
    totals = Counter()
    for row in m["cells"]:
        x = integer(row["x"], -24, 23, "x")
        z = integer(row["z"], -24, 23, "z")
        need((x < 0) == (sector[1] == "w") and
             (z < 0) == (sector[0] == "n") and (x, z) not in seen,
             "sector membership")
        seen.add((x, z))
        if row["status"] == "review":
            need("pages" not in row and "triangles" not in row, "held cell")
            totals["reviewCells"] += 1
            continue
        need(row["status"] == "classified-candidate", "cell status")
        need(type(row["pages"]) is list and 1 <= len(row["pages"]) <= 17,
             "cell pages")
        cursor = vertices = cell_bytes = 0
        for ordinal, page in enumerate(row["pages"]):
            n = integer(page["triangles"], 1, 16000, "triangles")
            k = integer(page["vertices"], 1, min(48000, 3 * n), "vertices")
            size = 32 + 20 * k + 16 * n
            need(size <= MAX_PAGE and page["bytes"] == size and
                 page["page"] == ordinal and page["firstTriangle"] == cursor and
                 page["offset"] == logical and valid_digest(page["sha256"]),
                 "page sequence and extent")
            pages.append(PageIdentity(x, z, ordinal, n, k, logical,
                                      size, page["sha256"]))
            logical += size
            cell_bytes += size
            cursor += n
            vertices += k
        need(cursor == row["triangles"] and vertices == row["vertices"] and
             cell_bytes == row["bytes"] and cursor * 86 == row["sourceBytes"],
             "cell census")
        contacts = integer(row["contactCandidates"], 0, cursor, "contacts")
        totals.update(cells=1, triangles=cursor, vertices=vertices,
                      contactCandidates=contacts, bytes=cell_bytes,
                      sourceBytes=cursor * 86, pages=len(row["pages"]))
    need(dict(totals) == m["totals"] and len(pages) == expected_pages and
         logical == m["byteCount"] == expected_bytes and logical <= MAX_LOGICAL,
         "complete pinned census")
    if raw_payload:
        regular(root / "pages.bin", MAX_LOGICAL, exact=logical)
    else:
        need(regular(root / "pages.bin", MAX_LOGICAL)<=logical, "compact payload extent")
    return Source(root, sector, manifest, proof, materials, tuple(pages), logical)


def regions(n, k):
    # Header unchanged; each array is transposed independently. Record
    # widths follow the existing page ABI, not floating-point arithmetic.
    start = PAGE.size
    for count, stride in ((k, 20), (n, 6), (n, 8), (n, 2)):
        end = start + count * stride
        yield start, end, count, stride
        start = end


def layout(data):
    """Return the exact unchanged header and record arrays for either ABI."""
    need(len(data) >= TERRAIN_HEADER.size, "page header")
    if data[:8] == b"NYCFC001":
        need(len(data) >= PAGE.size, "road header")
        _, _, _, _, n, k, reserved = PAGE.unpack_from(data)
        need(reserved == 0 and 1 <= n <= 16000 and
             1 <= k <= min(48000, 3*n) and len(data) == 32+20*k+16*n,
             "road transpose extent")
        return PAGE.size, list(regions(n, k))
    if data[:8] == b"NYCADP01":
        _, _, _, vertices, triangles = TERRAIN_HEADER.unpack_from(data)
        need(1 <= vertices <= 393216 and 1 <= triangles <= 131072 and
             len(data) == 24+12*(vertices+triangles) <= MAX_TERRAIN_PAGE,
             "terrain transpose extent")
        split = 24 + 12*vertices
        return 24, [(24, split, vertices, 12),
                    (split, len(data), triangles, 12)]
    raise ValueError("unknown page ABI")


def transpose(data):
    header, arrays = layout(data)
    result = bytearray(data[:header])
    for start, end, count, stride in arrays:
        section = data[start:end]
        for field in range(stride):
            plane = section[field::stride]
            need(len(plane) == count, "transpose plane")
            result.extend(plane)
    return bytes(result)


def untranspose(data):
    # Independent inverse: place one plane into its exact original stride.
    header, arrays = layout(data)
    result = bytearray(len(data))
    result[:header] = data[:header]
    for start, end, count, stride in arrays:
        for field in range(stride):
            first = start + field * count
            result[start+field:end:stride] = data[first:first+count]
    return bytes(result)


def choose(data):
    candidates = ((RAW, data), (DEFLATE, deflate(data)),
                  (TRANSPOSE, deflate(transpose(data))))
    return min(candidates, key=lambda row: (len(row[1]), row[0]))


def decode(mode, stored, size):
    if mode == RAW:
        need(len(stored) == size, "raw page size")
        return stored
    need(mode in (DEFLATE, TRANSPOSE), "unknown codec")
    data = inflate(stored, size)
    return untranspose(data) if mode == TRANSPOSE else data


@dataclass(frozen=True)
class StoredPage:
    logical_offset: int
    stored_offset: int
    logical_size: int
    stored_size: int
    mode: int

    def encode(self):
        return ENTRY.pack(self.logical_offset, self.stored_offset,
                          self.logical_size, self.stored_size, self.mode, 0)


class Reader:
    """Read one bounded logical page, preserving original external pin."""
    def __init__(self, path, source):
        self.path = Path(path)
        self.source = source
        self.size = regular(self.path, MAX_LOGICAL)
        self.rows = {}
        if self.size == source.size:
            self.packed = False
            return
        need(HEADER.size < self.size < source.size, "container extent")
        self.packed = True
        with self.path.open("rb") as stream:
            magic, total, count, stride, digest, reserved = HEADER.unpack(
                read_exact(stream, HEADER.size))
            need(magic == MAGIC and total == source.size and
                 count == len(source.pages) and 1 <= count <= MAX_PAGES and
                 stride == ENTRY.size and digest.hex() == source.digest and
                 reserved == 0, "container identity")
            table = read_exact(stream, count * ENTRY.size)
            cursor = HEADER.size + len(table)
            for p, row in zip(source.pages, ENTRY.iter_unpack(table)):
                logical, physical, size, stored, mode, reserved = row
                need(logical == p.offset and size == p.size and physical == cursor and
                     reserved == 0 and mode in (RAW, DEFLATE, TRANSPOSE) and
                     0 < stored <= size and (mode == RAW) == (stored == size) and
                     cursor + stored <= self.size, "container row")
                self.rows[logical] = StoredPage(logical, physical, size, stored, mode)
                cursor += stored
            need(cursor == self.size, "container trailing bytes")

    def read(self, stream, page):
        if self.packed:
            row = self.rows.get(page.offset)
            need(row is not None and row.logical_size == page.size, "page lookup")
            stream.seek(row.stored_offset)
            data = decode(row.mode, read_exact(stream, row.stored_size), page.size)
        else:
            stream.seek(page.offset)
            data = read_exact(stream, page.size)
        page.validate(data)
        return data


def zip_payload(path):
    """Outer ZIP member payload (raw DEFLATE level 6 or STORE)."""
    total, compressed = 0, 0
    encoder = zlib.compressobj(6, zlib.DEFLATED, -15)
    with path.open("rb") as stream:
        while chunk := stream.read(CHUNK):
            total += len(chunk)
            compressed += len(encoder.compress(chunk))
        compressed += len(encoder.flush())
    return min(total, compressed)


def verify(source, candidate):
    candidate = Path(candidate)
    for name, expected in source.metadata:
        need(bounded(candidate / name, len(expected)) == expected,
             "candidate changed pinned metadata: " + name)
    reader = Reader(candidate / source.payload_name, source)
    original_hash, replay_hash = hashlib.sha256(), hashlib.sha256()
    modes = Counter()
    with (source.root / source.payload_name).open("rb") as original, \
            reader.path.open("rb") as encoded:
        for p in source.pages:
            raw = read_exact(original, p.size)
            p.validate(raw)
            reconstructed = reader.read(encoded, p)
            need(raw == reconstructed, "byte-for-byte replay")
            original_hash.update(raw)
            replay_hash.update(reconstructed)
            modes[reader.rows[p.offset].mode if reader.packed else RAW] += 1
        need(not original.read(1), "original trailing bytes")
        # Revisit pages in reverse order to check random access semantics.
        for p in reversed(source.pages):
            reader.read(encoded, p)
    need(original_hash.digest() == replay_hash.digest(), "whole logical SHA256")
    return dict(logicalSHA256=original_hash.hexdigest(), pages=len(source.pages),
                reverseReads=len(source.pages), modes={str(k): v for k, v in modes.items()},
                packed=reader.packed, storedBytes=reader.size)


def build(source, destination):
    destination = Path(destination)
    need(not destination.exists() and not destination.is_symlink(), "output exists")
    need(not destination.resolve().is_relative_to(source.root.resolve()),
         "output inside source")
    destination.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=destination.parent) as tmp:
        stage = Path(tmp) / "candidate"
        stage.mkdir()
        for name, data in source.metadata:
            (stage / name).write_bytes(data)
        (stage / source.checksum_name).write_text(source.digest + "\n")
        encoded = stage / source.payload_name
        table = []
        cursor = HEADER.size + len(source.pages)*ENTRY.size
        with (source.root / source.payload_name).open("rb") as original, encoded.open("wb") as out:
            out.write(HEADER.pack(MAGIC, source.size, len(source.pages), ENTRY.size,
                                  bytes.fromhex(source.digest), 0))
            out.write(bytes(len(source.pages)*ENTRY.size))
            for p in source.pages:
                raw = read_exact(original, p.size)
                p.validate(raw)
                mode, stored = choose(raw)
                need(decode(mode, stored, p.size) == raw, "producer replay")
                row = StoredPage(p.offset, cursor, p.size, len(stored), mode)
                table.append(row)
                out.write(stored)
                cursor += len(stored)
            need(not original.read(1), "source grew")
            out.seek(HEADER.size)
            for row in table:
                out.write(row.encode())
        if cursor >= source.size:
            shutil.copyfile(source.root / source.payload_name, encoded)
        receipt = verify(source, stage)
        old_zip = zip_payload(source.root / source.payload_name)
        new_zip = zip_payload(encoded)
        # Both measurements matter: an inner codec can shrink disk size
        # while making the outer distribution archive larger.
        receipt.update(schema="nyc-v15-regional-page-storage-candidate.v1",
                       sector=source.sector, sourceManifestSHA256=source.digest,
                       logicalBytes=source.size, oldZIPPayloadBytes=old_zip,
                       newZIPPayloadBytes=new_zip,
                       storedSavingsBytes=source.size-receipt["storedBytes"],
                       archiveSavingsBytes=old_zip-new_zip,
                       archiveImproved=new_zip < old_zip,
                       runtimeQualifiedCells=[], actualIPA=False)
        (stage / "storage-receipt.json").write_text(
            json.dumps(receipt, sort_keys=True, indent=2) + "\n")
        # Publish only after every original page has been independently read
        # and matched. The original archive remains untouched.
        os.rename(stage, destination)
    return receipt


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("destination", type=Path)
    parser.add_argument("sector", choices=sorted(PINS) + ["terrain"])
    parser.add_argument("--verify-only", action="store_true")
    args = parser.parse_args()
    if args.sector == "terrain":
        from v15_regional_terrain_storage import open_terrain
        source = open_terrain(args.source)
    else:
        source = open_source(args.source, args.sector)
    report = verify(source, args.destination) if args.verify_only else build(
        source, args.destination)
    print(json.dumps(report, sort_keys=True), flush=True)


if __name__ == "__main__":
    main()
