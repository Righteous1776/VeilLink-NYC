#!/usr/bin/env python3
"""R96 bridge landing source intake. Evidence only; never emits runtime leases.

Exact R95 candidate and retained V8 source bytes are pinned independently.
Four small surveyed DEM windows use the original NYC affine and NAVD88
acquisition, not a re-centred pilot or fake zero-height landing.
"""
from __future__ import annotations
import argparse
import bisect
from collections import Counter
from dataclasses import dataclass
import hashlib
import json
import math
from pathlib import Path
import struct

from v15_regional_page_storage import bounded, parse_json, need, sha
from pack_v15_elevation import HEADER, MISSING

BRIDGE_PINS = {
    "bridge-repair-plan.json": "9255888c11da5cfd2324b6310060b8322bf4a67cdda0b2e2a8da4b509812be89",
    "bridge-repair-receipt.json": "7a19f1e63d579e12170738c28baa188ae8add5e5e8386e31de6a5608760c4900",
    "bridge-contact-evidence.json": "9f40c85bea237422606133c2cfcd5f6bc6759d4dad0dd9ac71048a430db77a63",
    "bridge-repair-contact-fixture.txt": "207a707ee3eec57bf218194a5566178b1e7a81d07a789a4f83fb1a5e48183087",
}
SOURCE_PINS = {
    "world-lines.index.json": "007d0282c39d8091b4044674b1dac8c665f44737ffe6958c98d2fdcbfc874381",
    "world-lines.bin": "0e581c9643e2f61201146698058497dd88fa7f409bb9cad0362ba50a8fbd14c3",
    "world-static.index.json": "0e091c810e236238d26bf1e10a2741d433f7d91817fb3fadcc75855272874078",
    "world-static.bin": "9e250ad9df8f09d21c7c22cbdb5fc83332cd85ff83a4140b9b8491c34c2218b6",
    "world-static.materials.bin": "105088ad5c7479e10beffc215b69eef63675bd81fb97e725d105f47c020c7649",
    "world-static.attributes.bin": "c8cd1873b1270afb0eb59bb82fdf8fed2882699e15668ef1890fb461c083a730",
    "world-massing.index.json": "d1e37fe438ad86477f3e07d18afc65e1910376014dc0d479c804851eb90bb2e9",
    "world-massing.bin": "bc8ebcdac956814e853dc72677480abd8b871bc71510843c5ca23dab0dc9da65",
    "landmark-collision-manhattan.json": "08b98614773bf64fea3ccfa29662b5fa980f8a2ac60acda53a2f21f2ba563295",
    "landmark-collision-outer.json": "3b99af3578958a032cf7ed372a24550501743e38710843b66b54ea7cbeba69bc",
    "wall-fixture-collision.json": "061e1eec9ed8efd3f0416cb85a0344ca4cb7fc439186ded5199511333509480a",
    "street-fixture-collision.json": "f9e4e9c03be71633c316061e9832b57aefbacf3e7cfcf2d03c618d31ca0da846",
}
RETAINED_SURVEY_ARTIFACT = 17817356966
RETAINED_SURVEY_PINS = {
    "brooklyn-end": {
        "sourceReceiptSHA256": "1a4f97e5b50da1d5e340148adab344b17d3229de69df4268e0aa1f7bef12e0ab",
        "indexSHA256": "658f957b946f999287f39bf28e8d2831a2f43d9b42f784174aed037f2b997ac7",
        "mosaicSHA256": "df8340fb7111aad5c70c2a1d79c93e11a1ae9aa9c0f68b33ec50f37836096833",
        "catalogSHA256": "4d0c872df700311659888aec45ea607701254da89fbe14f1cc4b1f347affb97b"
    },
    "brooklyn-start": {
        "sourceReceiptSHA256": "67d9f90a289ab39e6fa116d906018ebca9561296533cc22ee4dee0b9b3920469",
        "indexSHA256": "978e062eb1ac4b1f16b30424d9f6d5b23a4eec4e01461e9ec22cd53a5de97272",
        "mosaicSHA256": "18dbcc5f3505c7217322ac3ed489622064c7de8d629955906743c8c64fec8fc9",
        "catalogSHA256": "4d0c872df700311659888aec45ea607701254da89fbe14f1cc4b1f347affb97b"
    },
    "verrazzano-end": {
        "sourceReceiptSHA256": "dfedc222cb04821da30841e5a19279a8d31eeb7761010b24746b9f6fc7bde4a0",
        "indexSHA256": "a8cc8ae146a426eacba8365fd62bde4947789c8114db6b0bfd2b9ab46db86b54",
        "mosaicSHA256": "05904a7e8583e2c096c002236426a11e7b4faf519c24bce3e2da05d735afb366",
        "catalogSHA256": "4d0c872df700311659888aec45ea607701254da89fbe14f1cc4b1f347affb97b"
    },
    "verrazzano-start": {
        "sourceReceiptSHA256": "70784bdeb9c949c795174035d4a85c3c51eb54154157ab8f8054ffd8118186f9",
        "indexSHA256": "fde79c2e285a72924510275328d4760b6886d0da2bbc3100b9d2f2d2de31c8f8",
        "mosaicSHA256": "c2aeeccd60e558c7deacbf559056328c703d45c6e1e0c987fcb7166e79362ba7",
        "catalogSHA256": "4d0c872df700311659888aec45ea607701254da89fbe14f1cc4b1f347affb97b"
    }
}
CANDIDATE = "6a9e051b5653b1514819bdeba3279237bf009f7603625a6f52e866bcabddb86b"
CELL = 64
OUTSIDE = 32.0
EXTRA_INSIDE = 32.0
HALO = 8.0
MAX_CELLS = 128
EPS = 1e-6
ROAD_FAMILIES = {"road-surface", "sidewalk", "curb"}
MASSING = struct.Struct("<II8fIf")
TRIANGLE = struct.Struct("<12f")
LINE = struct.Struct("<IIII4d")
ROAD_RADIUS = 128.
IDS = ("brooklyn-start", "brooklyn-end", "verrazzano-start", "verrazzano-end")


