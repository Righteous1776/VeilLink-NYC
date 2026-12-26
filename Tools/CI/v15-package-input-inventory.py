#!/usr/bin/env python3
"""Inventory actual release-equivalent app inputs without removing payloads.

This is the V15 Batch 04 S1 inventory contract. It binds the exact app
census/provenance/join receipts to the source-controlled project roots,
separates legacy archival runtime inputs, legal notices, required native
runtime roots and excluded debug/build inputs, and records every duplicate
hash. No member is removed or deduplicated. Any future removal requires a
member-level reference and license audit plus explicit owner approval.
"""
from __future__ import annotations

import argparse
from collections import defaultdict
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import re
import stat

SCHEMA = "nyc-v15-package-input-inventory.v1"
REGIONS = frozenset(("manhattan", "brooklyn", "queens", "bronx", "staten-island"))
ROOT_FILES = frozenset(("AppIcon60x60@2x.png", "AppIcon76x76@2x~ipad.png",
                        "Assets.car", "Info.plist", "PkgInfo", "VeilLinkNYC",
                        "default.metallib"))
CITY_FILES = frozenset(("City/index.html", "City/manifest.json"))
NOTICE_NAMES = frozenset(("Attribution.txt", "Slop-New-York-LICENSE.txt",
                          "Three.js-LICENSE.txt"))
NATIVE_ROOTS = {
    "V15AerospacePreview": {
        "required": True,
        "receipts": ("AEROSPACE_PREVIEW.json",),
        "verifier": "Tools/CI/verify-v15-aerospace-preview.py",
        "license": "declared-cc0-1.0-in-v15-scenes-lock",
    },
    "V15AerospaceExhibits": {
        "required": True,
        "receipts": ("AEROSPACE_EXHIBITS.json",),
        "verifier": "Tools/CI/verify-v15-aerospace-preview.py",
        "license": "declared-cc0-1.0-in-v15-scenes-lock",
    },
    "V15ParkingMetal": {
        "required": True,
        "receipts": ("PARKING_METAL.json",),
        "verifier": "Tools/CI/verify-v15-parking-bundle.py",
        "license": "pin-verified-license-review-open",
    },
    "V15Walker": {
        "required": True,
        "receipts": ("WALKER.json", "RIG.json", "CONVERSION_MANIFEST.json",
                     "GPU/GPU_TEXTURE_MANIFEST.json"),
        "verifier": "Tools/CI/verify-v15-walker-pack.py",
        "license": "declared-cc0-1.0-in-v15-scenes-lock",
    },
    "V15RegionalCandidate": {
        "required": True,
        "receipts": ("world-static.index.json",),
        "verifier": "Tools/CI/v15-audit-app-evidence.py",
        "license": "generated-candidate-review-open",
    },
    "V15TransportRuntime": {
        "required": False,
        "receipts": ("RAIL_MODELS.json",),
        "verifier": "Tools/CI/v15-rail-runtime-staging.py",
        "license": "declared-cc0-1.0-in-v15-transport-lock",
    },
    "V15RoadRuntime": {
        "required": False,
        "receipts": ("ROAD_RUNTIME.json",),
        "verifier": "Tools/CI/verify-v15-road-bundle.py",
        "license": "optional-road-pack-review-open",
    },
}
SOURCE_ROOTS = (
    ("Apps/NYC-iOS", "app-source", "swift-objc-c-sources",
     ("VeilLinkNYCApp.swift",)),
    ("Engine/Native/World", "native-world-source", "cpp-sources",
     ("NYCNativeCore.cpp", "NYCTraffic.cpp")),
    ("Assets/City", "original-archival-and-legacy-parity-runtime",
     "source-controlled-legacy-html", ("index.html", "manifest.json")),
    ("Assets/NYC/Boroughs", "original-archival-and-legacy-parity-runtime",
     "geographic-reference-pack", ("manifest.json",) + tuple(
         name + ".json" for name in sorted(REGIONS))),
    ("Assets/Notices", "legal-notice", "license-and-attribution-notice",
     tuple(sorted(NOTICE_NAMES))),
)
PROJECT_SOURCE_ENTRIES = [
    {"path": "Apps/NYC-iOS"},
    {"path": "Engine/Native/World"},
    {"path": "Build/NativeWorld", "type": "folder", "buildPhase": "resources",
     "optional": "true"},
    {"path": "Assets/City", "type": "folder", "buildPhase": "resources"},
    {"path": "Assets/NYC/Boroughs", "type": "folder", "buildPhase": "resources"},
    {"path": "Assets/Notices", "type": "folder", "buildPhase": "resources"},
]
BUILD_SUPPORT_FILES = (
    "project.yml",
    "Config/NativeRC-Info.plist",
    "Config/NativeRC-SpatialAudio.entitlements",
    "Config/NYC-AppIcon-original.webp",
    "Engine/Native/Interop/NYCNativeCore.h",
    "Engine/Native/Interop/StorageZlib/NYCZlib.h",
    "Engine/Native/Interop/StorageZlib/module.modulemap",
    "Tools/WorldCompiler/prepare-app-icon.py",
    "package.json",
    "package-lock.json",
    "Tools/CI/v15-scenes-lock.json",
    "Tools/CI/verify-v15-aerospace-preview.py",
    "Tools/CI/verify-v15-parking-bundle.py",
    "Tools/CI/verify-v15-walker-pack.py",
)
EXCLUDED_REPO_ROOTS = (
    ("Tests", "debug-tests-fixtures-not-shipped"),
    ("Tools", "build-ci-tooling-not-shipped"),
    ("Docs", "documentation-review-not-shipped"),
    (".github", "ci-workflows-not-shipped"),
)
EXCLUDED_DERIVED = (
    "Build/V14NovaSDK", "Build/ActualAppEvidence", "Build/ReadinessLogs",
    "Build/NativeWorld", "Build/RegionalEvidenceReceipt",
)
PENDING_LICENSE_NOTES = (
    "NYC Open Data/OpenStreetMap ODbL dataset-specific redistribution review",
    "NativeWorld generated and third-party asset inventory review",
    "complete source-to-runtime redistribution closure",
)


