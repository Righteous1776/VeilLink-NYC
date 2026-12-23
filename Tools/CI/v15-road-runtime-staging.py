#!/usr/bin/env python3
"""Explicit optional road-runtime staging receipt for V15 Batch 04 readiness.

The road runtime pack is default-disabled and optional for the base simulator
build (`project.yml` marks Build/NativeWorld optional and
V15RoadRuntimePack.open returns empty unless --nyc-v15-road-fleet supplies a
requested family mask). This tool never silently skips verification:
  * API errors, malformed/duplicated artifact lists and verification failures
    raise and fail CI;
  * an expired or absent binding artifact produces an explicit optional-absent
    receipt that records the full missing runtime scope;
  * an available artifact is downloaded, safely extracted, source-pin verified
    with verify-v15-road-bundle.py, then finalized against the built app tree.

Usage:
  v15-road-runtime-staging.py stage --repo . --source-commit SHA \
    --run-id 48962103468 --artifact-name NYC-V15-Road-Runtime-Expanded \
    --artifacts-json /tmp/road-artifacts.json \
    --destination Build/NativeWorld/V15RoadRuntime \
    --output Build/RoadRuntimeStaging.json
  v15-road-runtime-staging.py finalize --repo . --source-commit SHA \
    --app Build/.../VeilLinkNYC.app --receipt Build/RoadRuntimeStaging.json \
    --output Build/RoadRuntimeStaging.json
"""
from __future__ import annotations

import argparse
import hashlib
import io
import importlib.util
import json
import os
from pathlib import Path, PurePosixPath
import re
import shutil
import stat
import subprocess
import sys
import urllib.parse
import urllib.request
import zipfile

sys.dont_write_bytecode = True

SCHEMA = "nyc-v15-road-runtime-staging.v1"
BINDING_RUN = 48962103468
ARTIFACT = "NYC-V15-Road-Runtime-Expanded"
ROOT = "NativeWorld/V15RoadRuntime"
_spec = importlib.util.spec_from_file_location(
    "road_rebuild", Path(__file__).with_name("v15-road-rebuild-provenance.py"))
rebuild_provenance = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(rebuild_provenance)
REBUILT_ARTIFACT = rebuild_provenance.ARTIFACT
FAMILIES = ("electric-gt", "muscle-car", "supercar", "formula-car")
MISSING_SCOPE = (
    "NativeWorld/V15RoadRuntime is absent from this app build",
    "four LOD2 road runtime families are absent: electric-gt, muscle-car, supercar, formula-car",
    "runtime option --nyc-v15-road-fleet and pickup trial model path remain disabled by default",
    "road runtime staging is optional for base simulator readiness and explicitly recorded, not silently skipped",
)
SCOPE_IMPACT = (
    "Optional road runtime pack is knowingly absent from this base simulator readiness app; "
    "the base NativeRC app, S1/S4 inventories and P4 readiness exclude the four LOD2 road families "
    "and --nyc-v15-road-fleet. This limitation is explicitly recorded in ProtectionReadiness.json."
)
MAX_ARCHIVE = 32 * 1024 * 1024
MAX_EXTRACTED = 32 * 1024 * 1024
MAX_FILES = 256


def require(condition, message):
    if not condition:
        raise ValueError(message)


def canonical_sha256(value):
    material = json.dumps(value, sort_keys=True, separators=(",", ":"),
                          ensure_ascii=False, allow_nan=False).encode("utf-8")
    return hashlib.sha256(material).hexdigest()


def digest_file(path):
    digest = hashlib.sha256()
    with Path(path).open("rb") as stream:
        while True:
            chunk = stream.read(1024 * 1024)
            if not chunk:
                break
            digest.update(chunk)
    return digest.hexdigest()


def unique_pairs(pairs):
    result = {}
    for key, value in pairs:
        require(key not in result, "duplicate JSON key: " + key)
        result[key] = value
    return result


def read_json(path, limit=32 * 1024 * 1024):
    path = Path(path)
    require(path.is_file() and not path.is_symlink(), "regular JSON required: " + str(path))
    require(0 < path.stat().st_size <= limit, "JSON extent invalid: " + str(path))
    return json.loads(path.read_bytes(), object_pairs_hook=unique_pairs)


