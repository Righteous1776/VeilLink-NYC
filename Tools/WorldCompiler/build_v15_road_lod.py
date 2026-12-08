"""Pair the already verified grade-safe near roads and coarse far roads.

Only the visual layer may switch. Require the same original source
fragments, material IDs, source area and boundary coverage. Compare
edge heights on the union of both breakpoints. Independently verify
sampled interior height deltas by original source ID, not topmost
overlapping sidewalk/curb. Held cells keep near only.
"""
import argparse
from collections import Counter,defaultdict
import json
from pathlib import Path
import numpy as np
from v15_urban_sources import read_json,read_bytes,sha
from verify_v15_curve_roads import pages,HeightIndex,require
from v15_indexed_road_pages import encode,decode

EDGE_HEIGHT_LIMIT=.0002
INTERIOR_LIMIT=.02
LATTICE=16384
MIN_REDUCTION=.1

def lineage(root,row,ids):
    n=row["triangles"];stem=f"{row['x']}_{row['z']}"
    raw=read_bytes(root/(stem+".source"),n*4,row["sourceIDsSHA256"],16*1024*1024)
    source=np.frombuffer(raw,dtype="<u4")
    ledger=(root/(stem+".json")).read_bytes()
    require(sha(ledger)==row["ledgerSHA256"],"LOD source ledger")
    groups={}
    cursor=0
    for r in json.loads(ledger):
        count=r["count"];end=cursor+count
        require(r["source"] not in groups and r["first"]==cursor and 0<count<=n-cursor and
                np.all(source[cursor:end]==r["source"]) and np.all(ids[cursor:end]==r["id"]),"LOD source span")
        groups[r["source"]]=(cursor,end,r["id"],r["uv"],r["sourceArea"])
        cursor=end
    require(cursor==n,"LOD lineage coverage")
    return groups,source

def boundary_segments(g,src,x,z):
    # Segment key is source fragment + side. Retain all original layers
    # independently instead of reducing over height or material.
    a=np.asarray(g,dtype=np.float64)
    result=defaultdict(list)
    for side,axis,value in ((0,0,x*64),(1,0,x*64+64),(2,2,z*64),(3,2,z*64+64)):
        other=2-axis
        for i,j in ((0,1),(1,2),(2,0)):
            mask=(a[:,i,axis]==value)&(a[:,j,axis]==value)&(a[:,i,other]!=a[:,j,other])
            for k,p,q in zip(src[mask],a[mask,i],a[mask,j]):
                s,t=round(p[other]*LATTICE),round(q[other]*LATTICE)
                if s>t:s,t=t,s;p,q=q,p
                if s==t:raise ValueError("LOD degenerate edge")
                result[(int(k),side)].append((s,t,float(p[1]),float(q[1])))
    return result

def edge_compare(a,b):
    if set(a)!=set(b):return None
    maxdelta=0.
    for key in a:
        A,B=sorted(a[key]),sorted(b[key])
        cuts=sorted({v for s,t,_,_ in A+B for v in (s,t)})
        ia=ib=0
        for s,t in zip(cuts,cuts[1:]):
            while ia<len(A) and A[ia][1]<=s:ia+=1
            while ib<len(B) and B[ib][1]<=s:ib+=1
            p=A[ia] if ia<len(A) and A[ia][0]<=s and A[ia][1]>=t else None
            q=B[ib] if ib<len(B) and B[ib][0]<=s and B[ib][1]>=t else None
            if (p is None)!=(q is None):return None
            if p is None:continue
            for u in (s,t):
                y=p[2]+(p[3]-p[2])*(u-p[0])/(p[1]-p[0])
                z=q[2]+(q[3]-q[2])*(u-q[0])/(q[1]-q[0])
                maxdelta=max(maxdelta,abs(y-z))
                if maxdelta>EDGE_HEIGHT_LIMIT:return None
    return maxdelta

