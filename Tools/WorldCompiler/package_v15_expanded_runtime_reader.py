"""Publish strictly revision-bound expanded runtime reader views.

The small compatibility views use distinct schemas. They preserve all
source identities, not a production admission or a second world revision.
No old 81-cell reader may accept these manifests through its legacy path.
"""
import argparse
from collections import Counter
import json
import os
from pathlib import Path
import struct
import tempfile
from build_v15_primary_terrain_extension import read
from verify_v15_expanded_native import SECOND_REVISION,SECOND_HANDOFF
from build_v15_expanded_compact import SECOND_NATIVE_SHA
from build_v15_primary_inner_patch import rows
from build_v15_primary_ownership import require
from v15_urban_sources import sha,read_bytes
from reconcile_v15_foundation_authority import decode

COMPACT="09230b2b080dd25e08a588d76f0c51d8b6cd4dfb356861608f93919d2e060f64"
MODEL="d174770ce64147bcaaab40d4794438d7f668f4854a05f4278a5f7a79a2a7ea36"

def write(root,name,value):
    raw=json.dumps(value,separators=(",",":"),allow_nan=False).encode()
    (root/name).write_bytes(raw)
    return sha(raw)

def copy(src,dst,name,entry):
    raw=read_bytes(src/name,entry["bytes"],entry["sha256"],8*1024*1024)
    (dst/name).write_bytes(raw)

