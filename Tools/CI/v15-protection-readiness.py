#!/usr/bin/env python3
"""Scoped V15 protection readiness report for Batch 04 gate P4 (no IPA).

Binds one exact source commit across independent receipts produced in the same
job: the NativeRC simulator build evidence, effective settings audit,
preservation audit and optimized release-equivalent harness regression. It
then inspects the actual simulator app bundle for source/debug/credential
content, recomputes every member SHA-256 against the joined resource manifests,
preserved notices, external dSYM UUID parity and compiled diagnostic markers.

Audit remediation R85.1:
  * actual app member path/bytes/mode/SHA-256 are recomputed and matched to the
    provenance inventory, base census and joined manifest identity;
  * preservation checks must be the exact 15 required keys, all passing;
  * regression suites must be unique names/instances/evidence IDs with real
    captured stdout files whose bytes, digest, markers and last line verify;
  * JSON receipts reject duplicate keys and non-finite constants;
  * road runtime staging is an explicit optional receipt, never a silent skip.

This is a release-equivalent simulator readiness report. It does not claim a
signed device IPA, physical-device acceptance, complete third-party license
clearance or protection against reverse engineering of a public repository.
"""
from __future__ import annotations

import argparse
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import re
import stat
import sys

sys.dont_write_bytecode = True

SCHEMA = "nyc-v15-protection-readiness.v1"
PRESERVATION_SCHEMA = "nyc-v15-preservation-audit.v1"
SETTINGS_SCHEMA = "nyc-v15-release-settings.v1"
PROVENANCE_SCHEMA = "nyc-v15-app-provenance.v1"
REGRESSION_SCHEMA = "nyc-v15-release-equivalent-regression.v1"
ROAD_STAGING_SCHEMA = "nyc-v15-road-runtime-staging.v1"
CENSUS_SCHEMA = "nyc-v15-release-input-census.v1"
JOIN_SCHEMA = "nyc-v15-release-inventory-join.v1"
EMBEDDED_SCHEMA = "nyc-v15-embedded-regional-membership.v1"
ABI_MANIFEST_SCHEMA = "nyc-v15-c-abi-manifest.v1"
ROAD_BINDING_RUN = 48962103468
ROAD_ARTIFACT = "NYC-V15-Road-Runtime-Expanded"
ROAD_ROOT = "NativeWorld/V15RoadRuntime"
_road_spec = importlib.util.spec_from_file_location(
    "road_staging", Path(__file__).with_name("v15-road-runtime-staging.py"))
road_staging_tool = importlib.util.module_from_spec(_road_spec)
_road_spec.loader.exec_module(road_staging_tool)

ROAD_FAMILIES = ("electric-gt", "muscle-car", "supercar", "formula-car")
ROAD_MISSING_SCOPE = (
    "NativeWorld/V15RoadRuntime is absent from this app build",
    "four LOD2 road runtime families are absent: electric-gt, muscle-car, supercar, formula-car",
    "runtime option --nyc-v15-road-fleet and pickup trial model path remain disabled by default",
    "road runtime staging is optional for base simulator readiness and explicitly recorded, not silently skipped",
)

REQUIRED_SUITES = ("pedestrian", "mobility", "runtime", "checkpoint-v3", "traffic-native")
SUITE_SOURCES = {
    "pedestrian": [
        "Apps/NYC-iOS/NativeV8/NYCV12WorldAuthority.swift",
        "Apps/NYC-iOS/NativeV8/NYCV12ActorCheckpoint.swift",
        "Apps/NYC-iOS/NativeV8/NYCV12Pedestrians.swift",
        "Tests/Native/PedestrianHarness/main.swift",
    ],
    "mobility": [
        "Apps/NYC-iOS/NativeV8/NYCV10HUDLayout.swift",
        "Apps/NYC-iOS/NativeV8/NYCV10Mobility.swift",
        "Tests/Native/MobilityHarness/main.swift",
    ],
    "runtime": [
        "Apps/NYC-iOS/NativeV8/NYCV15CivicCourt.swift",
        "Apps/NYC-iOS/NativeV8/NYCV15Hospital.swift",
        "Apps/NYC-iOS/NativeV8/NYCV15Lodging.swift",
        "Apps/NYC-iOS/NativeV8/NYCV8Runtime.swift",
        "Apps/NYC-iOS/NativeV8/NYCV15RetailCatalog.swift",
        "Apps/NYC-iOS/NativeV8/NYCV15RetailSpace.swift",
        "Apps/NYC-iOS/NativeV8/NYCV15RetailMesh.swift",
        "Tests/Native/RuntimeHarness/main.swift",
    ],
    "checkpoint-v3": [
        "Apps/NYC-iOS/NativeV8/NYCV15CivicCourt.swift",
        "Apps/NYC-iOS/NativeV8/NYCV15Hospital.swift",
        "Apps/NYC-iOS/NativeV8/NYCV15Lodging.swift",
        "Apps/NYC-iOS/NativeV8/NYCV9Time.swift",
        "Apps/NYC-iOS/NativeV8/NYCV8Runtime.swift",
        "Apps/NYC-iOS/NativeV8/NYCV15RetailCatalog.swift",
        "Apps/NYC-iOS/NativeV8/NYCV15RetailSpace.swift",
        "Apps/NYC-iOS/NativeV8/NYCV15RetailMesh.swift",
        "Apps/NYC-iOS/NativeV8/NYCV12ActorCheckpoint.swift",
        "Apps/NYC-iOS/NativeV8/NYCV12CheckpointStore.swift",
        "Tests/Native/CheckpointV3Harness/main.swift",
    ],
    "traffic-native": [
        "Engine/Native/World/NYCTraffic.cpp",
        "Tests/Native/TrafficTests.cpp",
    ],
}
SUITE_DEPENDENCIES = {
    "pedestrian": [],
    "mobility": [],
    "runtime": [],
    "checkpoint-v3": [],
    "traffic-native": [
        "Engine/Native/Interop/NYCNativeCore.h",
        "Engine/Native/World/NYCV15RoadFleet.h",
    ],
}
SUITE_SPECS = {
    "pedestrian": ("swift", SUITE_SOURCES["pedestrian"],
                   ["V15_PEDESTRIAN_PARKED_SWEEP PASS"], "-O"),
    "mobility": ("swift", SUITE_SOURCES["mobility"],
                 ["V15 multi-road wheel parked indicators PASS"], "-O"),
    "runtime": ("swift", SUITE_SOURCES["runtime"],
                ["V15_TERMINAL_HEALTH_LIFECYCLE PASS"], "-O"),
    "checkpoint-v3": ("swift", SUITE_SOURCES["checkpoint-v3"],
                      ["V15_EXACT_RECOVERY_DISK PASS"], "-O"),
    "traffic-native": ("cpp", SUITE_SOURCES["traffic-native"],
                       ["V8 traffic bounded population, lane gap and distant eviction PASS"], "-O2"),
}
CI_KEYS = ("GITHUB_SHA", "GITHUB_REPOSITORY", "GITHUB_WORKFLOW", "GITHUB_JOB",
           "GITHUB_RUN_ID", "GITHUB_RUN_NUMBER", "GITHUB_RUN_ATTEMPT",
           "GITHUB_EVENT_NAME", "GITHUB_SERVER_URL", "RUNNER_OS", "RUNNER_ARCH",
           "ImageOS")
