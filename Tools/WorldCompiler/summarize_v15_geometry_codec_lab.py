#!/usr/bin/env python3
"""Combine all five research reports without inventing a full-archive result."""
from __future__ import annotations

import argparse
from collections import Counter
import json
import math
from pathlib import Path

import v15_geometry_codec_lab as lab
import v15_regional_page_storage as base
from v15_regional_terrain_storage import MANIFEST_PIN

PINS = {k: (v[0],v[2],v[3]) for k,v in base.PINS.items()}
PINS["terrain"]=(MANIFEST_PIN,2259,357568872)
SCHEMA="nyc-v15-geometry-codec-research-summary.v1"
TARGET_BASE=480393947
ROAD_ZIP_BASE=384791712


def check_report(report, sector):
    manifest,pages,logical=PINS[sector]
    base.need(report["schema"]==lab.SCHEMA and report["sector"]==sector and
              report["sourceManifestSHA256"]==manifest and report["sourcePages"]==pages and
              report["sourceLogicalBytes"]==logical and report["originalPageHashesVerified"] is True and
              report["completeArchiveMeasured"] is False and report["nativeDecoderQualified"] is False and
              report["runtimeQualifiedCells"]==[] and report["actualIPA"] is False and
              report["releaseAccepted"] is False,"source and scope")
    rows=report["rows"]
    base.need(report["scope"] in ("all-pages","size-stratified-sample") and
              0<len(rows)<=pages and len(rows)==report["sampledPages"],"sample extent")
    expected_methods=set(lab.METHODS if report["includeLZMA"] else
                         [m for m in lab.METHODS if not m.endswith("-lzma")])
    seen=set()
    last=-1
    for row in rows:
        i=row["pageIndex"]
        base.need(type(i) is int and last<i<pages and i not in seen and
                  base.valid_digest(row["logicalSHA256"]) and
                  type(row["logicalOffset"]) is int and row["logicalOffset"]>=0 and
                  type(row["logicalBytes"]) is int and
                  0<row["logicalBytes"]<=base.MAX_TERRAIN_PAGE and
                  row["logicalOffset"]+row["logicalBytes"]<=logical,
                  "page identity")
        last=i;seen.add(i)
        methods=row["methods"]
        base.need(set(methods)==expected_methods,"method census")
        for method,stat in methods.items():
            base.need(type(stat["bytes"]) is int and stat["bytes"]>0 and
                      type(stat["individuallyZippedBytes"]) is int and
                      0<stat["individuallyZippedBytes"]<=stat["bytes"] and
                      all(type(stat[t]) in (float,int) and math.isfinite(stat[t]) and stat[t]>=0
                          for t in ("encodeSeconds","decodeSeconds")),"method extent")
        rank=lambda name:(methods[name]["bytes"],lab.METHODS.index(name))
        deflate=min((name for name in methods if not name.endswith("-lzma")),key=rank)
        research=min(methods,key=rank)
        base.need(row["baselineBytes"]==methods["baseline"]["bytes"]<=row["logicalBytes"] and
                  row["bestDeflateMethod"]==deflate and
                  row["bestDeflateBytes"]==methods[deflate]["bytes"] and
                  row["bestResearchMethod"]==research and
                  row["bestResearchBytes"]==methods[research]["bytes"],
                  "verified fallback selection")
    if report["scope"]=="all-pages":
        base.need(len(rows)==pages and sum(r["logicalBytes"] for r in rows)==logical,
                  "complete page census")
    recalculated=lab.summarize(rows,report["scope"])
    for key,value in recalculated.items():
        base.need(report[key]==value,"summary disagreement: "+key)
    return rows


def aggregate(reports):
    base.need(set(reports)==set(PINS),"five source reports required")
    scopes={r["scope"] for r in reports.values()}
    base.need(len(scopes)==1,"mixed measurement scopes")
    all_rows=[]
    roads=[]
    sectors={}
    for sector in sorted(PINS):
        report=reports[sector]
        rows=check_report(report,sector)
        all_rows.extend(rows)
        if sector!="terrain":
            roads.extend(rows)
        sectors[sector]={k:report[k] for k in (
            "sampledPages","sampledLogicalBytes","baselineStoredBytes",
            "bestDeflateStoredBytes","bestResearchStoredBytes",
            "bestDeflateSavingsFraction","bestResearchSavingsFraction",
            "deflateChoices","researchChoices")}
    base.need(len({tuple(sorted(r["methods"])) for r in all_rows})==1,
              "inconsistent candidate methods")
    scope=next(iter(scopes))
    return dict(schema=SCHEMA,scope=scope,sectors=sectors,
                roads=lab.summarize(roads,scope),
                combined=lab.summarize(all_rows,scope),
                historicalPartialAppOverlayBytes=TARGET_BASE,
                historicalRoadOuterZIPPayloadBytes=ROAD_ZIP_BASE,
                projectedIPABytes=None,completeArchiveMeasured=False,
                runtimeDecoderQualified=False,actualIPA=False,releaseAccepted=False,
                note="Page payload savings are not whole-file ZIP savings. No extrapolated IPA or deployment approval.")


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("reports",type=Path)
    parser.add_argument("--output",type=Path,required=True)
    a=parser.parse_args()
    reports={sector:base.parse_json(base.bounded(a.reports/(sector+".json"),
                                                 64*1024*1024))
             for sector in PINS}
    result=aggregate(reports)
    with a.output.open("x",encoding="utf-8") as stream:
        json.dump(result,stream,indent=2,sort_keys=True,allow_nan=False)
        stream.write("\n")
    print(json.dumps(result,sort_keys=True))


if __name__=="__main__":
    main()
