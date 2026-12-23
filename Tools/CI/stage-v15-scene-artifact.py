#!/usr/bin/env python3
"""Stage the exact original scene conversion from this workflow run, never an old binary."""
from __future__ import annotations
import argparse
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import re
import shutil
import stat
import subprocess
import tempfile
import urllib.parse
import urllib.request
import zipfile

REPO = "Righteous1776/VeilLink-NYC"
NAME = "NYC-V15-Scenes-Converted"
CAP = 2 * 1024**3
MEMBER_CAP = 512 * 1024**2
FILE_CAP = 20000
HEX = re.compile(r"[a-f0-9]{64}")
SHA = re.compile(r"[a-f0-9]{40}")

def require(ok, reason):
    if not ok:
        raise ValueError(reason)

def pairs(rows):
    out = {}
    for key, value in rows:
        require(key not in out, "duplicate JSON key")
        out[key] = value
    return out

def json_read(path):
    require(path.is_file() and not path.is_symlink() and path.stat().st_size <= 32 * 1024**2,
            "missing or oversized JSON: " + str(path))
    return json.loads(path.read_bytes(), object_pairs_hook=pairs)

def digest(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()

def relative(name):
    require(isinstance(name, str) and "\\" not in name and "\x00" not in name, "invalid member name")
    p = PurePosixPath(name)
    require(not p.is_absolute() and p.parts and ".." not in p.parts
            and p.as_posix() == name.rstrip("/") and ":" not in name, "unsafe member path")
    return p

def expected_artifact(meta, artifact_id, expected_digest, run_id, commit):
    require(HEX.fullmatch(expected_digest) and SHA.fullmatch(commit), "invalid expected identity")
    require(type(artifact_id) is int and artifact_id > 0 and type(run_id) is int and run_id > 0,
            "invalid numeric identity")
    run = meta.get("workflow_run") or {}
    require(meta.get("id") == artifact_id and meta.get("name") == NAME
            and meta.get("expired") is False, "scene artifact identity or expiry")
    require(run.get("id") == run_id and run.get("head_sha") == commit, "foreign run or commit")
    require(meta.get("digest") == "sha256:" + expected_digest, "artifact digest mismatch")
    size = meta.get("size_in_bytes")
    require(type(size) is int and 0 < size <= CAP, "artifact extent")
    return size

class NoCredentialRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        p = urllib.parse.urlsplit(newurl)
        require(p.scheme == "https" and p.hostname and p.username is None and p.password is None,
                "unsafe storage redirect")
        request = super().redirect_request(req, fp, code, msg, headers, newurl)
        if request is not None:
            for key, _ in request.header_items():
                if key.lower() in ("authorization", "cookie", "proxy-authorization"):
                    request.remove_header(key)
        return request

def download(artifact_id, token, output, size, expected):
    require(bool(token), "GH_TOKEN required")
    url = f"https://api.github.com/repos/{REPO}/actions/artifacts/{artifact_id}/zip"
    request = urllib.request.Request(url, headers={"Accept": "application/vnd.github+json",
                                                    "User-Agent": "NYC-scene-receipt"})
    request.add_unredirected_header("Authorization", "Bearer " + token)
    h, total = hashlib.sha256(), 0
    with urllib.request.build_opener(NoCredentialRedirect()).open(request, timeout=120) as source, output.open("xb") as sink:
        while data := source.read(1024**2):
            total += len(data)
            require(total <= size <= CAP, "archive download extent")
            h.update(data)
            sink.write(data)
    require(total == size and h.hexdigest() == expected, "archive bytes/digest mismatch")

def extract(archive, destination):
    """No symlinks, traversal, conflicting paths, duplicate names or oversized members."""
    total, seen, files = 0, set(), 0
    with zipfile.ZipFile(archive) as source:
        entries = source.infolist()
        require(0 < len(entries) <= FILE_CAP, "archive member count")
        for row in entries:
            p = relative(row.filename)
            require(p.parts[0] in ("V15Scenes", "V15SceneIntake"), "unexpected archive root")
            require(p.as_posix().casefold() not in seen, "duplicate or case-colliding archive path")
            seen.add(p.as_posix().casefold())
            mode = stat.S_IFMT(row.external_attr >> 16)
            require(mode in (0, stat.S_IFREG, stat.S_IFDIR) and not row.flag_bits & 1,
                    "nonregular or encrypted archive member")
            target = destination.joinpath(*p.parts)
            if row.is_dir():
                require(mode in (0, stat.S_IFDIR), "directory type mismatch")
                target.mkdir(parents=True, exist_ok=True)
                continue
            require(mode in (0, stat.S_IFREG) and 0 <= row.file_size <= MEMBER_CAP, "file extent/type")
            total += row.file_size
            require(total <= CAP, "extracted extent")
            target.parent.mkdir(parents=True, exist_ok=True)
            with source.open(row) as inp, target.open("xb") as out:
                shutil.copyfileobj(inp, out, length=1024**2)
            require(target.stat().st_size == row.file_size, "member byte mismatch")
            files += 1
    return files, total

def pinned_file(root, name, expected, size=None):
    path = root.joinpath(*relative(name).parts)
    require(isinstance(expected, str) and HEX.fullmatch(expected), "invalid file digest")
    require(path.is_file() and not path.is_symlink() and 0 < path.stat().st_size <= MEMBER_CAP,
            "missing pinned file: " + name)
    require(size is None or size == path.stat().st_size, "pinned extent: " + name)
    require(digest(path) == expected, "pinned digest: " + name)
    return path

def verify_bundle(root, lock):
    assets = {}
    for archive in lock["archives"]:
        for asset in archive["assets"]:
            require(asset["path"] not in assets and asset["license"] == "CC0-1.0", "source lock identity")
            assets[asset["path"]] = asset
    intake_root, converted = root/"V15SceneIntake", root/"V15Scenes"
    expected = {"V15SceneIntake/INTAKE.json", "V15Scenes/CONVERSION_MANIFEST.json",
                "V15Scenes/GPU/GPU_TEXTURE_MANIFEST.json"}
    intake = json_read(intake_root/"INTAKE.json")
    require(intake["stagingCommit"] == lock["stagingCommit"], "original staging commit")
    source_rows, static = set(), {}
    for entry in intake["records"]:
        path = relative(entry["path"])
        require(len(path.parts) >= 2, "intake path")
        source = "/".join(path.parts[1:])
        require(source in assets and source not in source_rows, "intake source coverage")
        pin = assets[source]
        require(entry["sha256"] == pin["sha256"] and entry["bytes"] == pin["bytes"]
                and entry["license"] == pin["license"], "intake source claim")
        source_rows.add(source)
        if source.endswith(".glb") and not pin["skins"] and not pin["animations"]:
            require(path.parts[0] == "StaticSource" and entry["classification"] == "static-conversion-input",
                    "static source classification")
            static[source] = pin
        else:
            folder = "RiggedSource" if source.endswith(".glb") else "Audio"
            classification = "rigged-source-preserved" if folder == "RiggedSource" else "offline-cafe-ambience"
            require(path.parts[0] == folder and entry["classification"] == classification,
                    "retained original classification")
            pinned_file(intake_root, entry["path"], pin["sha256"], pin["bytes"])
            expected.add("V15SceneIntake/" + path.as_posix())
    require(source_rows == set(assets), "incomplete original scene intake")
    manifest = json_read(converted/"CONVERSION_MANIFEST.json")
    converted_sources = set()
    for row in manifest["records"]:
        name = row["source"]
        require(name in static and name not in converted_sources, "conversion source coverage")
        pin = static[name]
        stem = name.removesuffix(".glb")
        require(row["sourceSHA256"] == pin["sha256"] and row["sourceBytes"] == pin["bytes"]
                and row["id"] == name.split("/")[0] and row["lod"] == pin["lod"]
                and row["geometry"] == stem+".meshbin" and row["index"] == stem+".json", "conversion source identity")
        geometry = relative(row["geometry"])
        index = relative(row["index"])
        pinned_file(converted, row["geometry"], row["geometrySHA256"], row["geometryBytes"])
        expected.add("V15Scenes/" + geometry.as_posix())
        idx = json_read(pinned_file(converted, row["index"], row["indexSHA256"]))
        expected.add("V15Scenes/" + index.as_posix())
        require(idx["sourceSHA256"] == pin["sha256"] and idx["source"] == name
                and idx["triangles"] == row["triangles"] and row["triangles"] > 0
                and idx["geometry"]["sha256"] == row["geometrySHA256"]
                and idx["geometry"]["bytes"] == row["geometryBytes"], "indexed geometry identity")
        converted_sources.add(name)
    require(converted_sources == set(static), "incomplete static source conversion")
    texture_inputs, gpu_expected = set(), set()
    for texture in manifest["textures"]:
        key = texture["sha256"]
        require(key not in texture_inputs, "duplicate texture source")
        path = relative(texture["path"])
        pinned_file(converted, texture["path"], key, texture["bytes"])
        expected.add("V15Scenes/" + path.as_posix())
        texture_inputs.add(key)
        if texture["mimeType"] == "image/ktx2":
            gpu_expected.add(key)
    gpu = json_read(converted/"GPU/GPU_TEXTURE_MANIFEST.json")
    gpu_inputs = set()
    for texture in gpu["textures"]:
        key = texture["sourceSHA256"]
        require(key in gpu_expected and key not in gpu_inputs, "GPU source texture identity")
        path = relative(texture["path"])
        pinned_file(converted/"GPU", texture["path"], texture["sha256"], texture["bytes"])
        expected.add("V15Scenes/GPU/" + path.as_posix())
        gpu_inputs.add(key)
    require(gpu_inputs == gpu_expected and bool(gpu_expected), "incomplete texture conversion")
    # Reject any unverified extra content in the staged tree, including
    # unexpected static sources or helper files that were not locked.
    actual = set()
    for path in root.rglob("*"):
        require(not path.is_symlink(), "staged symlink")
        if path.is_file():
            actual.add(path.relative_to(root).as_posix())
        else:
            require(path.is_dir(), "unexpected staged node")
    require(actual == expected, "unexpected or missing staged files")
    return {"originals":len(assets),"staticVariants":len(static),"textures":len(gpu_inputs),
            "originalStagingCommit":lock["stagingCommit"],"stagedFiles":len(actual)}

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--artifact-id", type=int, required=True)
    parser.add_argument("--digest", required=True)
    parser.add_argument("--run-id", type=int, required=True)
    parser.add_argument("--commit", required=True)
    parser.add_argument("--destination", type=Path, required=True)
    parser.add_argument("--receipt", type=Path, required=True)
    args = parser.parse_args()
    require(not args.destination.exists() and not args.receipt.exists(), "staging output already exists")
    require(os.environ.get("GITHUB_REPOSITORY", "").casefold() == REPO.casefold(), "repository scope")
    result = subprocess.run(["gh","api",f"repos/{REPO}/actions/artifacts/{args.artifact_id}"],
                            check=True, stdout=subprocess.PIPE)
    meta = json.loads(result.stdout, object_pairs_hook=pairs)
    size = expected_artifact(meta, args.artifact_id, args.digest, args.run_id, args.commit)
    args.destination.parent.mkdir(parents=True, exist_ok=True)
    lock = json_read(Path(__file__).with_name("v15-scenes-lock.json"))
    with tempfile.TemporaryDirectory(prefix=".scene-stage-", dir=args.destination.parent) as tmp:
        temp = Path(tmp)
        download(args.artifact_id, os.environ.get("GH_TOKEN"), temp/"archive.zip", size, args.digest)
        staged = temp/"verified"
        staged.mkdir()
        files, total = extract(temp/"archive.zip", staged)
        counts = verify_bundle(staged, lock)
        require(counts["originals"] == 42 and counts["staticVariants"] == 38, "original scene census")
        staged.rename(args.destination)
    args.receipt.parent.mkdir(parents=True, exist_ok=True)
    args.receipt.write_text(json.dumps({"schema":1,"artifactId":args.artifact_id,"archiveSHA256":args.digest,
        "archiveBytes":size,"runId":args.run_id,"commit":args.commit,"files":files,"logicalBytes":total,
        **counts}, sort_keys=True, indent=2)+"\n")
    print("V15_SCENE_ARTIFACT PASS", files, total, counts)

if __name__ == "__main__":
    main()