REQUIRED_PRESERVATION_CHECKS = (
    "abiBridgingHeader",
    "abiHeaderHygiene",
    "abiManifestExact",
    "abiSwiftImport",
    "abiSymbolsLinked",
    "diagnosticsReleaseSettings",
    "diagnosticsSourcesPresent",
    "licenseAssetLockRecords",
    "licenseNoticesExact",
    "licensePackageClosure",
    "reflectionBridgeHandlers",
    "reflectionDebugGuards",
    "reflectionDebugOnlyExcluded",
    "reflectionNoStringLookup",
    "reflectionObjcAndSelectors",
)
# The P2 producer serializes successful diagnostic detail as either a
# textual explanation or a named JSON object, not as a universal string.
# Keep the successful receipt schema exact; nested collections are evidence,
# and must not be flattened or replaced with a generic PASS message.
PRESERVATION_TEXT_DETAILS = {
    "abiBridgingHeader": "Engine/Native/Interop/NYCNativeCore.h",
    "abiHeaderHygiene": "fixed-width LP64 C ABI header",
    "reflectionNoStringLookup": "no NSClassFromString/NSSelectorFromString/KVC sites",
}
PRESERVATION_OBJECT_DETAILS = {
    "abiManifestExact": {"manifestSHA256", "generatedSHA256", "headerSHA256"},
    "abiSwiftImport": {"silgenNames", "unresolved"},
    "abiSymbolsLinked": {"functions", "structs", "enums", "compiler"},
    "diagnosticsReleaseSettings": {"Release", "NativeRC"},
    "diagnosticsSourcesPresent": {"required", "markers"},
    "licenseAssetLockRecords": {"explicitLicenseFields", "baseline", "licenseValues",
                                "locksWithoutExplicitLicenseField"},
    "licenseNoticesExact": {"appVerified", "threeLicenseVersion", "memberCount",
                             "pinnedNotices", "observedNoticeIdentities"},
    "licensePackageClosure": {"production", "developmentEntries"},
    "reflectionBridgeHandlers": {"registered", "production", "inCity", "occurrences"},
    "reflectionDebugGuards": {"observed", "allowlist"},
    "reflectionDebugOnlyExcluded": {"debugOnlySources", "releaseConditions"},
    "reflectionObjcAndSelectors": {"objcClasses", "objcMembers", "selectors", "unresolved"},
}
PRESERVATION_DETAIL_MAX_BYTES = 65536
PRESERVATION_DETAIL_MAX_DEPTH = 8
PRESERVATION_DETAIL_MAX_NODES = 8192

REQUIRED_READINESS_CHECKS = (
    "releaseEquivalentSettings",
    "preservationAudit",
    "appProvenanceAndDsym",
    "appResourceManifestIntegrity",
    "appEvidenceBinding",
    "releaseEquivalentRegression",
    "bundleHygieneAndDiagnostics",
    "bundleNoticePreservation",
    "roadRuntimeStagingRecorded",
)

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


def canonical_sha256(value):
    material = json.dumps(value, sort_keys=True, separators=(",", ":"),
                          ensure_ascii=False, allow_nan=False).encode("utf-8")
    return hashlib.sha256(material).hexdigest()


def identity_sha256(rows):
    material = json.dumps(rows, ensure_ascii=False, separators=(",", ":"),
                          allow_nan=False).encode("utf-8")
    return hashlib.sha256(material).hexdigest()


def is_digest(value, length=64):
    return (isinstance(value, str) and len(value) == length
            and re.fullmatch(r"[0-9a-f]+", value) is not None)


def unique_pairs(pairs):
    result = {}
    for key, value in pairs:
        require(key not in result, "duplicate JSON key: " + key)
        result[key] = value
    return result


def reject_constant(value):
    raise ValueError("non-finite JSON constant: " + value)


def read_json(path, limit=64 * 1024 * 1024):
    path = Path(path)
    require(path.is_file() and not path.is_symlink(), "regular JSON required: " + str(path))
    size = path.stat().st_size
    require(0 < size <= limit, "JSON extent invalid: " + str(path))
    return json.loads(path.read_bytes(), object_pairs_hook=unique_pairs,
                      parse_constant=reject_constant)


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


def measure_file(path):
    """Return (bytes, mode, sha256, secret-pattern hits) in one streaming pass."""
    path = Path(path)
    before = path.lstat()
    require(stat.S_ISREG(before.st_mode) and not stat.S_ISLNK(before.st_mode),
            "regular member required: " + str(path))
    fd = os.open(path, os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0))
    digest = hashlib.sha256()
    hits = set()
    overlap = 128
    tail = b""
    count = 0
    with os.fdopen(fd, "rb") as stream:
        while True:
            chunk = stream.read(2 * 1024 * 1024)
            if not chunk:
                break
            count += len(chunk)
            digest.update(chunk)
            window = tail + chunk
            for match in COMBINED_SECRET.finditer(window):
                index = match.lastindex
                if index is not None and 0 <= index - 1 < len(SECRET_PATTERNS):
                    hits.add(SECRET_PATTERNS[index - 1][0])
            tail = window[-overlap:]
    after = path.lstat()
    require((after.st_dev, after.st_ino, after.st_size, after.st_mtime_ns) ==
            (before.st_dev, before.st_ino, before.st_size, before.st_mtime_ns),
            "member changed during inspection: " + str(path))
    require(count == before.st_size, "member size changed: " + str(path))
    return count, stat.S_IMODE(before.st_mode), digest.hexdigest(), sorted(hits)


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
        size, mode, sha, hits = measure_file(path)
        files.append({"path": relative, "bytes": size, "mode": mode, "sha256": sha})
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
        if hits:
            secret_hits.append({"path": relative, "patterns": hits})
    files.sort(key=lambda row: row["path"])
    identity_rows = [[row["path"], row["bytes"], row["sha256"]] for row in files]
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
        "inventorySHA256": canonical_sha256(files),
        "memberIdentitySHA256": identity_sha256(identity_rows),
        "symlinks": symlinks,
        "forbiddenContent": forbidden,
        "secretHits": secret_hits,
        "secretPatterns": [name for name, _ in SECRET_PATTERNS],
        "diagnosticMarkers": marker_presence,
        "diagnosticAnchors": anchor_details,
        "assetsCarPresent": (app / "Assets.car").is_file(),
        "infoPlistPresent": (app / "Info.plist").is_file(),
    }


