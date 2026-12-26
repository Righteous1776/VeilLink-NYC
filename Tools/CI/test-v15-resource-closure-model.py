#!/usr/bin/env python3
"""Adversarial fixtures for scoped resource joins. No app or IPA creation."""
import hashlib
import importlib.util
import io
import pathlib
import tarfile
import tempfile
import unittest
import zipfile

spec=importlib.util.spec_from_file_location("model",pathlib.Path(__file__).with_name(
    "v15-resource-closure-model.py"))
m=importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)

def item(name,data):
    return m.measure(io.BytesIO(data),len(data),name)

def census(*rows):
    return dict(files=list(rows),prefix=m.PREFIX,compressionLevel=6)

def receipt(kind="actual-simulator-app",sha="a"*40,version="1"):
    return dict(kind=kind,sourceCommit=sha,zlibVersion=version)

class ClosureTests(unittest.TestCase):
    def test_union_native_only_exact_and_accounted(self):
        base=census(item("VeilLinkNYC",b"new binary"),item("NativeWorld/a",b"a"))
        other=census(item("VeilLinkNYC",b"other binary"),
                     item("NativeWorld/a",b"a"),item("NativeWorld/b",b"b"))
        r=m.compare(base,other,receipt(),receipt())
        self.assertEqual(r["additionalMembers"],["NativeWorld/b"])
        self.assertEqual(r["identicalMembers"],["NativeWorld/a"])
        self.assertEqual(r["modeledUnionMemberCount"],3)
        self.assertEqual(r["modeledUnionLogicalBytes"],12)
        self.assertTrue(r["sameSource"])
        self.assertFalse(r["dependencyClosureAccepted"])
        self.assertFalse(r["primaryAndSupplementaryAppsActuallyCombined"])
        self.assertEqual(sum(v["modeledMemberBytes"] for v in r["modeledRoots"].values())
                         + r["modeledZIP"]["endBytes"],r["modeledZIP"]["archiveBytes"])

    def test_conflicts_do_not_produce_model(self):
        base=census(item("NativeWorld/park/a",b"abc"))
        for name in ("NativeWorld/park/a","NativeWorld/park/A"):
            r=m.compare(base,census(item(name,b"xbc")),receipt(),receipt())
            self.assertEqual(len(r["conflicts"]),1)
            self.assertIsNone(r["modeledZIP"])
            self.assertIsNone(r["combinedCoverage"])

    def test_reject_parent_collision_and_file_directory_conflict(self):
        base=census(item("NativeWorld/park/a",b"abc"))
        for name in ("NativeWorld/Park/b","NativeWorld/park/a/deep"):
            with self.assertRaises(ValueError):
                m.compare(base,census(item(name,b"new")),receipt(),receipt())

    def test_source_and_compression_scope(self):
        r=m.compare(census(item("NativeWorld/a",b"aaa")),
                    census(item("NativeWorld/b",b"bbb")),receipt(),
                    receipt("historical-retained-world-archive","b"*40,"2"))
        self.assertFalse(r["sameSource"])
        self.assertFalse(r["sameZlib"])
        self.assertFalse(r["actualIPA"])
        self.assertFalse(r["releaseAccepted"])

    def make_archive(self, root, extra=None):
        path=pathlib.Path(root)/"archive.zip"
        tarpath=pathlib.Path(root)/"V8SimulatorApp.tar.gz"
        with tarfile.open(tarpath,"w:gz") as t:
            for name,data in (("VeilLinkNYC.app/VeilLinkNYC",b"old binary"),
                              ("VeilLinkNYC.app/NativeWorld/world-lines.bin",b"world")):
                row=tarfile.TarInfo(name);row.size=len(data)
                t.addfile(row,io.BytesIO(data))
            if extra:
                t.addfile(extra)
        with zipfile.ZipFile(path,"w") as z:
            z.write(tarpath,tarpath.name)
        return path,hashlib.sha256(path.read_bytes()).hexdigest()

    def test_archive_hash_and_resource_only(self):
        with tempfile.TemporaryDirectory() as root:
            path,sha=self.make_archive(root)
            rows,source=m.retained_archive(path,sha,"a"*40)
            self.assertEqual([x["path"] for x in rows["files"]],["NativeWorld/world-lines.bin"])
            self.assertEqual(source["archiveSHA256"],sha)
            self.assertFalse(m.coverage({x["path"]:x for x in rows["files"]})
                             ["primary-geography"]["present"])
            staged = pathlib.Path(root) / "NativeWorld"
            staged.mkdir()
            staged_rows, _ = m.retained_archive(path, sha, "a"*40, staged)
            self.assertEqual(staged_rows, rows)
            self.assertEqual(list(staged.iterdir()), [staged / "world-lines.bin"])
            self.assertEqual((staged / "world-lines.bin").read_bytes(), b"world")
            with self.assertRaises(ValueError):
                m.retained_archive(path,"0"*64,"a"*40)

    def test_archive_rejects_unsafe_resource(self):
        for extra in (tarfile.TarInfo("../escape"),tarfile.TarInfo(
                "VeilLinkNYC.app/NativeWorld/WORLD-LINES.BIN"),tarfile.TarInfo(
                "VeilLinkNYC.app/NativeWorld/link")):
            extra.type=tarfile.SYMTYPE
            extra.linkname="/outside"
            with tempfile.TemporaryDirectory() as root:
                path,sha=self.make_archive(root,extra)
                with self.assertRaises(ValueError):
                    m.retained_archive(path,sha,"a"*40)

if __name__=="__main__":
    unittest.main(verbosity=2)
