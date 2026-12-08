"""Pack original selected props over the verified graded urban district."""
from collections import Counter
from dataclasses import dataclass, field
import math
import struct

import numpy as np
from shapely.geometry import Point,Polygon,box

from v15_urban_sources import DISTRICT,EPS,finite,f32
from v15_urban_mesh import quantize,clip_solid_face,area3
from v15_street_support import match_support

MAGIC=b"NYCSTR01"
HEADER=struct.Struct("<8sii4I")
INSTANCE=struct.Struct("<3I")
SOLID=struct.Struct("<I7f")
KINDS={"hydrant":1,"lamp":2,"manhole":3,"drain":4}
MAX_TRIANGLES=64000
MAX_INSTANCES=4096

@dataclass(frozen=True)
class Admitted:
    prop:object
    vertices:tuple
    base:object
    full:object
    support:dict
    obstacle:tuple|None

    def receipt(self):
        p=self.prop
        return dict(id=p.id,kind=p.kind,sourcePoseIDs=[m.id for m in p.members],
                    sourceTemplateIDs=[m.template.id for m in p.members],
                    x=p.anchor[0],z=p.anchor[1],offsetY=self.support["offset"],
                    sourceTop=self.support["sourceTop"],targetMin=self.support["targetMin"],
                    targetMax=self.support["targetMax"],supportError=self.support["error"],
                    obstacle=self.obstacle,
                    plane=None if self.support["plane"] is None else vars(self.support["plane"]))

def admit(prop,original,revised,blocked,lanes,roads,spawn,prior,district=DISTRICT):
    base=prop.base_shape()
    full=prop.full_shape()
    if not district.covers(full):
        raise ValueError("district boundary")
    if next(blocked.intersections(full,True),None):
        raise ValueError("source building or landmark footprint")
    if full.distance(Point(*spawn))<2:
        raise ValueError("spawn clearance")
    if any(full.intersection(p).area>EPS for p in prior):
        raise ValueError("prop overlap")
    if not prop.plate:
        if next(lanes.intersections(base,True),None) or next(roads.intersections(base,True),None):
            raise ValueError("travel corridor")
    allowed={"road-surface"} if prop.plate else {"sidewalk","park-paving","park-lawn"}
    support=match_support(original,revised,base,prop.anchor,allowed,prop.plate)
    x,z=prop.anchor
    plane=support["plane"]
    vertices=[]
    body_low=math.inf
    body_high=-math.inf
    source_low=math.inf
    for m in prop.members:
        source=m.world()
        source_low=min(source_low,float(source[:,1].min()))
        target=source.copy()
        target[:,1]+=support["offset"]
        if prop.plate:
            # Keep source XZ and thickness. Incline the thin decorative
            # cover to the verified support plane. Add a bounded clearance
            # equal to the certified maximum nonplanarity.
            target[:,1]+=plane.dx*(target[:,0]-x)+plane.dz*(target[:,2]-z)+support["error"]
        if not np.isfinite(target).all() or abs(target).max()>10000:
            raise ValueError("revised prop vertices")
        body_low=min(body_low,float(target[:,1].min()))
        body_high=max(body_high,float(target[:,1].max()))
        vertices.append((m.rgb,target.reshape(-1,3,3)))
    gap=source_low-support["sourceTop"]
    if prop.plate:
        if not -.004<=gap<=.015:
            raise ValueError("source plate clearance")
    elif not -.10<=gap<=.09:
        raise ValueError("source base clearance")
    obstacle=None
    if not prop.plate:
        # Conservative small upright base box. Do not use the canopy,
        # globe or upper decoration as a ground-level obstruction.
        a,b,c,d=base.bounds
        cx,cz=(a+c)/2,(b+d)/2
        hx,hz=(c-a)/2,(d-b)/2
        if not 0<hx<=.6 or not 0<hz<=.6 or not body_high>body_low:
            raise ValueError("prop collision extent")
        obstacle=tuple(f32(v) for v in (cx,cz,hx,hz,0.0,min(body_low,support["targetMin"]),body_high))
    return Admitted(prop,tuple(vertices),base,full,support,obstacle)

@dataclass
class StreetCell:
    x:int
    z:int
    data:bytearray=field(default_factory=bytearray)
    records:list=field(default_factory=list)
    solids:dict=field(default_factory=dict)
    counts:Counter=field(default_factory=Counter)

    @property
    def id(self):
        return self.x,self.z

    @property
    def origin(self):
        return self.x*64,self.z*64

    @property
    def shape(self):
        x,z=self.origin
        return box(x,z,x+64,z+64)

    @property
    def triangles(self):
        return len(self.data)//48

    def add(self,item):
        first=self.triangles
        for rgb,triangles in item.vertices:
            for t in triangles:
                for tri in clip_solid_face(t,self.origin):
                    local=[quantize(p,self.origin) for p in tri]
                    if area3(local)<=1e-10:
                        continue
                    if self.triangles>=MAX_TRIANGLES:
                        raise ValueError("street cell triangle budget")
                    for p in local:
                        self.data.extend(struct.pack("<4f",*p,float(rgb)))
        added=self.triangles-first
        if added:
            if len(self.records)>=MAX_INSTANCES:
                raise ValueError("street cell instance budget")
            self.records.append((item.prop.id,KINDS[item.prop.kind],added))
            self.counts[item.prop.kind]+=1
        if item.obstacle:
            x,z,hx,hz,yaw,low,high=item.obstacle
            shape=box(x-hx,z-hz,x+hx,z+hz)
            if shape.intersects(self.shape):
                self.solids[item.prop.id]=item.obstacle
        return added

    def encode(self):
        if self.triangles!=sum(r[2] for r in self.records):
            raise ValueError("street geometry accounting")
        if len(self.solids)>MAX_INSTANCES or len(self.records)>MAX_INSTANCES:
            raise ValueError("street cell instances")
        if any(b[0]>=a[0] for b,a in zip(self.records,self.records[1:])):
            raise ValueError("street instance order")
        header=HEADER.pack(MAGIC,self.x,self.z,self.triangles,len(self.records),len(self.solids),0)
        payload=bytearray(header)
        payload.extend(self.data)
        for row in self.records:
            payload.extend(INSTANCE.pack(*row))
        for ident,row in sorted(self.solids.items()):
            payload.extend(SOLID.pack(ident,*row))
        return bytes(payload)
