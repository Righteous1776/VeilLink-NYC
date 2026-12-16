#!/usr/bin/env python3
"""Read-only app inventory, exact embedded region verification and overlay model.

This reuses the existing app provenance and ZIP census contracts. No
files in the application or candidate are written, removed or signed.
The overlay models additive resource cost; exact embedded membership does
not imply default runtime activation, complete release dependencies or IPA.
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
PREDICTIVE_PATHS={s:"RoadVisual/"+s+"/pages.bin" for s in ("nw","ne","sw","se")}
PREDICTIVE_PATHS["terrain"]="Terrain/mesh.bin"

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

def describe_region(receipt,require_predictive_v2=False,artifact_source=None):
    """Label the measured transport explicitly; do not infer generation
    from archive size or silently downgrade a required predictive candidate.
    Actual staged bytes are authenticated separately by verify_staged_region.
    """
    measures=receipt.get("predictiveTransportMeasurements")
    if require_predictive_v2 or measures is not None:
        require(isinstance(measures,dict) and set(measures)==set(PREDICTIVE_PATHS),
                "exact five predictive transports required")
        require(receipt.get("defaultActivation") is False and
                receipt.get("dependencyClosureAccepted") is False and
                receipt.get("nativeDecoderQualified") is False,
                "predictive candidate receipt scope")
        require(p.digest(receipt.get("baselineInventorySHA256")),
                "predictive baseline identity required")
        changed=receipt.get("changedTransportMembers")
        require(isinstance(changed,list) and sorted(changed)==sorted(PREDICTIVE_PATHS.values()),
                "exact five V2 replacement members required")
        members={row["path"]:row for row in receipt["members"]}
        saved=0
        for sector,path in PREDICTIVE_PATHS.items():
            m=measures[sector]
            require(isinstance(m,dict) and m.get("version")==2 and path in members,
                    "predictive V2 transport required: "+sector)
            counts=[m.get(k) for k in ("previousStoredBytes","storedBytes",
                        "previousZIPPayloadBytes","newZIPPayloadBytes","archiveSavingsBytes")]
            require(all(type(n) is int and n>0 for n in counts),
                    "invalid predictive size measurement")
            before,after,old_zip,new_zip,savings=counts
            require(before>after==members[path]["bytes"] and old_zip-new_zip==savings and
                    p.digest(m.get("logicalSHA256")),"predictive member receipt mismatch: "+sector)
            saved+=savings
        generation="NYCRPG02"
    else:
        generation="legacy-or-unspecified"
        saved=None
    return dict(transportGeneration=generation,receiptSHA256=pin(receipt),
                inventorySHA256=receipt["inventorySHA256"],
                producerArchiveSavingsBytes=saved,artifactSource=artifact_source,
                candidateInstalled=False,dependencyClosureAccepted=False)

def verify_installed_region(app,base,regional,require_predictive_v2=False):
    """Verify the actual Xcode-built bundle's candidate subtree.

    Compare the complete normalized member set and exact identities from
    the original staged inventory; reject missing, additional or changed
    members. The existing complete app census also includes the embedded
    bytes in the ZIP model, so never add the candidate twice.
    """
    prefix=REGIONAL+"/"
    actual=[dict(path=r["path"][len(prefix):],bytes=r["logicalBytes"],sha256=r["sha256"])
            for r in base["files"] if r["path"].startswith(prefix)]
    expected=[dict(path=r["path"],bytes=r["logicalBytes"],sha256=r["sha256"])
              for r in regional["files"]]
    require(actual==expected,"embedded regional subtree differs from staged inventory")
    require(actual,"embedded regional subtree is empty")
    if require_predictive_v2:
        for path in PREDICTIVE_PATHS.values():
            with (Path(app)/REGIONAL/path).open("rb") as stream:
                require(stream.read(8)==b"NYCRPG02","embedded predictive magic mismatch: "+path)
    return dict(schema="nyc-v15-embedded-regional-membership.v1",
                root=REGIONAL,memberCount=len(actual),
                logicalBytes=sum(r["bytes"] for r in actual),
                inventorySHA256=pin(actual),exactSourceMembership=True,
                candidateInstalled=True,bundledInSimulatorApp=True,
                defaultActivation=False,dependencyClosureAccepted=False,
                actualIPA=False,releaseAccepted=False)

def inspect(app,source,dsym=None,region=None,region_receipt=None,
            require_predictive_v2=False,artifact_source=None,require_installed_region=False):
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
        result["regionEvidence"]=describe_region(region_receipt,require_predictive_v2,artifact_source)
        result["overlay"]=overlay_model(base,regional)
        receipts["regional-size"]=regional
        if require_installed_region:
            require(provenance["bundle"]["platform"]=="iPhoneSimulator",
                    "embedded diagnostic evidence requires simulator app")
            installed=verify_installed_region(app,base,regional,require_predictive_v2)
            require(installed["inventorySHA256"]==region_receipt["inventorySHA256"],
                    "embedded receipt identity")
            overlay=result["overlay"]
            require(overlay["exactPathMatches"]==len(regional["files"]) and
                    overlay["addedMembers"]==0 and overlay["memberCount"]==len(base["files"]) and
                    overlay["modeledZIP"]==base["modeledZIP"],
                    "embedded ZIP model double counted candidate")
            result["installedRegion"]=installed
            result["regionEvidence"]["candidateInstalled"]=True
            overlay["candidateInstalled"]=True
            receipts["embedded-regional-membership"]=installed
    else:
        require(not require_predictive_v2 and artifact_source is None and not require_installed_region,
                "regional candidate required")
    return result,receipts

def main():
    a=argparse.ArgumentParser(description=__doc__)
    a.add_argument("app",type=Path)
    a.add_argument("--source-commit",required=True)
    a.add_argument("--dsym",type=Path)
    a.add_argument("--region",type=Path)
    a.add_argument("--region-receipt",type=Path)
    a.add_argument("--require-predictive-v2",action="store_true")
    a.add_argument("--require-installed-region",action="store_true",
                   help="require exact embedded regional subtree in actual simulator .app")
    a.add_argument("--region-producer-run",type=int)
    a.add_argument("--region-artifact-id",type=int)
    a.add_argument("--region-receipt-artifact-id",type=int)
    a.add_argument("--output-dir",required=True,type=Path)
    args=a.parse_args()
    require((args.region is None)==(args.region_receipt is None),"paired region arguments")
    output=args.output_dir.resolve()
    for root in (args.app,args.region):
        require(root is None or not output.is_relative_to(root.resolve()),"external output only")
    require(not output.exists(),"evidence directory already exists")
    region_receipt=p.read_json(args.region_receipt) if args.region_receipt else None
    source_ids=(args.region_producer_run,args.region_artifact_id,args.region_receipt_artifact_id)
    artifact_source=None
    if any(n is not None for n in source_ids):
        require(all(type(n) is int and n>0 for n in source_ids),"complete artifact source required")
        artifact_source=dict(producerRun=source_ids[0],candidateArtifact=source_ids[1],
                             receiptArtifact=source_ids[2])
    result,receipts=inspect(args.app,args.source_commit,args.dsym,args.region,region_receipt,
                            args.require_predictive_v2,artifact_source,args.require_installed_region)
    output.mkdir(parents=True)
    for name,value in {**receipts,"summary":result}.items():
        with (output/(name+".json")).open("x",encoding="utf-8") as stream:
            json.dump(value,stream,sort_keys=True,ensure_ascii=False,indent=2)
            stream.write("\n")
    print(json.dumps(result,sort_keys=True))

if __name__=="__main__":
    main()
