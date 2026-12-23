#!/usr/bin/env python3
"""Positive/negative/boundary/recovery tests for v15-protection-readiness.py.

Builds a synthetic simulator-app fixture from the repository's real static
resources, real ABI manifest/header and real census/provenance/join modules.
It verifies the repaired P4 contract:
  * same-size app tamper is rejected by recomputed SHA-256 manifest binding;
  * preservation checks must be exactly the required 15 keys;
  * regression receipts bind unique names/instances/evidence IDs to real
    captured stdout files, digests, markers and last lines;
  * manifest identity is recomputed from canonical actual member rows;
  * optional road staging absence is explicitly recorded, never silent.
Each mutation is reverted and the positive fixture must pass again.
"""
from __future__ import annotations

import copy
import fnmatch
import hashlib
import importlib.util
import json
from pathlib import Path
import shutil
import sys
import tempfile

sys.dont_write_bytecode = True

REPO = Path(__file__).resolve().parents[2]
COMMIT = "b" * 40
EXECUTABLE = "VeilLinkNYC"


def load_module(name, filename):
    path = REPO / "Tools" / "CI" / filename
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


readiness = load_module("v15_protection_readiness", "v15-protection-readiness.py")
inventory = load_module("v15_package_input_inventory_test", "v15-package-input-inventory.py")
road = load_module("v15_road_runtime_staging_test", "v15-road-runtime-staging.py")


def write(path, data):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    if isinstance(data, bytes):
        path.write_bytes(data)
    else:
        path.write_text(data, encoding="utf-8")


def mutate(mapping, path, value):
    mutated = copy.deepcopy(mapping)
    node = mutated
    for key in path[:-1]:
        node = node[key]
    node[path[-1]] = value
    return mutated


