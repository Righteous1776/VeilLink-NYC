#!/usr/bin/env python3
"""Reuse a verified NativeWorld archive only when generation inputs match."""
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import re
import shutil
import stat
import subprocess
import tempfile
import zipfile

WORKFLOW = ".github/workflows/v8-native-core.yml"
NAME = "NYC-V8-native-geographic-lines"
SEED_ID = 16053184270
# Conservative closure: full scene/assets, compiler/support tooling, lockfiles
# and data-bearing configuration. Runtime-only Swift/Metal/C++ and test harness
# changes cannot alter these source factories. The world recipe is hashed too.
INPUTS = (
    "Assets", "Engine/Scene", "Runtime", "Scripts", "Tools",
    "Config", "Packages", "Apps/NYC-iOS/Assets.xcassets",
    "package.json", "package-lock.json", "project.yml",
)
TARGET = Path("Build/NativeWorld")
BEGIN = "# BEGIN ASSET REUSE RESOLVER (not generation recipe)"
END = "# END ASSET REUSE RESOLVER"

def command(*args):
    return subprocess.check_output(args, stderr=subprocess.STDOUT)

def recipe(raw):
    """Canonical original job commands; ignore only reuse plumbing."""
    out, inside, skip = [], False, False
    for line in raw.decode().splitlines():
        if line == "  world-compiler:":
            inside = True
            continue
        if not inside:
            continue
        if re.fullmatch(r"  \S.*:\s*", line):
            break
        t = line.strip()
        if t == BEGIN:
            if skip:
                raise ValueError("nested resolver marker")
            skip = True
            continue
        if t == END:
            if not skip:
                raise ValueError("unexpected resolver marker")
            skip = False
            continue
        if skip or not t or t.startswith("#"):
            continue
        if t in ("- if: steps.reuse.outputs.hit != 'true'", "run: |", "- run: |"):
            continue
        out.append(re.sub(r"^(?:- )?run: ", "", t))
    if not inside or skip or not any("compile-lines.mjs" in x for x in out):
        raise ValueError("world recipe missing or malformed")
    return "\n".join(out).encode()

# Only exact audited release-label substitutions are neutral to world generation.
# All other bytes in these files remain part of the dependency hash.
RELEASE_LABELS = {
    b"project.yml": ((b'0.14.0', b'0.13.0'), (b'0.13.0', b'0.12.0'), (b'NYC V14 RC', b'NYC V13 RC'), (b'NYC V13 RC', b'NYC V12 RC'), (b'V14-RC1', b'V13-RC1'), (b'V13-RC1', b'V12-RC1'), (b'CURRENT_PROJECT_VERSION: "20261206"', b'CURRENT_PROJECT_VERSION: "20261205"')),
    b"Config/NativeRC-Info.plist": ((b'NYC V14 RC', b'NYC V13 RC'), (b'NYC V13 RC', b'NYC V12 RC'),),
    b"Tools/WorldCompiler/package-native-rc.py": ((b'0.14.0', b'0.13.0'), (b'0.13.0', b'0.12.0'), (b'V14-RC1', b'V13-RC1'), (b'V13-RC1', b'V12-RC1')),
    b"Tools/Release/analyze-v12-device.mjs": ((b'0.14.0', b'0.13.0'), (b'0.13.0', b'0.12.0'),),
}

def fingerprint(sha):
    # Git tree entries include object ID, mode, and path, avoiding checkout or
    # local-cache contamination. Exclude only the CI resolver implementation.
    entries = command("git", "ls-tree", "-rz", sha, "--", *INPUTS).split(b"\0")
    relevant = []
    for entry in entries:
        if not entry:
            continue
        meta, path = entry.split(b"\t", 1)
        if path.startswith(b"Tools/CI/"):
            continue
        if path in RELEASE_LABELS:
            mode, kind, _ = meta.split(b" ")
            if kind != b"blob":
                raise ValueError("release metadata is not a regular blob")
            data = command("git", "show", sha + ":" + path.decode())
            for newer, older in RELEASE_LABELS[path]:
                data = data.replace(newer, older)
            entry = mode + b" " + kind + b" " + hashlib.sha256(data).hexdigest().encode() + b"\t" + path
        relevant.append(entry)
    if not relevant:
        raise ValueError("empty dependency closure")
    h = hashlib.sha256(b"NYC-native-world-fingerprint-v2\0")
    for entry in sorted(relevant):
        h.update(entry + b"\0")
    h.update(recipe(command("git", "show", sha + ":" + WORKFLOW)))
    return h.hexdigest()

def api(path):
    return json.loads(command("gh", "api", path))

def output(hit, fingerprint_value, artifact=""):
    with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as f:
        f.write(f"hit={'true' if hit else 'false'}\nfingerprint={fingerprint_value}\nsource_artifact={artifact}\n")

def candidates(repo):
    # Seed the most recent known successful world job, even if discovery
    # fails. Future runs can find their verified artifact automatically.
    seen = set()
    try:
        data = api(f"repos/{repo}/actions/artifacts?name={NAME}&per_page=30")
        for item in data["artifacts"]:
            seen.add(item["id"])
            yield item
    except Exception as e:
        print("Artifact discovery unavailable:", type(e).__name__, flush=True)
    if SEED_ID not in seen:
        try:
            yield api(f"repos/{repo}/actions/artifacts/{SEED_ID}")
        except Exception as e:
            print("Seed unavailable:", type(e).__name__, flush=True)

