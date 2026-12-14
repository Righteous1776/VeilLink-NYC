"""Compile the full retained regional survey into real indexed terrain geometry.

Preserve the 110-cell predecessor exactly. No invented samples, no road,
building, collision or gameplay authority. Only the existing source planes
and predecessor boundary subdivisions are allowed in new geometry.
"""
import argparse
from collections import Counter, defaultdict
from dataclasses import dataclass
import hashlib
import json
import math
import os
from pathlib import Path
import struct
import tempfile

import numpy as np

from pack_v15_elevation import HEADER as ELEV_HEADER, MISSING
from compact_v15_elevation import decode as decode_elevation
from build_v15_primary_terrain_extension import split_edge

MAGIC=b"NYCADP01"
HEADER=struct.Struct("<8siiII")
SCHEMA="nyc-v15-regional-terrain-mesh.v1"
PARENT_SHA="0774e3621fe6394a3843462fffd9e11aa784e764bb6c3b2989724a0cae83760b"
PARENT_DOMAIN={(x,z) for x in range(-5,6) for z in range(-5,5)}
REQUESTED={(x,z) for x in range(-24,24) for z in range(-24,24)}
SIDES=(("left",(-1,0),"right"),("right",(1,0),"left"),
       ("bottom",(0,-1),"top"),("top",(0,1),"bottom"))
MAX_PAYLOAD=8*1024*1024
MAX_DISPLACEMENT=.120001
MAX_TRIANGLES=131072
MAX_VERTICES=393216
N=65


def require(condition,label):
    if not condition:
        raise ValueError(label)


def sha(raw):
    return hashlib.sha256(raw).hexdigest()


def digest(value):
    return isinstance(value,str) and len(value)==64 and all(c in "0123456789abcdef" for c in value)


def read(path,size,checksum,limit):
    path=Path(path)
    require(digest(checksum) and isinstance(size,int) and 0<size<=limit,"file receipt")
    require(path.is_file() and not path.is_symlink() and path.stat().st_size==size,"file extent "+path.name)
    raw=path.read_bytes()
    require(len(raw)==size and sha(raw)==checksum,"file integrity "+path.name)
    return raw


def json_bytes(value):
    return json.dumps(value,separators=(",",":"),sort_keys=True,allow_nan=False).encode()


def index_json(path,limit=8*1024*1024):
    require(path.is_file() and not path.is_symlink() and 0<path.stat().st_size<=limit,"index extent")
    raw=path.read_bytes()
    return raw,json.loads(raw)


def coordinate(row):
    x,z=row["x"],row["z"]
    require(type(x) is int and type(z) is int,"cell coordinate")
    return x,z


class Survey:
    """Verified regional atlas, with raw centimeter lattice and no-data."""
    def __init__(self,root,domain=REQUESTED):
        self.root=Path(root)
        raw,index=index_json(self.root/"index.json")
        self.revision=sha(raw)
        self.domain=set(domain)
        self.rows={}
        require(index["format"] in ("NYCELEV-PACK1","NYCELEV-PACK2") and
                index["verticalDatum"]=="NAVD88" and index["spacing"]==1,
                "regional datum and lattice")
        self.format=index["format"]
        path=self.root/"height.bin"
        require(path.is_file() and not path.is_symlink() and path.stat().st_size==index["byteCount"],
                "regional payload extent")
        require(0<len(index["tiles"])<=len(domain),"regional cell census")
        offset=0
        for row in index["tiles"]:
            key=coordinate(row)
            require(key in domain and key not in self.rows and row["offset"]==offset,
                    "regional index membership")
            length=row["length"]
            require(type(length) is int and length in (24+N*N*4,28+N*N*2),"regional tile size")
            require(self.format!="NYCELEV-PACK1" or length==24+N*N*4,"raw format extent")
            require(digest(row["sha256"]) and digest(row["sourceSHA256"]) and
                    isinstance(row["source"],str) and 0<len(row["source"])<=2048,
                    "source provenance")
            if self.format=="NYCELEV-PACK2":
                require(digest(row["decodedSHA256"]),"decoded provenance")
            self.rows[key]=row
            offset+=length
        require(offset==index["byteCount"],"regional span")
        self.file=path.open("rb")

    def close(self):
        self.file.close()

    def __enter__(self):
        return self

    def __exit__(self,*args):
        self.close()

    def load(self,key):
        row=self.rows[key]
        self.file.seek(row["offset"])
        raw=self.file.read(row["length"])
        require(len(raw)==row["length"] and sha(raw)==row["sha256"],"tile checksum")
        if self.format=="NYCELEV-PACK2":
            raw=decode_elevation(raw)
            require(sha(raw)==row["decodedSHA256"],"decoded tile checksum")
        require(ELEV_HEADER.unpack_from(raw)==(b"NYCELEV1",*key,1,N) and
                len(raw)==24+N*N*4,"regional tile identity")
        heights=np.frombuffer(raw,dtype="<i4",offset=24).reshape(N,N).copy()
        valid=heights!=MISSING
        require(valid.any() and (np.abs(heights[valid].astype(np.int64))<=1000000).all(),"survey range")
        return heights

    def provenance(self,key):
        row=self.rows[key]
        return dict(sourceTileSHA256=row.get("decodedSHA256",row["sha256"]),
                    sourceStoredSHA256=row["sha256"],sourceSHA256=row["sourceSHA256"],
                    source=row["source"])


