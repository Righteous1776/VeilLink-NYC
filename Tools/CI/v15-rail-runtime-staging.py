#!/usr/bin/env python3
"""Fail-closed same-run rail pack staging and actual simulator membership.

This does not enable the rail diagnostic by default or qualify main-world rail.
The producer and the consumer both bind the exact conversion manifest, source
variants and every installed byte. No expired artifact fallback is permitted.
"""
from __future__ import annotations
import argparse
import hashlib
import importlib.util
import os
from pathlib import Path
import plistlib
import sys
import tempfile
import zipfile
import io

sys.dont_write_bytecode = True


def sibling(name):
    spec = importlib.util.spec_from_file_location(name, Path(__file__).with_name(name + ".py"))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


p = sibling("v15-release-provenance")
road = sibling("v15-road-runtime-staging")
require = p.require
ARTIFACT = "NYC-V15-Imported-Rail-Runtime-Rebuilt"
ROOT = "NativeWorld/V15TransportRuntime"
SCHEMA = "nyc-v15-rail-runtime-staging.v1"
VARIANTS = {"metro-train-car": 1, "rail-track-straight": 2}
STAGING = "9687180c5d3c71562059e5bb9ef8c6aff6a208ec"
LOCK_SHA256 = "13e9197930591d0ad6c9d60b09209c10015c346e5536b1956904b577bf9548d5"


def pin(value):
    return hashlib.sha256(p.canonical(value)).hexdigest()


def verify_pack(repo, root, commit, run, manifest):
    require(p.digest(commit, 40) and type(run) is int and run > 0 and p.digest(manifest),
            "invalid exact producer identity")
    root = Path(root)
    lock_path = Path(repo)/"Tools/CI/v15-transport-lock.json"
    require(road.digest_file(lock_path) == LOCK_SHA256, "source lock bytes changed")
    lock = p.read_json(lock_path)
    require(lock["stagingCommit"] == STAGING, "source lock changed: review required")
    pinned = {}
    for archive in lock["archives"]:
        for asset in archive["assets"]:
            if asset["id"] in VARIANTS:
                for variant in asset["variants"]:
                    if variant["lod"] == VARIANTS[asset["id"]]:
                        require(asset["id"] not in pinned, "ambiguous source variant")
                        pinned[asset["id"]] = variant
    require(set(pinned) == set(VARIANTS), "missing source lock variant")
    inventory = [{k: v for k, v in row.items() if k != "mode"} for row in p.inventory(root)]
    require(0 < len(inventory) <= road.MAX_FILES
            and sum(v["bytes"] for v in inventory) <= road.MAX_EXTRACTED, "pack extent")
    files = {row["path"]: row for row in inventory}
    receipt = p.read_json(root/"RAIL_MODELS.json")
    require(receipt["schema"] == 2 and receipt["sourceCommit"] == STAGING
            and receipt["convertedRun"] == run and receipt["producerCommit"] == commit
            and receipt["conversionManifestSHA256"] == manifest, "rail provenance mismatch")
    claimed = {"RAIL_MODELS.json"}
    images_seen = {}

    def member(ref, expected):
        require(isinstance(ref, dict) and ref.get("path") == expected
                and expected in files and p.digest(ref.get("sha256"))
                and type(ref.get("bytes")) is int and ref["bytes"] > 0
                and all(ref[k] == files[expected][k] for k in ("bytes", "sha256")),
                "member bytes or identity mismatch: " + expected)
        claimed.add(expected)

    rows = receipt["rows"]
    require(isinstance(rows, list) and len(rows) == len(VARIANTS)
            and {r["id"] for r in rows} == set(VARIANTS), "rail variant set mismatch")
    geometry_rows = []
    for row in rows:
        asset = row["id"]
        lod = VARIANTS[asset]
        variant = pinned[asset]
        stem = f"{asset}/lod{lod}"
        require(row["lod"] == lod and row["sourceSHA256"] == variant["sha256"],
                "locked variant identity")
        member(row["index"], stem+".json")
        member(row["geometry"], stem+".meshbin")
        index = p.read_json(root/(stem+".json"))
        require(index["schema"] == "nyc-indexed-vehicle.v1"
                and index["source"] == variant["path"]
                and index["sourceSHA256"] == variant["sha256"]
                and index["geometry"]["path"] == f"lod{lod}.meshbin"
                and all(index["geometry"][k] == row["geometry"][k] for k in ("bytes", "sha256"))
                and type(row["triangles"]) is int and 0 < row["triangles"] <= 1000000
                and index["triangles"] == row["triangles"], "converted index binding")
        require(len(index["meshes"]) == variant["meshCount"]
                and len(index["materials"]) == variant["materialCount"]
                and len(index["images"]) == len(row["images"]) == variant["embeddedImageCount"],
                "source catalogue mismatch")
        for image, ref in zip(index["images"], row["images"]):
            source = image["sha256"]
            require(p.digest(source) and ref["sourceSHA256"] == source,
                    "image source identity/order mismatch")
            mime = image["mimeType"]
            require(mime in ("image/ktx2", "image/png", "image/jpeg"), "unexpected source image")
            ext = "jpg" if mime == "image/jpeg" else "png"
            member(ref, f"images/{source}.{ext}")
            if mime == "image/ktx2":
                require(all(type(ref[k]) is int and 0 < ref[k] <= 2048
                            for k in ("width", "height"))
                        and type(ref["sourceMip"]) is int and 0 <= ref["sourceMip"] <= 32,
                        "invalid source mip")
                header = (root/ref["path"]).read_bytes()[:24]
                require(header[:8] == b"\x89PNG\r\n\x1a\n"
                        and header[12:16] == b"IHDR"
                        and int.from_bytes(header[16:20], "big") == ref["width"]
                        and int.from_bytes(header[20:24], "big") == ref["height"],
                        "transcoded texture extent mismatch")
            else:
                require(ref["sha256"] == source and ref["bytes"] == image["bytes"]
                        and ref["sourceMip"] == 0 and ref["width"] is None
                        and ref["height"] is None, "unmodified image identity")
            require(source not in images_seen or images_seen[source] == ref,
                    "conflicting shared image")
            images_seen[source] = ref
        geometry_rows.append({"id": asset, "lod": lod, "triangles": row["triangles"],
                              "sourceSHA256": variant["sha256"]})
    require(claimed == set(files), "unclaimed pack member")
    return {"members": inventory, "memberIdentitySHA256": pin(inventory),
            "memberCount": len(inventory), "logicalBytes": sum(v["bytes"] for v in inventory),
            "variants": sorted(geometry_rows, key=lambda r: r["id"]),
            "uniqueImages": len(images_seen)}


