"""Build paired diagnostic visual/contact geometry from existing surveyed roads.

This module never changes the original survey or the original world assets.
A building pad is a horizontal authoring surface within an admitted building
footprint. Preserve all projected source surface area outside that footprint.
"""
from collections import Counter
from dataclasses import dataclass, field
import math
import struct

import numpy as np
import shapely
from shapely.geometry import Polygon, box, Point
from shapely.ops import unary_union

from v15_urban_sources import EPS, f32, finite, parts

POSITION_STEP=16384
MAX_VISUAL_TRIANGLES=131072
MAX_CONTACT_TRIANGLES=131072
HEADER=struct.Struct("<8sii6I")
GROUND_BOX=struct.Struct("<I5f")
AIR_BOX=struct.Struct("<I7f")
MAGIC=b"NYCURB01"
COLORS=(0x9c9c98,0xb5a48e,0x7e9ba8,0x9b8071,0xa7afb4,0x777e87)
PAD_RGB=0x777873
FOUNDATION_RGB=0x898780
TERRAIN_RGB=0x667563

def cross(a,b,c):
    return (b[0]-a[0])*(c[2]-a[2])-(b[2]-a[2])*(c[0]-a[0])

def cross3(a,b,c):
    u=[b[i]-a[i] for i in range(3)]
    v=[c[i]-a[i] for i in range(3)]
    return (u[1]*v[2]-u[2]*v[1],u[2]*v[0]-u[0]*v[2],u[0]*v[1]-u[1]*v[0])

def area3(tri):
    n=cross3(*tri)
    return math.sqrt(sum(v*v for v in n))*.5

def projected(tri):
    return Polygon([(p[0],p[2]) for p in tri])

def height_on(tri,x,z):
    a,b,c=tri
    d=cross(a,b,c)
    if abs(d)<=1e-12:
        raise ValueError("vertical ground plane")
    u=((x-a[0])*(c[2]-a[2])-(z-a[2])*(c[0]-a[0]))/d
    v=((b[0]-a[0])*(z-a[2])-(b[2]-a[2])*(x-a[0]))/d
    return a[1]+u*(b[1]-a[1])+v*(c[1]-a[1])

def quantize(p,origin,step=POSITION_STEP):
    x,y,z=p
    ox,oz=origin
    if step not in (8192,POSITION_STEP):raise ValueError("urban position step")
    X=round(x*step)/step
    Z=round(z*step)/step
    local=(f32(X-ox),f32(y),f32(Z-oz))
    if not 0<=local[0]<=64 or not 0<=local[2]<=64 or not finite(local,10000):
        raise ValueError("urban cell vertex")
    if f32(local[0]+ox)!=f32(X) or f32(local[2]+oz)!=f32(Z):
        raise ValueError("urban local-world parity")
    return local

def tessellate(geometry):
    for p in parts(geometry):
        if p.area<=1e-12:
            continue
        tris=shapely.constrained_delaunay_triangles(p)
        measured=0.0
        for tri in tris.geoms:
            if tri.area<=1e-12:
                continue
            q=list(tri.exterior.coords)[:3]
            if len(q)!=3 or not p.buffer(1e-8).covers(tri):
                raise ValueError("tessellation outside polygon")
            measured+=tri.area
            yield q
        if abs(measured-p.area)>max(1e-8,p.area*1e-8):
            raise ValueError("tessellation area")

def clip_plane(poly,axis,limit,sign):
    output=[]
    for i,a in enumerate(poly):
        b=poly[(i+1)%len(poly)]
        da=(a[axis]-limit)*sign
        db=(b[axis]-limit)*sign
        if da>=0:
            output.append(a)
        if (da>=0)!=(db>=0):
            t=da/(da-db)
            v=[a[k]+t*(b[k]-a[k]) for k in range(3)]
            v[axis]=limit
            output.append(tuple(v))
    return output

def clip_solid_face(tri,origin):
    ox,oz=origin
    p=list(tri)
    for axis,limit,sign in ((0,ox,1),(0,ox+64,-1),(2,oz,1),(2,oz+64,-1)):
        if not p:
            return
        p=clip_plane(p,axis,limit,sign)
    for j in range(1,len(p)-1):
        q=(p[0],p[j],p[j+1])
        if area3(q)>1e-10:
            yield q

