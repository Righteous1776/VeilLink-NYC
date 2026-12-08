"""Exact local support envelopes for existing game street props.

This is a virtual geometry operation. Material names alone do not identify
a road. A prop must have a source support surface, a matching revised
surface and a full non-building footprint. Work is bounded to the existing
25-cell urban laboratory.
"""
from dataclasses import dataclass
import math
from collections import defaultdict

import numpy as np
from shapely.geometry import Polygon, Point, box
from shapely.ops import unary_union
from shapely.strtree import STRtree

from v15_urban_sources import EPS, parts

HEIGHT_EPS=1e-6
AREA_EPS=1e-9
MAX_SUPPORT_PATCHES=512
MAX_PROBE_VERTICES=20000

@dataclass(frozen=True)
class Plane:
    dx:float
    dz:float
    intercept:float

    @classmethod
    def from_triangle(cls,tri):
        a,b,c=tri
        ux,uy,uz=b-a
        vx,vy,vz=c-a
        d=ux*vz-uz*vx
        if abs(d)<=1e-10:
            return None
        dx=(uy*vz-uz*vy)/d
        dz=(ux*vy-uy*vx)/d
        return cls(float(dx),float(dz),float(a[1]-dx*a[0]-dz*a[2]))

    def y(self,x,z):
        return self.dx*x+self.dz*z+self.intercept

    def diff(self,b):
        return Plane(self.dx-b.dx,self.dz-b.dz,self.intercept-b.intercept)

    def translated(self,offset):
        return Plane(self.dx,self.dz,self.intercept+offset)

@dataclass(frozen=True)
class Patch:
    source:int
    family:str
    polygon:object
    plane:Plane

    def restrict(self,shape):
        return Patch(self.source,self.family,shape,self.plane)

@dataclass(frozen=True)
class Envelope:
    patches:tuple
    area:float
    families:frozenset

    def range(self):
        low=math.inf
        high=-math.inf
        for p in self.patches:
            for shape in parts(p.polygon):
                for ring in [shape.exterior,*shape.interiors]:
                    for x,z in ring.coords:
                        y=p.plane.y(x,z)
                        low=min(low,y)
                        high=max(high,y)
        if not math.isfinite(low) or not math.isfinite(high):
            raise ValueError("empty support envelope")
        return low,high

    def at(self,x,z):
        p=Point(x,z)
        values=[r.plane.y(x,z) for r in self.patches if r.polygon.distance(p)<=1e-7]
        if not values:
            raise ValueError("missing center support")
        return max(values)

    def deviation(self,plane):
        maximum=0.0
        probes=0
        for p in self.patches:
            difference=p.plane.diff(plane)
            for shape in parts(p.polygon):
                for ring in [shape.exterior,*shape.interiors]:
                    for x,z in ring.coords:
                        maximum=max(maximum,abs(difference.y(x,z)))
                        probes+=1
                        if probes>MAX_PROBE_VERTICES:
                            raise ValueError("support probe budget")
        return maximum

    def fitted(self,center):
        # Fit one plane to the exact upper envelope, weighted by projected
        # patch area. The subsequent maximum-deviation check is continuous,
        # not merely a fit residual measured at a few arbitrary probes.
        rows=[]
        values=[]
        weights=[]
        for p in self.patches:
            for shape in parts(p.polygon):
                n=max(1,len(shape.exterior.coords)-1)
                for x,z in list(shape.exterior.coords)[:-1]:
                    rows.append([x-center[0],z-center[1],1.0])
                    values.append(p.plane.y(x,z))
                    weights.append(math.sqrt(shape.area/n))
        if len(rows)<3 or len(rows)>MAX_PROBE_VERTICES:
            raise ValueError("fit support extent")
        A=np.array(rows,dtype=np.float64)
        b=np.array(values,dtype=np.float64)
        w=np.array(weights,dtype=np.float64)
        coefficients,_,rank,_=np.linalg.lstsq(A*w[:,None],b*w,rcond=None)
        if rank!=3 or not np.isfinite(coefficients).all():
            raise ValueError("support plane fit")
        dx,dz,y=map(float,coefficients)
        plane=Plane(dx,dz,y-dx*center[0]-dz*center[1])
        return plane,self.deviation(plane)

def clip_halfplane(points,plane,threshold):
    """Clip a convex projected polygon against affine plane > threshold."""
    result=[]
    for i,a in enumerate(points):
        b=points[(i+1)%len(points)]
        da=plane.y(*a)-threshold
        db=plane.y(*b)-threshold
        if da>=0:
            result.append(a)
        if (da>=0)!=(db>=0):
            t=da/(da-db)
            result.append((a[0]+(b[0]-a[0])*t,a[1]+(b[1]-a[1])*t))
    return result

def higher_region(overlap,difference):
    # The initial intersection of two triangles and a convex prop
    # footprint is convex. Subtract only where the competing surface
    # really lies above the current surface.
    pieces=[]
    for p in parts(overlap):
        points=list(p.exterior.coords)[:-1]
        if len(points)<3:
            continue
        q=clip_halfplane(points,difference,HEIGHT_EPS)
        if len(q)<3:
            continue
        shape=Polygon(q)
        if shape.is_valid and shape.area>AREA_EPS:
            pieces.append(shape)
    return unary_union(pieces)

