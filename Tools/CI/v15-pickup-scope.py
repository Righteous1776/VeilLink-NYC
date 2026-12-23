#!/usr/bin/env python3
"""Conservative path decision inside the existing producer job.

Preserve every prior push selector for pickup graft/review/pixel checks and
include their actual shared inputs. Missing base, ambiguous history or a
manual integrated run means review is required, never silently skipped.
"""
from __future__ import annotations
import argparse
import fnmatch
from pathlib import Path
import re
import subprocess

PATTERNS = (
    ".github/workflows/v15-pickup-*.yml",
    ".github/workflows/v15-road-asset-binding.yml",
    ".github/workflows/v15-protection-readiness.yml",
    "Tools/CI/*pickup*",
    "Tools/CI/build-v15-road-runtime.sh",
    "Tools/CI/v15-road-rebuild-provenance.py",
    "Tools/CI/stage-v15-road-runtime.py",
    "Tools/CI/verify-v15-road-bundle.py",
    "Tools/CI/v15-road-runtime-staging.py",
    "Tools/CI/*v15-transport*",
    "Tools/CI/extend-v15-road-textures.py",
    "Tests/Native/Pickup*/**",
    "Tests/Native/test-v15-pickup-*.py",
    "Tests/Native/RoadFleetProfileDump.cpp",
    "Tests/Native/RoadAssetBindingHarness/**",
    "Tests/Native/RoadRebuildHarness/**",
    "Tests/Native/TransportAssetHarness/**",
    "Tests/Native/UITests/V15PickupPixelUITests.swift",
    "Engine/Native/**",
    "Apps/NYC-iOS/NativeV8/NYCV15Pickup*.swift",
    "Apps/NYC-iOS/NativeV8/NYCV15Road*.swift",
    "Apps/NYC-iOS/NativeV8/NYCV14IndexedVehicle.swift",
    "Apps/NYC-iOS/NativeV8/NYCV14GPUTexture.swift",
    "Apps/NYC-iOS/NativeV8/NYCV14VehicleDrawPlan.swift",
    "Apps/NYC-iOS/NativeV8/NYCV14VehicleCandidate*",
    "Apps/NYC-iOS/VeilLinkNYCApp.swift",
    "project.yml", "package.json", "package-lock.json",
)


def relevant(paths):
    return any(fnmatch.fnmatchcase(path, pattern) for path in paths for pattern in PATTERNS)


def decide(repo, event, before, mode):
    if mode == "force":
        return True, "explicit pickup review"
    if mode != "auto":
        raise ValueError("unknown pickup scope mode")
    if event != "push" or not re.fullmatch(r"[0-9a-f]{40}", before or "") or before == "0" * 40:
        return True, "manual or missing push base"
    # A push can span multiple commits. The shallow checkout may not contain
    # that base; include the review rather than assuming nothing changed.
    if subprocess.run(["git", "merge-base", "--is-ancestor", before, "HEAD"], cwd=repo,
                      stdout=subprocess.PIPE, stderr=subprocess.PIPE).returncode != 0:
        return True, "unavailable or non-ancestor push base"
    result = subprocess.run(["git", "diff", "--name-only", "--no-renames", "-z", before, "HEAD"],
                            cwd=repo, check=True, stdout=subprocess.PIPE)
    paths = [name.decode("utf-8") for name in result.stdout.split(b"\0") if name]
    required = relevant(paths)
    return required, "pickup dependency changed" if required else "no pickup dependency changed"


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo", type=Path, default=Path("."))
    parser.add_argument("--event", required=True)
    parser.add_argument("--before", default="")
    parser.add_argument("--mode", default="auto")
    parser.add_argument("--github-output", type=Path, required=True)
    args = parser.parse_args()
    required, reason = decide(args.repo, args.event, args.before, args.mode)
    with args.github_output.open("a", encoding="utf-8") as stream:
        stream.write("required=" + ("true" if required else "false") + "\n")
    print("V15_PICKUP_SCOPE", "required" if required else "unchanged", reason)