def canonical(value):
    return json.dumps(value, sort_keys=True, separators=(",", ":"), allow_nan=False).encode()


def out_json(path, value):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("xb") as stream:
        stream.write(canonical(value)+b"\n")


def pin_read(root, name, pins, maximum=64*1024*1024):
    return bounded(Path(root)/name, maximum, pins[name])


def finite(*values):
    return all(type(v) in (int, float) and math.isfinite(v) for v in values)


@dataclass(frozen=True)
class Landing:
    name: str
    origin: tuple
    direction: tuple
    width: float
    inner: float
    stations: tuple

    def local(self, x, z):
        dx, dz = x-self.origin[0], z-self.origin[1]
        u, v = self.direction
        return dx*u+dz*v, -dx*v+dz*u

    def world(self, s, lateral):
        u,v = self.direction
        return self.origin[0]+u*s-v*lateral, self.origin[1]+v*s+u*lateral

    def height(self, s):
        if s < -EPS or s > self.stations[-1][0]+EPS:
            return None
        keys = [p[0] for p in self.stations]
        i = max(0, min(len(keys)-2, bisect.bisect_right(keys, s)-1))
        a,b = self.stations[i:i+2]
        return a[1]+(b[1]-a[1])*(max(a[0],min(b[0],s))-a[0])/(b[0]-a[0])

    @property
    def window(self):
        points = [self.world(s,l) for s in (-OUTSIDE,self.inner)
                  for l in (-self.width/2,self.width/2)]
        low = [math.floor((min(p[k] for p in points)-HALO)/CELL) for k in (0,1)]
        high = [math.floor((max(p[k] for p in points)+HALO)/CELL) for k in (0,1)]
        count = [high[k]-low[k]+1 for k in (0,1)]
        need(count[0]*count[1]<=MAX_CELLS,"landing window budget")
        return (*low,*count)

    def cells(self):
        x,z,nx,nz = self.window
        return {(i,j) for i in range(x,x+nx) for j in range(z,z+nz)}

    def summary(self):
        return dict(id=self.name, origin=list(self.origin), inward=list(self.direction),
                    width=self.width, innerMeters=self.inner, outerMeters=OUTSIDE,
                    worldCells=list(self.window), cells=len(self.cells()),
                    regionalOverlapCells=len(self.cells() & {(x,z) for x in range(-24,24)
                                                            for z in range(-24,24)}))


