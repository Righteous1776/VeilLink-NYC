#!/usr/bin/env python3
"""Scoped V15 protection readiness report for Batch 04 gate P4 (no IPA).

Binds one exact source commit across four independent receipts produced in the
same job: the NativeRC simulator build evidence, effective settings audit,
preservation audit and optimized release-equivalent harness regression. It
then inspects the actual simulator app bundle for source/debug/credential
content, preserved notices, external dSYM UUID parity and diagnostic journal
markers compiled into the optimized executable.

This is a release-equivalent simulator readiness report. It does not claim a
signed device IPA, physical-device acceptance, complete third-party license
clearance or protection against reverse engineering of a public repository.
"""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
import re

SCHEMA = "nyc-v15-protection-readiness.v1"
PRESERVATION_SCHEMA = "nyc-v15-preservation-audit.v1"
SETTINGS_SCHEMA = "nyc-v15-release-settings.v1"
PROVENANCE_SCHEMA = "nyc-v15-app-provenance.v1"
REGRESSION_SCHEMA = "nyc-v15-release-equivalent-regression.v1"
REQUIRED_SUITES = ("pedestrian", "mobility", "runtime", "checkpoint-v3", "traffic-native")
# Swift stores string literals of at most 15 UTF-8 bytes inline as register
# immediates under -O, so the short marker names themselves do not appear as
# contiguous executable bytes. Each channel is therefore evidenced by long
# payload literals (>15 bytes) emitted in the same journal.record expression;
# the P2 source audit separately confirms every marker callsite is present.
DIAGNOSTIC_CHANNELS = (
    ("v15CorePipeline", ("queued serial compiler", "ready elapsedMS=")),
    ("v15StartupStage", ("mainPublish elapsedMS=", "mainSimulationConfigure elapsedMS=")),
    ("v15RenderPass", (" massingContinuity=",)),
    ("v15ActorFrame", ("actorIssue detail: ",)),
)
DIAGNOSTIC_MARKERS = tuple(marker for marker, _ in DIAGNOSTIC_CHANNELS)
DIAGNOSTIC_ANCHORS = tuple(anchor for _, anchors in DIAGNOSTIC_CHANNELS for anchor in anchors)
FORBIDDEN_EXTENSIONS = {
    ".swift", ".m", ".mm", ".cpp", ".cc", ".c", ".h", ".hpp", ".map",
    ".xcresult", ".p12", ".pfx", ".pem", ".key", ".p8",
    ".mobileprovision", ".entitlements", ".env", ".swiftmodule",
}
FORBIDDEN_PARTS = {"tests", "fixtures", ".git", "__pycache__"}
SECRET_PATTERNS = (
    ("pem-private-key",
     rb"-----BEGIN (?:RSA |EC |DSA |OPENSSH |ENCRYPTED )?PRIVATE KEY-----"),
    ("github-classic-token", rb"ghp_[A-Za-z0-9]{36}"),
    ("github-fine-token", rb"github_pat_[A-Za-z0-9_]{60,}"),
    ("aws-access-key", rb"AKIA[0-9A-Z]{16}"),
    ("apple-credential-env",
     rb"(?:APPLE_ID_PASSWORD|FASTLANE_PASSWORD|MATCH_PASSWORD|APP_SPECIFIC_PASSWORD)"),
)
COMBINED_SECRET = re.compile(b"|".join(b"(" + pattern + b")" for _, pattern in SECRET_PATTERNS))
REQUIRED_NOTICES = (
    "Notices/Attribution.txt",
    "Notices/Slop-New-York-LICENSE.txt",
    "Notices/Three.js-LICENSE.txt",
    "City/index.html",
    "City/manifest.json",
    "Boroughs/manifest.json",
    "Boroughs/manhattan.json",
    "Boroughs/brooklyn.json",
    "Boroughs/queens.json",
    "Boroughs/bronx.json",
    "Boroughs/staten-island.json",
)
REPO_NOTICE_MAP = {
    name: ("Assets/NYC/" + name if name.startswith("Boroughs/") else "Assets/" + name)
    for name in REQUIRED_NOTICES
}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def read_json(path, limit=32 * 1024 * 1024):
    path = Path(path)
    require(path.is_file() and not path.is_symlink(), "regular JSON required: " + str(path))
    size = path.stat().st_size
    require(0 < size <= limit, "JSON extent invalid: " + str(path))
    return json.loads(path.read_bytes())


