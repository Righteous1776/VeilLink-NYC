#!/usr/bin/env python3
"""Bounded read-only metrology of the original static pickup mesh.

Do not invent wheel joints. Geometrical component candidates are not
authoring evidence. Keep the original geometry and index unchanged.
"""
import hashlib
import itertools
import json
import math
import struct
import sys
from collections import defaultdict
from pathlib import Path

PIN = "304caa308fcedf3650eb9786ebf9274ff86e3f2333f102a3322c7c12a7076a9c"
MAX_FILE = 16 * 1024 * 1024
MAX_VERTICES = 250_000
MAX_TRIANGLES = 100_000
MAX_COMPONENTS = 20_000

def check(ok, reason):
    if not ok:
        raise ValueError(reason)

def read_verified(root, relative, size, digest):
    path = root / relative
    check(not Path(relative).is_absolute() and ".." not in Path(relative).parts, "path")
    check(path.resolve().is_relative_to(root.resolve()), "path containment")
    check(path.is_file() and not path.is_symlink(), "file")
    check(0 < size <= MAX_FILE and path.stat().st_size == size, "size")
    data = path.read_bytes()
    check(len(data) == size and hashlib.sha256(data).hexdigest() == digest, "SHA256")
    return data

def identity():
    return [1.,0.,0.,0., 0.,1.,0.,0., 0.,0.,1.,0., 0.,0.,0.,1.]

def mul(a, b):
    return [sum(a[k*4+i]*b[j*4+k] for k in range(4))
            for j in range(4) for i in range(4)]

def vector(raw, length, default):
    if raw is None:
        return default
    check(isinstance(raw, list) and len(raw) == length and
          all(isinstance(x, (float,int)) and math.isfinite(x) and abs(x)<=1e6 for x in raw), "transform")
    return raw

def local(node):
    if "matrix" in node:
        m = vector(node["matrix"],16,identity())
        check(all(abs(m[i])<1e-7 for i in (3,7,11)) and abs(m[15]-1)<1e-7,"affine")
        return m
    x,y,z,w=vector(node.get("rotation"),4,[0,0,0,1])
    check(abs(x*x+y*y+z*z+w*w-1)<1e-3,"quaternion")
    sx,sy,sz=vector(node.get("scale"),3,[1,1,1])
    tx,ty,tz=vector(node.get("translation"),3,[0,0,0])
    check(min(abs(sx),abs(sy),abs(sz))>1e-9,"singular scale")
    return [(1-2*y*y-2*z*z)*sx,2*(x*y+w*z)*sx,2*(x*z-w*y)*sx,0,
            2*(x*y-w*z)*sy,(1-2*x*x-2*z*z)*sy,2*(y*z+w*x)*sy,0,
            2*(x*z+w*y)*sz,2*(y*z-w*x)*sz,(1-2*x*x-2*y*y)*sz,0,
            tx,ty,tz,1]

def transform(m, p):
    x,y,z=p
    q=tuple(m[i]*x+m[4+i]*y+m[8+i]*z+m[12+i] for i in range(3))
    check(all(math.isfinite(a) and abs(a)<1e5 for a in q),"world vertex")
    return q

def unpack_stream(index, data, sid, fmt, components):
    check(isinstance(sid,int) and 0<=sid<len(index["streams"]),"stream id")
    s=index["streams"][sid]
    check(s["format"]==fmt and s["components"]==components,"stream format")
    offset,n,length=s["offset"],s["count"],s["bytes"]
    check(isinstance(offset,int) and isinstance(n,int) and isinstance(length,int),"stream fields")
    check(0<n<=MAX_VERTICES*3 and offset>=0 and offset%4==0 and
          length==n*components*4 and offset+length<=len(data),"stream extent")
    code="f" if fmt=="float32" else "I"
    return list(struct.iter_unpack("<"+code*components, memoryview(data)[offset:offset+length]))

