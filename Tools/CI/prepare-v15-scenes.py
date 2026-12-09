#!/usr/bin/env python3
"""Reuse the pinned scene intake. Preserve rigged GLBs, never flatten their skeletons."""
import hashlib
import json
import stat
import struct
import sys
import tempfile
import zipfile
from pathlib import Path, PurePosixPath

LOCK = Path(__file__).with_name("v15-scenes-lock.json")
MAX_ARCHIVE = 32 * 1024 * 1024
MAX_TOTAL = 64 * 1024 * 1024

def require(value, message):
    if not value:
        raise ValueError(message)

def digest(data):
    return hashlib.sha256(data).hexdigest()

def glb(raw, evidence):
    require(len(raw) >= 28 and struct.unpack_from("<4sII", raw) == (b"glTF", 2, len(raw)), "GLB header")
    size, kind = struct.unpack_from("<I4s", raw, 12)
    require(kind == b"JSON" and 0 < size <= 4 * 1024 * 1024 and 28 + size <= len(raw), "GLB JSON extent")
    doc = json.loads(raw[20:20+size])
    binary, kind = struct.unpack_from("<I4s", raw, 20+size)
    require(kind == b"BIN\x00" and 28+size+binary == len(raw), "GLB BIN extent")
    require(all("uri" not in item for item in doc.get("buffers", [])), "external buffer")
    require(all("uri" not in item and "bufferView" in item for item in doc.get("images", [])), "external image")
    for key, actual in (("meshCount",len(doc.get("meshes",[]))),
                        ("materialCount",len(doc.get("materials",[]))),
                        ("embeddedImageCount",len(doc.get("images",[]))),
                        ("skins",len(doc.get("skins",[]))),
                        ("animationCount",len(doc.get("animations",[])))):
        require(actual == evidence[key], "metadata mismatch " + key)
    require(sorted(doc.get("extensionsRequired",[])) == sorted(evidence["requiredExtensions"]), "extension mismatch")
    require(sorted(x.get("name","") for x in doc.get("animations",[])) == sorted(evidence["animations"]), "animation names")
    names={x.get("name","") for x in doc.get("nodes",[])}
    require(set(evidence["namedParts"]) <= names, "named part missing")
    return doc

def extract(staging, output, mode):
    lock=json.loads(LOCK.read_text())
    require(lock["schema"]==1 and len(lock["archives"])==4, "lock schema")
    require(mode in ("all","audio","walker"), "mode")
    require(not output.exists(), "new output required")
    output.parent.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=output.parent) as tmp:
        root=Path(tmp)/"out"
        root.mkdir()
        static={}
        records=[]
        total=0
        for archive in lock["archives"]:
            if mode=="audio" and not archive["file"].endswith("_AUDIO.zip"):
                continue
            if mode=="walker" and not archive["file"].endswith("_CITY_LIFE.zip"):
                continue
            src=staging/archive["file"]
            require(src.is_file() and not src.is_symlink(), "source archive")
            require(src.stat().st_size==archive["bytes"]<=MAX_ARCHIVE, "archive size")
            require(digest(src.read_bytes())==archive["sha256"], "archive SHA")
            with zipfile.ZipFile(src) as z:
                entries=z.infolist()
                require(len(entries)<=256, "archive entry limit")
                names=set()
                for item in entries:
                    p=PurePosixPath(item.filename)
                    require(not p.is_absolute() and ".." not in p.parts and "\\" not in item.filename, "unsafe path")
                    require(item.filename not in names and not stat.S_ISLNK(item.external_attr>>16), "duplicate/symlink")
                    names.add(item.filename)
                for asset in archive["assets"]:
                    name=asset["path"]
                    if mode=="walker" and not name.startswith("casual-walker/"):
                        continue
                    require(asset["license"]=="CC0-1.0","license")
                    matches=[x for x in entries if not x.is_dir() and (x.filename==name or x.filename.endswith("/"+name))]
                    require(len(matches)==1,"exact member "+name)
                    item=matches[0]
                    require(item.file_size==asset["bytes"]<=MAX_ARCHIVE, "member size")
                    total+=item.file_size
                    require(total<=MAX_TOTAL, "total cap")
                    raw=z.read(item)
                    require(digest(raw)==asset["sha256"], "member SHA "+name)
                    if name.endswith(".glb"):
                        doc=glb(raw,asset)
                        model=PurePosixPath(name).parts[0]
                        require(name==f"{model}/lod{asset['lod']}.glb", "LOD identity")
                        if asset["skins"] or asset["animations"]:
                            folder=root/"RiggedSource"
                            classification="rigged-source-preserved"
                        else:
                            folder=root/"StaticSource"
                            classification="static-conversion-input"
                            item=static.setdefault(model,{"id":model,"license":asset["license"],"variants":[]})
                            item["variants"].append(asset)
                    else:
                        require(name=="coffee-shop-at-the-capucins-first-60s.flac" and raw[:4]==b"fLaC", "audio format")
                        folder=root/"Audio"
                        classification="offline-cafe-ambience"
                    dest=folder/name
                    dest.parent.mkdir(parents=True,exist_ok=True)
                    require(not dest.exists(),"duplicate output")
                    dest.write_bytes(raw)
                    records.append({"path":str(dest.relative_to(root)),"sha256":asset["sha256"],"bytes":len(raw),"classification":classification,"license":asset["license"],"sourcePage":asset["sourcePage"]})
        require(len(records)==(42 if mode=="all" else 3 if mode=="walker" else 1), "complete intake")
        if mode=="all":
            require(len(static)==18 and sum(len(a["variants"]) for a in static.values())==38,"static catalogue")
            require(sum(x["classification"]=="rigged-source-preserved" for x in records)==3,"rigged variants")
            (root/"StaticSource"/"SOURCE_LOCK.json").write_text(json.dumps({"schema":1,"archives":[{"assets":list(static.values())}]},indent=2)+"\n")
        (root/"INTAKE.json").write_text(json.dumps({"stagingCommit":lock["stagingCommit"],"records":records},indent=2)+"\n")
        root.rename(output)
    print("V15_SCENES_SOURCE PASS",len(records),"members",total,"bytes",mode)

if __name__=="__main__":
    extract(Path(sys.argv[1]),Path(sys.argv[2]),sys.argv[3] if len(sys.argv)>3 else "all")
