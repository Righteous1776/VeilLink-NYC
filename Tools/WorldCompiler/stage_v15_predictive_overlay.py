#!/usr/bin/env python3
"""Restage an authenticated V1 regional candidate with five V2 transports.

Preserve every non-transport member byte-for-byte. This is a new candidate
directory, not a modification of the existing resource artifact or an app.
The producer receipts are checked against independent forward/reverse
replay of both transports, pinned source manifests and actual file sizes.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import tempfile

import stage_v15_regional_candidate as stage
import v15_regional_page_storage as legacy
import v15_predictive_page_storage as predictive
from v15_regional_terrain_storage import open_terrain

SECTORS = ("nw", "ne", "sw", "se", "terrain")
GEOMETRY_PATHS = {
    **{s: "RoadVisual/"+s+"/pages.bin" for s in SECTORS if s != "terrain"},
    "terrain": "Terrain/mesh.bin",
}
REPLAY_FIELDS = ("version", "storedBytes", "logicalBytes", "logicalSHA256",
                 "pages", "reverseReads", "modes", "largestLogicalPage",
                 "originalPageHashesVerified")


def load_receipt(path):
    return legacy.parse_json(legacy.bounded(path, stage.MAX_JSON))


def source_for(root, sector):
    return (open_terrain(root, raw_payload=False) if sector == "terrain" else
            legacy.open_source(root, sector, raw_payload=False))


def verify_replacement(source, replacement, receipt, old_transport):
    """Verify exact source identity and the new complete member, not a sample."""
    stage.require(receipt["schema"] == predictive.SCHEMA and
                  receipt["sector"] == source.sector and
                  receipt["sourceManifestSHA256"] == source.digest and
                  receipt["runtimeQualifiedCells"] == [] and
                  receipt["actualIPA"] is False and receipt["releaseAccepted"] is False and
                  receipt["nativeDecoderQualified"] is False, "predictive receipt scope")
    before = legacy.Reader(source.root/source.payload_name, source)
    replay = predictive.verify(source, replacement, before)
    for key in REPLAY_FIELDS:
        stage.require(replay[key] == receipt[key], "predictive replay disagreement: "+key)
    stage.require(old_transport["logicalBytes"] == replay["logicalBytes"] and
                  old_transport["logicalSHA256"] == replay["logicalSHA256"] and
                  old_transport["pages"] == replay["pages"] and
                  old_transport["storedBytes"] == before.size == receipt["previousStoredBytes"],
                  "baseline transport mismatch")
    old_zip = legacy.zip_payload(before.path)
    new_zip = legacy.zip_payload(replacement/source.payload_name)
    stage.require(old_zip == receipt["previousZIPPayloadBytes"] and
                  new_zip == receipt["newZIPPayloadBytes"] and
                  before.size-replay["storedBytes"] == receipt["storedSavingsBytes"] >= 0 and
                  old_zip-new_zip == receipt["archiveSavingsBytes"] >= 0,
                  "complete member measurement mismatch")
    if receipt["fallbackToPrevious"]:
        stage.require(replay["version"] != 2 and
                      stage.hash_file(before.path) ==
                      stage.hash_file(replacement/source.payload_name), "non-identical fallback")
    else:
        stage.require(replay["version"] == 2 and replay["storedBytes"] < before.size and
                      new_zip < old_zip, "new codec must improve both metrics")
    return dict(logicalBytes=replay["logicalBytes"], storedBytes=replay["storedBytes"],
                pages=replay["pages"], logicalSHA256=replay["logicalSHA256"],
                packed=replay["version"] != 0), dict(
                    version=replay["version"], previousStoredBytes=before.size,
                    storedBytes=replay["storedBytes"], previousZIPPayloadBytes=old_zip,
                    newZIPPayloadBytes=new_zip, archiveSavingsBytes=old_zip-new_zip,
                    logicalSHA256=replay["logicalSHA256"], modes=replay["modes"])


def compare_members(before, after, replacements):
    """Require exact membership and forbid any unplanned changed member."""
    a = {r["path"]: r for r in before}
    b = {r["path"]: r for r in after}
    stage.require(len(a) == len(before) and len(b) == len(after) and
                  set(a) == set(b), "candidate membership changed")
    stage.require(set(replacements) <= set(a), "missing replacement path")
    changed = []
    for path in sorted(a):
        if path not in replacements:
            stage.require(a[path] == b[path], "unplanned member change: "+path)
        elif a[path] != b[path]:
            stage.require(b[path]["bytes"] < a[path]["bytes"],
                          "replacement increased size: "+path)
            changed.append(path)
    return changed


def restage(baseline, baseline_receipt, inputs, destination):
    baseline = stage.root_dir(baseline)
    inputs = stage.root_dir(inputs)
    destination = Path(destination)
    stage.require(not destination.exists() and not destination.is_symlink(), "output exists")
    stage.require(not any(destination.resolve().is_relative_to(p.resolve())
                          for p in (baseline, inputs)), "nested output")
    stage.verify_inventory(baseline, baseline_receipt)
    stage.require(baseline_receipt["releaseAccepted"] is False and
                  baseline_receipt["dependencyClosureAccepted"] is False and
                  set(baseline_receipt["transports"]) == set(SECTORS),
                  "baseline candidate scope")
    stage.require({p.name for p in inputs.iterdir()} == set(SECTORS),
                  "exact five replacement directories")
    reports = {}
    measurements = {}
    verified = {}
    for sector in SECTORS:
        relative = GEOMETRY_PATHS[sector]
        old_directory = stage.root_dir(baseline/Path(relative).parent)
        replacement = stage.root_dir(inputs/sector)
        source = source_for(old_directory, sector)
        receipt = load_receipt(replacement/"predictive-receipt.json")
        reports[sector], measurements[sector] = verify_replacement(
            source, replacement, receipt, baseline_receipt["transports"][sector])
        payload = replacement/source.payload_name
        verified[relative] = (payload, *stage.hash_file(payload))
    destination.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=destination.parent) as tmp:
        out = Path(tmp)/"candidate"
        out.mkdir()
        for row in baseline_receipt["members"]:
            path = row["path"]
            if path in verified:
                payload, size, digest = verified[path]
                stage.copy_file(payload, out/path, size, digest)
            else:
                stage.copy_file(baseline/path, out/path, row["bytes"], row["sha256"])
        members = stage.inventory(out)
        changed = compare_members(baseline_receipt["members"], members, verified)
        for sector in SECTORS:
            rel = GEOMETRY_PATHS[sector]
            source = source_for(baseline/Path(rel).parent, sector)
            replay = stage.compact_replay(source, out/Path(rel).parent, allow_predictive=True)
            stage.require(replay == reports[sector], "staged transport replay")
        result = dict(baseline_receipt, transports=reports, members=members,
                      memberCount=len(members), candidateBytes=sum(r["bytes"] for r in members),
                      inventorySHA256=hashlib.sha256(stage.canonical(members)).hexdigest(),
                      predictiveTransportMeasurements=measurements,
                      baselineInventorySHA256=baseline_receipt["inventorySHA256"],
                      changedTransportMembers=changed,
                      defaultActivation=False, nativeDecoderQualified=False)
        stage.verify_inventory(out, result)
        stage.verify_inventory(baseline, baseline_receipt)
        os.rename(out, destination)
    return result


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("baseline", type=Path)
    p.add_argument("baseline_receipt", type=Path)
    p.add_argument("inputs", type=Path)
    p.add_argument("destination", type=Path)
    p.add_argument("--receipt", type=Path, required=True)
    a = p.parse_args()
    stage.require(not a.receipt.exists() and
                  not any(a.receipt.resolve().is_relative_to(x.resolve())
                          for x in (a.baseline, a.inputs, a.destination)), "external receipt")
    result = restage(a.baseline, load_receipt(a.baseline_receipt), a.inputs, a.destination)
    with a.receipt.open("x", encoding="utf-8") as f:
        json.dump(result, f, indent=2, sort_keys=True)
        f.write("\n")
    print(json.dumps({k:v for k,v in result.items() if k != "members"}, sort_keys=True))


if __name__ == "__main__":
    main()
