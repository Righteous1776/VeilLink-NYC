#!/usr/bin/env python3
"""Create independent, source-pinned civilian aerospace scene packs.

No conversion, decimation, resampling, or operational simulation happens here.
The existing V15 indexed ABI and original compressed images are retained.
The product of this script is an asset candidate, not a playable scene.
"""
import argparse
import hashlib
import json
import os
import re
import tempfile
from pathlib import Path, PurePosixPath

LOCK = Path(__file__).with_name("v15-scenes-lock.json")
FAMILIES = {
    "aviation": (
        "aircraft-hangar", "baggage-tractor", "jet-bridge", "narrowbody-airliner",
    ),
    "space": (
        "cratered-stony-asteroid", "scifi-airlock", "scifi-bridge-room",
        "scifi-freighter", "scifi-hangar", "scifi-shuttle",
    ),
}
RUN = 48213389101
ARTIFACT = 16241322543
MAX_INDEX = 4 * 1024 * 1024
MAX_GEOMETRY = 64 * 1024 * 1024
MAX_IMAGE = 32 * 1024 * 1024
MAX_TOTAL = 384 * 1024 * 1024
HASH = re.compile(r"^[0-9a-f]{64}$")


def require(ok, message):
    if not ok:
        raise ValueError(message)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def read(root, relative, expected=None, size=None, cap=MAX_GEOMETRY):
    require(isinstance(relative, str) and relative and "\\" not in relative,
            "invalid path")
    parts = relative.split("/")
    require(all(p and p not in (".", "..") for p in parts), "path traversal")
    require(not PurePosixPath(relative).is_absolute(), "absolute path")
    path = root
    for part in parts:
        path = path / part
        require(not path.is_symlink(), "symlink " + relative)
    require(path.is_file(), "missing " + relative)
    count = path.stat().st_size
    require(0 < count <= cap and (size is None or count == size),
            "extent " + relative)
    raw = path.read_bytes()
    require(len(raw) == count, "changed extent " + relative)
    if expected is not None:
        require(isinstance(expected, str) and HASH.fullmatch(expected)
                and digest(raw) == expected, "digest " + relative)
    return raw


def json_at(root, relative, cap=MAX_INDEX):
    return json.loads(read(root, relative, cap=cap))


def key(row):
    return row["id"], row["lod"]


def unique(rows, by):
    output = {}
    for row in rows:
        k = by(row)
        require(k not in output, "duplicate " + str(k))
        output[k] = row
    return output


def locked(profile, lock_path=LOCK):
    lock = json.loads(lock_path.read_text())
    require(lock["schema"] == 1, "source schema")
    expected = set(FAMILIES[profile])
    pins = {}
    for archive in lock["archives"]:
        for row in archive["assets"]:
            path = PurePosixPath(row["path"])
            if len(path.parts) != 2 or path.parts[0] not in expected:
                continue
            name = path.parts[0]
            lod = row["lod"]
            require(lod in (0, 1, 2) and row["path"] == f"{name}/lod{lod}.glb",
                    "locked variant identity")
            require(row["license"] == "CC0-1.0" and row["skins"] == 0
                    and row["animationCount"] == 0, "asset policy")
            require(HASH.fullmatch(row["sha256"]), "locked digest")
            require((name, lod) not in pins, "duplicate source variant")
            pins[name, lod] = row
    require(set(pins) == {(name, lod) for name in expected for lod in range(3)},
            "incomplete source family")
    return lock["stagingCommit"], pins


def check_index(index, source, record, raw):
    require(index["schema"] == "nyc-indexed-vehicle.v1", "indexed ABI")
    require(index["source"] == source["path"] == record["source"], "source path")
    require(index["sourceSHA256"] == source["sha256"] == record["sourceSHA256"],
            "source hash")
    require(index["sourceUnits"] == "meters" and index["sourceUp"] == "+Y"
            and index["sourceForward"] == "+Z", "coordinate ABI")
    require(index["geometry"]["path"] == f"lod{source['lod']}.meshbin"
            and index["geometry"]["bytes"] == len(raw)
            and index["geometry"]["sha256"] == digest(raw), "geometry identity")
    require(index["triangles"] == record["triangles"] and
            0 < index["triangles"] <= 1_000_000, "triangle count")
    require(len(index["meshes"]) == source["meshCount"] and
            len(index["materials"]) == source["materialCount"] and
            len(index["images"]) == source["embeddedImageCount"], "source metadata")
    require(set(source["namedParts"]) <= {n.get("name", "") for n in index["nodes"]},
            "source node coverage")
    require(sorted(index.get("extensionsRequired", [])) ==
            sorted(source["requiredExtensions"]), "extension membership")


