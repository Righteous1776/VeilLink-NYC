"""Stepped virtual foundations for existing connected building components.

All levels are game terrain design, not real construction recommendations.
The entire original building group receives one rigid translation. Its
original ground-level components may have different original base heights;
each exposed foundation patch keeps that relative elevation.
"""
from collections import defaultdict
from dataclasses import dataclass
import math

from shapely.geometry import Polygon, box
from shapely.ops import unary_union

from v15_urban_sources import EPS,PILOT,DISTRICT,parts,f32,Spatial
from v15_urban_grade import GradedGroup

TOLERANCE=1e-7
POLICY=dict(maxCut=3.0,maxFill=3.0,meanAbsoluteDisplacement=1.5)
MAX_SECTION_CELLS=40000

@dataclass(frozen=True)
class Section:
    base:float
    shape:object
    ids:tuple

    def record(self,offset,stats):
        return dict(originalBase=self.base,levelY=f32(self.base+offset),
                    componentIDs=list(self.ids),area=self.shape.area,
                    footprint=[dict(exterior=list(p.exterior.coords),holes=[list(r.coords) for r in p.interiors]) for p in parts(self.shape)],
                    terrainMin=stats.low,terrainMax=stats.high,cutVolume=stats.cut,fillVolume=stats.fill,
                    maxCut=stats.max_cut,maxFill=stats.max_fill)

@dataclass(frozen=True)
class AffinePiece:
    shape:object
    dx:float
    dz:float
    intercept:float

    def y(self,x,z):
        return self.dx*x+self.dz*z+self.intercept

    def integral(self,shape):
        if shape.is_empty:
            return 0
        p=shape.centroid
        return shape.area*self.y(p.x,p.y)

    def range(self):
        values=[self.y(x,z) for p in parts(self.shape) for ring in [p.exterior,*p.interiors] for x,z in ring.coords]
        if not values:
            raise ValueError("empty grade piece")
        return min(values),max(values)

    def side(self,level,higher):
        # Polygon intersections are triangulated for integration; all
        # positive-area pieces are clipped against a linear half-plane.
        # The input polygon may contain holes, so intersect a half-plane
        # covering its bounding box rather than fan-triangulating the ring.
        x0,z0,x1,z1=self.shape.bounds
        ring=[(x0-1,z0-1),(x1+1,z0-1),(x1+1,z1+1),(x0-1,z1+1)]
        sign=1 if higher else -1
        out=[]
        for i,a in enumerate(ring):
            b=ring[(i+1)%len(ring)]
            da=(self.y(*a)-level)*sign
            db=(self.y(*b)-level)*sign
            if da>=0:
                out.append(a)
            if (da>=0)!=(db>=0):
                t=da/(da-db)
                out.append((a[0]+(b[0]-a[0])*t,a[1]+(b[1]-a[1])*t))
        if len(out)<3:
            return Polygon()
        p=Polygon(out)
        if not p.is_valid:
            if p.area<1e-12:
                return Polygon()
            raise ValueError("invalid grade halfplane")
        return self.shape.intersection(p)

def affine_piece(tri,shape):
    a,b,c=tri
    ux,uy,uz=[b[i]-a[i] for i in range(3)]
    vx,vy,vz=[c[i]-a[i] for i in range(3)]
    d=ux*vz-uz*vx
    if abs(d)<=1e-10:
        raise ValueError("invalid survey triangle")
    dx=(uy*vz-uz*vy)/d
    dz=(ux*vy-uy*vx)/d
    return AffinePiece(shape,dx,dz,a[1]-dx*a[0]-dz*a[2])

@dataclass
class SectionSurface:
    section:Section
    pieces:list
    low:float
    high:float
    integral:float

    @classmethod
    def sample(cls,survey,section):
        g=section.shape
        x0,z0,x1,z1=g.bounds
        if not PILOT.covers(g) or (math.ceil(x1)-math.floor(x0))*(math.ceil(z1)-math.floor(z0))>MAX_SECTION_CELLS:
            raise ValueError("grade section extent")
        pieces=[]
        area=0.0
        low,high=math.inf,-math.inf
        total=0.0
        for z in range(math.floor(z0),math.ceil(z1)):
            for x in range(math.floor(x0),math.ceil(x1)):
                if not g.intersects(box(x,z,x+1,z+1)):
                    continue
                for tri in survey.triangles(x,z):
                    footprint=Polygon([(p[0],p[2]) for p in tri])
                    clipped=g.intersection(footprint)
                    if clipped.area<=1e-12:
                        continue
                    p=affine_piece(tri,clipped)
                    a,b=p.range()
                    low=min(low,a)
                    high=max(high,b)
                    area+=clipped.area
                    total+=p.integral(clipped)
                    pieces.append(p)
        if not pieces or abs(area-g.area)>max(1e-6,g.area*1e-8):
            raise ValueError("grade section coverage")
        return cls(section,pieces,low,high,total)

    def volumes(self,offset):
        level=f32(self.section.base+offset)
        cut=fill=0.0
        for p in self.pieces:
            above=p.side(level,True)
            below=p.side(level,False)
            if abs(above.area+below.area-p.shape.area)>max(1e-8,p.shape.area*1e-7):
                # Exactly flat coplanar pieces belong to both halfplanes
                # but have identically zero volume.
                if abs(p.dx)>1e-12 or abs(p.dz)>1e-12 or abs(p.intercept-level)>1e-7:
                    raise ValueError("grade volume coverage")
            cut+=max(0,p.integral(above)-level*above.area)
            fill+=max(0,level*below.area-p.integral(below))
        difference=self.integral-level*self.section.shape.area
        if abs(cut-fill-difference)>max(1e-5,self.section.shape.area*1e-7):
            raise ValueError("grade signed volume")
        return GradeStats(self.low,self.high,cut,fill,max(0,self.high-level),max(0,level-self.low))

