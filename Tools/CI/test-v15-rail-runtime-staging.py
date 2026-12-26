#!/usr/bin/env python3
"""Mutation tests for the exact same-run rail producer -> app contract."""
import copy
import hashlib
import importlib.util
import io
import json
from pathlib import Path
import plistlib
import shutil
import tempfile
import unittest
import zipfile

spec = importlib.util.spec_from_file_location("rail", Path(__file__).with_name("v15-rail-runtime-staging.py"))
rail = importlib.util.module_from_spec(spec)
spec.loader.exec_module(rail)
REPO = Path(__file__).resolve().parents[2]
COMMIT = "a"*40
MANIFEST = "b"*64
RUN = 1234
ID = 4567


class TestRail(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.pack = self.root/"pack"
        self.pack.mkdir()
        lock = json.loads((REPO/"Tools/CI/v15-transport-lock.json").read_bytes())
        rows = []
        for archive in lock["archives"]:
            for asset in archive["assets"]:
                if asset["id"] not in rail.VARIANTS:
                    continue
                lod = rail.VARIANTS[asset["id"]]
                variant = next(v for v in asset["variants"] if v["lod"] == lod)
                stem = f"{asset['id']}/lod{lod}"
                geometry = self.put(stem+".meshbin", b"mesh fixture")
                image = b"original-image-fixture"
                digest = hashlib.sha256(image).hexdigest()
                ref = self.put("images/"+digest+".png", image)
                source_image = {"sha256": digest, "mimeType": "image/png", "bytes": len(image)}
                image_ref = {**ref, "sourceSHA256": digest, "width": None,
                             "height": None, "sourceMip": 0}
                n = variant["embeddedImageCount"]
                index = {"schema": "nyc-indexed-vehicle.v1", "source": variant["path"],
                         "sourceSHA256": variant["sha256"], "triangles": 4,
                         "geometry": {**geometry, "path": f"lod{lod}.meshbin"},
                         "meshes": [{}]*variant["meshCount"],
                         "materials": [{}]*variant["materialCount"],
                         "images": [source_image]*n}
                rows.append({"id": asset["id"], "lod": lod, "sourceSHA256": variant["sha256"],
                             "triangles": 4, "index": self.put(stem+".json", json.dumps(index).encode()),
                             "geometry": geometry, "images": [image_ref]*n})
        self.receipt = {"schema": 2, "sourceCommit": rail.STAGING, "producerCommit": COMMIT,
                        "convertedRun": RUN, "conversionManifestSHA256": MANIFEST, "rows": rows}
        self.write_receipt()

    def put(self, rel, data):
        path = self.pack/rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
        return {"path": rel, "bytes": len(data), "sha256": hashlib.sha256(data).hexdigest()}

    def write_receipt(self):
        self.put("RAIL_MODELS.json", json.dumps(self.receipt).encode())

    def verify(self):
        return rail.verify_pack(REPO, self.pack, COMMIT, RUN, MANIFEST)

    def archive(self, extra=None):
        buffer = io.BytesIO()
        with zipfile.ZipFile(buffer, "w") as z:
            for p in sorted(self.pack.rglob("*")):
                if p.is_file():
                    z.write(p, p.relative_to(self.pack).as_posix())
            if extra:
                z.writestr(extra, b"unknown")
        return buffer.getvalue()

    def metadata(self, raw):
        digest = hashlib.sha256(raw).hexdigest()
        meta = {"id": ID, "name": rail.ARTIFACT, "expired": False, "digest": "sha256:"+digest,
                "workflow_run": {"id": RUN, "head_sha": COMMIT}, "size_in_bytes": len(raw),
                "archive_download_url": "https://api.github.com/example"}
        return meta, {"total_count": 1, "artifacts": [copy.deepcopy(meta)]}, digest

    def install(self):
        raw = self.archive()
        m, l, d = self.metadata(raw)
        receipt = rail.stage(REPO, self.root/"stage", raw, m, l, ID, d, COMMIT, RUN, MANIFEST)
        app = self.root/"Fixture.app"
        dest = app/rail.ROOT
        dest.parent.mkdir(parents=True)
        shutil.copytree(self.root/"stage", dest)
        (app/"Info.plist").write_bytes(plistlib.dumps({"NYCBuildCommit": COMMIT}))
        return app, receipt

    def test_valid_pack_and_app(self):
        self.assertEqual(self.verify()["memberCount"], 6)
        app, receipt = self.install()
        self.assertEqual(rail.finalize(REPO, app, receipt, COMMIT, RUN, MANIFEST)["status"],
                         "staged-verified")

    def test_provenance_fields(self):
        for key, bad in (("convertedRun", RUN+1), ("producerCommit", "c"*40),
                         ("sourceCommit", "d"*40), ("conversionManifestSHA256", "e"*64),
                         ("schema", 1)):
            old = self.receipt[key]
            self.receipt[key] = bad
            self.write_receipt()
            with self.subTest(key=key), self.assertRaises(ValueError):
                self.verify()
            self.receipt[key] = old
        self.write_receipt()
        self.verify()

    def test_source_pin(self):
        self.receipt["rows"][0]["sourceSHA256"] = "f"*64
        self.write_receipt()
        with self.assertRaises(ValueError):
            self.verify()

    def test_same_size_geometry_change(self):
        p = self.pack/self.receipt["rows"][0]["geometry"]["path"]
        p.write_bytes(b"x"*p.stat().st_size)
        with self.assertRaises(ValueError):
            self.verify()

    def test_unknown_member(self):
        self.put("extra.bin", b"extra")
        with self.assertRaises(ValueError):
            self.verify()

    def test_missing_member(self):
        (self.pack/self.receipt["rows"][0]["geometry"]["path"]).unlink()
        with self.assertRaises(ValueError):
            self.verify()

    def test_image_identity(self):
        self.receipt["rows"][0]["images"][0]["sourceSHA256"] = "0"*64
        self.write_receipt()
        with self.assertRaises(ValueError):
            self.verify()

    def test_artifact_api_binding(self):
        raw = self.archive()
        m, l, d = self.metadata(raw)
        self.assertEqual(rail.validate_artifact(m, l, ID, d, COMMIT, RUN), len(raw))
        for key, value in (("id", 7), ("expired", True), ("digest", "sha256:"+"0"*64),
                           ("workflow_run", {"id": RUN+1, "head_sha": COMMIT}),
                           ("workflow_run", {"id": RUN, "head_sha": "0"*40})):
            bad = {**m, key: value}
            with self.subTest(key=key, value=value), self.assertRaises(ValueError):
                rail.validate_artifact(bad, l, ID, d, COMMIT, RUN)
        with self.assertRaises(ValueError):
            rail.validate_artifact(m, {"total_count": 2, "artifacts": [m, m]},
                                   ID, d, COMMIT, RUN)

    def test_archive_digest_and_collision(self):
        raw = self.archive("rail-models.JSON")
        m, l, d = self.metadata(raw)
        with self.assertRaises(ValueError):
            rail.stage(REPO, self.root/"stage", raw, m, l, ID, d, COMMIT, RUN, MANIFEST)
        self.assertFalse((self.root/"stage").exists())
        raw = self.archive()
        m, l, d = self.metadata(raw)
        with self.assertRaises(ValueError):
            rail.stage(REPO, self.root/"stage", raw+b"x", m, l, ID, d, COMMIT, RUN, MANIFEST)

    def test_app_mutation_and_wrong_build(self):
        app, receipt = self.install()
        p = app/rail.ROOT/self.receipt["rows"][0]["geometry"]["path"]
        original = p.read_bytes()
        p.write_bytes(b"x"*len(original))
        with self.assertRaises(ValueError):
            rail.finalize(REPO, app, receipt, COMMIT, RUN, MANIFEST)
        p.write_bytes(original)
        (app/"Info.plist").write_bytes(plistlib.dumps({"NYCBuildCommit": "0"*40}))
        with self.assertRaises(ValueError):
            rail.finalize(REPO, app, receipt, COMMIT, RUN, MANIFEST)

    def test_final_receipt_revalidated(self):
        app, receipt = self.install()
        final = rail.finalize(REPO, app, receipt, COMMIT, RUN, MANIFEST)
        self.assertEqual(rail.verify_final_receipt(REPO, app, final, COMMIT), final)
        wrong = copy.deepcopy(final)
        wrong["appMembership"]["memberCount"] += 1
        with self.assertRaises(ValueError):
            rail.verify_final_receipt(REPO, app, wrong, COMMIT)
        with self.assertRaises(ValueError):
            rail.verify_final_receipt(REPO, app, receipt, COMMIT)

    def test_stage_preserves_existing(self):
        raw = self.archive()
        m, l, d = self.metadata(raw)
        destination = self.root/"stage"
        destination.mkdir()
        marker = destination/"keep"
        marker.write_bytes(b"previous")
        with self.assertRaises(ValueError):
            rail.stage(REPO, destination, raw, m, l, ID, d, COMMIT, RUN, MANIFEST)
        self.assertEqual(marker.read_bytes(), b"previous")


if __name__ == "__main__":
    unittest.main()
