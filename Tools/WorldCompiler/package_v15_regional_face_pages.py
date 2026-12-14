"""Lossless native render pages for the four verified regional road sectors.

Pack only existing source pages. This changes representation, not geometry,
materials, topology, source coverage, or the world activation contract.
"""
import argparse
from collections import Counter
import hashlib
import json
import os
from pathlib import Path
import tempfile

import numpy as np

from v15_face_constant_road_pages import encode,decode,HEADER

SCHEMA="nyc-v15-regional-face-pages.v1"
PINS={
    "nw":"0887a24dd88dec77ad9607b43e2c7853d51dd69b9f5c85bc5f455df30567682d",
    "ne":"ee7eec3c31b730f539c877b6496f1fe55bc7423472eceee78f1408cf35511ce2",
    "sw":"f202768a8d9d369d65a011c2a30e729e66a472ff651d1ff226da85954ce256d0",
    "se":"0c5cc64bcd2771345bde14830e6d2e6488becaae64c7970794742f875ce7a3da",
}
TERRAIN_PIN="b57adcaf4f0280e29428e6ae911870b04a5cfd17df6d23ef6fe4439265cfb93d"
SECTOR_TOTALS={
    "nw":(551,20386691,12534775,14598),
    "ne":(476,18138597,11079755,16049),
    "sw":(551,21366325,13010257,17204),
    "se":(485,18209557,11160014,17170),
}
PAGE_LIMIT=16000
MAX_MANIFEST=16*1024*1024
MAX_PACK_PAGE=32+PAGE_LIMIT*76
MAX_SOURCE_PAGE=PAGE_LIMIT*48
FAMILIES={"road-surface","sidewalk","curb"}


def require(condition,message):
    if not condition:
        raise ValueError(message)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def valid_hash(s):
    return isinstance(s,str) and len(s)==64 and all(c in "0123456789abcdef" for c in s)


def read(path,limit,expected=None,size=None):
    path=Path(path)
    require(path.is_file() and not path.is_symlink(),"missing file "+path.name)
    n=path.stat().st_size
    require(0<n<=limit and (size is None or size==n),"file extent "+path.name)
    data=path.read_bytes()
    require(len(data)==n and (expected is None or sha(data)==expected),"file digest "+path.name)
    return data


def canonical(data):
    return json.dumps(data,sort_keys=True,separators=(",",":"),allow_nan=False).encode()


def owns(sector,x,z):
    return type(x) is int and type(z) is int and -24<=x<24 and -24<=z<24 and \
        (x<0)==(sector[1]=="w") and (z<0)==(sector[0]=="n")


def open_source(root,sector,pin=None,totals=None):
    require(sector in PINS,"sector")
    root=Path(root)
    pin=PINS[sector] if pin is None else pin
    expected=SECTOR_TOTALS[sector] if totals is None else totals
    raw=read(root/"regional-roads.json",MAX_MANIFEST,pin)
    proof=read(root/"verification.json",65536)
    m=json.loads(raw);v=json.loads(proof)
    require(m["schema"]=="nyc-v15-regional-classified-roads.v1" and
            m["status"]=="candidate-not-active" and m["sector"]==sector and
            m["sourceTerrainSHA256"]==TERRAIN_PIN and not m["runtimeQualifiedCells"] and
            m["cellMeters"]==64 and m["coordinateStep"]==8192 and
            v["schema"]=="nyc-v15-regional-road-verification.v1" and
            v["status"]=="classified-candidate-verified" and v["sector"]==sector and
            v["sourceRoadSHA256"]==pin and v["sourceTerrainSHA256"]==TERRAIN_PIN and
            not v["runtimeQualifiedCells"],"source verification")
    admitted,faces,contact,sources=expected
    require(v["totals"]==dict(admitted=admitted,triangles=faces,contact=contact,
                source=sources,review=576-admitted),"source verification totals")
    require(m["admittedCells"]==admitted and m["triangles"]==faces and
            m["selectedSourceFragments"]==sources and m["reviewCells"]==576-admitted,
            "source manifest totals")
    rows={}
    for r in m["cells"]:
        k=(r["x"],r["z"])
        require(owns(sector,*k) and k not in rows,"source membership")
        rows[k]=r
    require(len(rows)==576,"source partition")
    material_data=read(root/"materials.json",8*1024*1024)
    table=json.loads(material_data)
    require(isinstance(table,list) and 0<len(table)<=65536 and
            all(isinstance(t["family"],str) and type(t["legacyRGB"]) is int and
                0<=t["legacyRGB"]<=16777215 for t in table),"source material table")
    return m,rows,material_data,table,sha(proof)


def source_page(root,key,row,cursor,page_index):
    p=row["pages"][page_index]
    n=p["triangles"]
    stem=f"{key[0]}_{key[1]}_p{page_index}"
    require(p["page"]==page_index and p["firstTriangle"]==cursor and p["stem"]==stem and
            type(n) is int and 0<n<=PAGE_LIMIT,"source page identity")
    payload=[]
    for ext,width,field in ((".metal",48,"geometrySHA256"),(".uvn",36,"attributeSHA256"),
                            (".mat",2,"materialSHA256")):
        require(valid_hash(p[field]),"source page hash")
        payload.append(read(root/(stem+ext),MAX_SOURCE_PAGE,p[field],n*width))
    return p,*payload


