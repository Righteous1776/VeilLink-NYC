#!/usr/bin/env python3
"""Review exact original GLB scene nodes before approving moving mesh pivots.

Converted meshes bake all node transforms. Recover the actual source node
origin and ancestry, independently of candidate bounds. Report, do not admit.
"""
import argparse
import hashlib
import json
import math
import pathlib
import struct
import zipfile

HERE=pathlib.Path(__file__).resolve().parent
TARGETS={
    "hotel-corridor-door-wall":"door_wall_leaf_geo",
    "empty-mall-shop-front":"shop_front_shutter_geo",
}
PINNED_ARCHIVE="V14_BATCH15_INTERIORS.zip"


def need(ok,msg):
    if not ok:
        raise ValueError(msg)


def glb_json(raw):
    need(20<=len(raw)<=32*1024*1024,"GLB size")
    magic,version,size=struct.unpack_from("<4sII",raw)
    need(magic==b"glTF" and version==2 and size==len(raw),"GLB header")
    cursor=12
    chunks=[]
    while cursor<len(raw):
        need(cursor+8<=len(raw),"GLB chunk header")
        n,kind=struct.unpack_from("<II",raw,cursor)
        cursor+=8
        need(n%4==0 and cursor+n<=len(raw),"GLB chunk extent")
        chunks.append((kind,raw[cursor:cursor+n]))
        cursor+=n
    need(chunks and chunks[0][0]==0x4e4f534a and
         sum(k==0x4e4f534a for k,_ in chunks)==1,"GLB JSON chunk")
    doc=json.loads(chunks[0][1].decode("utf-8"))
    need(doc["asset"]["version"]=="2.0","GLB version")
    return doc


def identity():
    return [float(i%5==0) for i in range(16)]


def mul(a,b):
    return [sum(a[k*4+r]*b[c*4+k] for k in range(4))
            for c in range(4) for r in range(4)]


def local(node):
    if "matrix" in node:
        need(not any(k in node for k in ("translation","rotation","scale")),"mixed transform")
        result=node["matrix"]
        need(len(result)==16 and all(math.isfinite(x) for x in result),"matrix")
        need(all(abs(result[i])<1e-7 for i in (3,7,11)) and abs(result[15]-1)<1e-7,
             "non-affine matrix")
        return list(result)
    t=node.get("translation",[0,0,0])
    q=node.get("rotation",[0,0,0,1])
    s=node.get("scale",[1,1,1])
    need(len(t)==3 and len(q)==4 and len(s)==3 and
         all(math.isfinite(x) for x in t+q+s) and all(abs(x)>1e-8 for x in s),
         "TRS values")
    x,y,z,w=q
    need(abs(x*x+y*y+z*z+w*w-1)<1e-4,"nonunit quaternion")
    return [
        (1-2*y*y-2*z*z)*s[0],(2*x*y+2*w*z)*s[0],(2*x*z-2*w*y)*s[0],0,
        (2*x*y-2*w*z)*s[1],(1-2*x*x-2*z*z)*s[1],(2*y*z+2*w*x)*s[1],0,
        (2*x*z+2*w*y)*s[2],(2*y*z-2*w*x)*s[2],(1-2*x*x-2*y*y)*s[2],0,
        *t,1,
    ]


def tree(doc):
    nodes=doc["nodes"]
    need(0<len(nodes)<=4096,"node inventory")
    scene=doc["scenes"][doc.get("scene",0)]
    found={}
    def walk(index,parent,ancestors):
        need(type(index)==int and 0<=index<len(nodes) and index not in ancestors and
             index not in found,"cycle or ambiguous scene node")
        node=nodes[index]
        matrix=mul(parent,local(node))
        need(all(math.isfinite(x) and abs(x)<=100000 for x in matrix),"world transform")
        chain=ancestors+[index]
        found[index]=(matrix,chain)
        for child in node.get("children",[]):
            walk(child,matrix,chain)
    for root in scene["nodes"]:
        walk(root,identity(),[])
    return found


def point(matrix,p):
    x,y,z=p
    return [matrix[r]*x+matrix[4+r]*y+matrix[8+r]*z+matrix[12+r] for r in range(3)]