def load_module(name):
    spec = importlib.util.spec_from_file_location(
        name, Path(__file__).with_name(name + ".py"))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


c = load_module("audit-v15-release-inputs")
p = load_module("v15-release-provenance")
j = load_module("v15-release-inventory-join")


def require(condition, message):
    if not condition:
        raise ValueError(message)


def canonical(value):
    return json.dumps(value, sort_keys=True, separators=(",", ":"),
                      ensure_ascii=False, allow_nan=False).encode("utf-8")


def digest(value):
    return hashlib.sha256(value).hexdigest()


def pin(value):
    return digest(canonical(value))


def read_json(path, cap=8 * 1024 * 1024):
    path = Path(path)
    st = path.lstat()
    require(stat.S_ISREG(st.st_mode) and 0 < st.st_size <= cap,
            "invalid JSON receipt: " + path.name)
    raw = path.read_bytes()
    require(len(raw) == st.st_size, "receipt changed while reading")
    return json.loads(raw)


def regular_file(path, cap=64 * 1024 * 1024):
    path = Path(path)
    before = path.lstat()
    require(stat.S_ISREG(before.st_mode) and 0 < before.st_size <= cap,
            "invalid regular input: " + str(path))
    raw = path.read_bytes()
    after = path.lstat()
    require((after.st_size, after.st_mtime_ns) ==
            (before.st_size, before.st_mtime_ns) and len(raw) == before.st_size,
            "input changed while reading: " + str(path))
    return raw, stat.S_IMODE(before.st_mode)


def tree_inventory(root, relative_prefix="", cap_files=6000, cap_total=128 * 1024 * 1024):
    root = Path(root)
    require(root.is_dir() and not root.is_symlink(), "real directory required: " + str(root))
    rows = []
    total = 0
    for folder, dirs, files in os.walk(root, followlinks=False):
        base = Path(folder)
        for name in dirs:
            require(not (base / name).is_symlink(), "directory symlink: " + str(base / name))
        for name in files:
            path = base / name
            info = path.lstat()
            require(stat.S_ISREG(info.st_mode), "non-regular input: " + str(path))
            raw, mode = regular_file(path)
            total += len(raw)
            require(len(rows) < cap_files and total <= cap_total,
                    "source inventory budget exceeded: " + str(root))
            relative = path.relative_to(root).as_posix()
            if relative_prefix:
                relative = relative_prefix.rstrip("/") + "/" + relative
            rows.append(dict(path=relative, bytes=len(raw), mode=mode,
                             sha256=digest(raw)))
    require(rows, "empty source root: " + str(root))
    rows.sort(key=lambda row: row["path"])
    return rows, dict(files=len(rows), bytes=sum(r["bytes"] for r in rows),
                      treeIdentitySHA256=pin(rows))


