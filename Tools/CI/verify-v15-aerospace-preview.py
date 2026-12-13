#!/usr/bin/env python3
"""Validate the actual bundled aerospace lab, never infer readiness from a directory."""
import hashlib
import json
import re
import sys
from pathlib import Path

LOCK = Path(__file__).with_name("v15-scenes-lock.json")
PROFILES = {
    "rides": ({"baggage-tractor", "narrowbody-airliner", "scifi-shuttle", "scifi-freighter"},
              "AEROSPACE_PREVIEW.json"),
    "exhibits": ({"aircraft-hangar", "jet-bridge", "cratered-stony-asteroid",
                  "scifi-airlock", "scifi-bridge-room", "scifi-hangar"},
                 "AEROSPACE_EXHIBITS.json"),
}
HASH = re.compile(r"^[0-9a-f]{64}$")


def require(condition, message):
    if not condition:
        raise ValueError(message)


def read(root, witness, cap):
    relative = witness["path"]
    require(isinstance(relative, str) and "\\" not in relative
            and all(part not in ("", ".", "..") for part in relative.split("/")),
            "unsafe path")
    file = root
    for part in relative.split("/"):
        file = file / part
        require(not file.is_symlink(), "symlink")
    size = witness["bytes"]
    require(type(size) is int and 0 < size <= cap and file.is_file()
            and file.stat().st_size == size, "file extent " + relative)
    raw = file.read_bytes()
    require(HASH.fullmatch(witness["sha256"]) and
            hashlib.sha256(raw).hexdigest() == witness["sha256"],
            "file digest " + relative)
    return raw


def verify(root, profile="rides"):
    root = Path(root)
    ids, receipt_name = PROFILES[profile]
    receipt = root / receipt_name
    require(receipt.is_file() and not receipt.is_symlink() and
            0 < receipt.stat().st_size <= 128 * 1024, "receipt extent")
    meta = json.loads(receipt.read_bytes())
    lock = json.loads(LOCK.read_text())
    require(meta["schema"] == 1 and meta["sourceCommit"] == lock["stagingCommit"]
            and meta["convertedRun"] == 48213389101, "receipt identity")
    pins = {a["path"].split("/")[0]: a for archive in lock["archives"]
            for a in archive["assets"] if a["path"] in {f"{i}/lod0.glb" for i in ids}}
    rows = meta["rows"]
    require(len(rows) == len(ids) and {r["id"] for r in rows} == ids, "model membership")
    files = {receipt_name}
    triangles = 0
    for row in rows:
        id = row["id"]
        source = pins[id]
        require(row["sourceSHA256"] == source["sha256"] and row["lod"] == 0,
                "source LOD0")
        require(row["index"]["path"] == id + "/lod0.json"
                and row["geometry"]["path"] == id + "/lod0.meshbin", "mesh path")
        index = json.loads(read(root, row["index"], 4 * 1024 * 1024))
        geometry = read(root, row["geometry"], 64 * 1024 * 1024)
        require(index["schema"] == "nyc-indexed-vehicle.v1"
                and index["sourceSHA256"] == source["sha256"]
                and index["source"] == source["path"]
                and index["geometry"]["sha256"] == row["geometry"]["sha256"]
                and index["geometry"]["bytes"] == len(geometry)
                and index["triangles"] == row["triangles"] > 0,
                "indexed mesh identity")
        require(len(index["meshes"]) == source["meshCount"]
                and len(index["materials"]) == source["materialCount"]
                and len(index["images"]) == len(row["images"]) == source["embeddedImageCount"],
                "source metadata")
        files.update((row["index"]["path"], row["geometry"]["path"]))
        for image, ref in zip(index["images"], row["images"]):
            require(image["sha256"] == ref["sourceSHA256"] and ref["sourceMip"] == 0,
                    "image source identity")
            require(ref["path"] in {"images/" + image["sha256"] + ".png",
                                    "images/" + image["sha256"] + ".jpg"}, "image path")
            read(root, ref, 64 * 1024 * 1024)
            files.add(ref["path"])
        triangles += row["triangles"]
    require({p.relative_to(root).as_posix() for p in root.rglob("*") if p.is_file()} == files,
            "unexpected bundled payload")
    print("V15_AEROSPACE_BUNDLE PASS", profile, len(rows), "LOD0 models", triangles, "triangles",
          len(files), "files")


if __name__ == "__main__":
    verify(sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else "rides")