def file_sha256(path, limit=64 * 1024 * 1024):
    path = Path(path)
    require(path.is_file() and not path.is_symlink(), "regular file required: " + str(path))
    size = path.stat().st_size
    require(0 <= size <= limit, "file too large for direct hash: " + str(path))
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        while True:
            chunk = stream.read(1024 * 1024)
            if not chunk:
                break
            digest.update(chunk)
    return size, digest.hexdigest()


def scan_file(path, combined):
    hits = set()
    overlap = 128
    tail = b""
    with path.open("rb") as stream:
        while True:
            chunk = stream.read(2 * 1024 * 1024)
            if not chunk:
                break
            window = tail + chunk
            for match in combined.finditer(window):
                index = match.lastindex
                if index is not None and 0 <= index - 1 < len(SECRET_PATTERNS):
                    hits.add(SECRET_PATTERNS[index - 1][0])
            tail = window[-overlap:]
    return sorted(hits)


def inspect_app(app, executable, channels=DIAGNOSTIC_CHANNELS):
    app = Path(app).resolve()
    require(app.is_dir() and not app.is_symlink(), "app bundle directory required")
    forbidden = []
    secret_hits = []
    symlinks = []
    files = []
    for path in sorted(app.rglob("*")):
        if path.is_symlink():
            symlinks.append(path.relative_to(app).as_posix())
            continue
        if not path.is_file():
            continue
        relative = path.relative_to(app).as_posix()
        parts = [part.lower() for part in relative.split("/")]
        leaf = parts[-1]
        files.append({"path": relative, "bytes": path.stat().st_size})
        reasons = []
        if any(part in FORBIDDEN_PARTS or part.endswith(".dsym") for part in parts[:-1]):
            reasons.append("forbidden-directory")
        if any(part.endswith(".dsym") for part in parts):
            reasons.append("bundled-dsym")
        suffix = "." + leaf.rsplit(".", 1)[-1] if "." in leaf else ""
        if suffix in FORBIDDEN_EXTENSIONS or leaf.startswith(".env"):
            reasons.append("forbidden-extension")
        if leaf.startswith("authkey_") and leaf.endswith(".p8"):
            reasons.append("credential-filename")
        if reasons:
            forbidden.append({"path": relative, "reasons": sorted(set(reasons))})
        hits = scan_file(path, COMBINED_SECRET)
        if hits:
            secret_hits.append({"path": relative, "patterns": hits})
    binary = app / executable
    require(binary.is_file() and not binary.is_symlink(), "app executable missing")
    with binary.open("rb") as stream:
        data = stream.read()
    marker_presence = {}
    anchor_details = {}
    for marker, anchors in channels:
        rows = []
        for anchor in anchors:
            anchor_bytes = anchor.encode("utf-8")
            rows.append({"literal": anchor, "bytes": len(anchor_bytes),
                         "utf8BytesOverSmallStringLimit": len(anchor_bytes) > 15,
                         "present": anchor_bytes in data})
        marker_presence[marker] = all(row["present"] for row in rows)
        anchor_details[marker] = rows
    return {
        "fileCount": len(files),
        "logicalBytes": sum(row["bytes"] for row in files),
        "files": files,
        "symlinks": symlinks,
        "forbiddenContent": forbidden,
        "secretHits": secret_hits,
        "secretPatterns": [name for name, _ in SECRET_PATTERNS],
        "diagnosticMarkers": marker_presence,
        "diagnosticAnchors": anchor_details,
        "assetsCarPresent": (app / "Assets.car").is_file(),
        "infoPlistPresent": (app / "Info.plist").is_file(),
    }


