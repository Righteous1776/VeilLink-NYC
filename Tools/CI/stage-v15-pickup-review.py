#!/usr/bin/env python3
"""Stage the full-resolution derived pickup for isolated renderer review.

Neither the derived candidate nor a successful budget calculation grants
road family 5 runtime admission. No source texture is resampled or rewritten.
"""
import argparse
import hashlib
import importlib.util
import json
import sys
import tempfile
from pathlib import Path

GRAFT_RUN=49116991649
GPU_RUN=49115942310
BODY="304caa308fcedf3650eb9786ebf9274ff86e3f2333f102a3322c7c12a7076a9c"
DONOR="0a6ae1eb931161d7310bfaebaa1bab22948d28a3cdcdbb162e9917946440b837"
RECIPE="pickup-gt-wheel-graft-boundary-v2"
CAP=32*1024*1024

def require(ok,reason):
    if not ok:raise ValueError(reason)

def sha(data):return hashlib.sha256(data).hexdigest()

def encoded(obj):
    return (json.dumps(obj,sort_keys=True,separators=(",",":"),allow_nan=False)+"\n").encode()

def valid_sha(value):
    return isinstance(value,str) and len(value)==64 and all(c in "0123456789abcdef" for c in value)

def read(path,cap,expected=None,extent=None):
    require(path.is_file() and not path.is_symlink(),"regular input "+str(path))
    size=path.stat().st_size
    require(0<size<=cap and (extent is None or size==extent),"extent "+str(path))
    data=path.read_bytes()
    require(len(data)==size and (expected is None or valid_sha(expected) and sha(data)==expected),"digest "+str(path))
    return data

def emit(root,name,data):
    path=root/name
    require(not path.exists(),"duplicate output "+name)
    path.parent.mkdir(parents=True,exist_ok=True)
    path.write_bytes(data)
    return {"path":name,"bytes":len(data),"sha256":sha(data)}

def stage(graft,gpu,output, rebuilt=None, run=None):
    require(not output.exists(),"fresh output")
    report_raw=read(graft/"PICKUP_WHEEL_GRAFT.json",1024*1024)
    report=json.loads(report_raw)
    require(report["schema"]==1 and report["recipe"]==RECIPE and report["boundaryClipping"] is True
            and report["runtimeAdmitted"] is False and report["manualVisualReviewRequired"] is True,
            "review recipe")
    require(report["bodySourceSHA256"]==BODY and report["donorSourceSHA256"]==DONOR,"source provenance")
    require(report["candidateTriangles"]==18175 and report["sourceTriangleCount"]==19618
            and len(report["wheels"])==4,"pinned triangle census")
    raw=read(graft/"lod0.json",1024*1024,report["indexSHA256"])
    geometry=read(graft/"lod0.meshbin",8*1024*1024,report["geometrySHA256"])
    index=json.loads(raw)
    require(index["source"]=="futuristic-electric-pickup/derived-wheel-graft/lod0.glb"
            and valid_sha(index["sourceSHA256"]) and index["sourceSHA256"] not in (BODY,DONOR)
            and index["triangles"]==18175 and index["geometry"]["bytes"]==len(geometry)
            and index["geometry"]["sha256"]==sha(geometry),"derived index identity")
    source_manifest=json.loads(read(gpu/"GPU_TEXTURE_MANIFEST.json",1024*1024))
    require(source_manifest["schema"]=="nyc-gpu-textures.v1"
            and source_manifest["status"]=="offline_transcoded_not_device_uploaded","texture ABI")
    catalogue={row["sourceSHA256"]:row for row in source_manifest["textures"]}
    require(len(catalogue)==len(source_manifest["textures"]),"unique textures")
    needed=sorted(set(i["sha256"] for i in index["images"]))
    require(0<len(needed)<=32 and all(valid_sha(x) and x in catalogue for x in needed),"complete image set")
    output.parent.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=output.parent) as tmp:
        dest=Path(tmp)/"pack";dest.mkdir()
        files=[emit(dest,"lod0.json",raw),emit(dest,"lod0.meshbin",geometry),
               emit(dest,"PICKUP_WHEEL_GRAFT.json",report_raw)]
        entries=[]
        for key in needed:
            row=catalogue[key]
            require(row["path"]==key+".gpu","immutable GPU path")
            data=read(gpu/row["path"],CAP,row["sha256"],row["bytes"])
            files.append(emit(dest,"GPU/"+row["path"],data))
            entries.append(row)
        manifest={"schema":source_manifest["schema"],"status":source_manifest["status"],"textures":entries}
        files.append(emit(dest,"GPU_TEXTURE_MANIFEST.json",encoded(manifest)))
        total=sum(x["bytes"] for x in files)
        require(total<=CAP,"review pack disk cap")
        receipt={"schema":1,"graftRun":GRAFT_RUN,"gpuRun":GPU_RUN,"recipe":RECIPE,
                 "bodySourceSHA256":BODY,"donorSourceSHA256":DONOR,"derivedSourceSHA256":index["sourceSHA256"],
                 "triangles":index["triangles"],"runtimeAdmitted":False,"fullTextureMips":True,
                 "files":files,"payloadBytes":total}
        require(total==18018897 and len(files)==10 and len(entries)==6,
                "exact intact review payload; changes require explicit review")
        if rebuilt is not None:
            receipt.update(rebuilt, schema=2, graftRun=run, gpuRun=run)
        emit(dest,"PICKUP_REVIEW_PACK.json",encoded(receipt))
        dest.rename(output)
    print("V15_PICKUP_REVIEW_PACK",json.dumps({"files":len(files),"payloadBytes":total,
          "textureCount":len(entries),"dimensions":[[e["width"],e["height"],len(e["mips"])] for e in entries],
          "runtimeAdmitted":False},sort_keys=True),flush=True)

if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("graft",type=Path)
    parser.add_argument("gpu",type=Path)
    parser.add_argument("output",type=Path)
    parser.add_argument("--producer-commit")
    parser.add_argument("--run-id",type=int)
    parser.add_argument("--road-pack",type=Path)
    args=parser.parse_args()
    rebuilt=None
    if any(x is not None for x in (args.producer_commit,args.run_id,args.road_pack)):
        require(all(x is not None for x in (args.producer_commit,args.run_id,args.road_pack)),
                "complete rebuilt producer identity required")
        spec=importlib.util.spec_from_file_location("pickup_provenance",
             Path(__file__).with_name("v15-pickup-rebuild-provenance.py"))
        provenance=importlib.util.module_from_spec(spec)
        spec.loader.exec_module(provenance)
        rebuilt=provenance.build_receipt(Path(__file__).resolve().parents[2],
            args.producer_commit,args.run_id,args.road_pack)
    stage(args.graft,args.gpu,args.output,rebuilt,args.run_id)
