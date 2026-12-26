#!/usr/bin/env python3
"""Measured prepack archive estimate and 500 MB target disposition (S4).

Recompute the declared file-only ZIP model from the actual release-equivalent
simulator app census. This is a reproducible estimate from exact pinned inputs,
not an upper bound for arbitrary ZIP writers, not a final IPA measurement
and not packaging or signing authorization.
"""
from __future__ import annotations

import argparse
from collections import defaultdict
import hashlib
import importlib.util
import json
from pathlib import Path
import stat

SCHEMA = "nyc-v15-prepack-estimate.v1"
TARGET_BYTES = 500_000_000
PREFIX = "Payload/VeilLinkNYC.app/"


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


def read_json(path, cap=128 * 1024 * 1024):
    path = Path(path)
    info = path.lstat()
    require(stat.S_ISREG(info.st_mode) and 0 < info.st_size <= cap,
            "invalid JSON receipt: " + path.name)
    raw = path.read_bytes()
    require(len(raw) == info.st_size, "receipt changed while reading")
    return json.loads(raw)


def disposition_for(archive_bytes, target_bytes=TARGET_BYTES):
    if archive_bytes < target_bytes:
        return {
            "targetDisposition": "below-target-no-revised-ceiling-required",
            "modeledBelowTarget": True,
            "proposedRevisedCeiling": None,
            "ownerApprovalRequiredForRevisedCeiling": False,
            "explicitPackagingAuthorizationRequired": True,
        }
    return {
        "targetDisposition": "above-target-minimal-ceiling-proposal-required",
        "modeledBelowTarget": False,
        "proposedRevisedCeiling": None,
        "ownerApprovalRequiredForRevisedCeiling": True,
        "explicitPackagingAuthorizationRequired": True,
    }


def top_level_root(path):
    if path.startswith("NativeWorld/"):
        pieces = path.split("/")
        return "NativeWorld/" + pieces[1] if len(pieces) >= 2 else "NativeWorld"
    return path.split("/", 1)[0] if "/" in path else "(bundle-root)"