class Fixture:
    def __init__(self, root):
        self.root = Path(root)
        self.repo = self.root / "repo"
        self.app = self.root / (EXECUTABLE + ".app")
        self.evidence = self.root / "actual-app-evidence"
        self.build = self.root / "build"
        self.regression_path = self.build / "ReleaseEquivalentRegression.json"
        self.regression_outputs = self.build / "ReleaseEquivalentRegression-outputs"
        self.road_path = self.build / "RoadRuntimeStaging.json"
        self.build_fixture()
        self.build_receipts()
        self.inspection = readiness.inspect_app(self.app, EXECUTABLE)

    def build_fixture(self):
        repo = self.repo
        (repo / "Assets").mkdir(parents=True)
        for source in ("City", "NYC/Boroughs", "Notices"):
            shutil.copytree(REPO / "Assets" / source, repo / "Assets" / source)
        for rel in ("Tools/CI/v15-abi-manifest.json",
                    "Engine/Native/Interop/NYCNativeCore.h"):
            target = repo / rel
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(REPO / rel, target)
        for index, source in enumerate(sorted({p for paths in
                                               readiness.SUITE_SOURCES.values()
                                               for p in paths})):
            write(repo / source, "// fixture source %d\n" % index)
        for dependency in sorted({p for paths in readiness.SUITE_DEPENDENCIES.values()
                                  for p in paths}):
            target = repo / dependency
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(REPO / dependency, target)
        write(repo / "project.yml",
              "targets:\n  VeilLinkNYC:\n    sources:\n"
              "      - path: Build/NativeWorld\n"
              "        type: folder\n"
              "        buildPhase: resources\n"
              "        optional: true\n")
        write(repo / "Apps/NYC-iOS/NativeV8/NYCV15RoadRuntimePack.swift",
              'enum V15RoadRuntimePack {\n'
              '    static let argument="--nyc-v15-road-fleet"\n'
              '    static func open(requested:UInt32,reserve:Any?) -> [Int:Int] {\n'
              '        guard requested != 0,let reserve else{return [:]}\n'
              '        return [:]\n'
              '    }\n}\n')
        (repo / "Build" / "NativeWorld").mkdir(parents=True)

        app = self.app
        anchors = " ".join(readiness.DIAGNOSTIC_ANCHORS).encode("utf-8")
        binary = b"\xcf\xfa\xed\xfe fixture-macho " + anchors + b"\x00"
        write(app / EXECUTABLE, binary)
        write(app / "Info.plist", b"plist-fixture")
        write(app / "Assets.car", b"asset-car-fixture")
        write(app / "PkgInfo", b"APPL????")
        write(app / "AppIcon60x60@2x.png", b"icon-fixture")
        write(app / "default.metallib", b"metal-fixture")
        for source in readiness.REPO_NOTICE_MAP.values():
            bundle_name = next(k for k, v in readiness.REPO_NOTICE_MAP.items()
                               if v == source)
            write(app / bundle_name, (repo / source).read_bytes())
        write(app / "NativeWorld/V15RegionalCandidate/world-static.index.json",
              b'{"fixture":"regional"}')
        write(app / "NativeWorld/V15RegionalCandidate/cells/a.fnd", b"cell a" * 64)
        write(app / "NativeWorld/V15RegionalCandidate/cells/b.fnd", b"cell b" * 64)

    def build_manifest_receipts(self):
        app = self.app
        census = inventory.c.census(app, prefix="Payload/VeilLinkNYC.app/")
        members = inventory.p.inventory(app)
        provenance = {
            "schema": "nyc-v15-app-provenance.v1",
            "sourceCommit": COMMIT,
            "sourceBinding": "embedded-match",
            "bundle": {"identifier": "com.zeostudio.VeilLinkNYC.nativeRC",
                       "executable": EXECUTABLE, "platform": "iPhoneSimulator",
                       "embeddedSourceCommit": COMMIT},
            "images": [], "memberCount": len(members),
            "logicalBytes": sum(row["bytes"] for row in members),
            "inventorySHA256": inventory.pin(members), "members": members,
            "reviewFlags": [], "signatureVerification": None,
            "externalDSYM": {"bundled": False, "slices": 2, "uuidMatch": True},
            "actualIPA": False, "releaseAccepted": False,
            "scope": "fixture provenance only",
        }
        census_sha = inventory.pin(census)
        provenance_sha = inventory.pin(provenance)
        joined = inventory.j.join(census, provenance, census_sha, provenance_sha, COMMIT)
        prefix = "NativeWorld/V15RegionalCandidate/"
        region_rows = [{"path": row["path"][len(prefix):],
                        "bytes": row["logicalBytes"], "sha256": row["sha256"]}
                       for row in census["files"] if row["path"].startswith(prefix)]
        embedded = {
            "schema": "nyc-v15-embedded-regional-membership.v1",
            "root": "NativeWorld/V15RegionalCandidate",
            "exactSourceMembership": True, "bundledInSimulatorApp": True,
            "candidateInstalled": True, "defaultActivation": False,
            "dependencyClosureAccepted": False, "actualIPA": False,
            "releaseAccepted": False, "memberCount": len(region_rows),
            "logicalBytes": sum(row["bytes"] for row in region_rows),
            "inventorySHA256": inventory.pin(region_rows),
        }
        summary = {
            "sourceCommit": COMMIT, "sourceBinding": "embedded-match",
            "base": joined, "externalDSYM": provenance["externalDSYM"],
            "actualIPA": False,
        }
        return {
            "census": census, "provenance": provenance, "joined": joined,
            "embedded": embedded, "summary": summary,
        }

    def preservation(self, repo=None):
        repo = Path(repo or self.repo)
        manifest_path = repo / "Tools" / "CI" / "v15-abi-manifest.json"
        header_path = repo / "Engine" / "Native" / "Interop" / "NYCNativeCore.h"
        manifest = json.loads(manifest_path.read_bytes())
        _, header_sha = readiness.file_sha256(header_path)
        manifest_sha = readiness.canonical_sha256(manifest)
        details = {
            **readiness.PRESERVATION_TEXT_DETAILS,
            "abiManifestExact": {"manifestSHA256": manifest_sha,
                                 "generatedSHA256": manifest_sha, "headerSHA256": header_sha},
            "abiSwiftImport": {"silgenNames": [], "unresolved": []},
            "abiSymbolsLinked": {"functions": len(manifest["functions"]),
                                 "structs": len(manifest["structs"]),
                                 "enums": len(manifest["enums"]), "compiler": "fixture clang"},
            "diagnosticsReleaseSettings": {
                name: {"optimization": "-O", "deadCodeStripping": True,
                       "debugInformation": True, "testability": True, "conditions": ""}
                for name in ("Release", "NativeRC")},
            "diagnosticsSourcesPresent": {"required": ["fixture.swift"],
                                           "markers": {"fixture": True}},
            "licenseAssetLockRecords": {"explicitLicenseFields": 162, "baseline": 162,
                                        "licenseValues": ["MIT"], "locksWithoutExplicitLicenseField": []},
            "licenseNoticesExact": {"appVerified": False, "threeLicenseVersion": "0.187.0",
                                     "memberCount": 11, "pinnedNotices": {"notice": True},
                                     "observedNoticeIdentities": {"notice": [20, "a" * 64]}},
            "licensePackageClosure": {"production": ["three"], "developmentEntries": 27},
            "reflectionBridgeHandlers": {"registered": ["veillinkGame"],
                                          "production": ["veillinkGame"], "inCity": ["veillinkGame"],
                                          "occurrences": {"veillinkGame": 2}},
            "reflectionDebugGuards": {"observed": {"fixture.swift": 1},
                                      "allowlist": {"fixture.swift": 1}},
            "reflectionDebugOnlyExcluded": {"debugOnlySources": ["fixture.swift"],
                                             "releaseConditions": ""},
            "reflectionObjcAndSelectors": {"objcClasses": 8, "objcMembers": 1,
                                            "selectors": 1, "unresolved": []},
        }
        assert set(details) == set(readiness.REQUIRED_PRESERVATION_CHECKS)
        return {
            "schema": "nyc-v15-preservation-audit.v1",
            "sourceCommit": COMMIT,
            "passed": True,
            "checks": {name: {"pass": True, "detail": detail}
                       for name, detail in details.items()},
            "abi": {
                "manifestPath": "Tools/CI/v15-abi-manifest.json",
                "manifestSHA256": readiness.canonical_sha256(manifest),
                "headerSHA256": header_sha,
                "structCount": len(manifest["structs"]),
                "enumCount": len(manifest["enums"]),
                "functionCount": len(manifest["functions"]),
            },
            "license": {"staticMembership": {"noticeLicenseComplete": False}},
            "actualIPA": False, "releaseAccepted": False,
        }

    def settings(self):
        return {
            "schema": "nyc-v15-release-settings.v1",
            "sourceCommit": COMMIT, "passed": True,
            "configuration": "NativeRC", "platform": "iphonesimulator",
            "actualIPA": False,
            "warnings": ["V14-RC1 label retained for simulator readiness only"],
            "settings": {
                "NYC_BUILD_COMMIT": COMMIT,
                "SWIFT_OPTIMIZATION_LEVEL": "-O",
                "GCC_OPTIMIZATION_LEVEL": "s",
                "DEAD_CODE_STRIPPING": "YES",
                "DEBUG_INFORMATION_FORMAT": "dwarf-with-dsym",
                "ENABLE_TESTABILITY": "NO",
                "CODE_SIGNING_ALLOWED": "NO",
                "CLANG_CXX_LANGUAGE_STANDARD": "c++20",
                "IPHONEOS_DEPLOYMENT_TARGET": "15.0",
                "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "$(inherited) NYC_V8_RC",
            },
        }

    def regression(self, repo):
        repo = Path(repo)
        self.regression_outputs.mkdir(parents=True, exist_ok=True)
        execution_id = "e" * 64
        ci = {
            "GITHUB_SHA": COMMIT,
            "GITHUB_REPOSITORY": "Righteous1776/VeilLink-NYC",
            "GITHUB_WORKFLOW": "fixture-readiness",
            "GITHUB_JOB": "readiness",
            "GITHUB_RUN_ID": "123456",
            "GITHUB_RUN_NUMBER": "7",
            "GITHUB_RUN_ATTEMPT": "1",
            "GITHUB_EVENT_NAME": "push",
            "GITHUB_SERVER_URL": "https://github.com",
            "RUNNER_OS": "macOS", "RUNNER_ARCH": "ARM64",
            "ImageOS": "macos26",
        }
        rows = []
        for index, name in enumerate(readiness.REQUIRED_SUITES):
            kind, sources, markers, optimization = readiness.SUITE_SPECS[name]
            source_hashes = {source: hashlib.sha256((repo / source).read_bytes()).hexdigest()
                             for source in list(sources) +
                             readiness.SUITE_DEPENDENCIES[name]}
            output_file = name + ".stdout"
            raw = ("fixture %s\n%s\n" % (name, markers[0])).encode("utf-8")
            (self.regression_outputs / output_file).write_bytes(raw)
            last_line = markers[0]
            instance_id = hashlib.sha256(
                (execution_id + ":" + name).encode("utf-8")).hexdigest()[:32]
            duration = 100 + index
            compiler = ("Apple Swift version 6.3.3" if kind == "swift"
                        else "Apple clang version 21.0.0")
            material = {
                "sourceCommit": COMMIT, "executionID": execution_id,
                "instanceID": instance_id, "name": name, "kind": kind,
                "sources": sources, "sourceHashes": source_hashes,
                "compiler": compiler, "optimization": optimization,
                "compileExit": 0, "runExit": 0, "outputFile": output_file,
                "outputBytes": len(raw), "outputSHA256": hashlib.sha256(raw).hexdigest(),
                "markersRequired": markers, "markersMissing": [],
                "lastLine": last_line, "durationMS": duration, "status": "passed",
            }
            rows.append({
                "name": name, "kind": kind, "sources": sources,
                "sourceHashes": source_hashes, "instanceID": instance_id,
                "markersRequired": markers, "markersMissing": [],
                "optimization": optimization, "outputFile": output_file,
                "compiler": compiler, "compileExit": 0, "runExit": 0,
                "outputBytes": len(raw), "outputSHA256": material["outputSHA256"],
                "status": "passed", "lastLine": last_line, "durationMS": duration,
                "evidenceID": readiness.canonical_sha256(material),
            })
        return {
            "schema": "nyc-v15-release-equivalent-regression.v1",
            "sourceCommit": COMMIT, "executionID": execution_id,
            "instanceExecutionID": execution_id,
            "outputsDirectory": self.regression_outputs.name,
            "executionEnvironment": {
                "platform": "darwin", "machine": "arm64",
                "pythonVersion": "3.12.0", "ci": ci,
            },
            "platform": "darwin", "swiftVersion": "Apple Swift version 6.3.3",
            "cppCompiler": "Apple clang version 21.0.0",
            "optimization": {"swift": "-O", "cpp": "-O2"},
            "suites": rows, "skippedSuites": [], "passed": True,
            "scope": "fixture optimized portable owner regressions",
            "actualIPA": False, "releaseAccepted": False,
        }

    def road_receipt(self, repo, app):
        payload = self.root / "road-artifacts.json"
        payload.write_text(json.dumps({"total_count": 1, "artifacts": [{
            "id": 16611722239, "name": road.ARTIFACT, "expired": True,
            "size_in_bytes": 399239, "created_at": "2026-01-01T00:00:00Z",
            "expires_at": "2026-01-08T00:00:00Z"}]}), encoding="utf-8")
        staged = self.build / "RoadRuntimeStaging.staged.json"
        road.stage(repo, COMMIT, road.BINDING_RUN, road.ARTIFACT, payload,
                   Path(repo) / "Build" / "NativeWorld" / road.ROOT, staged)
        return road.finalize(repo, COMMIT, app, staged, self.road_path)

    def build_receipts(self):
        self.build_manifest = self.build_manifest_receipts()
        self.preservation_receipt = self.preservation()
        self.settings_receipt = self.settings()
        self.regression_receipt = self.regression(self.repo)
        self.road_receipt_value = self.road_receipt(self.repo, self.app)
        self.evidence = self.root / "actual-app-evidence"
        self.evidence.mkdir(parents=True, exist_ok=True)
        for name, value in (
            ("base-size.json", self.build_manifest["census"]),
            ("base-provenance.json", self.build_manifest["provenance"]),
            ("base-joined.json", self.build_manifest["joined"]),
            ("embedded-regional-membership.json", self.build_manifest["embedded"]),
            ("summary.json", self.build_manifest["summary"]),
        ):
            write(self.evidence / name, json.dumps(value, sort_keys=True))

    def evaluate(self, *, pres=None, sett=None, prov=None, summ=None, regr=None,
                 insp=None, evidence=None, commit=COMMIT, road_receipt=None):
        ev = evidence if evidence is not None else {
            "census": self.build_manifest["census"],
            "joined": self.build_manifest["joined"],
            "embedded": self.build_manifest["embedded"],
        }
        return readiness.evaluate(
            self.repo, self.app, commit,
            pres if pres is not None else self.preservation_receipt,
            sett if sett is not None else self.settings_receipt,
            prov if prov is not None else self.build_manifest["provenance"],
            summ if summ is not None else self.build_manifest["summary"],
            regr if regr is not None else self.regression_receipt,
            insp if insp is not None else self.inspection,
            evidence=ev, regression_output_dir=self.regression_outputs,
            road_staging=road_receipt if road_receipt is not None else self.road_receipt_value)


