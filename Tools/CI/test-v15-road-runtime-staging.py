#!/usr/bin/env python3
"""Positive/negative/recovery tests for v15-road-runtime-staging.py."""
from __future__ import annotations

import copy
import importlib.util
import io
from pathlib import Path
import tempfile
import unittest
import urllib.request
import zipfile

ROOT = Path(__file__).resolve().parents[2]
ROAD_PATH = ROOT / "Tools" / "CI" / "v15-road-runtime-staging.py"
READY_PATH = ROOT / "Tools" / "CI" / "v15-protection-readiness.py"


def load(path, name):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


road = load(ROAD_PATH, "v15_road_runtime_staging")
ready = load(READY_PATH, "v15_protection_readiness")


class RoadStagingTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix="nyc-road-staging-test-")
        self.root = Path(self.tmp.name)
        self.repo = self.root / "repo"
        self.repo.mkdir()
        (self.repo / "project.yml").write_text(
            "targets:\n  VeilLinkNYC:\n    sources:\n"
            "      - path: Build/NativeWorld\n"
            "        type: folder\n"
            "        buildPhase: resources\n"
            "        optional: true\n", encoding="utf-8")
        swift_dir = self.repo / "Apps" / "NYC-iOS" / "NativeV8"
        swift_dir.mkdir(parents=True)
        (swift_dir / "NYCV15RoadRuntimePack.swift").write_text(
            'enum V15RoadRuntimePack {\n'
            '    static let argument="--nyc-v15-road-fleet"\n'
            '    static func open(requested:UInt32, reserve:Any?) -> [Int:Int] {\n'
            '        guard requested != 0,let reserve else{return [:]}\n'
            '        return [:]\n'
            '    }\n}\n', encoding="utf-8")
        (self.repo / "Build" / "NativeWorld").mkdir(parents=True)
        self.app = self.root / "VeilLinkNYC.app"
        self.app.mkdir()
        (self.app / "Info.plist").write_bytes(b"plist")
        (self.app / "VeilLinkNYC").write_bytes(b"binary")
        self.payload = self.root / "artifacts.json"
        self.output = self.root / "RoadRuntimeStaging.json"
        self.staged = self.root / "RoadRuntimeStaging.staged.json"

    def tearDown(self):
        self.tmp.cleanup()

    def expired_payload(self):
        return {"total_count": 1, "artifacts": [{
            "id": 16611722239, "name": road.ARTIFACT, "expired": True,
            "size_in_bytes": 399239, "created_at": "2026-01-01T00:00:00Z",
            "expires_at": "2026-01-08T00:00:00Z"}]}

    def active_payload(self):
        return {"total_count": 1, "artifacts": [{
            "id": 16611722240, "name": road.ARTIFACT, "expired": False,
            "size_in_bytes": 100, "created_at": "2026-12-20T00:00:00Z",
            "expires_at": "2026-12-27T00:00:00Z",
            "archive_download_url":
                "https://api.github.com/repos/Righteous1776/VeilLink-NYC/actions/artifacts/16611722240/zip"}]}

    def write_payload(self, payload):
        import json
        self.payload.write_text(json.dumps(payload), encoding="utf-8")

    def stage_absent(self):
        self.write_payload(self.expired_payload())
        return road.stage(self.repo, "a" * 40, road.BINDING_RUN, road.ARTIFACT,
                          self.payload, self.repo / "Build" / "NativeWorld" / road.ROOT,
                          self.output)

    def test_expired_artifact_is_explicit_absent_then_finalizes_and_recovers(self):
        receipt = self.stage_absent()
        import shutil
        shutil.copyfile(self.output, self.staged)
        self.assertEqual(receipt["status"], "optional-absent")
        self.assertEqual(receipt["reason"], "artifact-expired")
        self.assertFalse(receipt["silentSkip"])
        self.assertFalse(receipt["requiredForBaseAcceptance"])
        self.assertTrue(receipt["optionalRuntimePack"])
        self.assertEqual(receipt["missingScope"], list(road.MISSING_SCOPE))
        self.assertEqual(receipt["probe"]["matchingCount"], 1)
        self.assertTrue(receipt["probe"]["expired"])
        self.assertEqual(receipt["probe"]["artifactId"], 16611722239)
        finalized = road.finalize(self.repo, "a" * 40, self.app, self.staged, self.output)
        self.assertEqual(finalized["phase"], "finalized")
        self.assertTrue(finalized["appMembership"]["verified"])
        self.assertFalse(finalized["appMembership"]["presentInApp"])
        self.assertIsNone(finalized["appMembership"]["inventorySHA256"])
        self.assertEqual(ready.road_errors(finalized, "a" * 40, {"files": []}), [])

        broken = copy.deepcopy(finalized)
        broken["missingScope"] = []
        self.assertTrue(ready.road_errors(broken, "a" * 40, {"files": []}))
        broken = copy.deepcopy(finalized)
        broken["silentSkip"] = True
        self.assertTrue(ready.road_errors(broken, "a" * 40, {"files": []}))
        broken = copy.deepcopy(finalized)
        broken["requiredForBaseAcceptance"] = True
        self.assertTrue(ready.road_errors(broken, "a" * 40, {"files": []}))
        self.assertEqual(ready.road_errors(finalized, "a" * 40, {"files": []}), [])

        unexpected = self.app / road.ROOT
        unexpected.mkdir(parents=True)
        (unexpected / "ROAD_RUNTIME.json").write_bytes(b"{}")
        with self.assertRaises(ValueError):
            road.finalize(self.repo, "a" * 40, self.app, self.staged, self.output)
        shutil.rmtree(unexpected)
        recovered = road.finalize(self.repo, "a" * 40, self.app, self.staged, self.output)
        self.assertTrue(recovered["appMembership"]["verified"])

    def test_absent_not_present_and_duplicate_or_truncated_api_rejected(self):
        self.write_payload({"total_count": 0, "artifacts": []})
        receipt = road.stage(self.repo, "a" * 40, road.BINDING_RUN, road.ARTIFACT,
                             self.payload, self.repo / "Build" / "NativeWorld" / road.ROOT,
                             self.output)
        self.assertEqual(receipt["reason"], "artifact-not-present-in-run")
        self.assertEqual(receipt["probe"]["matchingCount"], 0)

        duplicate = self.expired_payload()
        duplicate["artifacts"].append(copy.deepcopy(duplicate["artifacts"][0]))
        duplicate["total_count"] = 2
        with self.assertRaises(ValueError):
            road.select_artifact(duplicate, road.ARTIFACT, road.BINDING_RUN)
        truncated = self.expired_payload()
        truncated["total_count"] = 2
        with self.assertRaises(ValueError):
            road.select_artifact(truncated, road.ARTIFACT, road.BINDING_RUN)
        malformed = {"artifacts": []}
        with self.assertRaises(ValueError):
            road.select_artifact(malformed, road.ARTIFACT, road.BINDING_RUN)

    def test_policy_contract_must_keep_road_optional(self):
        road.validate_repo_policy(self.repo)
        project = self.repo / "project.yml"
        original = project.read_text(encoding="utf-8")
        project.write_text(original.replace("optional: true", "optional: false"), encoding="utf-8")
        with self.assertRaises(ValueError):
            road.validate_repo_policy(self.repo)
        project.write_text(original, encoding="utf-8")
        road.validate_repo_policy(self.repo)

    def zip_bytes(self):
        buffer = io.BytesIO()
        with zipfile.ZipFile(buffer, "w") as archive:
            archive.writestr("ROAD_RUNTIME.json", b'{"schema":1}')
            archive.writestr("electric-gt/lod2.json", b'{"fixture":true}')
        return buffer.getvalue()

    def test_staged_verified_then_app_tamper_rejected_and_recovery(self):
        self.write_payload(self.active_payload())
        raw_zip = self.zip_bytes()
        destination = self.repo / "Build" / "NativeWorld" / road.ROOT
        receipt = road.stage(
            self.repo, "b" * 40, road.BINDING_RUN, road.ARTIFACT, self.payload,
            destination, self.output,
            fetch=lambda url, token: raw_zip,
            verify=lambda repo, dest, run_id: {
                "attempted": True, "passed": True, "verifierExit": 0,
                "verifierCommand": "fixture", "verifierOutputSHA256": "c" * 64,
                "verifierOutputTail": "V15_ROAD_BUNDLE PASS"})
        import shutil
        shutil.copyfile(self.output, self.staged)
        self.assertEqual(receipt["status"], "staged-verified")
        self.assertEqual(receipt["reason"], "verified")
        self.assertEqual(receipt["stagedInventory"]["memberCount"], 2)
        app_root = self.app / road.ROOT
        shutil.copytree(destination, app_root)
        finalized = road.finalize(self.repo, "b" * 40, self.app, self.staged, self.output)
        self.assertTrue(finalized["appMembership"]["verified"])
        self.assertTrue(finalized["appMembership"]["presentInApp"])
        self.assertEqual(finalized["appMembership"]["inventorySHA256"],
                         receipt["stagedInventory"]["inventorySHA256"])
        self.assertEqual(finalized["missingScope"], [])
        rows = [{"path": road.ROOT + "/" + row["path"], "bytes": row["bytes"],
                 "sha256": row["sha256"]} for row in road.tree_rows(app_root, road.ROOT)]
        self.assertEqual(ready.road_errors(finalized, "b" * 40, {"files": rows}), [])

        target = app_root / "electric-gt" / "lod2.json"
        original = target.read_bytes()
        target.write_bytes(original[:-1] + b"X")  # same-byte tamper
        with self.assertRaises(ValueError):
            road.finalize(self.repo, "b" * 40, self.app, self.staged, self.output)
        target.write_bytes(original)
        recovered = road.finalize(self.repo, "b" * 40, self.app, self.staged, self.output)
        self.assertTrue(recovered["appMembership"]["verified"])

        extra = app_root / "extra.gpu"
        extra.write_bytes(b"extra")
        with self.assertRaises(ValueError):
            road.finalize(self.repo, "b" * 40, self.app, self.staged, self.output)
        extra.unlink()
        self.assertTrue(road.finalize(self.repo, "b" * 40, self.app, self.staged,
                                      self.output)["appMembership"]["verified"])

    def test_verification_failure_blocks_and_does_not_write_green_receipt(self):
        self.write_payload(self.active_payload())
        raw_zip = self.zip_bytes()
        destination = self.repo / "Build" / "NativeWorld" / road.ROOT
        with self.assertRaises(ValueError):
            road.stage(
                self.repo, "d" * 40, road.BINDING_RUN, road.ARTIFACT, self.payload,
                destination, self.output,
                fetch=lambda url, token: raw_zip,
                verify=lambda repo, dest, run_id: {
                    "attempted": True, "passed": False, "verifierExit": 2,
                    "verifierCommand": "fixture", "verifierOutputSHA256": "e" * 64,
                    "verifierOutputTail": "digest mismatch"})
        self.assertFalse(self.output.exists())

    def test_storage_redirect_does_not_forward_github_credentials(self):
        url = "https://api.github.com/repos/Righteous1776/VeilLink-NYC/actions/artifacts/17637127694/zip"
        req = road.artifact_request(url, "fixture-token")
        self.assertEqual(req.get_header("Authorization"), "Bearer fixture-token")
        req.add_header("Cookie", "fixture-cookie")
        req.add_header("Proxy-Authorization", "fixture-proxy")
        handler = road.ArtifactRedirectHandler()
        signed = "https://artifact-storage.example.invalid/blob?signature=fixture"
        out = handler.redirect_request(req, None, 302, "Found", {}, signed)
        self.assertEqual(out.full_url, signed)
        self.assertFalse({"authorization", "cookie", "proxy-authorization"} &
                         {key.lower() for key, _ in out.header_items()})
        # Even if a caller accidentally used a normal redirected header
        # instead of add_unredirected_header, it must not reach storage.
        normal = urllib.request.Request(url, headers={"Authorization": "Bearer fixture"})
        redirected = handler.redirect_request(normal, None, 302, "Found", {}, signed)
        self.assertFalse(redirected.has_header("Authorization"))
        for bad in ("http://storage.example.invalid/blob", "https://user:pass@storage.example.invalid/blob"):
            with self.assertRaises(ValueError):
                handler.redirect_request(req, None, 302, "Found", {}, bad)
        for bad_api in ("https://api.github.com.evil.invalid/repos/Righteous1776/VeilLink-NYC/actions/artifacts/1/zip",
                        "https://api.github.com/repos/other/project/actions/artifacts/1/zip",
                        url + "?wrong=true", "http://api.github.com/repos/Righteous1776/VeilLink-NYC/actions/artifacts/1/zip"):
            with self.assertRaises(ValueError):
                road.artifact_request(bad_api, "fixture-token")

    def test_unsafe_zip_rejected(self):
        bad = io.BytesIO()
        with zipfile.ZipFile(bad, "w") as archive:
            archive.writestr("../escape.txt", b"bad")
        destination = self.root / "extract"
        with self.assertRaises(ValueError):
            road.extract_archive(bad.getvalue(), destination)
        self.assertFalse((self.root / "escape.txt").exists())


if __name__ == "__main__":
    unittest.main(verbosity=2)
