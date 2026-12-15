#!/usr/bin/env python3
"""Read-only app inventory and optional, non-installed regional overlay model.

This reuses the existing app provenance and ZIP census contracts. No
files in the application or candidate are written, removed or signed.
The overlay models additive resource cost, NOT dependency closure.
"""
from __future__ import annotations
import argparse
from collections import Counter
import hashlib
import importlib.util
import json
from pathlib import Path

def load(name):
    spec=importlib.util.spec_from_file_location(name,Path(__file__).with_name(name+".py"))
    mod=importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod

p=load("v15-release-provenance")
c=load("audit-v15-release-inputs")
j=load("v15-release-inventory-join")
SCHEMA="nyc-v15-app-evidence.v1"
REGIONAL="NativeWorld/V15RegionalCandidate"
PREFIX="Payload/VeilLinkNYC.app/"

def pin(value):
    return hashlib.sha256(p.canonical(value)).hexdigest()

def require(condition,message):
    if not condition:
        raise ValueError(message)

def checked_scope(provenance,source):
    require(provenance["sourceCommit"]==source and
            provenance["sourceBinding"]=="embedded-match","actual source binding required")
    require(provenance["actualIPA"] is False and
            provenance["releaseAccepted"] is False,"read-only evidence required")

def overlay_model(base,region):
    """Recalculate all member header sizes under their final relative paths.

    Existing members are retained. A candidate file may coincide with an
    existing identical byte member at the exact same path, but cannot
    silently replace it. Duplicate data at different paths remain counted.
    """
    require(base["schema"]==region["schema"]==c.SCHEMA and
            base["compressionLevel"]==region["compressionLevel"] and
            base["zlibVersion"]==region["zlibVersion"],"same ZIP measurement method required")
    for item in (base,region):
        require(item["actualIPA"] is False and item["releaseAccepted"] is False,
                "staged census scope")
    rows={}
    folded={}
    matches=0
    additions=0
    def add(row,path,candidate):
        nonlocal matches,additions
        normalized=p.normalized_path(path)
        prior=folded.get(normalized)
        require(prior is None or prior==path,"case/Unicode collision in overlay")
        if path in rows:
            require(candidate,"duplicate base member")
            old=rows[path]
            require((old["logicalBytes"],old["sha256"],old["modeledPayloadBytes"])==
                    (row["logicalBytes"],row["sha256"],row["modeledPayloadBytes"]),
                    "candidate would replace existing bytes: "+path)
            matches+=1
            return
        # File-to-directory collisions must fail before archive modeling.
        pieces=normalized.split("/")
        require(all("/".join(pieces[:i]) not in folded for i in range(1,len(pieces))),
                "candidate file ancestor collision")
        require(not any(k.startswith(normalized+"/") for k in folded),
                "candidate directory collision")
        folded[normalized]=path
        value=dict(row,path=path,category=c.classify(path))
        rows[path]=value
        if candidate:
            additions+=1
    for row in base["files"]:
        add(row,row["path"],False)
    for row in region["files"]:
        add(row,REGIONAL+"/"+row["path"],True)
    all_rows=sorted(rows.values(),key=lambda row:row["path"])
    total=c.zip_model(all_rows,PREFIX)
    category=Counter()
    for row in all_rows:
        category[row["category"]]+=row["modeledMemberBytes"]
    require(sum(category.values())+total["endBytes"]==total["archiveBytes"],"category accounting")
    return dict(schema="nyc-v15-additive-regional-overlay.v1",
                baseMemberCount=len(base["files"]),candidateMemberCount=len(region["files"]),
                exactPathMatches=matches,addedMembers=additions,memberCount=len(all_rows),
                logicalBytes=sum(row["logicalBytes"] for row in all_rows),
                modeledZIP=total,modeledMarginBytes=c.TARGET-total["archiveBytes"],
                modeledBelowTarget=total["archiveBytes"]<c.TARGET,
                categoryArchiveBytes=dict(sorted(category.items())),
                baseMembersRemoved=0,candidateInstalled=False,
                dependencyClosureAccepted=False,actualIPA=False,releaseAccepted=False)

def verify_staged_region(census,receipt):
    require(receipt["schema"]=="nyc-v15-regional-compact-candidate.v1" and
            receipt["status"]=="visual-candidate-not-active" and
            receipt["runtimeQualifiedCells"]==[] and
            receipt["actualIPA"] is False and receipt["releaseAccepted"] is False,
            "region receipt scope")
    rows=[dict(path=row["path"],bytes=row["logicalBytes"],sha256=row["sha256"])
          for row in census["files"]]
    require(rows==receipt["members"] and len(rows)==receipt["memberCount"] and
            sum(row["bytes"] for row in rows)==receipt["candidateBytes"],
            "regional candidate inventory mismatch")
    require(pin(rows)==receipt["inventorySHA256"],"regional inventory identity")

def inspect(app,source,dsym=None,region=None,region_receipt=None):
    base=c.census(app,prefix=PREFIX)
    provenance=p.inspect(app,source,dsym=dsym)
    checked_scope(provenance,source)
    combined=j.join(base,provenance,pin(base),pin(provenance),source)
    result=dict(schema=SCHEMA,sourceCommit=source,base=combined,
                bundlePlatform=provenance["bundle"]["platform"],
                sourceBinding=provenance["sourceBinding"],
                externalDSYM=provenance["externalDSYM"],
                baseIsCompleteRelease=False,actualIPA=False,releaseAccepted=False)
    receipts={"base-size":base,"base-provenance":provenance,"base-joined":combined}
    if region is not None:
        require(region_receipt is not None,"regional inventory receipt required")
        regional=c.census(region,prefix=PREFIX+REGIONAL+"/")
        verify_staged_region(regional,region_receipt)
        result["overlay"]=overlay_model(base,regional)
        receipts["regional-size"]=regional
    return result,receipts

def main():
    a=argparse.ArgumentParser(description=__doc__)
    a.add_argument("app",type=Path)
    a.add_argument("--source-commit",required=True)
    a.add_argument("--dsym",type=Path)
    a.add_argument("--region",type=Path)
    a.add_argument("--region-receipt",type=Path)
    a.add_argument("--output-dir",required=True,type=Path)
    args=a.parse_args()
    require((args.region is None)==(args.region_receipt is None),"paired region arguments")
    output=args.output_dir.resolve()
    for root in (args.app,args.region):
        require(root is None or not output.is_relative_to(root.resolve()),"external output only")
    require(not output.exists(),"evidence directory already exists")
    region_receipt=p.read_json(args.region_receipt) if args.region_receipt else None
    result,receipts=inspect(args.app,args.source_commit,args.dsym,args.region,region_receipt)
    output.mkdir(parents=True)
    for name,value in {**receipts,"summary":result}.items():
        with (output/(name+".json")).open("x",encoding="utf-8") as stream:
            json.dump(value,stream,sort_keys=True,ensure_ascii=False,indent=2)
            stream.write("\n")
    print(json.dumps(result,sort_keys=True))

if __name__=="__main__":
    main()