def source_quads(h):
    valid=h!=MISSING
    return valid[:-1,:-1]&valid[:-1,1:]&valid[1:,:-1]&valid[1:,1:]


def source_plane(h,u,v):
    require(math.isfinite(u) and math.isfinite(v) and 0<=u<=64 and 0<=v<=64,"plane domain")
    x,z=min(63,int(u)),min(63,int(v))
    a,b,c,d=(int(h[z,x]),int(h[z,x+1]),int(h[z+1,x]),int(h[z+1,x+1]))
    if MISSING in (a,b,c,d):
        return None
    f,g=u-x,v-z
    return (a+(b-a)*f+(d-b)*g if f>=g else a+(d-c)*f+(c-a)*g)/100


def raw_mesh(key,v,t):
    v=np.asarray(v,dtype="<f4")
    t=np.asarray(t,dtype="<u4")
    require(v.ndim==2 and v.shape[1]==3 and t.ndim==2 and t.shape[1]==3,
            "mesh array shape")
    require(0<len(v)<=MAX_VERTICES and 0<len(t)<=MAX_TRIANGLES,"mesh size")
    return HEADER.pack(MAGIC,*key,len(v),len(t))+v.tobytes()+t.tobytes()


def decode_mesh(raw,key):
    require(len(raw)>=HEADER.size,"mesh header")
    magic,x,z,n,m=HEADER.unpack_from(raw)
    require((magic,x,z)==(MAGIC,*key) and 0<n<=MAX_VERTICES and 0<m<=MAX_TRIANGLES and
            len(raw)==HEADER.size+12*(n+m),"mesh identity")
    v=np.frombuffer(raw,dtype="<f4",offset=HEADER.size,count=n*3).reshape(n,3)
    t=np.frombuffer(raw,dtype="<u4",offset=HEADER.size+n*12,count=m*3).reshape(m,3)
    require(np.isfinite(v).all() and (t<n).all() and
            (v[:,[0,2]]>=0).all() and (v[:,[0,2]]<=64).all() and
            (np.abs(v[:,1])<=10000).all(),"mesh coordinate extent")
    return v,t


def side_point(side,t):
    return {"left":(0.,t),"right":(64.,t),"bottom":(t,0.),"top":(t,64.)}[side]


def edge_axis(side):
    return (0,0.) if side=="left" else (0,64.) if side=="right" else (2,0.) if side=="bottom" else (2,64.)


@dataclass
class Edges:
    # Each edge contains actual emitted segments, including fractional
    # boundary subdivisions, and exact float32 endpoint heights.
    segments:dict
    corners:dict


