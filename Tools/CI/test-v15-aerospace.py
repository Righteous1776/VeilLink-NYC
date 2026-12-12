#!/usr/bin/env python3
"""Independent synthetic metadata regression; not source or rendering proof."""
import importlib.util
import tempfile
import unittest
from pathlib import Path

spec = importlib.util.spec_from_file_location("stage", Path(__file__).with_name("stage-v15-aerospace.py"))
stage = importlib.util.module_from_spec(spec)
spec.loader.exec_module(stage)


class Aerospace(unittest.TestCase):
    def test_pinned_families(self):
        for profile, expected in (("aviation", 12), ("space", 18)):
            commit, pins = stage.locked(profile)
            self.assertEqual(len(commit), 40)
            self.assertEqual(len(pins), expected)
            self.assertEqual({row["license"] for row in pins.values()}, {"CC0-1.0"})

    def test_unique(self):
        with self.assertRaises(ValueError):
            stage.unique([{"id": "a"}, {"id": "a"}], lambda x: x["id"])

    def test_path_and_hash(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            data = b"fixture"
            (root / "asset").write_bytes(data)
            self.assertEqual(stage.read(root, "asset", stage.digest(data), len(data)), data)
            for path in ("../asset", "/asset", "x//asset", "x/../asset", "x\\asset"):
                with self.assertRaises(ValueError):
                    stage.read(root, path)
            with self.assertRaises(ValueError):
                stage.read(root, "asset", "0" * 64)
            with self.assertRaises(ValueError):
                stage.read(root, "asset", size=100)
            with self.assertRaises(ValueError):
                stage.read(root, "asset", cap=1)
            (root / "link").symlink_to(root / "asset")
            with self.assertRaises(ValueError):
                stage.read(root, "link")

    def test_inventory(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            inventory = {}
            a = stage.put(root, "a/file", b"x", inventory)
            b = stage.put(root, "a/file", b"x", inventory)
            self.assertEqual(a, b)
            self.assertEqual(len(inventory), 1)
            with self.assertRaises(ValueError):
                stage.put(root, "a/file", b"y", inventory)

    def test_mip_layout(self):
        image = {"sha256": "1" * 64}
        row = {"sourceSHA256": image["sha256"], "format": "etc2rgba8",
               "transfer": "sRGB", "width": 8, "height": 4,
               "path": image["sha256"] + ".gpu", "sha256": "2" * 64,
               "bytes": 48, "mips": [
                   {"level": 0, "width": 8, "height": 4, "offset": 0,
                    "bytes": 32, "bytesPerRow": 32},
                   {"level": 1, "width": 4, "height": 2, "offset": 32,
                    "bytes": 16, "bytesPerRow": 16},
               ]}
        stage.check_gpu(row, image)
        for field, value in (("offset", 31), ("width", 5), ("bytesPerRow", 8)):
            copy = dict(row, mips=[dict(x) for x in row["mips"]])
            copy["mips"][1][field] = value
            with self.assertRaises(ValueError):
                stage.check_gpu(copy, image)
        with self.assertRaises(ValueError):
            stage.check_gpu(dict(row, bytes=49), image)
        with self.assertRaises(ValueError):
            stage.check_gpu(dict(row, path="../a.gpu"), image)


if __name__ == "__main__":
    unittest.main()