def validate_repo_policy(repo):
    repo = Path(repo).resolve()
    project_path = repo / "project.yml"
    swift_path = repo / "Apps" / "NYC-iOS" / "NativeV8" / "NYCV15RoadRuntimePack.swift"
    require(project_path.is_file() and not project_path.is_symlink(),
            "project.yml missing for road optional policy")
    lines = project_path.read_text(encoding="utf-8").splitlines()
    optional = False
    for index, line in enumerate(lines):
        if line.strip() == "- path: Build/NativeWorld":
            block = lines[index + 1:index + 6]
            optional = any(row.strip() == "optional: true" for row in block)
            break
    require(optional, "Build/NativeWorld must remain optional: true; re-review road required policy")
    require(swift_path.is_file() and not swift_path.is_symlink(),
            "V15RoadRuntimePack.swift missing")
    swift = swift_path.read_text(encoding="utf-8")
    require(re.search(r'static\s+let\s+argument\s*=\s*"--nyc-v15-road-fleet"', swift) is not None,
            "road runtime argument not default-disabled contract")
    require(re.search(r"guard\s+requested\s*!=\s*0\s*,?\s*let\s+reserve", swift) is not None,
            "road runtime requested==0 fallback contract missing")
    require("return [:]" in swift, "road runtime empty fallback missing")
    return {
        "optionalRuntimePack": True,
        "requiredForBaseAcceptance": False,
        "defaultDisabled": True,
        "projectBuildNativeWorldOptional": True,
        "runtimeArgument": "--nyc-v15-road-fleet",
        "runtimeFallbackToEmpty": True,
        "basis": "project.yml marks Build/NativeWorld optional and V15RoadRuntimePack.open returns empty unless an explicit road fleet mask is requested; base NativeRC readiness does not enable road fleet",
    }


def select_artifact(payload, artifact_name, run_id):
    require(isinstance(payload, dict), "artifact API payload must be object")
    require(type(payload.get("total_count")) is int and payload["total_count"] >= 0,
            "artifact API total_count missing")
    rows = payload.get("artifacts")
    require(isinstance(rows, list), "artifact API artifacts list missing")
    require(len(rows) == payload["total_count"],
            "artifact API listing truncated/ambiguous; refusing to infer absence")
    matching = []
    for row in rows:
        require(isinstance(row, dict), "artifact row malformed")
        if row.get("name") == artifact_name:
            matching.append(row)
    require(len(matching) <= 1,
            "duplicate artifacts with reserved name; refusing ambiguous selection")
    if not matching:
        return {
            "status": "optional-absent",
            "reason": "artifact-not-present-in-run",
            "probe": {
                "apiOk": True,
                "runId": run_id,
                "artifactName": artifact_name,
                "matchingCount": 0,
                "artifactId": None,
                "expired": None,
                "expiresAt": None,
                "createdAt": None,
                "sizeInBytes": None,
            },
            "candidate": None,
        }
    row = matching[0]
    artifact_id = row.get("id")
    expired = row.get("expired")
    size = row.get("size_in_bytes")
    require(type(artifact_id) is int and artifact_id > 0, "artifact id invalid")
    require(type(expired) is bool, "artifact expired flag invalid")
    require(type(size) is int and 0 <= size <= MAX_ARCHIVE,
            "artifact compressed size invalid")
    expires_at = row.get("expires_at")
    created_at = row.get("created_at")
    require(expires_at is None or isinstance(expires_at, str), "artifact expires_at invalid")
    require(created_at is None or isinstance(created_at, str), "artifact created_at invalid")
    probe = {
        "apiOk": True,
        "runId": run_id,
        "artifactName": artifact_name,
        "matchingCount": 1,
        "artifactId": artifact_id,
        "expired": expired,
        "expiresAt": expires_at,
        "createdAt": created_at,
        "sizeInBytes": size,
    }
    if expired:
        return {"status": "optional-absent", "reason": "artifact-expired",
                "probe": probe, "candidate": None}
    require(isinstance(row.get("archive_download_url"), str)
            and row["archive_download_url"].startswith("https://"),
            "unexpired artifact download URL missing")
    return {"status": "candidate", "reason": "available", "probe": probe,
            "candidate": {
                "artifactId": artifact_id,
                "archiveDownloadURL": row["archive_download_url"],
                "expiresAt": expires_at,
                "createdAt": created_at,
                "sizeInBytes": size,
            }}


