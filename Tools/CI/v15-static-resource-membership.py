#!/usr/bin/env python3
"""Verify exact source-controlled offline resources and notices in an app.

The known immutable legacy city, five borough references and notice files
are checked independently of generated NativeWorld. Neither this inventory
nor a notice is a complete redistribution/license decision.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import stat

SCHEMA = "nyc-v15-static-resource-membership.v1"
LIMIT = 32 * 1024 * 1024
NOTICE_LIMIT = 128 * 1024
CITY = "Assets/City"
BOROUGHS = "Assets/NYC/Boroughs"
NOTICES = "Assets/Notices"
ORIGINAL_LICENSE = "Engine/Scene/LICENSE"
REGIONS = frozenset(("manhattan", "brooklyn", "queens", "bronx", "staten-island"))
THREE_LICENSE = "Three.js-LICENSE.txt"
THREE_LICENSE_IDENTITY = (1081, "8b378ebe60e2fe500158cb0ac71cb5e8b7d92953c2abcc63a0eb90499653b5bc")
EXPECTED_NOTICES = frozenset(("Slop-New-York-LICENSE.txt", "Attribution.txt", THREE_LICENSE))
PENDING = (
    "NYC Open Data and ODbL dataset-specific redistribution review",
    "NativeWorld generated and third-party model/audio/animation inventory",
    "Original project and third-party source-to-runtime dependency closure",
)


def require(condition, message):
    if not condition:
        raise ValueError(message)


def regular(path, limit=LIMIT):
    path = Path(path)
    before = path.lstat()
    require(stat.S_ISREG(before.st_mode) and 0 < before.st_size <= limit,
            "invalid regular file: " + path.name)
    digest = hashlib.sha256()
    count = 0
    fd = os.open(path, os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0))
    with os.fdopen(fd, "rb") as stream:
        opened = os.fstat(stream.fileno())
        require((opened.st_dev, opened.st_ino, opened.st_size) ==
                (before.st_dev, before.st_ino, before.st_size),
                "file changed before read")
        while data := stream.read(1024 * 1024):
            count += len(data)
            digest.update(data)
        after = os.fstat(stream.fileno())
    require((after.st_size, after.st_mtime_ns, after.st_ctime_ns) ==
            (opened.st_size, opened.st_mtime_ns, opened.st_ctime_ns)
            and count == opened.st_size, "file changed during read")
    return count, digest.hexdigest()


def unique(pairs):
    result = {}
    for key, value in pairs:
        require(key not in result, "duplicate JSON key")
        result[key] = value
    return result


def read_manifest(path):
    identity = regular(path, 2 * 1024 * 1024)
    raw = Path(path).read_bytes()
    require((len(raw), hashlib.sha256(raw).hexdigest()) == identity,
            "manifest changed")
    def reject_nonfinite(value):
        raise ValueError("nonfinite JSON: " + value)
    return json.loads(raw, object_pairs_hook=unique, parse_constant=reject_nonfinite)


def root(path):
    path = Path(path)
    require(stat.S_ISDIR(path.lstat().st_mode), "real directory required")
    return path


def child_root(base, relative):
    directory = root(base)
    for part in relative.split("/"):
        require(part and part not in (".", ".."), "invalid root part")
        directory = root(directory / part)
    return directory


def exact_members(directory, expected):
    directory = root(directory)
    observed = {entry.name for entry in directory.iterdir()}
    require(observed == set(expected), "member inventory mismatch: " + directory.name)
    return {name: regular(directory / name) for name in sorted(observed)}


def match_manifest(row, identity, label):
    require(type(row["bytes"]) is int and row["bytes"] == identity[0]
            and row["sha256"] == identity[1], "manifest identity: " + label)


def inspect(repo, app=None, source_commit=None):
    repo = root(repo)
    require(source_commit is None or re.fullmatch(r"[0-9a-f]{40}", source_commit),
            "source commit format")
    city = child_root(repo, CITY)
    boroughs = child_root(repo, BOROUGHS)
    notices = child_root(repo, NOTICES)
    city_rows = exact_members(city, {"index.html", "manifest.json"})
    borough_rows = exact_members(boroughs,
                                 {name + ".json" for name in REGIONS} | {"manifest.json"})
    notice_rows = exact_members(notices, EXPECTED_NOTICES)
    original_license = child_root(repo, "Engine/Scene") / "LICENSE"
    require(regular(original_license, NOTICE_LIMIT) ==
            regular(notices / "Slop-New-York-LICENSE.txt", NOTICE_LIMIT),
            "original license bytes changed")
    require(notice_rows[THREE_LICENSE] == THREE_LICENSE_IDENTITY,
            "Three.js r187 upstream license bytes changed")
    lock = read_manifest(repo / "package-lock.json")
    three = lock["packages"]["node_modules/three"]
    require(three["version"] == "0.187.0" and
            three["resolved"] == "https://registry.npmjs.org/three/-/three-0.187.0.tgz",
            "Three.js lock provenance")
    attribution = notices / "Attribution.txt"
    identity = regular(attribution, NOTICE_LIMIT)
    attribution_bytes = attribution.read_bytes()
    require((len(attribution_bytes), hashlib.sha256(attribution_bytes).hexdigest()) ==
            identity, "notice changed")
    text = attribution_bytes.decode("utf-8")
    for phrase in ("Slop New York", "Three.js", "NYC Open Data", "OpenStreetMap",
                   "ODbL", "not a complete"):
        require(phrase in text, "missing attribution scope: " + phrase)

    cm = read_manifest(city / "manifest.json")
    require(cm["schema"] == 1 and cm["three"] == "0.187.0"
            and cm["runtimeCDN"] is False and cm["runtimeRequiresInternet"] is False
            and cm["sceneDetailReduced"] is False
            and cm["cityBundleSHA256"] == cm["sha256"]
            and set(cm["bundledRegions"]) == REGIONS
            and len(cm["bundledRegions"]) == len(REGIONS),
            "legacy manifest contract")
    match_manifest(cm, city_rows["index.html"], "legacy city")
    bm = read_manifest(boroughs / "manifest.json")
    require(bm["schema"] == "veillink-nyc-five-borough-catalog.v1"
            and bm["runtime"]["gameMap"] == CITY + "/index.html"
            and bm["runtime"]["sha256"] == city_rows["index.html"][1]
            and bm["runtime"]["runtimeRequiresInternet"] is False,
            "borough/legacy linkage")
    ids = set()
    for row in bm["regions"]:
        region = row["id"]
        require(region in REGIONS and region not in ids
                and row["sourcePath"] == BOROUGHS + "/" + region + ".json",
                "region identity")
        ids.add(region)
        match_manifest(row, borough_rows[region + ".json"], region)
    require(ids == REGIONS, "complete borough inventory")
    groups = {"City": city_rows, "Boroughs": borough_rows, "Notices": notice_rows}
    if app is not None:
        app = root(app)
        for name, expected in groups.items():
            actual = exact_members(child_root(app, name), expected)
            require(actual == expected, "app byte mismatch: " + name)
    rows = [dict(path=group + "/" + name, bytes=identity[0], sha256=identity[1])
            for group, members in sorted(groups.items())
            for name, identity in sorted(members.items())]
    return dict(schema=SCHEMA, sourceCommit=source_commit,
                scope="source-controlled static resources only",
                sourceInventoryVerified=True, appMembershipVerified=app is not None,
                members=rows, memberCount=len(rows),
                totalBytes=sum(row["bytes"] for row in rows),
                originalLicenseExact=True, threeLicenseExact=True,
                threeLicenseVersion="0.187.0", geographicAttributionPresent=True,
                pendingLicenseReviews=list(PENDING), noticeLicenseComplete=False,
                offlineRuntimeAccepted=False, dependencyClosureAccepted=False,
                actualIPA=False, releaseAccepted=False)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("repo", type=Path)
    p.add_argument("--app", type=Path)
    p.add_argument("--source-commit")
    p.add_argument("--output", type=Path, required=True)
    a = p.parse_args()
    output = a.output.resolve()
    require(a.app is None or not output.is_relative_to(a.app.resolve()),
            "do not write into audited application")
    result = inspect(a.repo, a.app, a.source_commit)
    with a.output.open("x", encoding="utf-8") as stream:
        json.dump(result, stream, indent=2, sort_keys=True)
        stream.write("\n")
    print(json.dumps({k: result[k] for k in (
        "memberCount", "totalBytes", "sourceInventoryVerified",
        "appMembershipVerified", "noticeLicenseComplete", "releaseAccepted")},
        sort_keys=True))


if __name__ == "__main__":
    main()
