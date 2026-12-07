#!/usr/bin/env python3
"""Extract exact pinned dependencies for V14 environment assets; no network."""
import hashlib,json,sys,zipfile,re
from pathlib import Path,PurePosixPath
from contextlib import ExitStack
src,out=map(Path,sys.argv[1:])
lock=json.loads(Path(__file__).with_name("v14-environment-lock.json").read_text())
def check(ok,msg):
    if not ok:raise ValueError(msg)
check(lock["schema"]==1 and len(lock["entries"])==38,"inventory")
check(not out.exists(),"new output required")
out.mkdir(parents=True)
rows=[]
with ExitStack() as stack:
    archives={}
    for row in lock["entries"]:
        key=row["id"]+"/lod"+str(row["lod"])
        check(re.fullmatch(r"[a-z0-9_-]+/lod[012]",key),key)
        archive=row["archive"]
        check(re.fullmatch(r"V14_BATCH(?:10|12|15)_[A-Z0-9_]+\.zip",archive),archive)
        if archive not in archives:archives[archive]=stack.enter_context(zipfile.ZipFile(src/archive))
        z=archives[archive]
        folder=out/key;folder.mkdir(parents=True)
        base=PurePosixPath(row["model"]).parent
        names=set()
        for f in row["files"]:
            rel=PurePosixPath(f["path"])
            check(not rel.is_absolute() and ".." not in rel.parts and rel.is_relative_to(base),f["path"])
            target=folder/str(rel.relative_to(base))
            check(str(target) not in names and 0<f["bytes"]<=32*1024*1024,f["path"])
            names.add(str(target))
            matches=[i for i in z.infolist() if not i.is_dir() and (i.filename==str(rel) or i.filename.endswith("/"+str(rel)))]
            check(len(matches)==1 and matches[0].file_size==f["bytes"],f["path"])
            data=z.read(matches[0])
            check(hashlib.sha256(data).hexdigest()==f["sha256"],f["path"])
            target.parent.mkdir(parents=True,exist_ok=True);target.write_bytes(data)
        rows.append(dict(row,key=key,model=PurePosixPath(row["model"]).name))
(out/"SOURCE.json").write_text(json.dumps(dict(schema=1,entries=rows),indent=2)+"\n")
print("V14_ENVIRONMENT_SOURCE PASS",len(rows),sum(f["bytes"] for row in rows for f in row["files"]))