def evaluate(repo, app, source_commit, preservation, settings, provenance,
             app_summary, regression, app_inspection):
    checks = {}

    def check(name, condition, detail):
        checks[name] = {"pass": bool(condition), "detail": detail}

    require(re.fullmatch(r"[0-9a-f]{40}", source_commit) is not None,
            "exact source commit required")
    repo = Path(repo).resolve()

    # Effective settings receipt (NativeRC / iphonesimulator, unsigned).
    setting_rows = settings.get("settings") or {}
    conditions = set(str(setting_rows.get("SWIFT_ACTIVE_COMPILATION_CONDITIONS", "")).split())
    settings_ok = (
        settings.get("schema") == SETTINGS_SCHEMA
        and settings.get("sourceCommit") == source_commit
        and settings.get("passed") is True
        and settings.get("configuration") == "NativeRC"
        and settings.get("platform") == "iphonesimulator"
        and settings.get("actualIPA") is False
        and setting_rows.get("NYC_BUILD_COMMIT") == source_commit
        and setting_rows.get("SWIFT_OPTIMIZATION_LEVEL") in ("-O", "-Osize")
        and setting_rows.get("GCC_OPTIMIZATION_LEVEL") in ("1", "2", "3", "s", "z", "fast")
        and setting_rows.get("DEAD_CODE_STRIPPING") == "YES"
        and setting_rows.get("DEBUG_INFORMATION_FORMAT") == "dwarf-with-dsym"
        and setting_rows.get("ENABLE_TESTABILITY") == "NO"
        and setting_rows.get("CODE_SIGNING_ALLOWED") == "NO"
        and setting_rows.get("CLANG_CXX_LANGUAGE_STANDARD") == "c++20"
        and setting_rows.get("IPHONEOS_DEPLOYMENT_TARGET") == "15.0"
        and "DEBUG" not in conditions
        and "NYC_V7_PREVIEW" not in conditions
    )
    check("releaseEquivalentSettings", settings_ok, {
        "configuration": settings.get("configuration"),
        "platform": settings.get("platform"),
        "optimization": setting_rows.get("SWIFT_OPTIMIZATION_LEVEL"),
        "debugInformation": setting_rows.get("DEBUG_INFORMATION_FORMAT"),
        "deadCodeStripping": setting_rows.get("DEAD_CODE_STRIPPING"),
        "testability": setting_rows.get("ENABLE_TESTABILITY"),
        "conditions": sorted(conditions),
    })

    # Preservation audit receipt (P2).
    preservation_checks = preservation.get("checks") or {}
    preservation_ok = (
        preservation.get("schema") == PRESERVATION_SCHEMA
        and preservation.get("sourceCommit") == source_commit
        and preservation.get("passed") is True
        and isinstance(preservation_checks, dict) and preservation_checks
        and all(row.get("pass") is True for row in preservation_checks.values())
        and isinstance(preservation.get("abi", {}).get("manifestSHA256"), str)
        and re.fullmatch(r"[0-9a-f]{64}",
                         preservation.get("abi", {}).get("manifestSHA256", "")) is not None
        and preservation.get("actualIPA") is False
    )
    check("preservationAudit", preservation_ok, {
        "passed": preservation.get("passed"),
        "checkCount": len(preservation_checks),
        "abiManifestSHA256": preservation.get("abi", {}).get("manifestSHA256"),
        "abiCounts": {key: preservation.get("abi", {}).get(key)
                      for key in ("structCount", "enumCount", "functionCount")},
        "noticeLicenseComplete": preservation.get("license", {}).get(
            "staticMembership", {}).get("noticeLicenseComplete"),
    })

    # Actual app provenance / dSYM receipt produced by v15-audit-app-evidence.
    dsym = provenance.get("externalDSYM")
    provenance_ok = (
        provenance.get("schema") == PROVENANCE_SCHEMA
        and provenance.get("sourceCommit") == source_commit
        and provenance.get("sourceBinding") == "embedded-match"
        and provenance.get("bundle", {}).get("platform") == "iPhoneSimulator"
        and provenance.get("bundle", {}).get("embeddedSourceCommit") == source_commit
        and provenance.get("reviewFlags") == []
        and isinstance(dsym, dict) and dsym.get("uuidMatch") is True
        and dsym.get("bundled") is False
        and provenance.get("actualIPA") is False
    )
    check("appProvenanceAndDsym", provenance_ok, {
        "sourceBinding": provenance.get("sourceBinding"),
        "platform": provenance.get("bundle", {}).get("platform"),
        "reviewFlags": provenance.get("reviewFlags"),
        "externalDSYM": dsym,
        "memberCount": provenance.get("memberCount"),
        "inventorySHA256": provenance.get("inventorySHA256"),
    })

    base_summary = app_summary.get("base") or {}
    summary_ok = (
        app_summary.get("sourceCommit") == source_commit
        and app_summary.get("sourceBinding") == "embedded-match"
        and base_summary.get("sourceCommit") == source_commit
        and base_summary.get("reviewFlags") == []
        and base_summary.get("noticeLicenseComplete") is False
        and isinstance(base_summary.get("noticeCandidates"), list)
        and provenance.get("memberCount") == base_summary.get("memberCount")
        and app_summary.get("externalDSYM") == dsym
    )
    check("appEvidenceBinding", summary_ok, {
        "sourceCommit": app_summary.get("sourceCommit"),
        "sourceBinding": app_summary.get("sourceBinding"),
        "memberCount": base_summary.get("memberCount"),
        "reviewFlags": base_summary.get("reviewFlags"),
        "noticeCandidates": base_summary.get("noticeCandidates"),
    })

    # Optimized release-equivalent regression receipt.
    suites = regression.get("suites")
    suite_rows = {row.get("name"): row for row in suites} if isinstance(suites, list) else {}
    suites_ok = (
        regression.get("schema") == REGRESSION_SCHEMA
        and regression.get("sourceCommit") == source_commit
        and regression.get("passed") is True
        and regression.get("platform") == "darwin"
        and regression.get("skippedSuites") == []
        and set(suite_rows) == set(REQUIRED_SUITES)
        and all(
            row.get("status") == "passed"
            and row.get("compileExit") == 0 and row.get("runExit") == 0
            and row.get("markersMissing") == []
            and row.get("optimization") == ("-O" if row.get("kind") == "swift" else "-O2")
            for row in suite_rows.values()
        )
    )
    check("releaseEquivalentRegression", suites_ok, {
        "platform": regression.get("platform"),
        "swiftVersion": regression.get("swiftVersion"),
        "cppCompiler": regression.get("cppCompiler"),
        "suites": {name: {"status": row.get("status"), "durationMS": row.get("durationMS"),
                          "outputSHA256": row.get("outputSHA256")}
                   for name, row in sorted(suite_rows.items())},
    })

    # Actual bundle inspection.
    inspection = app_inspection
    bundle_ok = (
        not inspection["forbiddenContent"] and not inspection["symlinks"]
        and not inspection["secretHits"]
        and inspection["assetsCarPresent"] and inspection["infoPlistPresent"]
        and all(inspection["diagnosticMarkers"].values())
        and inspection["fileCount"] == provenance.get("memberCount")
        and inspection["logicalBytes"] == provenance.get("logicalBytes")
    )
    check("bundleHygieneAndDiagnostics", bundle_ok, {
        "fileCount": inspection["fileCount"],
        "logicalBytes": inspection["logicalBytes"],
        "forbiddenContent": inspection["forbiddenContent"],
        "symlinks": inspection["symlinks"],
        "secretHits": inspection["secretHits"],
        "secretPatterns": inspection["secretPatterns"],
        "diagnosticMarkers": inspection["diagnosticMarkers"],
        "diagnosticAnchors": inspection.get("diagnosticAnchors", {}),
        "assetsCarPresent": inspection["assetsCarPresent"],
        "infoPlistPresent": inspection["infoPlistPresent"],
    })

    notice_rows = []
    notices_ok = True
    for bundle_name, repo_path in REPO_NOTICE_MAP.items():
        repo_file = repo / repo_path
        app_file = Path(app).resolve() / bundle_name
        if not repo_file.is_file() or not app_file.is_file():
            notices_ok = False
            notice_rows.append({"path": bundle_name, "matched": False,
                                "reason": "missing source or bundle file"})
            continue
        repo_size, repo_hash = file_sha256(repo_file, 64 * 1024 * 1024)
        app_size, app_hash = file_sha256(app_file, 64 * 1024 * 1024)
        matched = (repo_size, repo_hash) == (app_size, app_hash)
        notices_ok = notices_ok and matched
        notice_rows.append({"path": bundle_name, "bytes": app_size, "sha256": app_hash,
                            "matched": matched})
    check("bundleNoticePreservation", notices_ok, notice_rows)

    passed = all(row["pass"] for row in checks.values())
    warnings = list(settings.get("warnings") or [])
    return {
        "schema": SCHEMA,
        "sourceCommit": source_commit,
        "scope": "release-equivalent NativeRC simulator build; unsigned; no IPA or device acceptance",
        "passed": passed,
        "protectionReadinessScopedPass": passed,
        "checks": checks,
        "summary": {
            "sourceCommit": source_commit,
            "bundlePlatform": provenance.get("bundle", {}).get("platform"),
            "bundleIdentifier": provenance.get("bundle", {}).get("identifier"),
            "fileCount": inspection["fileCount"],
            "logicalBytes": inspection["logicalBytes"],
            "inventorySHA256": provenance.get("inventorySHA256"),
            "externalDSYM": dsym,
            "abiManifestSHA256": preservation.get("abi", {}).get("manifestSHA256"),
            "regressionSuites": sorted(suite_rows),
            "diagnosticMarkers": inspection["diagnosticMarkers"],
            "diagnosticAnchors": inspection.get("diagnosticAnchors", {}),
            "noticeMemberCount": len(notice_rows),
        },
        "warnings": warnings,
        "limitations": [
            "NativeRC iphonesimulator build with CODE_SIGNING_ALLOWED=NO; not a signed device IPA.",
            "Release-equivalent regression covers optimized portable owner harnesses and the simulator build, not 60/120-minute physical-device stress.",
            "License/notice preservation does not complete third-party clearance; see preservation audit pendingLicenseReviews.",
            "Repository source is publicly readable; binary protection cannot prevent reverse engineering and no anti-decompilation guarantee is made.",
            "No freeze, archive or distribution was performed; release acceptance remains Batch 05 and separate Owner authorization.",
        ],
        "actualIPA": False,
        "releaseAccepted": False,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", type=Path, required=True)
    parser.add_argument("--app", type=Path, required=True)
    parser.add_argument("--app-evidence-dir", type=Path, required=True)
    parser.add_argument("--source-commit", required=True)
    parser.add_argument("--preservation", type=Path, required=True)
    parser.add_argument("--settings", type=Path, required=True)
    parser.add_argument("--regression", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    evidence = args.app_evidence_dir
    preservation = read_json(args.preservation)
    settings = read_json(args.settings)
    provenance = read_json(evidence / "base-provenance.json")
    app_summary = read_json(evidence / "summary.json")
    regression = read_json(args.regression)
    executable = provenance.get("bundle", {}).get("executable")
    require(isinstance(executable, str) and executable, "app executable name missing")
    inspection = inspect_app(args.app, executable)
    result = evaluate(args.repo, args.app, args.source_commit, preservation,
                      settings, provenance, app_summary, regression, inspection)
    with args.output.open("x", encoding="utf-8") as stream:
        json.dump(result, stream, sort_keys=True, ensure_ascii=False, indent=2)
        stream.write("\n")
    print(json.dumps({
        "passed": result["passed"],
        "checks": {name: row["pass"] for name, row in result["checks"].items()},
        "sourceCommit": result["sourceCommit"],
        "externalDSYM": result["summary"]["externalDSYM"],
        "fileCount": result["summary"]["fileCount"],
        "logicalBytes": result["summary"]["logicalBytes"],
        "warnings": result["warnings"],
        "actualIPA": False,
    }, sort_keys=True))
    raise SystemExit(0 if result["passed"] else 1)


if __name__ == "__main__":
    main()