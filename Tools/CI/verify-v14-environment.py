#!/usr/bin/env python3
"""Independent validation of exact converted geometry, materials and payload inventory."""
import json,hashlib,sys,struct,math
from pathlib import Path
root=Path(sys.argv[1]);lock=json.loads(Path(__file__).with_name("v14-environment-lock.json").read_text())
catalog=json.loads((root/"CATALOG.json").read_text())
def check(ok,msg):
    if not ok:raise ValueError(msg)
def digest(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def file(folder,row):
    name=row["path"];check(Path(name).name==name and name not in (".",".."),name)
    p=folder/name;check(p.is_file() and not p.is_symlink() and p.stat().st_size==row["bytes"] and digest(p)==row["sha256"],name)
    return p
expected={(x["id"],x["lod"]):x for x in lock["entries"]}
check(catalog["schema"]==1 and len(catalog["models"])==len(expected),"catalog")
seen=set();wanted={"CATALOG.json"}
for x in catalog["models"]:
    key=(x["id"],x["lod"]);check(key in expected and key not in seen,"model key");seen.add(key)
    pinned=expected[key];rel=key[0]+"/lod"+str(key[1]);check(x["key"]==rel,"path")
    folder=root/rel;p=folder/"MODEL.json";check(digest(p)==x["manifestSHA256"],"manifest digest");wanted.add(rel+"/MODEL.json")
    row=json.loads(p.read_text());g=row["geometry"];check(row["id"]==key[0] and row["lod"]==key[1] and row["license"]==pinned["license"] and row["sourceSHA256"]==next(f["sha256"] for f in pinned["files"] if f["path"]==pinned["model"]),"source identity")
    check(g["stride"]==32 and g["vertices"]>0 and g["vertices"]%3==0 and g["triangles"]==g["vertices"]//3 and g["bytes"]==g["vertices"]*32,"geometry ABI")
    data=file(folder,g).read_bytes();wanted.add(rel+"/"+g["path"])
    for v in struct.iter_unpack("<8f",data):check(all(math.isfinite(n) for n in v),"finite vertex")
    cursor=0
    for part in row["parts"]:
        check(part["firstVertex"]==cursor and part["vertexCount"]>0 and part["vertexCount"]%3==0,"primitive coverage")
        cursor+=part["vertexCount"];m=part["material"];check(m is None or 0<=m<len(row["materials"]),"material")
    check(cursor==g["vertices"],"primitive sum")
    for t in row["images"]+row["variants"]:file(folder,t);wanted.add(rel+"/"+t["path"])
    check(x["triangles"]==g["triangles"] and x["geometryBytes"]==g["bytes"] and x["parts"]==len(row["parts"]) and x["images"]==len(row["images"]),"catalog counts")
actual={p.relative_to(root).as_posix() for p in root.rglob("*") if p.is_file()}
check(seen==set(expected) and actual==wanted,"inventory")
print("V14_ENVIRONMENT_VERIFY PASS",len(seen),len(actual),sum((root/p).stat().st_size for p in actual))
