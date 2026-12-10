#!/usr/bin/env python3
"""Offline JPEG/PNG -> native ASTC blocks for the existing transport pack.

Original input bytes are never changed. Retain source identity and assign
color/linear Metal views at material binding, exactly like KTX2 assets.
No decoder, compressor or network access is added to the game.
"""
import hashlib
import json
import math
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

from PIL import Image

MAX_SOURCE = 16 * 1024 * 1024
MAX_DIM = 4096
MAX_TEXTURE = 32 * 1024 * 1024
MAX_CATALOGUE = 128 * 1024 * 1024
MAX_NEW = 16

def require(ok, reason):
    if not ok:
        raise ValueError(reason)

def sha(data):
    return hashlib.sha256(data).hexdigest()

def read(root, relative, size, digest):
    rel = Path(relative)
    require(not rel.is_absolute() and ".." not in rel.parts, "unsafe source path")
    file = root / rel
    require(file.is_file() and not file.is_symlink() and file.resolve().is_relative_to(root.resolve()), "source file")
    require(0 < size <= MAX_SOURCE and file.stat().st_size == size, "source extent")
    raw = file.read_bytes()
    require(sha(raw) == digest, "source SHA256")
    return raw

def u24(raw):
    require(len(raw) == 3, "ASTC dimension field")
    return int.from_bytes(raw, "little")

