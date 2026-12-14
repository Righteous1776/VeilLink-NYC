"""Audit the source provenance of contact gaps in held local seam probes.

This diagnostic does not modify roads, collision, navigation, ownership,
runtime authority or the shared revision. A missing road contact beneath
an original building footprint is not a request to fill that footprint.
"""
import argparse
from collections import Counter,defaultdict
import json
from pathlib import Path
import re
import numpy as np
import shapely
from shapely.geometry import box
from shapely.strtree import STRtree
from build_v15_primary_terrain_extension import read
from build_v15_primary_ownership import COMPLETE_SHA,EXTENT,require
from build_v15_primary_inner_patch import rows,DELTA_SHA
from build_v15_expanded_world_handoff import OUTER_SHA
from verify_v15_expanded_native import SECOND_REVISION,SECOND_HANDOFF,SECOND_DELTA
from compile_v15_complete_urban import source_pages,get_mask
from v15_urban_sources import sha,read_bytes

PATTERN=re.compile(r"^EXPANDED SEAM CAUSE (-?\d+),(-?\d+) -> (-?\d+),(-?\d+) category=\S+ samples=(\d+) collision=(\d+) contactMissing=(\d+)")
EPS=.001

class Support:
    """Independent barycentric coverage, same tolerance as native groundAt.
    Candidate triangles found by envelope lookup, not arbitrary grid fill.
    """
    def __init__(self,triangles):
        self.xyz=np.asarray(triangles,dtype=np.float64)
        require(self.xyz.ndim==3 and self.xyz.shape[1:]==(3,3) and np.isfinite(self.xyz).all(),"support array")
        self.tree=STRtree(shapely.polygons(self.xyz[:,:,[0,2]]))
    def at(self,points):
        p=np.asarray(points,dtype=np.float64)
        if not len(p):return np.zeros(0,dtype=bool)
        a,b=self.tree.query(shapely.box(p[:,0]-EPS,p[:,1]-EPS,p[:,0]+EPS,p[:,1]+EPS))
        q=self.xyz[b]
        u=q[:,1]-q[:,0];v=q[:,2]-q[:,0]
        w=p[a]-q[:,0][:,[0,2]]
        det=u[:,0]*v[:,2]-u[:,2]*v[:,0]
        require((np.abs(det)>1e-9).all(),"nondegenerate contact")
        l=(w[:,0]*v[:,2]-w[:,1]*v[:,0])/det
        r=(u[:,0]*w[:,1]-u[:,2]*w[:,0])/det
        hit=(l>=-1e-6)&(r>=-1e-6)&(l+r<=1.000001)
        result=np.zeros(len(p),dtype=bool)
        result[a[hit]]=True
        return result

def seam_samples(a,b):
    require(b in ((a[0]+1,a[1]),(a[0],a[1]+1)),"cardinal seam")
    tangent,delta=np.meshgrid(np.arange(2.,62.01,.5),np.arange(-2.,2.01,.25),indexing="ij")
    if a[0]!=b[0]:
        p=np.stack((b[0]*64+delta,a[1]*64+tangent),axis=-1)
    else:
        p=np.stack((a[0]*64+tangent,b[1]*64+delta),axis=-1)
    return p.reshape(-1,2)

def reasons(original,final,inside,near):
    missing=~final
    # Source support and final support use the same physical tolerance.
    # The footprint includes all admitted source geometry, not guessed
    # rectangular building spans.
    return dict(samples=len(final),finalSupported=int(final.sum()),
        finalMissing=int(missing.sum()),
        missingOriginal=int((missing&~original).sum()),
        removedInsideMask=int((missing&original&inside).sum()),
        removedNearMask=int((missing&original&~inside&near).sum()),
        unexplainedOutsideMask=int((missing&original&~inside&~near).sum()),
        finalWithoutSource=int((final&~original).sum()),
        finalInsideMask=int((final&inside&~near).sum()))

