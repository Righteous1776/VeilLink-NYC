#!/usr/bin/env python3
"""Fail-closed verifier for the isolated pickup review artifact, not admission."""
import argparse
import hashlib
import importlib.util
import json
import re
import sys
from pathlib import Path

ROOT=Path(__file__).resolve().parents[2]
BODY="304caa308fcedf3650eb9786ebf9274ff86e3f2333f102a3322c7c12a7076a9c"
DONOR="0a6ae1eb931161d7310bfaebaa1bab22948d28a3cdcdbb162e9917946440b837"
RECIPE="pickup-gt-wheel-graft-boundary-v2"
FIXED={"lod0.json","lod0.meshbin","PICKUP_WHEEL_GRAFT.json","GPU_TEXTURE_MANIFEST.json"}
CAP=32*1024*1024

def check(ok,label):
    if not ok:raise ValueError(label)

def digest(data):return hashlib.sha256(data).hexdigest()

def hexsha(value):return isinstance(value,str) and re.fullmatch(r"[0-9a-f]{64}",value) is not None

def regular(root,name,limit):
    check(isinstance(name,str) and (name in FIXED or name=="PICKUP_REVIEW_PACK.json" or
          re.fullmatch(r"GPU/[0-9a-f]{64}\.gpu",name) is not None),"file path")
    path=root/name
    check(path.is_file() and not path.is_symlink() and not path.parent.is_symlink(),"regular file "+name)
    size=path.stat().st_size
    check(0<size<=limit,"file bound "+name)
    raw=path.read_bytes()
    check(len(raw)==size,"read extent "+name)
    return raw

