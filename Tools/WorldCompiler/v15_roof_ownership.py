"""Conservative original game rooftop-detail ownership.

Do not infer real building construction or use invented attachment sites.
The original authored roof and source template determine the matching game
component. Only complete, already admitted building groups can own props.
"""
from dataclasses import dataclass
from collections import defaultdict
import math

import numpy as np
from shapely.geometry import MultiPoint, Point
from shapely.ops import unary_union

from v15_urban_sources import EPS,Spatial,f32

SPECS={
    "Architecture-Cornice":("cornice",24,0xc8bca6),
    "Architecture-HVAC":("hvac",22,0x7c848c),
    "Architecture-WaterTowerTrestle":("trestle",26,0x262b30),
    "Architecture-WaterTowerBarrel":("barrel",21,0x8e6343),
    "Architecture-WaterTowerRoof":("cap",25,0x3b4045),
}
TOWER_OFFSETS={"trestle":1.3,"barrel":4.2,"cap":6.7}
HEIGHT_TOLERANCE=.012
FOOTPRINT_TOLERANCE=.025
CORNICE_OVERHANG=.65
MAX_DETAIL_HEIGHT=20

@dataclass(frozen=True)
class DetailPose:
    id:int
    type_id:int
    name:str
    matrix:np.ndarray
    vertices:np.ndarray
    raw:bytes

    @property
    def kind(self):
        return SPECS[self.name][0]

    @property
    def anchor(self):
        return tuple(float(x) for x in self.matrix[:3,3])

    @property
    def roof(self):
        y=self.anchor[1]
        if self.kind=="cornice":
            return y+.6*float(self.matrix[1,1])
        if self.kind=="hvac":
            return y-.5*float(self.matrix[1,1])
        return y-TOWER_OFFSETS[self.kind]

    def world(self):
        return self.vertices[:,:3]@self.matrix[:3,:3].T+self.matrix[:3,3]

    def translated(self,offset):
        # Original 80-byte ABI. Y translation is the only changed field;
        # orientation, original color, material and UV-related lanes survive.
        import struct
        data=bytearray(self.raw)
        struct.pack_into("<f",data,52,f32(self.anchor[1]+offset))
        return bytes(data)

@dataclass(frozen=True)
class Assembly:
    id:int
    kind:str
    poses:tuple

    @property
    def roof(self):
        return self.poses[0].roof

    @property
    def anchor(self):
        x,_,z=self.poses[0].anchor
        return x,z

    def bounds(self):
        p=np.concatenate([m.world() for m in self.poses])
        if not np.isfinite(p).all():
            raise ValueError("nonfinite detail geometry")
        g=MultiPoint(p[:,[0,2]]).convex_hull
        lo,hi=float(p[:,1].min()),float(p[:,1].max())
        if g.geom_type!="Polygon" or not g.is_valid or g.area<=EPS or hi-lo>MAX_DETAIL_HEIGHT or hi<=lo:
            raise ValueError("detail extent")
        return g,lo,hi

def assemble(poses):
    groups=defaultdict(list)
    result=[]
    held=[]
    for p in poses:
        if p.kind in TOWER_OFFSETS:
            # Exact original XZ and 3x3 source rotation. Nominal roof
            # differs by Float32 rounding of source vertical offsets.
            key=(p.anchor[0],p.anchor[2],p.matrix[:3,:3].tobytes())
            groups[key].append(p)
        else:
            result.append(Assembly(p.id,p.kind,(p,)))
    for rows in groups.values():
        rows.sort(key=lambda p:(p.roof,p.id))
        clusters=[]
        for p in rows:
            if not clusters or abs(p.roof-clusters[-1][0].roof)>HEIGHT_TOLERANCE:
                clusters.append([p])
            else:
                clusters[-1].append(p)
        for c in clusters:
            kinds={p.kind:p for p in c}
            if len(c)!=3 or set(kinds)!=set(TOWER_OFFSETS):
                held.extend(p.id for p in c)
                continue
            a=tuple(kinds[k] for k in ("trestle","barrel","cap"))
            result.append(Assembly(min(p.id for p in a),"water-tower",a))
    if len({p.id for g in result for p in g.poses}|set(held))!=len(poses):
        raise ValueError("detail assembly coverage")
    return sorted(result,key=lambda a:a.id),sorted(held)

