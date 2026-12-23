#!/usr/bin/env python3
"""Exercise actual producer/consumer provenance and pack verification.

The four tiny payloads below are intentionally synthetic fixtures: the test
does not claim conversion, renderer, Metal, or original-asset acceptance.
The reusable Ubuntu producer checks the real original assets separately.
"""
from __future__ import annotations

import copy
import hashlib
import importlib.util
import io
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
import zipfile

sys.dont_write_bytecode = True
HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]


def load(name):
    spec = importlib.util.spec_from_file_location(name, HERE / (name + ".py"))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


road = load("v15-road-runtime-staging")
prov = road.rebuild_provenance
verifier = load("verify-v15-road-bundle")
ready = load("v15-protection-readiness")
RUN = 51000000001
ARTIFACT_ID = 18000000001


def digest(data):
    return hashlib.sha256(data).hexdigest()


def encode(value):
    return json.dumps(value, sort_keys=True).encode()


def put(root, name, data):
    path = root / name
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)
    return {"path": name, "bytes": len(data), "sha256": digest(data)}


def git(repo, *args):
    return subprocess.check_output(["git", "-C", str(repo), *args], text=True).strip()


class RebuildTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="nyc-road-rebuild-test-")
        self.root = Path(self.temp.name)
        self.repo = self.root / "repo"
        self.repo.mkdir()
        for name in prov.INPUTS:
            put(self.repo, name, (REPO / name).read_bytes())
        for name in (
            "project.yml",
            "Apps/NYC-iOS/NativeV8/NYCV15RoadRuntimePack.swift",
            "Apps/NYC-iOS/NativeV8/NYCV15RoadResidency.swift",
            "Engine/Native/World/NYCV15RoadFleet.h",
        ):
            put(self.repo, name, (REPO / name).read_bytes())
        git(self.repo, "init", "-q")
        git(self.repo, "add", ".")
        git(self.repo, "-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid",
            "commit", "-qm", "exact fixture checkout")
        self.commit = git(self.repo, "rev-parse", "HEAD")
        self.identity = prov.build_receipt(self.repo, self.commit, RUN)
        self.pack = self.root / "pack"
        self.pack.mkdir()
        rows = []
        for family, (asset, pin) in verifier.PINS.items():
            geometry = f"synthetic geometry {asset}".encode()
            image = f"synthetic image {asset}".encode()
            image_hash = digest(image)
            gpu_bytes = f"synthetic GPU blocks {asset}".encode()
            gpu = put(self.pack, "GPU/" + image_hash + ".gpu", gpu_bytes)
            texture = {"schema": "nyc-gpu-textures.v1", "textures": [
                {"path": image_hash + ".gpu", "sourceSHA256": image_hash,
                 "bytes": gpu["bytes"], "sha256": gpu["sha256"]}]}
            index = {"sourceSHA256": pin, "source": asset + "/lod2.glb",
                     "geometry": {"sha256": digest(geometry)}, "images": [{"sha256": image_hash}]}
            rows.append({"family": family, "asset": asset, "lod": 2, "sourceSHA256": pin,
                         "index": put(self.pack, asset + "/lod2.json", encode(index)),
                         "geometry": put(self.pack, asset + "/lod2.meshbin", geometry),
                         "textureManifest": put(self.pack, asset + "/GPU_TEXTURE_MANIFEST.json", encode(texture))})
        self.inner = {"schema": 2, "sourceCommit": prov.SOURCE_COMMIT,
                      "conversionRun": RUN, "bindingRun": RUN, **self.identity, "rows": rows}
        self.write_inner(self.inner)
        self.api = self.root / "artifacts.json"
        self.destination = self.repo / "Build/NativeWorld/V15RoadRuntime"
        self.out = self.root / "RoadRuntimeStaging.json"
        self.app = self.root / "VeilLinkNYC.app"
        self.archive = None

    def tearDown(self):
        self.temp.cleanup()

    def write_inner(self, inner):
        put(self.pack, "ROAD_RUNTIME.json", encode(inner))

    def prepare_archive(self, *, expired=False, artifact_id=ARTIFACT_ID, absent=False):
        data = io.BytesIO()
        with zipfile.ZipFile(data, "w", zipfile.ZIP_DEFLATED) as archive:
            for path in sorted(self.pack.rglob("*")):
                if path.is_file():
                    archive.writestr(path.relative_to(self.pack).as_posix(), path.read_bytes())
        self.archive = data.getvalue()
        payload = {"total_count": 0, "artifacts": []} if absent else {
            "total_count": 1, "artifacts": [{
                "id": artifact_id, "name": road.REBUILT_ARTIFACT, "expired": expired,
                "size_in_bytes": len(self.archive),
                "archive_download_url": "https://api.github.com/example/fixture.zip"}]}
        self.api.write_bytes(encode(payload))

    def stage(self, **kwargs):
        return road.stage(self.repo, self.commit, RUN, road.REBUILT_ARTIFACT, self.api,
                          self.destination, self.out, fetch=lambda *_: self.archive,
                          rebuilt_artifact_id=kwargs.get("artifact_id", ARTIFACT_ID),
                          rebuilt_archive_digest=kwargs.get("archive_digest", digest(self.archive)))

    def finalize(self):
        shutil.copytree(self.destination, self.app / road.ROOT, dirs_exist_ok=True)
        return road.finalize(self.repo, self.commit, self.app, self.out, self.out)

    def inspection(self):
        return {"files": [{**row, "path": road.ROOT + "/" + row["path"]}
                          for row in road.app_road_rows(self.app)]}

    def test_full_archive_to_app_and_receipt_recovery(self):
        self.prepare_archive()
        staged = self.stage()
        self.assertEqual(staged["reason"], "same-workflow-rebuilt")
        self.assertEqual(staged["rebuild"]["producerCommit"], self.commit)
        self.assertTrue(staged["verification"]["passed"])
        finalized = self.finalize()
        self.assertTrue(finalized["appVerification"]["passed"])
        self.assertEqual(finalized["stagedInventory"], {
            key: finalized["appMembership"][key] for key in staged["stagedInventory"]})
        self.assertEqual(ready.road_errors(finalized, self.commit, self.inspection(), self.repo), [])
        for key, value in (
            ("runId", RUN + 1), ("producerCommit", "0" * 40),
            ("sourceLockSHA256", "0" * 64), ("recipeSHA256", "0" * 64),
            ("archiveSHA256", "0" * 64), ("artifactId", ARTIFACT_ID + 1),
        ):
            mutated = copy.deepcopy(finalized)
            mutated["rebuild"][key] = value
            self.assertTrue(ready.road_errors(mutated, self.commit, self.inspection(), self.repo), key)
        mutated = copy.deepcopy(finalized)
        mutated["appVerification"]["passed"] = False
        self.assertTrue(ready.road_errors(mutated, self.commit, self.inspection(), self.repo))
        self.assertEqual(ready.road_errors(finalized, self.commit, self.inspection(), self.repo), [])

    def test_wrong_archive_id_digest_absent_expired(self):
        for config, args in [
            ({}, {"archive_digest": "0" * 64}),
            ({"artifact_id": ARTIFACT_ID + 1}, {}),
            ({"expired": True}, {}),
            ({"absent": True}, {}),
        ]:
            self.prepare_archive(**config)
            with self.assertRaises(ValueError):
                self.stage(**args)
            self.assertFalse(self.out.exists())
        self.prepare_archive()
        self.assertTrue(self.stage()["verification"]["passed"])

    def test_resealed_bad_source_receipts_are_rejected(self):
        for key, value in (
            ("schema", 1), ("bindingRun", RUN + 1), ("conversionRun", RUN + 1),
            ("producerCommit", "0" * 40), ("recipeSHA256", "0" * 64),
            ("sourceLockSHA256", "0" * 64), ("sourceCommit", "0" * 40),
            ("rows", self.inner["rows"][:-1]),
        ):
            wrong = copy.deepcopy(self.inner)
            wrong[key] = value
            self.write_inner(wrong)
            self.prepare_archive()
            with self.assertRaises(ValueError, msg=key):
                self.stage()
            self.assertFalse(self.out.exists())
        self.write_inner(self.inner)
        self.prepare_archive()
        self.assertTrue(self.stage()["verification"]["passed"])

    def test_app_membership_mutation_blocks_finalization(self):
        self.prepare_archive()
        self.stage()
        shutil.copytree(self.destination, self.app / road.ROOT)
        member = self.app / road.ROOT / "electric-gt/lod2.meshbin"
        original = member.read_bytes()
        member.write_bytes(bytes([original[0] ^ 1]) + original[1:])
        with self.assertRaises(ValueError):
            road.finalize(self.repo, self.commit, self.app, self.out, self.out)
        member.write_bytes(original)
        self.assertTrue(road.finalize(self.repo, self.commit, self.app, self.out, self.out)["appVerification"]["passed"])

    def test_input_change_invalidates_archive_even_if_head_unchanged(self):
        self.prepare_archive()
        native = self.repo / "Engine/Native/World/NYCV15RoadFleet.h"
        original = native.read_bytes()
        native.write_bytes(original + b"\n// fixture mutation\n")
        self.assertNotEqual(prov.fingerprint(self.repo), self.identity["recipeSHA256"])
        with self.assertRaises(ValueError):
            self.stage()
        native.write_bytes(original)
        self.assertTrue(self.stage()["verification"]["passed"])

    def test_rebuilt_verifier_requires_external_expected_identity(self):
        with self.assertRaises(ValueError):
            verifier.verify(self.pack)
        with self.assertRaises(ValueError):
            verifier.verify(self.pack, RUN)
        verifier.verify(self.pack, RUN, self.commit, self.identity["recipeSHA256"])
        # Legacy reader still accepts a genuine historical receipt format for
        # exactly the historical pair; not a claim of real historical bytes.
        historical = copy.deepcopy(self.inner)
        for name in self.identity:
            del historical[name]
        historical.update(schema=1, bindingRun=48962103468, conversionRun=48207647807)
        self.write_inner(historical)
        verifier.verify(self.pack, 48962103468)
        with self.assertRaises(ValueError):
            verifier.verify(self.pack, RUN, self.commit, self.identity["recipeSHA256"])


if __name__ == "__main__":
    unittest.main(verbosity=2)
