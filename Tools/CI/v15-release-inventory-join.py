#!/usr/bin/env python3
"""Join the existing size census and release provenance by exact bytes.

Use two independently recorded receipts for the same staged bundle.
This is a read-only inventory consistency gate, not a dependency-closure
claim, automatic asset exclusion, code signing or packaging.
"""
from __future__ import annotations

import argparse
from collections import Counter
import hashlib
import importlib.util
import json
from pathlib import Path

_spec=importlib.util.spec_from_file_location("provenance",Path(__file__).with_name(
    "v15-release-provenance.py"))
p=importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(p)

SCHEMA="nyc-v15-release-inventory-join.v1"
TARGET=500_000_000


def identity(rows):
    return hashlib.sha256(json.dumps(rows,ensure_ascii=False,
        separators=(",",":")).encode("utf-8")).hexdigest()


def checked_rows(items,size_key):
    p.require(isinstance(items,list) and 0<len(items)<=p.MAX_FILES,"member list extent")
    rows={}
    normalized=set()
    for row in items:
        name=row["path"]
        folded=p.normalized_path(name)
        p.require(folded not in normalized,"duplicate or colliding member")
        normalized.add(folded)
        size=row[size_key]
        digest=row["sha256"]
        p.require(type(size) is int and 0<=size<=1<<50 and p.digest(digest),"member identity")
        rows[name]=(size,digest)
    return rows


def verify_pins(census,provenance,census_sha,provenance_sha,source):
    p.require(p.digest(census_sha) and p.digest(provenance_sha) and p.digest(source,40),
              "independent receipt and source pins required")
    p.require(hashlib.sha256(p.canonical(census)).hexdigest()==census_sha,
              "size census receipt hash")
    p.require(hashlib.sha256(p.canonical(provenance)).hexdigest()==provenance_sha,
              "provenance receipt hash")
    p.require(census.get("schema")=="nyc-v15-release-input-census.v1" and
              provenance.get("schema")==p.SCHEMA and provenance.get("sourceCommit")==source,
              "receipt schema/source binding")
    p.require(census.get("actualIPA") is False and provenance.get("actualIPA") is False and
              census.get("releaseAccepted") is False and provenance.get("releaseAccepted") is False,
              "receipt scope")


def join(census,provenance,census_sha,provenance_sha,source):
    verify_pins(census,provenance,census_sha,provenance_sha,source)
    a=checked_rows(census["files"],"logicalBytes")
    b=checked_rows(provenance["members"],"bytes")
    missing=sorted(set(a)-set(b))
    added=sorted(set(b)-set(a))
    changed=sorted(name for name in set(a)&set(b) if a[name]!=b[name])
    p.require(not missing and not added and not changed,
              "different staged bundle inventories: missing=%d extra=%d changed=%d"%
              (len(missing),len(added),len(changed)))
    logical=sum(size for size,_ in a.values())
    p.require(len(a)==census["inputFiles"]==provenance["memberCount"] and
              logical==census["logicalBytes"]==provenance["logicalBytes"],"member census")
    original=[[name,size,digest] for name,(size,digest) in sorted(a.items())]
    p.require(identity(original)==census["inputIdentitySHA256"],"size inventory identity")
    p.require(hashlib.sha256(p.canonical(provenance["members"])).hexdigest()==
              provenance["inventorySHA256"],"provenance inventory identity")
    zip_model=census["modeledZIP"]
    payload=archive_members=0
    categories=Counter()
    for row in census["files"]:
        stored=row["modeledPayloadBytes"]
        member=row["modeledMemberBytes"]
        p.require(type(stored) is int and 0<=stored<=row["logicalBytes"] and
                  type(member) is int and member>=stored,"ZIP member bounds")
        p.require(isinstance(row["category"],str) and 0<len(row["category"])<=100,
                  "resource category")
        payload+=stored
        archive_members+=member
        categories[row["category"]]+=member
    end=zip_model["endBytes"]
    archive=zip_model["archiveBytes"]
    p.require(type(end) is int and end in (22,98) and
              payload==zip_model["payloadBytes"] and archive==archive_members+end and
              archive==zip_model["localBytes"]+zip_model["centralBytes"]+end and
              census["targetBytes"]==TARGET and
              census["modeledBelowTarget"]==(archive<TARGET) and
              census["modeledMarginBytes"]==TARGET-archive,"ZIP arithmetic")
    flags=[]
    for row in census["files"]:
        for flag in row["reviewFlags"]:
            flags.append((row["path"],flag))
    for row in provenance["reviewFlags"]:
        p.require(row["path"] in a,"unbound provenance review flag")
        flags.append((row["path"],row["reason"]))
    notices=sorted(name for name in a if any(part.lower() in
        ("notices","licenses","licences","attribution") or
        part.lower().startswith(("license","licence","attribution","notice"))
        for part in name.split("/")))
    return dict(schema=SCHEMA,sourceCommit=source,sourceBinding=provenance["sourceBinding"],
                censusSHA256=census_sha,provenanceSHA256=provenance_sha,
                memberCount=len(a),logicalBytes=logical,memberIdentitySHA256=identity(original),
                modeledArchiveBytes=archive,targetBytes=TARGET,modeledMarginBytes=TARGET-archive,
                modeledBelowTarget=archive<TARGET,categoryArchiveBytes=dict(sorted(categories.items())),
                archiveEndBytes=end,reviewFlags=[dict(path=x,reason=y) for x,y in sorted(set(flags))],
                noticeCandidates=notices,noticeLicenseComplete=False,
                dependencyClosureAccepted=False,actualIPA=False,releaseAccepted=False,
                scope="matching staged byte inventories only; no runtime or license closure")


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("census",type=Path)
    parser.add_argument("provenance",type=Path)
    parser.add_argument("--census-sha256",required=True)
    parser.add_argument("--provenance-sha256",required=True)
    parser.add_argument("--source-commit",required=True)
    parser.add_argument("--output",required=True,type=Path)
    a=parser.parse_args()
    report=join(p.read_json(a.census),p.read_json(a.provenance),
                a.census_sha256,a.provenance_sha256,a.source_commit)
    with a.output.open("x",encoding="utf-8") as stream:
        json.dump(report,stream,sort_keys=True,ensure_ascii=False,indent=2)
        stream.write("\n")
    print(json.dumps({k:report[k] for k in ("memberCount","logicalBytes",
        "modeledArchiveBytes","modeledBelowTarget","releaseAccepted")},sort_keys=True))


if __name__=="__main__":
    main()