def yaw_close(a,b):
    # Roof boxes can be equivalent after a half-turn; dimensions and exact
    # projected source footprint still have to agree.
    return abs(math.sin(a-b))<=.005

def cornice_edges(pose,mass):
    # Source buildings.js corniceReach returns exactly -.03 at a party
    # wall, 0 against a rising neighbor, or .6 into open air.
    # Compare individual signed edges in the original mass's local frame.
    # No blanket distance allowance, nearest-roof choice, or fabricated
    # orientation. The small tolerance only covers float32 conversion.
    c,s=math.cos(mass.yaw),math.sin(mass.yaw)
    p=pose.world()
    dx=p[:,0]-mass.x
    dz=p[:,2]-mass.z
    u=c*dx-s*dz
    v=s*dx+c*dz
    reaches=(-mass.width/2-float(u.min()),float(u.max())-mass.width/2,
             -mass.depth/2-float(v.min()),float(v.max())-mass.depth/2)
    if not all(min(abs(d-k) for k in (-.03,0,.6))<=.004 for d in reaches):
        return None
    return reaches

class RoofOwners:
    def __init__(self,masses,admitted,offsets,district):
        self.masses=masses
        self.admitted=admitted
        self.offsets=offsets
        self.district=district
        self.spatial=Spatial((i,m.footprint()) for i,m in masses.items())

    def choose(self,assembly):
        shape,lo,hi=assembly.bounds()
        if not self.district.covers(shape):
            raise ValueError("detail district boundary")
        if not math.isfinite(assembly.roof):
            raise ValueError("detail roof range")
        if assembly.kind=="cornice":
            # Source compiler centers the cornice at roof - .6*height,
            # so its upper face is deliberately .1*height below the roof.
            height=float(assembly.poses[0].matrix[1,1])
            if abs(hi-(assembly.roof-.1*height))>HEIGHT_TOLERANCE or abs(lo-(assembly.roof-1.1*height))>HEIGHT_TOLERANCE:
                raise ValueError("cornice source vertical extent")
        elif hi<assembly.roof-.02:
            raise ValueError("detail roof range")
        matches=[]
        for ident,p in self.spatial.query(shape):
            m=self.masses[ident]
            if abs(m.top-assembly.roof)>HEIGHT_TOLERANCE:
                continue
            if assembly.kind=="cornice":
                # The source cornice follows this particular roof part
                # with at most .6 m overhang. Never match only by centroid.
                q=assembly.poses[0].matrix
                yaw=math.atan2(float(q[0,2]),float(q[0,0]))
                if not yaw_close(yaw,m.yaw):
                    continue
                if cornice_edges(assembly.poses[0],m) is None:
                    continue
            else:
                if shape.difference(p.buffer(FOOTPRINT_TOLERANCE)).area>EPS:
                    continue
                if lo<assembly.roof-.25 or lo>assembly.roof+.15:
                    continue
            matches.append(ident)
        if len(matches)!=1:
            raise ValueError("ambiguous or missing original roof")
        ident=matches[0]
        if ident not in self.admitted or ident not in self.offsets:
            raise ValueError("owner building not admitted")
        group,offset=self.offsets[ident]
        for j,p in self.spatial.intersections(shape,True):
            if j==ident:
                continue
            m=self.masses[j]
            if min(hi,m.top)-max(lo,m.base)>.025:
                # Cornice may touch an adjacent equal-height authored
                # component in the same rigidly translated assembly.
                if assembly.kind=="cornice" and self.offsets.get(j)==(group,offset) and abs(m.top-assembly.roof)<=HEIGHT_TOLERANCE:
                    continue
                raise ValueError("other original building volume")
        if not math.isfinite(offset) or abs(offset)>1000:
            raise ValueError("owner translation")
        return ident,group,offset,shape,lo,hi