def bounded_preservation_detail(detail):
    """Validate a finite JSON detail tree before canonical serialization.

    The producer uses strings, integers, booleans, lists, and objects. Empty
    nested lists are legitimate (for example a clean unresolved-symbol list).
    No object coercion or lossy stringification is allowed.
    """
    pending = [(detail, 0)]
    nodes = 0
    while pending:
        value, depth = pending.pop()
        nodes += 1
        if nodes > PRESERVATION_DETAIL_MAX_NODES or depth > PRESERVATION_DETAIL_MAX_DEPTH:
            return False
        if type(value) is dict:
            for key, item in value.items():
                if type(key) is not str or not key or len(key) > 4096:
                    return False
                pending.append((item, depth + 1))
        elif type(value) is list:
            pending.extend((item, depth + 1) for item in value)
        elif type(value) is str:
            if len(value) > 4096:
                return False
        elif type(value) is int:
            if abs(value) > (1 << 63) - 1:
                return False
        elif type(value) is not bool:
            return False
    try:
        data = json.dumps(detail, ensure_ascii=False, sort_keys=True,
                          separators=(",", ":"), allow_nan=False).encode("utf-8")
        return 0 < len(data) <= PRESERVATION_DETAIL_MAX_BYTES
    except (TypeError, ValueError, UnicodeError, OverflowError, RecursionError):
        return False


def preservation_errors(repo, source_commit, preservation):
    errors = []
    if preservation.get("schema") != PRESERVATION_SCHEMA:
        errors.append("preservation schema")
    if preservation.get("sourceCommit") != source_commit:
        errors.append("preservation sourceCommit")
    if preservation.get("passed") is not True:
        errors.append("preservation passed flag")
    if preservation.get("actualIPA") is not False or preservation.get("releaseAccepted") is not False:
        errors.append("preservation scope flags")
    checks = preservation.get("checks")
    if not isinstance(checks, dict):
        errors.append("preservation checks must be object")
        checks = {}
    keys = list(checks.keys())
    if len(keys) != len(set(keys)):
        errors.append("preservation duplicate check keys")
    if set(keys) != set(REQUIRED_PRESERVATION_CHECKS) or len(keys) != len(REQUIRED_PRESERVATION_CHECKS):
        missing = sorted(set(REQUIRED_PRESERVATION_CHECKS) - set(keys))
        extra = sorted(set(keys) - set(REQUIRED_PRESERVATION_CHECKS))
        errors.append("preservation required check set mismatch missing=%s extra=%s" %
                      (missing, extra))
    for name in REQUIRED_PRESERVATION_CHECKS:
        row = checks.get(name)
        if not isinstance(row, dict):
            errors.append("preservation check %s missing object" % name)
            continue
        if set(row.keys()) != {"pass", "detail"}:
            errors.append("preservation check %s keys" % name)
        if type(row.get("pass")) is not bool or row.get("pass") is not True:
            errors.append("preservation check %s did not pass" % name)
        detail = row.get("detail")
        if not bounded_preservation_detail(detail):
            errors.append("preservation check %s detail extent" % name)
            continue
        if name in PRESERVATION_TEXT_DETAILS:
            if detail != PRESERVATION_TEXT_DETAILS[name]:
                errors.append("preservation check %s text detail" % name)
        elif type(detail) is not dict or set(detail) != PRESERVATION_OBJECT_DETAILS[name]:
            errors.append("preservation check %s structured detail keys" % name)
    abi = preservation.get("abi")
    if not isinstance(abi, dict):
        errors.append("preservation abi missing")
        return errors
    manifest_path = repo / "Tools" / "CI" / "v15-abi-manifest.json"
    header_path = repo / "Engine" / "Native" / "Interop" / "NYCNativeCore.h"
    if not manifest_path.is_file() or manifest_path.is_symlink():
        errors.append("repo ABI manifest missing")
        return errors
    if not header_path.is_file() or header_path.is_symlink():
        errors.append("repo ABI header missing")
        return errors
    try:
        manifest = read_json(manifest_path)
    except Exception as error:
        errors.append("repo ABI manifest invalid: %s" % error)
        return errors
    manifest_sha = canonical_sha256(manifest)
    _, header_sha = file_sha256(header_path, 64 * 1024 * 1024)
    if manifest.get("schema") != ABI_MANIFEST_SCHEMA:
        errors.append("repo ABI manifest schema")
    if manifest.get("header") != "Engine/Native/Interop/NYCNativeCore.h":
        errors.append("repo ABI manifest header path")
    if manifest.get("headerSHA256") != header_sha:
        errors.append("repo ABI manifest header digest")
    if abi.get("manifestPath") != "Tools/CI/v15-abi-manifest.json":
        errors.append("preservation ABI manifest path")
    if abi.get("manifestSHA256") != manifest_sha:
        errors.append("preservation ABI manifest digest recompute")
    if abi.get("headerSHA256") != header_sha:
        errors.append("preservation ABI header digest recompute")
    counts = {"structCount": len(manifest.get("structs", {})),
              "enumCount": len(manifest.get("enums", {})),
              "functionCount": len(manifest.get("functions", []))}
    for key, value in counts.items():
        if abi.get(key) != value or type(abi.get(key)) is not int:
            errors.append("preservation ABI %s" % key)
    # Bind the duplicated detail values back to the actual repository pins,
    # not just to the overall audit passed flag.
    manifest_row = checks.get("abiManifestExact")
    manifest_detail = manifest_row.get("detail") if isinstance(manifest_row, dict) else None
    if manifest_detail != {"manifestSHA256": manifest_sha, "generatedSHA256": manifest_sha,
                            "headerSHA256": header_sha}:
        errors.append("preservation manifest detail differs from actual pins")
    symbols_row = checks.get("abiSymbolsLinked")
    symbols_detail = symbols_row.get("detail") if isinstance(symbols_row, dict) else None
    if (not isinstance(symbols_detail, dict)
            or any(type(symbols_detail.get(key)) is not int or symbols_detail.get(key) != counts[count]
                   for key, count in (("structs", "structCount"), ("enums", "enumCount"),
                                      ("functions", "functionCount")))
            or not isinstance(symbols_detail.get("compiler"), str)
            or not symbols_detail.get("compiler")):
        errors.append("preservation ABI symbols detail differs from actual counts")
    return errors


