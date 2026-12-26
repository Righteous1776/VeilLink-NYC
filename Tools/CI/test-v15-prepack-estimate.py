#!/usr/bin/env python3
"""Mutation tests for the V15 S4 measured prepack estimate contract."""
from __future__ import annotations

import importlib.util
import json
import os
from pathlib import Path
import tempfile
import unittest

TOOL_PATH = Path(__file__).with_name("v15-prepack-estimate.py")
spec = importlib.util.spec_from_file_location("prepack_estimate", TOOL_PATH)
est = importlib.util.module_from_spec(spec)
spec.loader.exec_module(est)

SOURCE = "1" * 40


def write(path, data, mode=None):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data if isinstance(data, bytes) else data.encode("utf-8"))
    if mode is not None:
        os.chmod(path, mode)


class Fixture:
    def __init__(self, root):
        self.root = Path(root)
        self.app = self.root / "VeilLinkNYC.app"
        self.evidence = self.root / "evidence"
        self.evidence.mkdir(parents=True)
        self.build_app()
        self.write_evidence()

    def build_app(self):
        app = self.app
        for name in ("AppIcon60x60@2x.png", "AppIcon76x76@2x~ipad.png",
                     "Assets.car", "Info.plist", "PkgInfo", "default.metallib"):
            write(app / name, ("fixture " + name).encode())
        write(app / "VeilLinkNYC", b"fixture executable bytes", mode=0o755)
        write(app / "City/index.html", b"<html>fixture</html>")
        write(app / "City/manifest.json", b'{"fixture":true}')
        write(app / "NativeWorld/V15RegionalCandidate/world-static.index.json",
              b'{"fixture":"regional"}')
        write(app / "NativeWorld/V15RegionalCandidate/cells/a.fnd", b"cell a" * 40)
        write(app / "NativeWorld/V15RegionalCandidate/cells/b.fnd", b"cell a" * 40)

    def write_evidence(self):
        census = est.c.census(self.app, prefix="Payload/VeilLinkNYC.app/")
        members = est.p.inventory(self.app)
        provenance = {
            "schema": "nyc-v15-app-provenance.v1",
            "sourceCommit": SOURCE, "sourceBinding": "embedded-match",
            "bundle": {"embeddedSourceCommit": SOURCE, "platform": "iPhoneSimulator"},
            "images": [], "memberCount": len(members),
            "logicalBytes": sum(row["bytes"] for row in members),
            "inventorySHA256": est.pin(members), "members": members,
            "reviewFlags": [], "signatureVerification": None,
            "externalDSYM": {"bundled": False, "slices": 2, "uuidMatch": True},
            "actualIPA": False, "releaseAccepted": False,
            "scope": "fixture provenance only",
        }
        census_sha = est.pin(census)
        provenance_sha = est.pin(provenance)
        joined = est.j.join(census, provenance, census_sha, provenance_sha, SOURCE)
        prefix = "NativeWorld/V15RegionalCandidate/"
        region_rows = [dict(path=row["path"][len(prefix):],
                            bytes=row["logicalBytes"], sha256=row["sha256"])
                       for row in census["files"] if row["path"].startswith(prefix)]
        embedded = {
            "schema": "nyc-v15-embedded-regional-membership.v1",
            "root": "NativeWorld/V15RegionalCandidate",
            "exactSourceMembership": True, "bundledInSimulatorApp": True,
            "candidateInstalled": True, "actualIPA": False,
            "releaseAccepted": False, "memberCount": len(region_rows),
            "logicalBytes": sum(row["bytes"] for row in region_rows),
            "inventorySHA256": est.pin(region_rows),
        }
        for name, value in (("base-size.json", census),
                            ("base-provenance.json", provenance),
                            ("base-joined.json", joined),
                            ("embedded-regional-membership.json", embedded)):
            write(self.evidence / name, json.dumps(value, sort_keys=True))


class PrepackEstimateTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.fx = Fixture(self.tmp.name)

    def tearDown(self):
        self.tmp.cleanup()

    def test_valid_estimate_and_target_disposition(self):
        result = est.inspect(self.fx.evidence, SOURCE)
        self.assertTrue(result["passed"])
        self.assertEqual(len(result["checks"]), 7)
        self.assertTrue(all(row["pass"] for row in result["checks"].values()))
        estimate = result["estimate"]
        self.assertEqual(result["targetBytes"], 500_000_000)
        self.assertEqual(estimate["modeledArchiveBytes"],
                         estimate["modeledZIP"]["archiveBytes"])
        self.assertEqual(estimate["modeledMarginBytes"],
                         500_000_000 - estimate["modeledArchiveBytes"])
        self.assertTrue(estimate["modeledBelowTarget"])
        self.assertEqual(estimate["minimumExclusiveCeilingForMeasuredScopeBytes"],
                         estimate["modeledArchiveBytes"] + 1)
        self.assertFalse(result["s4Accepted"])
        self.assertFalse(result["inputCoverage"]["trackedWorldMembershipBound"])
        self.assertEqual(estimate["targetDisposition"],
                         "below-target-no-revised-ceiling-required")
        self.assertFalse(estimate["ownerApprovalRequiredForRevisedCeiling"])
        self.assertTrue(estimate["explicitPackagingAuthorizationRequired"])
        self.assertFalse(result["actualIPA"])
        self.assertFalse(result["packagingAuthorized"])
        self.assertFalse(result["finalArchiveMeasured"])
        self.assertEqual(result["duplicates"]["groupCount"], 1)
        self.assertTrue(result["duplicates"]["allRetained"])
        self.assertEqual(result["estimate"]["modeledZIP"]["zip64"], False)

    def test_binds_exact_package_inventory_without_promoting_partial_scope(self):
        census = json.loads((self.fx.evidence / "base-size.json").read_bytes())
        provenance = json.loads((self.fx.evidence / "base-provenance.json").read_bytes())
        joined = json.loads((self.fx.evidence / "base-joined.json").read_bytes())
        receipt = {
            "schema": "nyc-v15-package-input-inventory.v1", "sourceCommit": SOURCE,
            "passed": True, "actualIPA": False, "releaseAccepted": False,
            "checks": {"actualAppMembership": {"pass": True}},
            "appInventory": {
                "censusSHA256": est.pin(census), "provenanceSHA256": est.pin(provenance),
                "memberIdentitySHA256": joined["memberIdentitySHA256"],
                "modeledArchiveBytes": census["modeledZIP"]["archiveBytes"],
            },
        }
        path = self.fx.root / "package.json"
        write(path, json.dumps(receipt))
        result = est.inspect(self.fx.evidence, SOURCE, path)
        self.assertTrue(result["inputCoverage"]["sameAppInventoryBound"])
        self.assertTrue(result["passed"])
        self.assertFalse(result["s4Accepted"])
        self.assertFalse(est.inspect(self.fx.evidence, SOURCE, path, True)["passed"])
        receipt["appInventory"]["censusSHA256"] = "0" * 64
        write(path, json.dumps(receipt))
        result = est.inspect(self.fx.evidence, SOURCE, path)
        self.assertFalse(result["passed"])
        self.assertIsNone(result["estimate"]["minimumExclusiveCeilingForMeasuredScopeBytes"])

    def test_tracked_world_receipt_must_match_recomputed_lookup_coverage(self):
        model = est.load_module("v15-resource-closure-model")
        for group in model.LOOKUPS.values():
            for name in group:
                path = self.fx.app / "NativeWorld" / name
                if name.endswith("/"):
                    path /= "fixture.bin"
                write(path, b"lookup fixture")
        self.fx.write_evidence()
        census = json.loads((self.fx.evidence / "base-size.json").read_bytes())
        joined = json.loads((self.fx.evidence / "base-joined.json").read_bytes())
        coverage = model.coverage({row["path"]: row for row in census["files"]})
        receipt = {
            "schema": "nyc-v15-package-input-inventory.v1", "sourceCommit": SOURCE,
            "passed": True, "actualIPA": False, "releaseAccepted": False,
            "checks": {
                "actualAppMembership": {"pass": True},
                "sameSourceSupplementalWorldMembership": {
                    "pass": True, "detail": {"coverage": coverage},
                },
            },
            "appInventory": {key: joined[key] for key in (
                "censusSHA256", "provenanceSHA256", "memberIdentitySHA256", "modeledArchiveBytes")},
        }
        path = self.fx.root / "package.json"
        write(path, json.dumps(receipt))
        result = est.inspect(self.fx.evidence, SOURCE, path, True)
        self.assertTrue(result["passed"])
        self.assertTrue(result["inputCoverage"]["trackedWorldMembershipBound"])
        self.assertFalse(result["s4Accepted"])
        del coverage["v15-transport-import"]
        write(path, json.dumps(receipt))
        self.assertFalse(est.inspect(self.fx.evidence, SOURCE, path, True)["passed"])

    def test_above_target_requires_revised_ceiling_and_owner_approval(self):
        equal = est.disposition_for(500_000_000)
        above = est.disposition_for(500_000_001)
        self.assertFalse(equal["modeledBelowTarget"])
        self.assertTrue(above["ownerApprovalRequiredForRevisedCeiling"])
        self.assertIsNone(above["proposedRevisedCeiling"])
        self.assertEqual(above["targetDisposition"],
                         "above-target-minimal-ceiling-proposal-required")
        self.assertTrue(above["explicitPackagingAuthorizationRequired"])

    def test_rejects_joined_or_census_tampering(self):
        joined_path = self.fx.evidence / "base-joined.json"
        original_joined = joined_path.read_bytes()
        joined = json.loads(original_joined)
        joined["modeledArchiveBytes"] += 1
        write(joined_path, json.dumps(joined))
        result = est.inspect(self.fx.evidence, SOURCE)
        self.assertFalse(result["passed"])
        self.assertFalse(result["checks"]["receiptPinsAndCompleteInventoryJoin"]["pass"])
        write(joined_path, original_joined)

        census_path = self.fx.evidence / "base-size.json"
        original_census = census_path.read_bytes()
        census = json.loads(original_census)
        census["modeledZIP"]["payloadBytes"] += 1
        write(census_path, json.dumps(census))
        result = est.inspect(self.fx.evidence, SOURCE)
        self.assertFalse(result["passed"])
        self.assertFalse(result["checks"]["receiptPinsAndCompleteInventoryJoin"]["pass"])
        self.assertFalse(result["checks"]["zipArithmeticAndBreakdowns"]["pass"])
        write(census_path, original_census)

    def test_rejects_wrong_source_scope_target_and_embedded_identity(self):
        self.assertFalse(est.inspect(self.fx.evidence, "2" * 40)["passed"])
        provenance_path = self.fx.evidence / "base-provenance.json"
        original_provenance = provenance_path.read_bytes()
        provenance = json.loads(original_provenance)
        provenance["sourceBinding"] = "caller-declared-only"
        write(provenance_path, json.dumps(provenance))
        result = est.inspect(self.fx.evidence, SOURCE)
        self.assertFalse(result["checks"]["exactSourceAndReleaseEquivalentScope"]["pass"])
        self.assertFalse(result["passed"])
        write(provenance_path, original_provenance)

        census_path = self.fx.evidence / "base-size.json"
        original_census = census_path.read_bytes()
        census = json.loads(original_census)
        census["targetBytes"] = 499_999_999
        write(census_path, json.dumps(census))
        self.assertFalse(est.inspect(self.fx.evidence, SOURCE)["passed"])
        write(census_path, original_census)

        embedded_path = self.fx.evidence / "embedded-regional-membership.json"
        embedded = json.loads(embedded_path.read_text())
        embedded["inventorySHA256"] = "0" * 64
        write(embedded_path, json.dumps(embedded))
        self.assertFalse(est.inspect(self.fx.evidence, SOURCE)["passed"])


if __name__ == "__main__":
    unittest.main(verbosity=2)
