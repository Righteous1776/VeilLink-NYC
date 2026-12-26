#!/usr/bin/env python3
"""Stage the authorized retained NativeWorld members, without the old app binary."""
import argparse
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile


def load(name):
    spec = importlib.util.spec_from_file_location(name, Path(__file__).with_name(name + ".py"))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


model = load("v15-resource-closure-model")
scene = load("stage-v15-scene-artifact")
ARTIFACT = 16067270694
RUN = 47828924921
COMMIT = "f7fb5984248eb0ace1e04d99e412520984a21861"
ARCHIVE_DIGEST = "9f0ccc20d8220c84478f30ed71fb04fb4e5ddae66d6420d3f42be650055727c9"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("destination", type=Path)
    parser.add_argument("receipt", type=Path)
    args = parser.parse_args()
    scene.require(not args.destination.exists() and not args.destination.is_symlink()
                  and not args.receipt.exists(), "staging outputs must be new")
    base = f"repos/{scene.REPO}/actions"
    metadata = json.loads(subprocess.check_output(["gh", "api", f"{base}/artifacts/{ARTIFACT}"]))
    run = metadata["workflow_run"]
    scene.require(metadata["id"] == ARTIFACT and metadata["name"] == "NYC-V14-Simulator-App"
                  and metadata["expired"] is False and metadata["digest"] == "sha256:" + ARCHIVE_DIGEST
                  and run["id"] == RUN and run["head_sha"] == COMMIT
                  and 0 < metadata["size_in_bytes"] <= scene.CAP, "retained artifact identity")
    producer = json.loads(subprocess.check_output(["gh", "api", f"{base}/runs/{RUN}"]))
    scene.require(producer["conclusion"] == "success" and producer["head_sha"] == COMMIT,
                  "retained producer result")
    args.destination.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".retained-world-", dir=args.destination.parent) as temp:
        archive = Path(temp) / "archive.zip"
        stage = Path(temp) / "world"
        stage.mkdir()
        scene.download(ARTIFACT, os.environ.get("GH_TOKEN"), archive,
                       metadata["size_in_bytes"], ARCHIVE_DIGEST)
        census, source = model.retained_archive(archive, ARCHIVE_DIGEST, COMMIT, stage)
        rows = model.checked(census["files"])
        scene.require("NativeWorld/V14Environment/CATALOG.json" in rows and
                      model.coverage(rows)["primary-geography"]["present"],
                      "retained world membership")
        street_assets = json.loads(subprocess.check_output([
            sys.executable, str(Path(__file__).with_name("stage-v14-street-audio.py")),
            "--verify", str(stage / "V14StreetAudio"),
        ]))
        stage.rename(args.destination)
    with args.receipt.open("x", encoding="utf-8") as stream:
        json.dump({"artifactId": ARTIFACT, "runId": RUN, "source": source,
                   "memberCount": len(rows), "streetAssets": street_assets,
                   "files": list(rows.values())},
                  stream, sort_keys=True, indent=2)
        stream.write("\n")


if __name__ == "__main__":
    main()