def validate_manifest_chain(repo, source_commit, evidence, provenance, app_summary,
                            inspection):
    """Rebind actual bytes to provenance, base census, joined manifest and summary."""
    errors = []
    evidence = evidence if isinstance(evidence, dict) else {}
    census = evidence.get("census")
    embedded = evidence.get("embedded")
    joined = evidence.get("joined")
    if not isinstance(census, dict) or not isinstance(embedded, dict) or not isinstance(joined, dict):
        return ["joined resource evidence missing"]

    actual_rows = inspection.get("files") or []
    actual_identity = [[row.get("path"), row.get("bytes"), row.get("sha256")]
                       for row in actual_rows if isinstance(row, dict)]
    if actual_identity != sorted(actual_identity, key=lambda row: str(row[0])):
        errors.append("actual member rows not sorted")
    if len({row[0] for row in actual_identity}) != len(actual_identity):
        errors.append("actual member path duplicate")

    members = provenance.get("members")
    if not isinstance(members, list) or not members:
        errors.append("provenance members missing")
        members = []
    if members != actual_rows:
        errors.append("actual app members differ from provenance path/bytes/mode/sha256")
    if provenance.get("memberCount") != len(actual_rows) or provenance.get("logicalBytes") != inspection.get("logicalBytes"):
        errors.append("provenance counts differ from actual app")
    if provenance.get("inventorySHA256") != canonical_sha256(members):
        errors.append("provenance inventorySHA256 recompute")
    if provenance.get("inventorySHA256") != inspection.get("inventorySHA256"):
        errors.append("actual app inventory digest differs from provenance")

    census_files = census.get("files")
    if not isinstance(census_files, list) or not census_files:
        errors.append("census files missing")
        census_files = []
    census_identity = []
    for row in census_files:
        if not isinstance(row, dict):
            errors.append("census row malformed")
            continue
        census_identity.append([row.get("path"), row.get("logicalBytes"), row.get("sha256")])
    census_identity.sort(key=lambda row: str(row[0]))
    if census_identity != actual_identity:
        errors.append("census path/logicalBytes/sha256 differ from actual app")
    if len({row[0] for row in census_identity}) != len(census_identity):
        errors.append("census duplicate member path")
    computed_identity = identity_sha256(actual_identity)
    if census.get("inputIdentitySHA256") != computed_identity:
        errors.append("census inputIdentitySHA256 recompute")
    if census.get("inputFiles") != len(actual_rows) or census.get("logicalBytes") != inspection.get("logicalBytes"):
        errors.append("census counts differ from actual app")
    if inspection.get("memberIdentitySHA256") != computed_identity:
        errors.append("actual member identity digest mismatch")

    if census.get("schema") != CENSUS_SCHEMA:
        errors.append("census schema")
    if census.get("prefix") != "Payload/VeilLinkNYC.app/":
        errors.append("census prefix")
    if census.get("actualIPA") is not False or census.get("releaseAccepted") is not False:
        errors.append("census scope flags")
    if census.get("targetBytes") != 500_000_000:
        errors.append("census targetBytes")
    modeled = census.get("modeledZIP")
    if not isinstance(modeled, dict):
        errors.append("census modeledZIP missing")
    else:
        try:
            archive = modeled["archiveBytes"]
            require(modeled["localBytes"] + modeled["centralBytes"] + modeled["endBytes"] == archive,
                    "zip parts")
            require(archive == joined.get("modeledArchiveBytes"), "zip joined pin")
            require(census.get("modeledMarginBytes") == 500_000_000 - archive, "zip margin")
            require(census.get("modeledBelowTarget") is (archive < 500_000_000), "zip below target")
        except Exception as error:
            errors.append("census ZIP arithmetic: %s" % error)

    census_sha = canonical_sha256(census)
    provenance_sha = canonical_sha256(provenance)
    if joined.get("schema") != JOIN_SCHEMA or joined.get("sourceCommit") != source_commit:
        errors.append("joined schema/source binding")
    if provenance.get("schema") != PROVENANCE_SCHEMA or provenance.get("sourceCommit") != source_commit:
        errors.append("provenance schema/source binding")
    if joined.get("sourceBinding") != "embedded-match" or provenance.get("sourceBinding") != "embedded-match":
        errors.append("joined source binding")
    if joined.get("censusSHA256") != census_sha:
        errors.append("joined censusSHA256 recompute")
    if joined.get("provenanceSHA256") != provenance_sha:
        errors.append("joined provenanceSHA256 recompute")
    if joined.get("memberIdentitySHA256") != computed_identity:
        errors.append("joined memberIdentitySHA256 recompute")
    if joined.get("memberCount") != len(actual_rows) or joined.get("logicalBytes") != inspection.get("logicalBytes"):
        errors.append("joined counts differ from actual app")
    if joined.get("actualIPA") is not False or joined.get("releaseAccepted") is not False:
        errors.append("joined scope flags")
    if joined.get("reviewFlags") != [] or provenance.get("reviewFlags") != []:
        errors.append("manifest review flags")

    base_summary = app_summary.get("base") if isinstance(app_summary, dict) else None
    if base_summary != joined:
        errors.append("summary.base is not exact joined manifest")
    if app_summary.get("sourceCommit") != source_commit:
        errors.append("summary sourceCommit")
    if app_summary.get("sourceBinding") != "embedded-match":
        errors.append("summary sourceBinding")
    if app_summary.get("base", {}).get("sourceCommit") != source_commit:
        errors.append("summary base sourceCommit")
    if app_summary.get("base", {}).get("reviewFlags") != []:
        errors.append("summary base reviewFlags")
    if app_summary.get("base", {}).get("noticeLicenseComplete") is not False:
        errors.append("summary noticeLicenseComplete honesty")
    if not isinstance(app_summary.get("base", {}).get("noticeCandidates"), list):
        errors.append("summary noticeCandidates")
    if provenance.get("memberCount") != app_summary.get("base", {}).get("memberCount"):
        errors.append("summary/provenance memberCount")
    if app_summary.get("externalDSYM") != provenance.get("externalDSYM"):
        errors.append("summary externalDSYM binding")

    if embedded.get("schema") != EMBEDDED_SCHEMA:
        errors.append("embedded regional schema")
    if embedded.get("root") != "NativeWorld/V15RegionalCandidate":
        errors.append("embedded regional root")
    if embedded.get("exactSourceMembership") is not True or embedded.get("bundledInSimulatorApp") is not True:
        errors.append("embedded regional membership flags")
    if embedded.get("actualIPA") is not False or embedded.get("releaseAccepted") is not False:
        errors.append("embedded regional scope flags")
    prefix = "NativeWorld/V15RegionalCandidate/"
    region_rows = [{"path": row["path"][len(prefix):], "bytes": row["bytes"],
                    "sha256": row["sha256"]}
                   for row in actual_rows if row["path"].startswith(prefix)]
    if embedded.get("memberCount") != len(region_rows):
        errors.append("embedded regional member count")
    if embedded.get("logicalBytes") != sum(row["bytes"] for row in region_rows):
        errors.append("embedded regional logical bytes")
    if embedded.get("inventorySHA256") != canonical_sha256(region_rows):
        errors.append("embedded regional inventory digest recompute")
    return errors