class ArtifactRedirectHandler(urllib.request.HTTPRedirectHandler):
    """GitHub authenticates the API request; the signed storage URL does not.

    That URL carries its own short-lived query signature. Forwarding the
    GitHub bearer across origins both leaks credentials and causes Azure
    artifact storage to reject the request with 401. Keep only HTTPS
    redirects; never accept URL-embedded credentials.
    """

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        target = urllib.parse.urlsplit(newurl)
        require(target.scheme == "https" and bool(target.hostname)
                and target.username is None and target.password is None,
                "unsafe artifact redirect")
        request = super().redirect_request(req, fp, code, msg, headers, newurl)
        if request is not None:
            for key, _ in request.header_items():
                if key.lower() in ("authorization", "cookie", "proxy-authorization"):
                    request.remove_header(key)
        return request


def artifact_request(url, token):
    require(isinstance(token, str) and token, "GH_TOKEN required for artifact download")
    target = urllib.parse.urlsplit(url)
    require(target.scheme == "https" and target.netloc.casefold() == "api.github.com"
            and target.username is None and target.password is None
            and not target.query and not target.fragment
            and re.fullmatch(r"/repos/righteous1776/veillink-nyc/actions/artifacts/[1-9][0-9]*/zip",
                             target.path.casefold()) is not None,
            "artifact API endpoint identity")
    request = urllib.request.Request(url, headers={
        "Accept": "application/vnd.github+json",
        "User-Agent": "VeilLink-NYC-V15-road-staging",
    })
    # urllib intentionally excludes unredirected headers from redirects.
    # The custom handler additionally strips all credential headers.
    request.add_unredirected_header("Authorization", "Bearer " + token)
    return request


def fetch_archive(url, token):
    request = artifact_request(url, token)
    opener = urllib.request.build_opener(ArtifactRedirectHandler())
    with opener.open(request, timeout=120) as response:
        data = response.read(MAX_ARCHIVE + 1)
    require(0 < len(data) <= MAX_ARCHIVE, "artifact archive extent invalid")
    return data


def extract_archive(raw, destination):
    destination = Path(destination)
    destination.parent.mkdir(parents=True, exist_ok=True)
    if destination.exists():
        if destination.is_symlink() or not destination.is_dir():
            raise ValueError("refusing to replace non-directory staging destination")
        shutil.rmtree(destination)
    destination.mkdir()
    total = 0
    count = 0
    with zipfile.ZipFile(io.BytesIO(raw)) as archive:
        infos = archive.infolist()
        require(len(infos) <= MAX_FILES, "artifact zip member limit")
        for info in infos:
            name = info.filename
            require("\\" not in name and not name.startswith("/"), "unsafe zip path")
            parts = [part for part in name.split("/") if part]
            require(parts and all(part not in (".", "..") for part in parts),
                    "unsafe zip relative path")
            mode = (info.external_attr >> 16) & 0o170000
            require(mode != stat.S_IFLNK, "symlink in road artifact zip")
            require(info.flag_bits & 0x1 == 0, "encrypted road artifact zip member")
            if info.is_dir():
                target = destination / Path(*parts)
                target.mkdir(parents=True, exist_ok=True)
                continue
            require(mode in (0, stat.S_IFREG), "non-regular road artifact zip member")
            total += info.file_size
            require(total <= MAX_EXTRACTED, "road artifact extracted extent invalid")
            count += 1
            target = destination / Path(*parts)
            target.parent.mkdir(parents=True, exist_ok=True)
            data = archive.read(info)
            require(len(data) == info.file_size, "road artifact zip size mismatch")
            with target.open("xb") as stream:
                stream.write(data)
    require(count > 0, "road artifact zip empty")
    return destination


def tree_rows(root, relative_root=ROOT):
    root = Path(root)
    prefix = relative_root.strip("/") + "/"
    if not root.is_dir() or root.is_symlink():
        return []
    rows = []
    for path in sorted(root.rglob("*")):
        if path.is_symlink():
            raise ValueError("symlink inside road runtime tree: " + str(path))
        if not path.is_file():
            continue
        rel = path.relative_to(root).as_posix()
        rows.append({"path": rel, "bytes": path.stat().st_size,
                     "sha256": digest_file(path)})
    rows.sort(key=lambda row: row["path"])
    return rows


def app_road_rows(app, root_relative=ROOT):
    app = Path(app).resolve()
    target = app / root_relative
    if not target.exists():
        return []
    require(target.is_dir() and not target.is_symlink(),
            "road runtime app root must be regular directory")
    return tree_rows(target, root_relative)


