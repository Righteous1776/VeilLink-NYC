"""Continuous footprint grading against the original triangular survey.

The flat pad is authored game terrain, not real construction. Preserve the
survey outside the exact admitted footprint. Elevated source box components
move as a connected group rather than being independently lifted.
"""
from collections import defaultdict, Counter
from dataclasses import dataclass
from itertools import combinations
import math
import statistics

from shapely.geometry import Polygon, Point, box
from shapely.ops import unary_union

from v15_urban_sources import Mass, Spatial, PILOT, DISTRICT, EPS, parts, f32

@dataclass
class Survey:
    nodes: dict

    def sample(self,x,z):
        if not -512<=x<=512 or not -512<=z<=512:
            raise ValueError("outside survey")
        X,Z=min(511,math.floor(x)),min(511,math.floor(z))
        xs=[X,X-1] if x==X else [X]
        zs=[Z,Z-1] if z==Z else [Z]
        for X in xs:
            for Z in zs:
                keys=((X,Z),(X+1,Z),(X,Z+1),(X+1,Z+1))
                if not all(k in self.nodes for k in keys):
                    continue
                a,b,c,d=[self.nodes[k]/100 for k in keys]
                u,v=x-X,z-Z
                return a+(b-a)*u+(d-b)*v if u>=v else a+(d-c)*u+(c-a)*v
        raise ValueError("missing survey cell")

    def triangles(self,x,z):
        a,b,c,d=[(u,self.nodes[(u,v)]/100,v) for u,v in ((x,z),(x+1,z),(x,z+1),(x+1,z+1))]
        return (a,d,b),(a,c,d)

    def footprint_stats(self,shape):
        # Include every intersection of the piecewise-affine survey with
        # the exact footprint, so extrema are not just four corner samples.
        lx,lz,hx,hz=shape.bounds
        if min(lx,lz)<-512 or max(hx,hz)>512:
            raise ValueError("survey extent")
        if (math.ceil(hx)-math.floor(lx))*(math.ceil(hz)-math.floor(lz))>40000:
            raise ValueError("footprint sampling budget")
        low,high=math.inf,-math.inf
        total,integral=0.0,0.0
        for z in range(math.floor(lz),math.ceil(hz)):
            for x in range(math.floor(lx),math.ceil(hx)):
                square=box(x,z,x+1,z+1)
                if not shape.intersects(square):
                    continue
                for tri in self.triangles(x,z):
                    p=Polygon([(v[0],v[2]) for v in tri])
                    clipped=shape.intersection(p)
                    for q in parts(clipped):
                        if q.area<=1e-12:
                            continue
                        # Affine mean over a polygon equals the value at
                        # its area centroid; holes are already subtracted.
                        c=q.centroid
                        total+=q.area
                        integral+=q.area*self.sample(c.x,c.y)
                        for ring in [q.exterior,*q.interiors]:
                            for X,Z in ring.coords:
                                y=self.sample(X,Z)
                                low=min(low,y)
                                high=max(high,y)
        if total<=EPS or abs(total-shape.area)>max(1e-5,shape.area*1e-8):
            raise ValueError("footprint sampling coverage")
        return low,high,integral/total

    def edge(self,a,b):
        # At each intersection with the unit grid or diagonal x-z integer,
        # split the boundary, retaining the actual piecewise-linear profile.
        x,z=a;X,Z=b
        dx,dz=X-x,Z-z
        ts={0.0,1.0}
        for u,v in ((x,X),(z,Z),(x-z,X-Z)):
            if abs(v-u)<1e-12:
                continue
            for k in range(math.floor(min(u,v))+1,math.ceil(max(u,v))):
                t=(k-u)/(v-u)
                if 1e-10<t<1-1e-10:
                    ts.add(t)
        return [(x+t*dx,self.sample(x+t*dx,z+t*dz),z+t*dz) for t in sorted(ts)]

class UnionFind:
    def __init__(self,ids):
        self.parent={i:i for i in ids}
    def find(self,i):
        while self.parent[i]!=i:
            self.parent[i]=self.parent[self.parent[i]]
            i=self.parent[i]
        return i
    def join(self,a,b):
        x,y=self.find(a),self.find(b)
        if x!=y:
            self.parent[max(x,y)]=min(x,y)
    def groups(self):
        result=defaultdict(list)
        for i in sorted(self.parent):
            result[self.find(i)].append(i)
        return result

