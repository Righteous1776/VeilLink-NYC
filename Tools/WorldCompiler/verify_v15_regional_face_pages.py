"""Independent packed byte-stream replay for regional render pages.

The verifier does not call the producer's compact-page decoder, nor use
its vertex deduplication algorithm. It expands raw indices and reconstructs
the complete authored road source from the original three sidecars.
"""
import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import struct

import numpy as np

from package_v15_regional_face_pages import (
    SCHEMA,PINS,TERRAIN_PIN,MAX_MANIFEST,MAX_PACK_PAGE,PAGE_LIMIT,
    open_source,source_page,sha,read,require,
)

HEADER=struct.Struct("<8siiIIII")


def unpack(data,key,p):
    require(len(data)>=32,"header extent")
    magic,x,z,page,n,k,reserved=HEADER.unpack_from(data)
    require(magic==b"NYCFC001" and (x,z)==key and page==p["page"] and reserved==0 and
            n==p["triangles"] and k==p["vertices"] and 1<=n<=PAGE_LIMIT and
            1<=k<=3*n and len(data)==32+20*k+16*n,"independent packed identity")
    vertex_end=32+20*k
    index_end=vertex_end+6*n
    face_end=index_end+8*n
    vertex=np.frombuffer(data,dtype="<u4",count=5*k,offset=32).reshape(k,5)
    index=np.frombuffer(data,dtype="<u2",count=3*n,offset=vertex_end).reshape(n,3)
    face=np.frombuffer(data,dtype="<u4",count=2*n,offset=index_end).reshape(n,2)
    require((index<k).all(),"index range")
    require(np.count_nonzero(np.bincount(index.ravel(),minlength=k))==k,"unused vertex")
    require(len(np.unique(vertex,axis=0))==k,"duplicate vertex words")
    gathered=vertex[index]
    geometry=np.empty((n,3,4),dtype="<u4")
    attributes=np.empty((n,3,3),dtype="<u4")
    geometry[:,:,:3]=gathered[:,:,:3]
    geometry[:,:,3]=face[:,0,None]
    attributes[:,:,0]=face[:,1,None]
    attributes[:,:,1:]=gathered[:,:,3:]
    return geometry.tobytes(),attributes.tobytes(),data[face_end:]


def verify(source,packed,sector,receipt=None,pin=None,expected=None):
    source,packed=Path(source),Path(packed)
    _,original,material,table,proof=open_source(source,sector,pin,expected)
    pin=PINS[sector] if pin is None else pin
    raw=read(packed/"regional-face-pages.json",MAX_MANIFEST)
    require((packed/"regional-face-pages.sha256").read_text().strip()==sha(raw),"manifest checksum")
    m=json.loads(raw)
    require(m["schema"]==SCHEMA and m["status"]=="render-candidate-not-active" and
            m["sector"]==sector and m["sourceRoadSHA256"]==pin and
            m["sourceRoadVerificationSHA256"]==proof and m["sourceTerrainSHA256"]==TERRAIN_PIN and
            m["materialTableSHA256"]==sha(material) and not m["runtimeQualifiedCells"] and
            m["cellMeters"]==64 and (m["vertexBytes"],m["faceBytes"],m["indexBytes"],m["materialBytes"])==(20,8,2,2),
            "independent manifest identity")
    require(read(packed/"materials.json",8*1024*1024)==material,"exact materials")
    rows={(r["x"],r["z"]):r for r in m["cells"]}
    require(len(rows)==len(m["cells"])==576 and set(rows)==set(original),"complete sector")
    stats=Counter();offset=0
    with (packed/"pages.bin").open("rb") as f:
        require((packed/"pages.bin").stat().st_size==m["byteCount"],"payload size")
        for key,r in sorted(rows.items()):
            prior=original[key]
            require(r["status"]==prior["status"] and r["sourceMeshSHA256"]==prior["sourceMeshSHA256"] and
                    r["sourceCellSHA256"]==prior["sourceCellSHA256"],"independent source identity")
            if r["status"]=="review":
                require(r["reason"]==prior["reason"] and "pages" not in r,"held parity")
                stats["reviewCells"]+=1
                continue
            require(len(r["pages"])==len(prior["pages"]) and 1<=len(r["pages"])<=17,
                    "page count")
            cursor=vertices=byte_count=source_bytes=contact=0
            world=hashlib.sha256()
            for j,p in enumerate(r["pages"]):
                pp,g,a,mat=source_page(source,key,prior,cursor,j)
                require(p["page"]==j and p["firstTriangle"]==cursor and p["triangles"]==pp["triangles"] and
                        p["offset"]==offset and 32<p["bytes"]<=MAX_PACK_PAGE,"page ledger")
                blob=f.read(p["bytes"])
                require(len(blob)==p["bytes"] and sha(blob)==p["sha256"],"page integrity")
                geo,attr,materials=unpack(blob,key,p)
                require((geo,attr,materials)==(g,a,mat),"independent byte equality")
                require(sha(geo)==p["sourceGeometrySHA256"]==pp["geometrySHA256"] and
                        sha(attr)==p["sourceAttributeSHA256"]==pp["attributeSHA256"] and
                        sha(materials)==p["sourceMaterialSHA256"]==pp["materialSHA256"],"page ancestry")
                n=p["triangles"]
                xyz=np.frombuffer(geo,dtype="<f4").reshape(n,3,4)[:,:,:3].copy()
                xyz[:,:,0]+=key[0]*64
                xyz[:,:,2]+=key[1]*64
                world.update(xyz.tobytes())
                ids=np.frombuffer(materials,dtype="<u2")
                require((ids<len(table)).all(),"material range")
                contact+=sum(table[int(i)]["family"]!="curb" for i in ids)
                offset+=len(blob);byte_count+=len(blob);cursor+=n;vertices+=p["vertices"]
                source_bytes+=len(geo)+len(attr)+len(materials)
            require(world.hexdigest()==r["sourceWorldGeometrySHA256"]==prior["geometrySHA256"] and
                    cursor==r["triangles"]==prior["triangles"] and
                    contact==r["contactCandidates"]==prior["contactTriangles"] and
                    vertices==r["vertices"] and byte_count==r["bytes"] and
                    source_bytes==r["sourceBytes"],"cell census")
            stats.update(cells=1,triangles=cursor,contactCandidates=contact,vertices=vertices,
                         bytes=byte_count,sourceBytes=source_bytes,pages=len(r["pages"]))
        require(not f.read(1) and offset==m["byteCount"],"trailing data")
    require(dict(stats)==m["totals"],"sector totals")
    result=dict(schema="nyc-v15-regional-face-verification.v1",status="exact-render-bytes-verified",
                sector=sector,sourceFaceSHA256=sha(raw),sourceRoadSHA256=pin,
                sourceTerrainSHA256=TERRAIN_PIN,totals=dict(stats),runtimeQualifiedCells=[])
    if receipt is not None:
        Path(receipt).write_text(json.dumps(result,sort_keys=True,separators=(",",":"))+"\n")
    print("REGIONAL_FACE_VERIFIED "+json.dumps(result),flush=True)
    return result


if __name__=="__main__":
    p=argparse.ArgumentParser()
    p.add_argument("source",type=Path)
    p.add_argument("packed",type=Path)
    p.add_argument("sector",choices=sorted(PINS))
    p.add_argument("receipt",type=Path)
    a=p.parse_args();verify(a.source,a.packed,a.sector,a.receipt)