def mesh_edges(v,t):
    # A boundary segment on the tile rectangle appears in exactly one
    # triangle. No synthetic edge between distant vertices is inferred.
    triangles=v[t]
    result={}
    for side,_,_ in SIDES:
        axis,at=edge_axis(side)
        other=2 if axis==0 else 0
        records={}
        for i,j in ((0,1),(1,2),(2,0)):
            a,b=triangles[:,i],triangles[:,j]
            keep=(a[:,axis]==at)&(b[:,axis]==at)&(a[:,other]!=b[:,other])
            for u,w in zip(a[keep],b[keep]):
                p,q=(u,w) if u[other]<w[other] else (w,u)
                interval=(float(p[other]),float(q[other]))
                require(interval not in records,"duplicate perimeter interval")
                records[interval]=(float(p[1]),float(q[1]))
        ordered=dict(sorted(records.items()))
        last=-1.
        previous=None
        for (a,b),heights in ordered.items():
            require(0<=a<b<=64 and a>=last,"overlapping edge")
            if a==last and previous is not None:
                require(previous==heights[0],"perimeter endpoint mismatch")
            last=b;previous=heights[1]
        result[side]=ordered
    corners={}
    for p in v:
        if p[0] in (0,64) and p[2] in (0,64):
            key=(float(p[0]),float(p[2]))
            require(key not in corners or corners[key]==float(p[1]),"corner height")
            corners[key]=float(p[1])
    return Edges(result,corners)


def inherited_points(key,parent_edges):
    x,z=key
    points={}
    for side,(dx,dz),opposite in SIDES:
        old=parent_edges.get((x+dx,z+dz))
        if old is None:
            continue
        for (a,b),(y0,y1) in old.segments[opposite].items():
            for t,y in ((a,y0),(b,y1)):
                p=side_point(side,t)
                require(p not in points or points[p]==y,"inherited edge conflict")
                points[p]=y
    # Diagonal parent tiles can share a corner even with no cardinal edge.
    for dx in (-1,1):
        for dz in (-1,1):
            old=parent_edges.get((x+dx,z+dz))
            if old is None:
                continue
            p=(0. if dx<0 else 64.,0. if dz<0 else 64.)
            q=(64.-p[0],64.-p[1])
            if q in old.corners:
                y=old.corners[q]
                require(p not in points or points[p]==y,"inherited corner conflict")
                points[p]=y
    return points


def compile_cell(h,overrides):
    quads=source_quads(h)
    if not quads.any():
        return None,"no-complete-source-quad"
    # Every override must be within a source triangle. The parent mesh
    # is immutable; if incompatible, hold the new cell instead of changing it.
    for (u,v),height in overrides.items():
        require(u in (0,64) or v in (0,64),"nonperimeter override")
        # At an integer node or perimeter endpoint the adjacent quad may
        # be missing. An emitted inherited edge requires valid support.
        y=source_plane(h,u,v)
        if y is None:
            return None,"inherited-edge-missing-source"
        if abs(y-height)>MAX_DISPLACEMENT:
            return None,"inherited-edge-displacement"
    # Generate the original unit-square diagonal. Vectorize the ordinary
    # cells; only inherited noninteger perimeter samples require splitting.
    z,x=np.nonzero(quads)
    a=z*N+x;b=a+1;c=a+N;d=c+1
    triangles=np.stack((np.stack((a,d,b),axis=1),np.stack((a,c,d),axis=1)),axis=1).reshape(-1,3)
    used=np.unique(triangles)
    remap=np.full(N*N,-1,dtype=np.int32)
    remap[used]=np.arange(len(used),dtype=np.int32)
    zz,xx=used//N,used%N
    v=np.column_stack((xx,h[zz,xx].astype(np.float64)/100,zz)).astype("<f4")
    t=remap[triangles].astype("<u4")
    if not overrides:
        return (v,t,0.0),None
    verts=[tuple(map(float,row)) for row in v]
    lookup={(u,w):i for i,(u,y,w) in enumerate(verts)}
    extras=defaultdict(list)
    for p,y in overrides.items():
        if p in lookup:
            i=lookup[p];verts[i]=(p[0],y,p[1])
        elif p[0]==int(p[0]) and p[1]==int(p[1]):
            return None,"inherited-node-not-in-mesh"
        else:
            extras[min(63,int(p[0])),min(63,int(p[1]))].append(p)
    out=[]
    for i,j in zip(x,z):
        p0,p1,p2,p3=(int(i),int(j)),(int(i+1),int(j)),(int(i),int(j+1)),(int(i+1),int(j+1))
        local=[(p0,p3,p1),(p0,p2,p3)]
        for p in sorted(extras.get((int(i),int(j)),[])):
            local=split_edge(local,p)
        for tri in local:
            record=[]
            for p in tri:
                if p not in lookup:
                    require(p in overrides,"unexpected split vertex")
                    lookup[p]=len(verts);verts.append((p[0],overrides[p],p[1]))
                record.append(lookup[p])
            out.append(record)
    require(set(overrides)<=set(lookup),"inherited points lost")
    v=np.asarray(verts,dtype="<f4");t=np.asarray(out,dtype="<u4")
    bound=max(abs(float(height)-source_plane(h,float(u),float(w)))
              for u,height,w in v if (float(u),float(w)) in overrides)
    require(bound<=MAX_DISPLACEMENT,"stored inherited displacement")
    return (v,t,bound),None