@dataclass
class CellMesh:
    x:int
    z:int
    visual:bytearray=field(default_factory=bytearray)
    contact:list=field(default_factory=list)
    ground_boxes:dict=field(default_factory=dict)
    air_boxes:dict=field(default_factory=dict)
    counters:Counter=field(default_factory=Counter)
    source_area:float=0
    removed_area:float=0
    retained_area:float=0
    quantized_area:float=0
    position_step:int=POSITION_STEP

    @property
    def origin(self):
        return (self.x*64,self.z*64)

    @property
    def cell_shape(self):
        x,z=self.origin
        return box(x,z,x+64,z+64)

    @property
    def triangles(self):
        return len(self.visual)//48

    def add(self,tri,rgb,kind,contact=False,preserve=False):
        if not isinstance(rgb,int) or not 0<=rgb<=0xffffff:
            raise ValueError("render color")
        if preserve:
            ox,oz=self.origin
            q=[(f32(p[0]-ox),f32(p[1]),f32(p[2]-oz)) for p in tri]
            if not all(0<=p[0]<=64 and 0<=p[2]<=64 and finite(p,10000) for p in q):
                raise ValueError("preserved vertex")
        else:
            q=[quantize(p,self.origin,self.position_step) for p in tri]
        if area3(q)<=1e-10:
            self.counters["quantizedSlivers"]+=1
            return 0
        if contact:
            d=cross(*q)
            if abs(d)<=1e-9:
                self.counters["contactSlivers"]+=1
                return 0
            if d>0:
                q[1],q[2]=q[2],q[1]
        if self.triangles>=MAX_VISUAL_TRIANGLES:
            raise ValueError("urban visual cell budget")
        if contact:
            if len(self.contact)>=MAX_CONTACT_TRIANGLES:
                raise ValueError("urban contact cell budget")
            self.contact.append(self.triangles)
        for p in q:
            self.visual.extend(struct.pack("<4f",*p,float(rgb)))
        self.counters[kind]+=1
        return abs(cross(*q))*.5

    def surface_batch(self,rows,colors,contacts,mask,kind):
        # Bbox reject first, then vectorized exact geometry intersection.
        # A source surface wholly outside the footprint stays byte-equivalent
        # in local Float32 coordinates, including its original Y.
        if len(rows)!=len(colors) or len(rows)!=len(contacts):
            raise ValueError("surface sidecars")
        if len(rows)==0:
            return
        rows=np.asarray(rows,dtype=np.float64)
        if rows.shape!=(len(colors),3,3) or not np.isfinite(rows).all():
            raise ValueError("surface shape")
        lower=rows[:,:,[0,2]].min(axis=1)
        upper=rows[:,:,[0,2]].max(axis=1)
        candidates=np.zeros(len(rows),dtype=bool)
        if not mask.is_empty:
            lx,lz,hx,hz=mask.bounds
            candidates=(lower[:,0]<=hx)&(upper[:,0]>=lx)&(lower[:,1]<=hz)&(upper[:,1]>=lz)
        # Exact polygon subtraction is used only for actual overlaps.
        for i,tri in enumerate(rows):
            tri=[tuple(p) for p in tri]
            A=abs(cross(*tri))*.5
            if A<=1e-10:
                raise ValueError("unexpected vertical source surface")
            self.source_area+=A
            if not candidates[i]:
                self.retained_area+=A
                self.quantized_area+=self.add(tri,int(colors[i]),kind,bool(contacts[i]),preserve=True)
                continue
            p=projected(tri)
            if not p.is_valid:
                raise ValueError("source triangle")
            overlap=p.intersection(mask)
            if overlap.area<=1e-10:
                self.retained_area+=A
                self.quantized_area+=self.add(tri,int(colors[i]),kind,bool(contacts[i]),preserve=True)
                continue
            remain=p.difference(mask)
            self.removed_area+=overlap.area
            self.retained_area+=remain.area
            if abs(overlap.area+remain.area-A)>max(1e-7,A*1e-7):
                raise ValueError("surface area conservation")
            for q in tessellate(remain):
                t=[(x,height_on(tri,x,z),z) for x,z in q]
                self.quantized_area+=self.add(t,int(colors[i]),kind,bool(contacts[i]))

    def pad(self,group,survey):
        p=group.footprint.intersection(self.cell_shape)
        for q in tessellate(p):
            self.add([(x,group.level,z) for x,z in q],PAD_RGB,"pad")
        # Emit actual vertical boundary pieces at the original survey grid
        # breakpoints, including a small reference-context lowering margin.
        # Do not erect a uniform high plinth around a whole sloping block.
        for shape in parts(group.footprint):
            for ring in [shape.exterior,*shape.interiors]:
                points=list(ring.coords)
                for a,b in zip(points,points[1:]):
                    chain=survey.edge(a,b)
                    for u,v in zip(chain,chain[1:]):
                        # Skip edges wholly on the other side of the tile.
                        if not self.cell_shape.intersects(shapely.LineString([(u[0],u[2]),(v[0],v[2])])):
                            continue
                        # Split at a crossing of the pad plane so the two
                        # triangles never form a self-intersecting quad.
                        a=(u[0],u[1]-.2,u[2])
                        b=(v[0],v[1]-.2,v[2])
                        da,db=a[1]-group.level,b[1]-group.level
                        if da*db<0:
                            t=da/(da-db)
                            m=tuple(a[k]+t*(b[k]-a[k]) for k in range(3))
                            segments=[(a,m),(m,b)]
                        else:
                            segments=[(a,b)]
                        for a,b in segments:
                            A=(a[0],group.level,a[2])
                            B=(b[0],group.level,b[2])
                            for tri in ((a,b,B),(a,B,A)):
                                for q in clip_solid_face(tri,self.origin):
                                    self.add(q,FOUNDATION_RGB,"skirt")

    def building(self,mass,group):
        bottom=f32(mass.base+group.offset)
        top=f32(mass.top+group.offset)
        if not top>bottom:
            raise ValueError("invalid translated building")
        # One common translation preserves original stacked-component geometry.
        p=mass.corners()
        lo=[(x,bottom,z) for x,z in p]
        hi=[(x,top,z) for x,z in p]
        rgb=shade(COLORS[mass.material],.76+.40*mass.tone)
        for i in range(4):
            j=(i+1)%4
            side=shade(rgb,(.85,.95,1.02,.9)[i])
            for tri in ((lo[i],lo[j],hi[j]),(lo[i],hi[j],hi[i])):
                for q in clip_solid_face(tri,self.origin):
                    self.add(q,side,"building")
        for tri in ((hi[0],hi[2],hi[1]),(hi[0],hi[3],hi[2])):
            for q in clip_solid_face(tri,self.origin):
                self.add(q,shade(rgb,1.05),"building")
        # Same original oriented footprint in each touched spatial cell.
        # Air extent covers the translated building body; ground-connected
        # components also include the surveyed foundation envelope.
        if mass.footprint().intersects(self.cell_shape):
            row=(mass.x,mass.z,mass.width/2,mass.depth/2,mass.yaw)
            if mass.id in group.ground_ids:
                self.ground_boxes[mass.id]=row
                bottom=min(bottom,group.low-.2)
            self.air_boxes[mass.id]=(*row,bottom,top)

    def finish(self):
        if abs(self.source_area-self.removed_area-self.retained_area)>max(.01,self.source_area*1e-7):
            raise ValueError("cell area conservation")
        if abs(self.quantized_area-self.retained_area)>max(.08,self.retained_area*2e-5):
            raise ValueError("cell quantized area conservation")
        if not self.triangles or not self.contact or len(self.ground_boxes)>8000 or len(self.air_boxes)>8000:
            raise ValueError("empty or oversized cell")
        header=HEADER.pack(MAGIC,self.x,self.z,self.triangles,len(self.contact),len(self.ground_boxes),
                           len(self.air_boxes),self.counters["building"],self.counters["pad"]+self.counters["skirt"])
        payload=bytearray(header)
        payload.extend(self.visual)
        for i in self.contact:
            payload.extend(struct.pack("<I",i))
        for i,row in sorted(self.ground_boxes.items()):
            payload.extend(GROUND_BOX.pack(i,*row))
        for i,row in sorted(self.air_boxes.items()):
            payload.extend(AIR_BOX.pack(i,*row))
        return bytes(payload)

    def spawn(self):
        if (self.x,self.z)!=(0,0):
            raise ValueError("spawn cell")
        raw=np.frombuffer(self.visual,dtype="<f4").reshape(-1,3,4)
        # Candidate point must have full local contact support and clear
        # distance to original building footprints. This is a game spawn,
        # not a real-world route or entrance reconstruction.
        faces=[]
        for i in self.contact:
            p=Polygon([(float(v[0]),float(v[2])) for v in raw[i]])
            if p.is_valid and p.area>EPS:
                faces.append(p)
        support=unary_union(faces)
        shapes=[]
        for x,z,hx,hz,r in self.ground_boxes.values():
            c,s=math.cos(r),math.sin(r)
            shapes.append(Polygon([(x+u*c+v*s,z-u*s+v*c) for u,v in ((-hx,-hz),(hx,-hz),(hx,hz),(-hx,hz))]))
        blocked=unary_union(shapes)
        candidates=sorted(((x,z) for x in range(5,60,2) for z in range(5,60,2)),key=lambda p:(p[0]-32)**2+(p[1]-32)**2)
        for x,z in candidates:
            p=Point(x,z)
            if (blocked.is_empty or blocked.distance(p)>1.5) and support.covers(p.buffer(.6)):
                return [x,z]
        raise ValueError("no supported diagnostic spawn")

def shade(rgb,factor):
    r,g,b=(rgb>>16)&255,(rgb>>8)&255,rgb&255
    values=[max(0,min(255,round(v*factor))) for v in (r,g,b)]
    return (values[0]<<16)|(values[1]<<8)|values[2]
