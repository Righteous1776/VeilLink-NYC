#!/usr/bin/env python3
"""Verify the source-pinned optional road pack, including app membership."""
import argparse
import hashlib
import importlib.util
import json
import sys
from pathlib import Path

sys.dont_write_bytecode = True

MAX = 8 * 1024 * 1024
PINS = {
    1: ("electric-gt", "0a6ae1eb931161d7310bfaebaa1bab22948d28a3cdcdbb162e9917946440b837"),
    2: ("muscle-car", "b6be8eecc7b9ca2984af4d3393955e74fc2a9ed98f9ac6201a57eab9f2d9da39"),
    3: ("supercar", "9278523285d0eca3f14025ed2ca4108474803313ff90dfbf7ce63a3c2c8cf5e1"),
    4: ("formula-car", "a5afc0c2888a2a1f9f6b9324448362896157172e1c6f2b9fb3c57e00425818ed"),
}
def require(value, reason):
    if not value:
        raise ValueError(reason)
def unique_pairs(pairs):
    result = {}
    for key, value in pairs:
        require(key not in result, "duplicate JSON field: " + key)
        result[key] = value
    return result


def reject_constant(value):
    raise ValueError("nonfinite JSON constant: " + value)


def parse(raw):
    return json.loads(raw, object_pairs_hook=unique_pairs, parse_constant=reject_constant)


def read(root, relative, size, digest):
    name = Path(relative)
    require(not name.is_absolute() and ".." not in name.parts, "relative asset path")
    file = root / name
    require(file.is_file() and not file.is_symlink(), f"regular file: {name}")
    require(file.resolve().is_relative_to(root.resolve()), "asset containment")
    require(0 < size <= MAX and file.stat().st_size == size, f"size: {name}")
    data = file.read_bytes()
    require(hashlib.sha256(data).hexdigest() == digest, f"digest: {name}")
    return data
spec = importlib.util.spec_from_file_location(
    "road_rebuild", Path(__file__).with_name("v15-road-rebuild-provenance.py"))
provenance = importlib.util.module_from_spec(spec)
spec.loader.exec_module(provenance)


def verify(root, expected_binding_run=None, producer_commit=None, recipe=None):
    receipt_path = root / "ROAD_RUNTIME.json"
    require(root.is_dir() and not root.is_symlink(), "regular pack root")
    require(receipt_path.is_file() and not receipt_path.is_symlink() and 0 < receipt_path.stat().st_size <= 32768, "receipt")
    receipt = parse(receipt_path.read_bytes())
    rows = receipt["rows"]
    run = receipt["bindingRun"]
    if receipt.get("schema") == 2:
        require(expected_binding_run is not None and producer_commit is not None and recipe is not None,
                "rebuilt pack requires explicit expected run, commit and recipe")
        provenance.validate(receipt, expected_binding_run, producer_commit, recipe)
        expected_families = set(PINS)
    else:
        require(producer_commit is None and recipe is None, "legacy pack cannot satisfy rebuilt provenance")
        require(receipt["schema"] == 1 and receipt["sourceCommit"] == provenance.SOURCE_COMMIT
                and receipt["conversionRun"] == 48207647807, "provenance")
        expected_families = {1, 4} if run == 48309739251 else set(PINS)
        allowed = {48309739251, 48962103468} if expected_binding_run is None else {expected_binding_run}
        require(run in allowed, "binding run")
    require(len(rows) == len(expected_families) and {x["family"] for x in rows} == expected_families, "families")
    expected = {"ROAD_RUNTIME.json"}
    total = receipt_path.stat().st_size
    for row in rows:
        asset, pin = PINS[row["family"]]
        require(row["asset"] == asset and row["sourceSHA256"] == pin and row["lod"] == 2, "family identity")
        payload = {}
        for key, relative in {"index": f"{asset}/lod2.json", "geometry": f"{asset}/lod2.meshbin",
                              "textureManifest": f"{asset}/GPU_TEXTURE_MANIFEST.json"}.items():
            meta = row[key]
            require(meta["path"] == relative, "file identity")
            payload[key] = read(root, relative, meta["bytes"], meta["sha256"])
            expected.add(relative)
            total += len(payload[key])
        index = parse(payload["index"])
        require(index["sourceSHA256"] == pin and index["source"] == f"{asset}/lod2.glb", "source index")
        require(index["geometry"]["sha256"] == hashlib.sha256(payload["geometry"]).hexdigest(), "geometry receipt")
        texture = parse(payload["textureManifest"])
        require(texture["schema"] == "nyc-gpu-textures.v1", "texture schema")
        require({i["sha256"] for i in index["images"]} == {t["sourceSHA256"] for t in texture["textures"]}, "texture coverage")
        for item in texture["textures"]:
            require(item["path"] == item["sourceSHA256"] + ".gpu", "texture path")
            relative = "GPU/" + item["path"]
            data = read(root, relative, item["bytes"], item["sha256"])
            if relative not in expected:
                expected.add(relative)
                total += len(data)
    require(total <= MAX, "pack budget")
    members = list(root.rglob("*"))
    require(not any(x.is_symlink() for x in members), "no symlinks in runtime pack")
    actual = {x.relative_to(root).as_posix() for x in members if x.is_file()}
    directories = {str(Path(x).parent) for x in expected} - {"."}
    require({x.relative_to(root).as_posix() for x in members if x.is_dir()} == directories, "exact directory inventory")
    require(expected == actual, "exact bundle inventory")
    print("V15_ROAD_BUNDLE PASS", len(rows), "families", len(actual), "files", total, "bytes")
if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("pack", type=Path)
    parser.add_argument("run", type=int, nargs="?")
    parser.add_argument("--producer-commit")
    parser.add_argument("--recipe-sha256")
    args = parser.parse_args()
    verify(args.pack, args.run, args.producer_commit, args.recipe_sha256)
