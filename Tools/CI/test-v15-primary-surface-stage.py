"""Exercise the actual pinned-stage extraction logic using tiny fixtures."""
import hashlib
import importlib.util
from pathlib import Path
import tempfile
import unittest
import zipfile
import stat

spec = importlib.util.spec_from_file_location(
    "primary_stage", Path(__file__).with_name("stage-v15-primary-surface.py"))
stage = importlib.util.module_from_spec(spec)
spec.loader.exec_module(stage)


class StageTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        self.world = self.root / "NativeWorld"
        self.archive = self.root / "fixture.zip"
        self.occupied = set()

    def tearDown(self):
        self.temp.cleanup()

    def write(self, entries):
        with zipfile.ZipFile(self.archive, "w") as z:
            for name, data in entries:
                z.writestr(name, data)

    def extract(self, prefix="", target=""):
        with zipfile.ZipFile(self.archive) as z:
            return stage.extract_verified(z, self.world, target, prefix, self.occupied)

    def test_filtered_resources_and_bytes(self):
        self.write([("V14StreetAudio/a.bin", b"abc"), ("other", b"skip")])
        self.assertEqual(self.extract("V14StreetAudio/"), 1)
        self.assertEqual((self.world / "V14StreetAudio/a.bin").read_bytes(), b"abc")
        self.assertFalse((self.world / "other").exists())

    def test_namespace_target(self):
        self.write([("receipt.json", b"{}")])
        self.extract(target="V15Ownership")
        self.assertEqual((self.world / "V15Ownership/receipt.json").read_bytes(), b"{}")

    def test_cross_archive_collision(self):
        self.write([("x.bin", b"first")])
        self.extract()
        self.write([("X.BIN", b"second")])
        with self.assertRaises(ValueError):
            self.extract()
        self.assertEqual((self.world / "x.bin").read_bytes(), b"first")

    def test_internal_alias(self):
        self.write([("a", b"a"), ("A", b"b")])
        with self.assertRaises(ValueError):
            self.extract()
        self.assertFalse(self.world.exists())

    def test_unsafe_names(self):
        for name in ("../outside", "/absolute", "a/../b", "a//b", "a\\b", "C:/b"):
            self.write([(name, b"bad")])
            with self.subTest(name=name), self.assertRaises(ValueError):
                self.extract()
        self.assertFalse(self.world.exists())

    def test_file_directory_alias(self):
        self.write([("a/b", b"child"), ("a", b"parent")])
        with self.assertRaises(ValueError):
            self.extract()
        self.assertFalse(self.world.exists())

    def test_symlink(self):
        info = zipfile.ZipInfo("link")
        info.create_system = 3
        info.external_attr = (stat.S_IFLNK | 0o777) << 16
        self.write([(info, b"../outside")])
        with self.assertRaises(ValueError):
            self.extract()

    def test_empty_filter(self):
        self.write([("other", b"skip")])
        with self.assertRaises(ValueError):
            self.extract("required/")


if __name__ == "__main__":
    unittest.main()