def load_landings(root, pins=BRIDGE_PINS):
    plan, receipt, evidence = [parse_json(pin_read(root,n,pins)) for n in
        ("bridge-repair-plan.json","bridge-repair-receipt.json","bridge-contact-evidence.json")]
    pin_read(root,"bridge-repair-contact-fixture.txt",pins)
    need(plan["schema"]=="nyc-bridge-repair-candidate.v1" and
         receipt["schema"]=="nyc-bridge-repair-receipt.v1" and
         plan["admission"]==receipt["admission"]=="held-not-shipping" and
         evidence["schema"]=="nyc-bridge-contact-evidence.v1" and
         evidence["visualParity"]=="exact-fragment-records" and
         evidence["visualSHA256"]==receipt["candidateSourceSHA256"]==CANDIDATE and
         receipt["evidenceSHA256"]==pins["bridge-contact-evidence.json"] and
         receipt["fixtureSHA256"]==pins["bridge-repair-contact-fixture.txt"] and
         receipt["contactCount"]==4334 and receipt["cells"]==128,
         "candidate identity")
    need(len(plan["plan"])==2 and {p["id"] for p in plan["plan"]}=={"brooklyn","verrazzano"},
         "candidate target census")
    bridges = {b["id"]:b for b in evidence["bridges"]}
    need(len(bridges)==len(evidence["bridges"])==6,"bridge census")
    result = {}
    for p in plan["plan"]:
        b = bridges[p["id"]]
        spec = p["candidate"]
        a,c = tuple(b["start"]),tuple(b["end"])
        need(a==(spec["a"]["x"],0,spec["a"]["z"]) and
             c==(spec["b"]["x"],0,spec["b"]["z"]) and
             finite(*a,*c,b["width"]) and 10<=b["width"]<=80 and
             b["width"]==spec["width"] and 12<=b["segments"]<=2000 and
             len(b["parts"])==b["segments"],"exact endpoint/width")
        for side in ("start","end"):
            start,end = (a,c) if side=="start" else (c,a)
            length = math.hypot(end[0]-start[0],end[2]-start[2])
            need(100<length<10000 and abs(length-p["candidateLength"])<EPS,"bridge length")
            direction=((end[0]-start[0])/length,(end[2]-start[2])/length)
            ext = p["extensionStart" if side=="start" else "extensionEnd"]
            need(finite(ext) and 0<=ext<=600,"extension extent")
            inner=ext+EXTRA_INSIDE
            probe=Landing(p["id"]+"-"+side,(start[0],start[2]),direction,b["width"],inner,())
            rows=[]
            parts=b["parts"] if side=="start" else list(reversed(b["parts"]))
            for i,part in enumerate(parts):
                need(part["segment"]==(i if side=="start" else len(parts)-1-i) and
                     len(part["triangles"])==2,"segment ordering")
                points=[(probe.local(x,z),y) for t in part["triangles"] for x,y,z in t["tri"]]
                need(len(points)==6 and all(finite(*q,y) for q,y in points),"segment points")
                lo=min(q[0] for q,y in points); hi=max(q[0] for q,y in points)
                need(0.1<hi-lo<10,"segment station spacing")
                pair=[]
                for s in (lo,hi):
                    edge=[(q[1],y) for q,y in points if abs(q[0]-s)<EPS]
                    need(len(edge)>=2 and abs(min(l for l,y in edge)+probe.width/2)<EPS and
                         abs(max(l for l,y in edge)-probe.width/2)<EPS and
                         max(y for l,y in edge)-min(y for l,y in edge)<EPS,"station exact edge")
                    pair.append((s,edge[0][1]))
                if rows:
                    need(all(abs(x-y)<EPS for x,y in zip(rows[-1],pair[0])),"shared station")
                else:
                    need(abs(pair[0][0])<EPS and abs(pair[0][1])<EPS,"terminal station")
                    rows.append((0.,pair[0][1]))
                need(abs(pair[1][1]-pair[0][1])/(hi-lo)<=.200001,"source grade")
                rows.append(pair[1])
                if hi>=inner:
                    break
            need(rows[-1][0]>=inner,"approach station coverage")
            result[probe.name]=Landing(probe.name,probe.origin,probe.direction,probe.width,inner,tuple(rows))
    need(set(result)==set(IDS),"landing identity")
    return result


def clips(poly, axis, edge, sign):
    """Sutherland-Hodgman in landing coordinates; preserves Y if present."""
    if not poly:
        return []
    out=[]
    p=poly[-1]; d=(p[axis]-edge)*sign
    for q in poly:
        e=(q[axis]-edge)*sign
        if (d>=-EPS)!=(e>=-EPS):
            # Clip to the actual plane, not the tolerance boundary.
            t=max(0.,min(1.,d/(d-e)))
            out.append(tuple(a+(b-a)*t for a,b in zip(p,q)))
        if e>=-EPS:
            out.append(q)
        p,d=q,e
    return out


def clip_corridor(poly, landing):
    for axis,edge,sign in ((0,-OUTSIDE,1),(0,landing.inner,-1),
                           (1,-landing.width/2,1),(1,landing.width/2,-1)):
        poly=clips(poly,axis,edge,sign)
    return poly


def projected_height(triangle,s,l):
    (a,b,c)=triangle
    den=(b[1]-c[1])*(a[0]-c[0])+(c[0]-b[0])*(a[1]-c[1])
    if abs(den)<1e-10:
        return None
    u=((b[1]-c[1])*(s-c[0])+(c[0]-b[0])*(l-c[1]))/den
    v=((c[1]-a[1])*(s-c[0])+(a[0]-c[0])*(l-c[1]))/den
    w=1-u-v
    if min(u,v,w)<-1e-7:
        return None
    return u*a[2]+v*b[2]+w*c[2]


def box_polygon(x,z,w,d,ry):
    co,si=math.cos(ry),math.sin(ry)
    return [(x+co*a+si*b,z-si*a+co*b)
            for a,b in ((-w/2,-d/2),(w/2,-d/2),(w/2,d/2),(-w/2,d/2))]


def pinned_chunks(index, data, schema):
    need(index["schema"]==schema and index["cellMeters"]==CELL and
         index["recordBytes"]==48 and index["bytes"]==len(data)==index["fragments"]*48 and
         index["binarySHA256"]==sha(data),"pack identity")
    seen={}; offset=0
    for row in index["chunks"]:
        x,z,n=row["x"],row["z"],row["count"]
        need(type(x) is int and type(z) is int and -10000<=x<=10000 and -10000<=z<=10000 and
             type(n) is int and 0<n<=21845 and row["offset"]==offset and
             row["bytes"]==n*48 and offset+n*48<=len(data) and (x,z) not in seen,"pack span")
        seen[x,z]=row
        offset+=n*48
    need(offset==len(data),"complete pack spans")
    return seen