def inventory_summary(rows):
    return {"memberCount": len(rows),
            "logicalBytes": sum(row["bytes"] for row in rows),
            "inventorySHA256": canonical_sha256(rows)}


def default_verify(repo, destination, run_id, producer_commit=None, recipe=None):
    repo = Path(repo).resolve()
    script = repo / "Tools" / "CI" / "verify-v15-road-bundle.py"
    require(script.is_file() and not script.is_symlink(), "road verifier script missing")
    command = [sys.executable, str(script), str(destination), str(run_id)]
    if producer_commit is not None:
        command.extend(["--producer-commit", producer_commit, "--recipe-sha256", recipe])
    done = subprocess.run(command, capture_output=True, text=True, timeout=120,
                          check=False, cwd=repo)
    combined = (done.stdout or "") + (done.stderr or "")
    return {"attempted": True, "passed": done.returncode == 0,
            "verifierExit": done.returncode,
            "verifierCommand": " ".join(["python3", "Tools/CI/verify-v15-road-bundle.py", *command[2:]]),
            "verifierOutputSHA256": hashlib.sha256(combined.encode("utf-8")).hexdigest(),
            "verifierOutputTail": combined[-600:]}


def base_receipt(source_commit, run_id, artifact_name, policy, probe):
    return {
        "schema": SCHEMA,
        "sourceCommit": source_commit,
        "bindingRun": run_id,
        "artifactName": artifact_name,
        "optionalRuntimePack": True,
        "requiredForBaseAcceptance": False,
        "silentSkip": False,
        "actualIPA": False,
        "releaseAccepted": False,
        "policy": policy,
        "probe": probe,
        "phase": "staged",
        "status": None,
        "reason": None,
        "artifact": None,
        "verification": None,
        "stagedInventory": None,
        "appMembership": {
            "verified": False,
            "presentInApp": None,
            "expectedRoot": ROOT,
            "memberCount": 0,
            "logicalBytes": 0,
            "inventorySHA256": None,
        },
        "missingScope": [],
        "scopeImpact": None,
    }


def stage(repo, source_commit, run_id, artifact_name, artifacts_path, destination,
          output, fetch=fetch_archive, verify=default_verify, token=None,
          rebuilt_artifact_id=None, rebuilt_archive_digest=None):
    require(re.fullmatch(r"[0-9a-f]{40}", source_commit or "") is not None,
            "exact source commit required")
    rebuilt = artifact_name == REBUILT_ARTIFACT
    if rebuilt:
        require(rebuild_provenance.valid_run(run_id), "rebuilt binding run invalid")
        require(type(rebuilt_artifact_id) is int and rebuilt_artifact_id > 0,
                "rebuilt artifact ID required from producer job")
        require(rebuild_provenance.hex_string(rebuilt_archive_digest, 64),
                "rebuilt archive digest required from producer job")
        expected = rebuild_provenance.build_receipt(repo, source_commit, run_id)
    else:
        require(run_id == BINDING_RUN and artifact_name == ARTIFACT and
                rebuilt_artifact_id is None and rebuilt_archive_digest is None,
                "road binding run/artifact pin mismatch")
        expected = None
    policy = validate_repo_policy(repo)
    payload = read_json(artifacts_path)
    selected = select_artifact(payload, artifact_name, run_id)
    receipt = base_receipt(source_commit, run_id, artifact_name, policy, selected["probe"])
    if selected["status"] == "optional-absent":
        require(not rebuilt, "same-workflow rebuilt pack is absent or expired")
        receipt.update(status="optional-absent", reason=selected["reason"],
                       artifact={"artifactId": selected["probe"]["artifactId"],
                                 "expired": selected["probe"]["expired"],
                                 "expiresAt": selected["probe"]["expiresAt"]}
                       if selected["probe"]["artifactId"] is not None else None,
                       missingScope=list(MISSING_SCOPE),
                       scopeImpact=SCOPE_IMPACT)
        write_receipt(output, receipt)
        return receipt
    candidate = selected["candidate"]
    if rebuilt:
        require(candidate["artifactId"] == rebuilt_artifact_id, "rebuilt producer artifact ID mismatch")
    destination = Path(destination)
    repo = Path(repo).resolve()
    require(destination.resolve().is_relative_to((repo / "Build" / "NativeWorld").resolve()),
            "destination must be under repo Build/NativeWorld")
    raw = fetch(candidate["archiveDownloadURL"], token)
    archive_sha = hashlib.sha256(raw).hexdigest()
    if rebuilt:
        require(archive_sha == rebuilt_archive_digest, "rebuilt producer archive digest mismatch")
        require(len(raw) == candidate["sizeInBytes"], "rebuilt producer archive extent mismatch")
    extract_archive(raw, destination)
    if rebuilt:
        inner = read_json(destination / "ROAD_RUNTIME.json", limit=32768)
        rebuild_provenance.validate(inner, run_id, source_commit, expected["recipeSHA256"])
        verification = verify(repo, destination, run_id, source_commit, expected["recipeSHA256"])
    else:
        verification = verify(repo, destination, run_id)
    if not verification.get("passed") or verification.get("verifierExit") != 0:
        raise ValueError("road runtime artifact verification failed: " +
                         str(verification.get("verifierOutputTail", "")))
    rows = tree_rows(destination, ROOT)
    require(rows, "verified road runtime tree empty")
    staged_inventory = inventory_summary(rows)
    receipt.update(
        status="staged-verified",
        reason="verified",
        artifact={
            "artifactId": candidate["artifactId"],
            "archiveSHA256": archive_sha,
            "archiveBytes": len(raw),
            "expiresAt": candidate["expiresAt"],
            "createdAt": candidate["createdAt"],
        },
        verification=verification,
        stagedInventory=staged_inventory,
        missingScope=[],
        scopeImpact="Optional road runtime pack staged and source-pin verified for this build.",
    )
    if rebuilt:
        receipt["reason"] = "same-workflow-rebuilt"
        receipt["rebuild"] = {**expected, "runId": run_id,
                              "artifactId": rebuilt_artifact_id,
                              "archiveSHA256": rebuilt_archive_digest}
    write_receipt(output, receipt)
    return receipt