def put(root, relative, raw, inventory):
    path = root / relative
    witness = {"path": relative, "bytes": len(raw), "sha256": digest(raw)}
    if relative in inventory:
        require(inventory[relative] == witness, "conflicting shared file")
        return witness
    require(sum(row["bytes"] for row in inventory.values()) + len(raw) <= MAX_TOTAL,
            "pack budget; no quality reduction")
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("xb") as stream:
        stream.write(raw)
    inventory[relative] = witness
    return witness


def check_gpu(row, image):
    require(row["sourceSHA256"] == image["sha256"] and row["format"] == "etc2rgba8",
            "GPU texture identity")
    require(row["transfer"] in ("linear", "sRGB"), "GPU transfer")
    width, height = row["width"], row["height"]
    require(isinstance(width, int) and isinstance(height, int) and
            0 < width <= 16384 and 0 < height <= 16384, "GPU dimensions")
    require(isinstance(row["mips"], list) and 0 < len(row["mips"]) <= 16,
            "GPU mip chain")
    require(row["path"] == image["sha256"] + ".gpu", "GPU path")
    require(HASH.fullmatch(row["sha256"]), "GPU digest")
    offset = 0
    for level, mip in enumerate(row["mips"]):
        w, h = max(1, width >> level), max(1, height >> level)
        stride = ((w + 3) // 4) * 16
        count = stride * ((h + 3) // 4)
        require(mip["level"] == level and mip["width"] == w and
                mip["height"] == h and mip["offset"] == offset and
                mip["bytesPerRow"] == stride and mip["bytes"] == count,
                "GPU mip layout")
        offset += count
    require(offset == row["bytes"] and offset <= MAX_IMAGE, "GPU payload size")


def stage(root, output, profile):
    root, output = Path(root), Path(output)
    require(not output.exists() and not output.is_symlink(), "new output required")
    commit, pins = locked(profile)
    report = json_at(root, "CONVERSION_MANIFEST.json")
    records = unique(report["records"], key)
    gpu = json_at(root, "GPU/GPU_TEXTURE_MANIFEST.json")
    require(gpu["schema"] == "nyc-gpu-textures.v1", "GPU ABI")
    gpu_by_hash = unique(gpu["textures"], lambda row: row["sourceSHA256"])
    inventory, rows, selected_gpu = {}, [], {}
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=output.parent, prefix=".aerospace-") as tmp:
        candidate = Path(tmp) / "candidate"
        candidate.mkdir()
        for name, lod in sorted(pins):
            source = pins[name, lod]
            record = records[name, lod]
            stem = f"{name}/lod{lod}"
            require(record["index"] == stem + ".json" and
                    record["geometry"] == stem + ".meshbin", "converted path")
            index_bytes = read(root, record["index"], record["indexSHA256"], cap=MAX_INDEX)
            geometry = read(root, record["geometry"], record["geometrySHA256"],
                            record["geometryBytes"], MAX_GEOMETRY)
            index = json.loads(index_bytes)
            check_index(index, source, record, geometry)
            index_ref = put(candidate, record["index"], index_bytes, inventory)
            geometry_ref = put(candidate, record["geometry"], geometry, inventory)
            images = []
            for image in index["images"]:
                require(HASH.fullmatch(image["sha256"]), "image hash")
                mime = image["mimeType"]
                suffix = {"image/ktx2": ".ktx2", "image/png": ".png",
                          "image/jpeg": ".jpg", "image/webp": ".webp"}.get(mime)
                require(suffix is not None, "image type")
                relative = image["path"]
                require(relative == "textures/" + image["sha256"] + suffix,
                        "source image path " + relative)
                original = read(root, relative, image["sha256"], image["bytes"], MAX_IMAGE)
                reference = put(candidate, relative, original, inventory)
                item = {"source": reference, "mimeType": mime}
                if mime == "image/ktx2":
                    texture = gpu_by_hash[image["sha256"]]
                    check_gpu(texture, image)
                    gpu_relative = "GPU/" + texture["path"]
                    payload = read(root, gpu_relative, texture["sha256"],
                                   texture["bytes"], MAX_IMAGE)
                    item["gpu"] = put(candidate, gpu_relative, payload, inventory)
                    selected_gpu[image["sha256"]] = texture
                images.append(item)
            rows.append({"id": name, "lod": lod, "sourceSHA256": source["sha256"],
                         "sourceBytes": source["bytes"], "license": source["license"],
                         "sourcePage": source["sourcePage"], "triangles": index["triangles"],
                         "index": index_ref, "geometry": geometry_ref, "images": images,
                         "nodes": len(index["nodes"]), "materials": len(index["materials"]),
                         "sourceAnimations": source["animationCount"]})
        gpu_output = dict(gpu, textures=[selected_gpu[h] for h in sorted(selected_gpu)])
        put(candidate, "GPU/GPU_TEXTURE_MANIFEST.json",
            (json.dumps(gpu_output, sort_keys=True, indent=2) + "\n").encode(), inventory)
        receipt = {"schema": 1, "profile": profile, "sourceCommit": commit,
                   "convertedRun": RUN, "convertedArtifact": ARTIFACT,
                   "runtimeIntegrated": False, "rows": rows,
                   "inventory": [inventory[k] for k in sorted(inventory)],
                   "payloadBytes": sum(v["bytes"] for v in inventory.values())}
        (candidate / "AEROSPACE_MODELS.json").write_text(
            json.dumps(receipt, sort_keys=True, indent=2) + "\n", encoding="utf-8")
        verify(candidate, profile)
        os.rename(candidate, output)
    print("V15_AEROSPACE_PACK PASS", profile, len(rows), "variants",
          receipt["payloadBytes"], "bytes")


def verify(root, profile):
    root = Path(root)
    commit, pins = locked(profile)
    receipt = json_at(root, "AEROSPACE_MODELS.json")
    require(receipt["schema"] == 1 and receipt["profile"] == profile and
            receipt["sourceCommit"] == commit and receipt["convertedRun"] == RUN and
            receipt["convertedArtifact"] == ARTIFACT and
            receipt["runtimeIntegrated"] is False, "receipt identity")
    rows = unique(receipt["rows"], key)
    require(set(rows) == set(pins), "family completeness")
    inventory = unique(receipt["inventory"], lambda row: row["path"])
    require(receipt["payloadBytes"] == sum(v["bytes"] for v in inventory.values())
            <= MAX_TOTAL, "payload extent")
    actual = {p.relative_to(root).as_posix() for p in root.rglob("*") if p.is_file()}
    require(actual == set(inventory) | {"AEROSPACE_MODELS.json"}, "file inventory")
    for path, witness in inventory.items():
        read(root, path, witness["sha256"], witness["bytes"], MAX_GEOMETRY)
    gpu = json_at(root, "GPU/GPU_TEXTURE_MANIFEST.json")
    require(gpu["schema"] == "nyc-gpu-textures.v1", "GPU schema")
    gpu_rows = unique(gpu["textures"], lambda row: row["sourceSHA256"])
    used_gpu = set()
    used_paths = {"GPU/GPU_TEXTURE_MANIFEST.json"}
    for identity, row in rows.items():
        source = pins[identity]
        require(row["sourceSHA256"] == source["sha256"] and
                row["sourceBytes"] == source["bytes"] and
                row["license"] == source["license"] and
                row["sourcePage"] == source["sourcePage"], "provenance")
        for field in ("index", "geometry"):
            reference = row[field]
            require(inventory.get(reference["path"]) == reference, "mesh inventory")
            used_paths.add(reference["path"])
        stem = f"{identity[0]}/lod{identity[1]}"
        require(row["index"]["path"] == stem + ".json" and
                row["geometry"]["path"] == stem + ".meshbin", "mesh path identity")
        index = json_at(root, row["index"]["path"])
        geometry = read(root, row["geometry"]["path"],
                        row["geometry"]["sha256"], row["geometry"]["bytes"])
        check_index(index, source, {"source": source["path"],
                    "sourceSHA256": row["sourceSHA256"], "triangles": row["triangles"]}, geometry)
        require(len(index["images"]) == len(row["images"]), "image coverage")
        for image, ref in zip(index["images"], row["images"]):
            require(ref["source"]["sha256"] == image["sha256"] and
                    ref["source"]["path"] == image["path"] and
                    inventory.get(ref["source"]["path"]) == ref["source"], "image linkage")
            require(ref["mimeType"] == image["mimeType"] and
                    ref["source"]["bytes"] == image["bytes"], "image metadata")
            used_paths.add(ref["source"]["path"])
            if image["mimeType"] == "image/ktx2":
                texture = gpu_rows[image["sha256"]]
                check_gpu(texture, image)
                expected = {"path": "GPU/" + texture["path"], "bytes": texture["bytes"],
                            "sha256": texture["sha256"]}
                require(ref.get("gpu") == expected and
                        inventory.get(expected["path"]) == expected, "GPU linkage")
                used_gpu.add(image["sha256"])
                used_paths.add(expected["path"])
            else:
                require("gpu" not in ref, "unexpected GPU binding")
    require(set(gpu_rows) == used_gpu and set(inventory) == used_paths,
            "unreferenced payload")
    return receipt


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("mode", choices=("stage", "verify"))
    parser.add_argument("profile", choices=tuple(FAMILIES))
    parser.add_argument("root", type=Path)
    parser.add_argument("output", type=Path, nargs="?")
    args = parser.parse_args()
    if args.mode == "stage":
        require(args.output is not None, "output required")
        stage(args.root, args.output, args.profile)
    else:
        receipt = verify(args.root, args.profile)
        print("V15_AEROSPACE_VERIFY PASS", args.profile, len(receipt["rows"]))
