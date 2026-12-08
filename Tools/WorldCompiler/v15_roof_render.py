"""Compile an explicitly diagnostic RGB rooftop overlay.

The candidate retains the original instancing/material ABI. This small
rendering adapter clips transformed triangles to the 64 m cell lattice.
Air-only boxes are conservative assembly envelopes, not detailed mesh
colliders, and never enter the ground obstacle or contact lists.
"""
from dataclasses import dataclass,field
from collections import defaultdict
import struct
import math

import numpy as np
from shapely.geometry import box

from v15_urban_sources import f32,sha
from v15_urban_mesh import clip_solid_face,quantize,area3
from v15_roof_ownership import SPECS

MAGIC=b"NYCROF01"
HEADER=struct.Struct("<8sii3I")
SPAN=struct.Struct("<3I")
AIR=struct.Struct("<I7f")
MAX_TRIANGLES=64000
MAX_SPANS=12000
MAX_BOXES=8000

@dataclass(frozen=True)
class RenderPose:
    id:int
    assembly:int
    type_id:int
    matrix:np.ndarray
    vertices:np.ndarray
    rgb:int

    def world(self):
        return self.vertices[:,:3]@self.matrix[:3,:3].T+self.matrix[:3,3]

def assembly_box(poses):
    v=np.concatenate([p.world() for p in poses])
    a=v.min(axis=0)
    b=v.max(axis=0)
    if not np.isfinite(v).all() or (b<=a).any():
        raise ValueError("roof render volume")
    x,z=f32((a[0]+b[0])/2),f32((a[2]+b[2])/2)
    hx=f32(max(x-a[0],b[0]-x)+.0002)
    hz=f32(max(z-a[2],b[2]-z)+.0002)
    return (x,z,hx,hz,0.,f32(a[1]-.0002),f32(b[1]+.0002))

@dataclass
class Cell:
    x:int
    z:int
    radius:int
    geometry:bytearray=field(default_factory=bytearray)
    spans:list=field(default_factory=list)
    boxes:dict=field(default_factory=dict)

    @property
    def origin(self):
        return self.x*64,self.z*64

    @property
    def shape(self):
        x,z=self.origin
        return box(x,z,x+64,z+64)

    @property
    def count(self):
        return len(self.geometry)//48

    def add(self,pose):
        start=self.count
        ox,oz=self.origin
        for t in pose.world().reshape(-1,3,3):
            for tri in clip_solid_face(t,self.origin):
                # A vertical face exactly on a shared positive boundary
                # belongs only to its positive-side cell.
                if self.x<self.radius and all(abs(p[0]-(ox+64))<1e-9 for p in tri):
                    continue
                if self.z<self.radius and all(abs(p[2]-(oz+64))<1e-9 for p in tri):
                    continue
                q=[quantize(p,self.origin) for p in tri]
                if area3(q)<=1e-10:
                    continue
                if self.count>=MAX_TRIANGLES:
                    raise ValueError("roof render cell budget")
                for v in q:
                    self.geometry.extend(struct.pack("<4f",*v,float(pose.rgb)))
        n=self.count-start
        if n:
            self.spans.append((pose.id,start,n))
        return n

    def finish(self):
        if len(self.spans)>MAX_SPANS or len(self.boxes)>MAX_BOXES:
            raise ValueError("roof span budget")
        if sum(r[2] for r in self.spans)!=self.count or any(b[0]<=a[0] for a,b in zip(self.spans,self.spans[1:])):
            raise ValueError("roof span conservation")
        header=HEADER.pack(MAGIC,self.x,self.z,self.count,len(self.spans),len(self.boxes))
        data=header+self.geometry+b"".join(SPAN.pack(*r) for r in self.spans)+b"".join(AIR.pack(i,*v) for i,v in sorted(self.boxes.items()))
        return bytes(data)
