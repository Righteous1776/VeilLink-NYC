"""Package only the two flat visual layers of the authenticated complete world."""
import argparse
from collections import Counter
import json
import os
from pathlib import Path
import struct
import tempfile

from analyze_v15_complete_stream_residency import EXPECTED
from assemble_v15_road_ground_authority import rows_by_cell
from compile_v15_complete_urban import SCHEMA as PARENT_SCHEMA
from reconcile_v15_foundation_authority import decode as foundation_decode
from v15_flat_layer_codec import (
    CONTEXT, FOUNDATION, RAW, HEADER, encode, decode, require,
)
from v15_urban_sources import read_bytes, sha

SCHEMA="nyc-v15-flat-layers.v1"
CONTEXT_HEADER=struct.Struct("<8siiI")
FOUNDATION_HEADER=struct.Struct("<8sii5I")


def parent(root):
    data=(root/"complete.json").read_bytes()
    require(sha(data)==EXPECTED,"flat source manifest hash")
    m=json.loads(data)
    require(m["schema"]==PARENT_SCHEMA and m["status"]=="diagnostic-only",
            "flat source manifest")
    rows=rows_by_cell(m,"flat source")
    require(all(r["status"]=="admitted" for r in rows.values()),"flat source held")
    return m,rows


def source_layer(root,row,kind):
    x,z=row["x"],row["z"]
    if kind==CONTEXT:
        name=f"{x}_{z}.ctx"
        require(row["contextFile"]==name,"flat context filename")
        raw=read_bytes(root/"Context"/name,row["contextBytes"],row["contextSHA256"],8*1024*1024)
        n=row["contextTriangles"]
        require(CONTEXT_HEADER.unpack_from(raw)==(b"NYCCTX01",x,z,n) and
                len(raw)==CONTEXT_HEADER.size+n*48,"flat context source layout")
        return raw[CONTEXT_HEADER.size:],raw,"context"
    require(kind==FOUNDATION,"flat source layer kind")
    name=f"{x}_{z}.fnd"
    require(row["foundationFile"]==name,"flat foundation filename")
    raw=read_bytes(root/"Foundation"/name,row["foundationBytes"],row["foundationSHA256"],16*1024*1024)
    vertices,ground,air,metrics=foundation_decode(raw,(x,z))
    n=row["foundationTriangles"]
    require(len(vertices)==n and len(ground)==row["groundBoxes"] and len(air)==row["airBoxes"] and
            metrics["buildingTriangles"]==row["buildingTriangles"] and
            metrics["padTriangles"]==row["padTriangles"],"flat foundation source receipt")
    return raw[FOUNDATION_HEADER.size:FOUNDATION_HEADER.size+n*48],raw,"foundation"


def package(root,out):
    m,rows=parent(root)
    require(not out.exists(),"flat output exists")
    out.parent.mkdir(parents=True,exist_ok=True)
    totals=Counter()
    result=[]
    with tempfile.TemporaryDirectory(dir=out.parent) as temporary:
        stage=Path(temporary)/"FlatLayers"
        stage.mkdir()
        for (x,z),row in sorted(rows.items(),key=lambda p:(p[0][1],p[0][0])):
            r=dict(x=x,z=z,terrainSHA256=row["terrainSHA256"],status="admitted")
            for kind in (CONTEXT,FOUNDATION):
                visual,source,label=source_layer(root,row,kind)
                packed=encode(visual,x,z,kind)
                layer=decode(packed,x,z,kind)
                require(layer.expand()==visual,"flat package bitwise expansion")
                name=f"{x}_{z}_{label}.flt"
                (stage/name).write_bytes(packed)
                item=dict(file=name,kind=kind,mode=layer.mode,triangles=layer.triangles,
                          vertices=layer.vertex_count,bytes=len(packed),sha256=sha(packed),
                          vertexBytes=layer.vertices.nbytes,indexBytes=layer.indices.nbytes,
                          renderBytes=layer.render_bytes,sourcePayloadSHA256=sha(source),
                          sourceVisualSHA256=sha(visual),sourceVisualBytes=len(visual))
                r[label]=item
                for key,value in (("triangles",layer.triangles),("originalBytes",len(visual)),
                                  ("renderBytes",layer.render_bytes),("encodedBytes",len(packed)),
                                  ("vertices",layer.vertex_count),("rawLayers",int(layer.mode==RAW))):
                    totals[label+key[0].upper()+key[1:]]+=value
                totals["sourceVisualBytes"]+=len(visual)
                totals["renderBytes"]+=layer.render_bytes
                totals["encodedBytes"]+=len(packed)
                totals["layers"]+=1
            result.append(r)
        require(totals["layers"]==162 and totals["contextTriangles"]==m["totals"]["contextTriangles"] and
                totals["foundationTriangles"]==m["totals"]["foundationTriangles"],"flat total coverage")
        require(totals["renderBytes"]<totals["sourceVisualBytes"],"flat no reduction")
        report=dict(schema=SCHEMA,status="candidate-not-active",sourceCompleteSHA256=EXPECTED,
                    sourceAuthoritySHA256=m["sourceAuthoritySHA256"],cells=result,totals=dict(totals),
                    limitations=["exact flat visual float4 records and original primitive order",
                                 "native contact and building obstacle source unchanged",
                                 "not measured GPU allocation or production activation"])
        (stage/"flat-layers.json").write_text(json.dumps(report,separators=(",",":"),allow_nan=False))
        os.rename(stage,out)
    print(json.dumps({k:v for k,v in report.items() if k!="cells"}))


if __name__=="__main__":
    p=argparse.ArgumentParser()
    p.add_argument("root",type=Path)
    p.add_argument("output",type=Path)
    a=p.parse_args()
    package(a.root,a.output)
