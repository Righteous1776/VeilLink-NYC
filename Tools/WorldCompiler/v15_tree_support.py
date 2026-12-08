"""Source-owned vegetation alignment. Original tree meshes and atlas remain
immutable; tree placement transforms are translated only along Y."""
from dataclasses import dataclass
from collections import defaultdict
import math
import numpy as np
from shapely.geometry import MultiPoint,Point,box
from v15_urban_sources import EPS,f32,finite
from v15_street_support import match_support

@dataclass(frozen=True)
class Tree:
    id:int
    site:dict
    pose:dict
    matrix:np.ndarray
    mesh:np.ndarray

    @property
    def anchor(self):
        return float(self.matrix[0,3]),float(self.matrix[2,3])

    def trunk(self):
        # Source high-detail bark mesh, not the leaf canopy. Extract
        # lowest 20 cm above the authored trunk origin, preserving the
        # actual flare and nonuniform placement scale.
        p=self.mesh
        bark=p[np.abs(p[:,3])<1e-6]
        if len(bark)<3:
            raise ValueError("missing bark template")
        v=bark[:,:3]@self.matrix[:3,:3].T+self.matrix[:3,3]
        y=float(self.matrix[1,3])
        q=v[(v[:,1]>=y-.2)&(v[:,1]<=y+.2)]
        if len(q)<3:
            raise ValueError("missing trunk base")
        shape=MultiPoint(q[:,[0,2]]).convex_hull
        if shape.geom_type!="Polygon" or not shape.is_valid or not EPS<shape.area<=8:
            raise ValueError("trunk footprint")
        return shape

    def translated(self,offset):
        m=list(self.pose["matrix"])
        center=list(self.pose["center"])
        m[13]=f32(m[13]+offset)
        center[1]=f32(center[1]+offset)
        return dict(self.pose,matrix=m,center=center)

def select(tree,original,revised,blocked,lanes,roads,street,prior,district,spawn):
    x,z=tree.anchor
    y=float(tree.matrix[1,3])
    if not -.1<=y<=.5:
        raise ValueError("raised tree support review")
    shape=tree.trunk()
    if not district.covers(shape):
        raise ValueError("district boundary")
    for index,reason in ((blocked,"building or landmark"),(lanes,"lane corridor"),(roads,"road footprint"),(street,"existing street obstacle")):
        if next(index.intersections(shape,True),None):
            raise ValueError(reason)
    if shape.distance(Point(*spawn))<1.5:
        raise ValueError("spawn clearance")
    if any(shape.intersection(p).area>EPS for p in prior):
        raise ValueError("tree root overlap")
    s=match_support(original,revised,shape,(x,z),{"sidewalk","park-paving","park-lawn"},False)
    if not -.10<=y-s["sourceTop"]<=.09:
        raise ValueError("source root clearance")
    # Original plant coordinates may differ from the supporting top by
    # several centimeters. Keep that local offset, never flatten the street.
    pose=tree.translated(s["offset"])
    a,b,c,d=shape.bounds
    hx,hz=(c-a)/2,(d-b)/2
    if not 0<hx<=1.5 or not 0<hz<=1.5:
        raise ValueError("trunk collision budget")
    # Lower two meters of trunk only. The canopy is not a solid box.
    lower=min(pose["matrix"][13],s["targetMin"])
    solid=tuple(f32(v) for v in ((a+c)/2,(b+d)/2,hx,hz,0,lower,lower+2))
    return dict(id=tree.id,x=x,z=z,offsetY=s["offset"],sourceTop=s["sourceTop"],
                targetMin=s["targetMin"],targetMax=s["targetMax"],rootArea=shape.area,
                pose=pose,solid=solid),shape