def astc_payload(raw, width, height):
    require(len(raw) >= 16 and raw[:4] == bytes((0x13, 0xab, 0xa1, 0x5c)), "ASTC magic")
    require(raw[4:7] == bytes((4, 4, 1)), "ASTC block format")
    require((u24(raw[7:10]), u24(raw[10:13]), u24(raw[13:16])) == (width, height, 1), "ASTC dimensions")
    stride = ((width + 3) // 4) * 16
    extent = stride * ((height + 3) // 4)
    require(len(raw) == 16 + extent, "ASTC payload extent")
    return raw[16:], stride

def roles_for(index, image_index):
    """Return source texture roles, without inventing a color interpretation."""
    textures = index["textures"]
    texture_ids = {
        n for n, texture in enumerate(textures)
        if texture.get("source") == image_index
        or texture.get("extensions", {}).get("KHR_texture_basisu", {}).get("source") == image_index
    }
    roles = set()
    for mat in index["materials"]:
        pbr = mat.get("pbrMetallicRoughness", {})
        for key, value in (
            ("baseColor", pbr.get("baseColorTexture")),
            ("metallicRoughness", pbr.get("metallicRoughnessTexture")),
            ("normal", mat.get("normalTexture")),
            ("occlusion", mat.get("occlusionTexture")),
            ("emissive", mat.get("emissiveTexture")),
        ):
            if isinstance(value, dict) and value.get("index") in texture_ids:
                roles.add(key)
    return roles

def downsample(image, size, roles):
    # Preserve linear channels for data maps; color maps use the source's
    # encoded channel values without a second gamma transform. Normal maps
    # are normalized by the existing fragment shader after sampling.
    return image.resize(size, Image.Resampling.BOX)

def transcode(raw, image_format, roles, compiler, work):
    import io
    Image.MAX_IMAGE_PIXELS = MAX_DIM * MAX_DIM
    with Image.open(io.BytesIO(raw)) as source:
        require(source.format == image_format, "image format mismatch")
        width, height = source.size
        require(1 <= width <= MAX_DIM and 1 <= height <= MAX_DIM, "image dimensions")
        require(getattr(source, "n_frames", 1) == 1, "animated image unsupported")
        source.load()
        image = source.convert("RGBA")
    alpha = image.getchannel("A").getextrema()[0] < 255
    # Explicitly preserve source samples. ASTC linear profile is decoded by
    # a linear or sRGB view chosen per material role, not by filename.
    transfer = "sRGB" if roles and roles <= {"baseColor", "emissive"} else "linear"
    parts, mips = [], []
    extent = 0
    count = 1 + int(math.log2(max(width, height)))
    for level in range(count):
        w, h = max(1, width >> level), max(1, height >> level)
        level_image = image if level == 0 else downsample(image, (w, h), roles)
        infile, outfile = work / "level.png", work / "level.astc"
        level_image.save(infile, format="PNG")
        if outfile.exists():
            outfile.unlink()
        process = subprocess.run(
            [compiler, "-cl", str(infile), str(outfile), "4x4", "-medium", "-j", "2"],
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=120, check=False,
        )
        require(process.returncode == 0, "ASTC encoder failed: " + process.stdout.decode(errors="replace")[-1200:])
        block, stride = astc_payload(outfile.read_bytes(), w, h)
        mips.append({"level": level, "width": w, "height": h, "offset": extent,
                     "bytes": len(block), "bytesPerRow": stride})
        parts.append(block)
        extent += len(block)
        require(extent <= MAX_TEXTURE, "per-image GPU budget")
    return b"".join(parts), {"width": width, "height": height, "hasAlpha": alpha,
                            "transfer": transfer, "mips": mips}

def extend(root):
    compiler = shutil.which("astcenc") or shutil.which("astcenc-avx2") or shutil.which("astcenc-sse4.1")
    require(compiler, "ASTC encoder not installed")
    catalogue = json.loads((root / "CONVERSION_MANIFEST.json").read_text())
    gpu = root / "GPU"
    manifest_path = gpu / "GPU_TEXTURE_MANIFEST.json"
    manifest = json.loads(manifest_path.read_text())
    require(manifest["schema"] == "nyc-gpu-textures.v1", "GPU manifest")
    entries = {x["sourceSHA256"]: x for x in manifest["textures"]}
    require(len(entries) == len(manifest["textures"]), "duplicate GPU image")
    roles = {}
    for record in catalogue["records"]:
        if record["id"] != "futuristic-electric-pickup":
            continue
        idx = root / record["index"]
        index = json.loads(read(root, record["index"], idx.stat().st_size, record["indexSHA256"]))
        require(index["sourceSHA256"] == record["sourceSHA256"], "pickup source pin")
        for n, image in enumerate(index["images"]):
            roles.setdefault(image["sha256"], set()).update(roles_for(index, n))
    sources = [x for x in catalogue["textures"] if x["sha256"] in roles and x["mimeType"] in ("image/jpeg", "image/png")]
    require(len(sources) == 3 and len(sources) <= MAX_NEW, "expected original pickup images")
    additions = []
    with tempfile.TemporaryDirectory(dir=gpu) as temporary:
        work = Path(temporary)
        total = sum(x["bytes"] for x in entries.values())
        for source in sources:
            digest = source["sha256"]
            require(digest not in entries and not (gpu / (digest + ".gpu")).exists(), "existing GPU image")
            raw = read(root, source["path"], source["bytes"], digest)
            fmt = "JPEG" if source["mimeType"] == "image/jpeg" else "PNG"
            payload, info = transcode(raw, fmt, roles[digest], compiler, work)
            entry = dict(info, sourceSHA256=digest, path=digest + ".gpu", sha256=sha(payload),
                         format="astc4x4", bytes=len(payload))
            total += len(payload)
            require(total <= MAX_CATALOGUE, "combined native GPU budget")
            (work / entry["path"]).write_bytes(payload)
            entries[digest] = entry
            additions.append(entry)
            print("V15_PICKUP_TEXTURE", digest, info["width"], info["height"],
                  len(payload), sorted(roles[digest]), flush=True)
        manifest["textures"] = [entries[key] for key in sorted(entries)]
        new = work / "manifest.json"
        new.write_text(json.dumps(manifest, sort_keys=True, indent=2) + "\n")
        for entry in additions:
            os.replace(work / entry["path"], gpu / entry["path"])
        os.replace(new, manifest_path)
    print("V15_PICKUP_TEXTURE PASS", len(additions), sum(x["bytes"] for x in additions), "bytes", flush=True)

if __name__ == "__main__":
    extend(Path(sys.argv[1]))
