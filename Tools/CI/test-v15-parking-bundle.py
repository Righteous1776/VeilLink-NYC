#!/usr/bin/env python3
"""Negative regressions on the exact qualified parking asset candidate."""
import importlib.util
import shutil
import tempfile
from pathlib import Path
import sys

spec = importlib.util.spec_from_file_location("parking", Path(__file__).with_name("verify-v15-parking-bundle.py"))
parking = importlib.util.module_from_spec(spec)
spec.loader.exec_module(parking)


def reject(root, label, action):
    with tempfile.TemporaryDirectory() as scratch:
        copy = Path(scratch) / "pack"
        shutil.copytree(root, copy)
        action(copy)
        try:
            parking.verify(copy)
        except (ValueError, OSError, KeyError):
            print("REJECT", label)
            return
        raise AssertionError("accepted " + label)


def main(root):
    report = parking.verify(root)
    assert report["triangles"] == 197470 and not report["worldAuthority"]
    packet = parking.load_receipt(root)
    geometry = packet["rows"][0]["geometry"]["path"]

    def corrupt(copy):
        with (copy / geometry).open("r+b") as stream:
            byte = stream.read(1)
            stream.seek(0)
            stream.write(bytes([byte[0] ^ 1]))

    def truncate(copy):
        with (copy / geometry).open("r+b") as stream:
            stream.truncate(1)

    def substitute(copy):
        path = copy / geometry
        real = path.with_suffix(".backup")
        path.rename(real)
        path.symlink_to(real.name)

    def forged(copy):
        path = copy / "PARKING_METAL.json"
        path.write_bytes(path.read_bytes() + b" ")

    reject(root, "modified geometry", corrupt)
    reject(root, "truncated geometry", truncate)
    reject(root, "symlink substitution", substitute)
    reject(root, "receipt altered", forged)
    reject(root, "missing payload", lambda copy: (copy / geometry).unlink())
    reject(root, "unexpected payload", lambda copy: (copy / "unlisted.txt").write_text("unexpected"))
    print("V15_PARKING_BUNDLE_NEGATIVE PASS 6")


if __name__ == "__main__":
    main(Path(sys.argv[1]))
