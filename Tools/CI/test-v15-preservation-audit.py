#!/usr/bin/env python3
"""Self-test for audit-v15-preservation.py (Batch 04 gate P2).

Runs the preservation audit on an unmodified fixture copy (must pass every
check) and then on a series of single-file mutations covering ABI drift,
reflection lookup/guards, notice/license metadata, package closure, asset lock
records and release diagnostic settings. Every mutation must be rejected.
"""
from __future__ import annotations

import importlib.util
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

COMMIT = "a" * 40
REPO = Path(__file__).resolve().parents[2]
AUDIT = "Tools/CI/audit-v15-preservation.py"

# Exercise the real producer/consumer boundary in addition to fixtures.
# Import the consumer directly so no app, Xcode or packaging is required.
SPEC = importlib.util.spec_from_file_location(
    "v15_protection_readiness", REPO / "Tools/CI/v15-protection-readiness.py")
READINESS = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(READINESS)


def require_consumer_compatible(fixture, report):
    errors = READINESS.preservation_errors(fixture, COMMIT, report)
    assert errors == [], errors


def run_audit(fixture, cache, name):
    output = fixture.parent / (name + ".json")
    process = subprocess.run(
        [sys.executable, str(fixture / AUDIT), str(fixture), "--source-commit", COMMIT,
         "--cache-dir", str(cache), "--output", str(output)],
        capture_output=True, text=True, timeout=240, check=False)
    report = json.loads(output.read_text(encoding="utf-8")) if output.is_file() else None
    return process, report


def main():
    with tempfile.TemporaryDirectory(prefix="nyc-preservation-selftest-") as scratch:
        scratch = Path(scratch)
        fixture = scratch / "repo"
        shutil.copytree(REPO, fixture, ignore=shutil.ignore_patterns(".git", "Build", ".build"))
        cache = scratch / "abicache"
        process, report = run_audit(fixture, cache, "baseline")
        assert process.returncode == 0, process.stderr[-1200:]
        assert report is not None and report["passed"] is True
        assert len(report["checks"]) == 15 and all(
            row["pass"] for row in report["checks"].values())
        assert report["abi"]["structCount"] == 36 and report["abi"]["enumCount"] == 55
        assert report["abi"]["functionCount"] == 109
        assert report["abi"]["manifestSHA256"] == (
            "9be1b17f25e3180e5d8f38154be5d44c22ae9b1ee1b83c052fd4fa5736e6a25b")
        assert report["license"]["staticMembership"]["noticeLicenseComplete"] is False
        assert report["actualIPA"] is False and report["releaseAccepted"] is False
        require_consumer_compatible(fixture, report)
        print("baseline: passed 15 checks and actual P2/P4 producer-consumer contract", flush=True)

        cases = []

        def register(name, relative, transform, target_check):
            cases.append((name, relative, transform, target_check))

        register("abi-header-drift", "Engine/Native/Interop/NYCNativeCore.h",
                 lambda text: text + "\n/* drift: ABI header edited without manifest */\n",
                 "abiManifestExact")

        def add_lookup(text):
            return text + '\nlet nycPreservationDrift = NSClassFromString("DriftClass")\n'
        register("reflection-string-lookup", "Apps/NYC-iOS/NYCGameBridge.swift",
                 add_lookup, "reflectionNoStringLookup")

        def add_guard(text):
            return text + "\n#if DEBUG\nlet nycPreservationDrift = 1\n#endif\n"
        register("reflection-debug-guard", "Apps/NYC-iOS/NYCWebView.swift",
                 add_guard, "reflectionDebugGuards")
        register("notice-attribution", "Assets/Notices/Attribution.txt",
                 lambda text: text + "\n", "licenseNoticesExact")
        register("notice-three-license", "Assets/Notices/Three.js-LICENSE.txt",
                 lambda text: text + "\n", "licenseNoticesExact")

        def bump_three(text):
            assert '"three": "0.187.0"' in text
            return text.replace('"three": "0.187.0"', '"three": "0.186.0"', 1)
        register("package-closure", "package.json", bump_three, "licensePackageClosure")

        def weaken_diagnostics(text):
            needle = "DEBUG_INFORMATION_FORMAT: dwarf-with-dsym"
            assert needle in text
            return text.replace(needle, "DEBUG_INFORMATION_FORMAT: dwarf")
        register("diagnostics-dsym", "project.yml", weaken_diagnostics,
                 "diagnosticsReleaseSettings")

        lock_candidates = []
        for path in sorted((REPO / "Tools" / "CI").glob("*lock*.json")):
            if '"license": "' in path.read_text(encoding="utf-8", errors="replace"):
                lock_candidates.append((path.stat().st_size, path.relative_to(REPO).as_posix()))
        lock_relative = sorted(lock_candidates)[0][1]

        def drop_lock_license(text):
            return re.sub(r'"license"\s*:\s*"[^"]+"', '"licenseRemoved": "MIT"', text, count=1)
        register("asset-lock-record", lock_relative, drop_lock_license, "licenseAssetLockRecords")

        for index, (name, relative, transform, target_check) in enumerate(cases):
            path = fixture / relative
            original = path.read_bytes()
            try:
                text = original.decode("utf-8")
                mutated = transform(text)
                assert mutated != text, "mutation was a no-op: " + name
                path.write_text(mutated, encoding="utf-8")
                process, report = run_audit(fixture, cache, "case-%02d-%s" % (index, name))
            finally:
                path.write_bytes(original)
            if report is not None:
                assert process.returncode != 0, "mutation accepted: " + name
                assert report["passed"] is False, "report passed: " + name
                assert report["checks"][target_check]["pass"] is False, (
                    "target check did not fail: %s -> %s" % (name, target_check))
                print("rejected %-26s via check %s" % (name, target_check), flush=True)
            else:
                # Static membership uses hard invariants; a hard rejection is acceptable.
                assert process.returncode != 0 and "Traceback" in process.stderr, (
                    "mutation neither produced a report nor failed hard: " + name)
                print("rejected %-26s via hard invariant" % name, flush=True)

        # The production core header is not the public ABI header. A cached
        # baseline object must not permit a now-uncompilable dependency.
        private_header = fixture / "Engine/Native/World/NYCV15RoadFleet.h"
        original = private_header.read_bytes()
        try:
            private_header.write_bytes(original + b"\n#error nyc_preservation_cache_invalidation_fixture\n")
            process, _ = run_audit(fixture, cache, "private-header-cache-invalidation")
            assert process.returncode != 0 and "ABI probe compilation failed" in process.stderr, process.stderr[-1200:]
            print("rejected private-header-cache-invalidation", flush=True)
        finally:
            private_header.write_bytes(original)

        process, restored = run_audit(fixture, cache, "restored")
        assert process.returncode == 0 and restored["passed"] is True
        require_consumer_compatible(fixture, restored)
    print("V15_PRESERVATION_AUDIT_SELF_TEST PASS cases=%d baseline+restored" % len(cases))


if __name__ == "__main__":
    main()