def workflow_contract_test():
    workflow = (REPO / ".github/workflows/v15-protection-readiness.yml").read_text(encoding="utf-8")
    runner = (REPO / "Tools/CI/run-v15-apple-readiness.sh").read_text(encoding="utf-8")
    patterns = []
    in_paths = False
    for line in workflow.splitlines():
        if line.strip() == "paths:":
            in_paths = True
            continue
        if in_paths:
            stripped = line.strip()
            if stripped.startswith("- '"):
                patterns.append(stripped[3:-1])
            elif stripped and not stripped.startswith("#"):
                in_paths = False
    assert patterns, "workflow path filters missing"
    samples = (
        "Apps/NYC-iOS/NativeV8/NYCV8Runtime.swift",
        "Engine/Native/World/NYCTraffic.cpp",
        "Tests/Native/TrafficTests.cpp",
        "Assets/City/manifest.json",
        "Assets/NYC/Boroughs/manhattan.json",
        "Tools/CI/v15-protection-readiness.py",
        "Tools/CI/v15-road-runtime-staging.py",
        "Tools/CI/v15-scenes-lock.json",
        "project.yml",
        ".github/workflows/v15-protection-readiness.yml",
    )
    for sample in samples:
        assert any(fnmatch.fnmatchcase(sample, pattern) for pattern in patterns), (
            "workflow path filter misses " + sample)
    assert "uses: actions/cache" not in workflow, "cache without dependency fingerprint"
    assert "Build/ReleaseEquivalentRegression-outputs" in workflow
    assert "Build/RoadRuntimeStaging.json" in workflow
    assert "v15-road-runtime-staging.py" in runner
    assert "--road-staging Build/RoadRuntimeStaging.json" in runner
    assert "same-workflow road artifact listing API failed" in runner
    assert "needs: road-producer" in workflow
    assert "uses: ./.github/workflows/v15-road-asset-binding.yml" in workflow
    assert "needs.road-producer.outputs.artifact-id" in workflow
    assert "needs.road-producer.outputs.artifact-digest" in workflow
    assert '--run-id "$GITHUB_RUN_ID"' in runner
    assert 'test "$ROAD_STATUS" = "staged-verified"' in runner
    assert "48962103468" not in runner
    assert "rm -rf Build/NativeWorld/V15RoadRuntime" not in runner