def build(world,compact,out):
    m=read(world/"expanded-world.json",SECOND_REVISION)
    hand=read(world/"world-handoff.json",SECOND_HANDOFF)
    c=read(compact/"compact-visual.json",COMPACT)
    model=read(compact/"residency.json",MODEL)
    require(c["sourceWorldRevision"]==model["sourceWorldRevision"]==hand["worldRevision"]==SECOND_REVISION and
            c["sourceHandoffSHA256"]==SECOND_HANDOFF and c["sourceNativeSHA256"]==model["sourceNativeSHA256"]==SECOND_NATIVE_SHA and
            model["sourceCompactSHA256"]==COMPACT and not hand["canQualifyParking"],"expanded reader ancestry")
    index=read(world/"Roads"/"expanded-indexed.json",m["roadIndexSHA256"])
    mat=(world/"Roads"/"materials.json").read_bytes()
    require(sha(mat)==c["sourceMaterialSHA256"]==index["materialTableSHA256"],"material identity")
    a,b,h,i=map(rows,(m,c,hand,index))
    require(set(a)==set(b)==set(h)==set(i) and len(a)==110,"reader cell census")
    require(not out.exists(),"reader output exists")
    out.parent.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out.parent) as td:
        stage=Path(td)/"Reader";stage.mkdir()
        for name in ("World/Roads","FaceRoads","FlatLayers","Obstacles"):
            (stage/name).mkdir(parents=True)
        for name in ("World/Roads/materials.json","FaceRoads/materials.json"):
            (stage/name).write_bytes(mat)
        # Original expanded index remains independently authenticated.
        (stage/"World/Roads/indexed.json").write_bytes((world/"Roads"/"expanded-indexed.json").read_bytes())
        original=Counter();face_totals=Counter();flat_totals=Counter();obs_totals=Counter()
        fr=[];fl=[];ob=[]
        for key,r in sorted(a.items()):
            q=b[key];x,z=key
            require(r["status"]=="admitted" and h[key]["geometryCandidate"] and
                    q["sourceRoadSHA256"]==r["roadGeometrySHA256"] and q["sourceContactSHA256"]==r["contactSHA256"] and
                    q["sourceFoundationSHA256"]==r["foundationSHA256"] and q["sourceContextSHA256"]==r["contextSHA256"],
                    "reader source cell")
            pages=q["roads"];prior=i[key]["pages"]
            require(len(pages)==len(prior)==r["roadPages"],"reader page count")
            t=Counter()
            for j,(page,old) in enumerate(zip(pages,prior)):
                require(page["page"]==old["page"]==j and page["sourceIndexedSHA256"]==old["sha256"] and
                        page["sourceIndexedBytes"]==old["bytes"] and page["triangles"]==old["triangles"],
                        "reader page ancestry")
                copy(compact/"FaceRoads",stage/"FaceRoads",page["file"],page)
                t.update(triangles=page["triangles"],vertices=page["vertices"],oldVertices=page["sourceIndexedVertices"],
                    bytes=page["bytes"],oldBytes=page["sourceIndexedBytes"],pages=1,
                    expandedPages=int(page["bytes"]>page["sourceIndexedBytes"]))
            require(t["triangles"]==r["roadTriangles"] and t["oldBytes"]==r["roadEncodedBytes"],"reader page totals")
            face_totals.update(t);face_totals["admittedCells"]+=1
            fr.append(dict(x=x,z=z,status="face-constant-candidate",
                sourceRoadGeometrySHA256=r["roadGeometrySHA256"],sourceContactSHA256=r["contactSHA256"],
                triangles=r["roadTriangles"],contactTriangles=r["contactTriangles"],vertices=t["vertices"],
                bytes=t["bytes"],sourceIndexedBytes=t["oldBytes"],pages=pages))
            layers=dict(x=x,z=z,terrainSHA256=r["terrainSHA256"],status="admitted")
            for label in ("context","foundation"):
                layer=q[label]
                require(layer["sourcePayloadSHA256"]==r[label+"SHA256"] and layer["triangles"]==r[label+"Triangles"],"reader flat source")
                copy(compact/"FlatLayers",stage/"FlatLayers",layer["file"],layer)
                layers[label]=layer
                flat_totals.update(layers=1,sourceVisualBytes=layer["sourceVisualBytes"],
                    renderBytes=layer["renderBytes"],encodedBytes=layer["bytes"])
                flat_totals[label+"Triangles"]+=layer["triangles"]
            fl.append(layers)
            raw=read_bytes(world/"Foundation"/r["foundationFile"],r["foundationBytes"],r["foundationSHA256"],16*1024*1024)
            v,g,air,metrics=decode(raw,key)
            require(len(v)==r["foundationTriangles"] and len(g)==r["groundBoxes"] and len(air)==r["airBoxes"],"reader foundation source")
            payload=raw[36+len(v)*48:]
            require(len(payload)==len(g)*24+len(air)*32,"reader native span")
            packed=struct.pack("<8sii4I",b"NYCOBS01",x,z,len(g),len(air),r["buildingTriangles"],r["padTriangles"])+payload
            name=f"{x}_{z}.obs"
            (stage/"Obstacles"/name).write_bytes(packed)
            ob.append(dict(x=x,z=z,status="admitted",terrainSHA256=r["terrainSHA256"],sourceFoundationSHA256=r["foundationSHA256"],
                file=name,sha256=sha(packed),obstaclePayloadSHA256=sha(payload),bytes=len(packed),
                groundBoxes=len(g),airBoxes=len(air),buildingTriangles=r["buildingTriangles"],padTriangles=r["padTriangles"]))
            obs_totals.update(cells=1,bytes=len(packed),groundBoxes=len(g),airBoxes=len(air))
            original.update(admittedCells=1,roadTriangles=r["roadTriangles"],roadEncodedBytes=r["roadEncodedBytes"])
        authority=m["sourcePins"]["terrain"]
        view=dict(schema="nyc-v15-expanded-runtime-view.v1",status="candidate-not-active",
            sourceWorldRevision=SECOND_REVISION,sourceAuthoritySHA256=authority,roadParentSHA256=m["roadParentSHA256"],
            roadIndexSHA256=m["roadIndexSHA256"],materialTableSHA256=sha(mat),totals=dict(original),cells=m["cells"])
        parent=write(stage,"World/complete.json",view)
        common=dict(status="candidate-not-active",sourceCompleteSHA256=parent,sourceWorldRevision=SECOND_REVISION)
        face=write(stage,"FaceRoads/face-roads.json",dict(common,schema="nyc-v15-expanded-face-view.v1",
            sourceIndexedSHA256=m["roadIndexSHA256"],sourceParentSHA256=m["roadParentSHA256"],
            materialTableSHA256=sha(mat),vertexBytes=20,triangleSidecarBytes=16,totals=dict(face_totals),cells=fr))
        flat=write(stage,"FlatLayers/flat-layers.json",dict(common,schema="nyc-v15-expanded-flat-view.v1",
            sourceAuthoritySHA256=authority,totals=dict(flat_totals),cells=fl))
        obs=write(stage,"Obstacles/obstacles.json",dict(common,schema="nyc-v15-expanded-obstacle-view.v1",
            sourceAuthoritySHA256=authority,totals=dict(obs_totals),cells=ob))
        (stage/"world-handoff.json").write_bytes((world/"world-handoff.json").read_bytes())
        (stage/"residency.json").write_bytes((compact/"residency.json").read_bytes())
        receipt=dict(schema="nyc-v15-expanded-runtime-reader.v1",status="candidate-not-active",
            worldRevision=SECOND_REVISION,handoffSHA256=SECOND_HANDOFF,compactSHA256=COMPACT,modelSHA256=MODEL,
            parentSHA256=parent,faceSHA256=face,flatSHA256=flat,obstaclesSHA256=obs,
            cells=110,roadPages=face_totals["pages"],flatLayers=flat_totals["layers"],
            obstacleBytes=obs_totals["bytes"],canQualifyParking=False)
        digest=write(stage,"reader.json",receipt)
        os.rename(stage,out)
    print("EXPANDED READER "+json.dumps(receipt))
    print("EXPANDED READER SHA256 "+digest)

if __name__=="__main__":
    p=argparse.ArgumentParser()
    for n in ("world","compact","output"):p.add_argument(n,type=Path)
    a=p.parse_args();build(a.world,a.compact,a.output)