def nearest_on_line(a,b):
    dx,dz=b[0]-a[0],b[1]-a[1]
    length2=dx*dx+dz*dz
    if length2<=1e-14:
        return None
    t=max(0.,min(1.,-(a[0]*dx+a[1]*dz)/length2))
    p=a[0]+t*dx,a[1]+t*dz
    return math.hypot(*p),p,abs(dx)/math.sqrt(length2)


class StaticSource:
    def __init__(self,root,pins=SOURCE_PINS):
        self.pins=pins
        self.index=parse_json(pin_read(root,"world-static.index.json",pins))
        self.data=pin_read(root,"world-static.bin",pins)
        self.materials=pin_read(root,"world-static.materials.bin",pins)
        attrs=pin_read(root,"world-static.attributes.bin",pins)
        n=self.index["fragments"]
        need(len(self.materials)==n*2 and len(attrs)==n*36 and
             self.index["materialProtocol"]["sha256"]==sha(self.materials) and
             self.index["attributeProtocol"]["sha256"]==sha(attrs),"static sidecar joins")
        self.table=self.index["materialProtocol"]["materials"]
        self.chunks=pinned_chunks(self.index,self.data,"nyc-native-static.v1")
        self.mindex=parse_json(pin_read(root,"world-massing.index.json",pins))
        self.mdata=pin_read(root,"world-massing.bin",pins)
        self.mchunks=pinned_chunks(self.mindex,self.mdata,"nyc-native-massing.v2")
        self.lindex=parse_json(pin_read(root,"world-lines.index.json",pins))
        self.ldata=pin_read(root,"world-lines.bin",pins)
        self.lchunks=pinned_chunks(self.lindex,self.ldata,"nyc-native-lines.v1")
        self.line_sources=self.lindex["sources"]
        need(self.lindex["sourceSHA256"]=="ab825a1008a7d0bf3dfe4d5bcb731e05347b846a1236fe63e4c3fb0ea028e014" and
             len(self.line_sources)==self.lindex["sourceCount"] and
             all(r["id"]==i for i,r in enumerate(self.line_sources)) and
             self.lindex["frame"]==self.mindex["frame"],"geographic line frame")
        self.obstacles=[]
        for name in ("landmark-collision-manhattan","landmark-collision-outer",
                     "wall-fixture-collision","street-fixture-collision"):
            j=parse_json(pin_read(root,name+".json",pins))
            for i,r in enumerate(j["rows"]):
                coords=tuple(r[k] for k in ("minX","maxX","minY","maxY","minZ","maxZ"))
                need(finite(*coords) and all(coords[a]<=coords[a+1] for a in (0,2,4)),"obstacle extent")
                self.obstacles.append((name,i,coords))

    def road_faces(self,landing):
        result=[]; seen=0
        for key in sorted(landing.cells()):
            row=self.chunks.get(key)
            if row is None:
                continue
            ox,oz=(v*CELL for v in key)
            off,n=row["offset"],row["count"]
            raw=self.data[off:off+n*48]
            need(sha(raw)==row["sha256"],"static cell hash")
            first=off//48
            mids=self.materials[first*2:(first+n)*2]
            need(sha(mids)==row["materialSHA256"],"material cell hash")
            i=0
            for scope,count in row["scopeRuns"]:
                need(type(count) is int and count>0 and i+count<=n,"scope span")
                for k in range(i,i+count):
                    mid=struct.unpack_from("<H",mids,k*2)[0]
                    need(mid<len(self.table),"material ID")
                    family=self.table[mid]["family"]
                    if scope!="ground" or family not in ROAD_FAMILIES:
                        continue
                    v=TRIANGLE.unpack_from(raw,k*48)
                    t=[(*landing.local(v[j]+ox,v[j+2]+oz),v[j+1]) for j in (0,4,8)]
                    need(finite(*v) and all(0<=v[j]<=64 and 0<=v[j+2]<=64 for j in (0,4,8)),
                         "local triangle extent")
                    # Same elevation bound as established classified road compiler.
                    if any(not -.1<=q[2]<=.5 for q in t):
                        continue
                    if clip_corridor(t,landing):
                        result.append((family,first+k,t))
                i+=count
            need(i==n,"scope census")
            seen+=1
        return result,seen

    def massing_boxes(self,landing):
        used={}; counts=self.mindex["counts"]
        for key in sorted(landing.cells()):
            row=self.mchunks.get(key)
            if row is None:
                continue
            off,n=row["offset"],row["count"]
            raw=self.mdata[off:off+n*48]
            need(sha(raw)==row["sha256"],"massing cell hash")
            for i in range(n):
                blob=raw[i*48:(i+1)*48]
                ident,mat,x,y,z,w,h,d,ry,tone,faces,seed=MASSING.unpack(blob)
                need(0<=ident<self.mindex["sourceCount"] and 0<=mat<=6 and
                     finite(x,y,z,w,h,d,ry,tone,seed) and min(w,h,d)>0,"massing record")
                if ident in used:
                    need(used[ident]==blob,"massing duplicate identity")
                    continue
                used[ident]=blob
        out=[]
        for ident,raw in sorted(used.items()):
            _,mat,x,y,z,w,h,d,ry,*_=MASSING.unpack(raw)
            building=ident<counts["building"]
            need(building or mat==6,"massing road identity")
            poly=[landing.local(a,b) for a,b in box_polygon(x,z,w,d,ry)]
            clipped=clip_corridor(poly,landing)
            if clipped:
                out.append(("building" if building else "preview-road",ident,clipped,y-h/2,y+h/2))
        return out,len(used)

    def road_lines(self,landing):
        # A complete radius query over every intersecting cell, not just the
        # portion of the approach that happens to have classified triangles.
        # Centreline hits do NOT authorize a surface, grade, lane or ownership.
        ox,oz=landing.origin
        xs=range(math.floor((ox-ROAD_RADIUS)/CELL), math.floor((ox+ROAD_RADIUS)/CELL)+1)
        zs=range(math.floor((oz-ROAD_RADIUS)/CELL), math.floor((oz+ROAD_RADIUS)/CELL)+1)
        found={};cells=0
        for key in sorted((x,z) for x in xs for z in zs):
            row=self.lchunks.get(key)
            if row is None:
                continue
            off,n=row["offset"],row["count"]
            raw=self.ldata[off:off+n*48]
            need(sha(raw)==row["sha256"],"line cell hash")
            cells+=1
            for i in range(n):
                kind,ident,segment,reserved,x,z,X,Z=LINE.unpack_from(raw,i*48)
                need(1<=kind<=4 and ident<len(self.line_sources) and reserved==0 and
                     finite(x,z,X,Z) and all(0<=q<=CELL for q in (x,z,X,Z)),"line identity")
                if kind!=1:
                    continue
                src=self.line_sources[ident]
                need(src["kind"]=="road","road line source ID")
                a=landing.local(x+key[0]*CELL,z+key[1]*CELL)
                b=landing.local(X+key[0]*CELL,Z+key[1]*CELL)
                hit=nearest_on_line(a,b)
                if hit is None or hit[0]>ROAD_RADIUS:
                    continue
                distance,point,alignment=hit
                candidate=dict(source=ident,name=src["name"],segment=segment,
                               distanceMeters=distance,station=point[0],lateral=point[1],
                               absoluteTangentAlignment=alignment)
                previous=found.get(ident)
                if previous is None or distance<previous["distanceMeters"]:
                    found[ident]=candidate
        order=sorted(found.values(),key=lambda r:(r["distanceMeters"],r["source"]))
        return dict(radiusMeters=ROAD_RADIUS,sourceCells=cells,distinctRoadSources=len(order),
                    nearest=order[:16],status="geographic-centerline-only-not-road-authority")

    def collision_boxes(self,landing):
        result=[]
        for kind,i,(x0,x1,y0,y1,z0,z1) in self.obstacles:
            poly=[landing.local(x,z) for x,z in ((x0,z0),(x1,z0),(x1,z1),(x0,z1))]
            clipped=clip_corridor(poly,landing)
            if clipped:
                result.append((kind,i,clipped,y0,y1))
        return result


