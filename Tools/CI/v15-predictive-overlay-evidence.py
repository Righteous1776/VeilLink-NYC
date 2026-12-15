#!/usr/bin/env python3
"""Compare historical simulator inventory against exact restaged V2 resources.

Read-only modeling, using the same ZIP method for old and new members.
A new application binary is not built or measured by this script. The
historical application evidence remains attached to its original commit.
"""
from __future__ import annotations
import argparse
import importlib.util
import json
from pathlib import Path

spec=importlib.util.spec_from_file_location(
    "app_evidence",Path(__file__).with_name("v15-audit-app-evidence.py"))
app=importlib.util.module_from_spec(spec)
spec.loader.exec_module(app)

SCHEMA="nyc-v15-predictive-overlay-evidence.v1"
PATHS={"RoadVisual/"+s+"/pages.bin" for s in ("nw","ne","sw","se")} | {"Terrain/mesh.bin"}
SOURCE="4671f915abfe13b3c0c1347027697bf1f9dc67fb"
TARGET=400_000_000


def read(path):
    return app.p.read_json(path)


def compare(base,provenance,joined,summary,old,new,receipt,source=SOURCE):
    app.checked_scope(provenance,source)
    recomputed=app.j.join(base,provenance,app.pin(base),app.pin(provenance),source)
    app.require(recomputed==joined and summary["base"]==joined and
                summary["sourceCommit"]==source and summary["sourceBinding"]=="embedded-match" and
                summary["baseIsCompleteRelease"] is False and
                summary["actualIPA"] is False and summary["releaseAccepted"] is False,
                "historical app evidence disagreement")
    app.require(summary["bundlePlatform"]==provenance["bundle"]["platform"]=="iPhoneSimulator",
                "historical simulator evidence only")
    app.verify_staged_region(new,receipt)
    app.require(receipt["defaultActivation"] is False and
                receipt["nativeDecoderQualified"] is False and
                receipt["dependencyClosureAccepted"] is False,
                "candidate-only receipt scope")
    for census in (old,new):
        app.require(census["schema"]==app.c.SCHEMA and
                    census["compressionLevel"]==base["compressionLevel"] and
                    census["zlibVersion"]==base["zlibVersion"] and
                    census["actualIPA"] is False and census["releaseAccepted"] is False,
                    "identical ZIP method required")
    before={r["path"]:r for r in old["files"]}
    after={r["path"]:r for r in new["files"]}
    app.require(len(before)==len(old["files"]) and len(after)==len(new["files"]) and
                set(before)==set(after) and PATHS<=set(before),"member inventory changed")
    old_members=[dict(path=r["path"],bytes=r["logicalBytes"],sha256=r["sha256"])
                 for r in old["files"]]
    app.require(app.pin(old_members)==receipt["baselineInventorySHA256"],
                "baseline region inventory mismatch")
    changes=[]
    saved=0
    for path in sorted(before):
        a,b=before[path],after[path]
        if path not in PATHS:
            app.require(a==b,"non-geometry member changed: "+path)
            continue
        sector="terrain" if path.startswith("Terrain/") else path.split("/")[1]
        m=receipt["predictiveTransportMeasurements"][sector]
        app.require(a["logicalBytes"]==m["previousStoredBytes"] and
                    b["logicalBytes"]==m["storedBytes"] and
                    a["modeledPayloadBytes"]==m["previousZIPPayloadBytes"] and
                    b["modeledPayloadBytes"]==m["newZIPPayloadBytes"] and
                    a["modeledPayloadBytes"]-b["modeledPayloadBytes"]==m["archiveSavingsBytes"]>=0,
                    "measured transport mismatch")
        if a["sha256"]!=b["sha256"]:
            app.require(b["logicalBytes"]<a["logicalBytes"],"changed member not smaller")
            changes.append(path)
        else:
            app.require(a==b,"unchanged member identity mismatch")
        saved+=m["archiveSavingsBytes"]
    app.require(changes==sorted(receipt["changedTransportMembers"]),"changed transport census")
    previous=app.overlay_model(base,old)
    current=app.overlay_model(base,new)
    app.require(previous==summary["overlay"],"historical overlay disagreement")
    app.require(previous["memberCount"]==current["memberCount"] and
                previous["baseMembersRemoved"]==current["baseMembersRemoved"]==0,
                "overlay membership changed")
    difference=previous["modeledZIP"]["archiveBytes"]-current["modeledZIP"]["archiveBytes"]
    app.require(difference==saved,"overlay ZIP savings accounting")
    return dict(schema=SCHEMA,historicalAppSourceCommit=source,
                historicalAppCensusSHA256=app.pin(base),
                baselineRegionInventorySHA256=receipt["baselineInventorySHA256"],
                predictiveRegionInventorySHA256=receipt["inventorySHA256"],
                previous=previous,current=current,changedTransportMembers=changes,
                unchangedRegionMembers=len(before)-len(changes),
                archiveSavingsBytes=difference,
                researchTargetBytes=TARGET,
                researchMarginBytes=TARGET-current["modeledZIP"]["archiveBytes"],
                historicalAppOnly=True,newAppMeasured=False,
                completeReleaseDependencies=False,physicalDeviceQualified=False,
                actualIPA=False,releaseAccepted=False)


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("historical",type=Path)
    p.add_argument("candidate",type=Path)
    p.add_argument("receipt",type=Path)
    p.add_argument("--output",required=True,type=Path)
    a=p.parse_args()
    base=read(a.historical/"base-size.json")
    provenance=read(a.historical/"base-provenance.json")
    joined=read(a.historical/"base-joined.json")
    summary=read(a.historical/"summary.json")
    old=read(a.historical/"regional-size.json")
    new=app.c.census(a.candidate,level=base["compressionLevel"],prefix=old["prefix"])
    report=compare(base,provenance,joined,summary,old,new,read(a.receipt))
    with a.output.open("x",encoding="utf-8") as out:
        json.dump(report,out,indent=2,sort_keys=True)
        out.write("\n")
    print(json.dumps(report,sort_keys=True))


if __name__=="__main__":
    main()