def edge_relation(a,b):
    """Compare exact supported edge intervals. Gaps remain explicit."""
    points=sorted(set(q for edge in (a,b) for span in edge for q in span))
    if not points:
        return "both-empty",0.,0.
    ai=iter(a.items());bi=iter(b.items())
    aa=next(ai,None);bb=next(bi,None)
    shared=0.;unpaired=0.
    for lo,hi in zip(points,points[1:]):
        while aa and aa[0][1]<=lo:
            aa=next(ai,None)
        while bb and bb[0][1]<=lo:
            bb=next(bi,None)
        left=aa is not None and aa[0][0]<=lo and aa[0][1]>=hi
        right=bb is not None and bb[0][0]<=lo and bb[0][1]>=hi
        if left and right:
            # A matching line but different subdivisions is still a seam
            # defect; don't wave through a T-junction.
            if aa!=bb:
                return "incompatible",shared,unpaired
            shared+=hi-lo
        elif left or right:
            unpaired+=hi-lo
    return ("exact" if shared==64 and unpaired==0 else
            "partial" if shared>0 or unpaired>0 else "both-empty"),shared,unpaired


def verify_raw_source_seams(survey):
    # Compare original survey lattice, including no-data sentinels,
    # independent of the eventual mesh footprint.
    edges={};count=0
    for key in sorted(survey.rows):
        h=survey.load(key)
        e=(h[:,0].copy(),h[:,-1].copy(),h[0,:].copy(),h[-1,:].copy())
        for dx,dz,ours,theirs in ((-1,0,0,1),(0,-1,2,3),(1,0,1,0),(0,1,3,2)):
            other=edges.get((key[0]+dx,key[1]+dz))
            if other is not None:
                require(np.array_equal(e[ours],other[theirs]),"survey source seam")
                count+=1
        for dx,dz in ((-1,-1),(-1,1),(1,-1),(1,1)):
            other=edges.get((key[0]+dx,key[1]+dz))
            if other is not None:
                require(e[0 if dx<0 else 1][0 if dz<0 else -1]==
                        other[1 if dx<0 else 0][-1 if dz<0 else 0],"survey source corner")
        edges[key]=e
    return count


def load_parent(root,expected=PARENT_SHA,domain=PARENT_DOMAIN):
    raw,manifest=index_json(root/"extension.json")
    require(sha(raw)==expected and manifest["verticalDatum"]=="NAVD88" and
            manifest["status"]=="candidate-not-active","parent identity")
    rows={}
    for r in manifest["rows"]:
        k=coordinate(r)
        require(k in domain and k not in rows and r["file"]==f"{k[0]}_{k[1]}.adp","parent membership")
        rows[k]=r
    require(set(rows)==domain and manifest["cells"]==len(domain),"parent coverage")
    return rows


def write_payload(file,raw,key,v,t,kind,source,valid_quads,displacement):
    offset=file.tell()
    file.write(raw)
    return dict(x=key[0],z=key[1],status=kind,offset=offset,bytes=len(raw),
                sha256=sha(raw),vertices=len(v),triangles=len(t),
                sourceQuads=valid_quads,maximumInheritedDisplacement=displacement,**source)