def interior_compare(a,b,groupsA,groupsB):
    maxdelta=0.;probes=0
    # Every source fragment contributes deterministic barycentric samples
    # in both directions; capped at 12 triangles per fragment per direction.
    for key,span in groupsA.items():
        s,t,_,_,_=span;u,v,_,_,_=groupsB[key]
        for one,two in ((a[s:t],b[u:v]),(b[u:v],a[s:t])):
            chosen=one[np.linspace(0,len(one)-1,min(12,len(one)),dtype=int)].astype(np.float64)
            pos=chosen.mean(axis=1)
            y=HeightIndex(two).heights(pos[:,[0,2]])
            d=np.abs(y-pos[:,1])
            if not np.isfinite(d).all() or float(d.max())>INTERIOR_LIMIT:return None
            maxdelta=max(maxdelta,float(d.max()));probes+=len(d)
    return maxdelta,probes

def run(near,far,near_index,out):
    a=read_json(near/"curve-roads.json");b=read_json(far/"curve-roads.json")
    ni=read_json(near_index/"indexed.json")
    for k in ("sourcePilotSHA256","sourceUrbanSHA256","sourceStaticSHA256","sourceMaterialSHA256","sourceAttributesSHA256"):
        require(a[k]==b[k],"LOD immutable source identity")
    require(ni["sourceRoadSHA256"]==sha((near/"curve-roads.json").read_bytes()),"LOD near index parent")
    table=read_json(near/"materials.json")
    require(table==read_json(far/"materials.json"),"LOD material table")
    nearrows={(r["x"],r["z"]):r for r in a["cells"]}
    farrows={(r["x"],r["z"]):r for r in b["cells"]}
    require(len(nearrows)==len(farrows)==81 and set(nearrows)==set(farrows),"LOD extent")
    out.mkdir(parents=True,exist_ok=False)
    idx=out/"Far";idx.mkdir()
    tablebytes=(near_index/"materials.json").read_bytes()
    require(sha(tablebytes)==ni["materialTableSHA256"] and json.loads(tablebytes)==table,"LOD index table")
    (idx/"materials.json").write_bytes(tablebytes)
    results=[];parents=[];rows=[];reasons=Counter()
    total=verts=page_count=oldbytes=newbytes=contacts=0
    for key,r in sorted(nearrows.items()):
        s=farrows[key];x,z=key
        reason=None
        if r["status"]!="classified-candidate" or s["status"]!="classified-candidate":reason="missing-common-geometry"
        elif s["triangles"]>r["triangles"]*(1-MIN_REDUCTION):reason="insufficient-reduction"
        else:
            ga,ma,_=pages(near,r,table);gb,mb,_=pages(far,s,table)
            la,sa=lineage(near,r,ma);lb,sb=lineage(far,s,mb)
            if la.keys()!=lb.keys() or any(la[k][2:]!=lb[k][2:] for k in la):reason="source-lineage-mismatch"
            else:
                edge=edge_compare(boundary_segments(ga,sa,x,z),boundary_segments(gb,sb,x,z))
                if edge is None:reason="edge-coverage-or-height"
                else:
                    interior=interior_compare(ga,gb,la,lb)
                    if interior is None:reason="interior-support-or-height"
        if reason:
            reasons[reason]+=1
            results.append(dict(x=x,z=z,status="near-only",reason=reason))
            parents.append(dict(x=x,z=z,status="review",reason=reason))
            rows.append(dict(x=x,z=z,status="review",reason=reason));continue
        # Derived far manifest restricts publication to accepted cells.
        # Its original source digest remains in the catalogue.
        contact=sum(table[int(m)]["family"]!="curb" for m in mb)
        require(0<contact<=131072,"LOD far contact ABI")
        parents.append(dict(s,contactTriangles=contact))
        page_rows=[];cursor=0
        for i,p in enumerate(s["pages"]):
            n=p["triangles"];stem=p["stem"]
            require(stem==f"{x}_{z}_p{i}" and p["firstTriangle"]==cursor,"LOD page order")
            g=read_bytes(far/(stem+".metal"),n*48,p["geometrySHA256"])
            a0=read_bytes(far/(stem+".uvn"),n*36,p["attributeSHA256"])
            m=read_bytes(far/(stem+".mat"),n*2,p["materialSHA256"])
            raw,k=encode(g,a0,m,x,z,i)
            require(decode(raw,x,z,i)==(g,a0,m,k),"LOD exact far index")
            name=stem+".idx";(idx/name).write_bytes(raw)
            page_rows.append(dict(page=i,file=name,triangles=n,vertices=k,firstTriangle=cursor,bytes=len(raw),sha256=sha(raw),
                                  sourceGeometrySHA256=p["geometrySHA256"],sourceAttributeSHA256=p["attributeSHA256"],
                                  sourceMaterialSHA256=p["materialSHA256"]))
            cursor+=n;verts+=k;page_count+=1;oldbytes+=n*86;newbytes+=len(raw)
        require(cursor==s["triangles"],"LOD far coverage")
        total+=cursor;contacts+=contact
        rows.append(dict(x=x,z=z,status="indexed-candidate",triangles=cursor,sourceGeometrySHA256=s["geometrySHA256"],pages=page_rows))
        results.append(dict(x=x,z=z,status="paired",nearTriangles=r["triangles"],farTriangles=cursor,
                            nearRevision=r["geometrySHA256"],farRevision=s["geometrySHA256"],
                            maxBoundaryDelta=edge,maxSampledInteriorDelta=interior[0],interiorProbes=interior[1],
                            reduction=1-cursor/r["triangles"]))
    accepted=[r for r in results if r["status"]=="paired"]
    require(accepted,"no certified far LOD")
    parent=dict(b,cells=parents,admittedCells=len(accepted),reviewCells=81-len(accepted),triangles=total,
                visualTriangleLimit=262144,sourceOriginalRoadSHA256=sha((far/"curve-roads.json").read_bytes()),
                derivedPurpose="render-only LOD subset; never use this parent as near physics")
    parentbytes=json.dumps(parent,separators=(",",":")).encode()
    (idx/"curve-roads.json").write_bytes(parentbytes)
    im=dict(schema="nyc-v15-indexed-curve-roads.v1",status="candidate-not-active",sourceRoadSHA256=sha(parentbytes),
            materialTableSHA256=sha(tablebytes),cells=rows,triangles=total,vertices=verts,pages=page_count,
            originalRenderBytes=oldbytes,indexedRenderBytes=newbytes)
    ibytes=json.dumps(im,separators=(",",":")).encode()
    (idx/"indexed.json").write_bytes(ibytes)
    report=dict(schema="nyc-v15-road-lod.v1",status="diagnostic-only",
                nearParentSHA256=sha((near/"curve-roads.json").read_bytes()),nearIndexSHA256=sha((near_index/"indexed.json").read_bytes()),
                originalFarParentSHA256=parent["sourceOriginalRoadSHA256"],farParentSHA256=sha(parentbytes),farIndexSHA256=sha(ibytes),
                pairedCells=len(accepted),heldReasons=dict(reasons),nearTriangles=sum(r["nearTriangles"] for r in accepted),
                farTriangles=total,farIndexedBytes=newbytes,maxBoundaryDelta=max(r["maxBoundaryDelta"] for r in accepted),
                maxSampledInteriorDelta=max(r["maxSampledInteriorDelta"] for r in accepted),
                interiorProbes=sum(r["interiorProbes"] for r in accepted),cells=results,
                limitations=["render-only far LOD; near contact remains authoritative","interior error is sampled, not a continuous certificate",
                             "edge comparison covers same-cell variant boundaries; full mixed-cell scene pending","no FPS or production activation"])
    (out/"lod.json").write_text(json.dumps(report,separators=(",",":")))
    print(json.dumps({k:v for k,v in report.items() if k!="cells"}))
if __name__=="__main__":
    p=argparse.ArgumentParser()
    for n in ("near","far","near_index","out"):p.add_argument(n,type=Path)
    a=p.parse_args();run(a.near,a.far,a.near_index,a.out)
