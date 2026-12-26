#!/usr/bin/env python3
"""Mutation tests for the V15 S1 package-input inventory contract."""
from __future__ import annotations

import hashlib
import importlib.util
import json
import os
from pathlib import Path
import stat
import tempfile
import unittest

TOOL_PATH = Path(__file__).with_name("v15-package-input-inventory.py")
spec = importlib.util.spec_from_file_location("package_inventory", TOOL_PATH)
inv = importlib.util.module_from_spec(spec)
spec.loader.exec_module(inv)

SOURCE = "1" * 40
REGIONS = ("manhattan", "brooklyn", "queens", "bronx", "staten-island")
REQUIRED_SCENE_IDS = ("baggage-tractor", "narrowbody-airliner", "scifi-shuttle",
                      "scifi-freighter", "aircraft-hangar", "jet-bridge",
                      "cratered-stony-asteroid", "scifi-airlock",
                      "scifi-bridge-room", "scifi-hangar", "casual-walker")


def sha(data):
    return hashlib.sha256(data).hexdigest()


def write(path, data, mode=None):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data if isinstance(data, bytes) else data.encode("utf-8"))
    if mode is not None:
        os.chmod(path, mode)


class Fixture:
    def __init__(self, root):
        self.root = Path(root)
        self.repo = self.root / "repo"
        self.app = self.root / "VeilLinkNYC.app"
        self.evidence = self.root / "evidence"
        self.build()

    def build(self):
        repo = self.repo
        project = """name: Fixture
targets:
  VeilLinkNYC:
    sources:
      - path: Apps/NYC-iOS
      - path: Engine/Native/World
      # Generated folder
      - path: Build/NativeWorld
        type: folder
        buildPhase: resources
        optional: true
      - path: Assets/City
        type: folder
        buildPhase: resources
      - path: Assets/NYC/Boroughs
        type: folder
        buildPhase: resources
      - path: Assets/Notices
        type: folder
        buildPhase: resources
    settings:
      base: {}
  Other:
    sources: []
"""
        write(repo / "project.yml", project)
        write(repo / "Apps/NYC-iOS/VeilLinkNYCApp.swift", "print(\"fixture\")\n")
        write(repo / "Engine/Native/World/NYCNativeCore.cpp", "int core(){return 0;}\n")
        write(repo / "Engine/Native/World/NYCTraffic.cpp", "int traffic(){return 0;}\n")
        city_index = b"<html>fixture city</html>"
        city_sha = sha(city_index)
        write(repo / "Assets/City/index.html", city_index)
        write(repo / "Assets/City/manifest.json", json.dumps({
            "schema": 1, "three": "0.187.0", "runtimeCDN": False,
            "runtimeRequiresInternet": False, "cityBundleSHA256": city_sha,
            "sha256": city_sha, "bundledRegions": list(REGIONS)}, sort_keys=True))
        region_rows = []
        for region in REGIONS:
            raw = json.dumps({"region": region}, sort_keys=True).encode()
            write(repo / "Assets/NYC/Boroughs" / (region + ".json"), raw)
            region_rows.append({"id": region,
                                "sourcePath": "Assets/NYC/Boroughs/" + region + ".json",
                                "bytes": len(raw), "sha256": sha(raw)})
        write(repo / "Assets/NYC/Boroughs/manifest.json", json.dumps({
            "schema": "veillink-nyc-five-borough-catalog.v1",
            "runtime": {"gameMap": "Assets/City/index.html", "sha256": city_sha,
                        "runtimeRequiresInternet": False},
            "regions": region_rows}, sort_keys=True))
        attribution = ("VeilLink NYC fixture\nSlop New York\nThree.js\nNYC Open Data\n"
                       "OpenStreetMap\nODbL\nThis notice is not a complete review.\n")
        write(repo / "Assets/Notices/Attribution.txt", attribution)
        write(repo / "Assets/Notices/Slop-New-York-LICENSE.txt", "MIT fixture\n")
        write(repo / "Assets/Notices/Three.js-LICENSE.txt", "MIT Three fixture\n")
        for rel in ("Config/NativeRC-Info.plist",
                    "Config/NativeRC-SpatialAudio.entitlements",
                    "Config/NYC-AppIcon-original.webp",
                    "Engine/Native/Interop/NYCNativeCore.h",
                    "Engine/Native/Interop/StorageZlib/NYCZlib.h",
                    "Engine/Native/Interop/StorageZlib/module.modulemap",
                    "Tools/WorldCompiler/prepare-app-icon.py",
                    "package.json", "package-lock.json",
                    "Tools/CI/verify-v15-aerospace-preview.py",
                    "Tools/CI/verify-v15-walker-pack.py",
                    "Tools/CI/v15-audit-app-evidence.py"):
            write(repo / rel, "fixture\n")
        scenes = {"schema": 1, "archives": [{
            "file": "fixture.zip", "bytes": 1, "sha256": "0" * 64,
            "assets": [{"path": item + "/lod0.glb", "license": "CC0-1.0",
                        "sourcePage": "https://example.invalid/" + item}
                       for item in REQUIRED_SCENE_IDS]}]}
        write(repo / "Tools/CI/v15-scenes-lock.json", json.dumps(scenes, sort_keys=True))
        for rel in ("Tests/test-fixture.txt", "Docs/README.txt",
                    ".github/workflows/fixture.yml", "Tools/CI/helper.py"):
            write(repo / rel, "fixture only\n")

        app = self.app
        for name in ("AppIcon60x60@2x.png", "AppIcon76x76@2x~ipad.png",
                     "Assets.car", "Info.plist", "PkgInfo", "default.metallib"):
            write(app / name, ("fixture " + name).encode())
        write(app / "VeilLinkNYC", b"fixture executable", mode=0o755)
        for source_rel, app_rel in (
                ("Assets/City/index.html", "City/index.html"),
                ("Assets/City/manifest.json", "City/manifest.json"),
                ("Assets/Notices/Attribution.txt", "Notices/Attribution.txt"),
                ("Assets/Notices/Slop-New-York-LICENSE.txt",
                 "Notices/Slop-New-York-LICENSE.txt"),
                ("Assets/Notices/Three.js-LICENSE.txt", "Notices/Three.js-LICENSE.txt")):
            write(app / app_rel, (repo / source_rel).read_bytes())
        for region in REGIONS:
            rel = "Assets/NYC/Boroughs/" + region + ".json"
            write(app / ("Boroughs/" + region + ".json"), (repo / rel).read_bytes())
        write(app / "Boroughs/manifest.json",
              (repo / "Assets/NYC/Boroughs/manifest.json").read_bytes())

        duplicate = b"duplicate mesh payload"
        write(app / "NativeWorld/V15AerospacePreview/AEROSPACE_PREVIEW.json",
              b'{"fixture":"preview"}')
        write(app / "NativeWorld/V15AerospacePreview/narrowbody-airliner/lod0.json",
              duplicate)
        write(app / "NativeWorld/V15AerospaceExhibits/AEROSPACE_EXHIBITS.json",
              b'{"fixture":"exhibits"}')
        write(app / "NativeWorld/V15AerospaceExhibits/aircraft-hangar/lod0.json",
              b"exhibit mesh")
        parking_receipt = b'{"fixture":"parking"}'
        write(app / "NativeWorld/V15ParkingMetal/PARKING_METAL.json", parking_receipt)
        write(app / "NativeWorld/V15ParkingMetal/narrowbody-airliner/lod0.json",
              duplicate)
        write(repo / "Tools/CI/verify-v15-parking-bundle.py",
              'RECEIPT_SHA = "%s"\n' % sha(parking_receipt))
        for rel in ("WALKER.json", "RIG.json", "CONVERSION_MANIFEST.json",
                    "GPU/GPU_TEXTURE_MANIFEST.json"):
            write(app / ("NativeWorld/V15Walker/" + rel), ("walker " + rel).encode())
        write(app / "NativeWorld/V15RegionalCandidate/world-static.index.json",
              b'{"fixture":"regional"}')
        write(app / "NativeWorld/V15RegionalCandidate/cells/a.fnd", b"cell a")
        write(app / "NativeWorld/V15RegionalCandidate/cells/b.fnd", b"cell b")

        self.write_evidence()

    def write_evidence(self):
        self.evidence.mkdir(parents=True, exist_ok=True)
        census = inv.c.census(self.app, prefix="Payload/VeilLinkNYC.app/")
        members = inv.p.inventory(self.app)
        provenance = {
            "schema": "nyc-v15-app-provenance.v1",
            "sourceCommit": SOURCE, "sourceBinding": "embedded-match",
            "bundle": {"embeddedSourceCommit": SOURCE, "platform": "iPhoneSimulator"},
            "images": [], "memberCount": len(members),
            "logicalBytes": sum(row["bytes"] for row in members),
            "inventorySHA256": inv.pin(members), "members": members,
            "reviewFlags": [], "signatureVerification": None,
            "externalDSYM": {"bundled": False, "slices": 2, "uuidMatch": True},
            "actualIPA": False, "releaseAccepted": False,
            "scope": "fixture provenance only",
        }
        census_sha = inv.pin(census)
        provenance_sha = inv.pin(provenance)
        joined = inv.j.join(census, provenance, census_sha, provenance_sha, SOURCE)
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
            "inventorySHA256": inv.pin(region_rows),
        }
        for name, value in (("base-size.json", census),
                            ("base-provenance.json", provenance),
                            ("base-joined.json", joined),
                            ("embedded-regional-membership.json", embedded)):
            write(self.evidence / name, json.dumps(value, sort_keys=True))


class PackageInputInventoryTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.fx = Fixture(self.tmp.name)

    def tearDown(self):
        self.tmp.cleanup()

    def run_tool(self, source_commit=SOURCE):
        return inv.inspect(self.fx.repo, self.fx.app, self.fx.evidence, source_commit)

    def test_valid_fixture_passes_with_retention_policy(self):
        result = self.run_tool()
        self.assertTrue(result["passed"])
        self.assertEqual(len(result["checks"]), 9)
        self.assertTrue(all(row["pass"] for row in result["checks"].values()))
        self.assertFalse(result["actualIPA"])
        self.assertFalse(result["releaseAccepted"])
        self.assertFalse(result["policy"]["removalAuthorized"])
        self.assertFalse(result["policy"]["payloadRemoved"])
        self.assertFalse(result["policy"]["licenseReviewComplete"])
        self.assertEqual(result["roles"]["debug-or-fixture-shipped"]["files"], 0)
        self.assertEqual(result["roles"]["required-native-world-runtime"]["files"], 13)
        self.assertEqual(result["duplicates"]["groupCount"], 1)
        group = result["duplicates"]["groups"][0]
        self.assertEqual(group["disposition"], "retained-no-removal")
        self.assertEqual(len(group["paths"]), 2)
        self.assertEqual(result["stagedNativeRoots"]["V15RegionalCandidate"]["memberCount"], 3)

    def test_full_world_requires_exact_supplemental_members(self):
        model = inv.load_module("v15-resource-closure-model")
        members = []
        for group in model.LOOKUPS.values():
            for selector in group:
                if selector.split("/")[0] in inv.NATIVE_ROOTS:
                    continue
                path = "NativeWorld/" + (selector + "catalog.json" if selector.endswith("/") else selector)
                data = path.encode()
                write(self.fx.app / path, data)
                members.append(dict(path=path, bytes=len(data), sha256=sha(data)))
        for name, filename in (("V15RoadRuntime", "ROAD_RUNTIME.json"),
                               ("V15TransportRuntime", "RAIL_MODELS.json")):
            write(self.fx.app / "NativeWorld" / name / filename, "{}")
            verifier = inv.NATIVE_ROOTS[name]["verifier"]
            write(self.fx.repo / verifier, "# fixture verifier")
        self.fx.write_evidence()
        receipt = self.fx.root / "world.json"
        write(receipt, json.dumps(dict(sourceCommit=SOURCE, members=members)))
        result = inv.inspect(self.fx.repo, self.fx.app, self.fx.evidence, SOURCE, receipt)
        self.assertTrue(result["passed"])
        self.assertFalse(result["policy"]["dependencyClosureAccepted"])
        self.assertEqual(result["roles"]["retained-native-city-and-venue-runtime"]["files"],
                         len(members))
        members[0]["sha256"] = "0" * 64
        write(receipt, json.dumps(dict(sourceCommit=SOURCE, members=members)))
        with self.assertRaisesRegex(ValueError, "supplemental world membership mismatch"):
            inv.inspect(self.fx.repo, self.fx.app, self.fx.evidence, SOURCE, receipt)

    def test_rejects_missing_and_extra_app_members(self):
        target = self.fx.app / "NativeWorld/V15Walker/RIG.json"
        saved = target.read_bytes()
        target.unlink()
        self.assertFalse(self.run_tool()["checks"]["actualAppMembership"]["pass"])
        target.write_bytes(saved)
        write(self.fx.app / "debug.swift", b"not shipped")
        result = self.run_tool()
        self.assertFalse(result["passed"])
        self.assertFalse(result["checks"]["actualAppMembership"]["pass"])

    def test_rejects_same_size_same_mode_substitution_and_recovers(self):
        target = self.fx.app / "NativeWorld/V15Walker/RIG.json"
        original = target.read_bytes()
        old_mode = stat.S_IMODE(target.stat().st_mode)
        target.write_bytes(bytes([original[0] ^ 1]) + original[1:])
        self.assertEqual(target.stat().st_size, len(original))
        self.assertEqual(stat.S_IMODE(target.stat().st_mode), old_mode)
        result = self.run_tool()
        self.assertFalse(result["passed"])
        membership = result["checks"]["actualAppMembership"]
        self.assertFalse(membership["pass"])
        self.assertEqual(membership["detail"]["changedMembers"],
                         ["NativeWorld/V15Walker/RIG.json"])
        target.write_bytes(original)
        self.assertTrue(self.run_tool()["passed"])

    def test_rejects_same_size_mode_change(self):
        target = self.fx.app / "NativeWorld/V15Walker/RIG.json"
        mode = stat.S_IMODE(target.stat().st_mode)
        target.chmod(mode ^ 0o100)
        self.assertFalse(self.run_tool()["checks"]["actualAppMembership"]["pass"])
        target.chmod(mode)
        self.assertTrue(self.run_tool()["checks"]["actualAppMembership"]["pass"])

    def test_rejects_tampered_census_and_source_commit(self):
        census_path = self.fx.evidence / "base-size.json"
        original = census_path.read_bytes()
        data = json.loads(original)
        data["files"][0]["logicalBytes"] += 1
        write(census_path, json.dumps(data))
        result = self.run_tool()
        self.assertFalse(result["passed"])
        self.assertFalse(result["checks"]["receiptPinsAndJoin"]["pass"])
        write(census_path, original)
        self.assertFalse(self.run_tool("2" * 40)["passed"])

    def test_rejects_project_and_staged_receipt_mutations(self):
        project = self.fx.repo / "project.yml"
        original = project.read_text()
        project.write_text(original.replace(
            "      - path: Assets/Notices\n", ""))
        result = self.run_tool()
        self.assertFalse(result["checks"]["sourceRootsProjectBinding"]["pass"])
        project.write_text(original)
        embedded_path = self.fx.evidence / "embedded-regional-membership.json"
        embedded = json.loads(embedded_path.read_text())
        embedded["inventorySHA256"] = "0" * 64
        write(embedded_path, json.dumps(embedded))
        with self.assertRaises(ValueError):
            self.run_tool()


if __name__ == "__main__":
    unittest.main(verbosity=2)
