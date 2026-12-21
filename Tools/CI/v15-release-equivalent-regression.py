#!/usr/bin/env python3
"""Release-equivalent optimized harness regression receipt (no packaging).

Compiles the existing portable owner regressions with the same optimization
level as the NativeRC/Release configurations (`swiftc -O`, C++ `-O2`) and
records exact source commit, compiler identity, exit codes, output digests and
required PASS markers. The checkpoint disk suite requires Apple's `simd`
module and therefore runs only on macOS; the protection readiness report
requires its receipt before granting scoped P4 evidence.
"""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time

SCHEMA = "nyc-v15-release-equivalent-regression.v1"
PEDESTRIAN = [
    "Apps/NYC-iOS/NativeV8/NYCV12WorldAuthority.swift",
    "Apps/NYC-iOS/NativeV8/NYCV12ActorCheckpoint.swift",
    "Apps/NYC-iOS/NativeV8/NYCV12Pedestrians.swift",
    "Tests/Native/PedestrianHarness/main.swift",
]
MOBILITY = [
    "Apps/NYC-iOS/NativeV8/NYCV10HUDLayout.swift",
    "Apps/NYC-iOS/NativeV8/NYCV10Mobility.swift",
    "Tests/Native/MobilityHarness/main.swift",
]
RUNTIME = [
    "Apps/NYC-iOS/NativeV8/NYCV15CivicCourt.swift",
    "Apps/NYC-iOS/NativeV8/NYCV15Hospital.swift",
    "Apps/NYC-iOS/NativeV8/NYCV15Lodging.swift",
    "Apps/NYC-iOS/NativeV8/NYCV8Runtime.swift",
    "Apps/NYC-iOS/NativeV8/NYCV15RetailCatalog.swift",
    "Apps/NYC-iOS/NativeV8/NYCV15RetailSpace.swift",
    "Apps/NYC-iOS/NativeV8/NYCV15RetailMesh.swift",
    "Tests/Native/RuntimeHarness/main.swift",
]
CHECKPOINT = [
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
]
TRAFFIC = [
    "Engine/Native/World/NYCTraffic.cpp",
    "Tests/Native/TrafficTests.cpp",
]
SUITES = (
    ("pedestrian", "swift", PEDESTRIAN, ["V15_PEDESTRIAN_PARKED_SWEEP PASS"], "all"),
    ("mobility", "swift", MOBILITY, ["V15 multi-road wheel parked indicators PASS"], "all"),
    ("runtime", "swift", RUNTIME, ["V15_TERMINAL_HEALTH_LIFECYCLE PASS"], "all"),
    ("checkpoint-v3", "swift", CHECKPOINT, ["V15_EXACT_RECOVERY_DISK PASS"], "darwin"),
    ("traffic-native", "cpp", TRAFFIC,
     ["V8 traffic bounded population, lane gap and distant eviction PASS"], "all"),
)


def require(condition, message):
    if not condition:
        raise ValueError(message)


def tool_version(executable):
    done = subprocess.run([executable, "--version"], capture_output=True, text=True,
                          timeout=30, check=False)
    text = (done.stdout or done.stderr).splitlines()
    return text[0][:200] if text else "unknown"


