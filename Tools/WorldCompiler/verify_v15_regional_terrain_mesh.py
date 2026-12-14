"""Independent geometry/census verifier for the regional terrain candidate.

A generated triangle must lie wholly inside one original unit-square
source half. Exact horizontal coverage and non-overlap are checked per
half, with source height bounds and all emitted shared edges independently
recomputed. Existing predecessor payloads must remain byte-identical.
"""
import argparse
from collections import Counter, defaultdict
import json
from pathlib import Path
import struct

import numpy as np
import shapely

from build_v15_regional_terrain_mesh import (
    HEADER,MAGIC,SCHEMA,PARENT_SHA,PARENT_DOMAIN,REQUESTED,MAX_PAYLOAD,
    MAX_DISPLACEMENT,Survey,coordinate,digest,read,sha,index_json,
    load_parent,require,source_quads,
)


def inspect_payload(raw,key):
    magic,x,z,n,m=HEADER.unpack_from(raw)
    require((magic,x,z)==(MAGIC,*key),"verifier mesh identity")
    require(0<n<=393216 and 0<m<=131072 and len(raw)==24+(n+m)*12,
            "verifier mesh length")
    v=np.frombuffer(raw,dtype="<f4",offset=24,count=3*n).reshape(n,3).astype(np.float64)
    t=np.frombuffer(raw,dtype="<u4",offset=24+n*12,count=3*m).reshape(m,3)
    require(np.isfinite(v).all() and (t<n).all(),"verifier indices")
    require((v[:,[0,2]]>=0).all() and (v[:,[0,2]]<=64).all(),"verifier extent")
    require(len(np.unique(v[:,[0,2]],axis=0))==n,"duplicate xz vertex")
    require(len(np.unique(t))==n,"unused vertex")
    return v,t


def certify_generated(v,t,h,record):
    points=v[t]
    xz=points[:,:,[0,2]]
    a=xz[:,1]-xz[:,0];b=xz[:,2]-xz[:,0]
    twice=a[:,1]*b[:,0]-a[:,0]*b[:,1]
    require((twice>0).all(),"non-upward triangle")
    # Each triangle centroid identifies the source square and diagonal.
    mid=xz.mean(axis=1)
    ix=np.floor(mid[:,0]).astype(int);iz=np.floor(mid[:,1]).astype(int)
    require(((ix>=0)&(ix<64)&(iz>=0)&(iz<64)).all(),"source square")
    local=xz-np.stack((ix,iz),axis=1)[:,None,:]
    require((local>=0).all() and (local<=1).all(),"triangle crosses source square")
    low=(local[:,:,0]>=local[:,:,1]).all(axis=1)
    high=(local[:,:,0]<=local[:,:,1]).all(axis=1)
    require((low^high).all(),"triangle crosses source diagonal")
    valid=source_quads(h)
    require(valid[iz,ix].all(),"geometry over source no-data")
    ids=(iz*64+ix)*2+high.astype(int)
    areas=np.bincount(ids,weights=twice,minlength=8192)
    expected=np.repeat(valid.ravel(),2).astype(float)
    require(np.array_equal(areas,expected),"source plane exact projected area")
    # An unsplit source half contains exactly one triangle. If a split
    # half contains several, independently check the union area; the area
    # sum alone would not detect an overlap paired with a hole.
    unique,counts=np.unique(ids,return_counts=True)
    for ident in unique[counts>1]:
        polygons=shapely.polygons(xz[ids==ident])
        require(abs(float(shapely.union_all(polygons).area)-.5)<=1e-12,
                "overlapping split source half")
    aa=h[iz,ix].astype(float);bb=h[iz,ix+1].astype(float)
    cc=h[iz+1,ix].astype(float);dd=h[iz+1,ix+1].astype(float)
    u,w=local[:,:,0],local[:,:,1]
    expected_y=np.where(low[:,None],
        aa[:,None]+(bb-aa)[:,None]*u+(dd-bb)[:,None]*w,
        aa[:,None]+(dd-cc)[:,None]*u+(cc-aa)[:,None]*w)/100
    error=np.abs(points[:,:,1]-expected_y)
    border=(xz[:,:,0]==0)|(xz[:,:,0]==64)|(xz[:,:,1]==0)|(xz[:,:,1]==64)
    require((error[~border]<=.001).all(),"interior differs from measured plane")
    require((error<=MAX_DISPLACEMENT).all(),"source displacement bound")
    require(int(valid.sum())==record["sourceQuads"],"source coverage receipt")
    return float(error.max()),int(valid.sum())