def main():
    workflow_contract_test()
    with tempfile.TemporaryDirectory(prefix="nyc-protection-selftest-") as scratch:
        root = Path(scratch)
        fx = Fixture(root)
        report = fx.evaluate()
        assert report["passed"] is True, {k: v["pass"] for k, v in report["checks"].items()}
        assert report["protectionReadinessScopedPass"] is True
        assert report["actualIPA"] is False and report["releaseAccepted"] is False
        assert len(report["checks"]) == len(readiness.REQUIRED_READINESS_CHECKS) == 9
        assert report["checks"]["bundleNoticePreservation"]["pass"] is True
        assert report["checks"]["appResourceManifestIntegrity"]["pass"] is True
        assert report["checks"]["roadRuntimeStagingRecorded"]["pass"] is True
        assert report["roadRuntime"]["status"] == "optional-absent"
        assert any("Optional road runtime pack is absent" in item for item in report["warnings"])
        print("positive: passed 9 readiness checks (files=%d bytes=%d inventory=%s)" %
              (report["summary"]["fileCount"], report["summary"]["logicalBytes"],
               report["summary"]["inventorySHA256"][:16]), flush=True)

        def expect_rejected(name, target, restore=None, **overrides):
            result = fx.evaluate(**overrides)
            assert result["passed"] is False, "accepted: " + name
            assert result["checks"][target]["pass"] is False, (
                "wrong target for %s: %s" % (name, {k: v["pass"] for k, v in result["checks"].items()}))
            if restore is not None:
                restore()
            assert fx.evaluate()["passed"] is True, "recovery failed after " + name
            print("rejected %-36s via %s" % (name, target), flush=True)

        # Same-size actual app member tamper: must be caught by recomputed SHA-256.
        target_file = fx.app / "City" / "manifest.json"
        original = target_file.read_bytes()
        try:
            tampered = bytearray(original)
            tampered[0] = ord("X") if tampered[0] != ord("X") else ord("Y")
            assert len(tampered) == len(original) and bytes(tampered) != original
            target_file.write_bytes(bytes(tampered))
            tampered_inspection = readiness.inspect_app(fx.app, EXECUTABLE)
            assert tampered_inspection["fileCount"] == fx.inspection["fileCount"]
            assert tampered_inspection["logicalBytes"] == fx.inspection["logicalBytes"]
            expect_rejected("same-size-app-member-tamper", "appResourceManifestIntegrity",
                            restore=lambda: target_file.write_bytes(original),
                            insp=tampered_inspection)
            assert readiness.inspect_app(fx.app, EXECUTABLE)["inventorySHA256"] == \
                fx.inspection["inventorySHA256"]
        finally:
            target_file.write_bytes(original)

        # Preservation must be exactly the 15 required checks.
        pres = fx.preservation_receipt
        first_pres_key = readiness.REQUIRED_PRESERVATION_CHECKS[0]
        missing = copy.deepcopy(pres)
        del missing["checks"][first_pres_key]
        expect_rejected("preservation-check-missing", "preservationAudit", pres=missing)
        custom = copy.deepcopy(pres)
        del custom["checks"][first_pres_key]
        custom["checks"]["check0"] = {"pass": True, "detail": "custom pass"}
        expect_rejected("preservation-custom-check-substitution", "preservationAudit", pres=custom)
        extra = copy.deepcopy(pres)
        extra["checks"]["extraPass"] = {"pass": True, "detail": "extra pass"}
        expect_rejected("preservation-extra-check", "preservationAudit", pres=extra)
        failed_check = mutate(pres, ["checks", first_pres_key, "pass"], False)
        expect_rejected("preservation-check-failed", "preservationAudit", pres=failed_check)
        fake_manifest = mutate(pres, ["abi", "manifestSHA256"], "a" * 64)
        expect_rejected("preservation-abi-manifest-digest", "preservationAudit", pres=fake_manifest)
        # Success details are producer-shaped, not invented text PASS tokens.
        for value in ("generic PASS", {}, [], None, 3, float("nan"),
                      {"manifestSHA256": "a" * 64}, {"oversized": "x" * 4097}):
            expect_rejected("preservation-detail-shape", "preservationAudit",
                            pres=mutate(pres, ["checks", "abiManifestExact", "detail"], value))
        expect_rejected("preservation-detail-digest-drift", "preservationAudit",
                        pres=mutate(pres, ["checks", "abiManifestExact", "detail", "generatedSHA256"], "c" * 64))
        expect_rejected("preservation-detail-count-drift", "preservationAudit",
                        pres=mutate(pres, ["checks", "abiSymbolsLinked", "detail", "functions"], 0))
        nested = "leaf"
        for _ in range(readiness.PRESERVATION_DETAIL_MAX_DEPTH + 2):
            nested = [nested]
        assert not readiness.bounded_preservation_detail(nested)
        assert not readiness.bounded_preservation_detail(["x" * 4096] * 17)
        assert not readiness.bounded_preservation_detail({"text": "\ud800"})
        assert readiness.bounded_preservation_detail({"empty": [], "boolean": True, "count": 0})

        # Regression: invalid summaries, duplicate records and real log binding.
        regr = fx.regression_receipt
        expect_rejected("regression-fake-output-sha",
                        "releaseEquivalentRegression",
                        regr=mutate(regr, ["suites", 0, "outputSHA256"], "d" * 64))
        expect_rejected("regression-fake-evidence-id",
                        "releaseEquivalentRegression",
                        regr=mutate(regr, ["suites", 1, "evidenceID"], "0" * 64))
        expect_rejected("regression-fake-instance-id",
                        "releaseEquivalentRegression",
                        regr=mutate(regr, ["suites", 2, "instanceID"], "1" * 32))
        duplicate_row = copy.deepcopy(regr)
        duplicate_row["suites"].append(copy.deepcopy(duplicate_row["suites"][0]))
        expect_rejected("regression-duplicate-suite-record",
                        "releaseEquivalentRegression", regr=duplicate_row)
        duplicate_instance = copy.deepcopy(regr)
        duplicate_instance["suites"][1]["instanceID"] = duplicate_instance["suites"][0]["instanceID"]
        expect_rejected("regression-duplicate-instance-id",
                        "releaseEquivalentRegression", regr=duplicate_instance)
        duplicate_evidence = copy.deepcopy(regr)
        duplicate_evidence["suites"][1]["evidenceID"] = duplicate_evidence["suites"][0]["evidenceID"]
        expect_rejected("regression-duplicate-evidence-id",
                        "releaseEquivalentRegression", regr=duplicate_evidence)
        expect_rejected("regression-missing-suite",
                        "releaseEquivalentRegression",
                        regr=mutate(regr, ["suites"], regr["suites"][:4]))
        expect_rejected("regression-wrong-platform",
                        "releaseEquivalentRegression",
                        regr=mutate(regr, ["platform"], "linux"))
        expect_rejected("regression-skipped-suite",
                        "releaseEquivalentRegression",
                        regr=mutate(regr, ["skippedSuites"], ["traffic-native"]))
        expect_rejected("regression-ci-sha-mismatch",
                        "releaseEquivalentRegression",
                        regr=mutate(regr, ["executionEnvironment", "ci", "GITHUB_SHA"], "e" * 40))

        captured = fx.regression_outputs / "pedestrian.stdout"
        original_capture = captured.read_bytes()
        try:
            changed = bytearray(original_capture)
            changed[0] = ord("Q") if changed[0] != ord("Q") else ord("P")
            captured.write_bytes(bytes(changed))
            expect_rejected("regression-captured-log-same-size-tamper",
                            "releaseEquivalentRegression",
                            restore=lambda: captured.write_bytes(original_capture))
            captured.unlink()
            expect_rejected("regression-captured-log-missing", "releaseEquivalentRegression",
                            restore=lambda: captured.write_bytes(original_capture))
        finally:
            captured.write_bytes(original_capture)

        # Manifest identity: recompute from actual normalized rows.
        prov = fx.build_manifest["provenance"]
        expect_rejected("provenance-inventory-digest-fake",
                        "appResourceManifestIntegrity",
                        prov=mutate(prov, ["inventorySHA256"], "c" * 64))
        expect_rejected("provenance-member-sha-fake",
                        "appResourceManifestIntegrity",
                        prov=mutate(prov, ["members", 0, "sha256"], "f" * 64))
        evidence = {"census": fx.build_manifest["census"],
                    "joined": fx.build_manifest["joined"],
                    "embedded": fx.build_manifest["embedded"]}
        bad_joined = mutate(evidence, ["joined", "memberCount"],
                            evidence["joined"]["memberCount"] + 1)
        expect_rejected("joined-evidence-member-count-fake",
                        "appResourceManifestIntegrity", evidence=bad_joined)
        bad_census = mutate(evidence, ["census", "files", 0, "sha256"], "1" * 64)
        expect_rejected("census-member-digest-fake",
                        "appResourceManifestIntegrity", evidence=bad_census)
        bad_embed = mutate(evidence, ["embedded", "inventorySHA256"], "2" * 64)
        expect_rejected("embedded-regional-digest-fake",
                        "appResourceManifestIntegrity", evidence=bad_embed)

        # Settings / provenance / summary / road receipt mutations.
        expect_rejected("settings-debug-format", "releaseEquivalentSettings",
                        sett=mutate(fx.settings_receipt,
                                    ["settings", "DEBUG_INFORMATION_FORMAT"], "dwarf"))
        expect_rejected("settings-debug-condition", "releaseEquivalentSettings",
                        sett=mutate(fx.settings_receipt,
                                    ["settings", "SWIFT_ACTIVE_COMPILATION_CONDITIONS"],
                                    "$(inherited) NYC_V8_RC DEBUG"))
        expect_rejected("settings-code-signing", "releaseEquivalentSettings",
                        sett=mutate(fx.settings_receipt,
                                    ["settings", "CODE_SIGNING_ALLOWED"], "YES"))
        expect_rejected("dsym-uuid-mismatch", "appProvenanceAndDsym",
                        prov=mutate(prov, ["externalDSYM", "uuidMatch"], False))
        expect_rejected("provenance-review-flags", "appProvenanceAndDsym",
                        prov=mutate(prov, ["reviewFlags"],
                                    [{"path": "x", "reason": "y"}]))
        expect_rejected("provenance-commit-mismatch", "appProvenanceAndDsym",
                        prov=mutate(prov, ["sourceCommit"], "e" * 40))
        expect_rejected("summary-binding", "appEvidenceBinding",
                        summ=mutate(fx.build_manifest["summary"], ["sourceBinding"],
                                    "caller-declared-only"))
        expect_rejected("summary-member-count", "appEvidenceBinding",
                        summ=mutate(fx.build_manifest["summary"], ["base", "memberCount"],
                                    fx.build_manifest["summary"]["base"]["memberCount"] + 1))
        expect_rejected("report-source-commit", "appEvidenceBinding", commit="e" * 40)

        rx = fx.road_receipt_value
        expect_rejected("road-receipt-missing", "roadRuntimeStagingRecorded",
                        road_receipt={})
        expect_rejected("road-missing-scope-empty", "roadRuntimeStagingRecorded",
                        road_receipt=mutate(rx, ["missingScope"], []))
        expect_rejected("road-silent-skip-true", "roadRuntimeStagingRecorded",
                        road_receipt=mutate(rx, ["silentSkip"], True))
        expect_rejected("road-required-flag-true", "roadRuntimeStagingRecorded",
                        road_receipt=mutate(rx, ["requiredForBaseAcceptance"], True))
        fake_staged = copy.deepcopy(rx)
        fake_staged["status"] = "staged-verified"
        fake_staged["reason"] = "verified"
        expect_rejected("road-forged-staged-verified", "roadRuntimeStagingRecorded",
                        road_receipt=fake_staged)

        # Bundle hygiene mutations with recovery.
        binary_path = fx.app / EXECUTABLE
        original_binary = binary_path.read_bytes()
        try:
            for marker, anchors in readiness.DIAGNOSTIC_CHANNELS:
                for anchor in anchors:
                    redacted = original_binary.replace(anchor.encode(), b"R" * len(anchor.encode()))
                    assert redacted != original_binary
                    binary_path.write_bytes(redacted)
                    weakened = readiness.inspect_app(fx.app, EXECUTABLE)
                    assert weakened["diagnosticMarkers"][marker] is False
                    expect_rejected("marker-anchor-redaction:" + anchor,
                                    "bundleHygieneAndDiagnostics", insp=weakened,
                                    restore=lambda: binary_path.write_bytes(original_binary))
        finally:
            binary_path.write_bytes(original_binary)

        plist_path = fx.app / "Info.plist"
        original_plist = plist_path.read_bytes()
        try:
            plist_path.write_bytes(original_plist + b"\n-----BEGIN PRIVATE KEY-----\nAAAA\n")
            leaked = readiness.inspect_app(fx.app, EXECUTABLE)
            assert any("pem-private-key" in row["patterns"] for row in leaked["secretHits"])
            expect_rejected("credential-pattern", "bundleHygieneAndDiagnostics", insp=leaked,
                            restore=lambda: plist_path.write_bytes(original_plist))
        finally:
            plist_path.write_bytes(original_plist)

        source_leak = fx.app / "City" / "leak.swift"
        try:
            source_leak.write_text("let leaked = 1\n", encoding="utf-8")
            dirty = readiness.inspect_app(fx.app, EXECUTABLE)
            expect_rejected("source-file-in-bundle", "bundleHygieneAndDiagnostics", insp=dirty,
                            restore=lambda: source_leak.unlink(missing_ok=True))
        finally:
            source_leak.unlink(missing_ok=True)

        dsym_dir = fx.app / (EXECUTABLE + ".app.dSYM") / "Contents"
        try:
            dsym_dir.mkdir(parents=True)
            (dsym_dir / "Info.plist").write_bytes(b"dsym")
            bundled = readiness.inspect_app(fx.app, EXECUTABLE)
            expect_rejected("bundled-dsym", "bundleHygieneAndDiagnostics", insp=bundled,
                            restore=lambda: shutil.rmtree(fx.app / (EXECUTABLE + ".app.dSYM"),
                                                          ignore_errors=True))
        finally:
            shutil.rmtree(fx.app / (EXECUTABLE + ".app.dSYM"), ignore_errors=True)

        link = fx.app / "City" / "linked-manifest.json"
        try:
            link.symlink_to(fx.app / "City" / "manifest.json")
            with_link = readiness.inspect_app(fx.app, EXECUTABLE)
            expect_rejected("symlink-in-bundle", "bundleHygieneAndDiagnostics", insp=with_link,
                            restore=lambda: link.unlink(missing_ok=True))
        finally:
            link.unlink(missing_ok=True)

        notice = fx.app / "Notices" / "Attribution.txt"
        original_notice = notice.read_bytes()
        try:
            notice.write_bytes(original_notice + b"\n")
            drifted = readiness.inspect_app(fx.app, EXECUTABLE)
            expect_rejected("bundle-notice-drift", "bundleNoticePreservation", insp=drifted,
                            restore=lambda: notice.write_bytes(original_notice))
        finally:
            notice.write_bytes(original_notice)

        # Duplicate JSON keys / non-finite constants must be rejected.
        dup_json = root / "duplicate.json"
        dup_json.write_text('{"a":1,"a":2}', encoding="utf-8")
        try:
            readiness.read_json(dup_json)
            raise AssertionError("duplicate JSON keys accepted")
        except ValueError:
            pass
        nan_json = root / "nan.json"
        nan_json.write_text('{"a":NaN}', encoding="utf-8")
        try:
            readiness.read_json(nan_json)
            raise AssertionError("non-finite JSON accepted")
        except ValueError:
            pass

        final_inspection = readiness.inspect_app(fx.app, EXECUTABLE)
        assert final_inspection["inventorySHA256"] == fx.inspection["inventorySHA256"]
        assert final_inspection["memberIdentitySHA256"] == fx.inspection["memberIdentitySHA256"]
        final = fx.evaluate(insp=final_inspection)
        assert final["passed"] is True
        print("V15_PROTECTION_READINESS_SELF_TEST PASS positive+all negatives+recoveries") ,


if __name__ == "__main__":
    main()