def parse_project_sources(project_text):
    match = re.search(r"^  VeilLinkNYC:\n(.*?)(?=^  \S)", project_text,
                      re.MULTILINE | re.DOTALL)
    require(match is not None, "VeilLinkNYC app target block missing")
    in_sources = False
    entries = []
    current = None
    for line in match.group(1).splitlines():
        stripped = line.strip()
        if line.startswith("    sources:"):
            in_sources = True
            continue
        if in_sources and re.match(r"^    \S", line) and not line.startswith("      "):
            break
        if not in_sources or not stripped or stripped.startswith("#"):
            continue
        if stripped.startswith("- path:"):
            current = {"path": stripped[len("- path:"):].strip()}
            entries.append(current)
        elif current is not None and ":" in stripped:
            key, value = stripped.split(":", 1)
            current[key.strip()] = value.strip().strip('"')
    return entries


def classify_member(path):
    if path in ROOT_FILES:
        return "required-app-runtime-and-shaders"
    if path in CITY_FILES:
        return "original-archival-and-legacy-parity-runtime"
    if path.startswith("Boroughs/"):
        name = path.split("/", 1)[1]
        if name == "manifest.json" or name[:-5] in REGIONS and name.endswith(".json"):
            return "original-archival-and-legacy-parity-runtime"
    if path.startswith("Notices/"):
        name = path.split("/", 1)[1]
        if name in NOTICE_NAMES:
            return "legal-notice"
    if path.startswith("NativeWorld/"):
        pieces = path.split("/")
        if len(pieces) >= 3 and pieces[1] in NATIVE_ROOTS:
            return "required-native-world-runtime"
    return "unclassified"


def scan_actual_app(app):
    # The original metadata-only rescan accepted a substituted file of the
    # same byte length and permissions. Independently rehash every member
    # using the bounded provenance reader, including its before/after fence
    # and case/Unicode collision checks.
    return {row["path"]: (row["bytes"], row["mode"], row["sha256"])
            for row in p.inventory(app)}


def verify_legacy_references(repo):
    city_dir = Path(repo) / "Assets/City"
    borough_dir = Path(repo) / "Assets/NYC/Boroughs"
    city_index = (city_dir / "index.html").read_bytes()
    city_sha = digest(city_index)
    city_manifest = read_json(city_dir / "manifest.json")
    require(city_manifest["schema"] == 1 and city_manifest["three"] == "0.187.0"
            and city_manifest["runtimeCDN"] is False
            and city_manifest["runtimeRequiresInternet"] is False
            and city_manifest["cityBundleSHA256"] == city_sha
            and city_manifest["sha256"] == city_sha
            and set(city_manifest["bundledRegions"]) == REGIONS
            and len(city_manifest["bundledRegions"]) == len(REGIONS),
            "legacy city manifest reference mismatch")
    borough_manifest = read_json(borough_dir / "manifest.json")
    require(borough_manifest["schema"] == "veillink-nyc-five-borough-catalog.v1"
            and borough_manifest["runtime"]["gameMap"] == "Assets/City/index.html"
            and borough_manifest["runtime"]["sha256"] == city_sha
            and borough_manifest["runtime"]["runtimeRequiresInternet"] is False,
            "borough catalog reference mismatch")
    regions = {}
    seen = set()
    for row in borough_manifest["regions"]:
        region = row["id"]
        require(region in REGIONS and region not in seen
                and row["sourcePath"] == "Assets/NYC/Boroughs/" + region + ".json",
                "borough row identity")
        seen.add(region)
        raw = (borough_dir / (region + ".json")).read_bytes()
        require(row["bytes"] == len(raw) and row["sha256"] == digest(raw),
                "borough row bytes: " + region)
        regions[region] = dict(path="Assets/NYC/Boroughs/" + region + ".json",
                               bytes=len(raw), sha256=digest(raw))
    require(seen == REGIONS, "incomplete borough catalog")
    return dict(cityIndexSHA256=city_sha, cityManifestSchema=city_manifest["schema"],
                threeVersion=city_manifest["three"],
                runtimeCDN=city_manifest["runtimeCDN"],
                runtimeRequiresInternet=city_manifest["runtimeRequiresInternet"],
                bundledRegions=sorted(seen), regions=regions,
                preserveLegacyParityPath=True)