def regression_errors(repo, source_commit, regression, output_dir):
    errors = []
    if regression.get("schema") != REGRESSION_SCHEMA:
        errors.append("regression schema")
    if regression.get("sourceCommit") != source_commit:
        errors.append("regression sourceCommit")
    execution_id = regression.get("executionID")
    if not is_digest(execution_id):
        errors.append("regression executionID digest")
    if regression.get("instanceExecutionID") != execution_id:
        errors.append("regression instanceExecutionID mismatch")
    if regression.get("passed") is not True:
        errors.append("regression passed flag")
    if regression.get("platform") != "darwin":
        errors.append("regression platform")
    if regression.get("skippedSuites") != []:
        errors.append("regression skipped suites not empty")
    if regression.get("optimization") != {"swift": "-O", "cpp": "-O2"}:
        errors.append("regression optimization map")
    if regression.get("actualIPA") is not False or regression.get("releaseAccepted") is not False:
        errors.append("regression scope flags")
    swift_version = regression.get("swiftVersion")
    cpp_compiler = regression.get("cppCompiler")
    if not isinstance(swift_version, str) or not swift_version or swift_version in ("unknown", "unavailable"):
        errors.append("regression swift compiler identity")
    if not isinstance(cpp_compiler, str) or not cpp_compiler or cpp_compiler in ("unknown", "unavailable"):
        errors.append("regression C++ compiler identity")

    environment = regression.get("executionEnvironment")
    if not isinstance(environment, dict):
        errors.append("regression executionEnvironment missing")
    else:
        if environment.get("platform") != "darwin":
            errors.append("regression environment platform")
        if not isinstance(environment.get("machine"), str) or not environment.get("machine"):
            errors.append("regression environment machine")
        if not isinstance(environment.get("pythonVersion"), str) or not environment.get("pythonVersion"):
            errors.append("regression environment python")
        ci = environment.get("ci")
        if not isinstance(ci, dict):
            errors.append("regression CI environment missing")
        else:
            if set(ci.keys()) != set(CI_KEYS):
                errors.append("regression CI environment keys")
            for key in CI_KEYS:
                if not isinstance(ci.get(key), str) or not ci.get(key):
                    errors.append("regression CI environment %s empty" % key)
            if ci.get("GITHUB_SHA") != source_commit:
                errors.append("regression CI GITHUB_SHA")
            if ci.get("GITHUB_REPOSITORY") != "Righteous1776/VeilLink-NYC":
                errors.append("regression CI repository")
            if ci.get("GITHUB_SERVER_URL") != "https://github.com":
                errors.append("regression CI server")
            for key in ("GITHUB_RUN_ID", "GITHUB_RUN_NUMBER", "GITHUB_RUN_ATTEMPT"):
                if re.fullmatch(r"[0-9]+", str(ci.get(key, ""))) is None:
                    errors.append("regression CI %s" % key)
            if ci.get("RUNNER_OS") != "macOS":
                errors.append("regression CI runner OS")
            if ci.get("RUNNER_ARCH") not in ("ARM64", "X64"):
                errors.append("regression CI runner arch")

    output_dir = Path(output_dir) if output_dir is not None else None
    if (output_dir is None or not output_dir.is_dir() or output_dir.is_symlink()
            or regression.get("outputsDirectory") != output_dir.name):
        errors.append("regression outputs directory missing or misbound")

    suites = regression.get("suites")
    if not isinstance(suites, list):
        errors.append("regression suites not list")
        suites = []
    names = [row.get("name") if isinstance(row, dict) else None for row in suites]
    if len(suites) != len(REQUIRED_SUITES) or names != list(REQUIRED_SUITES):
        errors.append("regression suite names must be exact unique ordered list")
    seen_names = set()
    seen_instances = set()
    seen_evidence = set()
    seen_outputs = set()
    seen_output_hashes = set()
    expected_output_files = set()
    for row in suites:
        if not isinstance(row, dict):
            errors.append("regression suite row malformed")
            continue
        name = row.get("name")
        if name not in SUITE_SPECS:
            continue
        if name in seen_names:
            errors.append("duplicate regression suite name: %s" % name)
        seen_names.add(name)
        kind, sources, markers, optimization = SUITE_SPECS[name]
        if row.get("kind") != kind:
            errors.append("%s kind" % name)
        if row.get("sources") != sources:
            errors.append("%s source list" % name)
        if row.get("markersRequired") != markers:
            errors.append("%s required markers" % name)
        if row.get("optimization") != optimization:
            errors.append("%s optimization" % name)
        if row.get("status") != "passed":
            errors.append("%s status" % name)
        if row.get("compileExit") != 0 or row.get("runExit") != 0:
            errors.append("%s exit codes" % name)
        if row.get("markersMissing") != []:
            errors.append("%s markersMissing" % name)
        compiler = row.get("compiler")
        if not isinstance(compiler, str) or not compiler or compiler in ("unknown", "unavailable"):
            errors.append("%s compiler identity" % name)
        duration = row.get("durationMS")
        if type(duration) is not int or duration < 0:
            errors.append("%s durationMS" % name)
        instance_id = row.get("instanceID")
        expected_instance = hashlib.sha256(
            ((execution_id or "") + ":" + name).encode("utf-8")).hexdigest()[:32]
        if not is_digest(instance_id, 32) or instance_id != expected_instance:
            errors.append("%s instanceID recompute" % name)
        if instance_id in seen_instances:
            errors.append("%s duplicate instanceID" % name)
        seen_instances.add(instance_id)
        output_file = row.get("outputFile")
        if output_file != name + ".stdout":
            errors.append("%s outputFile path" % name)
        if output_file in seen_outputs:
            errors.append("%s duplicate outputFile" % name)
        seen_outputs.add(output_file)
        expected_output_files.add(name + ".stdout")

        source_hashes = row.get("sourceHashes")
        recomputed_hashes = {}
        expected_inputs = list(sources) + list(SUITE_DEPENDENCIES[name])
        for source in expected_inputs:
            repo_source = Path(repo) / source
            if not repo_source.is_file() or repo_source.is_symlink():
                errors.append("%s repo source missing: %s" % (name, source))
                continue
            _, digest = file_sha256(repo_source)
            recomputed_hashes[source] = digest
        if source_hashes != recomputed_hashes or set(recomputed_hashes.keys()) != set(expected_inputs):
            errors.append("%s sourceHashes differ from repo" % name)

        raw = b""
        if output_dir is not None:
            output_path = output_dir / (name + ".stdout")
            if not output_path.is_file() or output_path.is_symlink():
                errors.append("%s captured output missing" % name)
            else:
                raw = output_path.read_bytes()
        try:
            output_text = raw.decode("utf-8")
        except UnicodeDecodeError:
            errors.append("%s captured output not UTF-8" % name)
            output_text = ""
        actual_bytes = len(raw)
        actual_sha = hashlib.sha256(raw).hexdigest()
        if row.get("outputBytes") != actual_bytes:
            errors.append("%s outputBytes differ from file" % name)
        if row.get("outputSHA256") != actual_sha or not is_digest(row.get("outputSHA256")):
            errors.append("%s outputSHA256 differ from file" % name)
        if any(marker not in output_text for marker in markers):
            errors.append("%s required markers absent from captured output" % name)
        lines = [line for line in output_text.strip().splitlines() if line.strip()]
        computed_last = lines[-1][:240] if lines else ""
        if row.get("lastLine") != computed_last:
            errors.append("%s lastLine differ from captured output" % name)
        evidence_id = row.get("evidenceID")
        material = {
            "sourceCommit": source_commit,
            "executionID": execution_id,
            "instanceID": instance_id,
            "name": name,
            "kind": kind,
            "sources": sources,
            "sourceHashes": recomputed_hashes,
            "compiler": compiler,
            "optimization": optimization,
            "compileExit": 0,
            "runExit": 0,
            "outputFile": name + ".stdout",
            "outputBytes": actual_bytes,
            "outputSHA256": actual_sha,
            "markersRequired": markers,
            "markersMissing": [],
            "lastLine": computed_last,
            "durationMS": duration,
            "status": "passed",
        }
        recomputed_evidence = canonical_sha256(material)
        if not is_digest(evidence_id) or evidence_id != recomputed_evidence:
            errors.append("%s evidenceID recompute" % name)
        if evidence_id in seen_evidence:
            errors.append("%s duplicate evidenceID" % name)
        seen_evidence.add(evidence_id)
        if actual_sha in seen_output_hashes:
            errors.append("%s duplicate outputSHA256" % name)
        seen_output_hashes.add(actual_sha)

    if output_dir is not None and output_dir.is_dir() and not output_dir.is_symlink():
        present_files = {path.name for path in output_dir.iterdir()}
        if present_files != expected_output_files:
            errors.append("regression output directory contains missing or extra files")
    return errors


