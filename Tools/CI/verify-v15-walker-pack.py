#!/usr/bin/env python3
"""Verify the actual offline walker pack before packaging; emit an audit receipt.

The receipt distinguishes authored source clips from unavailable roles. It
does not grant a target-rig mapping, GPU performance approval, or world authority.
"""
import argparse
import hashlib
import json
import math
import os
from pathlib import Path, PurePosixPath
import re
import stat

HASH = re.compile(r"[0-9a-f]{64}\Z")
MAX_FILE = 48 * 1024 * 1024
MAX_PACK = 96 * 1024 * 1024
REQUIRED = (
    "idle", "walk", "run", "turn", "sit", "reach", "door", "shop",
    "entry", "exit", "seat", "ride"
)
BOUND = {"idle": "idle", "walk": "walk", "look": "look_around", "wave": "wave"}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def read_regular(root, relative, limit=MAX_FILE):
    p = PurePosixPath(relative)
    require(not p.is_absolute() and p.parts and p.as_posix() == relative
            and all(x not in (".", "..") for x in p.parts), "unsafe path: " + relative)
    current = root
    for i, component in enumerate(p.parts):
        current = current / component
        info = current.lstat()
        require(not stat.S_ISLNK(info.st_mode), "symlink: " + relative)
        if i + 1 < len(p.parts):
            require(stat.S_ISDIR(info.st_mode), "invalid directory: " + relative)
    require(stat.S_ISREG(info.st_mode) and 0 < info.st_size <= limit,
            "invalid file extent: " + relative)
    with current.open("rb") as stream:
        data = stream.read(limit + 1)
    require(len(data) == info.st_size, "changed extent: " + relative)
    return data


def document(root, relative):
    return json.loads(read_regular(root, relative, 2 * 1024 * 1024))


def verify_entry(root, entry, relative=None, expected_bytes=None):
    name = entry["path"] if relative is None else relative
    require(type(entry["bytes"]) is int and entry["bytes"] > 0, "invalid declared bytes")
    require(isinstance(entry["sha256"], str) and HASH.fullmatch(entry["sha256"]),
            "invalid declared digest")
    data = read_regular(root, name)
    require(len(data) == entry["bytes"] and digest(data) == entry["sha256"],
            "payload digest/extent mismatch: " + name)
    if expected_bytes is not None:
        require(len(data) == expected_bytes, "binary ABI extent mismatch: " + name)
    return {"path": name, "bytes": len(data), "sha256": digest(data)}


def keyed(rows, field):
    result = {row[field]: row for row in rows}
    require(len(result) == len(rows), "duplicate identity: " + field)
    return result


