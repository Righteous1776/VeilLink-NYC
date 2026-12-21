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
import os
from pathlib import Path
import platform as platform_info
import secrets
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


def file_sha256(path):
    digest = hashlib.sha256()
    with Path(path).open("rb") as stream:
        while True:
            chunk = stream.read(1024 * 1024)
            if not chunk:
                break
            digest.update(chunk)
    return digest.hexdigest()


def canonical_sha256(value):
    material = json.dumps(value, sort_keys=True, separators=(",", ":"),
                          ensure_ascii=False, allow_nan=False).encode("utf-8")
    return hashlib.sha256(material).hexdigest()


def ci_environment():
    names = ("GITHUB_SHA", "GITHUB_REPOSITORY", "GITHUB_WORKFLOW", "GITHUB_JOB",
             "GITHUB_RUN_ID", "GITHUB_RUN_NUMBER", "GITHUB_RUN_ATTEMPT",
             "GITHUB_EVENT_NAME", "GITHUB_SERVER_URL", "RUNNER_OS", "RUNNER_ARCH",
             "ImageOS")
    return {name: os.environ.get(name, "") for name in names}


def build_evidence_material(*, source_commit, execution_id, instance_id, name, kind,
                            sources, source_hashes, compiler, optimization,
                            compile_exit, run_exit, output_file, output_bytes,
                            output_sha256, markers, markers_missing, last_line,
                            duration_ms, status):
    return {
        "sourceCommit": source_commit,
        "executionID": execution_id,
        "instanceID": instance_id,
        "name": name,
        "kind": kind,
        "sources": sources,
        "sourceHashes": source_hashes,
        "compiler": compiler,
        "optimization": optimization,
        "compileExit": compile_exit,
        "runExit": run_exit,
        "outputFile": output_file,
        "outputBytes": output_bytes,
        "outputSHA256": output_sha256,
        "markersRequired": markers,
        "markersMissing": markers_missing,
        "lastLine": last_line,
        "durationMS": duration_ms,
        "status": status,
    }


def evidence_digest(material):
    return canonical_sha256(material)


def run_suite(repo, scratch, name, kind, sources, markers, execution_id, outputs_dir):
    started = time.monotonic()
    dependencies = list(SUITE_DEPENDENCIES.get(name, []))
    source_hashes = {source: file_sha256(repo / source)
                     for source in list(sources) + dependencies}
    instance_id = hashlib.sha256((execution_id + ":" + name).encode("utf-8")).hexdigest()[:32]
    output_file = name + ".stdout"
    row = {"name": name, "kind": kind, "sources": sources,
           "sourceHashes": source_hashes, "instanceID": instance_id,
           "markersRequired": markers, "markersMissing": [],
           "optimization": "-O" if kind == "swift" else "-O2",
           "outputFile": output_file}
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
        row["compileExit"] = compiled.returncode
        row["runExit"] = None
        row["detail"] = "compile failed: " + compiled.stderr[-400:]
        row["durationMS"] = int((time.monotonic() - started) * 1000)
        return row, b""
    executed = subprocess.run([str(binary)], capture_output=True,
                              timeout=240, check=False, cwd=repo)
    raw = executed.stdout
    output = raw.decode("utf-8", "replace")
    output_path = outputs_dir / output_file
    with output_path.open("xb") as stream:
        stream.write(raw)
    row["runExit"] = executed.returncode
    row["outputBytes"] = len(raw)
    row["outputSHA256"] = hashlib.sha256(raw).hexdigest()
    row["markersMissing"] = [marker for marker in markers if marker not in output]
    row["status"] = ("passed" if executed.returncode == 0 and not row["markersMissing"]
                     else "failed")
    lines = [line for line in output.strip().splitlines() if line.strip()]
    row["lastLine"] = lines[-1][:240] if lines else ""
    row["durationMS"] = int((time.monotonic() - started) * 1000)
    material = build_evidence_material(
        source_commit=None, execution_id=execution_id, instance_id=instance_id,
        name=name, kind=kind, sources=sources, source_hashes=source_hashes,
        compiler=row["compiler"], optimization=row["optimization"],
        compile_exit=row["compileExit"], run_exit=row["runExit"],
        output_file=output_file, output_bytes=row["outputBytes"],
        output_sha256=row["outputSHA256"], markers=markers,
        markers_missing=row["markersMissing"], last_line=row["lastLine"],
        duration_ms=row["durationMS"], status=row["status"])
    row["_evidenceMaterial"] = material
    return row, raw


def run_regression(repo, source_commit, outputs_dir):
    repo = Path(repo).resolve()
    outputs_dir = Path(outputs_dir).resolve()
    require(len(source_commit) == 40 and all(c in "0123456789abcdef" for c in source_commit),
            "exact source commit required")
    require(outputs_dir.is_dir() and not outputs_dir.is_symlink(),
            "existing private outputs directory required")
    platform = sys.platform
    execution_id = secrets.token_hex(32)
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
            for source in list(sources) + list(SUITE_DEPENDENCIES.get(name, [])):
                require((repo / source).is_file(), "suite source missing: " + source)
            row, output = run_suite(repo, scratch, name, kind, sources, markers,
                                    execution_id, outputs_dir)
            material = row.pop("_evidenceMaterial", None)
            if material is not None:
                material["sourceCommit"] = source_commit
                row["evidenceID"] = evidence_digest(material)
            rows.append(row)
            print("%s: %s (%d ms) %s" % (name, row["status"], row.get("durationMS", 0),
                                         row.get("lastLine", "")), flush=True)
            if row["status"] != "passed" and output:
                print(output.decode("utf-8", "replace")[-1200:], file=sys.stderr, flush=True)
    swiftc = shutil.which("swiftc")
    cxx = shutil.which("clang++") or shutil.which("g++")
    passed = all(row["status"] == "passed" for row in rows)
    return {
        "schema": SCHEMA,
        "sourceCommit": source_commit,
        "executionID": execution_id,
        "instanceExecutionID": execution_id,
        "outputsDirectory": outputs_dir.name,
        "executionEnvironment": {
            "platform": sys.platform,
            "machine": platform_info.machine(),
            "pythonVersion": platform_info.python_version(),
            "ci": ci_environment(),
        },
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
    require(not args.output.exists() and not args.output.is_symlink(),
            "fresh regression output required")
    outputs_dir = args.output.parent / (args.output.stem + "-outputs")
    outputs_dir.mkdir(parents=True, exist_ok=False)
    result = run_regression(args.repo, args.source_commit, outputs_dir)
    with args.output.open("x", encoding="utf-8") as stream:
        json.dump(result, stream, sort_keys=True, ensure_ascii=False, indent=2)
        stream.write("\n")
    print(json.dumps({"passed": result["passed"], "platform": result["platform"],
                      "executionID": result["executionID"],
                      "suites": {row["name"]: row["status"] for row in result["suites"]},
                      "actualIPA": False}, sort_keys=True))
    raise SystemExit(0 if result["passed"] else 1)


if __name__ == "__main__":
    main()