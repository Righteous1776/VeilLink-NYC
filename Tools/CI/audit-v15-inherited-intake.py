#!/usr/bin/env python3
"""Audit inherited V15 source identity and task coverage against a Git commit."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess

MANIFEST = "Docs/V15_BATCH04_INTAKE.json"
REPO = Path(__file__).resolve().parents[2]
TASKS = {
    "01": tuple(f"H{i:02}" for i in range(1, 19)),
    "02": tuple(f"02-{i:02}" for i in range(1, 29)),
    "03": tuple(f"{group}{i}" for group in "ABCDE" for i in range(1, 5)),
}


def git(*args):
    return subprocess.check_output(["git", "-C", str(REPO), *args])


def require(condition, message):
    if not condition:
        raise ValueError(message)


def ancestor(earlier, later):
    require(re.fullmatch(r"[0-9a-f]{40}", earlier) is not None, "full source commit required")
    subprocess.run(["git", "-C", str(REPO), "merge-base", "--is-ancestor", earlier, later],
                   check=True)


def file_versions(filename, original, handoff, current):
    versions = {}
    for stage, commit in (("source", original), ("handoff", handoff), ("current", current)):
        raw = git("cat-file", "blob", f"{commit}:{filename}")
        versions[stage + "SHA256"] = hashlib.sha256(raw).hexdigest()
        if filename.startswith("Tools/CI/") and filename.endswith("-lock.json"):
            lock = json.loads(raw)
            upstream = lock.get("stagingCommit", lock.get("sourceCommit"))
            require(isinstance(upstream, str) and re.fullmatch(r"[0-9a-f]{40}", upstream),
                    f"full upstream commit required: {stage} {filename}")
            resolved = git("rev-parse", "--verify", upstream + "^{commit}").decode().strip()
            require(resolved == upstream, f"upstream must identify a commit: {stage} {filename}")
            versions[stage + "UpstreamCommit"] = upstream
    return versions


def audit(commit):
    source = git("rev-parse", "--verify", commit + "^{commit}").decode().strip()
    manifest_raw = git("show", f"{source}:{MANIFEST}")
    manifest = json.loads(manifest_raw)
    require(manifest["schema"] == "nyc-v15-inherited-intake.v1", "intake schema")
    require([batch["id"] for batch in manifest["batches"]] == list(TASKS), "batch coverage")
    batches = []
    for batch in manifest["batches"]:
        batch_id = batch["id"]
        handoff = batch["handoffCommit"]
        ancestor(handoff, source)
        ancestor(batch["sourceCommit"], handoff)
        path = f"Docs/V15_BATCH{batch_id}_FINAL_HANDOFF.md"
        historical_blob = git("rev-parse", f"{handoff}:{path}").decode().strip()
        current_blob = git("rev-parse", f"{source}:{path}").decode().strip()
        require(historical_blob == current_blob == batch["handoffBlob"],
                f"immutable handoff changed: {path}")
        document = git("show", f"{handoff}:{path}").decode()
        expected_ids = TASKS[batch_id]
        found_ids = re.findall(r"^\| (" + "|".join(expected_ids) + r") \|", document, re.MULTILINE)
        require(tuple(found_ids) == expected_ids and len(found_ids) == batch["taskCount"],
                f"handoff task coverage: {path}")
        require(batch["dependsOn"] == list(TASKS)[:int(batch_id) - 1],
                f"upstream dependency order: {path}")
        files = {}
        for filename in batch["owners"] + batch["inputs"]:
            require(filename not in files, f"duplicate input: {filename}")
            files[filename] = file_versions(filename, batch["sourceCommit"], handoff, source)
        batches.append({**batch, "handoffPath": path, "taskIds": found_ids, "files": files})
    return {
        "sourceCommit": source,
        "manifestSHA256": hashlib.sha256(manifest_raw).hexdigest(),
        "handoffIdentityVerified": True,
        "dependencyClosureAccepted": False,
        "batches": batches,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--commit", default="HEAD")
    args = parser.parse_args()
    print(json.dumps(audit(args.commit), indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
