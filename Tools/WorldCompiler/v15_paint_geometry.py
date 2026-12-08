"""Project existing game's signature-selected road marking fragments.

The old static pack does not retain the paint category per fragment.
Selection is conservative: exact authored palette and Y, original road
support, and complete revised contact support. Never claim a complete
reconstruction of the original road-paint generator.
"""
from dataclasses import dataclass
import math

import numpy as np
from shapely.geometry import Polygon,box
from shapely.ops import unary_union

from v15_urban_sources import parts
from v15_urban_mesh import tessellate,quantize,cross
from v15_street_support import AREA_EPS

PALETTE=frozenset((0xe6e2d6,0xe8ad22,0x2a8a4e))
SOURCE_Y=float(np.float32(.075))
SURFACE_CLEARANCE=.012
GRID=8
MAX_FRAGMENTS=12000
MAX_TRIANGLES=64000

@dataclass(frozen=True)
class Mark:
    id:int
    rgb:int
    triangle:np.ndarray

    @property
    def footprint(self):
        return Polygon(self.triangle[:,[0,2]])

    @property
    def area(self):
        return self.footprint.area

def select_mark(ident,tri,rgb):
    q=np.asarray(tri,dtype=np.float64)
    if q.shape!=(3,3) or not np.isfinite(q).all() or rgb not in PALETTE:
        return None
    if np.max(np.abs(q[:,1]-SOURCE_Y))>1e-6:
        return None
    p=Polygon(q[:,[0,2]])
    if not p.is_valid or p.area<=AREA_EPS:
        return None
    return Mark(ident,int(rgb),q)

def blocks(shape):
    x0,z0,x1,z1=shape.bounds
    for x in range(math.floor(x0/GRID),math.ceil(x1/GRID)):
        for z in range(math.floor(z0/GRID),math.ceil(z1/GRID)):
            clip=shape.intersection(box(x*GRID,z*GRID,(x+1)*GRID,(z+1)*GRID))
            for p in parts(clip):
                if p.area>AREA_EPS:
                    yield p

def disjoint_envelope(envelope):
    # Coplanar source triangles and overlapping road meshes can produce
    # redundant top-envelope polygons. Resolve deterministic ownership
    # without duplicating the paint. Noncoplanar overlap at the tolerance
    # fringe is bounded by the original envelope algorithm.
    covered=Polygon()
    for patch in sorted(envelope.patches,key=lambda p:(p.source,p.family,p.plane.dx,p.plane.dz,p.plane.intercept)):
        geom=patch.polygon.difference(covered)
        for p in parts(geom):
            if p.area>AREA_EPS:
                yield p,patch.plane
        covered=unary_union((covered,patch.polygon))
    if abs(covered.area-envelope.area)>max(1e-7,envelope.area*1e-6):
        raise ValueError("paint envelope area")

def project(mark,original,revised,origin):
    source_area=mark.area
    if source_area>4096:
        raise ValueError("mark extent")
    rows=[]
    area=0.0
    before_min=math.inf
    before_max=-math.inf
    after_min=math.inf
    after_max=-math.inf
    max_slope=0.0
    # Piecewise planar ground, not a single interpolated elevation for
    # the entire stripe. A rejected part rejects the original fragment.
    for part in blocks(mark.footprint):
        before=original.envelope(part)
        if before.families!={"road-surface"}:
            raise ValueError("mark source support family")
        lo,hi=before.range()
        if SOURCE_Y-hi < -.004 or SOURCE_Y-lo > .15:
            raise ValueError("mark source clearance")
        before_min=min(before_min,lo)
        before_max=max(before_max,hi)
        after=revised.envelope(part)
        lo,hi=after.range()
        after_min=min(after_min,lo)
        after_max=max(after_max,hi)
        for poly,plane in disjoint_envelope(after):
            slope=math.hypot(plane.dx,plane.dz)
            if slope>.5:
                raise ValueError("mark revised grade")
            max_slope=max(max_slope,slope)
            for q in tessellate(poly):
                tri=[quantize((x,plane.y(x,z)+SURFACE_CLEARANCE,z),origin) for x,z in q]
                d=cross(*tri)
                if abs(d)<=1e-10:
                    continue
                if d>0:
                    tri[1],tri[2]=tri[2],tri[1]
                rows.append(tri)
                area+=abs(d)*.5
                if len(rows)>MAX_TRIANGLES:
                    raise ValueError("mark triangle budget")
    tolerance=max(.001,mark.footprint.length*.0001)
    if not rows or abs(area-source_area)>tolerance:
        raise ValueError("mark area conservation")
    return rows,dict(sourceArea=source_area,outputArea=area,sourceMin=before_min,sourceMax=before_max,
                     targetMin=after_min,targetMax=after_max,maxSlope=max_slope)