def validate_artifact(meta, listing, artifact_id, digest, commit, run):
    require(type(artifact_id) is int and artifact_id > 0 and p.digest(digest),
            "artifact identity missing")
    selected = road.select_artifact(listing, ARTIFACT, run)
    require(selected["status"] == "candidate"
            and selected["candidate"]["artifactId"] == artifact_id,
            "rail artifact unavailable or ambiguous")
    workflow = meta.get("workflow_run") or {}
    require(meta["id"] == artifact_id and meta["name"] == ARTIFACT
            and meta["expired"] is False and meta["digest"] == "sha256:"+digest
            and workflow.get("id") == run and workflow.get("head_sha") == commit,
            "artifact API provenance mismatch")
    require(type(meta["size_in_bytes"]) is int and
            0 < meta["size_in_bytes"] <= road.MAX_ARCHIVE
            and meta["size_in_bytes"] == selected["candidate"]["sizeInBytes"],
            "artifact size mismatch")
    return meta["size_in_bytes"]


def stage(repo, destination, raw, meta, listing, artifact_id, digest, commit, run, manifest):
    size = validate_artifact(meta, listing, artifact_id, digest, commit, run)
    require(len(raw) == size and hashlib.sha256(raw).hexdigest() == digest,
            "downloaded rail archive mismatch")
    destination = Path(destination)
    require(not destination.exists() and not destination.is_symlink(),
            "refusing to overwrite existing rail pack")
    # Reject filename aliases before writing anything (including on APFS).
    with zipfile.ZipFile(io.BytesIO(raw)) as archive:
        seen = set()
        for item in archive.infolist():
            name = item.filename.rstrip("/") if item.is_dir() else item.filename
            folded = p.normalized_path(name)
            require(folded not in seen, "duplicate/colliding zip path")
            seen.add(folded)
    destination.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".rail-stage-", dir=destination.parent) as tmp:
        candidate = Path(tmp)/"pack"
        road.extract_archive(raw, candidate)
        verified = verify_pack(repo, candidate, commit, run, manifest)
        require(not destination.exists() and not destination.is_symlink(), "destination appeared")
        candidate.rename(destination)
    return {"schema": SCHEMA, "status": "staged", "sourceCommit": commit, "runId": run,
            "artifactId": artifact_id, "archiveSHA256": digest, "archiveBytes": size,
            "conversionManifestSHA256": manifest, "verification": verified,
            "appMembership": None, "productionWorldVerified": False, "actualIPA": False}