def perimeter(v,t):
    # Use index-pair topology instead of the producer's coordinate-edge
    # scan. Shared interior edges must occur twice, never more.
    edges=np.concatenate((t[:,[0,1]],t[:,[1,2]],t[:,[2,0]]))
    pairs,counts=np.unique(np.sort(edges,axis=1),axis=0,return_counts=True)
    require((counts<=2).all(),"nonmanifold terrain edge")
    boundary=pairs[counts==1]
    a,b=v[boundary[:,0]],v[boundary[:,1]]
    out={}
    for name,axis,at in (("left",0,0),("right",0,64),("bottom",2,0),("top",2,64)):
        mask=(a[:,axis]==at)&(b[:,axis]==at)
        tangent=2 if axis==0 else 0
        rows=[]
        for p,q in zip(a[mask],b[mask]):
            if p[tangent]>q[tangent]:
                p,q=q,p
            require(p[tangent]<q[tangent],"collapsed boundary")
            rows.append((float(p[tangent]),float(q[tangent]),float(p[1]),float(q[1])))
        rows.sort()
        for first,second in zip(rows,rows[1:]):
            require(first[1]<=second[0],"boundary overlap")
            if first[1]==second[0]:
                require(first[3]==second[2],"boundary endpoint")
        out[name]=rows
    return out


def compare(a,b):
    # Independent two-pointer interval intersection. Every overlap must
    # have identical segmentation and heights. A one-sided interval is a
    # real missing-coverage edge, not a completed seam.
    i=j=0
    shared=0.
    while i<len(a) and j<len(b):
        p,q=a[i],b[j]
        lo=max(p[0],q[0]);hi=min(p[1],q[1])
        if lo<hi:
            require(p==q,"independent regional seam")
            shared+=hi-lo
        if p[1]<=q[1]:
            i+=1
        if q[1]<=p[1]:
            j+=1
    unmatched=sum(p[1]-p[0] for p in a)+sum(p[1]-p[0] for p in b)-2*shared
    status="exact" if shared==64 and unmatched==0 else "partial" if shared or unmatched else "both-empty"
    return status,shared,unmatched


