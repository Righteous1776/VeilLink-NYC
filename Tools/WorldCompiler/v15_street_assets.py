"""Read existing named street templates without rebuilding the city.

Only explicit source names are eligible. Unnamed geometry, traffic-signal
parts, attached architecture and subway pieces remain out of this diagnostic.
"""
from dataclasses import dataclass
from collections import defaultdict, Counter
import math
import struct

import numpy as np
from shapely.geometry import MultiPoint, Polygon, box

from v15_urban_sources import DISTRICT,EPS,Spatial,finite,read_json,read_bytes,pack_rows,STATIC_SHA,sha
from v15_street_support import SurfaceIndex,TiledSurface
from verify_v15_urban_pilot import read_cell

NAMES={
    "V14-Curb-Hydrant":"hydrant",
    "V14-Pedestrian-Post":"post",
    "V14-Pedestrian-Globe":"globe",
    "V14-Road-Manhole":"manhole",
    "V14-Road-Drain":"drain"
}
MAX_TEMPLATE_VERTICES=200000
MAX_SELECTED_POSES=20000
ALLOWED_FAMILIES={"road-surface","sidewalk","curb","park-paving","park-lawn"}

@dataclass
class Template:
    id:int
    name:str
    vertices:np.ndarray

@dataclass
class Pose:
    id:int
    template:Template
    matrix:np.ndarray
    rgb:int
    signature:bytes

    @property
    def origin(self):
        return tuple(float(x) for x in self.matrix[:3,3])

    def world(self):
        p=self.template.vertices
        return p@self.matrix[:3,:3].T+self.matrix[:3,3]

@dataclass
class Prop:
    id:int
    kind:str
    members:tuple

    @property
    def anchor(self):
        x,_,z=self.members[0].origin
        return x,z

    @property
    def plate(self):
        return self.kind in ("manhole","drain")

    def base_shape(self):
        p=self.members[0].world()
        if self.plate:
            # Full actual source mesh footprint, not a guessed circular
            # radius or a single center sample.
            q=p[:,[0,2]]
        else:
            # Support is taken from the lowest ring of the upright mesh,
            # not its wider decorative capital or globe.
            low=p[:,1].min()
            q=p[p[:,1]<=low+.12][:,[0,2]]
        g=MultiPoint(q).convex_hull
        if g.geom_type!="Polygon" or not g.is_valid or g.area<=EPS:
            raise ValueError("prop base geometry")
        if g.area>4:
            raise ValueError("prop base extent")
        return g

    def full_shape(self):
        p=np.concatenate([m.world() for m in self.members])
        g=MultiPoint(p[:,[0,2]]).convex_hull
        if g.geom_type!="Polygon" or not g.is_valid or g.area<=EPS or g.area>8:
            raise ValueError("prop geometry")
        return g

def load_templates(root,index,mesh):
    if not 0<len(index["types"])<=512:
        raise ValueError("source template count")
    offset=0
    templates={}
    for i,t in enumerate(index["types"]):
        n=t["vertices"]
        if t["offset"]!=offset or not 0<n<=MAX_TEMPLATE_VERTICES or n%3:
            raise ValueError("source template extent")
        end=offset+n*16
        if end>len(mesh):
            raise ValueError("source mesh extent")
        if t["name"] in NAMES:
            v=np.frombuffer(mesh,dtype="<f4",count=n*4,offset=offset).reshape(n,4)
            if not np.isfinite(v).all() or np.abs(v[:,:3]).max()>100 or np.any(v[:,3]!=0):
                raise ValueError("selected template payload")
            templates[i]=Template(i,t["name"],v[:,:3].astype(np.float64))
        offset=end
    if offset!=len(mesh) or not templates:
        raise ValueError("source template coverage")
    return templates

def load_poses(root,district=DISTRICT):
    index=read_json(root/"furniture.index.json")
    if index["schema"]!="nyc-native-furniture.v1":
        raise ValueError("source furniture schema")
    mesh=read_bytes(root/"furniture-mesh.bin",index["meshBytes"],index["meshSHA256"],64*1024*1024)
    poses=read_bytes(root/"furniture-poses.bin",index["poseBytes"],index["poseSHA256"],128*1024*1024)
    templates=load_templates(root,index,mesh)
    counts=Counter()
    selected=[]
    offset=0
    for g in index["groups"]:
        if g["offset"]!=offset or not 0<g["count"]<=1000000 or not 0<=g["type"]<len(index["types"]):
            raise ValueError("source pose group extent")
        start=offset
        offset+=g["count"]*80
        if offset>len(poses):
            raise ValueError("source pose span")
        t=templates.get(g["type"])
        if t is None:
            continue
        for at in range(start,offset,80):
            raw=poses[at:at+80]
            p=np.frombuffer(raw,dtype="<f4").astype(np.float64)
            if not np.isfinite(p).all() or not 0<=p[16]<=16777215 or p[16]!=int(p[16]) or p[17]!=0 or p[18]!=0 or p[19]!=0:
                raise ValueError("selected pose sidecars")
            if not np.array_equal(p[[3,7,11,15]],np.array([0,0,0,1])):
                raise ValueError("source affine matrix")
            x,y,z=p[12:15]
            kind=NAMES[t.name]
            if not district.covers(__import__("shapely").Point(x,z)):
                counts["outside:"+kind]+=1
                continue
            matrix=p[:16].reshape(4,4,order="F")
            if abs(np.linalg.det(matrix[:3,:3]))<1e-8 or np.max(np.abs(matrix[:3,:3]))>20:
                raise ValueError("selected pose transform")
            ident=at//80
            if ident>=1000000:
                raise ValueError("selected pose identity")
            selected.append(Pose(ident,t,matrix,int(p[16]),raw[:64]))
            counts["selected:"+kind]+=1
            if len(selected)>MAX_SELECTED_POSES:
                raise ValueError("selected pose budget")
    if offset!=len(poses) or offset//80!=index["instanceCount"]:
        raise ValueError("source furniture coverage")
    return selected,dict(counts),dict(meshSHA256=index["meshSHA256"],poseSHA256=index["poseSHA256"])