def original_geometry(g,m,table,key):
    n=len(m)//2
    ids=np.frombuffer(m,dtype="<u2")
    require((ids<len(table)).all(),"material index")
    families=np.array([t["family"] for t in table])
    require(set(families[ids])<=FAMILIES,"material family")
    xyz=np.frombuffer(g,dtype="<f4").reshape(n,3,4)
    rgb=np.array([t["legacyRGB"] for t in table],dtype="<f4")
    require((xyz[:,:,3]==rgb[ids,None]).all(),"original RGB")
    local=xyz[:,:,:3].copy()
    local[:,:,0]+=key[0]*64
    local[:,:,2]+=key[1]*64
    return local.tobytes(),int(np.count_nonzero(families[ids]!="curb"))


def build(source,out,sector,pin=None,expected=None):
    source,out=Path(source),Path(out)
    require(not out.exists(),"output already exists")
    source_manifest,rows,mat,table,proof=open_source(source,sector,pin,expected)
    pin=PINS[sector] if pin is None else pin
    out.parent.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out.parent) as tmp:
        stage=Path(tmp)/"RegionalFace";stage.mkdir()
        (stage/"materials.json").write_bytes(mat)
        result=[];stats=Counter()
        with (stage/"pages.bin").open("wb") as file:
            for key,r in sorted(rows.items()):
                base=dict(x=key[0],z=key[1],status=r["status"],
                          sourceMeshSHA256=r["sourceMeshSHA256"],
                          sourceCellSHA256=r["sourceCellSHA256"])
                if r["status"]=="review":
                    require("pages" not in r,"held source pages")
                    result.append(dict(base,reason=r["reason"]))
                    stats["reviewCells"]+=1
                    continue
                require(r["status"]=="classified-candidate" and
                        valid_hash(r["sourceMeshSHA256"]) and valid_hash(r["geometrySHA256"]) and
                        valid_hash(r["sourceCellSHA256"]) and 1<=len(r["pages"])<=17,"candidate row")
                cursor=contact=source_bytes=packed_bytes=vertices=0
                geometry=hashlib.sha256()
                pages=[]
                for j in range(len(r["pages"])):
                    p,g,a,m=source_page(source,key,r,cursor,j)
                    n=p["triangles"]
                    blob,k=encode(g,a,m,*key,j,regional=True)
                    rebuilt=decode(blob,*key,j,regional=True)
                    require(rebuilt.expand()==(g,a,m) and rebuilt.vertex_count==k,
                            "lossless page roundtrip")
                    world,c=original_geometry(g,m,table,key)
                    geometry.update(world);contact+=c
                    require(len(blob)<=MAX_PACK_PAGE and len(blob)==32+20*k+16*n,"packed extent")
                    page=dict(page=j,firstTriangle=cursor,triangles=n,vertices=k,
                              offset=file.tell(),bytes=len(blob),sha256=sha(blob),
                              sourceGeometrySHA256=p["geometrySHA256"],
                              sourceAttributeSHA256=p["attributeSHA256"],
                              sourceMaterialSHA256=p["materialSHA256"])
                    file.write(blob);pages.append(page)
                    source_bytes+=len(g)+len(a)+len(m)
                    packed_bytes+=len(blob);vertices+=k;cursor+=n
                require(cursor==r["triangles"] and contact==r["contactTriangles"] and
                        geometry.hexdigest()==r["geometrySHA256"],"source world census")
                result.append(dict(base,sourceWorldGeometrySHA256=r["geometrySHA256"],
                    triangles=cursor,contactCandidates=contact,vertices=vertices,
                    bytes=packed_bytes,sourceBytes=source_bytes,pages=pages))
                stats.update(cells=1,triangles=cursor,contactCandidates=contact,
                    vertices=vertices,bytes=packed_bytes,sourceBytes=source_bytes,pages=len(pages))
            length=file.tell()
        require(length==stats["bytes"] and stats["cells"]==source_manifest["admittedCells"] and
                stats["triangles"]==source_manifest["triangles"],"sector output census")
        manifest=dict(schema=SCHEMA,status="render-candidate-not-active",sector=sector,
            sourceRoadSHA256=pin,sourceRoadVerificationSHA256=proof,sourceTerrainSHA256=TERRAIN_PIN,
            materialTableSHA256=sha(mat),vertexBytes=20,faceBytes=8,indexBytes=2,materialBytes=2,
            cellMeters=64,byteCount=length,cells=result,totals=dict(stats),runtimeQualifiedCells=[])
        raw=canonical(manifest)
        (stage/"regional-face-pages.json").write_bytes(raw)
        (stage/"regional-face-pages.sha256").write_text(sha(raw)+"\n")
        os.rename(stage,out)
    print("REGIONAL_FACE_PACK "+sector+" "+sha(raw)+" "+json.dumps(dict(stats)),flush=True)
    return manifest


if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("source",type=Path)
    p.add_argument("out",type=Path)
    p.add_argument("sector",choices=sorted(PINS))
    a=p.parse_args();build(a.source,a.out,a.sector)