def source_record(doc,name,converted):
    nodes=doc["nodes"]
    mapping=tree(doc)
    matches=[i for i in mapping if nodes[i].get("name")==name]
    need(len(matches)==1,"exact movable node")
    index=matches[0]
    node=nodes[index]
    need("mesh" in node and 0<=node["mesh"]<len(doc["meshes"]),"node mesh")
    mesh=doc["meshes"][node["mesh"]]
    matrix,chain=mapping[index]
    target_parts=[p for p in converted["parts"] if p.get("node")==index and p.get("name")==name]
    need(len(target_parts)==len(mesh["primitives"])>0,"converted primitive identity")
    bounds=[[min(p["bounds"][0][i] for p in target_parts) for i in range(3)],
            [max(p["bounds"][1][i] for p in target_parts) for i in range(3)]]
    vertex_count=sum(p["vertexCount"] for p in target_parts)
    need(vertex_count%3==0,"primitive vertex count")
    pivot=point(matrix,[0,0,0])
    # The node origin is factual metadata, not proof of a functioning hinge.
    edge_distance=min(abs(pivot[0]-bounds[0][0]),abs(pivot[0]-bounds[1][0]))
    animation=[]
    for clip in doc.get("animations",[]):
        for channel in clip.get("channels",[]):
            target=channel.get("target",{})
            if target.get("node") in chain:
                animation.append({"clip":clip.get("name"),"node":target["node"],
                                  "path":target.get("path")})
    return {"sourceNode":index,"name":name,"ancestry":[{"index":i,"name":nodes[i].get("name")}
                                                         for i in chain],
            "localTransform":local(node),"worldTransform":matrix,
            "authoredNodeOrigin":pivot,"worldAxes":[matrix[i:i+3] for i in (0,4,8)],
            "flattenedBounds":bounds,"sourceTriangles":vertex_count//3,
            "distanceToXEdge":edge_distance,
            "sourceAnimationChannelsOnAncestry":animation,
            "authoredHingeCertified":False,"productionAdmitted":False}


def archive_model(archive,row):
    need(row["archive"]==PINNED_ARCHIVE,"wrong staging archive")
    name=row["model"]
    rel=pathlib.PurePosixPath(name)
    need(not rel.is_absolute() and ".." not in rel.parts,"source path")
    source=next(f for f in row["files"] if f["path"]==name)
    matches=[info for info in archive.infolist() if not info.is_dir() and
             (info.filename==name or info.filename.endswith("/"+name))]
    need(len(matches)==1 and matches[0].file_size==source["bytes"] and
         0<source["bytes"]<=32*1024*1024,"exact source entry")
    raw=archive.read(matches[0])
    need(hashlib.sha256(raw).hexdigest()==source["sha256"],"original GLB digest")
    return raw,source["sha256"]


def run(staging,tar_path,output):
    import importlib.util
    spec=importlib.util.spec_from_file_location("aperture",HERE/"audit-v15-interior-apertures.py")
    aperture=importlib.util.module_from_spec(spec)
    spec.loader.exec_module(aperture)
    data=aperture.read_source(tar_path)
    lock={r["id"]:r for r in json.loads((HERE/"v14-environment-lock.json").read_text())["entries"]
          if r["lod"]==0}
    rows=[]
    with zipfile.ZipFile(staging/PINNED_ARCHIVE) as archive:
        for model,name in TARGETS.items():
            raw,source_hash=archive_model(archive,lock[model])
            manifest_raw=data[model,"MODEL.json"]
            need(hashlib.sha256(manifest_raw).hexdigest()==aperture.PINS[model][0],"manifest pin")
            manifest=json.loads(manifest_raw)
            need(manifest["sourceSHA256"]==source_hash,"same original source")
            info=source_record(glb_json(raw),name,manifest)
            rows.append({"model":model,"sourceSHA256":source_hash,**info})
    report={"schema":1,"models":rows,"productionAdmitted":0,
            "scope":"original source node transform review, not live door approval"}
    encoded=(json.dumps(report,indent=2,sort_keys=True,allow_nan=False)+"\n").encode()
    output.parent.mkdir(parents=True,exist_ok=True)
    output.write_bytes(encoded)
    print("V15_DOOR_AUTHORED_NODE_REVIEW PASS",json.dumps({
        "models":rows,"productionAdmitted":0,"sha256":hashlib.sha256(encoded).hexdigest()},sort_keys=True))


if __name__=="__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("staging",type=pathlib.Path)
    parser.add_argument("tar",type=pathlib.Path)
    parser.add_argument("output",type=pathlib.Path)
    args=parser.parse_args()
    run(args.staging,args.tar,args.output)
