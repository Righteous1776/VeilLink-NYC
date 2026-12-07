#!/usr/bin/env python3
"""Independent validation of exact converted geometry, materials and payload inventory."""
import json,hashlib,sys,struct,math,zlib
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
# GPU payloads alone may use the existing lossless world block ABI.
# Validate decoded bytes against the unchanged source-transcode manifest;
# reject malformed headers, trailing bytes, bombs and wrong logical hashes.
def gpu_file(folder,row):
    name=row["path"];check(Path(name).name==name and name not in (".",".."),"GPU path")
    p=folder/name;check(p.is_file() and not p.is_symlink(),"GPU file")
    n=row["bytes"];size=p.stat().st_size
    check(0<size<=n<=32*1024*1024,"GPU stored extent")
    if size==n:
        return file(folder,row)
    block=256*1024;count=(n+block-1)//block
    h=hashlib.sha256()
    with p.open("rb") as f:
        check(f.read(24)==struct.pack("<8sQII",b"NYCBLK01",n,block,count),"GPU block header")
        table=f.read(count*16);check(len(table)==count*16,"GPU block table")
        cursor=24+count*16
        for i,(off,stored,plain) in enumerate(struct.iter_unpack("<QII",table)):
            check(off==cursor and plain==min(block,n-i*block) and 0<stored<=plain and cursor+stored<=size,"GPU block extent")
            b=f.read(stored);check(len(b)==stored,"GPU block read")
            if stored==plain:data=b
            else:
                d=zlib.decompressobj(-15);data=d.decompress(b,plain+1)
                check(d.eof and not d.unused_data and not d.unconsumed_tail,"GPU deflate stream")
            check(len(data)==plain,"GPU decoded length")
            h.update(data);cursor+=stored
        check(cursor==size and not f.read(1),"GPU trailing bytes")
    check(h.hexdigest()==row["sha256"],"GPU logical digest")
    return p
expected={(x["id"],x["lod"]):x for x in lock["entries"]}
check(catalog["schema"]==1 and len(catalog["models"])==len(expected),"catalog")
seen=set();wanted={"CATALOG.json"};ktx={}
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
    for t in row["images"]+row["variants"]:
        payload=file(folder,t);wanted.add(rel+"/"+t["path"])
        if t.get("mime")=="image/ktx2":
            data=payload.read_bytes();check(data[:12]==bytes([171,75,84,88,32,50,48,187,13,10,26,10]),"KTX2 header")
            _,_,width,height,depth,layers,faces,levels,scheme=struct.unpack_from("<9I",data,12)
            check(0<width<=4096 and 0<height<=4096 and depth==0 and layers<=1 and faces==1 and 0<levels<=max(width,height).bit_length(),"KTX2 dimensions")
            ktx[t["sha256"]]=(width,height,levels)
    check(x["triangles"]==g["triangles"] and x["geometryBytes"]==g["bytes"] and x["parts"]==len(row["parts"]) and x["images"]==len(row["images"]),"catalog counts")
if (root/"GPU").exists():
    folder=root/"GPU";p=folder/"GPU_TEXTURE_MANIFEST.json"
    manifest=json.loads(p.read_text());wanted.add("GPU/"+p.name)
    check(manifest["schema"]=="nyc-gpu-textures.v1" and manifest["status"]=="offline_transcoded_not_device_uploaded","GPU manifest")
    sources=set();total=0
    for t in manifest["textures"]:
        source=t["sourceSHA256"];check(source in ktx and source not in sources and t["path"]==source+".gpu","GPU source")
        sources.add(source);width,height,levels=ktx[source]
        check(t["format"]=="etc2rgba8" and t["transfer"] in ("sRGB","linear") and (t["width"],t["height"],len(t["mips"]))==(width,height,levels),"GPU extent")
        offset=0
        for i,m in enumerate(t["mips"]):
            w=max(1,width>>i);h=max(1,height>>i);row=((w+3)//4)*16;n=row*((h+3)//4)
            check(m==dict(level=i,width=w,height=h,offset=offset,bytes=n,bytesPerRow=row),"GPU mip extent")
            offset+=n
        check(offset==t["bytes"],"GPU byte count");gpu_file(folder,t);wanted.add("GPU/"+t["path"]);total+=offset
    check(sources==set(ktx) and len(sources)==93 and total<=128*1024*1024,"GPU coverage")
    print("V14_ENVIRONMENT_GPU_VERIFY PASS",len(sources),total)
elif "--require-gpu" in sys.argv:raise ValueError("missing GPU blocks")
actual={p.relative_to(root).as_posix() for p in root.rglob("*") if p.is_file()}
check(seen==set(expected) and actual==wanted,"inventory")
print("V14_ENVIRONMENT_VERIFY PASS",len(seen),len(actual),sum((root/p).stat().st_size for p in actual))