def run_suite(repo, scratch, name, kind, sources, markers):
    started = time.monotonic()
    row = {"name": name, "kind": kind, "sources": sources,
           "markersRequired": markers, "markersMissing": [],
           "optimization": "-O" if kind == "swift" else "-O2"}
    if kind == "swift":
        compiler = shutil.which("swiftc")
        require(compiler is not None, "swiftc unavailable for release-equivalent regression")
        binary = scratch / name
        compile_command = [compiler, "-O"] + [str(repo / source) for source in sources] + [
            "-o", str(binary)]
    else:
        compiler = shutil.which("clang++") or shutil.which("g++")
        require(compiler is not None, "C++ compiler unavailable")
        binary = scratch / name
        flags = ["-std=c++20", "-O2", "-Wall", "-Wextra", "-Werror"]
        compile_command = [compiler] + flags + [str(repo / source) for source in sources] + [
            "-o", str(binary)]
    row["compiler"] = tool_version(compiler)
    compiled = subprocess.run(compile_command, capture_output=True, text=True,
                              timeout=420, check=False, cwd=repo)
    row["compileExit"] = compiled.returncode
    if compiled.returncode != 0:
        row["status"] = "failed"
        row["detail"] = "compile failed: " + compiled.stderr[-400:]
        row["durationMS"] = int((time.monotonic() - started) * 1000)
        return row, ""
    executed = subprocess.run([str(binary)], capture_output=True, text=True,
                              timeout=240, check=False, cwd=repo)
    output = executed.stdout
    row["runExit"] = executed.returncode
    row["outputBytes"] = len(output.encode("utf-8"))
    row["outputSHA256"] = hashlib.sha256(output.encode("utf-8", "replace")).hexdigest()
    row["markersMissing"] = [marker for marker in markers if marker not in output]
    row["status"] = ("passed" if executed.returncode == 0 and not row["markersMissing"]
                     else "failed")
    lines = [line for line in output.strip().splitlines() if line.strip()]
    row["lastLine"] = lines[-1][:240] if lines else ""
    row["durationMS"] = int((time.monotonic() - started) * 1000)
    return row, output


def run_regression(repo, source_commit):
    repo = Path(repo).resolve()
    require(len(source_commit) == 40 and all(c in "0123456789abcdef" for c in source_commit),
            "exact source commit required")
    platform = sys.platform
    rows = []
    skipped = []
    with tempfile.TemporaryDirectory(prefix="nyc-release-regression-") as directory:
        scratch = Path(directory)
        for name, kind, sources, markers, availability in SUITES:
            if availability == "darwin" and platform != "darwin":
                rows.append({"name": name, "kind": kind, "sources": sources,
                             "markersRequired": markers, "markersMissing": [],
                             "status": "skipped", "skipReason": "requires Apple simd module"})
                skipped.append(name)
                continue
            for source in sources:
                require((repo / source).is_file(), "suite source missing: " + source)
            row, output = run_suite(repo, scratch, name, kind, sources, markers)
            rows.append(row)
            print("%s: %s (%d ms) %s" % (name, row["status"], row.get("durationMS", 0),
                                         row.get("lastLine", "")), flush=True)
            if row["status"] != "passed" and output:
                print(output[-1200:], file=sys.stderr, flush=True)
    swiftc = shutil.which("swiftc")
    cxx = shutil.which("clang++") or shutil.which("g++")
    passed = all(row["status"] == "passed" for row in rows)
    return {
        "schema": SCHEMA,
        "sourceCommit": source_commit,
        "platform": platform,
        "swiftVersion": tool_version(swiftc) if swiftc else "unavailable",
        "cppCompiler": tool_version(cxx) if cxx else "unavailable",
        "optimization": {"swift": "-O", "cpp": "-O2"},
        "suites": rows,
        "skippedSuites": skipped,
        "passed": passed,
        "scope": "optimized portable owner regressions; not a signed IPA or device measurement",
        "actualIPA": False,
        "releaseAccepted": False,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", type=Path, default=Path("."))
    parser.add_argument("--source-commit", required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    result = run_regression(args.repo, args.source_commit)
    with args.output.open("x", encoding="utf-8") as stream:
        json.dump(result, stream, sort_keys=True, ensure_ascii=False, indent=2)
        stream.write("\n")
    print(json.dumps({"passed": result["passed"], "platform": result["platform"],
                      "suites": {row["name"]: row["status"] for row in result["suites"]},
                      "actualIPA": False}, sort_keys=True))
    raise SystemExit(0 if result["passed"] else 1)


if __name__ == "__main__":
    main()