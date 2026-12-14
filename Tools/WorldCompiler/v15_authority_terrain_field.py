"""Exact piecewise-affine terrain queries for existing urban foundations.

A coarsened candidate can contain triangles spanning several original
metre squares. Queries use the actual authenticated emitted triangles,
not the original DEM, the ideal Hermite curve or a sampled substitute.
"""
from collections import OrderedDict
import math

import numpy as np
import shapely
from shapely.geometry import LineString, Point, Polygon, box
from shapely.strtree import STRtree

from assemble_v15_road_ground_authority import (
    HYBRID_SCHEMA, EXTENT, load_mesh, rows_by_cell,
)
from v15_urban_sources import parts, read_json
from v15_slope_grade import affine_piece, Section, SectionSurface

AREA_EPS=1e-10
HEIGHT_EPS=2e-6
CELL=64


def require(ok, label):
    if not ok:
        raise ValueError(label)


def cell_candidates(bounds, extent):
    x0,z0,x1,z1=bounds
    require(all(math.isfinite(v) for v in bounds) and x0<=x1 and z0<=z1,
            "field query bounds")
    # Include both owners at exact seams. Later geometry intersections
    # reject zero-area duplicates; point/edge queries compare both owners.
    xs=range(math.floor(x0/CELL)-1,math.floor(x1/CELL)+1)
    zs=range(math.floor(z0/CELL)-1,math.floor(z1/CELL)+1)
    require(len(xs)*len(zs)<=100,"field query extent")
    for z in zs:
        for x in xs:
            key=x,z
            if key in extent and box(x*CELL,z*CELL,(x+1)*CELL,(z+1)*CELL).intersects(
                    box(x0,z0,x1,z1) if x0<x1 and z0<z1 else
                    LineString([(x0,z0),(x1,z1)]) if x0!=x1 or z0!=z1 else Point(x0,z0)):
                yield key


class TriangleTile:
    def __init__(self, key, vertices, triangles, expected_area=4096):
        self.key=key
        self.xyz=vertices[triangles].astype(np.float64)
        self.xyz[:,:,0]+=key[0]*CELL
        self.xyz[:,:,2]+=key[1]*CELL
        self.xy=self.xyz[:,:,[0,2]]
        self.polygons=shapely.polygons(self.xy)
        self.tree=STRtree(self.polygons)
        a=self.xyz[:,1]-self.xyz[:,0]
        b=self.xyz[:,2]-self.xyz[:,0]
        det=a[:,0]*b[:,2]-a[:,2]*b[:,0]
        require(np.isfinite(self.xyz).all() and (det < -1e-10).all(),
                "field winding")
        self.gx=(a[:,1]*b[:,2]-a[:,2]*b[:,1])/det
        self.gz=(a[:,0]*b[:,1]-a[:,1]*b[:,0])/det
        self.base=self.xyz[:,0,1]-self.gx*self.xyz[:,0,0]-self.gz*self.xyz[:,0,2]
        require(np.isfinite(self.gx).all() and np.isfinite(self.gz).all() and
                np.isfinite(self.base).all(),"field planes")
        require(0<expected_area<=CELL*CELL and
                abs(float(shapely.area(self.polygons).sum())-expected_area)<=1e-7,
                "field tile area")

    def plane(self,i,x,z):
        return float(self.gx[i]*x+self.gz[i]*z+self.base[i])

    def point_heights(self,x,z):
        # Query candidate envelopes with a numerical fringe, then validate
        # barycentric containment. Avoid relying on exact GEOS point-on-edge
        # classification for computed line intersections.
        p=Point(x,z)
        ids=self.tree.query(p.buffer(1e-8))
        result=[]
        for i in ids:
            q=self.xy[i]
            a,b=q[1]-q[0],q[2]-q[0]
            d=np.array([x,z])-q[0]
            det=a[0]*b[1]-a[1]*b[0]
            u=(d[0]*b[1]-d[1]*b[0])/det
            v=(a[0]*d[1]-a[1]*d[0])/det
            if u>=-1e-7 and v>=-1e-7 and u+v<=1+1e-7:
                result.append(self.plane(i,x,z))
        return result

    def pieces(self, shape):
        ids=self.tree.query(shape,predicate="intersects")
        if len(ids)==0:
            return
        clipped=shapely.intersection(self.polygons[ids],shape)
        areas=shapely.area(clipped)
        for index,fragment,area in zip(ids,clipped,areas):
            if area<=AREA_EPS:
                continue
            yield affine_piece(self.xyz[index],fragment)

    def segment_intervals(self, a, b):
        line=LineString([a,b])
        ids=self.tree.query(line,predicate="intersects")
        if not len(ids):
            return
        for i,overlap in zip(ids,shapely.intersection(self.polygons[ids],line)):
            for part in line_parts(overlap):
                if part.length<=1e-9:
                    continue
                coords=list(part.coords)
                t0=parameter(a,b,coords[0])
                t1=parameter(a,b,coords[-1])
                lo,hi=sorted((t0,t1))
                if hi-lo>1e-10:
                    yield max(0.,lo),min(1.,hi),self,int(i)


def line_parts(geometry):
    if geometry.is_empty:
        return []
    if geometry.geom_type=="LineString":
        return [geometry]
    if hasattr(geometry,"geoms"):
        return [line for child in geometry.geoms for line in line_parts(child)]
    return []