def group_props(poses):
    paired=defaultdict(lambda:defaultdict(list))
    props=[]
    held=[]
    for p in poses:
        kind=NAMES[p.template.name]
        if kind in ("post","globe"):
            paired[p.signature][kind].append(p)
        else:
            props.append(Prop(p.id,kind,(p,)))
    for same in paired.values():
        if len(same["post"])==1 and len(same["globe"])==1:
            post,globe=same["post"][0],same["globe"][0]
            props.append(Prop(post.id,"lamp",(post,globe)))
        else:
            held.extend(p.id for p in same["post"]+same["globe"])
    props.sort(key=lambda p:p.id)
    if len({m.id for p in props for m in p.members}|set(held))!=len(poses):
        raise ValueError("prop source coverage")
    return props,held

def original_support(root,radius=2,*,extent=None):
    if extent is None:
        if radius not in (2,4):
            raise ValueError('street support extent')
        extent={(x,z) for x in range(-radius,radius+1) for z in range(-radius,radius+1)}
    if not extent or len(extent)>110 or any(not (-5<=x<=5 and -5<=z<=4) for x,z in extent):
        raise ValueError("street support domain")
    index,raw=pack_rows(root,"world-static","nyc-native-static.v1",STATIC_SHA)
    meta=index["materialProtocol"]
    materials=read_bytes(root/"world-static.materials.bin",meta["bytes"],meta["sha256"])
    if len(materials)!=index["fragments"]*2:
        raise ValueError("original support sidecar")
    table=meta["materials"]
    tiles=defaultdict(lambda:[[],[],[]])
    for r in index["chunks"]:
        x,z=r["x"],r["z"]
        if (x,z) not in extent:
            continue
        scopes=[]
        for name,n in r.get("scopeRuns",[]):
            if n<=0:
                raise ValueError("source scope")
            scopes.extend([name]*n)
        if len(scopes)!=r["count"]:
            raise ValueError("source scope coverage")
        first=r["offset"]//48
        vertices=np.frombuffer(raw,dtype="<f4",count=r["count"]*12,offset=r["offset"]).reshape(-1,3,4)
        ids=np.frombuffer(materials,dtype="<u2",count=r["count"],offset=first*2)
        if (ids>=len(table)).any():
            raise ValueError("source material range")
        out=tiles[(x,z)]
        for i,t in enumerate(vertices):
            family=table[int(ids[i])]["family"]
            if scopes[i]!="ground" or family not in ALLOWED_FAMILIES:
                continue
            q=t[:,:3].astype(np.float64)
            if not np.isfinite(q).all() or (q[:,1]<-.1).any() or (q[:,1]>.5).any():
                continue
            q[:,0]+=x*64
            q[:,2]+=z*64
            out[0].append(q)
            out[1].append(family)
            out[2].append(first+i)
    if set(tiles)!=extent:
        raise ValueError("original support coverage")
    return TiledSurface({k:SurfaceIndex(*v) for k,v in tiles.items()})

def pilot_radius(root):
    p=read_json(root/"pilot.json")
    radius=p["maxCell"]
    if radius not in (2,4) or p["minCell"]!=-radius or p["cells"]!=(2*radius+1)**2:
        raise ValueError("street district extent")
    return radius

def district_shape(radius):
    if radius not in (2,4):
        raise ValueError("street district radius")
    return box(-radius*64,-radius*64,(radius+1)*64,(radius+1)*64)

def revised_support(root):
    index=read_json(root/"Urban"/"urban.json")
    radius=pilot_radius(root)
    if index["schema"]!="nyc-v15-urban-pilot.v1" or index["status"]!="diagnostic-only" or len(index["cells"])!=(2*radius+1)**2:
        raise ValueError("urban support schema")
    tiles={}
    for r in index["cells"]:
        x,z=r["x"],r["z"]
        _,contact,_,_=read_cell(root/"Urban",r)
        if (x,z) in tiles:
            raise ValueError("duplicate urban support tile")
        tiles[(x,z)]=SurfaceIndex(contact,["revised-contact"]*len(contact))
    return TiledSurface(tiles),index

def occupancy(masses,landmarks,district=DISTRICT):
    shapes=[]
    for i,m in masses.items():
        p=m.footprint()
        if p.intersects(district):
            shapes.append(("mass:"+str(i),p))
    for i,p in landmarks.values:
        if p.intersects(district):
            shapes.append(("landmark:"+str(i),p))
    return Spatial(shapes)