def obstruction_record(landing,item):
    kind,ident,poly,y0,y1=item
    lo,hi=min(p[0] for p in poly),max(p[0] for p in poly)
    inside=hi>=0
    # Conservative range across exact source station breakpoints.
    sample=[max(0.,lo),max(0.,hi)]+[s for s,y in landing.stations if lo<=s<=hi]
    heights=[landing.height(s) for s in sample if 0<=s<=landing.inner+EPS]
    heights=[y for y in heights if y is not None]
    possible=inside and bool(heights) and y1>=min(heights)-2.2 and y0<=max(heights)+4.
    return dict(kind=kind,id=ident,station=[lo,hi],lateral=[min(p[1] for p in poly),max(p[1] for p in poly)],
                sourceY=[y0,y1],deckEnvelopePotential=possible,
                outsideLandingPotential=lo<0)


def static_report(source,landing):
    faces,seen=source.road_faces(landing)
    boxes,records=source.massing_boxes(landing)
    props=source.collision_boxes(landing)
    hits=[]
    # Exterior landing raster, not merely nearest centreline distance.
    for s in (-24.,-16.,-8.,-2.,0.):
        for frac in (-.45,-.25,0.,.25,.45):
            l=landing.width*frac
            matches=[(family,ident,y) for family,ident,t in faces
                     if (y:=projected_height(t,s,l)) is not None]
            hits.append(dict(station=s,lateral=l,matchFamilies=sorted({m[0] for m in matches}),
                             matchIDs=sorted(m[1] for m in matches),
                             previewRoad=any(projected_point_in_convex(p,s,l) for kind,ident,p,y0,y1 in boxes
                                             if kind=="preview-road")))
    obstacle=[obstruction_record(landing,item) for item in boxes+props if item[0]!="preview-road"]
    return dict(sourceStaticCells=seen,sourceMassingRecords=records,
                classifiedFaces=dict(Counter(t[0] for t in faces)),
                landingProbes=hits,roadProbeHits=sum("road-surface" in h["matchFamilies"] for h in hits),
                sidewalkProbeHits=sum("sidewalk" in h["matchFamilies"] for h in hits),
                previewRoadProbeHits=sum(h["previewRoad"] for h in hits),
                geographicRoadLines=source.road_lines(landing),
                overlapObjects=obstacle,
                possibleDeckObstructions=sum(o["deckEnvelopePotential"] for o in obstacle),
                outsideObstructions=sum(o["outsideLandingPotential"] for o in obstacle),
                clearanceStatus="retained-source-screen-only-not-complete-city-coverage")