def road_errors(road_staging, source_commit, inspection, repo=None):
    errors = []
    if not isinstance(road_staging, dict):
        return ["road staging receipt missing"]
    if road_staging.get("schema") != ROAD_STAGING_SCHEMA:
        errors.append("road staging schema")
    if road_staging.get("sourceCommit") != source_commit:
        errors.append("road staging sourceCommit")
    rebuilt = road_staging.get("artifactName") == road_staging_tool.REBUILT_ARTIFACT
    if rebuilt:
        try:
            road_staging_tool.validate_rebuilt_identity(road_staging, source_commit, repo)
        except (ValueError, OSError, KeyError, TypeError) as error:
            errors.append("rebuilt road staging provenance: " + str(error))
        app_check = road_staging.get("appVerification")
        if not isinstance(app_check, dict) or app_check.get("attempted") is not True or \
                app_check.get("passed") is not True or app_check.get("verifierExit") != 0 or \
                not is_digest(app_check.get("verifierOutputSHA256"), 64):
            errors.append("rebuilt road app verifier receipt")
        if road_staging.get("phase") != "finalized":
            errors.append("rebuilt road staging phase")
    else:
        if road_staging.get("bindingRun") != ROAD_BINDING_RUN:
            errors.append("road staging binding run")
        if road_staging.get("artifactName") != ROAD_ARTIFACT:
            errors.append("road staging artifact name")
        if "rebuild" in road_staging:
            errors.append("legacy receipt contains rebuilt evidence")
    if road_staging.get("optionalRuntimePack") is not True:
        errors.append("road staging optional classification")
    if road_staging.get("requiredForBaseAcceptance") is not False:
        errors.append("road staging requiredForBaseAcceptance must be explicit false")
    if road_staging.get("silentSkip") is not False:
        errors.append("road staging silentSkip must be false")
    if road_staging.get("actualIPA") is not False or road_staging.get("releaseAccepted") is not False:
        errors.append("road staging scope flags")
    status = road_staging.get("status")
    reason = road_staging.get("reason")
    if status not in ("staged-verified", "optional-absent"):
        errors.append("road staging status")
    probe = road_staging.get("probe")
    if not isinstance(probe, dict) or probe.get("apiOk") is not True:
        errors.append("road staging probe/api status")
        probe = {}
    matching = probe.get("matchingCount")
    if type(matching) is not int or matching < 0:
        errors.append("road staging matchingCount")
    app_membership = road_staging.get("appMembership")
    if not isinstance(app_membership, dict) or app_membership.get("verified") is not True:
        errors.append("road staging app membership receipt")
        app_membership = {}
    road_rows = [row for row in inspection.get("files", [])
                 if row.get("path", "").startswith(ROAD_ROOT + "/")]
    if status == "optional-absent":
        if reason not in ("artifact-expired", "artifact-not-present-in-run"):
            errors.append("road staging absent reason")
        if matching == 1:
            if probe.get("expired") is not True:
                errors.append("road staging expired flag for absent artifact")
            if not is_digest(str(probe.get("archiveId") or probe.get("artifactId") or ""), 64) and type(probe.get("artifactId")) is not int:
                errors.append("road staging unrelated artifact id")
        elif matching != 0:
            errors.append("road staging absent matchingCount must be 0 or 1")
        if road_staging.get("verification") is not None:
            errors.append("road staging absent verification must be null")
        if app_membership.get("presentInApp") is not False:
            errors.append("road staging absent presentInApp")
        if app_membership.get("memberCount") != 0 or app_membership.get("logicalBytes") != 0:
            errors.append("road staging absent app counts")
        if app_membership.get("inventorySHA256") is not None:
            errors.append("road staging absent inventorySHA256")
        if road_rows:
            errors.append("road staging says absent but app contains road runtime members")
        if road_staging.get("missingScope") != list(ROAD_MISSING_SCOPE):
            errors.append("road staging absent missingScope must explicitly record full scope")
        if not isinstance(road_staging.get("scopeImpact"), str) or len(road_staging.get("scopeImpact", "")) < 20:
            errors.append("road staging absent scopeImpact")
    elif status == "staged-verified":
        if reason != ("same-workflow-rebuilt" if rebuilt else "verified"):
            errors.append("road staging verified reason")
        if matching != 1 or probe.get("expired") is not False:
            errors.append("road staging verified probe state")
        if type(probe.get("artifactId")) is not int or probe.get("artifactId", 0) <= 0:
            errors.append("road staging verified artifactId")
        verification = road_staging.get("verification")
        if not isinstance(verification, dict) or verification.get("attempted") is not True \
                or verification.get("passed") is not True or verification.get("verifierExit") != 0:
            errors.append("road staging verified verifier receipt")
        if app_membership.get("presentInApp") is not True:
            errors.append("road staging verified presentInApp")
        if not road_rows:
            errors.append("road staging verified but app road members absent")
        rows = [{"path": row["path"][len(ROAD_ROOT) + 1:], "bytes": row["bytes"],
                 "sha256": row["sha256"]} for row in road_rows]
        rows.sort(key=lambda row: row["path"])
        if app_membership.get("memberCount") != len(rows) or app_membership.get("logicalBytes") != sum(row["bytes"] for row in rows):
            errors.append("road staging verified app counts")
        if app_membership.get("inventorySHA256") != canonical_sha256(rows):
            errors.append("road staging verified app inventory digest")
        if road_staging.get("missingScope") != []:
            errors.append("road staging verified missingScope must be empty")
        if rebuilt:
            actual = road_staging_tool.inventory_summary(rows)
            if road_staging.get("stagedInventory") != actual:
                errors.append("rebuilt staged inventory mismatch")
            if app_membership.get("expectedRoot") != ROAD_ROOT:
                errors.append("rebuilt road app root")
    return errors


