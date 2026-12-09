#!/usr/bin/env python3
"""Extract only pinned original transport models from the already imported archives."""
import hashlib
import json
import shutil
import stat
import sys
import tempfile
import zipfile
from pathlib import Path, PurePosixPath

LOCK = Path(__file__).with_name("v15-transport-lock.json")
MAX_SOURCE = 32 * 1024 * 1024
def require(ok, message):
    if not ok:
        raise ValueError(message)
def digest(data):
    return hashlib.sha256(data).hexdigest()
def extract(staging, output):
    lock = json.loads(LOCK.read_text())
    require(lock["schema"] == 1 and len(lock["archives"]) == 3, "lock schema")
    require(not output.exists(), "output must be new")
    output.parent.mkdir(parents=True, exist_ok=True)
    count = 0
    ids = set()
    with tempfile.TemporaryDirectory(dir=output.parent) as temporary:
        target = Path(temporary) / "source"
        target.mkdir()
        for archive in lock["archives"]:
            src = staging / archive["file"]
            require(src.is_file() and not src.is_symlink(), "source archive")
            require(src.stat().st_size == archive["bytes"] <= MAX_SOURCE, "archive extent")
            require(digest(src.read_bytes()) == archive["sha256"], "archive digest")
            with zipfile.ZipFile(src) as package:
                entries = package.infolist()
                require(len(entries) <= 128, "archive entry cap")
                names = set()
                for item in entries:
                    name = PurePosixPath(item.filename)
                    require(not name.is_absolute() and ".." not in name.parts and "\\" not in item.filename,
                            "unsafe archive path")
                    require(item.filename not in names and not stat.S_ISLNK(item.external_attr >> 16), "duplicate/symlink")
                    names.add(item.filename)
                for asset in archive["assets"]:
                    name = asset["id"]
                    require(name not in ids and asset["license"] == "CC0-1.0", "identity/license")
                    ids.add(name)
                    for v in asset["variants"]:
                        # Publisher archives can contain a wrapping directory.
                        matches = [i for i in entries if not i.is_dir() and
                                   (i.filename == v["path"] or i.filename.endswith("/" + v["path"]))]
                        require(len(matches) == 1, "exact source member: " + v["path"])
                        item = matches[0]
                        require(item.file_size == v["bytes"] <= MAX_SOURCE, "member extent")
                        raw = package.read(item)
                        require(len(raw) == v["bytes"] and digest(raw) == v["sha256"], "member digest")
                        folder = target / name
                        folder.mkdir(exist_ok=True)
                        path = folder / ("lod" + str(v["lod"]) + ".glb")
                        require(not path.exists(), "duplicate LOD")
                        path.write_bytes(raw)
                        count += 1
        require(count == 28 and len(ids) == 10, "incomplete transport intake")
        shutil.copyfile(LOCK, target / "SOURCE_LOCK.json")
        target.rename(output)
    print("V15_TRANSPORT_SOURCE PASS", len(ids), "models", count, "variants")
if __name__ == "__main__":
    extract(Path(sys.argv[1]), Path(sys.argv[2]))
