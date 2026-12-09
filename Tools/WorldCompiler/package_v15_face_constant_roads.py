"""Build a new reversible GPU representation from one verified complete pack.

All source indexed page bytes and the complete world are immutable. A
face-factored page is admitted only if expansion exactly equals the
existing indexed page's expanded geometry, attributes and material IDs.
The native contact sidecar is neither regenerated nor modified.
"""
import argparse
from collections import Counter
import hashlib
import json
import os
from pathlib import Path
import tempfile

import numpy as np

from analyze_v15_complete_stream_residency import EXPECTED
from assemble_v15_road_ground_authority import rows_by_cell
from compile_v15_complete_urban import SCHEMA as COMPLETE_SCHEMA
from v15_indexed_road_pages import decode as decode_indexed
from v15_face_constant_road_pages import encode,decode,HEADER
from v15_urban_sources import read_bytes,read_json,sha

SCHEMA="nyc-v15-face-constant-roads.v1"


def require(ok,label):
    if not ok:
        raise ValueError(label)


def parents(root):
    raw=(root/"complete.json").read_bytes()
    require(sha(raw)==EXPECTED,"face pack complete authority")
    m=json.loads(raw)
    require(m["schema"]==COMPLETE_SCHEMA and m["status"]=="diagnostic-only",
            "face pack complete schema")
    idx=(root/"Roads"/"indexed.json").read_bytes()
    par=(root/"Roads"/"curve-roads.json").read_bytes()
    mat=(root/"Roads"/"materials.json").read_bytes()
    require(sha(idx)==m["roadIndexSHA256"] and sha(par)==m["roadParentSHA256"]
            and sha(mat)==m["materialTableSHA256"],"face pack parent digest")
    indexed=json.loads(idx)
    require(indexed["sourceRoadSHA256"]==sha(par)
            and indexed["materialTableSHA256"]==sha(mat),"face pack indexed provenance")
    return m,indexed,json.loads(par),mat


def verify_render(g,a,material,table):
    ids=np.frombuffer(material,dtype="<u2")
    require((ids<len(table)).all(),"face pack material range")
    geometry=np.frombuffer(g,dtype="<f4").reshape(-1,3,4)
    colors=np.asarray([r["legacyRGB"] for r in table],dtype="<f4")
    require((geometry[:,:,3]==colors[ids,None]).all(),"face pack original material color")
    require(all(table[int(i)]["family"] in {"road-surface","sidewalk","curb","park-paving","park-lawn"}
                for i in np.unique(ids)),"face pack material family")


