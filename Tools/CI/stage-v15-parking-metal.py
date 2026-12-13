#!/usr/bin/env python3
"""Stage original LOD0 parking display meshes and existing GPU texture blocks.
No runtime authority, world locations or new model/texture conversions."""
import argparse
import hashlib
import json
import os
import tempfile
from pathlib import Path
from importlib.machinery import SourceFileLoader
from importlib.util import spec_from_loader, module_from_spec

HERE = Path(__file__).resolve().parent
loader = SourceFileLoader("aerospace_source", str(HERE / "stage-v15-aerospace.py"))
spec = spec_from_loader(loader.name, loader)
source_api = module_from_spec(spec)
loader.exec_module(source_api)

FAMILIES = ("baggage-tractor", "narrowbody-airliner", "scifi-freighter", "scifi-shuttle")
ENVELOPE_SHA = "fc912cf8037326163e785987f63d4bc76e632cf00957c5b48a16e26bbf256528"
CAP = 96 * 1024 * 1024


def require(ok, message):
    if not ok:
        raise ValueError(message)


def digest(raw):
    return hashlib.sha256(raw).hexdigest()


def encoded(value):
    return (json.dumps(value, sort_keys=True, indent=2, allow_nan=False) + "\n").encode()


def stage(aviation, space, envelope_file, output):
    require(not output.exists(), "fresh output")
    raw_envelopes = envelope_file.read_bytes()
    require(len(raw_envelopes) <= 128 * 1024 and digest(raw_envelopes) == ENVELOPE_SHA,
            "independently pinned envelope")
    packet = json.loads(raw_envelopes)
    require(packet["schema"] == "nyc-v15-parking-asset-envelope.v1" and
            packet["canQualifyParking"] is False, "candidate envelope")
    envelopes = {x["id"]: x for x in packet["assets"]}
    require(len(packet["assets"]) == 4 and set(envelopes) == set(FAMILIES), "asset membership")
    receipts = {profile: source_api.verify(root, profile) for profile, root in
                (("aviation", aviation), ("space", space))}
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=output.parent) as temp:
        dest = Path(temp) / "payload"
        dest.mkdir()
        files = {}
        rows = []

        def put(path, raw):
            require(len(raw)>0 and sum(v["bytes"] for v in files.values())+len(raw)<=CAP,
                    "pack byte budget")
            return source_api.put(dest,path,raw,files)

        put("asset-envelopes.json", raw_envelopes)
        for family in FAMILIES:
            profile = "aviation" if family in FAMILIES[:2] else "space"
            root = aviation if profile == "aviation" else space
            receipt = receipts[profile]
            row = next(x for x in receipt["rows"] if x["id"] == family and x["lod"] == 0)
            envelope = envelopes[family]
            require(row["sourceSHA256"] == envelope["sourceSHA256"] and
                    row["index"]["sha256"] == envelope["indexSHA256"] and
                    row["geometry"]["sha256"] == envelope["geometrySHA256"] and
                    row["triangles"] == envelope["triangles"], "asset binding")
            index = source_api.read(root,row["index"]["path"],row["index"]["sha256"],row["index"]["bytes"])
            geometry = source_api.read(root,row["geometry"]["path"],row["geometry"]["sha256"],row["geometry"]["bytes"])
            catalogue = source_api.json_at(root,"GPU/GPU_TEXTURE_MANIFEST.json")
            gpu = {x["sourceSHA256"]:x for x in catalogue["textures"]}
            entries=[]
            for image in row["images"]:
                require("gpu" in image, "missing GPU binding; no substitute")
                ref=image["gpu"]
                texture=gpu[image["source"]["sha256"]]
                require(ref["sha256"] == texture["sha256"], "texture identity")
                raw=source_api.read(root,ref["path"],ref["sha256"],ref["bytes"])
                if ref["path"] not in files:
                    put(ref["path"],raw)
                else:
                    require(files[ref["path"]]["sha256"]==digest(raw),"shared GPU digest")
                entries.append(texture)
            require(len({x["sourceSHA256"] for x in entries})==len(entries),"duplicate source image")
            manifest={"schema":catalogue["schema"],"status":catalogue["status"],
                      "textures":sorted(entries,key=lambda x:x["sourceSHA256"])}
            rows.append({"id":family,"lod":0,"sourceSHA256":row["sourceSHA256"],
                         "triangles":row["triangles"],
                         "index":put(family+"/lod0.json",index),
                         "geometry":put(family+"/lod0.meshbin",geometry),
                         "textureManifest":put(family+"/GPU_TEXTURE_MANIFEST.json",encoded(manifest))})
        receipt={"schema":1,"status":"asset-candidate-not-world-authority",
                 "sourceCommit":"855a6482d0bf11d9e63a6c9481b1e281d53dd9d2",
                 "convertedRun":48213389101,"envelopeSHA256":ENVELOPE_SHA,
                 "rows":rows,"inventory":[files[k] for k in sorted(files)],
                 "payloadBytes":sum(x["bytes"] for x in files.values())}
        (dest/"PARKING_METAL.json").write_bytes(encoded(receipt))
        os.rename(dest,output)
    print("V15_PARKING_METAL_STAGE PASS",len(rows),sum(x["triangles"] for x in rows),
          receipt["payloadBytes"],digest((output/"PARKING_METAL.json").read_bytes()))


if __name__=="__main__":
    p=argparse.ArgumentParser()
    for name in ("aviation","space","envelope","output"):
        p.add_argument(name,type=Path)
    args=p.parse_args()
    stage(args.aviation,args.space,args.envelope,args.output)
