#!/usr/bin/env python3
"""Verify candidate against canonical raw assets before staging into unsigned builds."""
import hashlib
import json
import os
from pathlib import Path
import shutil
import struct
import sys
import zlib

BLOCK = 256 * 1024
MAGIC = b"NYCBLK01"

def need(ok, message):
    if not ok:
        raise ValueError(message)

def inventory(root):
    need(root.is_dir() and not root.is_symlink(), f"invalid directory: {root}")
    files = {}
    for p in root.iterdir():
        need(p.is_file() and not p.is_symlink(), f"unexpected asset: {p}")
        files[p.name] = p
    return files

def compare(a, b):
    with a.open("rb") as fa, b.open("rb") as fb:
        while True:
            raw = fa.read(BLOCK)
            need(raw == fb.read(BLOCK), f"asset mismatch: {a.name}")
            if not raw:
                break

def verify_packed(raw, packed, row):
    size = raw.stat().st_size
    count = (size + BLOCK - 1) // BLOCK
    sha = hashlib.sha256()
    with raw.open("rb") as f, packed.open("rb") as p:
        need(p.read(24) == struct.pack("<8sQII", MAGIC, size, BLOCK, count),
             f"header mismatch: {raw.name}")
        table = p.read(count * 16)
        need(len(table) == count * 16, "truncated block table")
        cursor = 24 + count * 16
        for offset, stored, plain in struct.iter_unpack("<QII", table):
            expected = f.read(BLOCK)
            need(offset == cursor and plain == len(expected) and 0 < stored <= plain,
                 f"invalid block: {raw.name}")
            encoded = p.read(stored)
            need(len(encoded) == stored, "truncated block")
            if stored == plain:
                decoded = encoded
            else:
                decoder = zlib.decompressobj(-15)
                decoded = decoder.decompress(encoded, plain + 1)
                need(decoder.eof and not decoder.unused_data and not decoder.unconsumed_tail,
                     "invalid deflate stream")
            need(decoded == expected, f"decoded mismatch: {raw.name}")
            sha.update(decoded)
            cursor += stored
        need(not f.read(1) and not p.read(1) and cursor == row["stored"], "trailing data")
    need(sha.hexdigest() == row["sha256"], f"raw digest mismatch: {raw.name}")

def main():
    if len(sys.argv) not in (4, 5):
        raise SystemExit("usage: stage-packed-world-v14.py RAW PACKED REPORT [APP_WORLD]")
    raw_dir, packed_dir, report = map(Path, sys.argv[1:4])
    raw, packed = inventory(raw_dir), inventory(packed_dir)
    manifest = json.loads(report.read_text())
    need(manifest["schema"] == 1 and manifest["candidateOnly"] is True, "wrong manifest")
    rows = {row["name"]: row for row in manifest["files"]}
    need(len(rows) == len(manifest["files"]) and rows.keys() == raw.keys() == packed.keys(),
         "asset inventory mismatch")
    raw_total = stored_total = packed_count = 0
    for name, row in rows.items():
        a, b = raw[name], packed[name]
        need(row["raw"] == a.stat().st_size and row["stored"] == b.stat().st_size,
             f"asset size mismatch: {name}")
        if row["packed"]:
            need(row["stored"] < row["raw"], "packed asset not smaller")
            verify_packed(a, b, row)
            packed_count += 1
        else:
            compare(a, b)
        raw_total += row["raw"]
        stored_total += row["stored"]
    need(packed_count > 0 and raw_total == manifest["rawBytes"] and
         stored_total == manifest["storedBytes"] and raw_total - stored_total == manifest["savedBytes"],
         "manifest totals mismatch")
    if len(sys.argv) == 5:
        dest = Path(sys.argv[4])
        need(dest.resolve() not in (raw_dir.resolve(), packed_dir.resolve()), "refuse source mutation")
        bundled = inventory(dest)
        need(bundled.keys() == raw.keys(), "bundle asset inventory mismatch")
        for name in raw:
            compare(raw[name], bundled[name])
        # Per-file atomic replacement; any failure aborts the job before packaging.
        for name, row in rows.items():
            if row["packed"]:
                tmp = dest / (name + ".v14-tmp")
                need(not tmp.exists(), "temporary file already exists")
                shutil.copyfile(packed[name], tmp)
                os.replace(tmp, bundled[name])
        for name in packed:
            compare(packed[name], bundled[name])
    print(f"Verified lossless world: {packed_count} packed files, {raw_total} -> {stored_total} bytes")

if __name__ == "__main__":
    main()