def build(root,out):
    m,i,p,mat=parents(root)
    mr=rows_by_cell(m,"face pack complete cells")
    ir=rows_by_cell(i,"face pack index cells")
    pr=rows_by_cell(p,"face pack parent cells")
    table=json.loads(mat)
    require(not out.exists(),"face pack output exists")
    out.parent.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out.parent) as td:
        stage=Path(td)/"FaceRoads"
        stage.mkdir()
        (stage/"materials.json").write_bytes(mat)
        rows=[]
        totals=Counter()
        for key in sorted(mr,key=lambda k:(k[1],k[0])):
            original,index,parent=mr[key],ir[key],pr[key]
            if original["status"]=="review":
                require(index["status"]==parent["status"]=="review","face pack held parity")
                rows.append(dict(x=key[0],z=key[1],status="review",reason=original["reason"]))
                totals["reviewCells"]+=1
                continue
            require(index["status"]=="indexed-candidate" and parent["status"]=="classified-candidate"
                    and original["roadGeometrySHA256"]==index["sourceGeometrySHA256"]==parent["geometrySHA256"],
                    "face pack cell revision")
            world=hashlib.sha256()
            contact=hashlib.sha256()
            cursor=contact_count=0
            cells=Counter()
            result=[]
            require(len(index["pages"])==len(parent["pages"])==original["roadPages"],
                    "face pack page count")
            for j,(q,prior) in enumerate(zip(index["pages"],parent["pages"])):
                n=q["triangles"]
                source_name=f"{key[0]}_{key[1]}_p{j}.idx"
                require(q["file"]==source_name and q["page"]==prior["page"]==j
                        and q["firstTriangle"]==prior["firstTriangle"]==cursor
                        and n==prior["triangles"],"face pack page sequence")
                raw=read_bytes(root/"Roads"/source_name,q["bytes"],q["sha256"],2*1024*1024)
                g,a,material,old_vertices=decode_indexed(raw,*key,j)
                require(old_vertices==q["vertices"] and sha(g)==prior["geometrySHA256"]==q["sourceGeometrySHA256"]
                        and sha(a)==prior["attributeSHA256"]==q["sourceAttributeSHA256"]
                        and sha(material)==prior["materialSHA256"]==q["sourceMaterialSHA256"],
                        "face pack original expansion")
                verify_render(g,a,material,table)
                packed,vertices=encode(g,a,material,*key,j)
                # A small page can be larger after factoring. Preserve the
                # data and report that tradeoff; never silently drop faces.
                decoded=decode(packed,*key,j)
                require(decoded.expand()==(g,a,material) and decoded.vertex_count==vertices,
                        "face pack exact roundtrip")
                name=f"{key[0]}_{key[1]}_p{j}.fcr"
                (stage/name).write_bytes(packed)
                xyz=np.frombuffer(g,dtype="<f4").reshape(n,3,4)[:,:,:3].copy()
                xyz[:,:,0]+=key[0]*64
                xyz[:,:,2]+=key[1]*64
                world.update(xyz.tobytes())
                ids=np.frombuffer(material,dtype="<u2")
                mask=np.asarray([table[int(i)]["family"]!="curb" for i in ids])
                native=xyz[mask]
                contact.update(native.tobytes())
                contact_count+=len(native)
                result.append(dict(page=j,file=name,triangles=n,vertices=vertices,
                    firstTriangle=cursor,bytes=len(packed),sha256=sha(packed),
                    sourceIndexedSHA256=q["sha256"],sourceIndexedBytes=q["bytes"],
                    sourceIndexedVertices=old_vertices,sourceGeometrySHA256=sha(g),
                    sourceAttributeSHA256=sha(a),sourceMaterialSHA256=sha(material)))
                cursor+=n
                cells.update(triangles=n,vertices=vertices,oldVertices=old_vertices,
                             bytes=len(packed),oldBytes=len(raw),pages=1,
                             expandedPages=int(len(packed)>len(raw)))
            require(cursor==original["roadTriangles"] and contact_count==original["contactTriangles"]
                    and world.hexdigest()==original["roadGeometrySHA256"]
                    and contact.hexdigest()==original["contactSHA256"],"face pack cell exact world/contact")
            rows.append(dict(x=key[0],z=key[1],status="face-constant-candidate",
                sourceRoadGeometrySHA256=world.hexdigest(),sourceContactSHA256=contact.hexdigest(),
                triangles=cursor,contactTriangles=contact_count,vertices=cells["vertices"],
                bytes=cells["bytes"],sourceIndexedBytes=cells["oldBytes"],pages=result))
            totals.update(cells)
            totals["admittedCells"]+=1
        require(totals["admittedCells"]==m["totals"]["admittedCells"] and
                totals["triangles"]==m["totals"]["roadTriangles"] and
                totals["pages"]==m["totals"]["roadPages"] and
                totals["oldBytes"]==m["totals"]["roadEncodedBytes"],"face pack aggregate source")
        require(totals["bytes"]<totals["oldBytes"],"face pack no aggregate saving")
        report=dict(schema=SCHEMA,status="candidate-not-active",
            sourceCompleteSHA256=EXPECTED,sourceIndexedSHA256=m["roadIndexSHA256"],
            sourceParentSHA256=m["roadParentSHA256"],materialTableSHA256=sha(mat),
            vertexBytes=20,triangleSidecarBytes=16,totals=dict(totals),
            aggregateReduction=1-totals["bytes"]/totals["oldBytes"],cells=rows,
            limitations=["geometry, colors, packed normals, UV and material IDs are bitwise identical",
                         "per-face attributes require a distinct manual vertex-gather shader",
                         "no native collision, production renderer or resource replacement",
                         "storage savings are not a measured GPU frame-time result"])
        (stage/"face-roads.json").write_text(json.dumps(report,separators=(",",":"),allow_nan=False))
        os.rename(stage,out)
    print(json.dumps({k:v for k,v in report.items() if k!="cells"}))


if __name__=="__main__":
    p=argparse.ArgumentParser()
    for n in ("root","output"):p.add_argument(n,type=Path)
    a=p.parse_args();build(a.root,a.output)
