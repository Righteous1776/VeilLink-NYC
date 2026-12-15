#!/usr/bin/env python3
"""Summarize real full-member payload measurements after native CI passes.

The CI summary job depends on all five native replay jobs. This script
itself validates producer receipts only, not GitHub job authenticity.
A historical overlay model is computed only if the previous complete
member payloads match its recorded historical baseline exactly.
"""
import argparse
from collections import Counter
import json
from pathlib import Path

import v15_predictive_page_storage as new
import v15_regional_page_storage as base
from v15_regional_terrain_storage import MANIFEST_PIN

PINS={k:(v[0],v[2],v[3]) for k,v in base.PINS.items()}
PINS["terrain"]=(MANIFEST_PIN,2259,357568872)
HISTORICAL_OVERLAY=480393947
HISTORICAL_ROAD_ZIP=384791712
HISTORICAL_TERRAIN_ZIP=26427045
TARGET=400_000_000

def aggregate(reports):
    base.need(set(reports)==set(PINS),"all five retained resources required")
    sums=Counter()
    modes=Counter()
    sectors={}
    for sector in sorted(PINS):
        r=reports[sector]
        manifest,pages,logical=PINS[sector]
        base.need(r["schema"]==new.SCHEMA and r["sector"]==sector and
                  r["sourceManifestSHA256"]==manifest and
                  r["pages"]==r["reverseReads"]==pages and
                  r["logicalBytes"]==logical and base.valid_digest(r["logicalSHA256"]) and
                  r["originalPageHashesVerified"] is True and r["nativeDecoderQualified"] is False and
                  r["runtimeQualifiedCells"]==[] and r["actualIPA"] is False and
                  r["releaseAccepted"] is False,"receipt source/scope")
        for key in ("storedBytes","previousStoredBytes","previousZIPPayloadBytes",
                    "newZIPPayloadBytes","attemptedStoredBytes","attemptedZIPPayloadBytes"):
            base.need(type(r[key]) is int and r[key]>0,"measurement extent")
        base.need(r["version"] in (0,1,2) and
                  r["newZIPPayloadBytes"]<=r["storedBytes"]<=r["previousStoredBytes"]<=logical and
                  r["previousZIPPayloadBytes"]<=r["previousStoredBytes"] and
                  r["storedSavingsBytes"]==r["previousStoredBytes"]-r["storedBytes"] and
                  r["archiveSavingsBytes"]==r["previousZIPPayloadBytes"]-r["newZIPPayloadBytes"]>=0,
                  "no-regression arithmetic")
        if r["fallbackToPrevious"]:
            base.need(r["storedSavingsBytes"]==r["archiveSavingsBytes"]==0 and r["version"]!=2,
                      "legacy fallback")
        else:
            base.need(r["version"]==2 and r["storedSavingsBytes"]>0 and r["archiveSavingsBytes"]>0 and
                      r["attemptedStoredBytes"]==r["storedBytes"] and
                      r["attemptedZIPPayloadBytes"]==r["newZIPPayloadBytes"],"new complete member")
        base.need(set(r["modes"])<=set("01234") and
                  all(type(v) is int and v>=0 for v in r["modes"].values()) and
                  sum(r["modes"].values())==pages,"mode census")
        if r["version"]!=2:
            base.need(not (set(r["modes"]) & {"3","4"}),"legacy mode scope")
        for key in ("logicalBytes","previousStoredBytes","storedBytes",
                    "previousZIPPayloadBytes","newZIPPayloadBytes",
                    "storedSavingsBytes","archiveSavingsBytes","pages","reverseReads"):
            sums[key]+=r[key]
        modes.update(r["modes"])
        sectors[sector]={key:r[key] for key in (
            "pages","version","storedBytes","previousStoredBytes","newZIPPayloadBytes",
            "previousZIPPayloadBytes","storedSavingsBytes","archiveSavingsBytes","modes")}
    previous_roads=sum(r["previousZIPPayloadBytes"] for k,r in reports.items() if k!="terrain")
    historical_match=(previous_roads==HISTORICAL_ROAD_ZIP and
                      reports["terrain"]["previousZIPPayloadBytes"]==HISTORICAL_TERRAIN_ZIP)
    overlay=HISTORICAL_OVERLAY-sums["archiveSavingsBytes"] if historical_match else None
    return dict(schema="nyc-v15-predictive-storage-summary.v1",
                scope="five complete geometry member payloads",
                totals=dict(sums),modes=dict(modes),sectors=sectors,
                storedSavingsFraction=sums["storedSavingsBytes"]/sums["previousStoredBytes"],
                archiveSavingsFraction=sums["archiveSavingsBytes"]/sums["previousZIPPayloadBytes"],
                historicalBaselineMatched=historical_match,
                historicalPartialAppOverlayBytes=HISTORICAL_OVERLAY,
                conditionalOverlayBytes=overlay,
                conditionalResearchMarginBytes=TARGET-overlay if overlay is not None else None,
                actualAppInventoryMeasured=False,completeIPAArchiveMeasured=False,
                physicalDeviceQualified=False,releaseAccepted=False,actualIPA=False,
                note="Conditional overlay changes only matching historical geometry member payloads, not a new app build.")


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("reports",type=Path)
    p.add_argument("--output",type=Path,required=True)
    a=p.parse_args()
    reports={k:base.parse_json(base.bounded(a.reports/(k+".json"),65536)) for k in PINS}
    result=aggregate(reports)
    with a.output.open("x",encoding="utf-8") as f:
        json.dump(result,f,sort_keys=True,indent=2,allow_nan=False)
        f.write("\n")
    print(json.dumps(result,sort_keys=True),flush=True)


if __name__=="__main__":
    main()