def verify(survey_root,parent_root,root,expected_parent=PARENT_SHA,
           parent_domain=PARENT_DOMAIN,requested=REQUESTED):
    root,parent_root=Path(root),Path(parent_root)
    raw,m=index_json(root/"regional-mesh.json",16*1024*1024)
    require((root/"regional-mesh.sha256").read_text().strip()==sha(raw),"manifest checksum")
    require(m["schema"]==SCHEMA and m["status"]=="terrain-candidate-not-active" and
            m["verticalDatum"]=="NAVD88" and m["cellMeters"]==64 and m["sourceSpacingMeters"]==1 and
            m["sourceParentSHA256"]==expected_parent and not m["runtimeQualifiedCells"] and
            not m["roadQualifiedCells"],"candidate authority")
    parent=load_parent(parent_root,expected_parent,parent_domain)
    mesh=root/"mesh.bin"
    require(mesh.stat().st_size==m["byteCount"],"mesh file extent")
    records={};edges={};counts=Counter();maximum=0.;offset=0
    with Survey(survey_root,requested) as survey,mesh.open("rb") as file:
        require(survey.revision==m["sourceIndexSHA256"] and
                m["indexedSurveyCells"]==len(survey.rows) and m["requestedCells"]==len(requested),
                "survey receipt")
        for r in m["rows"]:
            k=coordinate(r)
            require(k not in records and k in survey.rows and r["offset"]==offset and
                    0<r["bytes"]<=MAX_PAYLOAD and digest(r["sha256"]),"mesh row")
            data=file.read(r["bytes"])
            require(len(data)==r["bytes"] and sha(data)==r["sha256"],"mesh record integrity")
            offset+=len(data)
            v,t=inspect_payload(data,k)
            require(len(v)==r["vertices"] and len(t)==r["triangles"],"mesh row counts")
            require(all(r[name]==value for name,value in survey.provenance(k).items()),"survey provenance")
            h=survey.load(k)
            if k in parent:
                old=parent[k]
                require(r["status"]=="inherited" and data==read(parent_root/old["file"],old["bytes"],
                        old["sha256"],MAX_PAYLOAD),"inherited bytes changed")
                counts["inherited"]+=1
            else:
                require(r["status"]=="survey-plane","generated status")
                err,quads=certify_generated(v,t,h,r)
                maximum=max(maximum,err)
                counts.update(generated=1,sourceQuads=quads,partial=int(quads<4096))
            counts.update(vertices=len(v),triangles=len(t))
            edges[k]=perimeter(v,t);records[k]=r
        require(not file.read(1) and offset==m["byteCount"],"mesh trailing bytes")
        held={}
        for r in m["held"]:
            k=coordinate(r)
            require(k in survey.rows and k not in records and k not in held and k not in parent,
                    "held membership")
            require(r["reason"] in ("no-complete-source-quad","inherited-edge-missing-source",
                    "inherited-edge-displacement","inherited-node-not-in-mesh"),"held reason")
            require(all(r[name]==value for name,value in survey.provenance(k).items()),"held provenance")
            if r["reason"]=="no-complete-source-quad":
                require(not source_quads(survey.load(k)).any(),"held source quads")
            held[k]=r
        absent={tuple(k) for k in m["absent"]}
        require(absent==requested-set(survey.rows) and len(absent)==len(m["absent"]) and
                set(records)|set(held)==set(survey.rows),"coverage partition")
    expected_seams={}
    for (x,z),e in sorted(edges.items()):
        for dx,dz,side,other in ((1,0,"right","left"),(0,1,"top","bottom")):
            key=(x+dx,z+dz)
            if key not in edges:
                continue
            status,shared,unmatched=compare(e[side],edges[key][other])
            expected_seams[((x,z),key)]=(status,shared,unmatched)
            counts["seam-"+status]+=1
    actual={}
    for r in m["seams"]:
        key=(tuple(r["a"]),tuple(r["b"]))
        require(key not in actual,"duplicate seam row")
        actual[key]=(r["status"],r["sharedMeters"],r["unpairedMeters"])
    require(actual==expected_seams,"seam receipt mismatch")
    require(dict(counts)==m["summary"] and len(records)==m["geometryCells"] and
            counts["inherited"]==m["inheritedCells"]==len(parent),"manifest census")
    result=dict(schema="nyc-v15-regional-terrain-verification.v1",status="terrain-only-verified",
                sourceMeshSHA256=sha(raw),geometryCells=len(records),heldCells=len(held),
                absentCells=len(absent),maximumSourceDisplacement=maximum,
                verifiedSeams=len(actual),summary=dict(counts),runtimeQualifiedCells=[])
    print(json.dumps(result,indent=2),flush=True)
    return result


if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    for name in ("survey","parent","mesh","receipt"):
        p.add_argument(name,type=Path)
    a=p.parse_args()
    result=verify(a.survey,a.parent,a.mesh)
    a.receipt.write_text(json.dumps(result,indent=2)+"\n")
