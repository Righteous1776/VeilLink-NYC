#!/usr/bin/env python3
"""Verify the byte-identical V15 parking asset candidate in the app bundle.

A valid payload is never a production world, vehicle or interaction receipt.
The root must contain exactly the pinned inventory and its receipt.
"""
import argparse
import hashlib
import json
import os
import re
import stat
from pathlib import Path, PurePosixPath

RECEIPT_SHA = "76245ff2b0ead2e9db2bc92953f5ee8b871c478f18a26113b9f09380cdb32849"
ENVELOPE_SHA = "fc912cf8037326163e785987f63d4bc76e632cf00957c5b48a16e26bbf256528"
PAYLOAD_BYTES = 65352988
FAMILIES = {
    "baggage-tractor": 66584,
    "narrowbody-airliner": 82286,
    "scifi-shuttle": 22940,
    "scifi-freighter": 25660,
}
LIMIT = 96 * 1024 * 1024


def require(ok, label):
    if not ok:
        raise ValueError(label)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def checked_relative(value):
    require(isinstance(value, str) and 0 < len(value) <= 240
            and re.fullmatch(r"[A-Za-z0-9_.\-/]+", value) is not None,
            "path characters")
    parts = value.split("/")
    require(all(p and p not in (".", "..") for p in parts), "path components")
    path = PurePosixPath(value)
    require(not path.is_absolute() and str(path) == value, "relative path")
    return parts


def checked_read(root, relative, size):
    require(type(size) is int and 0 < size <= LIMIT, "file size bound")
    path = root
    parts = checked_relative(relative)
    for i, part in enumerate(parts):
        path = path / part
        info = path.lstat()
        require(not stat.S_ISLNK(info.st_mode), "symlink")
        require(stat.S_ISDIR(info.st_mode) if i + 1 < len(parts)
                else stat.S_ISREG(info.st_mode), "file type")
    require(info.st_size == size, "file size mismatch")
    with path.open("rb") as stream:
        data = stream.read(size + 1)
    require(len(data) == size, "read extent")
    return data


def load_receipt(root):
    path = root / "PARKING_METAL.json"
    size = path.lstat().st_size
    require(0 < size <= 128 * 1024, "receipt extent")
    data = checked_read(root, "PARKING_METAL.json", size)
    require(sha(data) == RECEIPT_SHA, "receipt pin")
    packet = json.loads(data)
    require(packet["schema"] == 1 and packet["status"] == "asset-candidate-not-world-authority"
            and packet["sourceCommit"] == "855a6482d0bf11d9e63a6c9481b1e281d53dd9d2"
            and packet["convertedRun"] == 48213389101
            and packet["envelopeSHA256"] == ENVELOPE_SHA
            and packet["payloadBytes"] == PAYLOAD_BYTES, "receipt identity")
    return packet


def verify(root):
    root = Path(root)
    require(root.is_dir() and not root.is_symlink(), "pack root")
    packet = load_receipt(root)
    rows = packet["rows"]
    require(len(rows) == 4 and {r["id"]: r["triangles"] for r in rows} == FAMILIES,
            "model census")
    inventory = {}
    total = 0
    require(0 < len(packet["inventory"]) <= 128, "inventory bound")
    for item in packet["inventory"]:
        path = item["path"]
        checked_relative(path)
        require(path != "PARKING_METAL.json" and path not in inventory, "unique payload path")
        require(type(item["bytes"]) is int and 0 < item["bytes"] <= LIMIT-total,
                "aggregate extent")
        require(re.fullmatch(r"[0-9a-f]{64}", item["sha256"]) is not None, "hash syntax")
        raw = checked_read(root, path, item["bytes"])
        require(sha(raw) == item["sha256"], "payload hash: " + path)
        total += item["bytes"]
        inventory[path] = item
    require(total == PAYLOAD_BYTES, "payload census")
    require(inventory["asset-envelopes.json"]["sha256"] == ENVELOPE_SHA, "envelope binding")
    for row in rows:
        require(row["lod"] == 0, "original LOD")
        for field, suffix in (("index", "lod0.json"), ("geometry", "lod0.meshbin"),
                              ("textureManifest", "GPU_TEXTURE_MANIFEST.json")):
            entry = row[field]
            require(entry["path"] == row["id"] + "/" + suffix
                    and inventory.get(entry["path"]) == entry, "model inventory binding")
    expected = set(inventory) | {"PARKING_METAL.json"}
    actual = set()
    for folder, dirs, files in os.walk(root, followlinks=False):
        base = Path(folder)
        for name in dirs:
            require(not (base/name).is_symlink(), "directory symlink")
        for name in files:
            path = base/name
            require(not path.is_symlink() and path.is_file(), "unexpected file type")
            actual.add(path.relative_to(root).as_posix())
    require(actual == expected, "extra or missing payload")
    return {"files": len(actual), "bytes": total, "triangles": sum(FAMILIES.values()),
            "receiptSHA256": RECEIPT_SHA, "worldAuthority": False}


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("root", type=Path)
    args = parser.parse_args()
    result = verify(args.root)
    print("V15_PARKING_BUNDLE PASS", json.dumps(result, sort_keys=True))