class SurfaceIndex:
    def __init__(self,triangles,families,source_ids=None):
        a=np.asarray(triangles,dtype=np.float64)
        if a.size==0:
            a=a.reshape(0,3,3)
        if a.shape!=(len(families),3,3) or not np.isfinite(a).all():
            raise ValueError("support source extent")
        if source_ids is None:
            source_ids=range(len(a))
        if len(source_ids)!=len(a):
            raise ValueError("support source ids")
        self.patches=[]
        for i,t in enumerate(a):
            p=Plane.from_triangle(t)
            if p is None:
                continue
            g=Polygon(t[:,[0,2]])
            if not g.is_valid or g.area<=AREA_EPS:
                continue
            self.patches.append(Patch(int(source_ids[i]),families[i],g,p))
        self.tree=STRtree([p.polygon for p in self.patches])

    def envelope(self,shape):
        if shape.is_empty or not shape.is_valid or shape.area<=AREA_EPS:
            raise ValueError("invalid support footprint")
        if shape.convex_hull.difference(shape).area>AREA_EPS:
            raise ValueError("non-convex support footprint")
        entries=[]
        for i in self.tree.query(shape):
            p=self.patches[int(i)]
            overlap=p.polygon.intersection(shape)
            if overlap.area>AREA_EPS:
                entries.append(p.restrict(overlap))
        if not entries or len(entries)>MAX_SUPPORT_PATCHES:
            raise ValueError("support patches missing or oversized")
        # First remove exact duplicate coplanar fragments of the same
        # semantic family. Keep different families for ambiguity checks.
        unique=[]
        for p in entries:
            duplicate=False
            for q in unique:
                if p.family==q.family and p.plane==q.plane and p.polygon.equals(q.polygon):
                    duplicate=True
                    break
            if not duplicate:
                unique.append(p)
        visible=[]
        for i,p in enumerate(unique):
            remain=p.polygon
            for j,q in enumerate(unique):
                if i==j or remain.is_empty or not p.polygon.intersects(q.polygon):
                    continue
                overlap=p.polygon.intersection(q.polygon)
                if overlap.area<=AREA_EPS:
                    continue
                difference=q.plane.diff(p.plane)
                high=higher_region(overlap,difference)
                if not high.is_empty:
                    remain=remain.difference(high)
            if remain.area>AREA_EPS:
                visible.append(p.restrict(remain))
        if not visible:
            raise ValueError("no top support")
        union=unary_union([p.polygon for p in visible])
        if shape.difference(union).area>max(1e-7,shape.area*1e-6):
            raise ValueError("support gap")
        if union.difference(shape).area>1e-7:
            raise ValueError("support outside footprint")
        return Envelope(tuple(visible),union.area,frozenset(p.family for p in visible))

class TiledSurface:
    def __init__(self,tiles):
        self.tiles=tiles

    def envelope(self,shape):
        lx,lz,hx,hz=shape.bounds
        if (hx-lx)*(hz-lz)>100:
            raise ValueError("prop support footprint too large")
        patches=[]
        area=0
        families=set()
        for x in range(math.floor(lx/64),math.floor(hx/64)+1):
            for z in range(math.floor(lz/64),math.floor(hz/64)+1):
                p=shape.intersection(box(x*64,z*64,(x+1)*64,(z+1)*64))
                if p.area<=AREA_EPS:
                    continue
                if (x,z) not in self.tiles:
                    raise ValueError("support tile missing")
                e=self.tiles[(x,z)].envelope(p)
                patches.extend(e.patches)
                area+=e.area
                families.update(e.families)
        if len(patches)>MAX_SUPPORT_PATCHES or abs(area-shape.area)>max(1e-7,shape.area*1e-6):
            raise ValueError("support extent")
        return Envelope(tuple(patches),area,frozenset(families))

def match_support(original,revised,footprint,center,allowed,flat_plate):
    before=original.envelope(footprint)
    after=revised.envelope(footprint)
    if not before.families or not before.families.issubset(allowed):
        raise ValueError("original support family")
    a0,a1=before.range()
    b0,b1=after.range()
    if flat_plate:
        # Source plate was admitted by the original game's <=8 mm rule.
        if a1-a0>0.0081:
            raise ValueError("source plate relief")
        plane,error=after.fitted(center)
        if error>0.008 or math.hypot(plane.dx,plane.dz)>0.35:
            raise ValueError("revised plate relief")
        offset=plane.y(*center)-a1
        return dict(offset=offset,plane=plane,sourceTop=a1,targetMin=b0,targetMax=b1,error=error)
    # Keep upright props upright. Their entire original and revised base
    # must remain nearly flat; larger terrain steps need an authored base.
    if a1-a0>.035 or b1-b0>.055:
        raise ValueError("upright support relief")
    offset=b1-a1
    if not -1000<offset<1000:
        raise ValueError("support offset")
    return dict(offset=offset,plane=None,sourceTop=a1,targetMin=b0,targetMax=b1,error=b1-b0)