def inspect(evidence_dir, source_commit, package_inventory=None, require_tracked_world=False):
    require(isinstance(source_commit, str) and len(source_commit) == 40
            and all(ch in "0123456789abcdef" for ch in source_commit),
            "exact source commit required")
    evidence = Path(evidence_dir).resolve()
    census = read_json(evidence / "base-size.json")
    provenance = read_json(evidence / "base-provenance.json")
    joined = read_json(evidence / "base-joined.json")
    embedded = read_json(evidence / "embedded-regional-membership.json")
    checks = {}

    def check(name, condition, detail):
        checks[name] = {"pass": bool(condition), "detail": detail}

    scope_ok = (provenance.get("schema") == "nyc-v15-app-provenance.v1"
                and census.get("schema") == c.SCHEMA
                and provenance.get("sourceCommit") == source_commit
                and provenance.get("bundle", {}).get("embeddedSourceCommit") == source_commit
                and provenance.get("sourceBinding") == "embedded-match"
                and provenance.get("bundle", {}).get("platform") == "iPhoneSimulator"
                and census.get("actualIPA") is False
                and census.get("releaseAccepted") is False
                and provenance.get("actualIPA") is False
                and provenance.get("releaseAccepted") is False
                and joined.get("actualIPA") is False
                and joined.get("releaseAccepted") is False)
    check("exactSourceAndReleaseEquivalentScope", scope_ok, {
        "sourceCommit": provenance.get("sourceCommit"),
        "embeddedSourceCommit": provenance.get("bundle", {}).get("embeddedSourceCommit"),
        "sourceBinding": provenance.get("sourceBinding"),
        "bundlePlatform": provenance.get("bundle", {}).get("platform"),
        "actualIPA": joined.get("actualIPA"),
        "releaseAccepted": joined.get("releaseAccepted"),
    })

    census_sha = pin(census)
    provenance_sha = pin(provenance)
    coverage = load_module("v15-resource-closure-model").coverage(
        {row["path"]: row for row in census["files"]})
    missing_lookup_families = [name for name, group in coverage.items() if not group["present"]]
    inventory_matches = False
    tracked_world_bound = False
    if package_inventory is not None:
        inventory = read_json(package_inventory)
        app = inventory.get("appInventory", {})
        package_checks = inventory.get("checks", {})
        inventory_matches = (
            inventory.get("schema") == "nyc-v15-package-input-inventory.v1"
            and inventory.get("sourceCommit") == source_commit
            and inventory.get("passed") is True
            and inventory.get("actualIPA") is False
            and inventory.get("releaseAccepted") is False
            and app.get("censusSHA256") == census_sha
            and app.get("provenanceSHA256") == provenance_sha
            and app.get("memberIdentitySHA256") == joined.get("memberIdentitySHA256")
            and app.get("modeledArchiveBytes") == census.get("modeledZIP", {}).get("archiveBytes")
            and package_checks.get("actualAppMembership", {}).get("pass") is True
        )
        supplemental = package_checks.get("sameSourceSupplementalWorldMembership", {})
        tracked_world_bound = (
            inventory_matches and not missing_lookup_families
            and supplemental.get("pass") is True
            and supplemental.get("detail", {}).get("coverage") == coverage
        )
        check("exactAppPackageInventory", inventory_matches, {
            "inventorySHA256": pin(inventory), "sourceCommit": inventory.get("sourceCommit"),
        })
    if require_tracked_world:
        check("trackedWorldScope", tracked_world_bound, {
            "missingLookupFamilies": missing_lookup_families,
            "supplementalMembershipBound": tracked_world_bound,
        })
    join_ok = False
    join_detail = {}
    try:
        j.verify_pins(census, provenance, census_sha, provenance_sha, source_commit)
        recomputed_join = j.join(census, provenance, census_sha, provenance_sha,
                                 source_commit)
        prefix = "NativeWorld/V15RegionalCandidate/"
        region_rows = [dict(path=row["path"][len(prefix):],
                            bytes=row["logicalBytes"], sha256=row["sha256"])
                       for row in census["files"] if row["path"].startswith(prefix)]
        embedded_ok = (embedded.get("schema") ==
                       "nyc-v15-embedded-regional-membership.v1"
                       and embedded.get("root") == "NativeWorld/V15RegionalCandidate"
                       and embedded.get("exactSourceMembership") is True
                       and embedded.get("bundledInSimulatorApp") is True
                       and embedded.get("candidateInstalled") is True
                       and embedded.get("actualIPA") is False
                       and embedded.get("releaseAccepted") is False
                       and embedded.get("memberCount") == len(region_rows)
                       and embedded.get("logicalBytes") ==
                       sum(row["bytes"] for row in region_rows)
                       and embedded.get("inventorySHA256") == pin(region_rows))
        join_ok = (joined == recomputed_join and embedded_ok
                   and joined.get("sourceCommit") == source_commit
                   and joined.get("censusSHA256") == census_sha
                   and joined.get("provenanceSHA256") == provenance_sha
                   and joined.get("reviewFlags") == []
                   and joined.get("memberCount") == census.get("inputFiles") ==
                   provenance.get("memberCount")
                   and joined.get("logicalBytes") == census.get("logicalBytes") ==
                   provenance.get("logicalBytes"))
        join_detail = {
            "censusSHA256": census_sha,
            "provenanceSHA256": provenance_sha,
            "memberCount": joined.get("memberCount"),
            "logicalBytes": joined.get("logicalBytes"),
            "memberIdentitySHA256": joined.get("memberIdentitySHA256"),
            "reviewFlags": joined.get("reviewFlags"),
            "embeddedRegionalMembershipExact": embedded_ok,
        }
    except Exception as error:
        join_detail = {"error": str(error)}
    check("receiptPinsAndCompleteInventoryJoin", join_ok, join_detail)

    rows = census.get("files", [])
    method_fields = {
        "model": "file-only ZIP32 with conservative ZIP64 extras if thresholds reached",
        "compression": "each member independently DEFLATE compressionLevel=6; STORE when DEFLATE is not smaller",
        "prefix": census.get("prefix"),
        "zlibVersion": census.get("zlibVersion"),
        "forbiddenZipFeatures": [
            "encryption", "data descriptors", "directory records", "alignment",
            "extended timestamps", "archive comment", "final signing changes",
        ],
        "estimateIsNotAntiUpperBound": True,
        "finalArchiveMeasured": False,
    }
    modeled_methods = sorted({row.get("modeledMethod") for row in rows})
    method_ok = (c.TARGET == TARGET_BYTES and census.get("targetBytes") == TARGET_BYTES
                 and census.get("prefix") == PREFIX
                 and census.get("compressionLevel") == 6
                 and isinstance(census.get("zlibVersion"), str)
                 and bool(census.get("zlibVersion"))
                 and set(modeled_methods) <= {"deflate", "store"}
                 and all(row.get("modeledMethod") in ("deflate", "store")
                         and row.get("reviewFlags") == [] for row in rows))
    check("declaredZipMethod", method_ok, {
        "declaredMethod": method_fields,
        "observedModeledMethods": modeled_methods,
        "compressionLevel": census.get("compressionLevel"),
        "zlibVersion": census.get("zlibVersion"),
    })

    # Recompute the ZIP model and both category/root breakdowns from member rows.
    recomputed_rows = [dict(row) for row in rows]
    recomputed_model = c.zip_model(recomputed_rows, census.get("prefix", PREFIX))
    modeled = census.get("modeledZIP", {})
    arithmetic_ok = (
        isinstance(modeled, dict)
        and recomputed_model == modeled
        and all(row.get("modeledMemberBytes") == new.get("modeledMemberBytes")
                for row, new in zip(rows, recomputed_rows))
        and sum(row["modeledPayloadBytes"] for row in rows) == modeled.get("payloadBytes")
        and modeled.get("archiveBytes") ==
        modeled.get("localBytes", -1) + modeled.get("centralBytes", -1) +
        modeled.get("endBytes", -1)
        and sum(row["logicalBytes"] for row in rows) == census.get("logicalBytes")
        and len(rows) == census.get("inputFiles")
        and census.get("modeledMarginBytes") ==
        TARGET_BYTES - modeled.get("archiveBytes", TARGET_BYTES)
        and census.get("modeledBelowTarget") is
        (modeled.get("archiveBytes", TARGET_BYTES) < TARGET_BYTES)
        and joined.get("modeledArchiveBytes") == modeled.get("archiveBytes")
        and joined.get("modeledMarginBytes") == census.get("modeledMarginBytes")
        and joined.get("archiveEndBytes") == modeled.get("endBytes")
    )
    category = defaultdict(lambda: {"files": 0, "logicalBytes": 0,
                                    "modeledMemberBytes": 0})
    roots = defaultdict(lambda: {"files": 0, "logicalBytes": 0,
                                 "modeledMemberBytes": 0})
    for row in recomputed_rows:
        for bucket in (category[row["category"]], roots[top_level_root(row["path"])]):
            bucket["files"] += 1
            bucket["logicalBytes"] += row["logicalBytes"]
            bucket["modeledMemberBytes"] += row["modeledMemberBytes"]
    category = dict(sorted(category.items()))
    roots = dict(sorted(roots.items()))
    category_ok = (
        category == census.get("categoryTotals")
        and set(category) == set(joined.get("categoryArchiveBytes", {}))
        and all(category[name]["modeledMemberBytes"] ==
                joined["categoryArchiveBytes"][name] for name in category)
        and sum(item["modeledMemberBytes"] for item in category.values()) +
        modeled.get("endBytes", 0) == modeled.get("archiveBytes")
    )
    check("zipArithmeticAndBreakdowns", arithmetic_ok and category_ok, {
        "modeledZIP": modeled,
        "categoryTotals": category,
        "rootTotals": roots,
        "archiveEndBytes": modeled.get("endBytes"),
        "categoryArithmeticMatchesJoin": category_ok,
    })

    archive_bytes = modeled.get("archiveBytes")
    margin = TARGET_BYTES - archive_bytes if isinstance(archive_bytes, int) else None
    disposition = disposition_for(archive_bytes if isinstance(archive_bytes, int) else TARGET_BYTES)
    utilization = (round(archive_bytes * 100.0 / TARGET_BYTES, 4)
                   if isinstance(archive_bytes, int) else None)
    target_ok = (
        isinstance(archive_bytes, int)
        and archive_bytes < TARGET_BYTES
        and margin == census.get("modeledMarginBytes") == joined.get("modeledMarginBytes")
        and census.get("modeledBelowTarget") is True
        and disposition["targetDisposition"] ==
        "below-target-no-revised-ceiling-required"
        and disposition["ownerApprovalRequiredForRevisedCeiling"] is False
        and disposition["explicitPackagingAuthorizationRequired"] is True
    )
    check("target500MBCeilingAndDisposition", target_ok, {
        "targetBytes": TARGET_BYTES,
        "modeledArchiveBytes": archive_bytes,
        "modeledMarginBytes": margin,
        "utilizationPercent": utilization,
        **disposition,
        "finalArchiveMeasured": False,
        "actualIPA": False,
        "releaseAccepted": False,
    })

    duplicate_groups = defaultdict(list)
    for row in rows:
        duplicate_groups[(row["sha256"], row["logicalBytes"])].append(row)
    repeated_logical = 0
    repeated_modeled = 0
    for (_, logical), members in duplicate_groups.items():
        if len(members) < 2:
            continue
        members.sort(key=lambda item: item["path"])
        repeated_logical += logical * (len(members) - 1)
        repeated_modeled += sum(item["modeledPayloadBytes"] for item in members[1:])
    duplicate_ok = (
        census.get("reviewFlaggedFiles") == 0
        and joined.get("reviewFlags") == []
        and repeated_logical == census.get("duplicateLogicalBytes")
        and repeated_modeled == census.get("duplicateModeledPayloadBytes")
        and len([m for m in duplicate_groups.values() if len(m) > 1]) ==
        len(census.get("duplicateGroups", []))
    )
    check("reviewFlagsClearAndDuplicatesRetained", duplicate_ok, {
        "reviewFlaggedFiles": census.get("reviewFlaggedFiles"),
        "duplicateGroups": len(census.get("duplicateGroups", [])),
        "duplicateLogicalBytes": census.get("duplicateLogicalBytes"),
        "duplicateModeledPayloadBytes": census.get("duplicateModeledPayloadBytes"),
        "deduplicated": False,
        "duplicatesRetained": True,
        "removalAuthorized": False,
    })

    limits_ok = (
        provenance.get("bundle", {}).get("platform") == "iPhoneSimulator"
        and provenance.get("externalDSYM", {}).get("uuidMatch") is True
        and provenance.get("externalDSYM", {}).get("bundled") is False
        and joined.get("noticeLicenseComplete") is False
        and joined.get("dependencyClosureAccepted") is False
        and census.get("actualIPA") is False
        and census.get("releaseAccepted") is False
    )
    check("scopeLimitationsPreserved", limits_ok, {
        "platform": provenance.get("bundle", {}).get("platform"),
        "externalDSYM": provenance.get("externalDSYM"),
        "noticeLicenseComplete": joined.get("noticeLicenseComplete"),
        "dependencyClosureAccepted": joined.get("dependencyClosureAccepted"),
        "actualIPA": census.get("actualIPA"),
        "releaseAccepted": census.get("releaseAccepted"),
        "finalArchiveMeasured": False,
        "packagingAuthorized": False,
    })

    passed = all(row["pass"] for row in checks.values())
    # Report a computed minimum for the measured scope only. Authorization
    # and final release dependencies remain independent of this calculation.
    minimum_ceiling = archive_bytes + 1 if isinstance(archive_bytes, int) and all(
        row["pass"] for name, row in checks.items() if name != "target500MBCeilingAndDisposition"
    ) else None
    return {
        "schema": SCHEMA,
        "gate": "S4",
        "sourceCommit": source_commit,
        "bundlePlatform": provenance.get("bundle", {}).get("platform"),
        "passed": passed,
        "s4Accepted": False,
        "inputCoverage": {
            "sameAppInventoryBound": inventory_matches,
            "trackedWorldMembershipBound": tracked_world_bound,
            "missingLookupFamilies": missing_lookup_families,
            "releaseInputClosureVerified": False,
        },
        "scope": "measured prepack estimate from exact release-equivalent simulator app census under the declared file-only ZIP model; no packaging, IPA, signing, release acceptance or license closure",
        "targetBytes": TARGET_BYTES,
        "declaredMethod": method_fields,
        "estimate": {
            "memberCount": census.get("inputFiles"),
            "logicalBytes": census.get("logicalBytes"),
            "modeledZIP": modeled,
            "modeledArchiveBytes": archive_bytes,
            "modeledMarginBytes": margin,
            "utilizationPercent": utilization,
            "minimumExclusiveCeilingForMeasuredScopeBytes": minimum_ceiling,
            "modeledBelowTarget": isinstance(archive_bytes, int) and archive_bytes < TARGET_BYTES,
            **disposition,
            "finalArchiveMeasured": False,
            "actualIPA": False,
            "releaseAccepted": False,
        },
        "categoryBreakdown": category,
        "rootBreakdown": roots,
        "duplicates": {
            "groupCount": len(census.get("duplicateGroups", [])),
            "duplicateLogicalBytes": census.get("duplicateLogicalBytes"),
            "duplicateModeledPayloadBytes": census.get("duplicateModeledPayloadBytes"),
            "allRetained": True,
            "deduplicated": False,
            "removalAuthorized": False,
        },
        "evidenceIdentity": {
            "censusSHA256": census_sha,
            "provenanceSHA256": provenance_sha,
            "memberIdentitySHA256": census.get("inputIdentitySHA256"),
            "inputFiles": census.get("inputFiles"),
            "logicalBytes": census.get("logicalBytes"),
            "sourceBinding": provenance.get("sourceBinding"),
            "embeddedRegionalMembershipSHA256": embedded.get("inventorySHA256"),
        },
        "limitations": [
            "estimate covers the actual release-equivalent iPhoneSimulator NativeRC app bundle only",
            "final signed device IPA is not produced or measured",
            "ZIP model is deterministic estimate, not an upper bound on arbitrary ZIP producers",
            "license/notice/dependency closure and owner packaging authorization remain separate",
            "no payload removed or deduplicated",
        ],
        "checks": checks,
        "finalArchiveMeasured": False,
        "packagingAuthorized": False,
        "actualIPA": False,
        "releaseAccepted": False,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app-evidence-dir", type=Path, required=True)
    parser.add_argument("--source-commit", required=True)
    parser.add_argument("--package-inventory", type=Path)
    parser.add_argument("--require-tracked-world", action="store_true")
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    result = inspect(args.app_evidence_dir, args.source_commit, args.package_inventory,
                     args.require_tracked_world)
    with args.output.open("x", encoding="utf-8") as stream:
        json.dump(result, stream, sort_keys=True, ensure_ascii=False, indent=2)
        stream.write("\n")
    print("V15_PREPACK_ESTIMATE",
          "PASS" if result["passed"] else "FAIL",
          json.dumps({"passed": result["passed"],
                      "modeledArchiveBytes": result["estimate"]["modeledArchiveBytes"],
                      "modeledMarginBytes": result["estimate"]["modeledMarginBytes"],
                      "targetDisposition": result["estimate"]["targetDisposition"],
                      "trackedWorldMembershipBound": result["inputCoverage"]["trackedWorldMembershipBound"],
                      "s4Accepted": result["s4Accepted"],
                      "actualIPA": result["actualIPA"]}, sort_keys=True))
    raise SystemExit(0 if result["passed"] else 1)


if __name__ == "__main__":
    main()