def scene(index,data):
    nodes=index["nodes"]
    check(len(nodes)<=1024,"node cap")
    vertices,faces,seen=[],[],set()
    def visit(i,parent,depth):
        check(isinstance(i,int) and 0<=i<len(nodes) and i not in seen and depth<=64,"node graph")
        seen.add(i)
        node=nodes[i]
        world=mul(parent,local(node))
        mesh=node.get("mesh")
        if mesh is not None:
            check(0<=mesh<len(index["meshes"]),"mesh")
            for primitive in index["meshes"][mesh]["primitives"]:
                points=unpack_stream(index,data,primitive["attributes"]["POSITION"],"float32",3)
                check(len(points)==primitive["vertexCount"] and len(vertices)+len(points)<=MAX_VERTICES,"vertex cap")
                start=len(vertices)
                vertices.extend(transform(world,p) for p in points)
                stream=primitive.get("index")
                ids=list(range(len(points))) if stream is None else [v[0] for v in unpack_stream(index,data,stream,"uint32",1)]
                check(len(ids)==primitive["indexCount"] and len(ids)%3==0 and
                      all(0<=v<len(points) for v in ids),"triangle indices")
                check(len(faces)+len(ids)//3<=MAX_TRIANGLES,"triangle cap")
                faces.extend(tuple(start+ids[i+j] for j in range(3)) for i in range(0,len(ids),3))
        for child in node.get("children",[]):
            visit(child,world,depth+1)
    for root in index["sceneRoots"]:
        visit(root,identity(),0)
    check(len(faces)==index["triangles"] and vertices and faces,"scene triangle parity")
    return vertices,faces

class Union:
    def __init__(self,n):
        self.parent=list(range(n))
        self.size=[1]*n
    def find(self,i):
        while self.parent[i]!=i:
            self.parent[i]=self.parent[self.parent[i]]
            i=self.parent[i]
        return i
    def join(self,a,b):
        a,b=self.find(a),self.find(b)
        if a==b:
            return
        if self.size[a]<self.size[b]:
            a,b=b,a
        self.parent[b]=a
        self.size[a]+=self.size[b]

def bounds(points):
    lo=[min(p[i] for p in points) for i in range(3)]
    hi=[max(p[i] for p in points) for i in range(3)]
    return {"min":lo,"max":hi,"extent":[hi[i]-lo[i] for i in range(3)],
            "center":[(hi[i]+lo[i])/2 for i in range(3)]}

def components(vertices,faces,tolerance):
    # Neighbor-cell search avoids grid boundary artifacts. This is a
    # topology measurement only; no welded vertex replaces source bytes.
    check(0<tolerance<=0.01,"weld tolerance")
    union=Union(len(vertices))
    spatial=defaultdict(list)
    for i,p in enumerate(vertices):
        cell=tuple(math.floor(v/tolerance) for v in p)
        for delta in itertools.product((-1,0,1),repeat=3):
            near=tuple(cell[k]+delta[k] for k in range(3))
            for j in spatial.get(near,[]):
                if sum((p[k]-vertices[j][k])**2 for k in range(3))<=tolerance*tolerance:
                    union.join(i,j)
        # Deduplicate identical samples in the spatial index to bound
        # work on UV seams without discarding their original triangles.
        if not any(vertices[j]==p for j in spatial[cell]):
            check(len(spatial[cell])<128,"dense weld cell")
            spatial[cell].append(i)
    for a,b,c in faces:
        union.join(a,b)
        union.join(b,c)
    groups=defaultdict(list)
    for i,tri in enumerate(faces):
        groups[union.find(tri[0])].append(i)
    check(len(groups)<=MAX_COMPONENTS,"component cap")
    result=[]
    for triangle_ids in groups.values():
        indices=sorted({v for i in triangle_ids for v in faces[i]})
        shape=bounds([vertices[i] for i in indices])
        result.append({"triangles":len(triangle_ids),"vertexCount":len(indices),
                       "firstTriangle":min(triangle_ids),"bounds":shape,
                       "triangleIds":triangle_ids})
    result.sort(key=lambda c:(-c["triangles"],c["firstTriangle"]))
    check(sum(c["triangles"] for c in result)==len(faces),"component parity")
    return result

def wheel_quadrants(parts,body):
    """Conservative screen for disconnected, compact, low outer islands.
    These are hypotheses, never automatic pivots or runtime admission.
    """
    w,h,l=body["extent"]
    check(min(w,h,l)>1e-5,"body extent")
    cx,_,cz=body["center"]
    floor=body["min"][1]
    groups=defaultdict(list)
    for i,part in enumerate(parts):
        x,y,z=part["bounds"]["center"]
        dx,dy,dz=part["bounds"]["extent"]
        if part["triangles"]<16 or dy<0.10*h or dz<0.06*l:
            continue
        if not 0.03*w<=dx<=0.35*w or not 0.65<=dy/dz<=1.5:
            continue
        if abs(x-cx)<0.25*w or abs(z-cz)<0.15*l or y-floor>0.45*h:
            continue
        if part["bounds"]["min"][1]-floor>0.15*h:
            continue
        # Source convention is declared +Z; visual front not yet verified.
        quadrant=("left" if x<cx else "right")+"-"+("positiveZ" if z>cz else "negativeZ")
        groups[quadrant].append(i)
    return dict(sorted(groups.items()))

def inspect(root):
    catalog=json.loads((root/"CONVERSION_MANIFEST.json").read_text())
    row=next(r for r in catalog["records"] if r["id"]=="futuristic-electric-pickup" and r["lod"]==0)
    check(row["sourceSHA256"]==PIN,"source pin")
    index_file=root/row["index"]
    raw=read_verified(root,row["index"],index_file.stat().st_size,row["indexSHA256"])
    data=read_verified(root,row["geometry"],row["geometryBytes"],row["geometrySHA256"])
    index=json.loads(raw)
    check(index["sourceSHA256"]==PIN and index["triangles"]==row["triangles"],"source identity")
    check(index["geometry"]["sha256"]==row["geometrySHA256"],"geometry identity")
    vertices,faces=scene(index,data)
    body=bounds(vertices)
    check(len(faces)==19618,"original triangle count")
    trials=[]
    for tolerance in (1e-7,1e-6,1e-5):
        parts=components(vertices,faces,tolerance)
        quadrants=wheel_quadrants(parts,body)
        unique=len(quadrants)==4 and all(len(c)==1 for c in quadrants.values())
        print("V15_PICKUP_TOPOLOGY",tolerance,"components",len(parts),
              "candidate quadrants",{k:len(v) for k,v in quadrants.items()},
              "largest", [p["triangles"] for p in parts[:12]],flush=True)
        # Store exact triangle IDs for review only. This is a partition of
        # existing triangle ordinals; no replacement GLB or authored pivots.
        trials.append({"tolerance":tolerance,"parts":parts,
                       "wheelQuadrants":quadrants,"uniqueFourCandidateIslands":unique})
    return {"schema":1,"sourceSHA256":PIN,"indexSHA256":row["indexSHA256"],
            "geometrySHA256":row["geometrySHA256"],"triangles":len(faces),
            "vertexCount":len(vertices),"body":body,"trials":trials,
            "runtimeAdmitted":False,"authoredWheelNodes":False,
            "status":"manualVisualAndPivotReviewRequired"}

if __name__=="__main__":
    check(len(sys.argv)==3,"usage: analyze-v15-pickup-topology.py SOURCE REPORT")
    result=inspect(Path(sys.argv[1]))
    output=Path(sys.argv[2])
    output.write_text(json.dumps(result,sort_keys=True,separators=(",",":"))+"\n")
    print("V15_PICKUP_TOPOLOGY PASS source triangle partition; no runtime activation",flush=True)