def finalize(repo, app, receipt, commit, run, manifest):
    require(receipt["schema"] == SCHEMA and receipt["status"] == "staged"
            and receipt["sourceCommit"] == commit and receipt["runId"] == run
            and receipt["conversionManifestSHA256"] == manifest
            and p.digest(receipt["archiveSHA256"]) and receipt["artifactId"] > 0
            and receipt["productionWorldVerified"] is False and receipt["actualIPA"] is False,
            "staging receipt mismatch")
    app = Path(app)
    plist = p.bounded_plist(app/"Info.plist")
    require(plist.get("NYCBuildCommit") == commit, "app embedded commit mismatch")
    require(not (app/"V15TransportRuntime").exists()
            and not (app/"V15TransportRuntime").is_symlink()
            and not (app/"NativeWorld").is_symlink(), "ambiguous or linked runtime root")
    actual = verify_pack(repo, app/ROOT, commit, run, manifest)
    require(actual == receipt["verification"], "installed bytes differ from staged pack")
    return {**receipt, "status": "staged-verified",
            "appMembership": {"root": ROOT, "exactSourceMembership": True,
                              "memberIdentitySHA256": actual["memberIdentitySHA256"],
                              "memberCount": actual["memberCount"],
                              "logicalBytes": actual["logicalBytes"]}}


def verify_final_receipt(repo, app, receipt, commit):
    require(receipt.get("status") == "staged-verified", "rail receipt not finalized")
    staged = {**receipt, "status": "staged", "appMembership": None}
    actual = finalize(repo, app, staged, commit, receipt["runId"],
                      receipt["conversionManifestSHA256"])
    require(actual == receipt, "finalized rail receipt no longer matches app")
    return actual


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("verify", "stage", "finalize"))
    parser.add_argument("--repo", type=Path, default=Path("."))
    parser.add_argument("--source-commit", required=True)
    parser.add_argument("--run-id", type=int, required=True)
    parser.add_argument("--conversion-manifest-digest", required=True)
    parser.add_argument("--root", type=Path)
    parser.add_argument("--artifact-id", type=int)
    parser.add_argument("--archive-digest")
    parser.add_argument("--metadata", type=Path)
    parser.add_argument("--listing", type=Path)
    parser.add_argument("--app", type=Path)
    parser.add_argument("--receipt", type=Path)
    parser.add_argument("--output", type=Path)
    a = parser.parse_args()
    if a.action == "verify":
        result = verify_pack(a.repo, a.root, a.source_commit, a.run_id, a.conversion_manifest_digest)
    elif a.action == "stage":
        meta, listing = p.read_json(a.metadata), p.read_json(a.listing)
        validate_artifact(meta, listing, a.artifact_id, a.archive_digest, a.source_commit, a.run_id)
        url = f"https://api.github.com/repos/Righteous1776/VeilLink-NYC/actions/artifacts/{a.artifact_id}/zip"
        raw = road.fetch_archive(url, os.environ["GH_TOKEN"])
        result = stage(a.repo, a.root, raw, meta, listing, a.artifact_id, a.archive_digest,
                       a.source_commit, a.run_id, a.conversion_manifest_digest)
    else:
        result = finalize(a.repo, a.app, p.read_json(a.receipt), a.source_commit,
                          a.run_id, a.conversion_manifest_digest)
    if a.output:
        a.output.write_bytes(p.canonical(result)+b"\n")
    print("V15_RAIL_RUNTIME", a.action, "PASS",
          result.get("verification", result)["memberCount"])


if __name__ == "__main__":
    main()
