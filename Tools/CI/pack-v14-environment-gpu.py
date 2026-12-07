#!/usr/bin/env python3
"""V14 PREPACK-A candidate: losslessly store already-transcoded GPU blocks.
No texture re-encoding, resampling, LOD removal or source mutation.
"""
import hashlib, importlib.util, json, shutil, subprocess, sys, time
from pathlib import Path
HERE=Path(__file__).resolve().parent
spec=importlib.util.spec_from_file_location("world_pack",HERE/"pack-world-v14.py")
codec=importlib.util.module_from_spec(spec);spec.loader.exec_module(codec)
def require(ok,msg):
    if not ok:raise ValueError(msg)
def verify(root):
    subprocess.run([sys.executable,str(HERE/"verify-v14-environment.py"),str(root),"--require-gpu"],check=True)
def main():
    src,dst,report=map(Path,sys.argv[1:4])
    require(src.resolve()!=dst.resolve() and not dst.exists(),"new candidate directory required")
    verify(src)
    start=time.monotonic()
    shutil.copytree(src,dst)
    rows=[]
    for p in sorted((src/"GPU").glob("*.gpu")):
        rows.append(codec.pack(p,dst/"GPU"/p.name))
    require(len(rows)==93,"GPU texture coverage")
    verify(dst)
    source={p.relative_to(src).as_posix():p for p in src.rglob("*") if p.is_file()}
    target={p.relative_to(dst).as_posix():p for p in dst.rglob("*") if p.is_file()}
    require(source.keys()==target.keys(),"runtime inventory changed")
    packed={"GPU/"+r["name"] for r in rows}
    for name,p in source.items():
        if name not in packed:
            require(p.read_bytes()==target[name].read_bytes(),"non-GPU payload changed: "+name)
    raw=sum(p.stat().st_size for p in source.values())
    stored=sum(p.stat().st_size for p in target.values())
    gpu_raw=sum(r["raw"] for r in rows);gpu_stored=sum(r["stored"] for r in rows)
    require(raw-stored==gpu_raw-gpu_stored and stored<raw,"byte accounting")
    result=dict(schema=1,codec="NYCBLK01",candidateOnly=True,blockBytes=codec.BLOCK,files=rows,
                rawBytes=raw,storedBytes=stored,savedBytes=raw-stored,gpuRawBytes=gpu_raw,gpuStoredBytes=gpu_stored,
                packedCount=sum(r["packed"] for r in rows),allLogicalGPUHashesVerified=True,nonGPUFilesByteIdentical=True,
                elapsedSeconds=round(time.monotonic()-start,3))
    report.parent.mkdir(parents=True,exist_ok=True)
    report.write_text(json.dumps(result,indent=2)+"\n")
    print("V14_PREPACK_A_GPU PASS",json.dumps({k:v for k,v in result.items() if k!="files"}))
if __name__=="__main__":main()
