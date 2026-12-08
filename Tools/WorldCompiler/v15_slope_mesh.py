"""Emit stepped game foundation surfaces and exact boundary closures.

Only the admitted building footprint is graded. No public road or adjoining
lot is modified. All generated meshes are diagnostic geometry.
"""
from collections import Counter
from dataclasses import dataclass
import math

from shapely.geometry import LineString, Point, Polygon
from shapely.ops import unary_union

from v15_urban_sources import EPS,parts
from v15_urban_mesh import tessellate,clip_solid_face,area3,PAD_RGB,FOUNDATION_RGB
from v15_slope_grade import section_shapes

LENGTH_EPS=1e-7

def lines(g):
    if g.is_empty:
        return []
    if g.geom_type=="LineString":
        return [g] if g.length>LENGTH_EPS else []
    if hasattr(g,"geoms"):
        return [p for child in g.geoms for p in lines(child)]
    return []

def edge_segments(geometry):
    for line in lines(geometry):
        p=list(line.coords)
        for a,b in zip(p,p[1:]):
            if math.dist(a,b)>LENGTH_EPS:
                yield a,b

@dataclass(frozen=True)
class SectionMesh:
    level:float
    footprint:object
    exterior:object

@dataclass(frozen=True)
class StepEdge:
    low:float
    high:float
    line:object

class SlopeMesh:
    def __init__(self,group,record):
        sections=section_shapes(record)
        union=unary_union([p for _,p in sections])
        if union.symmetric_difference(group.footprint).area>max(1e-6,union.area*1e-8):
            raise ValueError("stepped mesh footprint mismatch")
        self.sections=[]
        self.steps=[]
        for i,(level,p) in enumerate(sections):
            if not math.isfinite(level):
                raise ValueError("stepped level")
            boundary=p.boundary.intersection(union.boundary)
            shared=[]
            for j,(other,q) in enumerate(sections):
                if i==j:
                    continue
                if p.intersection(q).area>EPS:
                    raise ValueError("step overlap")
                touch=p.boundary.intersection(q.boundary)
                if touch.length>LENGTH_EPS:
                    shared.append(touch)
                    if j>i and abs(level-other)>1e-6:
                        self.steps.append(StepEdge(min(level,other),max(level,other),touch))
            covered=unary_union([boundary,*shared])
            # Measure closure in the authored horizontal domain, before
            # quantization. No silent missing outer or shared step edge.
            missing=p.boundary.difference(covered.buffer(1e-8)).length
            if missing>max(1e-5,p.length*1e-7):
                raise ValueError("stepped boundary coverage")
            self.sections.append(SectionMesh(level,p,boundary))
        outside=unary_union([s.exterior for s in self.sections])
        if union.boundary.difference(outside.buffer(1e-8)).length>max(1e-5,union.length*1e-7):
            raise ValueError("stepped external coverage")
        self.group=group

    @staticmethod
    def cell_face(cell,tri):
        for q in clip_solid_face(tri,cell.origin):
            # A vertical face lying exactly on a cell's positive boundary
            # is owned by the positive-side cell. Avoid coincident walls.
            ox,oz=cell.origin
            if all(abs(p[0]-(ox+64))<1e-9 for p in q) or all(abs(p[2]-(oz+64))<1e-9 for p in q):
                continue
            if area3(q)>1e-10:
                cell.add(q,FOUNDATION_RGB,"skirt")

    @classmethod
    def quad(cls,cell,a,b,top_a,top_b):
        if abs(a[1]-top_a)<1e-9 and abs(b[1]-top_b)<1e-9:
            return
        A=(a[0],top_a,a[2])
        B=(b[0],top_b,b[2])
        # Split a sign-changing height difference before forming two
        # triangles; this prevents inverted self-intersecting quads.
        da=a[1]-top_a
        db=b[1]-top_b
        if da*db<0:
            t=da/(da-db)
            m=tuple(a[k]+t*(b[k]-a[k]) for k in range(3))
            top=top_a+t*(top_b-top_a)
            cls.quad(cell,a,m,top_a,top)
            cls.quad(cell,m,b,top,top_b)
            return
        for tri in ((a,b,B),(a,B,A)):
            cls.cell_face(cell,tri)

    def emit(self,cell,survey):
        shape=cell.cell_shape
        for s in self.sections:
            p=s.footprint.intersection(shape)
            for q in tessellate(p):
                cell.add([(x,s.level,z) for x,z in q],PAD_RGB,"pad")
            for a,b in edge_segments(s.exterior.intersection(shape)):
                chain=survey.edge(a,b)
                for u,v in zip(chain,chain[1:]):
                    self.quad(cell,(u[0],u[1]-.2,u[2]),(v[0],v[1]-.2,v[2]),s.level,s.level)
        for edge in self.steps:
            for a,b in edge_segments(edge.line.intersection(shape)):
                self.quad(cell,(a[0],edge.low,a[1]),(b[0],edge.low,b[1]),edge.high,edge.high)
