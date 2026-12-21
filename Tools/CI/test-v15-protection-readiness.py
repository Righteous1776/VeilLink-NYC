#!/usr/bin/env python3
"""Self-test for v15-protection-readiness.py (Batch 04 gate P4).

Builds a synthetic simulator-app fixture from the repository's real static
resources and synthetic receipts for one exact commit, then verifies that the
positive case passes and each single-field corruption is rejected.
"""
from __future__ import annotations

import copy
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


def load_readiness():
    path = REPO / "Tools" / "CI" / "v15-protection-readiness.py"
    spec = importlib.util.spec_from_file_location("v15_protection_readiness", path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def copy_asset(repo, app, source, target):
    shutil.copytree(repo / "Assets" / source, app / target)


def main():
    readiness = load_readiness()
    with tempfile.TemporaryDirectory(prefix="nyc-protection-selftest-") as scratch:
        scratch = Path(scratch)
        app = scratch / EXECUTABLE + ".app" if False else scratch / (EXECUTABLE + ".app")
        app.mkdir()
        binary_bytes = (b"\xcf\xfa\xed\xfe fake-macho "
                        + " ".join(readiness.DIAGNOSTIC_ANCHORS).encode() + b"\x00")
        (app / EXECUTABLE).write_bytes(binary_bytes)
        (app / "Info.plist").write_bytes(b"plist-fixture")
        (app / "Assets.car").write_bytes(b"asset-car-fixture")
        copy_asset(REPO, app, "City", "City")
        copy_asset(REPO, app, "NYC/Boroughs", "Boroughs")
        copy_asset(REPO, app, "Notices", "Notices")
        inspection = readiness.inspect_app(app, EXECUTABLE)
        assert all(inspection["diagnosticMarkers"].values())
        assert not inspection["forbiddenContent"] and not inspection["secretHits"]
        member_count = inspection["fileCount"]
        logical_bytes = inspection["logicalBytes"]

        preservation = {
            "schema": "nyc-v15-preservation-audit.v1",
            "sourceCommit": COMMIT,
            "passed": True,
            "checks": {"check%d" % index: {"pass": True} for index in range(15)},
            "abi": {"manifestSHA256": "a" * 64, "structCount": 34, "enumCount": 52,
                    "functionCount": 106},
            "license": {"staticMembership": {"noticeLicenseComplete": False}},
            "actualIPA": False,
            "releaseAccepted": False,
        }
        settings = {
            "schema": "nyc-v15-release-settings.v1",
            "sourceCommit": COMMIT,
            "passed": True,
            "configuration": "NativeRC",
            "platform": "iphonesimulator",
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
        external_dsym = {"uuidMatch": True, "slices": 2, "bundled": False}
        provenance = {
            "schema": "nyc-v15-app-provenance.v1",
            "sourceCommit": COMMIT,
            "sourceBinding": "embedded-match",
            "bundle": {"identifier": "com.zeostudio.VeilLinkNYC.nativeRC",
                       "executable": EXECUTABLE, "platform": "iPhoneSimulator",
                       "embeddedSourceCommit": COMMIT},
            "reviewFlags": [],
            "externalDSYM": dict(external_dsym),
            "memberCount": member_count,
            "logicalBytes": logical_bytes,
            "inventorySHA256": "c" * 64,
            "actualIPA": False,
        }
        notice_names = ["Assets/" + name for name in
                        ("City/index.html", "City/manifest.json", "Notices/Attribution.txt",
                         "Notices/Slop-New-York-LICENSE.txt", "Notices/Three.js-LICENSE.txt")]
        base_summary = {
            "sourceCommit": COMMIT,
            "sourceBinding": "embedded-match",
            "reviewFlags": [],
            "noticeCandidates": notice_names,
            "noticeLicenseComplete": False,
            "memberCount": member_count,
            "logicalBytes": logical_bytes,
        }
        summary = {"sourceCommit": COMMIT, "sourceBinding": "embedded-match",
                   "base": base_summary, "externalDSYM": dict(external_dsym)}
        suites = []
        for name, kind in (("pedestrian", "swift"), ("mobility", "swift"),
                           ("runtime", "swift"), ("checkpoint-v3", "swift"),
                           ("traffic-native", "cpp")):
            suites.append({"name": name, "kind": kind, "status": "passed",
                           "compileExit": 0, "runExit": 0, "markersMissing": [],
                           "optimization": "-O" if kind == "swift" else "-O2",
                           "durationMS": 100, "outputSHA256": "d" * 64})
        regression = {"schema": "nyc-v15-release-equivalent-regression.v1",
                      "sourceCommit": COMMIT, "platform": "darwin", "passed": True,
                      "skippedSuites": [], "swiftVersion": "swift 6.2",
                      "cppCompiler": "Apple clang", "suites": suites, "actualIPA": False}

        def evaluate_all(pres=preservation, sett=settings, prov=provenance,
                         summ=summary, regr=regression, insp=inspection,
                         commit=COMMIT):
            return readiness.evaluate(REPO, app, commit, pres, sett, prov, summ, regr, insp)

        report = evaluate_all()
        assert report["passed"] is True, {k: v["pass"] for k, v in report["checks"].items()}
        assert report["protectionReadinessScopedPass"] is True
        assert report["actualIPA"] is False and report["releaseAccepted"] is False
        assert len(report["checks"]) == 7
        assert report["checks"]["bundleNoticePreservation"]["pass"] is True
        assert report["summary"]["externalDSYM"] == external_dsym
        print("positive: passed 7 readiness checks (files=%d bytes=%d)" %
              (member_count, logical_bytes), flush=True)

        negatives = []

        def negative(name, target, **overrides):
            negatives.append((name, target, overrides))

        def mutate(mapping, path, value):
            mutated = copy.deepcopy(mapping)
            node = mutated
            for key in path[:-1]:
                node = node[key]
            node[path[-1]] = value
            return mutated

        negative("settings-debug-format", "releaseEquivalentSettings",
                 sett=mutate(settings, ["settings", "DEBUG_INFORMATION_FORMAT"], "dwarf"))
        negative("settings-debug-condition", "releaseEquivalentSettings",
                 sett=mutate(settings, ["settings", "SWIFT_ACTIVE_COMPILATION_CONDITIONS"],
                             "$(inherited) NYC_V8_RC DEBUG"))
        negative("settings-code-signing", "releaseEquivalentSettings",
                 sett=mutate(settings, ["settings", "CODE_SIGNING_ALLOWED"], "YES"))
        negative("preservation-failed", "preservationAudit",
                 pres=mutate(preservation, ["checks", "check0", "pass"], False))
        negative("dsym-uuid-mismatch", "appProvenanceAndDsym",
                 prov=mutate(provenance, ["externalDSYM", "uuidMatch"], False))
        negative("provenance-review-flags", "appProvenanceAndDsym",
                 prov=mutate(provenance, ["reviewFlags"], [{"path": "x", "reason": "y"}]))
        negative("summary-binding", "appEvidenceBinding",
                 summ=mutate(summary, ["sourceBinding"], "caller-declared-only"))
        negative("summary-member-count", "appEvidenceBinding",
                 summ=mutate(summary, ["base", "memberCount"], member_count + 1))
        negative("regression-platform", "releaseEquivalentRegression",
                 regr=mutate(regression, ["platform"], "linux"))
        negative("regression-skipped", "releaseEquivalentRegression",
                 regr=mutate(regression, ["skippedSuites"], ["checkpoint-v3"]))
        negative("regression-missing-suite", "releaseEquivalentRegression",
                 regr=mutate(regression, ["suites"], suites[:4]))
        negative("regression-wrong-optimization", "releaseEquivalentRegression",
                 regr=mutate(regression, ["suites", 0, "optimization"], "-Onone"))
        negative("regression-marker-missing", "releaseEquivalentRegression",
                 regr=mutate(regression, ["suites", 4, "markersMissing"], ["PASS"]))
        negative("report-source-commit", "appEvidenceBinding", commit="e" * 40)
        source_commit_mismatch = mutate(provenance, ["sourceCommit"], "e" * 40)
        negative("provenance-commit-mismatch", "appProvenanceAndDsym", prov=source_commit_mismatch)

        for name, target, overrides in negatives:
            result = evaluate_all(**overrides)
            assert result["passed"] is False, "accepted: " + name
            assert result["checks"][target]["pass"] is False, (
                "wrong target failed for %s: %s" % (name, {k: v["pass"] for k, v in result["checks"].items()}))
            print("rejected %-30s via %s" % (name, target), flush=True)

        binary_path = app / EXECUTABLE
        original_binary = binary_path.read_bytes()
        try:
            redactions = 0
            for marker, anchors in readiness.DIAGNOSTIC_CHANNELS:
                for anchor in anchors:
                    redacted = original_binary.replace(anchor.encode(), b"R" * len(anchor.encode()))
                    assert redacted != original_binary, "anchor absent from fixture: " + anchor
                    binary_path.write_bytes(redacted)
                    weakened = readiness.inspect_app(app, EXECUTABLE)
                    assert weakened["diagnosticMarkers"][marker] is False, marker
                    result = evaluate_all(insp=weakened)
                    assert result["passed"] is False
                    assert result["checks"]["bundleHygieneAndDiagnostics"]["pass"] is False
                    redactions += 1
            print("rejected marker-anchor-redaction x%d via bundleHygieneAndDiagnostics" %
                  redactions, flush=True)
        finally:
            binary_path.write_bytes(original_binary)

        plist_path = app / "Info.plist"
        original_plist = plist_path.read_bytes()
        try:
            plist_path.write_bytes(original_plist + b"\n-----BEGIN PRIVATE KEY-----\nAAAA\n")
            leaked = readiness.inspect_app(app, EXECUTABLE)
            assert any("pem-private-key" in row["patterns"] for row in leaked["secretHits"])
            result = evaluate_all(insp=leaked)
            assert result["passed"] is False
            assert result["checks"]["bundleHygieneAndDiagnostics"]["pass"] is False
            print("rejected credential-pattern           via bundleHygieneAndDiagnostics", flush=True)
        finally:
            plist_path.write_bytes(original_plist)

        forbidden = app / "City" / "leak.swift"
        try:
            forbidden.write_text("let leaked = 1\n", encoding="utf-8")
            dirty = readiness.inspect_app(app, EXECUTABLE)
            assert any(row["path"] == "City/leak.swift" for row in dirty["forbiddenContent"])
            assert dirty["fileCount"] == member_count + 1
            result = evaluate_all(insp=dirty)
            assert result["passed"] is False
            assert result["checks"]["bundleHygieneAndDiagnostics"]["pass"] is False
            print("rejected source-file-in-bundle      via bundleHygieneAndDiagnostics", flush=True)
        finally:
            forbidden.unlink(missing_ok=True)

        dsym_dir = app / "VeilLinkNYC.app.dSYM" / "Contents"
        try:
            dsym_dir.mkdir(parents=True)
            (dsym_dir / "Info.plist").write_bytes(b"dsym")
            bundled = readiness.inspect_app(app, EXECUTABLE)
            assert any("bundled-dsym" in row["reasons"] for row in bundled["forbiddenContent"])
            result = evaluate_all(insp=bundled)
            assert result["passed"] is False
            print("rejected bundled-dsym               via bundleHygieneAndDiagnostics", flush=True)
        finally:
            shutil.rmtree(app / "VeilLinkNYC.app.dSYM", ignore_errors=True)

        link = app / "City" / "linked-manifest.json"
        try:
            link.symlink_to(app / "City" / "manifest.json")
            with_link = readiness.inspect_app(app, EXECUTABLE)
            assert "City/linked-manifest.json" in with_link["symlinks"]
            result = evaluate_all(insp=with_link)
            assert result["passed"] is False
            print("rejected symlink-in-bundle          via bundleHygieneAndDiagnostics", flush=True)
        finally:
            link.unlink(missing_ok=True)

        notice = app / "Notices" / "Attribution.txt"
        original_notice = notice.read_bytes()
        try:
            notice.write_bytes(original_notice + b"\n")
            drifted = readiness.inspect_app(app, EXECUTABLE)
            result = evaluate_all(insp=drifted)
            assert result["passed"] is False
            assert result["checks"]["bundleNoticePreservation"]["pass"] is False
            print("rejected bundle-notice-drift        via bundleNoticePreservation", flush=True)
        finally:
            notice.write_bytes(original_notice)

        restored = readiness.inspect_app(app, EXECUTABLE)
        assert evaluate_all(insp=restored)["passed"] is True
    print("V15_PROTECTION_READINESS_SELF_TEST PASS positive+%d negatives+7 bundle mutations" %
          len(negatives))


if __name__ == "__main__":
    main()