def parameter(a,b,p):
    dx,dz=b[0]-a[0],b[1]-a[1]
    denom=dx*dx+dz*dz
    require(denom>1e-20,"field segment length")
    return ((p[0]-a[0])*dx+(p[1]-a[1])*dz)/denom


def merged_parameters(values):
    result=[]
    for v in sorted(max(0.,min(1.,x)) for x in values):
        if not result or v-result[-1]>1e-9:
            result.append(v)
    require(result and result[0]<=1e-9 and result[-1]>=1-1e-9,
            "field segment endpoint")
    result[0]=0.
    result[-1]=1.
    return result


class TerrainField:
    def __init__(self,root,limit=9):
        self.root=root
        self.manifest=read_json(root/"adaptive.json")
        require(self.manifest["schema"]==HYBRID_SCHEMA and
                self.manifest["status"]=="candidate-not-active" and
                self.manifest["exactSeams"]==144 and
                self.manifest["maximumContinuousDisplacement"]<=.12,
                "foundation field authority")
        self.rows=rows_by_cell(self.manifest,"foundation field")
        self.cache=OrderedDict()
        require(1<=limit<=16,"foundation field cache")
        self.limit=limit
        self.extent=set(self.rows)
        self.domain=box(-256,-256,320,320)

    def tile(self,key):
        if key in self.cache:
            self.cache.move_to_end(key)
            return self.cache[key]
        require(key in self.rows,"field tile unavailable")
        _,vertices,triangles=load_mesh(self.root,self.rows[key])
        tile=TriangleTile(key,vertices,triangles)
        self.cache[key]=tile
        if len(self.cache)>self.limit:
            self.cache.popitem(last=False)
        return tile

    def sample(self,x,z):
        require(math.isfinite(x) and math.isfinite(z) and
                self.domain.covers(Point(x,z)),"field sample extent")
        values=[]
        for k in cell_candidates((x,z,x,z),self.extent):
            values.extend(self.tile(k).point_heights(x,z))
        require(values,"field missing point")
        require(max(values)-min(values)<=HEIGHT_EPS,"field ambiguous point height")
        return sum(values)/len(values)

    def pieces(self,shape):
        require(shape.is_valid and not shape.is_empty and
                shape.area>AREA_EPS and self.domain.covers(shape),
                "field footprint extent")
        total=0.
        for k in cell_candidates(shape.bounds,self.extent):
            for p in self.tile(k).pieces(shape):
                total+=p.shape.area
                yield p
        require(abs(total-shape.area)<=max(1e-6,shape.area*1e-8),
                "field footprint coverage")

    def section(self,shape,base):
        section=Section(base,shape,())
        pieces=list(self.pieces(shape))
        require(pieces,"field empty section")
        lo,hi=zip(*(p.range() for p in pieces))
        return SectionSurface(section,pieces,min(lo),max(hi),
                              sum(p.integral(p.shape) for p in pieces))

    def footprint_stats(self,shape):
        s=self.section(shape,0.)
        return s.low,s.high,s.integral/shape.area

    def edge(self,a,b):
        require(len(a)==2 and len(b)==2 and
                all(math.isfinite(v) for v in (*a,*b)),"field edge coordinates")
        if math.dist(a,b)<=1e-9:
            return [(a[0],self.sample(*a),a[1])]
        line=LineString([a,b])
        require(self.domain.covers(line),"field edge extent")
        intervals=[]
        for k in cell_candidates(line.bounds,self.extent):
            intervals.extend(self.tile(k).segment_intervals(a,b))
        require(intervals,"field edge missing")
        # Boundaries can occur on internal triangle edges, shared chunk
        # edges and arbitrary building outline edges. Each interval
        # remains on an actual emitted plane.
        times=merged_parameters([0.,1.,*(v for p in intervals for v in p[:2])])
        intervals.sort(key=lambda q:q[0])
        active=[]
        cursor=0
        def at(t):
            return a[0]+t*(b[0]-a[0]),a[1]+t*(b[1]-a[1])
        result=[]
        previous=None
        for lo,hi in zip(times,times[1:]):
            mid=(lo+hi)/2
            while cursor<len(intervals) and intervals[cursor][0]<=mid+1e-10:
                active.append(intervals[cursor])
                cursor+=1
            active=[q for q in active if q[1]>=mid-1e-10]
            require(active,"field edge uncovered interval")
            x0,z0=at(lo)
            x1,z1=at(hi)
            left=[tile.plane(i,x0,z0) for _,_,tile,i in active]
            right=[tile.plane(i,x1,z1) for _,_,tile,i in active]
            require(max(left)-min(left)<=HEIGHT_EPS and
                    max(right)-min(right)<=HEIGHT_EPS,"field overlapping edge planes")
            y0,y1=sum(left)/len(left),sum(right)/len(right)
            if previous is None:
                result.append((x0,y0,z0))
            else:
                require(abs(previous-y0)<=HEIGHT_EPS,"field edge discontinuity")
            result.append((x1,y1,z1))
            previous=y1
        require(len(result)>=2 and abs(result[0][1]-self.sample(*a))<=HEIGHT_EPS and
                abs(result[-1][1]-self.sample(*b))<=HEIGHT_EPS,"field edge endpoints")
        return result
