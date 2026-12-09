#!/usr/bin/env python3
"""Conservative source-geometry walking evidence for hospital room integration.
This is a build-time diagnostic; does not modify the current native room grid.
"""
import hashlib
import json
import math
import struct
import sys
from collections import deque
from pathlib import Path

STEP=0.125
RADIUS=0.30
FOOT=0.12
HEAD=1.85
ROOMS=("hospital-corridor-straight","hospital-corridor-end-doors","hospital-ward")

def require(ok,message):
    if not ok:
        raise ValueError(message)

def clip(poly,plane,keep_above):
    if not poly:
        return []
    result=[]
    for a,b in zip(poly,poly[1:]+poly[:1]):
        inside=lambda p:p[1]>=plane if keep_above else p[1]<=plane
        ai,bi=inside(a),inside(b)
        if ai:
            result.append(a)
        if ai!=bi:
            f=(plane-a[1])/(b[1]-a[1])
            result.append(tuple(a[k]+f*(b[k]-a[k]) for k in range(3)))
    return result

def orient(a,b,p):
    return (b[0]-a[0])*(p[1]-a[1])-(b[1]-a[1])*(p[0]-a[0])

def inside(p,poly):
    if len(poly)<3:
        return False
    v=[orient(a,b,p) for a,b in zip(poly,poly[1:]+poly[:1])]
    area=sum(a[0]*b[1]-a[1]*b[0] for a,b in zip(poly,poly[1:]+poly[:1]))
    return abs(area)>1e-9 and (min(v)>=-1e-8 or max(v)<=1e-8)

def edge_distance(p,a,b):
    dx,dy=b[0]-a[0],b[1]-a[1]
    n=dx*dx+dy*dy
    t=max(0,min(1,((p[0]-a[0])*dx+(p[1]-a[1])*dy)/n)) if n>1e-12 else 0
    return math.hypot(p[0]-a[0]-t*dx,p[1]-a[1]-t*dy)

def distance(p,poly):
    if inside(p,poly):
        return 0
    return min(edge_distance(p,a,b) for a,b in zip(poly,poly[1:]+poly[:1]))