def projected_point_in_convex(poly,x,z):
    if len(poly)<3:
        return False
    signs=[(b[0]-a[0])*(z-a[1])-(b[1]-a[1])*(x-a[0]) for a,b in zip(poly,poly[1:]+poly[:1])]
    return (min(signs)>=-EPS or max(signs)<=EPS) and max(map(abs,signs))>EPS


class Survey:
    """Authenticate every retained one-metre tile and reconstruct mosaic hash."""
    def __init__(self,root,landing):
        root=Path(root)
        source_bytes=bounded(root/"source-receipt.json",1024*1024)
        source=parse_json(source_bytes)
        x,z,nx,nz=landing.window
        need(source["worldCells"]==list(landing.window) and source["spacing"]==1 and
             source["verticalDatum"]=="NAVD88" and source["horizontalEPSG"]==6539 and
             source["sourceUnits"]=="us-ft" and source["status"]=="candidate-not-approved-for-world-activation",
             "survey receipt identity")
        # Keep source catalogue itself beside the windows. A SHA field without
        # the acquired catalogue is insufficient for replay.
        catalog=bounded(root/"catalog.json",8*1024*1024,source["catalogSHA256"])
        cat=parse_json(catalog)
        src={r["id"]:r["assets"]["data"]["href"] for r in cat["features"]}
        need(0<len(source["windows"])<=12 and len(src)==len(cat["features"]),"catalog/window census")
        window_ids=set()
        for w in source["windows"]:
            from v15_regional_page_storage import valid_digest
            need(w["id"] not in window_ids and src.get(w["id"])==w["url"] and
                 w["url"].startswith("https://noaa-nos-coastal-lidar-pds.s3.amazonaws.com/dem/NYC_topobathy_BE_DEM_2017_9307/") and
                 valid_digest(w["windowSamplesSHA256"]) and len(w["window"])==4 and
                 all(type(a) is int and a>=0 for a in w["window"]) and
                 0<w["window"][2]*w["window"][3]<=36_000_000 and
                 len(w["transform"])==6 and finite(*w["transform"]),"source window receipt")
            window_ids.add(w["id"])
        idx_raw=bounded(root/"index.json",4*1024*1024)
        idx=parse_json(idx_raw)
        binary=bounded(root/"height.bin",MAX_CELLS*(24+65*65*4))
        need(idx["format"]=="NYCELEV-PACK1" and idx["spacing"]==1 and idx["verticalDatum"]=="NAVD88"
             and len(binary)==idx["byteCount"] and 0<len(idx["tiles"])<=nx*nz,"survey index")
        source_pin=sha(canonical(source))
        self.nodes={}
        seen=set(); offset=0
        for row in idx["tiles"]:
            k=row["x"],row["z"]
            need(k not in seen and k in landing.cells() and row["offset"]==offset and
                 row["length"]==24+65*65*4 and row["sourceSHA256"]==source_pin and
                 row["source"]=="NOAA-9307-window-manifest","survey tile join")
            data=binary[offset:offset+row["length"]]
            need(sha(data)==row["sha256"] and HEADER.unpack_from(data)==(b"NYCELEV1",*k,1,65),
                 "survey tile integrity")
            values=struct.unpack_from("<4225i",data,24)
            need(any(v!=MISSING for v in values),"empty present tile")
            for j in range(65):
                for i in range(65):
                    key=(k[0]*64+i,k[1]*64+j)
                    v=values[j*65+i]
                    need(v==MISSING or abs(v)<=1000000,"survey value extent")
                    need(key not in self.nodes or self.nodes[key]==v,"survey shared node mismatch")
                    self.nodes[key]=v
            seen.add(k);offset+=len(data)
        need(offset==len(binary),"survey span census")
        # Absent tiles contain only no-data. Recreate exact mosaic, including
        # missing samples and shared corners; never fill unknown values.
        dig=hashlib.sha256(); valid=0; lo=math.inf;hi=-math.inf
        for j in range(z*64,(z+nz)*64+1):
            row=[self.nodes.get((i,j),MISSING) for i in range(x*64,(x+nx)*64+1)]
            dig.update(struct.pack("<"+"i"*len(row),*row))
            known=[v for v in row if v!=MISSING]
            if known:
                valid+=len(known);lo=min(lo,min(known));hi=max(hi,max(known))
        need(dig.hexdigest()==source["mosaicSamplesSHA256"] and valid==source["validNodes"] and
             (nx*64+1)*(nz*64+1)==source["totalNodes"] and valid>0 and
             abs(lo/100-source["minimumMeters"])<=.005001 and
             abs(hi/100-source["maximumMeters"])<=.005001,"mosaic exact replay")
        self.summary=dict(sourceReceiptSHA256=sha(source_bytes),indexSHA256=sha(idx_raw),
                          mosaicSHA256=dig.hexdigest(),catalogSHA256=sha(catalog),
                          nodes=source["totalNodes"],validNodes=valid,tiles=len(seen),
                          minimumNAVD88=lo/100,maximumNAVD88=hi/100,
                          sourceWindowCount=len(window_ids))

    def height(self,x,z):
        i,j=math.floor(x),math.floor(z);u,v=x-i,z-j
        vals=[self.nodes.get(k,MISSING) for k in ((i,j),(i+1,j),(i,j+1),(i+1,j+1))]
        # Match the surveyed unit-square diagonal (NW-SE), but this is
        # analytic source evidence, not yet emitted runtime terrain.
        if v<=u:
            chosen=(vals[0],vals[1],vals[3]);weights=(1-u,u-v,v)
        else:
            chosen=(vals[0],vals[2],vals[3]);weights=(1-v,v-u,u)
        # Regional terrain emits only complete quads, even when the
        # chosen triangle alone would have three valid vertices.
        if MISSING in vals:
            return None
        return sum(a*b for a,b in zip(chosen,weights))/100