def inspect_native_roots(census, embedded, repo, supplemental=()):
    by_root = defaultdict(list)
    for row in census["files"]:
        if row["path"].startswith("NativeWorld/") and row["path"] not in supplemental:
            pieces = row["path"].split("/")
            by_root[pieces[1]].append(row)
    require({name for name, cfg in NATIVE_ROOTS.items() if cfg["required"]}
            <= set(by_root) <= set(NATIVE_ROOTS),
            "unexpected NativeWorld root inventory: " + repr(sorted(by_root)))
    for name, cfg in NATIVE_ROOTS.items():
        if cfg["required"]:
            require(name in by_root, "missing required native root: " + name)
    scenes = read_json(Path(repo) / "Tools/CI/v15-scenes-lock.json")
    assets = [asset for archive in scenes["archives"] for asset in archive["assets"]]
    licenses = sorted({asset.get("license") for asset in assets})
    require(assets and licenses == ["CC0-1.0"], "scene lock license closure")
    asset_ids = {asset["path"].split("/", 1)[0] for asset in assets}
    require({"baggage-tractor", "narrowbody-airliner", "scifi-shuttle",
             "scifi-freighter", "aircraft-hangar", "jet-bridge",
             "cratered-stony-asteroid", "scifi-airlock", "scifi-bridge-room",
             "scifi-hangar", "casual-walker"} <= asset_ids,
            "scene lock required asset ids")
    parking_script = (Path(repo) / "Tools/CI/verify-v15-parking-bundle.py").read_text()
    match = re.search(r'^RECEIPT_SHA = "([0-9a-f]{64})"$', parking_script, re.MULTILINE)
    require(match is not None, "parking receipt pin missing")
    parking_receipt_sha = match.group(1)
    roots = {}
    for name in sorted(by_root):
        rows = sorted(by_root[name], key=lambda row: row["path"])
        cfg = NATIVE_ROOTS[name]
        prefix = "NativeWorld/" + name + "/"
        top_names = {row["path"][len(prefix):] for row in rows}
        for receipt in cfg["receipts"]:
            require(receipt in top_names, "native root receipt missing: " + name + "/" + receipt)
        require((Path(repo) / cfg["verifier"]).is_file(),
                "native verifier missing: " + cfg["verifier"])
        record = dict(root=name, required=cfg["required"],
                      memberCount=len(rows),
                      logicalBytes=sum(row["logicalBytes"] for row in rows),
                      modeledMemberBytes=sum(row["modeledMemberBytes"] for row in rows),
                      memberIdentitySHA256=pin([
                          [row["path"], row["logicalBytes"], row["sha256"]]
                          for row in rows]),
                      receipts=list(cfg["receipts"]), verifier=cfg["verifier"],
                      licenseStatus=cfg["license"],
                      removalAuthorized=False, retained=True)
        if name == "V15ParkingMetal":
            receipt_path = "NativeWorld/V15ParkingMetal/PARKING_METAL.json"
            found = [row for row in rows if row["path"] == receipt_path]
            require(len(found) == 1 and found[0]["sha256"] == parking_receipt_sha,
                    "parking receipt pin mismatch")
            record["receiptPinSHA256"] = parking_receipt_sha
        if name == "V15RegionalCandidate":
            region_rows = [dict(path=row["path"][len(prefix):],
                                bytes=row["logicalBytes"], sha256=row["sha256"])
                           for row in rows]
            require(embedded["schema"] == "nyc-v15-embedded-regional-membership.v1"
                    and embedded["root"] == "NativeWorld/V15RegionalCandidate"
                    and embedded["exactSourceMembership"] is True
                    and embedded["bundledInSimulatorApp"] is True
                    and embedded["candidateInstalled"] is True
                    and embedded["actualIPA"] is False
                    and embedded["releaseAccepted"] is False,
                    "embedded regional membership scope")
            require(len(region_rows) == embedded["memberCount"]
                    and sum(r["bytes"] for r in region_rows) == embedded["logicalBytes"]
                    and pin(region_rows) == embedded["inventorySHA256"],
                    "embedded regional membership identity")
            record["receiptPinSHA256"] = embedded["inventorySHA256"]
        roots[name] = record
    return roots, dict(assetCount=len(assets), archiveCount=len(scenes["archives"]),
                       licenses=licenses,
                       sourcePages=len({a.get("sourcePage") for a in assets if a.get("sourcePage")}),
                       licenseReviewComplete=False)