def run(world,complete,roads,outer,foundation,first,second,evidence,out):
    m=read(world/"expanded-world.json",SECOND_REVISION)
    h=read(world/"world-handoff.json",SECOND_HANDOFF)
    c=read(complete/"complete.json",COMPLETE_SHA)
    r=read(roads/"curve-roads.json",c["sourceRoadSHA256"])
    o=read(outer/"outer-roads.json",OUTER_SHA)
    f=read(foundation/"foundations.json",c["sourceFoundationSHA256"])
    d=read(first/"foundation-delta.json",DELTA_SHA)
    s=read(second/"foundation-delta.json",SECOND_DELTA)
    require(h["worldRevision"]==SECOND_REVISION and not h["canQualifyParking"] and
            not h["admittedSlots"] and not h["runtimeQualifiedCells"],"diagnostic authority")
    groups={q["id"]:q for q in f["records"]}
    for delta in (d,s):
        for q in delta["records"]:
            if q["status"]=="candidate-delta":
                require(q["id"] not in groups,"duplicate foundation group")
                groups[q["id"]]=dict(q,status="admitted-fixed-level")
    require(len(groups)==131,"source group count")
    current=rows(m);old=rows(r);new=rows(o)
    require(set(old)==EXTENT and set(new)==set(current)-EXTENT and len(current)==110,"projection domain")
    materials=(world/"Roads"/"materials.json").read_bytes()
    require(sha(materials)==c["materialTableSHA256"] and
            json.loads(materials)==json.loads((roads/"materials.json").read_bytes())==
            json.loads((outer/"materials.json").read_bytes()),"material lineage")
    table=json.loads(materials);families=np.asarray([v["family"] for v in table])
    lines=evidence.read_text().splitlines()
    edges={}
    for line in lines:
        q=PATTERN.match(line)
        if not q:continue
        x,z,X,Z,count,coll,missing=map(int,q.groups())
        a,b=(x,z),(X,Z)
        require((a,b) not in edges and a in current and b in current and count==2057,"seam evidence identity")
        edges[a,b]=(coll,missing)
    require(len(edges)==27 and sum(v[1] for v in edges.values())==50016,"held edge evidence census")
    # Group requests by source cell. Load the large source projections
    # once per cell and discard their trees before the next cell.
    requests=defaultdict(list)
    for (a,b),(_,missing) in sorted(edges.items()):
        points=seam_samples(a,b)
        keys=np.floor(points/64).astype(int)
        for key in (a,b):
            selected=(keys==key).all(axis=1)
            requests[key].append(((a,b),points[selected]))
    reports=defaultdict(Counter)
    for key,items in sorted(requests.items()):
        row=current[key];root,source=(roads,old[key]) if key in EXTENT else (outer,new[key])
        require(row["sourceRoadGeometrySHA256"]==source["geometrySHA256"] and
                row["terrainSHA256"]==source["sourceMeshSHA256"],"per-cell projected road provenance")
        before=[]
        for page in source_pages(root,source,table):
            before.append(page.world_xyz(*key)[families[page.materials]!="curb"])
        original=Support(np.concatenate(before))
        raw=read_bytes(world/"Contact"/row["contactFile"],row["contactBytes"],row["contactSHA256"],16*1024*1024)
        final=Support(np.frombuffer(raw,dtype="<f4").reshape(-1,3,3))
        mask=get_mask(groups,row["groupIDs"],key)
        for edge,points in items:
            local=points-np.array(key)*64
            p=shapely.points(local)
            inside=shapely.covers(mask,p)
            near=shapely.dwithin(mask.boundary,p,EPS) if not mask.is_empty else np.zeros(len(p),dtype=bool)
            reports[edge].update(reasons(original.at(points),final.at(points),inside,near))
    totals=Counter()
    records=[]
    for edge,counters in sorted(reports.items()):
        a,b=edge
        require(counters["samples"]==2057 and counters["finalMissing"]==edges[edge][1],"native support parity")
        require(counters["finalMissing"]==sum(counters[q] for q in
                ("missingOriginal","removedInsideMask","removedNearMask","unexplainedOutsideMask")),"gap partition")
        records.append(dict(a=list(a),b=list(b),nativeCollisionSamples=edges[edge][0],**counters))
        totals.update(counters)
    require(totals["samples"]==55539 and totals["finalMissing"]==50016,"gap sample census")
    report=dict(schema="nyc-v15-expanded-contact-provenance.v1",status="diagnostic-only",
        worldRevision=SECOND_REVISION,sourceSeamLogSHA256=sha(evidence.read_bytes()),
        sourceRoadSHA256=c["sourceRoadSHA256"],outerRoadSHA256=OUTER_SHA,foundationDeltaSHA256=SECOND_DELTA,
        edges=len(records),totals=dict(totals),records=records,
        limitations=["sampled contact support only","no geometry modified","no navigation or runtime admission"])
    require(not out.exists(),"audit output exists")
    out.parent.mkdir(parents=True,exist_ok=True)
    raw=json.dumps(report,separators=(",",":"),allow_nan=False).encode();out.write_bytes(raw)
    print("EXPANDED CONTACT PROVENANCE "+json.dumps(dict(totals)))
    print("EXPANDED CONTACT PROVENANCE SHA256 "+sha(raw))

if __name__=="__main__":
    p=argparse.ArgumentParser()
    for k in ("world","complete","roads","outer","foundation","first","second","evidence","output"):
        p.add_argument(k,type=Path)
    a=p.parse_args()
    run(a.world,a.complete,a.roads,a.outer,a.foundation,a.first,a.second,a.evidence,a.output)