def survey_report(survey,landing):
    n=math.ceil((landing.inner+OUTSIDE)/2)
    rows={}
    def sample(s,l,role):
        if abs(s)<EPS:
            s=0.
        if abs(l)<EPS:
            l=0.
        key=(s,l)
        if key not in rows:
            x,z=landing.world(s,l)
            ground=survey.height(x,z);deck=landing.height(s)
            rows[key]=dict(station=s,lateral=l,groundNAVD88=ground,sourceDeckY=deck,
                           rawDifference=deck-ground if deck is not None and ground is not None else None,
                           roles=[])
        rows[key]["roles"].append(role)
        return rows[key]
    for i in range(n+1):
        s=-OUTSIDE+(landing.inner+OUTSIDE)*i/n
        for frac in (-.5,-.33,-.16,0.,.16,.33,.5):
            sample(s,landing.width*frac,"ribbon")
    endpoint=[sample(0.,landing.width*f,"endpoint") for f in (-.5,-.25,0.,.25,.5)]
    need(len({(r["station"],r["lateral"]) for r in endpoint})==5,"endpoint identity")
    missing=sum(r["groundNAVD88"] is None for r in rows.values())
    join=[r["rawDifference"] for r in endpoint if r["rawDifference"] is not None]
    measured=[r["groundNAVD88"] for r in endpoint if r["groundNAVD88"] is not None]
    crossfall=[abs(a["groundNAVD88"]-b["groundNAVD88"])/(b["lateral"]-a["lateral"])
               for a,b in zip(endpoint,endpoint[1:]) if a["groundNAVD88"] is not None
               and b["groundNAVD88"] is not None]
    return dict(**survey.summary,probes=len(rows),missingProbes=missing,
                ribbonProbes=(n+1)*7,endpointProbes=5,endpointValid=len(join),
                endpointDistinctAdditionalProbes=len(rows)-(n+1)*7,
                endpointRawDifferenceRange=[min(join),max(join)] if join else None,
                endpointCenterNAVD88=endpoint[2]["groundNAVD88"],
                endpointTerrainReliefMeters=max(measured)-min(measured) if len(measured)==5 else None,
                endpointMaxAdjacentTerrainGrade=max(crossfall) if len(crossfall)==4 else None,
                probeRows=list(rows.values()),
                datumJoin="held-unestablished-bridge-source-datum",
                deploymentStatus="survey-only-not-world-contact")


def verify_retained_survey(survey,landing):
    expected=RETAINED_SURVEY_PINS[landing.name]
    need(all(survey.summary[k]==v for k,v in expected.items()),"retained survey artifact identity")


def datum_pair_screen(a,b):
    """Constant-translation feasibility only, not a design or authority.
    All five terminal samples on both ends must exist; with equal source
    terminal Y=0, the required corrections are individual NAVD88 heights.
    Half the range is the best possible maximum residual for any translation.
    No arbitrary choice of shared datum or altered bridge clearance.
    """
    results=[a,b]
    if any(r["endpointValid"]!=5 or r["endpointCenterNAVD88"] is None for r in results):
        return dict(status="held-incomplete-endpoint-measurements")
    values=[-v for r in results for v in r["endpointRawDifferenceRange"]]
    lo,hi=min(values),max(values)
    return dict(status="held-no-vertical-datum-transform-established",
                centerHeightDifferenceMeters=abs(a["endpointCenterNAVD88"]-b["endpointCenterNAVD88"]),
                requiredRawOffsetsRange=[lo,hi],
                bestConstantTranslationMaxResidualMeters=(hi-lo)/2,
                minimumResidualCenterlineOnlyMeters=abs(a["endpointCenterNAVD88"]-b["endpointCenterNAVD88"])/2)