class Grid:
    def __init__(self,lo,hi):
        self.x=math.floor(lo[0]/STEP)*STEP
        self.z=math.floor(lo[2]/STEP)*STEP
        self.w=math.ceil((hi[0]-self.x)/STEP)
        self.h=math.ceil((hi[2]-self.z)/STEP)
        require(0<self.w<=160 and 0<self.h<=160 and self.w*self.h<=16000,"grid cap")
        self.support=set()
        self.blocked=set()
    def center(self,i):
        return (self.x+(i%self.w+0.5)*STEP,self.z+(i//self.w+0.5)*STEP)
    def candidates(self,poly,pad):
        x0=max(0,math.floor((min(p[0] for p in poly)-pad-self.x)/STEP))
        x1=min(self.w-1,math.floor((max(p[0] for p in poly)+pad-self.x)/STEP))
        z0=max(0,math.floor((min(p[1] for p in poly)-pad-self.z)/STEP))
        z1=min(self.h-1,math.floor((max(p[1] for p in poly)+pad-self.z)/STEP))
        for z in range(z0,z1+1):
            for x in range(x0,x1+1):
                yield z*self.w+x
    def add_triangle(self,tri):
        # A support polygon must be close to the source floor, not a bed
        # or table top. A separate clipped body-height polygon blocks walls
        # and furniture, including thin vertical geometry.
        floor=clip(clip(tri,-0.04,True),0.10,False)
        if len(floor)>=3:
            poly=[(p[0],p[2]) for p in floor]
            for i in self.candidates(poly,0):
                if inside(self.center(i),poly):
                    self.support.add(i)
        body=clip(clip(tri,FOOT,True),HEAD,False)
        if len(body)>=2:
            poly=[(p[0],p[2]) for p in body]
            for i in self.candidates(poly,RADIUS):
                if distance(self.center(i),poly)<=RADIUS:
                    self.blocked.add(i)
    def neighbors(self,i):
        x,z=i%self.w,i//self.w
        for dx,dz in ((0,1),(1,0),(0,-1),(-1,0)):
            a,b=x+dx,z+dz
            if 0<=a<self.w and 0<=b<self.h:
                yield b*self.w+a
    def walkable(self):
        candidates=self.support-self.blocked
        # Shrink against missing floor support as well as solid geometry.
        result=set()
        margin=math.ceil(RADIUS/STEP)
        for i in candidates:
            x,z=i%self.w,i//self.w
            ok=True
            for dz in range(-margin,margin+1):
                for dx in range(-margin,margin+1):
                    if math.hypot(dx,dz)*STEP>RADIUS:
                        continue
                    a,b=x+dx,z+dz
                    if not (0<=a<self.w and 0<=b<self.h and b*self.w+a in self.support):
                        ok=False
                        break
                if not ok:
                    break
            if ok:
                result.add(i)
        return result
    def components(self,walkable):
        unseen=set(walkable)
        result=[]
        while unseen:
            first=min(unseen)
            unseen.remove(first)
            q=deque([first])
            group=[first]
            while q:
                for i in self.neighbors(q.popleft()):
                    if i in unseen:
                        unseen.remove(i)
                        q.append(i)
                        group.append(i)
            result.append(sorted(group))
        return sorted(result,key=lambda x:(-len(x),x[0]))
    def rows(self,walkable):
        return ["".join("1" if z*self.w+x in walkable else "0" for x in range(self.w))
                for z in range(self.h)]

def analyze(root,row):
    path=root/row["path"]
    require(path.is_file() and not path.is_symlink(),"geometry file")
    raw=path.read_bytes()
    require(len(raw)==row["bytes"]==row["vertices"]*32 and len(raw)%96==0,"extent")
    require(hashlib.sha256(raw).hexdigest()==row["sha256"],"geometry digest")
    g=Grid(row["min"],row["max"])
    for offset in range(0,len(raw),96):
        tri=[struct.unpack_from("<3f",raw,offset+k*32) for k in range(3)]
        require(all(math.isfinite(v) for p in tri for v in p),"vertex finite")
        g.add_triangle(tri)
    walk=g.walkable()
    components=g.components(walk)
    largest=set(components[0]) if components else set()
    # Report only measured cells, not guessed doorway or treatment coordinates.
    extents=None
    if largest:
        centers=[g.center(i) for i in largest]
        extents=[min(p[0] for p in centers),max(p[0] for p in centers),
                 min(p[1] for p in centers),max(p[1] for p in centers)]
    report={"id":row["id"],"sourceSHA256":row["sourceSHA256"],"geometrySHA256":row["sha256"],
            "origin":[g.x,g.z],"step":STEP,"width":g.w,"height":g.h,"radius":RADIUS,
            "triangles":row["vertices"]//3,"supportCells":len(g.support),"obstacleCells":len(g.blocked),
            "walkableCells":len(walk),"componentSizes":[len(c) for c in components],
            "largestComponentBounds":extents,"rows":g.rows(largest),
            "triangleBudgetCompatible":row["vertices"]//3<=32768,
            "runtimeIntegrated":False}
    require(sum(r.count("1") for r in report["rows"])==len(largest),"row parity")
    return report

def self_test():
    g=Grid([0,0,0],[4,2,4])
    g.add_triangle([(0,0,0),(4,0,0),(4,0,4)])
    g.add_triangle([(0,0,0),(4,0,4),(0,0,4)])
    g.add_triangle([(2,0,0),(2,2,0),(2,2,4)])
    g.add_triangle([(2,0,0),(2,2,4),(2,0,4)])
    groups=g.components(g.walkable())
    require(len(groups)==2,"solid wall partitions floor")
    require(all(abs(g.center(i)[0]-2)>RADIUS for group in groups for i in group),"wall clearance")
    require(inside((0.5,0.5),[(0,0),(1,0),(1,1),(0,1)]),"polygon support")
    require(abs(edge_distance((1,1),(0,0),(2,0))-1)<1e-9,"edge distance")

def run(root):
    self_test()
    m=json.loads((root/"PROPS.json").read_text())
    require(m["schema"]==1 and m["sourceRun"]==48213389101,"source manifest")
    rows={r["id"]:r for r in m["rows"]}
    require(set(ROOMS)<=set(rows),"hospital room coverage")
    report=[analyze(root,rows[name]) for name in ROOMS]
    (root/"CARE_NAVIGATION_EVIDENCE.json").write_text(json.dumps({"schema":1,"rooms":report},indent=2)+"\n")
    for r in report:
        print("V15_CARE_NAVIGATION",r["id"],"cells",r["walkableCells"],"components",r["componentSizes"],
              "bounds",r["largestComponentBounds"],"triangles",r["triangles"],flush=True)

if __name__=="__main__":
    run(Path(sys.argv[1]))
