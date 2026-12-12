#!/usr/bin/env python3
"""Verify the source-pinned optional road pack, including app membership."""
import hashlib
import json
import sys
from pathlib import Path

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
def verify(root, expected_binding_run=None):
    receipt_path = root / "ROAD_RUNTIME.json"
    require(receipt_path.is_file() and 0 < receipt_path.stat().st_size <= 32768, "receipt")
    receipt = json.loads(receipt_path.read_bytes())
    require(receipt["schema"] == 1 and receipt["sourceCommit"] == "9687180c5d3c71562059e5bb9ef8c6aff6a208ec"
            and receipt["conversionRun"] == 48207647807, "provenance")
    rows = receipt["rows"]
    run = receipt["bindingRun"]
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
        index = json.loads(payload["index"])
        require(index["sourceSHA256"] == pin and index["source"] == f"{asset}/lod2.glb", "source index")
        require(index["geometry"]["sha256"] == hashlib.sha256(payload["geometry"]).hexdigest(), "geometry receipt")
        texture = json.loads(payload["textureManifest"])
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
    actual = {x.relative_to(root).as_posix() for x in root.rglob("*") if x.is_file()}
    require(expected == actual, "exact bundle inventory")
    print("V15_ROAD_BUNDLE PASS", len(rows), "families", len(actual), "files", total, "bytes")
if __name__ == "__main__":
    if len(sys.argv) not in (2, 3):
        raise SystemExit("usage: verify-v15-road-bundle.py PACK [CI_BINDING_RUN]")
    verify(Path(sys.argv[1]), int(sys.argv[2]) if len(sys.argv) == 3 else None)
