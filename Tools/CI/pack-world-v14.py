#!/usr/bin/env python3
"""Candidate only: write a second lossless asset directory; never mutate source."""
import hashlib
import json
import shutil
import struct
import sys
import zlib
from pathlib import Path
BLOCK=256*1024
MAGIC=b"NYCBLK01"
STEMS=("lines","massing","skyline","static","scenery","street","boroughs","terrain")
# Only enable files with an audited decoder and decoded-size budget.
BOOTSTRAP_ASSETS={"furniture-mesh.bin","furniture-poses.bin",
                  "trees-mesh.bin","trees-atlas.bin","trees-placements.json"}
def eligible(name):
    # Gen3 compressed indices passed byte parity but failed launch/UI gates.
    # Retain the raw mapped index representation until an isolated runtime
    # qualification proves the change; no world compiler invalidation.
    return name in BOOTSTRAP_ASSETS or any(name=="world-"+s+suffix for s in STEMS
               for suffix in (".bin",".materials.bin",".attributes.bin"))
def pack(src,dst):
    n=src.stat().st_size
    assert n>0 and n<=512*1024*1024
    count=(n+BLOCK-1)//BLOCK
    table=[]
    raw_hash=hashlib.sha256()
    cursor=24+count*16
    with src.open("rb") as inp,dst.open("wb") as out:
        out.write(struct.pack("<8sQII",MAGIC,n,BLOCK,count))
        out.write(b"\0"*(count*16))
        while data:=inp.read(BLOCK):
            raw_hash.update(data)
            c=zlib.compressobj(6,zlib.DEFLATED,-15)
            encoded=c.compress(data)+c.flush()
            if len(encoded)>=len(data):encoded=data
            assert (encoded if len(encoded)==len(data) else zlib.decompress(encoded,-15))==data
            table.append((cursor,len(encoded),len(data)))
            out.write(encoded);cursor+=len(encoded)
        assert len(table)==count
        out.seek(24)
        for row in table:out.write(struct.pack("<QII",*row))
    if cursor>=n:
        shutil.copyfile(src,dst)
        return {"name":src.name,"raw":n,"stored":n,"packed":False,"sha256":raw_hash.hexdigest()}
    return {"name":src.name,"raw":n,"stored":cursor,"packed":True,"sha256":raw_hash.hexdigest()}
def main():
    src,dst,report=map(Path,sys.argv[1:4])
    assert src.resolve()!=dst.resolve() and not dst.exists()
    dst.mkdir(parents=True)
    rows=[]
    for p in sorted(src.iterdir()):
        if not p.is_file():raise ValueError("unexpected asset path")
        q=dst/p.name
        if eligible(p.name):rows.append(pack(p,q))
        else:
            shutil.copyfile(p,q)
            n=p.stat().st_size
            rows.append({"name":p.name,"raw":n,"stored":n,"packed":False})
    raw=sum(x["raw"] for x in rows);stored=sum(x["stored"] for x in rows)
    assert any(x["packed"] for x in rows)
    result={"schema":1,"rawBytes":raw,"storedBytes":stored,"savedBytes":raw-stored,"files":rows,"candidateOnly":True}
    report.parent.mkdir(parents=True,exist_ok=True)
    report.write_text(json.dumps(result,indent=2)+"\n")
    print(json.dumps({k:v for k,v in result.items() if k!="files"},indent=2))
if __name__=="__main__":main()
