#!/usr/bin/env python3
"""Stage and reverify the exact two same-workflow simulator input packs.

The review pack is isolated from the base NativeRC readiness build. An
actual Metal test may consume it only with the four-family road artifact
from the same run, proven by artifact IDs, archive digests, source checkout,
recipe fingerprints and exact pre/post-Xcode tree membership.
"""
from __future__ import annotations

import argparse
import hashlib
import importlib.util
import os
from pathlib import Path
import re
import sys

sys.dont_write_bytecode = True
HERE = Path(__file__).resolve().parent


def load(name):
    spec = importlib.util.spec_from_file_location(name, HERE / (name + ".py"))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


road = load("v15-road-runtime-staging")
pickup = load("verify-v15-pickup-review")
provenance = pickup.provenance
SCHEMA = "nyc-v15-pickup-simulator-inputs.v1"
PICKUP_ROOT = "NativeWorld/V15PickupReview"


def exact_candidate(payload, name, run, artifact_id, archive_sha):
    road.require(type(artifact_id) is int and artifact_id > 0, "producer artifact ID required")
    road.require(provenance.road.hex_string(archive_sha, 64), "producer archive digest required")
    selected = road.select_artifact(payload, name, run)
    road.require(selected["status"] == "candidate", "same-workflow producer artifact unavailable")
    candidate = selected["candidate"]
    road.require(candidate["artifactId"] == artifact_id, "producer artifact ID mismatch")
    match = next(row for row in payload["artifacts"] if row["name"] == name)
    if match.get("digest") is not None:
        road.require(match["digest"] == "sha256:" + archive_sha, "API artifact digest mismatch")
    return candidate


def verify_download(raw, candidate, archive_sha):
    road.require(len(raw) == candidate["sizeInBytes"] and len(raw) > 0,
                 "pickup archive extent mismatch")
    road.require(hashlib.sha256(raw).hexdigest() == archive_sha,
                 "pickup archive digest mismatch")


def verify_pair(repo, commit, run, road_root, pickup_root):
    identity = provenance.build_receipt(repo, commit, run, road_root)
    road_check = road.default_verify(repo, road_root, run, commit, provenance.road.fingerprint(repo))
    road.require(road_check["passed"], "road pack verification failed: " + road_check["verifierOutputTail"])
    pickup.verify(Path(pickup_root), run, commit, identity["recipeSHA256"], identity["roadReceiptSHA256"])
    return identity


def stage(repo, commit, run, listing, road_id, road_sha, pickup_id, pickup_sha,
          receipt_path, fetch=road.fetch_archive, token=None):
    repo = Path(repo).resolve()
    road.require(provenance.valid_run(run), "exact producer run required")
    road.require(road_id != pickup_id, "distinct producer artifact IDs required")
    payload = road.read_json(listing)
    # Verify both selection identities before any download or staging.
    exact_candidate(payload, road.REBUILT_ARTIFACT, run, road_id, road_sha)
    chosen = exact_candidate(payload, provenance.ARTIFACT, run, pickup_id, pickup_sha)
    root = repo / "Build/NativeWorld"
    road_root = root / "V15RoadRuntime"
    pickup_root = root / "V15PickupReview"
    road_receipt = Path(receipt_path).with_name("PickupRoadStaging.json")
    road.require(not Path(receipt_path).exists() and not road_receipt.exists(), "fresh input receipt required")
    road.require(not road_root.exists() and not pickup_root.exists(), "fresh simulator input roots required")
    # The existing R88 verifier independently checks download archive bytes,
    # exact original source lock, checkout and inventory.
    staged_road = road.stage(repo, commit, run, road.REBUILT_ARTIFACT, listing,
                            road_root, road_receipt, fetch=fetch, token=token,
                            rebuilt_artifact_id=road_id, rebuilt_archive_digest=road_sha)
    raw = fetch(chosen["archiveDownloadURL"], token)
    verify_download(raw, chosen, pickup_sha)
    road.extract_archive(raw, pickup_root)
    identity = verify_pair(repo, commit, run, road_root, pickup_root)
    result = {"schema": SCHEMA, "phase": "staged", "run": run, "commit": commit,
              "identity": identity, "runtimeAdmitted": False, "actualIPA": False,
              "road": {"artifactId": road_id, "archiveSHA256": road_sha,
                       "inventory": staged_road["stagedInventory"]},
              "pickup": {"artifactId": pickup_id, "archiveSHA256": pickup_sha,
                         "archiveBytes": len(raw), "inventory": road.inventory_summary(road.tree_rows(pickup_root))}}
    road.write_receipt(receipt_path, result)
    return result


def finalize(repo, commit, run, app, receipt_path):
    repo = Path(repo).resolve()
    app = Path(app).resolve()
    result = road.read_json(receipt_path)
    road.require(result.get("schema") == SCHEMA and result.get("phase") == "staged" and
                 result.get("run") == run and result.get("commit") == commit and
                 result.get("runtimeAdmitted") is False and result.get("actualIPA") is False,
                 "pickup staging receipt identity")
    road.require(app.is_dir() and not app.is_symlink(), "actual simulator app required")
    road_root = app / road.ROOT
    pickup_root = app / PICKUP_ROOT
    identity = verify_pair(repo, commit, run, road_root, pickup_root)
    road.require(identity == result["identity"], "pickup/road producer identity changed in app")
    for key, target in (("road",road_root),("pickup",pickup_root)):
        expected = result[key]["inventory"]
        actual = road.inventory_summary(road.tree_rows(target))
        road.require(actual == expected and actual["memberCount"] > 0,
                     "simulator app " + key + " membership mismatch")
        result[key]["appInventory"] = actual
    road_receipt = Path(receipt_path).with_name("PickupRoadStaging.json")
    finalized = road.finalize(repo, commit, app, road_receipt, road_receipt)
    road.require(finalized["appMembership"]["verified"] is True and
                 finalized["artifact"]["artifactId"] == result["road"]["artifactId"] and
                 finalized["artifact"]["archiveSHA256"] == result["road"]["archiveSHA256"],
                 "road staging/app verification receipt mismatch")
    result["phase"] = "finalized"
    result["appMembershipVerified"] = True
    road.write_receipt(receipt_path, result)
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="operation", required=True)
    for operation in ("stage", "finalize"):
        cmd = sub.add_parser(operation)
        cmd.add_argument("--repo", type=Path, default=Path("."))
        cmd.add_argument("--source-commit", required=True)
        cmd.add_argument("--run-id", type=int, required=True)
        cmd.add_argument("--receipt", type=Path, required=True)
        if operation == "stage":
            cmd.add_argument("--artifacts-json", type=Path, required=True)
            cmd.add_argument("--road-id", type=int, required=True)
            cmd.add_argument("--road-sha256", required=True)
            cmd.add_argument("--pickup-id", type=int, required=True)
            cmd.add_argument("--pickup-sha256", required=True)
        else:
            cmd.add_argument("--app", type=Path, required=True)
    args = parser.parse_args()
    if args.operation == "stage":
        result = stage(args.repo, args.source_commit, args.run_id,
                       args.artifacts_json, args.road_id, args.road_sha256,
                       args.pickup_id, args.pickup_sha256, args.receipt,
                       token=os.environ.get("GH_TOKEN"))
    else:
        result = finalize(args.repo, args.source_commit, args.run_id, args.app, args.receipt)
    print("V15_PICKUP_SIMULATOR_INPUTS", result["phase"], "same workflow", result["run"],
          "review-only, no IPA")


if __name__ == "__main__":
    main()
