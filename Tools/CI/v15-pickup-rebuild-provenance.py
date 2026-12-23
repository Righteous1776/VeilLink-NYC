#!/usr/bin/env python3
"""Exact input and same-run provenance for the rebuilt, review-only pickup.

The old schema-1 artifact identifies two historical jobs; a new generation
never borrows those run IDs. Reuse the intact road producer inputs and add
all pickup-specific dependencies. The road receipt links coexistence proof
to the exact four-family pack used by the native and Metal harnesses.
"""
from __future__ import annotations

import hashlib
import importlib.util
import json
from pathlib import Path
import subprocess
import sys

SPEC = importlib.util.spec_from_file_location(
    "road_provenance", Path(__file__).with_name("v15-road-rebuild-provenance.py"))
road = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(road)

ARTIFACT = "NYC-V15-Pickup-Intact-Review-Rebuilt"
LEGACY_RUNS = (49116991649, 49115942310, 49208782548)
INPUTS = (
    ".github/workflows/v15-road-asset-binding.yml",
    ".github/workflows/v15-pickup-review-pack.yml",
    ".github/workflows/v15-pickup-graft.yml",
    ".github/workflows/v15-pickup-pixels.yml",
    ".github/workflows/v15-protection-readiness.yml",
    "Tools/CI/v15-pickup-rebuild-provenance.py",
    "Tools/CI/test-v15-pickup-rebuild.py",
    "Tools/CI/test-v15-road-runtime-staging.py",
    "Tools/CI/test-v15-road-rebuild.py",
    "Tools/CI/build-v15-pickup-review.sh",
    "Tools/CI/v15-pickup-scope.py",
    "Tools/CI/graft-v15-pickup-wheels.py",
    "Tools/CI/render-v15-pickup-review.py",
    "Tools/CI/stage-v15-pickup-review.py",
    "Tools/CI/verify-v15-pickup-review.py",
    "Tools/CI/v15-pickup-simulator-inputs.py",
    "Tools/CI/run-v15-pickup-pixels.sh",
    "Tools/CI/v15-road-runtime-staging.py",
    "Tests/Native/PickupGraftHarness/main.swift",
    "Tests/Native/PickupReviewPackHarness/main.swift",
    "Tests/Native/test-v15-pickup-graft.py",
    "Tests/Native/test-v15-pickup-review.py",
    "Tests/Native/UITests/V15PickupPixelUITests.swift",
    "Apps/NYC-iOS/VeilLinkNYCApp.swift",
    "project.yml",
)


def valid_run(run):
    return road.valid_run(run) and run not in LEGACY_RUNS


def fingerprint(repo):
    repo = Path(repo).resolve()
    rows = [{"path": name, "sha256": road.digest_file(repo / name)}
            for name in sorted(set(INPUTS))]
    material = {"roadRecipeSHA256": road.fingerprint(repo), "pickupInputs": rows}
    return hashlib.sha256(json.dumps(material, sort_keys=True, separators=(",", ":"))
                          .encode("utf-8")).hexdigest()


def road_identity(repo, road_root, commit, run):
    receipt_path = Path(road_root) / "ROAD_RUNTIME.json"
    road.require(receipt_path.is_file() and not receipt_path.is_symlink() and
                 0 < receipt_path.stat().st_size <= 128 * 1024, "road receipt extent")
    receipt = json.loads(receipt_path.read_bytes())
    road.validate(receipt, run, commit, road.fingerprint(repo))
    return road.digest_file(receipt_path)


def build_receipt(repo, commit, run, road_root):
    repo = Path(repo).resolve()
    road.require(valid_run(run), "pickup producer run")
    road.build_receipt(repo, commit, run)
    clean = subprocess.run(["git", "diff", "--quiet", "HEAD", "--", *INPUTS], cwd=repo)
    road.require(clean.returncode == 0, "pickup recipe inputs differ from exact checkout")
    return {"producerCommit": commit, "recipeSHA256": fingerprint(repo),
            "sourceLockSHA256": road.LOCK_SHA256,
            "sourceCommit": road.SOURCE_COMMIT,
            "roadReceiptSHA256": road_identity(repo, road_root, commit, run)}


def validate(receipt, run, commit, recipe, road_receipt_sha):
    road.require(type(receipt.get("schema")) is int and receipt["schema"] == 2 and
                 receipt.get("sourceCommit") == road.SOURCE_COMMIT, "pickup rebuilt source identity")
    road.require(valid_run(run) and receipt.get("graftRun") == receipt.get("gpuRun") == run,
                 "pickup same-run provenance")
    road.require(road.hex_string(commit, 40) and receipt.get("producerCommit") == commit,
                 "pickup producer commit mismatch")
    road.require(road.hex_string(recipe, 64) and receipt.get("recipeSHA256") == recipe,
                 "pickup recipe fingerprint mismatch")
    road.require(receipt.get("sourceLockSHA256") == road.LOCK_SHA256, "pickup original source lock")
    road.require(road.hex_string(road_receipt_sha, 64) and receipt.get("roadReceiptSHA256") == road_receipt_sha,
                 "pickup four-family road receipt mismatch")


if __name__ == "__main__":
    print(fingerprint(Path(sys.argv[1])))