def verify_mips(entry):
    w,h=entry["width"],entry["height"]
    check(type(w) is int and type(h) is int and 1<=w<=4096 and 1<=h<=4096,"texture dimensions")
    check(entry["format"] in ("astc4x4","etc2rgba8") and entry["transfer"] in ("sRGB","linear"),"GPU format")
    check(len(entry["mips"])==max(w,h).bit_length(),"complete mip chain")
    offset=0
    for i,mip in enumerate(entry["mips"]):
        a,b=max(1,w>>i),max(1,h>>i)
        row=((a+3)//4)*16;size=row*((b+3)//4)
        check((mip["level"],mip["width"],mip["height"],mip["offset"],mip["bytes"],mip["bytesPerRow"])==
              (i,a,b,offset,size,row),"mip layout")
        offset+=size
    check(offset==entry["bytes"],"texture extent")
    return offset

spec=importlib.util.spec_from_file_location("pickup_provenance",
    Path(__file__).with_name("v15-pickup-rebuild-provenance.py"))
provenance=importlib.util.module_from_spec(spec)
spec.loader.exec_module(provenance)


def pairs(rows):
    result={}
    for key,value in rows:
        check(key not in result,"duplicate JSON key "+key)
        result[key]=value
    return result


def invalid_constant(value):
    raise ValueError("nonfinite JSON constant "+value)


def parse(raw):
    return json.loads(raw,object_pairs_hook=pairs,parse_constant=invalid_constant)


def verify(root,run=None,commit=None,recipe=None,road_receipt_sha=None):
    check(root.is_dir() and not root.is_symlink(),"pickup pack root")
    receipt=parse(regular(root,"PICKUP_REVIEW_PACK.json",128*1024))
    if receipt.get("schema")==2:
        check(all(x is not None for x in (run,commit,recipe,road_receipt_sha)),
              "rebuilt pack requires explicit expected producer identity")
        provenance.validate(receipt,run,commit,recipe,road_receipt_sha)
    else:
        check(all(x is None for x in (run,commit,recipe,road_receipt_sha)) and
              receipt["schema"]==1 and receipt["graftRun"]==49116991649 and
              receipt["gpuRun"]==49115942310,"historical receipt provenance")
    check(receipt["recipe"]==RECIPE and receipt["triangles"]==18175 and
          receipt["runtimeAdmitted"] is False and receipt["fullTextureMips"] is True and
          receipt["payloadBytes"]==18018897,"pinned receipt")
    check(receipt["bodySourceSHA256"]==BODY and receipt["donorSourceSHA256"]==DONOR and
          hexsha(receipt["derivedSourceSHA256"]) and receipt["derivedSourceSHA256"] not in (BODY,DONOR),"source pins")
    entries=receipt["files"]
    check(len(entries)==10 and len({x["path"] for x in entries})==10,"receipt membership")
    check(sum(x["bytes"] for x in entries)==receipt["payloadBytes"],"payload total")
    raw={}
    for f in entries:
        check(type(f["bytes"]) is int and 0<f["bytes"]<=CAP and hexsha(f["sha256"]),"file receipt")
        data=regular(root,f["path"],CAP)
        check(len(data)==f["bytes"] and digest(data)==f["sha256"],"file identity "+f["path"])
        raw[f["path"]]=data
    check(FIXED.issubset(raw),"fixed file membership")
    manifest=parse(raw["GPU_TEXTURE_MANIFEST.json"])
    check(manifest["schema"]=="nyc-gpu-textures.v1" and manifest["status"]=="offline_transcoded_not_device_uploaded","GPU ABI")
    textures=manifest["textures"]
    check(len(textures)==6 and len({x["sourceSHA256"] for x in textures})==6,"texture census")
    expected=set(FIXED)
    for tex in textures:
        key=tex["sourceSHA256"]
        check(hexsha(key) and hexsha(tex["sha256"]) and tex["path"]==key+".gpu","texture identity")
        name="GPU/"+tex["path"]
        check(name in raw and digest(raw[name])==tex["sha256"] and len(raw[name])==verify_mips(tex),"GPU payload")
        expected.add(name)
    check(set(raw)==expected,"exact texture membership")
    actual=set();directories=set()
    for path in root.rglob("*"):
        check(not path.is_symlink(),"unexpected link")
        if path.is_file():actual.add(path.relative_to(root).as_posix())
        elif path.is_dir():directories.add(path.relative_to(root).as_posix())
        else:raise ValueError("unexpected special file")
    check(actual==expected|{"PICKUP_REVIEW_PACK.json"} and directories=={"GPU"},"exact directory membership")
    index=parse(raw["lod0.json"]);graft=parse(raw["PICKUP_WHEEL_GRAFT.json"])
    check(index["source"]=="futuristic-electric-pickup/derived-wheel-graft/lod0.glb" and
          index["sourceSHA256"]==receipt["derivedSourceSHA256"] and index["triangles"]==18175 and
          index["geometry"]["path"]=="lod0.meshbin" and index["geometry"]["bytes"]==len(raw["lod0.meshbin"]) and
          index["geometry"]["sha256"]==digest(raw["lod0.meshbin"]),"geometry provenance")
    check({i["sha256"] for i in index["images"]}=={t["sourceSHA256"] for t in textures},"index texture membership")
    check(graft["recipe"]==RECIPE and graft["bodySourceSHA256"]==BODY and graft["donorSourceSHA256"]==DONOR and
          graft["runtimeAdmitted"] is False and graft["manualVisualReviewRequired"] is True and
          graft["boundaryClipping"] is True and graft["candidateTriangles"]==18175 and
          graft["indexSHA256"]==digest(raw["lod0.json"]) and graft["geometrySHA256"]==digest(raw["lod0.meshbin"]),
          "graft receipt parity")
    print("V15_PICKUP_BUNDLE_PREFLIGHT PASS",len(actual),"files",receipt["payloadBytes"],"payload bytes; no admission")

def workflow_contract(root=ROOT):
    wf=(root/".github/workflows/v15-pickup-pixels.yml").read_text()
    test=(root/"Tests/Native/UITests/V15PickupPixelUITests.swift").read_text()
    app=(root/"Apps/NYC-iOS/VeilLinkNYCApp.swift").read_text()
    screen=(root/"Apps/NYC-iOS/NativeV8/NYCV15PickupPixelTest.swift").read_text()
    runner=(root/"Tools/CI/run-v15-pickup-pixels.sh").read_text()
    producer=(root/".github/workflows/v15-road-asset-binding.yml").read_text()
    integrated=(root/".github/workflows/v15-protection-readiness.yml").read_text()
    staging=(root/"Tools/CI/v15-pickup-simulator-inputs.py").read_text()
    check("verify-v15-parking-bundle.py" not in wf+runner and "V15ParkingMetal" not in wf+runner,
          "foreign package validator")
    check("actions/download-artifact" not in wf and "run-id: 49208782548" not in wf and
          "run-id: 48962103468" not in wf,"expired artifact routing")
    for kind in ("road","pickup"):
        for key in ("artifact-id","artifact-digest"):
            check(f"inputs.{kind}-{key}" in wf and f"{kind}-{key}:" in integrated,
                  "same-run producer outputs")
    check("needs: road-producer" in integrated and "outputs.pickup-required == 'true'" in integrated and
          "build-v15-pickup-review.sh" in producer and "NYC-V15-Pickup-Intact-Review-Rebuilt" in producer and
          "v15-pickup-simulator-inputs.py stage" in runner and "v15-pickup-simulator-inputs.py finalize" in runner and
          "road.stage(" in staging and "road.finalize(" in staging and
          "V15RoadRuntimePack.open" in screen and "coexist=20295432 fleet=4" in test,
          "same-workflow preflight and qualified road renderer coexistence contract")
    selector=re.findall(r"-only-testing:NYCV10UITests/([^\s]+)",runner)
    check(selector==["V15PickupPixelUITests/testIntactPickupPixels"] and
          "class V15PickupPixelUITests" in test and "func testIntactPickupPixels()" in test,"XCTest selector")
    check("--nyc-v15-pickup-pixel-test" in test and "--nyc-v15-pickup-pixel-test" in screen and
          "#if targetEnvironment(simulator)" in screen and "V15PickupPixelRegression.enabled" in app and
          "NativeWorld/V15PickupReview" in screen,"diagnostic entry")
    check("nyc.pickup.pixelTest" in test and "nyc.pickup.pixelTest" in screen,"UI result identity")
    print("V15_PICKUP_WORKFLOW_CONTRACT PASS artifact / preflight / selector / simulator entry")

if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root",nargs="?",type=Path)
    parser.add_argument("--workflow",action="store_true")
    parser.add_argument("--run-id",type=int)
    parser.add_argument("--producer-commit")
    parser.add_argument("--road-pack",type=Path)
    args=parser.parse_args()
    if args.workflow:
        check(args.root is None,"workflow check is separate")
        workflow_contract()
    else:
        check(args.root is not None,"pack root required")
        if any(x is not None for x in (args.run_id,args.producer_commit,args.road_pack)):
            check(all(x is not None for x in (args.run_id,args.producer_commit,args.road_pack)),
                  "complete rebuilt producer identity required")
            identity=provenance.build_receipt(ROOT,args.producer_commit,args.run_id,args.road_pack)
            verify(args.root,args.run_id,args.producer_commit,identity["recipeSHA256"],identity["roadReceiptSHA256"])
        else:
            verify(args.root)