def validate_rebuilt_identity(receipt, source_commit, repo=None):
    rebuild = receipt.get("rebuild")
    artifact = receipt.get("artifact")
    probe = receipt.get("probe")
    require(all(isinstance(x, dict) for x in (rebuild, artifact, probe)), "rebuilt evidence missing")
    run = receipt.get("bindingRun")
    require(receipt.get("artifactName") == REBUILT_ARTIFACT and
            receipt.get("reason") == "same-workflow-rebuilt" and
            receipt.get("status") == "staged-verified", "rebuilt evidence status")
    require(rebuild_provenance.valid_run(run) and rebuild.get("runId") == probe.get("runId") == run,
            "rebuilt evidence run")
    require(rebuild.get("producerCommit") == source_commit == receipt.get("sourceCommit") and
            rebuild.get("sourceLockSHA256") == rebuild_provenance.LOCK_SHA256 and
            rebuild_provenance.hex_string(rebuild.get("recipeSHA256"), 64), "rebuilt evidence provenance")
    artifact_id = rebuild.get("artifactId")
    require(type(artifact_id) is int and artifact_id > 0 and
            artifact_id == artifact.get("artifactId") == probe.get("artifactId"), "rebuilt evidence artifact ID")
    require(probe.get("artifactName") == REBUILT_ARTIFACT and probe.get("apiOk") is True and
            probe.get("matchingCount") == 1 and probe.get("expired") is False,
            "rebuilt evidence API selection")
    require(rebuild_provenance.hex_string(rebuild.get("archiveSHA256"), 64) and
            rebuild["archiveSHA256"] == artifact.get("archiveSHA256"), "rebuilt evidence archive digest")
    require(type(artifact.get("archiveBytes")) is int and 0 < artifact["archiveBytes"] <= MAX_ARCHIVE and
            artifact["archiveBytes"] == probe.get("sizeInBytes"), "rebuilt evidence archive extent")
    if repo is not None:
        expected = rebuild_provenance.build_receipt(repo, source_commit, run)
        require(rebuild["recipeSHA256"] == expected["recipeSHA256"], "rebuilt evidence recipe mismatch")
    return rebuild


