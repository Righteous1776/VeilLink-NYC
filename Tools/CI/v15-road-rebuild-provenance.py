#!/usr/bin/env python3
"""Bind regenerated road runtime bytes to the current producer and exact inputs.

A rebuilt pack has a separate schema from the two historical packs. The
legacy source archive identity remains fixed. This recipe is not a signature:
CI also checks the run, checkout, artifact ID, archive digest and resulting
app membership before recording acceptance.
"""
from __future__ import annotations

import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys

SOURCE_COMMIT = "9687180c5d3c71562059e5bb9ef8c6aff6a208ec"
LOCK_SHA256 = "13e9197930591d0ad6c9d60b09209c10015c346e5536b1956904b577bf9548d5"
LEGACY_RUNS = (48207647807, 48309739251, 48962103468)
ARTIFACT = "NYC-V15-Road-Runtime-Rebuilt"
INPUTS = (
    ".github/workflows/v15-road-asset-binding.yml",
    "Tools/CI/build-v15-road-runtime.sh",
    "Tools/CI/v15-road-rebuild-provenance.py",
    "Tools/CI/v15-transport-lock.json",
    "Tools/CI/prepare-v15-transport.py",
    "Tools/CI/convert-v15-transport.mjs",
    "Tools/CI/transcode-v15-transport.mjs",
    "Tools/CI/extend-v15-road-textures.py",
    "Tools/CI/stage-v15-road-runtime.py",
    "Tools/CI/verify-v15-road-bundle.py",
    "package.json", "package-lock.json",
    "Tests/Native/RoadFleetProfileDump.cpp",
    "Tests/Native/TransportAssetHarness/main.swift",
    "Tests/Native/RoadAssetBindingHarness/main.swift",
    "Tests/Native/RoadRebuildHarness/main.swift",
)
# Include transitive native headers and Swift validators. This deliberately
# invalidates reuse on any native world or native V8 source change rather than
# guessing which transitive headers / Swift declarations affect admission.
PREFIXES = ("Engine/Native/", "Apps/NYC-iOS/NativeV8/")


def require(condition, message):
    if not condition:
        raise ValueError(message)


def hex_string(value, length):
    return isinstance(value, str) and re.fullmatch(r"[0-9a-f]{%d}" % length, value) is not None


def valid_run(run):
    return type(run) is int and 0 < run < (1 << 53) and run not in LEGACY_RUNS


def digest_file(path):
    require(path.is_file() and not path.is_symlink(), "regular recipe input: " + str(path))
    with path.open("rb") as stream:
        digest = hashlib.sha256()
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
        return digest.hexdigest()


def fingerprint(repo):
    repo = Path(repo).resolve()
    proc = subprocess.run(["git", "ls-files", "-z", "--", *PREFIXES], cwd=repo,
                          check=True, stdout=subprocess.PIPE)
    native_inputs = [name.decode("utf-8") for name in proc.stdout.split(b"\0") if name]
    require(all(any(x.startswith(prefix) for x in native_inputs) for prefix in PREFIXES),
            "incomplete native recipe input census")
    names = sorted(set(INPUTS + tuple(native_inputs)))
    rows = [{"path": name, "sha256": digest_file(repo / name)} for name in names]
    require(digest_file(repo / "Tools/CI/v15-transport-lock.json") == LOCK_SHA256,
            "original transport lock changed; explicit source-pin review required")
    return hashlib.sha256(json.dumps(rows, sort_keys=True, separators=(",", ":"))
                          .encode("utf-8")).hexdigest()


def build_receipt(repo, commit, run):
    require(hex_string(commit, 40), "producer commit")
    head = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=repo, text=True).strip()
    require(head == commit, "producer checkout does not match exact commit")
    clean = subprocess.run(["git", "diff", "--quiet", "HEAD", "--", *INPUTS, *PREFIXES], cwd=repo)
    require(clean.returncode == 0, "producer recipe inputs differ from exact checkout")
    require(valid_run(run), "producer run")
    return {"producerCommit": commit, "recipeSHA256": fingerprint(repo),
            "sourceLockSHA256": LOCK_SHA256}


def validate(receipt, run, commit=None, recipe=None):
    require(receipt.get("schema") == 2 and receipt.get("sourceCommit") == SOURCE_COMMIT,
            "rebuilt receipt source")
    require(valid_run(run) and receipt.get("bindingRun") == receipt.get("conversionRun") == run,
            "rebuilt receipt same-run provenance")
    require(hex_string(receipt.get("producerCommit"), 40), "rebuilt producer commit")
    require(hex_string(receipt.get("recipeSHA256"), 64), "rebuilt recipe fingerprint")
    require(receipt.get("sourceLockSHA256") == LOCK_SHA256, "rebuilt source lock")
    if commit is not None:
        require(receipt["producerCommit"] == commit, "rebuilt producer commit mismatch")
    if recipe is not None:
        require(receipt["recipeSHA256"] == recipe, "rebuilt recipe mismatch")


if __name__ == "__main__":
    print(fingerprint(Path(sys.argv[1])))