def evaluate(repo, app, source_commit, preservation, settings, provenance,
             app_summary, regression, app_inspection, *, evidence=None,
             regression_output_dir=None, road_staging=None):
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

    # Preservation audit receipt (P2): exact 15 required keys, recomputed ABI pins.
    p_errors = preservation_errors(repo, source_commit, preservation)
    preservation_checks = preservation.get("checks")
    check("preservationAudit", not p_errors, {
        "passed": preservation.get("passed"),
        "checkCount": len(preservation_checks) if isinstance(preservation_checks, dict) else 0,
        "requiredCheckCount": len(REQUIRED_PRESERVATION_CHECKS),
        "abiManifestSHA256": preservation.get("abi", {}).get("manifestSHA256"),
        "abiHeaderSHA256": preservation.get("abi", {}).get("headerSHA256"),
        "abiCounts": {key: preservation.get("abi", {}).get(key)
                      for key in ("structCount", "enumCount", "functionCount")},
        "noticeLicenseComplete": preservation.get("license", {}).get(
            "staticMembership", {}).get("noticeLicenseComplete"),
        "errors": p_errors[:12],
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
        and provenance.get("releaseAccepted") is False
    )
    check("appProvenanceAndDsym", provenance_ok, {
        "sourceBinding": provenance.get("sourceBinding"),
        "platform": provenance.get("bundle", {}).get("platform"),
        "reviewFlags": provenance.get("reviewFlags"),
        "externalDSYM": dsym,
        "memberCount": provenance.get("memberCount"),
        "inventorySHA256": provenance.get("inventorySHA256"),
    })

    manifest_errors = validate_manifest_chain(
        repo, source_commit, evidence, provenance, app_summary, app_inspection)
    check("appResourceManifestIntegrity", not manifest_errors, {
        "actualMemberCount": app_inspection.get("fileCount"),
        "actualLogicalBytes": app_inspection.get("logicalBytes"),
        "recomputedInventorySHA256": app_inspection.get("inventorySHA256"),
        "recomputedMemberIdentitySHA256": app_inspection.get("memberIdentitySHA256"),
        "provenanceInventorySHA256": provenance.get("inventorySHA256"),
        "joinedCensusSHA256": (evidence or {}).get("joined", {}).get("censusSHA256"),
        "joinedProvenanceSHA256": (evidence or {}).get("joined", {}).get("provenanceSHA256"),
        "errors": manifest_errors[:24],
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
    check("appEvidenceBinding", summary_ok and not manifest_errors, {
        "sourceCommit": app_summary.get("sourceCommit"),
        "sourceBinding": app_summary.get("sourceBinding"),
        "memberCount": base_summary.get("memberCount"),
        "reviewFlags": base_summary.get("reviewFlags"),
        "noticeCandidates": base_summary.get("noticeCandidates"),
        "manifestErrors": manifest_errors[:12],
    })

    # Optimized release-equivalent regression receipt: real captured outputs.
    r_errors = regression_errors(repo, source_commit, regression, regression_output_dir)
    suites = regression.get("suites") if isinstance(regression.get("suites"), list) else []
    suite_summary = {}
    for row in suites:
        if isinstance(row, dict) and isinstance(row.get("name"), str):
            suite_summary[row["name"]] = {
                "status": row.get("status"),
                "durationMS": row.get("durationMS"),
                "outputFile": row.get("outputFile"),
                "outputBytes": row.get("outputBytes"),
                "outputSHA256": row.get("outputSHA256"),
                "evidenceID": row.get("evidenceID"),
            }
    check("releaseEquivalentRegression", not r_errors, {
        "platform": regression.get("platform"),
        "swiftVersion": regression.get("swiftVersion"),
        "cppCompiler": regression.get("cppCompiler"),
        "executionID": regression.get("executionID"),
        "outputsDirectory": regression.get("outputsDirectory"),
        "suites": suite_summary,
        "errors": r_errors[:24],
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

    road_problems = road_errors(road_staging, source_commit, inspection, repo)
    road_details = {}
    if isinstance(road_staging, dict):
        road_details = {
            "status": road_staging.get("status"),
            "reason": road_staging.get("reason"),
            "bindingRun": road_staging.get("bindingRun"),
            "artifactName": road_staging.get("artifactName"),
            "optionalRuntimePack": road_staging.get("optionalRuntimePack"),
            "requiredForBaseAcceptance": road_staging.get("requiredForBaseAcceptance"),
            "silentSkip": road_staging.get("silentSkip"),
            "probe": road_staging.get("probe"),
            "verification": road_staging.get("verification"),
            "appVerification": road_staging.get("appVerification"),
            "rebuild": road_staging.get("rebuild"),
            "artifact": road_staging.get("artifact"),
            "appMembership": road_staging.get("appMembership"),
            "missingScope": road_staging.get("missingScope"),
            "scopeImpact": road_staging.get("scopeImpact"),
        }
    road_details["errors"] = road_problems
    check("roadRuntimeStagingRecorded", not road_problems, road_details)

    require(set(checks.keys()) == set(REQUIRED_READINESS_CHECKS)
            and len(checks) == len(REQUIRED_READINESS_CHECKS),
            "readiness check set mismatch")
    passed = all(row["pass"] for row in checks.values())
    warnings = list(settings.get("warnings") or [])
    limitations = [
        "NativeRC iphonesimulator build with CODE_SIGNING_ALLOWED=NO; not a signed device IPA.",
        "Release-equivalent regression covers optimized portable owner harnesses and the simulator build, not 60/120-minute physical-device stress.",
        "License/notice preservation does not complete third-party clearance; see preservation audit pendingLicenseReviews.",
        "Repository source is publicly readable; binary protection cannot prevent reverse engineering and no anti-decompilation guarantee is made.",
        "No freeze, archive or distribution was performed; release acceptance remains Batch 05 and separate Owner authorization.",
    ]
    road_summary = None
    if isinstance(road_staging, dict):
        road_summary = {
            "status": road_staging.get("status"),
            "reason": road_staging.get("reason"),
            "bindingRun": road_staging.get("bindingRun"),
            "artifactName": road_staging.get("artifactName"),
            "optionalRuntimePack": road_staging.get("optionalRuntimePack"),
            "requiredForBaseAcceptance": road_staging.get("requiredForBaseAcceptance"),
            "silentSkip": road_staging.get("silentSkip"),
            "presentInApp": (road_staging.get("appMembership") or {}).get("presentInApp"),
            "rebuild": road_staging.get("rebuild"),
            "verified": (road_staging.get("verification") or {}).get("passed"),
            "missingScope": road_staging.get("missingScope"),
            "scopeImpact": road_staging.get("scopeImpact"),
            "probe": road_staging.get("probe"),
        }
        if road_staging.get("status") == "optional-absent":
            warnings.append(
                "Optional road runtime pack is absent from this app build (staging run %s artifact %s: %s). "
                "Explicit missing scope: %s. Base simulator readiness does not include road fleet runtime; "
                "this was recorded, not silently skipped." % (
                    ROAD_BINDING_RUN, ROAD_ARTIFACT, road_staging.get("reason"),
                    "; ".join(road_staging.get("missingScope") or [])))
            limitations.append(
                "Optional road runtime pack absent due to non-retained/expired binding artifact; "
                "four LOD2 road families and --nyc-v15-road-fleet were not built or exercised in this evidence.")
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
            "inventorySHA256": inspection.get("inventorySHA256"),
            "memberIdentitySHA256": inspection.get("memberIdentitySHA256"),
            "externalDSYM": dsym,
            "abiManifestSHA256": preservation.get("abi", {}).get("manifestSHA256"),
            "abiHeaderSHA256": preservation.get("abi", {}).get("headerSHA256"),
            "regressionSuites": [name for name in REQUIRED_SUITES if name in suite_summary],
            "regressionExecutionID": regression.get("executionID"),
            "diagnosticMarkers": inspection["diagnosticMarkers"],
            "diagnosticAnchors": inspection.get("diagnosticAnchors", {}),
            "noticeMemberCount": len(notice_rows),
            "roadRuntime": road_summary,
            "checkCount": len(checks),
        },
        "roadRuntime": road_summary,
        "warnings": warnings,
        "limitations": limitations,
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
    parser.add_argument("--road-staging", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    evidence_dir = args.app_evidence_dir
    preservation = read_json(args.preservation)
    settings = read_json(args.settings)
    provenance = read_json(evidence_dir / "base-provenance.json")
    app_summary = read_json(evidence_dir / "summary.json")
    evidence = {
        "census": read_json(evidence_dir / "base-size.json"),
        "joined": read_json(evidence_dir / "base-joined.json"),
        "embedded": read_json(evidence_dir / "embedded-regional-membership.json"),
    }
    regression = read_json(args.regression)
    road_staging = read_json(args.road_staging)
    regression_output_dir = args.regression.parent / (args.regression.stem + "-outputs")
    executable = provenance.get("bundle", {}).get("executable")
    require(isinstance(executable, str) and executable, "app executable name missing")
    inspection = inspect_app(args.app, executable)
    result = evaluate(args.repo, args.app, args.source_commit, preservation,
                      settings, provenance, app_summary, regression, inspection,
                      evidence=evidence, regression_output_dir=regression_output_dir,
                      road_staging=road_staging)
    with args.output.open("x", encoding="utf-8") as stream:
        json.dump(result, stream, sort_keys=True, ensure_ascii=False, indent=2)
        stream.write("\n")
    print(json.dumps({
        "passed": result["passed"],
        "checks": {name: row["pass"] for name, row in result["checks"].items()},
        "sourceCommit": result["sourceCommit"],
        "externalDSYM": result["summary"]["externalDSYM"],
        "inventorySHA256": result["summary"]["inventorySHA256"],
        "memberIdentitySHA256": result["summary"]["memberIdentitySHA256"],
        "fileCount": result["summary"]["fileCount"],
        "logicalBytes": result["summary"]["logicalBytes"],
        "roadRuntimeStatus": (result.get("roadRuntime") or {}).get("status"),
        "warnings": result["warnings"],
        "actualIPA": False,
    }, sort_keys=True))
    raise SystemExit(0 if result["passed"] else 1)


if __name__ == "__main__":
    main()