@dataclass(frozen=True)
class GradeStats:
    low:float
    high:float
    cut:float
    fill:float
    max_cut:float
    max_fill:float

def partition_ground(members):
    base=[m for m in members if -.1<=m.base<=.5]
    if not base:
        raise ValueError("missing original ground component")
    by_height=defaultdict(list)
    for m in base:
        # Original float32 geometry determines the level. Group only
        # numerically equivalent bases, not distinct authored steps.
        key=round(m.base,5)
        by_height[key].append(m)
    occupied=Polygon()
    sections=[]
    for h,rows in sorted(by_height.items()):
        combined=unary_union([m.footprint() for m in rows])
        visible=combined.difference(occupied)
        if visible.area>EPS:
            sections.append(Section(h,visible,tuple(m.id for m in rows)))
        occupied=unary_union([occupied,combined])
    if not sections or abs(sum(s.shape.area for s in sections)-occupied.area)>max(1e-6,occupied.area*1e-8):
        raise ValueError("grade partition area")
    for i,s in enumerate(sections):
        for q in sections[i+1:]:
            if s.shape.intersection(q.shape).area>EPS:
                raise ValueError("grade partition overlap")
    return base,sections,occupied

def design(survey,members,lot,policy=POLICY):
    if policy!=POLICY:
        raise ValueError("unapproved diagnostic grading policy")
    base,sections,footprint=partition_ground(members)
    full=unary_union([m.footprint() for m in members])
    if not PILOT.covers(full):
        raise ValueError("survey boundary")
    samples=[SectionSurface.sample(survey,s) for s in sections]
    lower=max(s.high-s.section.base-policy["maxCut"] for s in samples)
    upper=min(s.low-s.section.base+policy["maxFill"] for s in samples)
    if lower>upper-1e-5:
        return None,dict(reason="relief-exceeds-diagnostic-limit",minimumOffset=lower,maximumOffset=upper)
    area=footprint.area
    balanced=sum(s.integral-s.section.base*s.section.shape.area for s in samples)/area
    offset=f32(max(lower+1e-5,min(upper-1e-5,balanced)))
    stats=[s.volumes(offset) for s in samples]
    maxcut=max(s.max_cut for s in stats)
    maxfill=max(s.max_fill for s in stats)
    cut=sum(s.cut for s in stats)
    fill=sum(s.fill for s in stats)
    if maxcut>policy["maxCut"]+1e-6 or maxfill>policy["maxFill"]+1e-6:
        raise ValueError("grade displacement bounds")
    if (cut+fill)/area>policy["meanAbsoluteDisplacement"]:
        return None,dict(reason="displacement-volume-review",meanAbsoluteDisplacement=(cut+fill)/area)
    ident=min(m.id for m in members)
    level=f32(min(s.base for s in sections)+offset)
    group=GradedGroup(ident,lot,members,[m.id for m in base],footprint,full,level,offset,
                      min(s.low for s in stats),max(s.high for s in stats),maxcut,maxfill)
    record=dict(group.record(),status="level-group-candidate",gradeMethod="stepped-source-base-v1",
                gradeSections=[s.record(offset,t) for s,t in zip(sections,stats)],
                cutVolume=cut,fillVolume=fill,meanAbsoluteDisplacement=(cut+fill)/area,
                balancedOffset=balanced,feasibleOffset=[lower,upper])
    return group,record

def section_shapes(record):
    if record.get("gradeMethod")!="stepped-source-base-v1":
        raise ValueError("grade method")
    sections=[]
    for row in record["gradeSections"]:
        p=unary_union([Polygon(q["exterior"],q["holes"]) for q in row["footprint"]])
        if p.is_empty or not p.is_valid or abs(p.area-row["area"])>max(1e-7,p.area*1e-8):
            raise ValueError("grade section shape")
        if abs(f32(row["originalBase"]+record["offsetY"])-row["levelY"])>1e-6:
            raise ValueError("grade section level")
        sections.append((row["levelY"],p))
    if not sections:
        raise ValueError("missing grade sections")
    return sections