def verify(root, lock_path):
    root = Path(root)
    require(root.is_dir() and not root.is_symlink(), "invalid pack root")
    lock = json.loads(Path(lock_path).read_text(encoding="utf-8"))
    source = keyed([item for archive in lock["archives"] for item in archive["assets"]
                    if item["path"].startswith("casual-walker/")], "lod")
    walker = document(root, "WALKER.json")
    rig = document(root, "RIG.json")
    conversion = document(root, "CONVERSION_MANIFEST.json")
    gpu = document(root, "GPU/GPU_TEXTURE_MANIFEST.json")
    require(walker["schema"] == rig["schema"] == 1, "schema")
    require(gpu["schema"] == "nyc-gpu-textures.v1", "GPU schema")
    records = keyed(walker["records"], "lod")
    rigs = keyed(rig["records"], "lod")
    require(set(source) == set(records) == set(rigs) == {0, 1, 2}, "LOD inventory")
    textures = keyed(conversion["textures"], "sha256")
    gpu_textures = keyed(gpu["textures"], "sourceSHA256")
    require(set(textures) == set(gpu_textures), "texture membership")
    inventory = []
    variants = []
    referenced = set()
    for lod in sorted(records):
        row, local, original = records[lod], rigs[lod], source[lod]
        require(row["sourceSHA256"] == local["sourceSHA256"] == original["sha256"],
                "original source pin")
        require(original["license"] == "CC0-1.0", "unreviewed source license")
        require(row["jointCount"] == len(local["joints"]) == 55
                and row["frames"] == local["frames"] == 359, "rig dimensions")
        require(1 <= len(local["nodes"]) <= 512, "node cap")
        require(row["indices"] == (27997, 8999, 1799)[lod] * 3, "triangle count")
        require(0 < row["vertices"] <= 200000, "vertex count")
        expected = {"mesh": (".meshbin", row["vertices"] * 64),
                    "index": (".indices", row["indices"] * 4),
                    "palette": (".palette", row["frames"] * row["jointCount"] * 64)}
        for key, (suffix, size) in expected.items():
            entry = row[key]
            require(entry["path"] == f"lod{lod}{suffix}", "payload path")
            inventory.append(verify_entry(root, entry, expected_bytes=size))
        local_entry = local["localSamples"]
        require(local_entry["path"] == f"lod{lod}.localtrs", "local pose path")
        inventory.append(verify_entry(root, local_entry,
                                      expected_bytes=row["frames"] * len(local["nodes"]) * 40))
        clips = [item["name"] for item in row["clips"]]
        require(clips == [item["name"] for item in local["clips"]]
                and set(clips) == set(original["animations"]), "source clip identity")
        for key in ("baseTexture", "normalTexture", "surfaceTexture"):
            if row.get(key):
                referenced.add(row[key])
        require(row["baseTexture"] in textures, "base material")
        variants.append({"lod": lod, "triangles": row["indices"] // 3,
                         "joints": row["jointCount"], "nodes": len(local["nodes"]),
                         "frames": row["frames"], "sourceSHA256": original["sha256"],
                         "sourceBytes": original["bytes"], "sourcePage": original["sourcePage"],
                         "license": original["license"], "clips": clips})
    require(referenced == set(textures), "unreferenced or missing material map")
    for sha, entry in sorted(textures.items()):
        require(entry["path"] == f"textures/{sha}.ktx2" and entry["mimeType"] == "image/ktx2",
                "source texture identity")
        inventory.append(verify_entry(root, entry))
        decoded = gpu_textures[sha]
        require(decoded["path"] == sha + ".gpu" and decoded["format"] == "etc2rgba8",
                "GPU texture identity")
        w, h = decoded["width"], decoded["height"]
        require(type(w) is int and type(h) is int and 1 <= w <= 4096 and 1 <= h <= 4096,
                "GPU texture shape")
        require(0 < len(decoded["mips"]) <= 1 + int(math.log2(max(w, h))), "mip count")
        offset = 0
        for level, mip in enumerate(decoded["mips"]):
            mw, mh = max(1, w >> level), max(1, h >> level)
            stride = ((mw + 3) // 4) * 16
            size = stride * ((mh + 3) // 4)
            require(mip == {"level": level, "width": mw, "height": mh,
                            "offset": offset, "bytes": size, "bytesPerRow": stride},
                    "GPU block extent")
            offset += size
        inventory.append(verify_entry(root, decoded, "GPU/" + decoded["path"], offset))
    for name in ("WALKER.json", "RIG.json", "CONVERSION_MANIFEST.json",
                 "GPU/GPU_TEXTURE_MANIFEST.json"):
        raw = read_regular(root, name, 2 * 1024 * 1024)
        inventory.append({"path": name, "bytes": len(raw), "sha256": digest(raw)})
    paths = {row["path"] for row in inventory}
    actual = set()
    for directory, dirs, files in os.walk(root, followlinks=False):
        for name in dirs:
            require(not (Path(directory) / name).is_symlink(), "symlink directory")
        for name in files:
            p = Path(directory) / name
            require(not p.is_symlink() and p.is_file(), "invalid inventory member")
            actual.add(p.relative_to(root).as_posix())
    require(paths == actual and len(paths) == len(inventory), "pack membership mismatch")
    total = sum(row["bytes"] for row in inventory)
    require(total <= MAX_PACK, "pack budget exceeded")
    return {"schema": 1, "status": "offline_asset_verified",
            "files": sorted(inventory, key=lambda x: x["path"]), "bytes": total,
            "variants": variants, "bound": BOUND,
            "missing": [role for role in REQUIRED if role not in BOUND],
            "retargetAdmitted": False, "deviceAccepted": False}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("pack", type=Path)
    parser.add_argument("--lock", type=Path, required=True)
    parser.add_argument("--receipt", type=Path, required=True)
    args = parser.parse_args()
    require(not args.receipt.resolve().is_relative_to(args.pack.resolve()),
            "receipt must remain outside verified pack")
    receipt = verify(args.pack, args.lock)
    args.receipt.parent.mkdir(parents=True, exist_ok=True)
    args.receipt.write_text(json.dumps(receipt, sort_keys=True, indent=2) + "\n",
                            encoding="utf-8")
    print("V15_WALKER_PACK_INVENTORY PASS",
          len(receipt["files"]), receipt["bytes"], digest(args.receipt.read_bytes()))


if __name__ == "__main__":
    main()