def connected_building_components(masses):
    shapes={i:m.footprint() for i,m in masses.items()}
    tree=Spatial(shapes.items())
    union=UnionFind(masses)
    for i,m in masses.items():
        p=shapes[i]
        for j,q in tree.query(p):
            if j<=i or p.intersection(q).area<=EPS:
                continue
            n=masses[j]
            # A vertical overlap or exact stacking contact indicates a
            # component of an authored massing volume. Horizontal touch
            # alone does not group neighboring buildings.
            if max(m.base,n.base)<=min(m.top,n.top)+.03:
                union.join(i,j)
    return union.groups(),shapes

@dataclass
class GradedGroup:
    id:int
    lot:int
    members:list
    ground_ids:list
    footprint:object
    full_footprint:object
    level:float
    offset:float
    low:float
    high:float
    cut:float
    fill:float

    def record(self):
        return dict(id=self.id,lot=self.lot,members=[m.id for m in self.members],
                    groundIDs=self.ground_ids,levelY=self.level,offsetY=self.offset,
                    terrainMin=self.low,terrainMax=self.high,maxCut=self.cut,maxFill=self.fill,
                    footprintArea=self.footprint.area,
                    footprint=[dict(exterior=list(p.exterior.coords),holes=[list(r.coords) for r in p.interiors]) for p in parts(self.footprint)])

def classify(masses,domains,roads,lanes,landmarks,protected,survey,limit=1.5,*,domain=PILOT,excluded=None):
    if not 0<limit<=2:
        raise ValueError("grade policy")
    groups,shapes=connected_building_components(masses)
    result=[]
    accepted=[]
    used=set()
    def reject(g,ids,reason,**extra):
        result.append(dict(id=g,members=ids,status=reason,**extra))
    for ident,ids in groups.items():
        rows=[masses[i] for i in ids]
        base=[m for m in rows if -.1<=m.base<=.5]
        if not base:
            reject(ident,ids,"unsupported-elevated-component-review")
            continue
        footprint=unary_union([shapes[m.id] for m in base])
        full=unary_union([shapes[m.id] for m in rows])
        if not domain.covers(full):
            reject(ident,ids,"survey-boundary-review")
            continue
        if excluded is not None and full.intersects(excluded):
            reject(ident,ids,"inherited-world-boundary-review")
            continue
        lot=domains.owner(full)
        if lot is None:
            reject(ident,ids,"outside-single-buildable-domain-review")
            continue
        if next(domains.park.intersections(full,True),None):
            reject(ident,ids,"park-domain-review")
            continue
        if next(lanes.intersections(full,True),None):
            reject(ident,ids,"authored-lane-overlap-review")
            continue
        if next(roads.intersections(full,True),None):
            reject(ident,ids,"known-width-road-overlap-review")
            continue
        if next(landmarks.intersections(full,True),None) or next(protected.intersections(full,True),None):
            reject(ident,ids,"protected-structure-review")
            continue
        try:
            low,high,mean=survey.footprint_stats(footprint)
        except ValueError:
            reject(ident,ids,"survey-footprint-review")
            continue
        # The area's mean balances cut and fill for the horizontal pad.
        # Preserve each component's original relative base/height.
        level=f32(mean+min(m.base for m in base))
        offset=f32(mean)
        cut=max(0.0,high-level)
        fill=max(0.0,level-low)
        if max(cut,fill)>limit:
            reject(ident,ids,"terrace-basement-review",terrainMin=low,terrainMax=high,maxCut=cut,maxFill=fill)
            continue
        group=GradedGroup(ident,lot,rows,[m.id for m in base],footprint,full,level,offset,low,high,cut,fill)
        accepted.append(group)
        result.append(dict(group.record(),status="level-group-candidate"))
        used.update(ids)
    # Separate groups may have vertical gaps but overlapping footprints.
    # A shared surface cannot be assigned two levels: hold both for review.
    index=Spatial((g.id,g.footprint) for g in accepted)
    conflict=set()
    for g in accepted:
        for i,p in index.intersections(g.footprint,True):
            if i!=g.id:
                conflict.update([i,g.id])
    for r in result:
        if r["id"] in conflict:
            r["status"]="multi-group-footprint-review"
    accepted=[g for g in accepted if g.id not in conflict]
    if len({i for r in result for i in r["members"]})!=len(masses):
        raise ValueError("group classification coverage")
    return accepted,result

def district_groups(groups):
    result=[]
    for g in groups:
        # Keep a full building group; never cut a skyscraper at the
        # diagnostic district border and present it as an entire building.
        if DISTRICT.covers(g.full_footprint):
            result.append(g)
    return result