def validate_origin(repo, a, wanted):
    if a.get("expired") or a.get("name") != NAME:
        raise ValueError("expired or wrong artifact")
    origin = a["workflow_run"]
    sha, run_id = origin["head_sha"], origin["id"]
    if str(run_id) == os.environ["GITHUB_RUN_ID"] or not re.fullmatch(r"[0-9a-f]{40}", sha):
        raise ValueError("current run or invalid SHA")
    run = api(f"repos/{repo}/actions/runs/{run_id}")
    if (run.get("head_sha") != sha or run.get("head_branch") != "main"
            or run.get("event") not in ("push", "workflow_dispatch")
            or run.get("head_repository", {}).get("full_name") != repo):
        raise ValueError("untrusted producer")
    try:
        command("git", "cat-file", "-e", sha + "^{commit}")
    except subprocess.CalledProcessError:
        command("git", "fetch", "--no-tags", "--depth=1", "origin", sha)
    producer_path = run.get("path", "").split("@")[0]
    if producer_path == WORKFLOW:
        producer_job = "world-compiler"
    elif re.fullmatch(r"\.github/workflows/v[0-9]+-rc[0-9]+-owner-approved-once\.yml", producer_path):
        # The approved caller executes the same local reusable workflow at
        # its own immutable SHA. Do not trust an arbitrary similar job name.
        caller = command("git", "show", sha + ":" + producer_path).decode()
        if not re.search(r"(?m)^  gated-release:\s*$", caller) or not re.search(
                r"(?m)^    uses: \./\.github/workflows/v8-native-core\.yml\s*$", caller):
            raise ValueError("release caller does not invoke canonical workflow")
        producer_job = "gated-release / world-compiler"
    else:
        raise ValueError("untrusted producer workflow")
    jobs = api(f"repos/{repo}/actions/runs/{run_id}/jobs?per_page=100")["jobs"]
    if not any(j["name"] == producer_job and j["status"] == "completed"
               and j["conclusion"] == "success" for j in jobs):
        raise ValueError("producer world gate did not pass")
    if fingerprint(sha) != wanted:
        raise ValueError("asset dependency fingerprint differs")
    digest = a.get("digest", "")
    if not re.fullmatch(r"sha256:[0-9a-f]{64}", digest):
        raise ValueError("missing archive SHA-256")
    return sha, digest[7:]

def restore(repo, a, digest):
    if TARGET.exists() and any(TARGET.iterdir()):
        raise RuntimeError("unexpected existing NativeWorld directory")
    with tempfile.TemporaryDirectory(prefix="nyc-world-") as td:
        archive = Path(td) / "world.zip"
        staging = Path(td) / "world"
        staging.mkdir()
        subprocess.run([
            "curl", "--fail", "--silent", "--show-error", "--location", "--retry", "2",
            "--max-time", "180", "-H", "Authorization: Bearer " + os.environ["GH_TOKEN"],
            "-H", "Accept: application/vnd.github+json",
            f"https://api.github.com/repos/{repo}/actions/artifacts/{a['id']}/zip",
            "-o", str(archive),
        ], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        if archive.stat().st_size != a["size_in_bytes"]:
            raise ValueError("archive size mismatch")
        with archive.open("rb") as f:
            if hashlib.file_digest(f, "sha256").hexdigest() != digest:
                raise ValueError("archive digest mismatch")
        with zipfile.ZipFile(archive) as z:
            names = set()
            for i in z.infolist():
                p = PurePosixPath(i.filename)
                if (p.is_absolute() or ".." in p.parts or "\\" in i.filename
                        or stat.S_ISLNK(i.external_attr >> 16) or i.filename in names):
                    raise ValueError("unsafe or duplicate archive path")
                names.add(i.filename)
            z.extractall(staging)
        # Revalidate every pack against the current checked-out sources before
        # declaring a hit. The canonical final workflow verifier also runs.
        subprocess.run(["node", "Tools/WorldCompiler/verify-native-packs.mjs", str(staging)], check=True)
        if TARGET.exists():
            TARGET.rmdir()
        TARGET.parent.mkdir(parents=True, exist_ok=True)
        shutil.move(str(staging), str(TARGET))

def main():
    repo = os.environ["GITHUB_REPOSITORY"]
    current = command("git", "rev-parse", "HEAD").decode().strip()
    wanted = fingerprint(current)
    print("NativeWorld input fingerprint:", wanted, flush=True)
    if TARGET.exists() and any(TARGET.iterdir()):
        raise RuntimeError("NativeWorld is not clean before resolver")
    for a in candidates(repo):
        try:
            sha, digest = validate_origin(repo, a, wanted)
            restore(repo, a, digest)
        except (ValueError, KeyError, OSError, subprocess.CalledProcessError, zipfile.BadZipFile) as e:
            print(f"Reject artifact {a.get('id')}: {type(e).__name__}: {str(e) if isinstance(e, ValueError) else 'validation or transport failure'}", flush=True)
            continue
        print(f"ASSET CACHE HIT: artifact {a['id']} producer {sha}; generation skipped", flush=True)
        output(True, wanted, a["id"])
        return
    print("ASSET CACHE MISS: no fully verified matching artifact; run canonical compiler", flush=True)
    output(False, wanted)

if __name__ == "__main__":
    main()