def survey_set_report(landings,source,root):
    reports=[]
    for key in IDS:
        l=landings[key];survey=Survey(Path(root)/key/"Elevation",l)
        verify_retained_survey(survey,l)
        reports.append(report(l,source,survey))
    by_id={r["id"]:r["survey"] for r in reports}
    return dict(schema="nyc-v15-bridge-landing-survey-set.v2",admission="held-not-runtime-authority",
                candidateSourceSHA256=CANDIDATE,retainedSurveyArtifact=RETAINED_SURVEY_ARTIFACT,
                totalRequestedCells=sum(r["cells"] for r in reports),
                totalSurveyNodes=sum(r["survey"]["nodes"] for r in reports),
                totalMeasuredNodes=sum(r["survey"]["validNodes"] for r in reports),
                totalUniqueProbes=sum(r["survey"]["probes"] for r in reports),
                totalMissingProbes=sum(r["survey"]["missingProbes"] for r in reports),
                bridgeDatumScreens={bridge:datum_pair_screen(by_id[bridge+"-start"],by_id[bridge+"-end"])
                                    for bridge in ("brooklyn","verrazzano")},
                landings=reports)


def report(landing,source,survey=None):
    static=static_report(source,landing)
    result=dict(**landing.summary(),schema="nyc-v15-bridge-landing-source.v1",
                admission="held-not-runtime-authority",candidateSourceSHA256=CANDIDATE,
                bridgeInputPins=BRIDGE_PINS,originalSourcePins=SOURCE_PINS,static=static,
                survey=None if survey is None else survey_report(survey,landing))
    blockers=["complete-building-and-world-coverage","bridge-to-NAVD88-datum-join",
              "projected-road-and-sidewalk-runtime-ownership","native-wheel-and-foot-transition",
              "device-render-parity"]
    if static["roadProbeHits"]<len(static["landingProbes"]):
        blockers.append("retained-classified-road-coverage-incomplete")
    if not static["sidewalkProbeHits"]:
        blockers.append("retained-sidewalk-landing-not-supported")
    if static["possibleDeckObstructions"] or static["outsideObstructions"]:
        blockers.append("retained-obstacle-corridor-conflicts")
    if survey is None:
        blockers.append("survey-not-acquired")
    elif result["survey"]["missingProbes"]:
        blockers.append("survey-probe-nodata")
    result["blockers"]=blockers
    return result


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("bridge_root",type=Path)
    p.add_argument("--landing",choices=IDS)
    p.add_argument("--static",type=Path)
    p.add_argument("--survey",type=Path)
    p.add_argument("--survey-set",type=Path)
    p.add_argument("--require-retained-survey",action="store_true")
    p.add_argument("--acquire",type=Path)
    p.add_argument("--out",type=Path,required=True)
    a=p.parse_args()
    landings=load_landings(a.bridge_root)
    if a.survey_set:
        need(a.static is not None and not any((a.landing,a.survey,a.acquire)), "survey set scope")
        result=survey_set_report(landings,StaticSource(a.static),a.survey_set)
    elif a.acquire:
        need(a.landing is not None and a.survey is None and a.static is not None and not a.require_retained_survey,"acquisition scope")
        # Detect corruption of retained inputs before external acquisition.
        source=StaticSource(a.static)
        l=landings[a.landing]
        from acquire_v15_noaa import CAT,build_region
        from urllib.request import urlopen
        with urlopen(CAT,timeout=45) as stream:
            cat=stream.read(8*1024*1024+1)
        need(0<len(cat)<=8*1024*1024,"catalogue extent")
        build_region(cat,a.acquire,*l.window,1)
        with (a.acquire/"catalog.json").open("xb") as stream:
            stream.write(cat)
        result=report(l,source,Survey(a.acquire,l))
    elif a.static:
        source=StaticSource(a.static)
        if a.landing:
            l=landings[a.landing]
            survey=Survey(a.survey,l) if a.survey else None
            if a.require_retained_survey:
                need(survey is not None,"retained survey required")
                verify_retained_survey(survey,l)
            result=report(l,source,survey)
        else:
            need(a.survey is None and not a.require_retained_survey,"single landing survey only")
            result=dict(schema="nyc-v15-bridge-landing-source-set.v1",
                        admission="held-not-runtime-authority",
                        landings=[report(landings[k],source) for k in IDS])
    else:
        need(a.survey is None and a.landing is None and not a.require_retained_survey,"survey needs retained source")
        result=dict(schema="nyc-v15-bridge-landing-survey-plan.v1",candidateSourceSHA256=CANDIDATE,
                    landings=[landings[k].summary() for k in IDS])
    out_json(a.out,result)
    print("BRIDGE_LANDING_SOURCE "+json.dumps(
        [{k:v for k,v in row.items() if k in ("id","worldCells","cells","regionalOverlapCells","blockers")}
         for row in result.get("landings",[result])],separators=(",",":")))


if __name__=="__main__":
    main()