def inspect(repo, app, evidence_dir, source_commit, world_staging=None):
    require(re.fullmatch(r"[0-9a-f]{40}", source_commit) is not None,
            "exact source commit required")
    repo = Path(repo).resolve()
    app = Path(app).resolve()
    evidence = Path(evidence_dir).resolve()
    census = read_json(evidence / "base-size.json", 128 * 1024 * 1024)
    provenance = read_json(evidence / "base-provenance.json", 128 * 1024 * 1024)
    joined = read_json(evidence / "base-joined.json")
    embedded = read_json(evidence / "embedded-regional-membership.json")
    checks = {}
    supplemental = set()

    def check(name, condition, detail):
        checks[name] = dict(pass_=bool(condition), detail=detail)

    # 1. Exact source and release-equivalent scope.
    scope_ok = (provenance.get("schema") == "nyc-v15-app-provenance.v1"
                and provenance.get("sourceCommit") == source_commit
                and provenance.get("bundle", {}).get("embeddedSourceCommit") == source_commit
                and provenance.get("sourceBinding") == "embedded-match"
                and provenance.get("bundle", {}).get("platform") == "iPhoneSimulator"
                and census.get("schema") == c.SCHEMA
                and census.get("actualIPA") is False
                and census.get("releaseAccepted") is False
                and provenance.get("actualIPA") is False
                and provenance.get("releaseAccepted") is False
                and joined.get("actualIPA") is False
                and joined.get("releaseAccepted") is False)
    check("evidenceScopeAndSource", scope_ok, {
        "sourceCommit": provenance.get("sourceCommit"),
        "embeddedSourceCommit": provenance.get("bundle", {}).get("embeddedSourceCommit"),
        "sourceBinding": provenance.get("sourceBinding"),
        "platform": provenance.get("bundle", {}).get("platform"),
        "actualIPA": census.get("actualIPA"),
        "releaseAccepted": census.get("releaseAccepted"),
        "externalDSYM": provenance.get("externalDSYM"),
    })

    # 2. Independently pinned receipts and joined inventory.
    census_sha = pin(census)
    provenance_sha = pin(provenance)
    join_ok = False
    join_detail = {}
    try:
        j.verify_pins(census, provenance, census_sha, provenance_sha, source_commit)
        j.join(census, provenance, census_sha, provenance_sha, source_commit)
        join_ok = (joined.get("schema") == j.SCHEMA
                   and joined.get("sourceCommit") == source_commit
                   and joined.get("censusSHA256") == census_sha
                   and joined.get("provenanceSHA256") == provenance_sha
                   and joined.get("memberCount") == census["inputFiles"] == provenance["memberCount"]
                   and joined.get("logicalBytes") == census["logicalBytes"] == provenance["logicalBytes"]
                   and joined.get("memberIdentitySHA256") == census["inputIdentitySHA256"]
                   and joined.get("sourceBinding") == "embedded-match"
                   and joined.get("reviewFlags") == []
                   and joined.get("noticeCandidates") == [
                       "Notices/Attribution.txt", "Notices/Slop-New-York-LICENSE.txt",
                       "Notices/Three.js-LICENSE.txt"])
        join_detail = {"censusSHA256": census_sha, "provenanceSHA256": provenance_sha,
                       "memberCount": joined.get("memberCount"),
                       "logicalBytes": joined.get("logicalBytes"),
                       "memberIdentitySHA256": joined.get("memberIdentitySHA256"),
                       "modeledArchiveBytes": joined.get("modeledArchiveBytes"),
                       "reviewFlags": joined.get("reviewFlags")}
    except Exception as error:  # explicit failed check
        join_detail = {"error": str(error)}
    check("receiptPinsAndJoin", join_ok, join_detail)

    # 3. Actual app bundle membership matches both receipts by path/size/mode.
    app_files = scan_actual_app(app)
    census_rows = {row["path"]: row for row in census["files"]}
    provenance_rows = {row["path"]: row for row in provenance["members"]}
    membership_ok = (set(app_files) == set(census_rows) == set(provenance_rows)
                     and len(census_rows) == census["inputFiles"])
    changed_members = []
    if membership_ok:
        for path, (size, mode, sha) in app_files.items():
            if (census_rows[path]["logicalBytes"] != size
                    or provenance_rows[path]["bytes"] != size
                    or census_rows[path]["sha256"] != sha
                    or provenance_rows[path]["sha256"] != sha
                    or provenance_rows[path].get("mode") != mode):
                changed_members.append(path)
        membership_ok = not changed_members
    check("actualAppMembership", membership_ok, {
        "appMemberCount": len(app_files), "censusMemberCount": len(census_rows),
        "provenanceMemberCount": len(provenance_rows),
        "logicalBytes": sum(size for size, _, _ in app_files.values()),
        "changedMembers": changed_members[:20],
        "independentContentRehash": True,
    })

    # 4. project.yml exact source/resource roots and source-controlled input hashes.
    project_text = (repo / "project.yml").read_text(encoding="utf-8")
    parsed_entries = parse_project_sources(project_text)
    sources_ok = parsed_entries == PROJECT_SOURCE_ENTRIES
    source_inventory = []
    for relative, role, kind, must_have in SOURCE_ROOTS:
        root = repo / relative
        if not root.is_dir() or root.is_symlink():
            sources_ok = False
            continue
        rows, summary = tree_inventory(root, relative_prefix=relative)
        names = {row["path"] for row in rows}
        for required in must_have:
            if relative + "/" + required not in names:
                sources_ok = False
        source_inventory.append(dict(root=relative, role=role, kind=kind,
                                     requiredMembers=[relative + "/" + x for x in must_have],
                                     **summary))
    build_support = []
    for relative in BUILD_SUPPORT_FILES:
        path = repo / relative
        if not path.is_file() or path.is_symlink():
            sources_ok = False
            continue
        raw, mode = regular_file(path)
        build_support.append(dict(path=relative, bytes=len(raw), mode=mode,
                                  sha256=digest(raw)))
    check("sourceRootsProjectBinding", sources_ok, {
        "projectSources": parsed_entries,
        "sourceRoots": [{k: row[k] for k in ("root", "role", "files", "bytes",
                                               "treeIdentitySHA256")}
                        for row in source_inventory],
        "buildSupportFiles": build_support,
    })

    if world_staging is not None:
        receipt = read_json(world_staging)
        require(receipt["sourceCommit"] == source_commit, "world staging source mismatch")
        expected = {}
        for member in receipt["members"]:
            path = member["path"]
            require(path.startswith("NativeWorld/") and path not in expected,
                    "invalid or duplicate supplemental member")
            expected[path] = (member["bytes"], member["sha256"])
        actual = {path: (row["logicalBytes"], row["sha256"])
                  for path, row in census_rows.items()
                  if path.startswith("NativeWorld/") and path.split("/")[1] not in NATIVE_ROOTS}
        require(expected and expected == actual, "supplemental world membership mismatch")
        coverage = load_module("v15-resource-closure-model").coverage(census_rows)
        require(all(group["present"] for group in coverage.values()),
                "tracked world and venue lookup families must be present")
        supplemental = set(expected)
        check("sameSourceSupplementalWorldMembership", True, {
            "memberCount": len(expected), "receiptSHA256": pin(receipt),
            "coverage": coverage, "dependencyClosureAccepted": False,
        })

    # 5. Every app member classified; separate debug/fixture exclusion.
    roles = defaultdict(lambda: dict(files=0, logicalBytes=0, modeledMemberBytes=0))
    unclassified = []
    debug_members = []
    bad_suffixes = (".swift", ".cpp", ".cc", ".c", ".h", ".hpp", ".map", ".log",
                    ".xctest", ".dsym")
    debug_parts = frozenset(("tests", "test", "fixtures", "fixture", "debug",
                             "__pycache__"))
    for row in census["files"]:
        path = row["path"]
        role = ("retained-native-city-and-venue-runtime" if path in supplemental
                else classify_member(path))
        if role == "unclassified":
            unclassified.append(path)
        bucket = roles[role]
        bucket["files"] += 1
        bucket["logicalBytes"] += row["logicalBytes"]
        bucket["modeledMemberBytes"] += row["modeledMemberBytes"]
        lower_parts = tuple(part.lower() for part in path.split("/"))
        if path.lower().endswith(bad_suffixes) or any(p in debug_parts for p in lower_parts[:-1]):
            debug_members.append(path)
    require(all(not row["path"].startswith(("/", "../")) and ".." not in row["path"].split("/")
                and "\\" not in row["path"] for row in census["files"]),
            "unsafe member path")
    classification_ok = (not unclassified and not debug_members
                         and roles["debug-or-fixture-shipped"]["files"] == 0
                         and roles["required-app-runtime-and-shaders"]["files"] == len(ROOT_FILES)
                         and roles["original-archival-and-legacy-parity-runtime"]["files"] == 8
                         and roles["legal-notice"]["files"] == 3
                         and sum(b["files"] for b in roles.values()) == census["inputFiles"])
    check("memberClassificationAndDebugSeparation", classification_ok, {
        "roles": dict(sorted(roles.items())),
        "unclassified": unclassified[:20],
        "debugOrFixtureMembersShipped": debug_members[:20],
    })

    # 6. Native world roots and exact receipt/lock bindings.
    native_roots, scene_summary = inspect_native_roots(census, embedded, repo, supplemental)
    check("stagedNativeRootBindings", bool(native_roots), {
        "roots": native_roots, "sceneLock": scene_summary,
    })

    # 7. Legacy reference/notice/license audit and no-removal decision.
    legacy = verify_legacy_references(repo)
    source_notice_rows = []
    notice_ok = True
    for name in sorted(NOTICE_NAMES):
        raw = (repo / "Assets/Notices" / name).read_bytes()
        source_sha = digest(raw)
        row = census_rows.get("Notices/" + name)
        if row is None or row["logicalBytes"] != len(raw) or row["sha256"] != source_sha:
            notice_ok = False
        source_notice_rows.append(dict(path="Notices/" + name, bytes=len(raw),
                                       sha256=source_sha))
    attribution = (repo / "Assets/Notices/Attribution.txt").read_text(encoding="utf-8")
    phrases_ok = all(phrase in attribution for phrase in
                     ("Slop New York", "Three.js", "NYC Open Data",
                      "OpenStreetMap", "ODbL", "not a complete"))
    notice_ok = notice_ok and phrases_ok
    license_ok = notice_ok and bool(native_roots) and scene_summary["licenses"] == ["CC0-1.0"]
    check("referenceAndLicenseRetentionAudit", license_ok, {
        "notices": source_notice_rows,
        "noticePhrasesPresent": phrases_ok,
        "noticeLicenseComplete": False,
        "pendingLicenseReviews": list(PENDING_LICENSE_NOTES),
        "legacyReferenceAudit": legacy,
        "nativeLicenseStatuses": {name: record["licenseStatus"]
                                  for name, record in native_roots.items()},
        "allPayloadsRetained": True,
        "removalAuthorized": False,
        "futureRemovalRule": "member-level reference and license audit plus explicit owner approval required before any removal",
    })

    # 8. Duplicate hashes recorded and retained (no dedup surgery).
    recomputed = defaultdict(list)
    for row in census["files"]:
        recomputed[(row["sha256"], row["logicalBytes"])].append(row)
    groups = []
    repeated_logical = 0
    repeated_modeled = 0
    for (digest_value, logical), rows in sorted(recomputed.items()):
        if len(rows) < 2:
            continue
        rows.sort(key=lambda row: row["path"])
        repeated_logical += logical * (len(rows) - 1)
        repeated_modeled += sum(row["modeledPayloadBytes"] for row in rows[1:])
        groups.append(dict(sha256=digest_value, logicalBytes=logical,
                           paths=[row["path"] for row in rows],
                           repeatedLogicalBytes=logical * (len(rows) - 1),
                           repeatedModeledPayloadBytes=sum(
                               row["modeledPayloadBytes"] for row in rows[1:]),
                           disposition="retained-no-removal",
                           reason="cross-root pinned inventories and open reference/license audit"))
    core_groups = [{key: group[key] for key in
                    ("sha256", "logicalBytes", "paths", "repeatedLogicalBytes",
                     "repeatedModeledPayloadBytes")} for group in groups]
    duplicates_ok = (core_groups == census["duplicateGroups"]
                     and repeated_logical == census["duplicateLogicalBytes"]
                     and repeated_modeled == census["duplicateModeledPayloadBytes"]
                     and joined.get("archiveEndBytes") == census["modeledZIP"]["endBytes"])
    check("duplicateHashCensusAndRetention", duplicates_ok, {
        "groupCount": len(groups), "duplicateLogicalBytes": repeated_logical,
        "duplicateModeledPayloadBytes": repeated_modeled,
        "allDuplicatesRetained": True, "removedMembers": [],
        "groups": groups,
    })

    # 9. Excluded debug/build roots remain outside the package.
    excluded = []
    for relative, reason in EXCLUDED_REPO_ROOTS:
        root = repo / relative
        if root.is_dir() and not root.is_symlink():
            rows, summary = tree_inventory(root, relative_prefix=relative)
            excluded.append(dict(path=relative, reason=reason, **summary))
        else:
            excluded.append(dict(path=relative, reason=reason, missing=True))
    excluded_ok = all(not member.startswith("Tests/") and not member.startswith("Tools/")
                      and not member.startswith("Docs/") and not member.startswith(".github/")
                      for member in census_rows)
    check("debugAndBuildInputsExcluded", excluded_ok and len(excluded) == len(EXCLUDED_REPO_ROOTS), {
        "excludedRepoRoots": [{k: row[k] for k in ("path", "reason", "files", "bytes",
                                                     "treeIdentitySHA256") if k in row}
                              for row in excluded],
        "excludedDerivedPaths": list(EXCLUDED_DERIVED),
        "shippedDebugOrFixtureMembers": 0,
    })

    normalized_checks = {}
    for name, row in checks.items():
        normalized_checks[name] = {"pass": row["pass_"], "detail": row["detail"]}
    passed = all(row["pass"] for row in normalized_checks.values())
    return {
        "schema": SCHEMA,
        "gate": "S1",
        "sourceCommit": source_commit,
        "bundlePlatform": provenance.get("bundle", {}).get("platform"),
        "passed": passed,
        "scope": "read-only inventory of actual release-equivalent simulator app inputs and source roots; no payload removal, no license clearance, no IPA, no signing or release acceptance",
        "policy": {
            "payloadRemoved": False,
            "removalAuthorized": False,
            "licenseReviewComplete": False,
            "dependencyClosureAccepted": False,
            "noticeLicenseComplete": False,
            "legacyParityPathPreserved": True,
            "futureRemovalRule": "member-level reference and license audit plus explicit owner approval required before any removal",
        },
        "checks": normalized_checks,
        "appInventory": {
            "memberCount": census.get("inputFiles"),
            "logicalBytes": census.get("logicalBytes"),
            "modeledArchiveBytes": census.get("modeledZIP", {}).get("archiveBytes"),
            "inputIdentitySHA256": census.get("inputIdentitySHA256"),
            "censusSHA256": census_sha,
            "provenanceSHA256": provenance_sha,
            "memberIdentitySHA256": joined.get("memberIdentitySHA256"),
            "reviewFlaggedFiles": census.get("reviewFlaggedFiles"),
            "categories": census.get("categoryTotals"),
        },
        "roles": dict(sorted(roles.items())),
        "sourceRoots": [{k: row[k] for k in ("root", "role", "kind", "files", "bytes",
                                               "treeIdentitySHA256")}
                        for row in source_inventory],
        "buildSupportFiles": build_support,
        "stagedNativeRoots": native_roots,
        "excludedFromPackage": {
            "repoRoots": [{k: row[k] for k in ("path", "reason", "files", "bytes",
                                                 "treeIdentitySHA256") if k in row}
                          for row in excluded],
            "derivedBuildPaths": list(EXCLUDED_DERIVED),
            "shippedDebugOrFixtureFiles": 0,
        },
        "duplicates": {
            "groupCount": len(groups),
            "duplicateLogicalBytes": repeated_logical,
            "duplicateModeledPayloadBytes": repeated_modeled,
            "allRetained": True,
            "removalAuthorized": False,
            "groups": groups,
        },
        "licensesAndReferences": {
            "notices": source_notice_rows,
            "noticeLicenseComplete": False,
            "pendingLicenseReviews": list(PENDING_LICENSE_NOTES),
            "legacyReferenceAudit": legacy,
            "sceneLock": scene_summary,
            "nativeRootLicenseStatuses": {name: record["licenseStatus"]
                                          for name, record in native_roots.items()},
            "licenseReviewComplete": False,
            "removalAuthorized": False,
        },
        "actualIPA": False,
        "releaseAccepted": False,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", type=Path, default=Path("."))
    parser.add_argument("--app", type=Path, required=True)
    parser.add_argument("--app-evidence-dir", type=Path, required=True)
    parser.add_argument("--source-commit", required=True)
    parser.add_argument("--rail-staging", type=Path)
    parser.add_argument("--world-staging", type=Path)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    result = inspect(args.repo, args.app, args.app_evidence_dir, args.source_commit,
                     args.world_staging)
    # The optional runtime root is permitted in legacy fixtures, but a real
    # inventory containing it must independently bind its finalized receipt.
    if "V15TransportRuntime" in result["stagedNativeRoots"]:
        require(args.rail_staging is not None, "rail staging receipt required for packaged rail")
        spec = importlib.util.spec_from_file_location(
            "rail_staging", Path(__file__).with_name("v15-rail-runtime-staging.py"))
        rail = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(rail)
        receipt = rail.verify_final_receipt(args.repo, args.app, read_json(args.rail_staging),
                                            args.source_commit)
        result["railRuntimeStaging"] = {
            "receiptSHA256": hashlib.sha256(args.rail_staging.read_bytes()).hexdigest(),
            "runId": receipt["runId"], "artifactId": receipt["artifactId"],
            "archiveSHA256": receipt["archiveSHA256"],
            "appMembership": receipt["appMembership"], "productionWorldVerified": False}
    else:
        require(args.rail_staging is None, "rail receipt without matching app resource root")
    with args.output.open("x", encoding="utf-8") as stream:
        json.dump(result, stream, sort_keys=True, ensure_ascii=False, indent=2)
        stream.write("\n")
    print("V15_PACKAGE_INPUT_INVENTORY",
          "PASS" if result["passed"] else "FAIL",
          json.dumps({"passed": result["passed"],
                      "members": result["appInventory"]["memberCount"],
                      "logicalBytes": result["appInventory"]["logicalBytes"],
                      "duplicateGroups": result["duplicates"]["groupCount"],
                      "removalAuthorized": result["policy"]["removalAuthorized"],
                      "actualIPA": result["actualIPA"]}, sort_keys=True))
    raise SystemExit(0 if result["passed"] else 1)


if __name__ == "__main__":
    main()