def assemble(survey_root,parent_root,out,parent_revision=PARENT_SHA,
             parent_domain=PARENT_DOMAIN,requested=REQUESTED):
    survey_root,parent_root,out=map(Path,(survey_root,parent_root,out))
    require(not out.exists(),"output exists")
    require(parent_domain<=requested,"parent outside region")
    parent=load_parent(parent_root,parent_revision,parent_domain)
    out.parent.mkdir(parents=True,exist_ok=True)
    with Survey(survey_root,requested) as survey, tempfile.TemporaryDirectory(dir=out.parent) as temp:
        require(parent_domain<=set(survey.rows),"missing inherited survey tile")
        source_seams=verify_raw_source_seams(survey)
        stage=Path(temp)/"RegionalMesh"
        stage.mkdir()
        rows=[];edges={};parents={};held=[];summary=Counter()
        with (stage/"mesh.bin").open("wb") as file:
            # Stage immutable predecessor first to extract all inherited
            # boundaries before generating any new neighbouring cell.
            for key in sorted(parent):
                r=parent[key]
                raw=read(parent_root/r["file"],r["bytes"],r["sha256"],MAX_PAYLOAD)
                v,t=decode_mesh(raw,key)
                require(len(v)==r["vertices"] and len(t)==r["triangles"],"parent mesh census")
                sig=mesh_edges(v,t)
                parents[key]=sig;edges[key]=sig
                h=survey.load(key)
                require(source_quads(h).all(),"inherited survey no longer complete")
                rows.append(write_payload(file,raw,key,v,t,"inherited",survey.provenance(key),4096,0.))
                summary.update(inherited=1,triangles=len(t),vertices=len(v))
            for key in sorted(set(survey.rows)-parent_domain):
                h=survey.load(key)
                built,reason=compile_cell(h,inherited_points(key,parents))
                if reason:
                    held.append(dict(x=key[0],z=key[1],reason=reason,**survey.provenance(key)))
                    continue
                v,t,bound=built
                raw=raw_mesh(key,v,t)
                vv,tt=decode_mesh(raw,key)
                require(np.array_equal(v,vv) and np.array_equal(t,tt),"mesh roundtrip")
                quads=int(source_quads(h).sum())
                rows.append(write_payload(file,raw,key,v,t,"survey-plane",survey.provenance(key),quads,bound))
                edges[key]=mesh_edges(v,t)
                summary.update(generated=1,triangles=len(t),vertices=len(v),sourceQuads=quads,
                               partial=int(quads<4096))
            size=file.tell()
        seam_rows=[]
        for key,sig in sorted(edges.items()):
            for dx,dz,side,opposite in ((1,0,"right","left"),(0,1,"top","bottom")):
                neighbor=(key[0]+dx,key[1]+dz)
                if neighbor not in edges:
                    continue
                state,shared,unpaired=edge_relation(sig.segments[side],edges[neighbor].segments[opposite])
                require(state!="incompatible","regional mesh seam "+str((key,neighbor)))
                seam_rows.append(dict(a=list(key),b=list(neighbor),status=state,
                                      sharedMeters=shared,unpairedMeters=unpaired))
                summary["seam-"+state]+=1
        # Report missing tiles separately. Absence never yields geometry.
        absent=sorted(requested-set(survey.rows))
        require(len(rows)+len(held)+len(absent)==len(requested),"regional inventory partition")
        result=dict(schema=SCHEMA,status="terrain-candidate-not-active",verticalDatum="NAVD88",
                    cellMeters=64,sourceSpacingMeters=1,sourceIndexSHA256=survey.revision,
                    sourceParentSHA256=parent_revision,requestedCells=len(requested),
                    indexedSurveyCells=len(survey.rows),geometryCells=len(rows),
                    inheritedCells=len(parent),byteCount=size,rows=rows,held=held,
                    absent=[list(k) for k in absent],sourceSeams=source_seams,
                    seams=seam_rows,summary=dict(summary),runtimeQualifiedCells=[],
                    roadQualifiedCells=[],limitations=[
                    "survey terrain geometry only","no-data quads omitted",
                    "no buildings, road or collision publication","no default activation"])
        raw=json_bytes(result)
        (stage/"regional-mesh.json").write_bytes(raw)
        (stage/"regional-mesh.sha256").write_text(sha(raw)+"\n")
        os.rename(stage,out)
    print("REGIONAL MESH SHA256 "+sha(raw),flush=True)
    print(json.dumps({k:v for k,v in result.items() if k not in ("rows","held","absent","seams")},indent=2),flush=True)
    return result


if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    for key in ("survey","parent","out"):
        p.add_argument(key,type=Path)
    a=p.parse_args()
    assemble(a.survey,a.parent,a.out)