def finalize(repo, source_commit, app, receipt_path, output):
    require(re.fullmatch(r"[0-9a-f]{40}", source_commit or "") is not None,
            "exact source commit required")
    receipt = read_json(receipt_path)
    require(receipt.get("schema") == SCHEMA, "road staging receipt schema")
    require(receipt.get("sourceCommit") == source_commit, "road staging sourceCommit")
    if receipt.get("artifactName") == REBUILT_ARTIFACT:
        rebuilt = validate_rebuilt_identity(receipt, source_commit, repo)
    else:
        require(receipt.get("bindingRun") == BINDING_RUN, "road staging binding run")
        require(receipt.get("artifactName") == ARTIFACT, "road staging artifact name")
        require("rebuild" not in receipt, "legacy receipt cannot represent rebuilt evidence")
        rebuilt = None
    require(receipt.get("optionalRuntimePack") is True
            and receipt.get("requiredForBaseAcceptance") is False
            and receipt.get("silentSkip") is False, "road optional policy flags")
    require(receipt.get("phase") == "staged", "road staging receipt phase")
    rows = app_road_rows(app)
    summary = inventory_summary(rows)
    status = receipt.get("status")
    if status == "optional-absent":
        require(not rows, "road staging recorded absent but app contains road runtime files")
        require(receipt.get("missingScope") == list(MISSING_SCOPE),
                "road absent missing scope incomplete")
        membership = {"verified": True, "presentInApp": False, "expectedRoot": ROOT,
                      **summary, "inventorySHA256": None}
    elif status == "staged-verified":
        staged = receipt.get("stagedInventory")
        require(isinstance(staged, dict), "road staged inventory missing")
        require(summary == staged,
                "road staged tree and app tree differ in count/bytes/digest")
        require(receipt.get("missingScope") == [], "road staged missingScope not empty")
        if rebuilt is not None:
            check = default_verify(repo, Path(app) / ROOT, rebuilt["runId"],
                                   source_commit, rebuilt["recipeSHA256"])
            require(check["passed"], "rebuilt road pack final verifier failed: " + check["verifierOutputTail"])
            receipt["appVerification"] = check
        membership = {"verified": True, "presentInApp": True, "expectedRoot": ROOT,
                      **summary}
    else:
        raise ValueError("road staging status invalid: " + str(status))
    membership["inventorySHA256"] = membership.get("inventorySHA256") if summary["memberCount"] else None
    updated = dict(receipt)
    updated["phase"] = "finalized"
    updated["appMembership"] = membership
    write_receipt(output, updated)
    return updated


def write_receipt(path, receipt):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_name(path.name + ".tmp")
    with temporary.open("w", encoding="utf-8") as stream:
        json.dump(receipt, stream, sort_keys=True, ensure_ascii=False, indent=2)
        stream.write("\n")
    os.replace(temporary, path)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)
    stage_parser = sub.add_parser("stage")
    stage_parser.add_argument("--repo", type=Path, required=True)
    stage_parser.add_argument("--source-commit", required=True)
    stage_parser.add_argument("--run-id", type=int, default=BINDING_RUN)
    stage_parser.add_argument("--artifact-name", default=ARTIFACT)
    stage_parser.add_argument("--artifacts-json", type=Path, required=True)
    stage_parser.add_argument("--destination", type=Path, required=True)
    stage_parser.add_argument("--output", type=Path, required=True)
    stage_parser.add_argument("--rebuilt-artifact-id", type=int)
    stage_parser.add_argument("--rebuilt-archive-digest")
    final_parser = sub.add_parser("finalize")
    final_parser.add_argument("--repo", type=Path, required=True)
    final_parser.add_argument("--source-commit", required=True)
    final_parser.add_argument("--app", type=Path, required=True)
    final_parser.add_argument("--receipt", type=Path, required=True)
    final_parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    if args.command == "stage":
        receipt = stage(args.repo, args.source_commit, args.run_id, args.artifact_name,
                        args.artifacts_json, args.destination, args.output,
                        token=os.environ.get("GH_TOKEN", ""),
                        rebuilt_artifact_id=args.rebuilt_artifact_id,
                        rebuilt_archive_digest=args.rebuilt_archive_digest)
        print(json.dumps({"status": receipt["status"], "reason": receipt["reason"],
                          "bindingRun": receipt["bindingRun"],
                          "silentSkip": receipt["silentSkip"],
                          "requiredForBaseAcceptance": receipt["requiredForBaseAcceptance"],
                          "missingScope": receipt["missingScope"]}, sort_keys=True))
    else:
        receipt = finalize(args.repo, args.source_commit, args.app,
                           args.receipt, args.output)
        print(json.dumps({"status": receipt["status"], "reason": receipt["reason"],
                          "appMembership": receipt["appMembership"],
                          "silentSkip": receipt["silentSkip"]}, sort_keys=True))


if __name__ == "__main__":
    main()
